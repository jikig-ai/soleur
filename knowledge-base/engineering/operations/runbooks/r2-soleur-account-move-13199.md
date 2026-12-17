---
title: "Runbook: move Terraform state to the Soleur-account R2 bucket (#13199 P3-P7)"
category: infrastructure
tags: [cloudflare, r2, terraform-state, migration, doppler, cutover]
date: 2026-12-13
triggers:
  - a #13199 phase moves a Terraform state object from the legacy Cloudflare account to the Soleur account
  - the P3 cutover of web-platform/git-data-root-key/terraform.tfstate is in progress or must be resumed
  - an apply-git-data-root-key.yml run fails at init after #14068 merged
---

# Runbook: move Terraform state to the Soleur-account R2 bucket (#13199)

**Status (2026-12-13).** P3 is the pilot. It moves one object: `web-platform/git-data-root-key/terraform.tfstate`
in bucket `soleur-terraform-state-privileged`. The bucket name is the same on both accounts. The backend
endpoint picks the account.

**Applies to:** PR #14068, the root `apps/web-platform/infra/git-data-root-key`, the workflow
`apply-git-data-root-key.yml`, and the wrapper `scripts/r2-state-move.sh`.

Plan: `knowledge-base/project/plans/archive/20261213-221146-2026-12-13-infra-r2-p3-privileged-state-pilot-plan.md`.
Rulings: `knowledge-base/project/specs/archive/20261213-221146-feat-one-shot-13199-p3-privileged-state-pilot/decision-challenges.md`.
Decisions: [ADR-329](../../architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md),
[ADR-241](../../architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md),
[ADR-220](../../architecture/decisions/ADR-220-git-data-root-access-via-web-1-jump-and-a-dedicated-terraform-minted-key.md).
Earlier procedure (historical): [infra-credential-tiers-8209.md §State migration](infra-credential-tiers-8209.md#state-migration).

**No SSH anywhere in this runbook.** Every read is a wrapper verdict line, a workflow log line, a Doppler
names-only read, a GitHub API read or a Better Stack API read. No step logs in to a host.

| Account | Id | Role |
|---|---|---|
| Legacy | `4d5ba6f096b2686fbdd404167dd4e125` | holds the object until the cutover; read-only copy until its T+30 deletion |
| Soleur | `66d4f93f7397f196544e9fe84c3557c2` | holds the object from the merge of #14068 |

## The shared model (P3 to P7)

Every phase of #13199 moves state the same way. P3 proves it on one object.

1. **Fence by credential revocation.** The only S3 pair that Terraform and the workflow use is revoked. A
   run that still loads the old pair fails at init. No time-of-day window and no workflow freeze across the
   repo. The one writer workflow is disabled for the fence. The legacy-account `CF_API_TOKEN_R2` and any
   account-admin token remain write paths to the legacy bucket. Nothing automated uses them for this key,
   the legacy copy is stale and read-only by convention, `state-meta --side legacy` must equal the receipt
   before any repoint back, and the copy is deleted at T+30. Step 4 records the owner's quote of the legacy
   account's R2 token list (CTO ruling Q-C, 2026-12-13).
2. **Copy proof.** The copy goes from the legacy account to the Soleur account through the operator
   workstation as a stream. No byte touches disk or a shell variable. The Soleur copy is re-downloaded.
   Its SHA-256 must equal the validated first read and the legacy re-download. Then `lineage` and
   `serial` must match. Each limb prints `equal` or `differ`.
3. **Rollback boundary by `state-meta`.** "A dispatch ran" is not the boundary. A zero-change apply may
   skip the state write. `state-meta` reads the object and prints `before-boundary` (SHA-256 equal to
   the copy receipt), `after-boundary` (same lineage, higher serial) or `unknown`. The branch you take
   follows that word.
4. **Never repoint the endpoint back** once `state-meta` prints `after-boundary`. Fix forward. A reverse
   copy needs a new wrapper mode and a new CTO ruling.

**Groups.** Every wrapper mode takes `--group`, with no default. P3 (`--group privileged`) handles exactly
one object and one expected key set; every P3 command below carries `--group privileged`. The shared group
of several objects (`--group shared`) is in [P4: the shared state group](#p4-the-shared-state-group).

## Before you start

**Placeholders.** `<old_key_prefix>`, `<new_key_prefix>`, `<restored_key_prefix>`, `<hex>`, `<n>`, `<id>`,
`<etag>`, `<run_id>` and `<dispatch_utc>` are values printed or recorded by earlier steps. They are never credentials. A key id prefix
is the first 8 characters of an access key id. It is public enough to post. The full id is not posted.

**Where to run.** Run every command from the root of a checkout of the PR #14068 branch at the head CI
tested, until the merge. After the merge, run from `main`. The wrapper path is relative:
`scripts/r2-state-move.sh`.

**The launch shape.** Every `doppler run` line carries `--no-fallback`, so Doppler writes no encrypted
snapshot of the pairs to disk. Every one starts bash through
`/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p`,
so no shell startup file or variable runs code next to the credentials. Do not shorten it. The one Doppler
command below that is not a launch is `doppler run clean`, a cleanup subcommand that starts no process and
reads no secret.

**Who does what.** The owner does every `Operator-reserved:` act with their own hands: mints, dashboard
revokes and deletes, and Doppler secret writes. The agent runs every `Operator-authorizes:` act after a
typed go that names it. A menu click or a bare "go" is not a go. Read-only checks need no go. The holds
and checks are listed in the plan's `## Operator Holds` and `## Class R Checks`; this runbook repeats each
command byte for byte.

**Two Doppler configs.**

- `prd` in `soleur-infra-privileged`. Its `GIT_DATA_ROOT_STATE_AWS_*` holds the old legacy pair until step
  11, then the new Soleur pair. The CI loader reads only `-c prd`.
- `prd_r2_move_13199`, a branch config that lives from step 5 to step 14. Its `GIT_DATA_ROOT_STATE_AWS_*`
  is overridden with the new Soleur pair. It adds `R2_MOVE_13199_LEGACY_READ_*`, the temporary legacy read
  pair. No CI job reads it. Branch configs inherit every `prd` key, so a forgotten override would load the
  old pair. The key-prefix flags catch that before any request.

## P3: the git-data root-key state

### Window, abort triggers and direction

**Window.** 4 hours from T0 (the revoke, step 8) to a post-merge `verdict=ok` (step 15). The temporary
legacy token's 1-day TTL is the outer cap. Abort if 20 hours pass since the mint (step 4).

**Abort triggers.**

- The 4 hours run out.
- By T0+2h30, step 15 has not armed auto-merge through soleur:ship and the PR is not `MERGED`. Arming
  before step 15 is forbidden (CTO ruling Q-I amends R9), so this can only be met at step 15.
- `soleur-git-data-prd` is not `up`, or any git-data host incident needs a key apply or a host create or
  replace. This includes a `git-data-cutover.yml` "remedy: dispatch apply-git-data-root-key.yml", which is
  disabled during the fence.
- Any unexpected output.

**Direction.** From T0, a host incident goes **forward** (finish steps 9 to 15) when the last `verify` or
`state-meta` printed `equal` or `before-boundary` and the PR is `CLEAN`. Forward costs one merge go and
one approval. Back costs a mint, a Doppler write and a revert. Go back through [Rollback](#rollback) only
if a forward step fails. Every other trigger takes [Rollback](#rollback), with the branch chosen by
`state-meta`.

If the window runs out after step 11, nothing writes either object: the legacy write pair is revoked, and
the only pair that can write the Soleur object sits in `prd` behind the writer workflow, which stays
disabled until the merge-chain go. Users are
not affected while the host is healthy. The running host reads its key from Doppler, not from state.

From T0 to `verdict=ok`, read `soleur-git-data-prd` before every step (see [Heartbeat read](#heartbeat-read))
and record it in the progress comment.

### Pre-flight (step 0, before the mints)

Run each line. Every one must print what it says before step 1.

**Workstation.** Linux only. The wrapper needs `/usr/bin/bash` 5.x (`EPOCHSECONDS`, `{fd}>`), GNU
`sha256sum` and `md5sum`, `/usr/bin/jq`, and `/usr/bin/curl` 7.84 or later (it reads `%header{}`). On
macOS the launch line stops at `env` before any request; do not work around it.

Tool versions, at the absolute paths the wrapper uses:

```bash
/usr/bin/curl --version | head -n1
/usr/bin/jq --version
/usr/bin/sha256sum --version | head -n1
/usr/bin/md5sum --version | head -n1
/usr/bin/tee --version | head -n1
/usr/bin/bash --version | head -n1
doppler --version
gh --version | head -n1
```

Expected: one version line each, curl at 7.84 or later, jq at 1.7 or later (the wrapper reads jq's exit
5 as an input parse error; CTO ruling S-2) and bash at 5 or later. A missing or older tool
stops here.

Doppler supports `--no-fallback`:

```bash
doppler run --help | grep -c -- '--no-fallback'
```

Expected: `1` or more. `0` stops here: upgrade the CLI first.

Doppler login and access to `soleur-infra-privileged`:

```bash
doppler me --json | jq -r '.type'
doppler configs -p soleur-infra-privileged --json | jq -r '.[].name'
```

Expected: the first prints the owner's personal CLI token type (not a service token; a service token
cannot create configs). The second prints only `prd`. Write access is proven by the owner's first write,
the config create in step 5. If that fails, nothing has happened yet: stop and fix access.

GitHub login:

```bash
gh auth status
```

Expected: logged in to github.com, with `repo` and `workflow` scopes.

The environment approver. List the required reviewers of `web-platform-infra-apply`:

```bash
gh api repos/jikig-ai/soleur/environments/web-platform-infra-apply --jq '.protection_rules[] | select(.type == "required_reviewers") | .reviewers[].reviewer.login'
```

Expected: at least one login. That person confirms in the session, in writing, that they are reachable for
the whole window: from the revoke until a post-merge `verdict=ok` or a completed Rollback ending.

The wrapper's own table of modes:

```bash
/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh --help
```

Expected: a table of mode, config, exact command and expected output. No credential is loaded.

Workstation clock:

```bash
date -u +%Y-%m-%dT%H:%M:%SZ
```

Expected: within a few seconds of real UTC. A `reason=clock` from a probe later means the clock drifted;
`reason=date-unreadable` means R2 sent no readable `Date` header (or curl is too old) and is never read as
`refused`.

The heartbeat reads `up` and not paused: run the [Heartbeat read](#heartbeat-read). Expected:
`heartbeat status=up paused=false`.

### Heartbeat read

`soleur-git-data-prd` is the heartbeat that counts. `soleur-git-data-host-prd` does not: it is born paused
(`plugins/soleur/lib/heartbeat-manifest.ts`) unless a live read shows it armed. The token is
`BETTERSTACK_API_TOKEN_READONLY` from `soleur/prd_terraform`. It reaches curl through
`scripts/lib/bearer-curl.sh`, so it never sits in argv.

```bash
( set -o pipefail; doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN_READONLY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'source scripts/lib/bearer-curl.sh && bc_curl heartbeat-read "Authorization:Bearer :BETTERSTACK_API_TOKEN_READONLY" -- -sS --fail --max-time 30 "https://uptime.betterstack.com/api/v2/heartbeats?per_page=250"' | /usr/bin/jq -r '(.data[] | select(.attributes.name == "soleur-git-data-prd") | "heartbeat status=\(.attributes.status) paused=\(.attributes.paused)"), "next_page=\(.pagination.next // "none")"' )
```

Expected: `heartbeat status=up paused=false` and `next_page=none`. No `heartbeat` line with a
`next_page` URL: add `&page=2` and read again. A non-zero exit, no `next_page` line, or no `heartbeat`
line with `next_page=none` (the heartbeat was renamed or deleted): the heartbeat is **unreadable**
(record `status=unreadable`), which is an abort trigger like `down`, never `up`. `SOLEUR_CREDENTIAL_REFUSED`: the token is missing or malformed in
Doppler. Any status other than `up`, or `paused=true`: an abort trigger (see the direction rule above).

Secondary read, for runs of the cutover workflow inside the window:

```bash
gh run list --workflow git-data-cutover.yml --limit 5 --json databaseId,status,conclusion,createdAt
```

### Owner paste lines

The values are the dashboard's **S3 Access Key ID** and **Secret Access Key** shown once after the mint.
They are **not** the API token value. Paste them only into these commands, never into a chat or a session
transcript.

Each line names the key it expects, reads the value with the shell's silent `read -rs` (nothing is
echoed), writes nothing and prints `REFUSED` unless the value has the shape of that key (32 lowercase hex
characters for an access key id, 64 for a secret; so a swapped pair or stray text is never stored), and
pipes it to Doppler's stdin (documented: `cat <file> | doppler secrets set NAME`). Copy one block at a time
(never several lines at once: a multi-line paste would feed the next line to `read` as the value), press
Enter, paste the value at the prompt, press Enter. `REFUSED`: run that block again. The value never enters argv, shell history, the screen or the
terminal's scrollback, and `unset v` drops it from the shell (CTO ruling R-7, 2026-12-13). Do not use a `!` prefix or any other paste path that sends text through the agent's session.
Do not put the value on the command line. The `> /dev/null` drops the CLI's table of the config's secrets.

Branch config (step 5), four lines:

```bash
IFS= read -rsp 'GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID: ' v; echo; if [[ "$v" =~ ^[0-9a-f]{32}$ ]]; then printf '%s' "$v" | doppler secrets set GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd_r2_move_13199 --silent > /dev/null; else echo REFUSED; fi; unset v
```

```bash
IFS= read -rsp 'GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY: ' v; echo; if [[ "$v" =~ ^[0-9a-f]{64}$ ]]; then printf '%s' "$v" | doppler secrets set GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd_r2_move_13199 --silent > /dev/null; else echo REFUSED; fi; unset v
```

```bash
IFS= read -rsp 'R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID: ' v; echo; if [[ "$v" =~ ^[0-9a-f]{32}$ ]]; then printf '%s' "$v" | doppler secrets set R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID -p soleur-infra-privileged -c prd_r2_move_13199 --silent > /dev/null; else echo REFUSED; fi; unset v
```

```bash
IFS= read -rsp 'R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY: ' v; echo; if [[ "$v" =~ ^[0-9a-f]{64}$ ]]; then printf '%s' "$v" | doppler secrets set R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd_r2_move_13199 --silent > /dev/null; else echo REFUSED; fi; unset v
```

The first two take the new Soleur Object Read & Write pair. The last two take the temporary legacy Object
Read pair.

After each paste, read back a shape match only (never the value):

```bash
doppler secrets get <NAME> -p soleur-infra-privileged -c <config> --plain | grep -cE '^[0-9a-f]{32}$'
```

Use `{64}` for a secret access key. Expected: `1`. `0`: paste that block again. (A shape match, not a
byte count, so a trailing newline in `--plain` output cannot change the result.)

`prd` overwrite (step 11, or the rollback restore), two lines back to back:

```bash
IFS= read -rsp 'GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID: ' v; echo; if [[ "$v" =~ ^[0-9a-f]{32}$ ]]; then printf '%s' "$v" | doppler secrets set GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --silent > /dev/null; else echo REFUSED; fi; unset v
```

```bash
IFS= read -rsp 'GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY: ' v; echo; if [[ "$v" =~ ^[0-9a-f]{64}$ ]]; then printf '%s' "$v" | doppler secrets set GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --silent > /dev/null; else echo REFUSED; fi; unset v
```

Read back both shape matches as above (`-c prd`). At step 11 both take the new Soleur pair. On the rollback restore both take the fresh legacy Object Read &
Write pair. A half-done overwrite (id and secret from two pairs) fails the next `state-meta` with
`error code=403`.

### Progress comments

#13199 is a **public** issue. After each step the agent posts one progress comment. It is built only from
fields that match the patterns below. Never paste raw wrapper output, a Doppler listing or a log excerpt.
An error body can carry a full access key id.

Each field must match its extended regular expression, quoted in full:

- `step`: `^(([0-9]|1[0-6])[ab]?|R0|RB[1-7][ab]?|RE[1-5])$` (`R0` is the Rollback disarm preamble, `RB<n>`
  item n of the `before-boundary` branch, `RE<n>` item n of the common ending)
- `verdict`: `^(open|refused|equal|differ|unchanged|empty|absent|validated|copied|verified|delete-allowed|deleted|before-boundary|after-boundary|unknown|STILL-OPEN|UNEXPECTED-REFUSED|UNEXPECTED-OPEN|ok|resumed|error|fingerprint=equal|fingerprint=DIFFER|fingerprint=unreadable|heartbeat-unreadable|log-unreadable)$`
  (the wrapper's verdict words from `say`, plus the runbook's own reads). The verdict of a wrapper line is
  its first word that matches this pattern: `sha256 differ` and `listing differ side=soleur` are `differ`;
  the label words `loaded`, `listing`, `put`, `sha256`, `lineage`, `serial`, `inventory`, `pii` and `manifest` are never verdicts.
  A `pii` line's verdict is its `count`; an `inventory` line is reported by its fields. A
  `SOLEUR_CREDENTIAL_REFUSED` line is `verdict=error` with `cred_reason`; a `SOLEUR_OUTPUT_REFUSED` line
  (exit 2) or a `[FATAL]` line (exit 78) is `verdict=error` with no other field.
- `code`: `^[0-9]{3}$`
- `reason`: `^(usage|misfit|credential-missing|key-prefix|test-seam|legacy-listing|destination-not-empty|malformed-listing|hash-shape|transfer|size|etag|state|validator|clock|control|destination-changed|not-newer|equal-sha256|lineage-differs|destination-newer|state-unreadable|delete-incomplete|date-unreadable|destination-invalid|unknown-key|tenant-present)$`
  (exactly the wrapper's `SAY_REASONS`)
- `side`: `^(soleur|legacy)$`
- `cred_reason`: `^(control_char|token_shape)$`
- `r2code`: `^[A-Za-z]{1,64}$`
- `bytes`: `^[0-9]{1,15}$`
- `index`: `^[0-9]{1,3}$` (P4 shared group: 1-9 the copy set, 10 the excluded key, 11 the native key; a key name is never posted)
- `count`: `^[0-9]{1,6}$`
- `manifest`: `^[0-9a-f]{64}$`
- `instances`: `^[0-9]{1,9}$`
- `outputs`: `^[0-9]{1,9}$` (P4 inventory only; step 0 requires 0 at indices 3, 4 and 5, CTO DIG-1)
- `group`: `^(privileged|shared)$`
- `key_class`: `^(root|excluded|native)$`
- `author`: `^[A-Za-z0-9-]{1,39}$` (the GitHub login the session posts from; step 1's comment carries it)
- `utc`: `^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$`
- `heartbeat`: `^(up|down|pending|paused|maintenance|validating|unreadable)$`, and `^paused=(true|false)$`
- key id prefix: `^[0-9a-f]{8}$`
- `sha256`: `^[0-9a-f]{64}$`
- `serial`: `^[0-9]+$`
- `lineage`: `^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`
- ETag: `^[0-9a-f]{32}(-[0-9]{1,5})?$` (the wrapper's shape)
- account id: exactly one of the two ids in the account table above
- run URL: `^https://github\.com/jikig-ai/soleur/actions/runs/[0-9]+$`

A field that does not match is left out and the comment says `field withheld`.

Comment body:

```text
<!-- r2-move-13199-progress -->
step=<step> verdict=<verdict> utc=<utc>
heartbeat soleur-git-data-prd status=<status> paused=<true|false>
<only the matched fields this step produced, one per line, name=value>
```

Post it:

```bash
gh issue comment 13199 --body-file <comment-file>
```

### The steps

Each step: the command, what it must print, and what to do if it does not.

#### Step 1: file the T+30 deletion issue

The agent files it before the fence. No go is needed. The body (plan B10) carries: the date rule (T+30
from the post-merge dispatch, filled in from the receipt); its own mint (temporary legacy Object Read &
Write, TTL 1 day); the delete command; the verification (`list-type=2` key count 0); the owner go; the
Rollback recovery path for the then single copy; and the gate (the Q6 rebuild rehearsed against a local
scratch state with a zero-change plan and a fingerprint equal to
`apps/web-platform/infra/git-data-root-key.fingerprint`, and the Soleur bucket's lifecycle re-read
with no delete-objects or storage-class rule: empty, or exactly the default multipart-abort rule recorded at P3;
CTO D9 as amended). It also names the P7 retirement of `scripts/r2-state-move.sh` and
`plugins/soleur/test/r2-state-move.test.sh`: they hold the legacy host by design (ruling R1), and the shrink
census does not see curl access, so no test flags them once the census is deleted. The milestone comes
from `knowledge-base/product/roadmap.md`.

```bash
gh issue create --title "Delete the legacy copy of the git-data root-key state (T+30 after #13199 P3)" --body-file <body-file> --milestone "<milestone from roadmap.md>"
```

Expected: an issue URL. Record its number. The merge go (step 15) cites it. The step 1 progress comment
also carries `author=<login>` from `gh api user --jq .login`.

#### Step 2: baseline dispatch from main (hold)

```bash
git ls-remote origin refs/heads/main
date -u +%Y-%m-%dT%H:%M:%SZ
gh workflow run apply-git-data-root-key.yml --ref main -f confirm=APPLY-GIT-DATA-ROOT-KEY
gh run list --workflow apply-git-data-root-key.yml --branch main --event workflow_dispatch --limit 5 --json databaseId,headSha,status,url,createdAt
gh run watch <run_id> --exit-status
```

The first two lines record the `main` head and `<dispatch_utc>`, before the dispatch. `<run_id>` is the
run whose `createdAt` is at or after `<dispatch_utc>` and whose `headSha` is that head; never take the
first row on trust, another dispatch may have landed. A new run can take a few seconds to be listed:
repeat the `gh run list` line (an until-loop, 10 s apart, at most 2 minutes) until such a row appears. `gh run watch` outlasts a foreground tool
call: the agent watches it in the background (Monitor or an until-loop) and reads its exit status.

The owner approves the `web-platform-infra-apply` environment review for this run.

Expected, from the [Observability reads](#observability-reads): `git_data_root_state=privileged`,
`verdict=ok`, zero `change` lines, and the [Fingerprint check](#fingerprint-check) prints
`fingerprint=equal`. The endpoint notice is not in this run yet (it ships with #14068).

Failure: any `change` line stops the cutover for a new CTO ruling. Any other non-green result stops it too;
nothing has changed yet.

#### Step 3: readiness

All of these hold before step 4:

- The Soleur account billing profile names Jikigai, France. The Class R line reads `Checked:`.
- B8 (the legal records) is written.
- The three bucket-posture reads are `Checked:`: managed r2.dev domain disabled, zero custom domains, and no
  lifecycle rule that deletes or transitions objects on the Soleur bucket `soleur-terraform-state-privileged`
  (only Cloudflare's default multipart-abort rule allowed). The same lifecycle read of the legacy bucket is
  `Checked:` too, since the rollback copy must survive until T+30 (CTO D9 as amended, 2026-12-13).
- The KB artifacts are archived (`archive-commit-check` passes) and their links fixed, so the merge at
  step 15 needs no new commit inside the window.
- The PR is ready, every required check is green, it is `CLEAN` on the current head, and nothing is armed
  to merge it. Readying uses `gh pr ready 14068` only and never arms `--auto`; arming waits for step 15's
  go (a recorded deviation from wg-after-marking-a-pr-ready-run-gh-pr-merge, CTO ruling Q-I).

```bash
gh pr view 14068 --json isDraft,mergeStateStatus,headRefOid,autoMergeRequest,state
gh pr checks 14068 --required
```

Expected: `"isDraft":false`, `"mergeStateStatus":"CLEAN"`, `"autoMergeRequest":null`, `"state":"OPEN"`, and
`gh pr checks` exits 0 with every required check passing. Failure: fix the PR first (an armed auto-merge
is disarmed with `gh pr merge 14068 --disable-auto`). Do not mint. `"state":"MERGED"` here means the PR
merged outside step 15 before any mint: stop the cutover, revert it on its own go and wait for the revert
to read `MERGED` (main would otherwise point this root at the Soleur bucket while `prd` holds the legacy
pair). A merged PR cannot merge again, so the change re-lands on a new PR, this runbook's PR number is
updated, and the cutover restarts at step 1. Nothing is minted for #14068.

#### Step 4: owner mints both tokens (reserved)

Immediately before step 5, the owner mints in the dashboard (R2 > Manage API tokens > Create Account API
token):

- on account `66d4f93f7397f196544e9fe84c3557c2`: Object Read & Write on bucket
  `soleur-terraform-state-privileged` only;
- on account `4d5ba6f096b2686fbdd404167dd4e125`: a temporary token with Object Read on bucket
  `soleur-terraform-state-privileged` only, TTL 1 day.

No value is pasted into any session. Record the mint time (UTC) in the progress comment. Abort at 20 hours
after it.

Class R, in the same sitting, before step 6 (CTO rulings Q-B and Q-C, 2026-12-13). The owner quotes, by
typed text or by navigation in their own signed-in session, only each token's name, permission, bucket and
TTL (never a token id, an access key id or a value; #13199 is public):

- the new Soleur token's row: permission Object Read & Write, bucket `soleur-terraform-state-privileged`
  only. Any wider scope (all buckets, Admin) would hand every Tier-B job, which the loader gives this pair,
  write access to the other Soleur buckets: the owner deletes it and re-mints;
- the temporary legacy token's row: permission Object Read only, bucket `soleur-terraform-state-privileged`
  only, TTL 1 day. Any other permission stops before the copy: the owner deletes it and re-mints. Nothing
  probes this by writing, because the wrapper never writes to the legacy host;
- the legacy account's R2 API token list. Any token that can write this bucket, other than the O8 pair
  (revoked at step 8) and `CF_API_TOKEN_R2`, stops the fence for a CTO ruling. Do not revoke it ad hoc.

#### Step 5: branch config, keys and checks

First read the `prd` service-token list so step 5 can compare it:

```bash
doppler configs tokens -p soleur-infra-privileged -c prd --json | jq -r '.[].slug'
```

Keep the output in the session only. It is not posted.

The owner creates the empty branch config (reserved):

```bash
doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged
```

Class R, before any key is set:

```bash
doppler configs tokens -p soleur-infra-privileged -c prd_r2_move_13199 --json | jq 'length'
doppler configs tokens -p soleur-infra-privileged -c prd --json | jq -r '.[].slug'
```

Expected: `0`, then the same list read before the create. Failure: delete the config and take the
[before-revoke rollback](#before-the-revoke-steps-4-to-7).

The owner sets the four keys with the [branch-config paste lines](#owner-paste-lines). Then, Class R:

```bash
doppler secrets -p soleur-infra-privileged -c prd_r2_move_13199 --only-names
```

Expected: the listing contains `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID`,
`GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY`, `R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID` and
`R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY`. Failure: the owner sets the missing key.

**5a. Key prefixes** (branch config, no request):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh key-prefixes --group privileged
```

Expected: two different 8-character prefixes. The first is `<new_key_prefix>`; the second is the legacy
read prefix. Failure: equal prefixes or exit 2 means a key went into the wrong slot; the owner re-sets it.

**5b. Control** (`prd`, before the copy):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group privileged --expect open --reject-key-prefix <new_key_prefix>
```

Expected: `open` and `<old_key_prefix>`. Record `<old_key_prefix>`. This `open` is the positive control for
step 9. Failure: `UNEXPECTED-REFUSED` means the old pair already fails; exit 2 means `prd` already holds
the new pair. Stop and take the before-revoke rollback.

#### Step 6: disable the writer, then copy and prove (one go)

Gate: no in-flight run of the writer.

```bash
gh run list --workflow apply-git-data-root-key.yml --limit 20 --json databaseId,status --jq '[.[] | select(.status != "completed")] | length'
```

Expected: `0`. Then, in order:

```bash
gh workflow disable apply-git-data-root-key.yml
gh run list --workflow apply-git-data-root-key.yml --limit 20 --json databaseId,status --jq '[.[] | select(.status != "completed")] | length'
date -u +%Y-%m-%dT%H:%M:%SZ
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh copy-and-prove --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>
```

The gate is read a second time after the disable, because a run dispatched between the first read and
the disable would otherwise go unseen. It must print `0` again. Anything else: stop before the `date`
line, run no copy, and get a CTO ruling.

Expected: every limb `equal`, the Soleur listing is exactly the key set, the legacy listing is unchanged,
and the last line is `copied sha256=<hex> serial=<n> lineage=<id> new_key_prefix=<8> etag=<etag>`. Record
`copy_started` (the `date` line, taken just before the copy), the SHA-256, serial, lineage, `bytes` (from
`validated bytes=`), the legacy ETag (from `listing ok side=legacy`) and the Soleur ETag (from `copied`)
for the receipt; the step 6 progress comment carries them all.

Failure: on `error code=412` or exit 2 after a `validated` line, run `verify` (step 10's command) with the
`sha256=` from the `validated` line as `<hex>`; `verify` prints the serial and lineage the later steps need.
`equal` on every limb continues at step 7. No `validated` line means this run copied nothing: take the
[before-revoke rollback](#before-the-revoke-steps-4-to-7), whose `delete-destination` prints `absent`
when there is no object. Anything else takes the before-revoke rollback.

#### Step 7: pre-revoke check

Re-run step 3's two PR commands and the [Heartbeat read](#heartbeat-read). Expected: `CLEAN`, required
checks green, `"autoMergeRequest":null`, `"state":"OPEN"`, `headRefOid` equal to the value recorded at
step 3 (the step 15 arm line pins it), `heartbeat status=up paused=false`. Failure:
take the before-revoke rollback.

#### Step 8: owner revokes the legacy read/write token (reserved). T0.

The owner deletes (revokes) the O8 read/write token on account `4d5ba6f096b2686fbdd404167dd4e125` whose
token id equals the access key id in `soleur-infra-privileged/prd` `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID`.
Its prefix is `<old_key_prefix>`. Record the UTC time. **T0: the 4-hour window starts.** The owner stays
reachable from now until a post-merge `verdict=ok` or a completed Rollback ending, whichever comes first.

#### Step 9: prove the old pair is refused

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group privileged --expect refused --expect-key-prefix <old_key_prefix> --poll 300
```

It polls for up to 5 minutes: the agent runs it with a 10-minute tool timeout or in the background.
Expected: `refused`. Failure: `STILL-OPEN` means run it once more; if still open, the owner checks in the
dashboard that the token id is gone (diagnostic only: only `refused` from the probe advances).
`error code=403 reason=clock` means fix the workstation clock and re-run; `reason=date-unreadable` is not
`refused` either (see Pre-flight).

#### Step 10: re-verify the copy against the frozen legacy object

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh verify --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex>
```

Expected: `equal` on every limb. Failure on `differ` (hold): delete the destination, then copy again. The
legacy object is frozen now, so the second copy is final and its receipt replaces the first.

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh delete-destination --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>
```

It prints `delete-allowed reason=equal-sha256|not-newer|destination-invalid`, then `listing empty
side=soleur` and `deleted`; or `absent` and `listing empty side=soleur` when there was no object. Then step
6's `date` line and `copy-and-prove` line again, and post `copy_started`, `bytes` and both ETags from
this copy in their own progress comment: they replace step 6's values everywhere, including the R-9
window of the [Rollback](#rollback) dashboard quote. If `delete-destination` refuses or the second copy fails, the
plan reads `state-meta --side soleur`. That mode runs under `prd`, and before step 11 the `prd` pair is the
revoked old one, so it cannot read the Soleur side yet. Stop, post the verdicts, and get a CTO ruling.
`unknown` from any later `state-meta` also goes to a CTO ruling.

#### Step 11: owner overwrites the `prd` pair (reserved)

After `verify` prints `equal`, the owner overwrites `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID` and
`GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY` together in `soleur-infra-privileged/prd` with the new Soleur
pair, using the [`prd` paste lines](#owner-paste-lines).

Record the overwrite time from the Doppler activity log (`doppler activity --json`), not from memory: it
logs one `Modified secrets in prd` entry per key. The P3 receipt's `prd overwrite (UTC): 2026-12-13T23:01:30Z`
is approximate (inside the window between step 10's `equal`, 23:00:53Z, and step 12's read, 23:01:58Z); the
activity log shows the two keys written at 23:01:45.847Z and 23:01:46.750Z.

#### Step 12: prove the new pair cannot reach the legacy account

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group privileged --expect refused --expect-key-prefix <new_key_prefix> --positive-control soleur
```

Expected: `refused`. The values an old-SHA run would load cannot reach the legacy account, and the same
pair reads the Soleur host. Failure: exit 2 on the prefix means the overwrite did not land; the owner
repeats step 11. A Soleur control that is not 200 means the new pair is wrong; the owner repeats step 11.

#### Step 13: prove the new `prd` pair reads the new object

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --group privileged --side soleur --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>
```

Expected: `before-boundary etag=<etag>`, with `<etag>` equal to the Soleur ETag recorded at step 6 (or at
step 10's re-copy). Failure: `error code=403` means a half-done overwrite; the owner repeats step 11.
`unknown` goes to a CTO ruling.

#### Step 14: remove the temporary credentials

The owner deletes the temporary legacy Object Read token in the legacy account dashboard (reserved). Then
the agent, on its go:

```bash
doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes
doppler configs -p soleur-infra-privileged --json | jq -r '.[].name'
doppler run clean --dry-run --all
doppler run clean --all
```

Expected: the listing prints only `prd`. `doppler run clean` cannot pick one project, so `--all` removes
every fallback file on the workstation. That is safe: fallback files are a cache and the next online run
rebuilds them. The dry run does not list nothing: `--no-fallback` stops this runbook's own lines from
writing fallback files, but `--all` covers every project on the workstation, so it lists the fallback files
other projects left behind (about 200 in the P3 run, 2026-12-13). Read the dry run for any path naming
`soleur-infra-privileged` or `prd_r2_move_13199`; a non-empty list of other projects' files is expected.

#### Step 15: merge, enable, dispatch (one go)

One go names all of it, run in order. Each item stops the chain on an unexpected result. The go cites the
T+30 deletion issue number from step 1. Cut: if the PR is not `MERGED` by T0+2h30, armed or not, take the
rollback.

**Merged early.** If `gh pr view 14068 --json state,mergeCommit` already reads `MERGED` (a merge outside
this go), with no abort trigger, continue forward: confirm the merge SHA and start at item 3. On any
rollback instead, revert the merge on its own go and wait for the revert to read `MERGED` before
`gh workflow enable`.

1. Arm the merge (CTO ruling R-2, 2026-12-13). Only after every `Operator-reserved:` hold has the
   owner's done-evidence in a progress comment and every `Operator-authorizes:` hold has had its go (read
   the holds from the archived plan with `git show origin/main:<plan path>` or from the PR head, never by
   skipping them), and after soleur:ship's review-evidence arm check passes, run the one line this go names:
   `gh pr merge 14068 --squash --auto --match-head-commit <head_sha>`, where `<head_sha>` is step 3's
   `headRefOid`. The session-hold hook honours a go given after a push only with `--match-head-commit`.
2. Wait for the merge:

   ```bash
   gh pr view 14068 --json state,mergeCommit
   ```

   Read `state`, `autoMergeRequest` and `mergeQueueEntry` with the R-10 GraphQL read in
   [Rollback](#rollback), repeating (an until-loop, 60 s apart) until one of: `"state":"MERGED"` with a
   merge commit SHA (go on); `"state":"CLOSED"`, or `OPEN` with `autoMergeRequest` and `mergeQueueEntry`
   both null (the queue ejected it: take the rollback); or the T0+2h30 cut. `OPEN` with either field set
   while the checks run is not an unexpected result. Arming `--auto` is not a merge.

3. Enable and dispatch:

   ```bash
   date -u +%Y-%m-%dT%H:%M:%SZ
   gh workflow enable apply-git-data-root-key.yml
   gh workflow run apply-git-data-root-key.yml --ref main -f confirm=APPLY-GIT-DATA-ROOT-KEY
   gh run list --workflow apply-git-data-root-key.yml --branch main --event workflow_dispatch --limit 5 --json databaseId,headSha,status,url,createdAt
   ```

   Take the run created at or after the recorded `<dispatch_utc>`, repeating the list line until it
   appears (as in step 2). Accept the run only if all of these hold (CTO ruling S-1, 2026-12-13): (1) its event is
   `workflow_dispatch` on `main`, created at or after `<dispatch_utc>`; (2) after `git fetch origin main`,
   `git merge-base --is-ancestor <merge> <headSha>` exits 0; (3) `git diff --name-only <merge> <headSha>`
   lists no path starting with `apps/web-platform/infra/git-data-root-key` (no trailing slash, so it also
   covers the `.fingerprint` and `.test.sh` files), `.github/actions/` or
   `.github/workflows/apply-git-data-root-key.yml`. If a SHA does not resolve, a command exits non-zero, or
   any of these paths is listed: stop, do not approve the environment review, and get a ruling before any
   rollback. Record `<merge>`, `<headSha>` and the empty diff for the receipt. (The tip of `main` moves
   when the merge queue batches PRs or another PR lands; an exact match would fail a correct merge.)

4. The owner approves the `web-platform-infra-apply` environment review for that run and stays reachable
   until `verdict=ok`.
5. Re-check the acceptance rule of item 3 on the run's own `headSha`, then watch it:

   ```bash
   gh run view <id> --json headSha,event,headBranch,createdAt
   git fetch origin main
   git merge-base --is-ancestor <merge> <headSha>; echo "ancestor_rc=$?"
   git diff --name-only <merge> <headSha> | grep -E '^(apps/web-platform/infra/git-data-root-key|\.github/actions/|\.github/workflows/apply-git-data-root-key\.yml)' || echo none
   gh run watch <id> --exit-status
   ```

   Expected: `ancestor_rc=0` and `none`.

   The agent watches in the background (Monitor or an until-loop on `gh run view <id> --json status`), as
   in step 2.

Expected, from the [Observability reads](#observability-reads):
`git_data_root_state_endpoint=66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`,
`git_data_root_state=privileged`, `verdict=ok`, zero `change` lines, and `fingerprint=equal`.
**The window closes at `verdict=ok`.**

Failure: an init auth error or a `headSha` that is not the merge commit stops the chain; read
`state-meta` and take the matching [Rollback](#rollback) branch.
`::warning::git_data_root_state_endpoint_unreadable` alone is not a failure: record it in the receipt and
file a follow-up for the read.

#### Step 16: final state read and receipt

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --group privileged --side soleur --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>
```

Expected: `before-boundary` or `after-boundary`. Then post the [Receipt](#receipt) on #13199.

### Resume mid-window

A new session rebuilds the current step from the #13199 progress comments, then confirms it with reads.

1. Read the latest progress comment:

   ```bash
   gh issue view 13199 --json comments | jq --arg me "$(gh api user --jq .login)" '[.comments[] | select(.author.login == $me and (.body | startswith("<!-- r2-move-13199-progress -->")))] | last // error("no progress comment by this login")'
   ```

   The filter keeps only comments by the login this session runs as, which is the login every progress
   comment is posted from (the step 1 comment records it as `author=`). #13199 is public: a comment from
   any other account that carries the marker is ignored. An error (no comment by this login) means stop
   and check the login, never "start at step 1".

2. Find T0 (the step 8 comment) and the time left in the 4-hour window. If the window has run out, go to
   [Rollback](#rollback).
3. Confirm the state with reads that change nothing:
   - which configs exist: `doppler configs -p soleur-infra-privileged --json | jq -r '.[].name'`
     (`prd_r2_move_13199` present means step 14 has not run);
   - whether the writer is disabled:

     ```bash
     gh workflow list --all --json path,state --jq '.[] | select(.path | endswith("apply-git-data-root-key.yml")) | .state'
     ```

   - whether #14068 merged: `gh pr view 14068 --json state,mergeCommit`;
   - the heartbeat: the [Heartbeat read](#heartbeat-read).
4. Re-run the last step's read-only check (its probe, `verify` or `state-meta`) before the next act. A
   recorded `equal` or `before-boundary` older than the last write act does not count.
5. Post a progress comment that says `resumed` with the step you resume at.

### Receipt

Post on #13199 after step 16. Every field matches its pattern in [Progress comments](#progress-comments).

```text
<!-- r2-move-13199-receipt -->
## #13199 P3 receipt: git-data root-key state moved to the Soleur account

- Object: soleur-terraform-state-privileged/web-platform/git-data-root-key/terraform.tfstate
- Legacy account: 4d5ba6f096b2686fbdd404167dd4e125
- Soleur account: 66d4f93f7397f196544e9fe84c3557c2
- Old key id prefix (revoked): <old_key_prefix>
- New key id prefix (prd): <new_key_prefix>
- Copied SHA-256: <hex>
- Bytes: <bytes>
- Serial: <n>
- Lineage: <id>
- Legacy ETag: <etag>
- Soleur ETag: <etag>
- Baseline run: https://github.com/jikig-ai/soleur/actions/runs/<run_id>
- Post-merge run: https://github.com/jikig-ai/soleur/actions/runs/<run_id>
- Post-merge run headSha: <sha> (merge commit <sha> is its ancestor; diff over the run's files: empty)
- Post-merge endpoint: 66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com
- Fingerprint check: equal
- Final state-meta: before-boundary | after-boundary
- Operator: <github login of the owner>
- Mint (UTC): <utc>
- T0 revoke (UTC): <utc>
- Copy started (UTC): <utc>
- prd overwrite (UTC): <utc>
- Merge (UTC): <utc>
- verdict=ok (UTC): <utc>
- T+30 deletion issue: #<number>
```

### Fingerprint check

The workflow's own fingerprint step compares state with the Hetzner key object, not with the anchor file.
So diff the run's `git_data_root_key_fingerprint=` log line against
`apps/web-platform/infra/git-data-root-key.fingerprint` and record the result.

```bash
fp="$(gh run view <run_id> --log | grep -oE 'Z git_data_root_key_fingerprint=SHA256:[A-Za-z0-9+/]{43}' | sed -n '1s/^Z git_data_root_key_fingerprint=//p')"; anchor="$(cat apps/web-platform/infra/git-data-root-key.fingerprint 2>/dev/null)"; if [[ ! "$fp" =~ ^SHA256:[A-Za-z0-9+/]{43}$ || ! "$anchor" =~ ^SHA256:[A-Za-z0-9+/]{43}$ ]]; then echo fingerprint=unreadable; elif [ "$fp" = "$anchor" ]; then echo fingerprint=equal; else echo fingerprint=DIFFER; fi
```

Expected: `fingerprint=equal`. `fingerprint=DIFFER` stops the cutover. `fingerprint=unreadable` (the log
could not be read or carries no fingerprint line, or the anchor file was not found because the command
ran outside the checkout root) is not a result: re-read the log; it never counts as
`equal`. Do not
re-anchor. Follow the ADR-220 breach-triage trigger.

### Observability reads

The run log holds every signal. Filter it to the lines that matter. The anchor (the timestamp's final `Z`, then one space) matches only real
output lines (the timestamp ends in `Z`); the echoed script body does not match.

```bash
gh run view <run_id> --log | grep -E 'Z (verdict=|change )|##\[(notice|warning)\].*git_data_root_state|##\[error\]' | cut -c1-400
```

Read from it:

- `git_data_root_state_endpoint=<host>`: the endpoint Terraform configured (after #14068). Expected after
  the merge: `66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`. `git_data_root_state_endpoint_unreadable`
  is a warning, not a failure.
- `git_data_root_state=privileged`: the loader resolved the privileged bucket name. The name is the same on
  both accounts, so this alone never tells the account.
- `verdict=ok`: the allowlist accepted the plan.
- `change <address> <actions>`: one line per resource the plan changes. Expected: none.
- `##[error]`: any error annotation. Expected: none.

Count the change lines, proving the log was read:

```bash
log="$(gh run view <run_id> --log)"; v="$(grep -oE 'Z verdict=[a-z_]+|##\[error\][^ ]*verdict=[a-z_]+' <<<"$log" | sed -n '1s/.*verdict=//p')"; if [ -z "$log" ] || [ -z "$v" ]; then echo log-unreadable; else echo "verdict=$v changes=$(grep -cE 'Z change ' <<<"$log" || true)"; fi
```

Expected: `verdict=ok changes=0`. Any other verdict (a refused plan, or a loader refusal before any plan)
or any change line: stop for a CTO ruling. `log-unreadable` (no log, or
no verdict line of either kind in it) is not a count: re-read; it never
counts as zero change lines. Non-success runs also email ops through the workflow's notify job.

### Rollback

Every branch starts by taking away any armed merge (CTO ruling R-10, 2026-12-13; this repository uses a
merge queue):

```bash
gh pr merge 14068 --disable-auto
gh api graphql -f query='query { repository(owner: "jikig-ai", name: "soleur") { pullRequest(number: 14068) { id state autoMergeRequest { enabledAt } mergeQueueEntry { id } } } }'
```

If `mergeQueueEntry` is not null, take the PR out of the queue with the pull request's node id
(`pullRequest.id` from the same read, not the queue entry's id); if the session-hold hook refuses it, the
owner gives a go on that exact command:

```bash
gh api graphql -f query='mutation($id: ID!) { dequeuePullRequest(input: {id: $id}) { clientMutationId } }' -f id=<pullRequest.id>
```

Repeat the read (30 s apart, at most 10 minutes; one more dequeue if the entry is still there after the
first read) until it shows `"state":"OPEN"` with `autoMergeRequest` and `mergeQueueEntry` both null, or
`"state":"MERGED"`. `MERGED`: disable the workflow first if step 15 enabled it, then run the branch's own
revert item in its order ([Reverting the merge](#reverting-the-merge)). An unreadable answer never counts
as `OPEN`. Still queued after 10 minutes: stop for a CTO ruling.

Every branch ends, in order:

1. `delete-destination` while the branch config holds both pairs (through step 14):

   ```bash
   doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh delete-destination --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>
   ```

   It prints `deleted` after a delete, or `absent` when the copy never landed. If it refuses, stop, post
   the verdict and get a CTO ruling; never delete the token or the config past a refusal. After step 14 the owner
   deletes the copy object `soleur-terraform-state-privileged/web-platform/git-data-root-key/terraform.tfstate`
   in the Soleur dashboard instead (reserved), only in the order given in the
   [`before-boundary` branch](#after-the-revoke-state-meta---side-soleur-prints-before-boundary) and only
   after the owner's typed quote of three things (CTO ruling R-9, 2026-12-13): the account id the
   dashboard shows, `66d4f93f7397f196544e9fe84c3557c2` (bucket, key, ETag and size are identical on both
   accounts, so the id is what tells them apart); the object's ETag equal to the recorded Soleur ETag, or
   its size equal to the recorded `bytes` when no ETag is shown; and its upload time, converted to UTC (the
   dashboard shows the browser's time zone, possibly to the minute), inside [`copy_started` minus one
   minute, the time of the progress comment that recorded the copy plus one minute]. A time at or after `copy_started` is what excludes
   the legacy object. Anything outside: stop for a CTO ruling. After the delete, and before the Soleur
   token goes, the legacy read of the `before-boundary` branch item 4 runs again and must print
   `before-boundary` with the recorded legacy ETag.
2. A Class R Soleur listing reading `KeyCount=0` before the Soleur token goes. `delete-destination` prints
   it itself (`listing empty side=soleur`) after the DELETE or with `absent`. After a dashboard delete, it
   is the owner's typed quote of the bucket's object list reading zero objects, naming the account id the
   dashboard shows, `66d4f93f7397f196544e9fe84c3557c2`.
3. The owner deletes the new Soleur Object Read & Write token on account
   `66d4f93f7397f196544e9fe84c3557c2` (reserved).
4. Unless step 14 already did it, the agent deletes the branch config (its go), then cleans fallback files:

   ```bash
   doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes
   doppler run clean --all
   ```

5. Unless step 14 already did it, the owner deletes the temporary legacy token (reserved).

A rollback that leaves a second copy of the root key or a live token behind is not complete.

#### Before the revoke (steps 4 to 7)

Nothing production-affecting has happened. Run the common ending above. If #14068 merged meanwhile (see
step 15's "Merged early"), revert it on its own go and wait for the revert to read `MERGED`: main would
otherwise point at a Soleur bucket that `prd`'s legacy pair cannot read, and every dispatch would fail.
Then:

```bash
gh workflow enable apply-git-data-root-key.yml
```

#### After the revoke, `state-meta --side soleur` prints `before-boundary`

The Soleur object SHA-256 equals the copy receipt, even after a dispatch, because a zero-change apply may
skip the state write. The legacy object is still current. Keep the workflow disabled throughout.

1. If step 15 enabled it: `gh workflow disable apply-git-data-root-key.yml`.
1a. Gate: no in-flight run of the writer (step 6's `gh run list ... | length` reads `0`).
1b. While `prd` still holds the Soleur pair, re-read the Soleur side (CTO ruling Q-A, 2026-12-13):

   ```bash
   doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --group privileged --side soleur --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>
   ```

   It must print `before-boundary etag=<etag>` with the recorded Soleur ETag. `after-boundary` takes the
   `after-boundary` branch. `before-boundary` with another ETag, or `unknown`, stops for a CTO ruling. An
   `error` line (for example `error code=403` from a half-done overwrite) is never `after-boundary`: the
   owner repeats step 11 and the read runs again. (Before step 11 `prd` holds the revoked pair, so this read
   is not possible: the copy is then deleted by `delete-destination` in the common ending, which re-reads
   both sides itself.)
2. The owner mints a fresh legacy Object Read & Write token on `soleur-terraform-state-privileged` (reserved).
3. The owner restores it into `prd` with the [`prd` paste lines](#owner-paste-lines) (reserved). Its key id
   prefix is `<restored_key_prefix>`.
4. Read the legacy side under `prd`:

   ```bash
   doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --group privileged --side legacy --expect-key-prefix <restored_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>
   ```

   It must print `before-boundary` (legacy SHA-256 equal to the copy receipt). The legacy-account
   `CF_API_TOKEN_R2` is an S3 write path to that bucket, so this is checked, not assumed. Anything else:
   stop for a CTO ruling.
5. Run the common ending. Once item 3 has replaced the Soleur pair in `prd` and the branch config is
   deleted (step 14, or the common ending's item 4), no Doppler config and no workflow holds a Soleur
   write pair, so the only way to write the copy is a new owner mint (the residual ruling D1 accepted);
   until then the workflow stays disabled, and the owner's quote in the common ending is a second check,
   not the guard.
6. If the merge landed, revert it on its own go and wait for the revert to read `MERGED` (see
   [Reverting the merge](#reverting-the-merge)).
7. `gh workflow enable apply-git-data-root-key.yml`.

#### `state-meta` prints `after-boundary`

Same lineage, serial greater than the copy. A run wrote the Soleur object. **Fix forward**, per
[shared model](#the-shared-model-p3-to-p7) item 4 (`copy-and-prove` only copies legacy to Soleur).

#### `state-meta` prints `unknown`

Stop and get a new CTO ruling.

#### Host incident inside the window

Forward first when the last read was `equal` or `before-boundary` and the PR is `CLEAN` (see
[Window, abort triggers and direction](#window-abort-triggers-and-direction)). Back only if a forward step
fails.

#### The legacy object

No minted S3 pair reaches it after step 14. The legacy-account `CF_API_TOKEN_R2` can still be turned into
one. Its deletion is gated on a rehearsed rebuild: the T+30 deletion issue first runs the
[state-rebuild path](#recovery-state-rebuild-q6) against a local scratch state. Only on success does the
owner delete the copy, on its own mint and go. If the rehearsal fails, the copy is kept and an ADR-220
rotation follow-up is filed. The legacy bucket's P7 retirement (`removed { destroy = false }`) waits on
this gate.

### Recovery: state rebuild (Q6)

Losing the Soleur object, once the legacy copy is gone, is a state rebuild, not a key rotation. R2 keeps
no versions.

- The private key survives in Doppler `soleur-git-data-root/prd` `GIT_DATA_ROOT_SSH_PRIVATE_KEY`.
- `tls_private_key` has no import (tls 4.3.0). So the `tls_private_key.git_data_root` instance is
  hand-built from the Doppler key and pushed into state with `terraform state push`.
- The hcloud key and the three Doppler resources of the root are imported.
- Only a zero-change plan with a fingerprint equal to `apps/web-platform/infra/git-data-root-key.fingerprint`
  is accepted.
- The exact commands are fixed by the D8 rehearsal in the T+30 deletion issue, against a local scratch
  state, before the legacy copy goes. A production rebuild is its own `Operator-authorizes:` go naming
  those commands.
- A full rotation (ADR-220) is needed only if the Doppler secret is lost too.

### Reverting the merge

A revert of #14068 is the rollback for the merge on the `before-boundary` branch (after the legacy pair is
restored and `state-meta --side legacy` printed `before-boundary`) and on a before-revoke rollback where
the merge landed early. It is its own go, and `gh workflow enable` waits until the revert reads `MERGED`.

- **The shrink census stays green.** `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`, in the
  header paragraph that opens `HOW A PHASE SHRINKS IT.`: "P1_BASELINE and CAPS do
  not change, so a rollback that restores the file and its LIVE line stays green." The live-tree row
  (`live tree: the census is exactly LIVE and LIVE is inside the frozen baseline`) is the check that
  holds. A revert restores `main.tf` with the legacy endpoint and its `LIVE.roots` line together.
- **Legal re-pin.** The revert also restores the legal pages and `apps/web-platform/lib/legal/legal-doc-shas.ts`
  together. If another legal edit merged after #14068, the revert conflicts there: resolve it, re-pin, and
  run `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts`.
- **Runs a revert triggers.** Merging the revert to `main` fires the web-platform release, deploy-docs (the
  legal pages and the plugin docs mirrors change) and a plugin release. It fires no infra apply.
- **Revert simulation result (2026-12-13):** in a scratch detached worktree, `git revert` of the flip
  commit (6da3fc0016) restored the legacy endpoint and its `LIVE.roots` line, and
  `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` stayed green (46 pass, 0 fail).

## P4: the shared state group

The nine shared roots move in one PR (#14137) and one fence (plan: the file ending in `2026-12-14-infra-r2-p4-shared-state-move-plan.md`, archived timestamp-prefixed under `knowledge-base/project/plans/archive/` before P5, `### Cutover sequence`, `## Rollback`; rulings in the feature's `decision-challenges.md`). It follows [The shared model](#the-shared-model-p3-to-p7): fence by revocation, copy and prove, the rollback boundary read by `state-meta`, never repoint. The P3 steps it reuses are cited by number. What is new here: two credential pairs (the Tier-B `TF_STATE_AWS_*` and the Tier-A `AWS_*` read pair), the Soleur-native key `factory-orchestrator/terraform.tfstate` that the copy never touches (CTO P4-27), and two required checks that stay enabled (`apply-sentry-infra.yml` and `apply-rundevoo-infra.yml`, guarded by their skip markers, CTO P4-6).

**The script is the single copy of every expanded command** (CTO P4-18). Each hold below names one command line. For the commands it runs, print them with `--print` (for example `bash scripts/r2-p4-fence.sh copy <old_tfs_prefix> <new_tfs_prefix> --print`); they are not repeated here. Every `Expected:` line below is **Unmeasured until** the step that first prints it. Rewrite it as `Measured: <date>` in the receipt, never in a commit after the branch is frozen.

### P4 bounds, abort triggers and the owner-unreachable rule

These are as the plan states them (`**Bounds:**`, `**Abort triggers:**`, `**Owner unreachable after T0**`). In short: T0 no later than 11:00Z; the PR armed by T0+3h and MERGED by T0+4h30, or the R-10 disarm and Rollback; writers re-enabled by 17:45Z on the forward path. For the whole window, from the disable to the staged enable (and on a rollback, or with the owner unreachable, until the writers are restored), credential rotation through `key-rotate.yml` and `inngest-key-rotate.yml` is unavailable: both are CENSUS writers on the web-platform root. A rotation needed under an incident inside the window is an abort trigger and an owner decision. Any `unknown`, `differ`, `STILL-OPEN`, `UNEXPECTED-REFUSED`, `refused reason=tenant-present`, a non-zero `pii` count, or any plan that creates or replaces a `random_password.*luks*` or touches a `doppler_secret.*luks*` (never applied, CTO P4-22) stops the fence.

### P4 before the fence day

- **P0.** Re-read the #12931 Phase 5 precondition (`git ls-tree -r origin/main --name-only | grep -c cf-account-migration-complete` prints 0) and the latch (`gh api repos/jikig-ai/soleur/actions/variables/GIT_DATA_ROOT_STATE_MIGRATED --jq .value` prints 1).
- **P1.** Run the pre-create read: GET `/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets` through `bc_curl` with `CF_API_TOKEN_R2_SOLEUR`. Stop if `soleur-terraform-state` is listed. Measured: 2026-12-14, three buckets and none of that name. Then the bootstrap hold:

  ```text
  doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'source scripts/lib/bearer-curl.sh && bc_curl r2-bootstrap "Authorization:Bearer :CF_API_TOKEN_R2_SOLEUR" -- -sS --max-time 30 -X POST -H "Content-Type: application/json" --data-raw "{\"name\":\"soleur-terraform-state\",\"locationHint\":\"weur\"}" https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets | jq -c "{success, errors: [.errors[]?.code], name: .result.name, location: .result.location, jurisdiction: .result.jurisdiction}"'
  ```

  Expected: success true, name `soleur-terraform-state`, jurisdiction `default`, location WEUR in the API's casing (Unmeasured until P1). On a 409: stop for a CTO ruling. On a 403-class error: stop; the fallback is the owner's dashboard create with the same name and hint, on its own go. Do not send a `cf-r2-jurisdiction` header: the default jurisdiction is load-bearing, because an `eu` bucket is served on a different S3 host. Then run the readback GET of `/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/soleur-terraform-state`, `GET /user/tokens/verify` (`.result.status` prints `active`; the token is user-owned, so the account-scoped `/accounts/66d4f93f7397f196544e9fe84c3557c2/tokens/verify` answers error 1000 and is not a failure), and `GET /accounts/66d4f93f7397f196544e9fe84c3557c2` (`.result.name` prints `Soleur`). Together they are the account receipt (CLO L1). Then the posture reads, all GET-only: managed domain `enabled: false`, zero custom domains, lifecycle empty or exactly the default multipart-abort rule, zero lock rules, no CORS.
- **P2.** Run the workflow census, the legacy lifecycle read, `TIA_RUN WRAP inventory --group shared --side legacy --pair tier-a`, the rehearsal-root class read, and the LUKS Doppler config-log metadata reads (CTO P4-22). Expected from the inventory: nine root indices, `key_class=excluded` once, zero `unknown`, `pii index=<n> count=0` for every index, and no `tenant-present` line (Unmeasured until P2). Pin only each index's validator class and address, in a reviewed branch commit.
- **P3.** The T+30 deletion issue is #14140.
- **P5.** Mark the PR ready. Do not arm it. Every required check is green except `sentry-destroy-required` and `rundevoo-destroy-required`, each failing at init with the auth refusal.

### P4 fence-day holds

Each hold row is one owner go containing only that command or dashboard act. A row marked **read** needs no go: the agent runs it at once (the plan lists it under `## Class R Checks`). The agent posts a progress comment after each step (fields below).

| Step | Hold (the go names exactly this) or **read** | Expected (Unmeasured until that step) | On anything else |
|---|---|---|---|
| 0 | **read:** the P2 census grep on main at the fence-start SHA: `git grep -n -E 'terraform(\s+-chdir=\S+)?\s+init' <fence-start-sha> -- .github scripts apps plugins/soleur/skills`, `-backend=false` and comment lines dropped | every file is in a plan census class (suite rows `CZ.*`) | stop before any go; update CENSUS and `scripts/r2-p4-fence.sh` first |
| 0 | **read:** `doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh inventory --group shared --side legacy --pair tier-a` | rc 0; the P2 key set and index-to-`key_class` map, every `pii` count 0, no refusal; `outputs=0` at indices 3, 4 and 5 (serials may move) | stop before any go; a non-zero `outputs` at 3-5 goes to a CTO ruling on that index's mapping and the fence does not start that day (CTO DIG-1) |
| 1 | `doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged` | the config is listed; `doppler configs tokens ... \| jq length` prints 0 | stop; before-T0 Rollback |
| 1 | `python3 -I scripts/r2-mint-receive.py TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199` (mint (a), then the token-row quote) | `listen http://127.0.0.1:<port>/<nonce>`, `readback <NAME> len=32`, `readback <NAME> len=64`, last line `ok` | one retry on its own go, then the before-T0 Rollback |
| 1 | `python3 -I scripts/r2-mint-receive.py R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199` (mint (b), TTL 1 day) | as above, last line `ok`; then `BRANCH_RUN WRAP key-prefixes --group shared` prints two different prefixes, the first not `<old_tfs_prefix>` | as above |
| 2 | `bash scripts/r2-p4-fence.sh copy <old_tfs_prefix> <new_tfs_prefix>` | `copied index=<n> ...` for n=1..9, then `copied count=9 manifest=<64 hex>` | in-flight run: watch it, re-run the inventory, fresh go. A refusal after any PUT: the `delete-destination` hold, then one fresh copy |
| 3 (T0) | owner revokes the two legacy tokens (dashboard act) | the owner's typed confirmation | stop; a CTO ruling if only one is revoked |
| 3 | **read:** `bash scripts/r2-p4-fence.sh probe-revoked <old_tfs_prefix> <old_tia_prefix>` | `refused` twice | `STILL-OPEN`: once more, then a dashboard check, then a CTO ruling |
| 4 | **read:** `bash scripts/r2-p4-fence.sh verify <old_tfs_prefix> <new_tfs_prefix> <hex>` | `equal` on every limb, `listing unchanged` | `differ`: `delete-destination`, one fresh copy; a second `differ` needs a CTO ruling |
| 5 | `bash scripts/r2-p4-fence.sh overwrite-prd <old_tfs_prefix> <new_tfs_prefix> <hex>` | verify re-run prints `verified count=9 manifest=<hex>`; write times read from `doppler activity --json` | after-T0 Rollback |
| 5 | `python3 -I scripts/r2-mint-receive.py AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY soleur prd_terraform` (mint (c), then the token-row quote) | last line `ok`; `TIA_RUN WRAP key-prefixes --group shared --pair tier-a` prints `<new_tia_prefix>` | one retry, then the after-T0 Rollback |
| 6 | **read:** `bash scripts/r2-p4-fence.sh probe-cross <new_tfs_prefix> <new_tia_prefix> <receipt-1> ... <receipt-9>` | `refused` twice, `before-boundary` for each index, scope probe refused on `soleur-terraform-state-privileged` | stop |
| 7 | owner deletes the temporary legacy token (dashboard act) | the owner's typed confirmation | stop |
| 7 | `bash scripts/r2-p4-fence.sh teardown-config` | the names-only config listing prints only `prd` | stop |
| 9.1 | through soleur:ship: `gh pr merge 14137 --squash --auto --match-head-commit <head_sha>` | MERGED by T0+4h30 | R-10 disarm, Rollback |
| 9.4 | `gh workflow enable scheduled-terraform-drift.yml` | the drift proof run concludes success, sets equal to the baseline | `gh workflow disable scheduled-terraform-drift.yml` (hold), Rollback by boundary |
| 9.7 | `bash scripts/r2-p4-fence.sh enable-staged <hex>` | every CENSUS workflow reads `active` | stop |
| 10 | `bash scripts/r2-p4-fence.sh redispatch <workflow-file>...` | one `--ref main` run per name, `headSha` equal to main HEAD | stop |

Single-command holds and reads in their full form, because they are not fence subcommands:

- the step 0 control probe: `PRD_RUN WRAP probe-legacy --group shared --expect open --reject-key-prefix <new_tfs_prefix>`;
- the step 1 read: `BRANCH_RUN WRAP key-prefixes --group shared --reject-key-prefix <old_tfs_prefix>`;
- the `delete-destination` hold: `BRANCH_RUN WRAP delete-destination --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix>`;
- the one recopy, on its own go after it: `BRANCH_RUN WRAP copy-and-prove --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix>`.

`BRANCH_RUN`, `PRD_RUN`, `TIA_RUN` and `WRAP` are the plan's shorthands (`## Operator Holds`): the Doppler launch for the branch config, `prd` or `prd_terraform`, and the `env -u ... bash --noprofile --norc -p scripts/r2-state-move.sh` launch.

### P4 progress comments and receipt

Use the fields of [Progress comments](#progress-comments). The P4 fields are `group`, `index`, `count`, `manifest`, `instances` and `outputs`, plus the reasons `unknown-key` and `tenant-present`. Never post a tenant key name, a token id or raw wrapper output.

The receipt on #13199 (after step 10) records:

- the merge SHA and the drift-proof run id;
- per index: `index`, `serial`, `lineage`, `instances` and the copy `sha256`;
- the manifest;
- the keyward ETag outcome (ADR-341);
- the four Measured lines that replace the Unmeasured ones above.

Then fill the T+30 date in #14140: replace `<receipt: merge-proof run createdAt + 30 days>` with the date, then read the body back. `grep -cF '<date>'` prints 1 and `grep -c '<receipt'` prints 0.

### P4 rollback

The plan's `## Rollback` (CTO P4-10, P4-21) is the procedure; its branches are named by boundary:

- before T0;
- after T0 and before the teardown;
- after the teardown;
- any index `after-boundary` or `unknown`: stop for a CTO ruling, never repoint.

Every branch starts with the R-10 disarm: `gh pr merge 14137 --disable-auto`, then a GraphQL read. The legacy re-mints come before the Soleur side is emptied, each on its own go, and every branch ends with the plan's common ending, whose item 1 is (CTO P4-28):

1. The Soleur side emptied of the copy set by `delete-destination --group shared` under the branch config (hold). It ends with `listing empty side=soleur`, meaning an untruncated listing whose only keys are native (`factory-orchestrator/terraform.tfstate`, CTO P4-27). Never delete a native key, by hand or in the dashboard. If a native key that step 0 listed is missing, stop for a ruling.

The common ending's staged enable (item 4) runs the fence with the word `rollback` in place of a manifest, because a rollback has no `verified count=9` receipt to cite. Usage form: `bash scripts/r2-p4-fence.sh enable-staged <hex>|rollback` (cutover: `<hex>`; rollback: `bash scripts/r2-p4-fence.sh enable-staged rollback`).

**After the teardown, every index `before-boundary`** (CTO P4-21, P4-28). Writers stay disabled throughout: every CENSUS workflow reads `disabled_manually` until step 8. In this order:

1. Recreate `prd_r2_move_13199` (hold) and deliver the legacy Object Read & Write re-mint into it under `R2_MOVE_13199_LEGACY_READ_*` only (hold). The branch config inherits `prd`'s mint (a) pair as its main pair, on purpose: `BRANCH_RUN WRAP key-prefixes --group shared --reject-key-prefix <old_tfs_prefix>` must print `<new_tfs_prefix>` first, which turns D5's silent inheritance into a check.
2. `PRD_RUN WRAP state-meta --group shared --side soleur --object <n> --expect-key-prefix <new_tfs_prefix> --receipt-sha256 <hex> --receipt-serial <s> --receipt-lineage <l>` prints `before-boundary` for every index.
3. Re-mint the legacy Tier-A read token into `soleur/prd_terraform` `AWS_*` (hold). The Tier-A open probe then prints `<remint_tia_prefix>`.
4. If P4 merged: the revert PR (hold), with the kill-switch parser check and a GraphQL queue read showing no other census-path entry. Wait for MERGED.
5. `delete-destination --group shared` under the branch config (hold). Only `delete-allowed reason=equal-sha256` is accepted for every index; any other reason or a refusal stops for a ruling. Its fresh legacy read per index is the legacy boundary read, so with step 2 it proves legacy equal to the receipt before any delete. It ends with `listing empty side=soleur`.
6. Pipe the legacy pair from the branch config into `prd` `TF_STATE_AWS_*` (hold), write times from `doppler activity --json`. Then `PRD_RUN WRAP probe-legacy --group shared --expect open --reject-key-prefix <new_tfs_prefix>` prints the re-minted prefix, and `state-meta --side legacy --object <n>` under `prd` prints `before-boundary` for every index (D6).
7. Delete the branch config and the Soleur tokens from mints (a) and (c) (holds).
8. Steps 4 and 5 of the common ending.

With this order, main's backends never point at an emptied bucket while a working key exists (the plan's `## Rollback` gives the rationale and the rejected alternatives).

### P4 local checkouts

From disable to enable, run no local terraform against the nine roots. That includes `scripts/doppler-read.sh tfapply`, `apps/web-platform/scripts/bootstrap-live-verify.sh`, `apps/keyward/bin/keyward-admin.ts`, `apps/cla-evidence/infra/bootstrap.sh`, `scripts/capture-bastion-host-key.sh` and the three provision scripts. After the enable, run `rm -rf <root>/.terraform` before the first `terraform init` in any existing checkout, because a cached backend still names the legacy host.

## P5: the LUKS header-escrow buckets

**Applies to:** PR #14210, `apps/web-platform/infra/workspaces-luks-header.tf`,
`apps/web-platform/infra/workspaces-luks-header-web.tf`, and `scripts/r2-luks-header-move.sh`.
Rulings: CTO `P5-1`..`P5-7` (`decision-challenges.md`), CTO `P4-22` (LUKS passphrase HALT), CTO `P4-28`
(rollback order), CLO L1–L3, L5, L6b–L6c. Plan: archived under `knowledge-base/project/plans/archive/`
ending in `2026-12-15-infra-r2-p5-luks-header-move-plan.md`.

**Buckets moved (same names on both accounts; endpoint picks the account):**

| Bucket class | Bucket name | Live Doppler config (`soleur`) | Staged env prefix (`soleur-infra-privileged/prd_r2_move_13199`) |
|---|---|---|---|
| `web1` | `soleur-workspaces-luks-header` | `prd_workspaces_luks` | `P5_WEB1_SOLEUR_*` / `P5_WEB1_LEGACY_READ_*` |
| `web` | `soleur-workspaces-luks-header-web` | `prd_workspaces_luks_web` | `P5_WEB_SOLEUR_*` / `P5_WEB_LEGACY_READ_*` |

**No SSH anywhere in P5.** All verification runs locally via `scripts/r2-luks-header-move.sh`, GitHub API,
Doppler CLI, and non-root RAM-only `/dev/shm` `cryptsetup` (`--disable-locks`).

**Launch prefix (Row 49 shape):** every `doppler run` command uses `--no-fallback` and
`/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh`.

### P5 steps

#### Step 0: pre-flight (Class R) and T+30 deletion issue

1. Confirm zero in-flight runs of `workspaces-luks-cutover.yml`, `workspaces-luks-recut.yml`, and
   `apply-web-platform-infra.yml`, confirm `workspaces-luks-verify.yml` recent run is green, and confirm
   Better Stack heartbeat `soleur-workspaces-luks-prd` (`betteruptime_heartbeat.workspaces_luks`) is `up`.
   (Note: `apply-web-platform-infra.yml::apply` runs on `environment: infra-privileged` with no reviewer gate;
   `web-platform-infra-apply` only gates `web-host-create` / `web-host-replace`.)
2. Run the Class R bucket-posture REST GETs (`curl -K /dev/fd/N`, matching P3/P4) on all 4 buckets
   (Soleur and legacy `soleur-workspaces-luks-header` and `soleur-workspaces-luks-header-web`):
   `managed=false` (`r2.dev` off), `custom_domains=0`, D9-amended lifecycle (empty or default
   multipart-abort rule only, zero delete/transition rules), `jurisdiction=default`, `location=WEUR`,
   account `66d4f93f7397f196544e9fe84c3557c2` on the two Soleur buckets.
3. Read live legacy S3 key prefixes (never `bb4a334a` / `CF_API_TOKEN_R2`):

```bash
doppler run --no-fallback -p soleur -c prd_workspaces_luks --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh key-prefixes --bucket-class web1
doppler run --no-fallback -p soleur -c prd_workspaces_luks_web --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh key-prefixes --bucket-class web
```

Expected: two distinct 8-hex prefixes (`<old_web1_prefix>`, `<old_web_prefix>`), neither `bb4a334a`.
4. Confirm PR #14210 is `OPEN`, `isDraft=false`, `mergeStateStatus=CLEAN`, `autoMergeRequest=null`, and
   required checks green (do NOT arm `--auto` until Step 6).
5. File ONE combined T+30 deletion issue covering both legacy buckets (`P5-5`, CLO L5) with
   `<receipt: post-cutover date + 30 days>` placeholder, fresh Soleur `restore-proof` gate, D9-amended
   lifecycle re-read, `KeyCount=0` verify, P7 retirement of `scripts/r2-luks-header-move.sh` and
   `plugins/soleur/test/r2-luks-header-move.test.sh`, and CLO L5 register updates.

#### Step 1: staging config and 4 token mints (holds)

1. Read `soleur-infra-privileged/prd` service-token slugs, then create `soleur-infra-privileged/prd_r2_move_13199`
   (hold) and confirm `0` service tokens on the branch config.
2. Owner mints 4 single-bucket R2 API tokens into `soleur-infra-privileged/prd_r2_move_13199` via
   `python3 -I scripts/r2-mint-receive.py` (reserved hold; record mint UTC, abort at +20h TTL or +4h window)
   and quotes each token row (name, permission, single bucket, TTL):
   - `P5_WEB1_SOLEUR_ACCESS_KEY_ID` / `_SECRET_ACCESS_KEY` (Soleur `66d4f93f...`, Object R&W, `soleur-workspaces-luks-header` only);
   - `P5_WEB_SOLEUR_ACCESS_KEY_ID` / `_SECRET_ACCESS_KEY` (Soleur `66d4f93f...`, Object R&W, `soleur-workspaces-luks-header-web` only);
   - `P5_WEB1_LEGACY_READ_ACCESS_KEY_ID` / `_SECRET_ACCESS_KEY` (Legacy `4d5ba6f0...`, Object Read only, `soleur-workspaces-luks-header` only, TTL 1 day);
   - `P5_WEB_LEGACY_READ_ACCESS_KEY_ID` / `_SECRET_ACCESS_KEY` (Legacy `4d5ba6f0...`, Object Read only, `soleur-workspaces-luks-header-web` only, TTL 1 day).
3. Verify all 4 staged prefixes are distinct and differ from `<old_web1_prefix>` / `<old_web_prefix>`:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY,P5_WEB1_LEGACY_READ_ACCESS_KEY_ID,P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh key-prefixes --bucket-class web1 --staged --reject-key-prefix <old_web1_prefix>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY,P5_WEB_LEGACY_READ_ACCESS_KEY_ID,P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh key-prefixes --bucket-class web --staged --reject-key-prefix <old_web_prefix>
```

#### Step 2: positive controls, inventory, copy, verify, pre-cutover scope and restore proof

1. Positive controls (`probe-legacy --expect open`) and `inventory` (legacy non-empty, all keys matching
   `workspaces-luks-header-<uuid>.img`, Soleur `count=0`):

```bash
doppler run --no-fallback -p soleur -c prd_workspaces_luks --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-legacy --bucket-class web1 --expect open --expect-key-prefix <old_web1_prefix>
doppler run --no-fallback -p soleur -c prd_workspaces_luks_web --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-legacy --bucket-class web --expect open --expect-key-prefix <old_web_prefix>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY,P5_WEB1_LEGACY_READ_ACCESS_KEY_ID,P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh inventory --bucket-class web1 --side legacy --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY,P5_WEB_LEGACY_READ_ACCESS_KEY_ID,P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh inventory --bucket-class web --side legacy --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh inventory --bucket-class web1 --side soleur --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh inventory --bucket-class web --side soleur --staged
```

2. `copy` (hold; on partial failure run `delete-destination` then a single recopy), `verify`, `probe-scope`
   (all 4 negative targets refused + own bucket 200), and **pre-cutover `restore-proof`** (RAM-only `/dev/shm`
   `cryptsetup luksHeaderRestore` + `luksDump` + `open --test-passphrase` positive + negative rc 2):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY,P5_WEB1_LEGACY_READ_ACCESS_KEY_ID,P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh copy --bucket-class web1
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY,P5_WEB_LEGACY_READ_ACCESS_KEY_ID,P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh copy --bucket-class web
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY,P5_WEB1_LEGACY_READ_ACCESS_KEY_ID,P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh verify --bucket-class web1 --receipt-manifest <manifest_web1>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY,P5_WEB_LEGACY_READ_ACCESS_KEY_ID,P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh verify --bucket-class web --receipt-manifest <manifest_web>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-scope --bucket-class web1 --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-scope --bucket-class web --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY -- doppler run --no-fallback -p soleur -c prd_workspaces_luks --only-secrets WORKSPACES_LUKS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh restore-proof --bucket-class web1 --staged --receipt-manifest <manifest_web1>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY -- doppler run --no-fallback -p soleur -c prd_workspaces_luks_web --only-secrets WORKSPACES_LUKS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh restore-proof --bucket-class web --staged --receipt-manifest <manifest_web>
```

Expected: `restore_proof=ok` on both buckets (`matched_count=1` on `N=1`; `matched_count>=1` with `rc=2` historical mismatches only when `N>1`). Never proceed to T0 unless pre-cutover `restore-proof` and `probe-scope` both exit `0`.

#### Step 3: T0 — revoke legacy S3 pairs (reserved hold) and re-verify

1. Owner revokes ONLY the 2 legacy S3 tokens matching `<old_web1_prefix>` and `<old_web_prefix>` in
   Cloudflare dashboard. **NEVER revoke `bb4a334a` (`soleur-workspaces-luks-header-r2` / `CF_API_TOKEN_R2`).**
   From T0 through Step 6 completion, do NOT dispatch `web-host-create`, `web-host-replace`, or
   `workspaces-luks-cutover.yml` (running hosts, reboots, and `workspaces-luks-verify.yml` do not touch R2).
2. Confirm both live pairs are refused (`--poll 300`), then re-run `verify` on both buckets against the
   now-frozen legacy buckets:

```bash
doppler run --no-fallback -p soleur -c prd_workspaces_luks --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-legacy --bucket-class web1 --expect refused --expect-key-prefix <old_web1_prefix> --poll 300
doppler run --no-fallback -p soleur -c prd_workspaces_luks_web --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-legacy --bucket-class web --expect refused --expect-key-prefix <old_web_prefix> --poll 300
```

#### Step 4: overwrite live Doppler S3 credentials (hold) and live scope probe

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_SOLEUR_ACCESS_KEY_ID,P5_WEB1_SOLEUR_SECRET_ACCESS_KEY,P5_WEB_SOLEUR_ACCESS_KEY_ID,P5_WEB_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh overwrite-doppler
doppler run --no-fallback -p soleur -c prd_workspaces_luks --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-scope --bucket-class web1
doppler run --no-fallback -p soleur -c prd_workspaces_luks_web --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh probe-scope --bucket-class web
```

Expected: `overwritten` with verified `activity_at` (or `activity=unchanged` on idempotent retry) for both
configs; `scope-ok` on both live configs (closes `#9377` C1). On partial write failure (`written=WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY`),
resume with `--config <cfg>`.

#### Step 5: cleanup temporary tokens and staging config (holds)

1. Owner deletes the 2 temporary 1-day legacy Object Read tokens in Cloudflare dashboard (reserved hold).
2. Delete `soleur-infra-privileged/prd_r2_move_13199` (hold) and run `doppler run clean --all`.

#### Step 6: merge PR #14210 (hold) and verify push-apply

Arm merge via `soleur:ship` (`gh pr merge 14210 --squash --auto --match-head-commit <sha>`), poll to `MERGED`,
watch `apply-web-platform-infra.yml::apply` on the merge SHA, and assert `conclusion=success`,
`resource_deletes=0`, `luks_passphrase_rotations=0` (CTO P4-22), and exactly 2 in-place updates
(`doppler_secret.workspaces_luks_header_r2_endpoint` and `doppler_secret.workspaces_luks_web_header_r2_endpoint`).

#### Step 7: post-cutover live restore proof, escrow check, receipt and T+30 date

```bash
doppler run --no-fallback -p soleur -c prd_workspaces_luks --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY,WORKSPACES_HEADER_R2_ENDPOINT,WORKSPACES_LUKS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh restore-proof --bucket-class web1 --receipt-manifest <manifest_web1>
doppler run --no-fallback -p soleur -c prd_workspaces_luks_web --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY,WORKSPACES_HEADER_R2_ENDPOINT,WORKSPACES_LUKS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh restore-proof --bucket-class web --receipt-manifest <manifest_web>
```

Expected: `restore_proof=ok` on both live configs (asserting `WORKSPACES_HEADER_R2_ENDPOINT` equals the
Soleur host), `scripts/check-web-host-escrow-config.sh --live` (with read-only `DOPPLER_TOKEN`) prints
`escrow-split-contract:live-ok`, and `scheduled-terraform-drift.yml` passes on post-merge `main`. Post the
redacted P5 receipt on `#13199` and fill the earliest T+30 date in the T+30 deletion issue.

### P5 receipt allowlist (public repo `#13199`, CLO redaction rules)

Never post raw headers, `luksDump` output, keyslot salts/digests, passphrases, full R2 key IDs, or full
LUKS UUIDs / object keys. Only these bounded fields may appear in `#13199` comments:

| Field | Allowed shape |
|---|---|
| `bucket_class` | `web1` or `web` |
| `index` | `1..N` (opaque lexicographic ordinal) |
| `uuid_prefix` | 8 lowercase hex chars only |
| `bytes` | integer byte length |
| `sha256` / `manifest` | 64 lowercase hex chars |
| `etag` / `legacy_etag` | 32 lowercase hex chars (optional `-N` multipart suffix on `legacy_etag`) |
| `key_prefix` | 8 lowercase hex chars |
| `luks_version` / `header_restore` / `uuid_match` / `passphrase_test` / `neg_control` | `2` / `ok\|fail` / `equal\|differ` / `ok\|mismatch\|fail` / `refused\|UNEXPECTED-OK` |

### P5 rollback (`P5-7`, CTO `P4-28`)

Never leave live Doppler configs pointing at emptied buckets while a working key exists, never erase Soleur
credentials before `delete-destination` completes, and never repoint back if `boundary-check` reports
`after-boundary` or `unknown` (stop and fix forward).

- **Branch A (before Step 3 T0):** Disarm PR #14210 (R-10; if merged early, revert PR #14210 first and wait for `MERGED` + push-apply with `resource_deletes=0`, `luks_passphrase_rotations=0`) -> run `scripts/r2-luks-header-move.sh delete-destination --bucket-class <web1|web>` on both Soleur buckets under `prd_r2_move_13199` (`listing-empty side=soleur`) -> revoke the 4 newly minted tokens -> delete `prd_r2_move_13199` + `doppler run clean --all`.
- **Branch B1 (after Step 3 T0, before Step 4 Doppler overwrite):** `soleur/prd_workspaces_luks{,_web}` still hold the revoked legacy pairs while `prd_r2_move_13199` holds `P5_*_SOLEUR_*` + `P5_*_LEGACY_READ_*`. Disarm PR #14210 (R-10) -> run `scripts/r2-luks-header-move.sh boundary-check --bucket-class <web1|web> --side soleur --staged --receipt-manifest <hex>` under `prd_r2_move_13199`. If both `before-boundary`: mint 2 fresh legacy R&W pairs into `prd_r2_move_13199` overwriting `P5_WEB1_LEGACY_READ_*` and `P5_WEB_LEGACY_READ_*` -> prove legacy `boundary-check --side legacy --staged` == `before-boundary` -> run `scripts/r2-luks-header-move.sh delete-destination --bucket-class <web1|web>` under `prd_r2_move_13199` (`listing-empty side=soleur`) -> run `scripts/r2-luks-header-move.sh overwrite-doppler --source legacy` under `prd_r2_move_13199` -> prove live `probe-legacy --expect open` + live `boundary-check --side legacy` -> revoke Soleur tokens + the 2 temporary 1-day legacy read tokens -> delete `prd_r2_move_13199` + `doppler run clean --all`.
- **Branch B2 (after Step 4 Doppler overwrite, before Step 6 PR #14210 merge):** `soleur/prd_workspaces_luks{,_web}` hold the live Soleur pairs. Disarm PR #14210 (R-10) -> run live `scripts/r2-luks-header-move.sh boundary-check --bucket-class <web1|web> --side soleur --receipt-manifest <hex>` under `soleur/prd_workspaces_luks{,_web}`. If both `before-boundary`: recreate `prd_r2_move_13199` (if torn down) and mint 2 fresh legacy R&W pairs into `prd_r2_move_13199` as `P5_WEB1_LEGACY_READ_*` and `P5_WEB_LEGACY_READ_*` (keeping live Soleur pairs intact in `soleur/prd_workspaces_luks{,_web}`) -> prove legacy `boundary-check --side legacy --staged` == `before-boundary` -> empty both Soleur buckets via nested dual-config `delete-destination --live-soleur` (`listing-empty side=soleur`):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_LEGACY_READ_ACCESS_KEY_ID,P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY -- doppler run --no-fallback -p soleur -c prd_workspaces_luks --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh delete-destination --bucket-class web1 --live-soleur
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB_LEGACY_READ_ACCESS_KEY_ID,P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY -- doppler run --no-fallback -p soleur -c prd_workspaces_luks_web --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh delete-destination --bucket-class web --live-soleur
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P5_WEB1_LEGACY_READ_ACCESS_KEY_ID,P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY,P5_WEB_LEGACY_READ_ACCESS_KEY_ID,P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh overwrite-doppler --source legacy
```

  Then prove live `probe-legacy --expect open` + live `boundary-check --side legacy` on both configs -> revoke Soleur tokens (and temporary 1-day legacy read tokens if Step 5 had not yet deleted them) -> delete `prd_r2_move_13199` + `doppler run clean --all`.

- **Branch C (after Step 6 PR #14210 merge):** Run live `scripts/r2-luks-header-move.sh boundary-check --bucket-class <web1|web> --side soleur --receipt-manifest <hex>` on both buckets first (using live Soleur pairs). If both `before-boundary`: recreate `prd_r2_move_13199` and mint 2 fresh legacy R&W pairs into `prd_r2_move_13199` as `P5_WEB1_LEGACY_READ_*` and `P5_WEB_LEGACY_READ_*` (keeping live Soleur pairs intact) -> **revert PR #14210 FIRST** and wait for `MERGED` + `apply-web-platform-infra.yml::apply` restoring `WORKSPACES_HEADER_R2_ENDPOINT` to legacy (asserting `conclusion=success`, `resource_deletes=0`, `luks_passphrase_rotations=0`, CTO `P4-22`) -> re-run live `boundary-check --side soleur` AND staged `boundary-check --side legacy --staged` (both must print `before-boundary`) -> run the exact Branch B2 nested `delete-destination --live-soleur` commands (`listing-empty side=soleur`) -> run `overwrite-doppler --source legacy` -> prove live `probe-legacy --expect open` + live `boundary-check --side legacy` -> revoke Soleur tokens -> delete `prd_r2_move_13199` + `doppler run clean --all`.

## P6: the CLA evidence archive bucket

Moves the off-site CLA signature evidence archive bucket (`soleur-cla-evidence`, PA-7) from the legacy
Cloudflare account (`4d5ba6f096b2686fbdd404167dd4e125`) to the Soleur Cloudflare account
(`66d4f93f7397f196544e9fe84c3557c2`) under Strategy F1 and CLO Model B, and retires both dead legacy
`apps/cla-evidence/infra/iam.tf` tokens (`#14141`, PR `#14284`).

- **Never run `apps/cla-evidence/infra/bootstrap.sh` during cutover.**
- **Never revoke `bb4a334a` (`CF_API_TOKEN_R2`) or self-revoke `CF_API_TOKEN_R2_SOLEUR`.**
- **Never invoke `apps/cla-evidence/scripts/gdpr-override.sh` for migration or rollback** (it writes an
  Article 17 erasure tombstone; Model B infrastructure-migration Lock Rule overrides use direct Cloudflare
  REST PUTs without an Article 17 tombstone because no record is erased).
- **Never disable required check `.github/workflows/cla-evidence.yml`** (`P6-6`); disable ONLY
  `.github/workflows/cla-evidence-timestamp.yml` during cutover.

### P6 steps

#### Step 0: pre-flight (read-only) and T+30 deletion issue

1. Confirm zero in-flight runs of `cla-evidence-timestamp.yml` (`gh run list --workflow cla-evidence-timestamp.yml --limit 5`),
   fetch fresh `origin/cla-signatures` (`git fetch --no-tags origin +refs/heads/cla-signatures:refs/remotes/origin/cla-signatures`),
   and list secret names in `soleur/prd_cla` (`doppler secrets -p soleur -c prd_cla --only-names`) to capture
   any deprecated `R2_CLA_EVIDENCE_ADMIN_*` key names present.
2. Read the live legacy S3 key prefix (never `bb4a334a` / `CF_API_TOKEN_R2`):

```bash
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh key-prefixes
```

Expected: one 8-hex prefix `<old_cla_prefix>`, not `bb4a334a`.
3. Probe read-only whether existing `CF_API_TOKEN_R2_SOLEUR` (`soleur-r2-account-tokens/prd`) can call
   Cloudflare's R2 Lock Rule endpoint (`GET /accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/<existing-soleur-bucket>/lock`)
   via `curl --disable --noproxy '*' -K /dev/fd/3` to determine whether Step 5 reuses `CF_API_TOKEN_R2_SOLEUR`
   or needs the conditional 1-hour fallback token.
4. Confirm PR `#14284` is `OPEN`, `isDraft=false`, `mergeStateStatus=CLEAN`, `autoMergeRequest=null`, and
   required checks green (do NOT arm `--auto` until Step 9).
5. File the dated, CLO-gated **T+30 legacy `soleur-cla-evidence` deletion issue** carrying the
   `<receipt: post-cutover date + 30 days>` placeholder, separate typed go `O-2`, fresh Soleur manifest proof,
   zero active/threatened IP/DMCA/Art. 17 dispute or litigation hold (`L6-6`), direct CF REST Lock Rule
   `enabled=false` (never `gdpr-override.sh`), `KeyCount=0` verify, P7 cleanup of `scripts/r2-cla-evidence-move.sh`,
   `plugins/soleur/test/r2-cla-evidence-move.test.sh`, `apps/cla-evidence/infra/removed-legacy-tokens.tf`, and
   test-registry files (`scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`,
   `scripts/suite-shard-legs.tsv`), plus CLO L5 register closure.

#### Step 1: pre-copy legacy final timestamp and freeze monthly cron (hold H1)

1. Dispatch `gh workflow run cla-evidence-timestamp.yml --ref main`, wait for green completion, and record
   `step1_lines`, `step1_sha256`, the versioned R2 key `timestamps/<YYYY-MM>/manifest-<RUN_ID>-<RUN_ATTEMPT>.{jsonl,tsr}`,
   and the `origin/cla-signatures` commit SHA (`pre_migration_git_sha`).
2. Disable ONLY `cla-evidence-timestamp.yml` (`gh workflow disable cla-evidence-timestamp.yml`; keep required
   check `cla-evidence.yml` enabled).

#### Step 2: provision unlocked Soleur bucket, verify posture and create staging config (hold H2)

1. Initialize `apps/cla-evidence/infra` against the Soleur Terraform state backend, confirm the existing
   state instance belongs to the legacy account (`4d5ba6f096b2686fbdd404167dd4e125`) before forgetting it from
   state (so a retry never forgets the Soleur bucket and so `lifecycle.prevent_destroy` never attempts to
   destroy or replace the live legacy archive), and run the targeted bucket apply
   (`-target=cloudflare_r2_bucket.cla_evidence`) using `CF_API_TOKEN_R2_SOLEUR` from
   `soleur-r2-account-tokens/prd` so the unlocked Soleur `soleur-cla-evidence` bucket exists before minting a
   bucket-scoped token (`location = "WEUR"`, `prevent_destroy = true`):

```bash
terraform -chdir=apps/cla-evidence/infra init
terraform -chdir=apps/cla-evidence/infra state show cloudflare_r2_bucket.cla_evidence | grep -F '4d5ba6f096b2686fbdd404167dd4e125'
terraform -chdir=apps/cla-evidence/infra state rm cloudflare_r2_bucket.cla_evidence
terraform -chdir=apps/cla-evidence/infra apply -target=cloudflare_r2_bucket.cla_evidence
```

2. Run read-only Cloudflare REST posture GETs (`curl --disable --noproxy '*' -K /dev/fd/3`) on Soleur
   `soleur-cla-evidence`: assert `r2.dev=off`, `custom_domains=0` (`L6b`), zero deleting lifecycle rules
   (`L6c`), `jurisdiction=default`, `location=WEUR`, and check `GET /r2/buckets/soleur-cla-evidence/lock` with
   `CF_API_TOKEN_R2_SOLEUR`.
3. Create `soleur-infra-privileged/prd_r2_move_13199` (`doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged`)
   and confirm `0` service tokens on the branch config.

#### Step 3: bucket-scoped S3 token mints and legacy admin-token audit (reserved hold H3)

1. Mint 2 single-bucket R2 S3 API tokens into `soleur-infra-privileged/prd_r2_move_13199` via
   `python3 -I scripts/r2-mint-receive.py` (record mint UTC; abort at +20h TTL or +4h cutover window) and quote
   each token row (name, permission, single bucket, TTL):
   - `P6_CLA_SOLEUR_ACCESS_KEY_ID` / `P6_CLA_SOLEUR_SECRET_ACCESS_KEY` (Soleur `66d4f93f...`, Object Read & Write, `soleur-cla-evidence` only);
   - `P6_CLA_LEGACY_READ_ACCESS_KEY_ID` / `P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY` (Legacy `4d5ba6f0...`, Object Read only, `soleur-cla-evidence` only, TTL 1 day).
2. Inspect the legacy Cloudflare R2 token list to confirm whether any live legacy token corresponds to
   deprecated `R2_CLA_EVIDENCE_ADMIN_*`.
3. Verify staged prefixes are distinct and differ from `<old_cla_prefix>`:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh key-prefixes --staged --reject-key-prefix <old_cla_prefix>
```

#### Step 4: positive controls, signer stop-gate, copy, dual-side verify and scope probe (hold H4)

1. Run positive control (`probe-legacy --expect open`), `inventory` (legacy non-empty, Soleur empty, zero
   unknown keys, `probe_count` noted), and `L6-4c` `classify-signers` (MUST emit `non_signer_count=0`; any
   `non_signer_count > 0` hard-aborts and escalates to CLO):

```bash
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-legacy --expect open --expect-key-prefix <old_cla_prefix>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh inventory --side legacy --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh inventory --side soleur --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh classify-signers --staged
```

2. Run `copy` (excludes `bootstrap-probe/*`), dual-side `verify`, and 5-target negative `probe-scope`:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh copy
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh verify --receipt-manifest <manifest_sha256>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-scope --staged
```

Expected: `verified mode=strict-equal`, `scope-ok` (HTTP `200` own Soleur bucket; `401`/`403` on all 5 negative targets). Post
a redacted progress comment on `#13199`.

#### Step 5: forget dead legacy tokens, activate 10-year Lock Rule and live-verify WORM (hold H5)

1. Execute the state-only forget apply for both dead legacy `iam.tf` tokens (`-refresh=false`, zero
   `/user/tokens/{id}` API calls), followed by the full root apply activating the bucket-wide 10-year R2 Lock
   Rule (`null_resource.cla_evidence_object_lock`, `prefix: ""`, `enabled: true`, `maxAgeSeconds = 315360000`)
   using `CF_API_TOKEN_R2_SOLEUR` (or the conditional 1-hour fallback `CF_ADMIN_TOKEN_BOOTSTRAP` staged via
   non-echoing stdin into `prd_r2_move_13199` if Step 0/2 showed `CF_API_TOKEN_R2_SOLEUR` lacks Lock Rule PUT):

```bash
terraform -chdir=apps/cla-evidence/infra apply -refresh=false -target=cloudflare_api_token.cla_evidence_object_write -target=cloudflare_api_token.cla_evidence_state_write
terraform -chdir=apps/cla-evidence/infra apply
terraform -chdir=apps/cla-evidence/infra state list
```

Expected `state list`: exactly `cloudflare_r2_bucket.cla_evidence` and `null_resource.cla_evidence_object_lock`.
2. Verify the live 10-year Lock Rule (`main.test.sh --live --strict-rule-count`) and run `probe-worm`
   (auto-selecting the first canonical key internally and asserting `409`/`403 ObjectLockedByBucketPolicy`):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-worm --staged
```

Expected: `worm=ok`. Only if the fallback 1-hour `CF_ADMIN_TOKEN_BOOTSTRAP` was minted, immediately self-revoke
it via `cf_token_self_revoke` and delete it from `prd_r2_move_13199` (never self-revoke `CF_API_TOKEN_R2_SOLEUR`).

#### Step 6: T0 — pre-revoke drain check, revoke legacy tokens (reserved hold H6) and frozen re-verify

1. Confirm zero in-flight `cla-evidence.yml` runs (`gh run list --workflow cla-evidence.yml --limit 10 --json databaseId,status`),
   then record `T0_UTC`.
2. Revoke on the legacy Cloudflare dashboard ONLY: (a) the legacy `soleur-cla-evidence` S3 token matching
   `<old_cla_prefix>`, (b) both dead legacy `iam.tf` tokens (`cla_evidence_object_write`,
   `cla_evidence_state_write`, `#14141`), and (c) any live legacy token backing `R2_CLA_EVIDENCE_ADMIN_*`.
   **NEVER revoke `bb4a334a` (`CF_API_TOKEN_R2`).** Quote the updated legacy token list confirming zero write
   tokens remain on `soleur-terraform-state` beyond `CF_API_TOKEN_R2` and account-admin tokens (`#14141`).
3. Confirm legacy revocation (`--poll 300`), fetch a fresh `origin/cla-signatures` (`git fetch --no-tags origin +refs/heads/cla-signatures:refs/remotes/origin/cla-signatures`, so any new contributor who signed between Step 0 and T0 is present in `cla.json`), re-run `inventory` + `verify` against the now-frozen legacy bucket, and if any key arrived between Step 4 and T0 run `copy --delta` + `verify` until 100% equal:

```bash
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-legacy --expect refused --expect-key-prefix <old_cla_prefix> --poll 300
git fetch --no-tags origin +refs/heads/cla-signatures:refs/remotes/origin/cla-signatures
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh copy --delta
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh verify --receipt-manifest <receipt_manifest_sha256>
```

Record the final `frozen_3prefix_count` and `<receipt_manifest_sha256>`.

#### Step 7: close Window W3 — flip live Doppler `soleur/prd_cla`, live-verify and sweep runs (hold H7)

1. Immediately overwrite `soleur/prd_cla` (`R2_CLA_EVIDENCE_SECRET` -> `R2_CLA_EVIDENCE_ACCESS_KEY_ID` ->
   `R2_CLA_EVIDENCE_ENDPOINT`, stdin-only), remove any deprecated `R2_CLA_EVIDENCE_ADMIN_*` keys found in Step 0
   (never touching `R2_CLA_EVIDENCE_BUCKET`), and run live `boundary-check --side soleur --live` + live 5-target
   `probe-scope`:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh overwrite-doppler
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ENDPOINT,R2_CLA_EVIDENCE_BUCKET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side soleur --live --receipt-manifest <receipt_manifest_sha256>
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-scope
```

If a legitimate live CI write landed in the seconds between `overwrite-doppler` and `boundary-check --live`
(returning `after-boundary` with `endpoint_ok=true bucket_ok=true`), run `verify --frozen-subset` to confirm
all frozen legacy keys remain byte-identical on Soleur:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh verify --frozen-subset --receipt-manifest <receipt_manifest_sha256>
```

2. Wait until every `cla-evidence.yml` run with `createdAt <= <overwrite_activity_at + 60s>` reaches
   `status == "completed"` (`gh run list --workflow cla-evidence.yml --created ">=<T0_UTC - 15m>" --json databaseId,status,conclusion,event,createdAt,updatedAt`),
   then for every failed or cancelled run with `updatedAt >= T0_UTC`, inspect its PR base ref via
   `gh api repos/jikig-ai/soleur/actions/runs/<id> --jq '.pull_requests[0].base.ref // "main"'`
   (excluding only runs targeting `cla-signatures`) and rerun via `gh run rerun <id>` (without `--failed`).

#### Step 8: Step 3 provenance seal and `origin/cla-signatures` PR (hold H8)

1. Generate the PII-minimized provenance JSONL over the frozen legacy copy set, obtain and verify the FreeTSA
   `.tsr` (`openssl ts -verify` -> `Verification: OK`), persist both files to `--out-dir` before PUTting, and
   upload `timestamps/migration-13199-p6/provenance.{jsonl,tsr}` to Soleur R2 (if a transient 5xx aborts
   mid-upload, resume with `--resume-from <out_dir>`):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh provenance-seal --pre-migration-manifest <step1_sha256> --pre-migration-r2-key <step1_r2_key> --pre-migration-git-sha <step1_git_sha> --out-dir <out_dir>
```

2. Open a PR against `origin/cla-signatures` adding `timestamps/migration-13199-p6/provenance.{jsonl,tsr}`
   (noting `<step1_git_sha>` in the PR body) and merge directly via `gh pr merge <pr> --squash --delete-branch`.

#### Step 9: live PR `#14284` check on Soleur and merge (hold H9)

1. Rerun PR `#14284`'s `cla-evidence` workflow check (`gh run rerun <run_id>` without `--failed`) and verify
   green completion against Soleur (`worm-duplicate-quarter` or HTTP `200` on a quarter boundary).
2. Arm merge via `soleur:ship` (`gh pr merge 14284 --squash --auto --match-head-commit <sha>`) through the
   normal merge queue and monitor via `plugins/soleur/scripts/monitor-pr-checks.sh` until `MERGED`
   (automatically closing `#14141`).

#### Step 10: post-merge Soleur timestamp seal (hold H10)

1. Re-enable and dispatch `cla-evidence-timestamp.yml` on post-merge `main`:
   `gh workflow enable cla-evidence-timestamp.yml && gh workflow run cla-evidence-timestamp.yml --ref main`.
2. Verify `step4_lines == frozen_3prefix_count + 1 + audited_post_cutover_3prefix_count` and assert Step 1's
   `jq -s '.[1:] | map(del(.last_modified)) | sort_by(.key)'` rows are a strict subset of Step 4's.

#### Step 11: teardown temp creds, archive audit logs, post receipt and populate T+30 date (holds H11a, H11b)

1. In one final Cloudflare dashboard session (reserved hold H11a), delete the temporary 1-day legacy Object
   Read token (`P6_CLA_LEGACY_READ_*`) and export/archive Cloudflare Account Audit Logs (legacy + Soleur)
   off-repo (`L6-2` Step 4; never commit raw audit logs to the public repository).
2. Delete `soleur-infra-privileged/prd_r2_move_13199` (`doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes`)
   and run `doppler run clean --all` (hold H11b).
3. Post the redacted P6 receipt on `#13199` (strictly adhering to the allowlist table below) and populate the
   concrete earliest T+30 date (`cutover_date + 30d`) in the T+30 deletion issue.

### P6 receipt allowlist (public repo `#13199`, CLO `L6-5b` redaction rules)

Never post contributor GitHub logins, numeric account IDs, comment bodies, PR numbers, full R2 object keys
(especially `allowlist/<principal>/<quarter>.json`), full R2 key IDs, or raw Cloudflare Audit Logs. Only these
bounded fields may appear in `#13199` comments:

| Field | Allowed shape |
|---|---|
| `index` | `1..N` (opaque lexicographic ordinal) |
| `key_class` | `signature`, `allowlist`, `tombstone`, `timestamp`, `provenance`, or `probe` |
| `key_sha256` / `sha256` / `manifest` | 64 lowercase hex chars |
| `bytes` | integer byte length |
| `etag` / `legacy_etag` / `soleur_etag` | 32 lowercase hex chars (optional `-N` multipart suffix on `legacy_etag`) |
| `key_prefix` / `account_prefix` | 8 lowercase hex chars |
| `count` / `probe_count` / `non_signer_count` / `rule_count` | non-negative integer |
| `step1_sha256` / `provenance_sha256` / `step4_sha256` | 64 lowercase hex chars |
| `boundary` / `worm` / `scope` | `before-boundary\|after-boundary\|unknown` / `ok` / `scope-ok` |

### P6 rollback (`P6-8`, CTO `P4-28`)

Never invoke `apps/cla-evidence/scripts/gdpr-override.sh` for rollback, never erase Soleur credentials before
`delete-destination` completes, and never repoint back to legacy if `boundary-check` reports `after-boundary`
or `unknown` (halt and fix forward). Any pre-merge Soleur Lock Rule `enabled=false` toggle invoked in Branch A2
or B must be recorded in the CLO audit trail (`knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md`
or addendum).

- **Branch A (before Step 5 Lock Rule activation — Soleur unlocked, legacy S3 pair still live):** Disarm PR
  `#14284` -> run `delete-destination` on unlocked Soleur under `prd_r2_move_13199` (`listing-empty side=soleur`)
  -> revoke `P6_CLA_SOLEUR_*`, `P6_CLA_LEGACY_READ_*`, and any fallback `CF_ADMIN_TOKEN_BOOTSTRAP` -> delete
  `prd_r2_move_13199` + `doppler run clean --all` -> re-enable `cla-evidence-timestamp.yml`:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh delete-destination
```

- **Branch A2 (pre-T0, after Step 5 Lock Rule activation — Soleur WORM-locked, legacy S3 pair still live):**
  Disarm PR `#14284` -> authorize temporary Soleur Lock Rule `enabled=false` via direct CF REST PUT (never
  `gdpr-override.sh`, recorded in CLO audit trail) -> run the Branch A `delete-destination` command
  (`listing-empty side=soleur`) -> immediately restore Soleur's canonical 10-year Lock Rule + verify via
  `main.test.sh --live --strict-rule-count` + self-revoke any fallback `CF_ADMIN_TOKEN_BOOTSTRAP` -> revoke
  `P6_CLA_SOLEUR_*` + `P6_CLA_LEGACY_READ_*` -> delete `prd_r2_move_13199` + `doppler run clean --all` ->
  re-enable `cla-evidence-timestamp.yml`.
- **Branch B (post-T0, `boundary-check --side soleur` == `before-boundary`):** Disarm PR `#14284` -> mint one
  fresh legacy `soleur-cla-evidence` Object R&W pair into `prd_r2_move_13199` as
  `P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID` / `P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY` -> prove legacy
  `boundary-check --side legacy --staged` == `before-boundary` -> flip `soleur/prd_cla` back to legacy FIRST
  while Soleur's 10-year Lock Rule is still active -> wait for the mandatory in-flight `cla-evidence.yml` drain
  barrier (`activity_at + 60s`) -> re-run `boundary-check --side soleur` (if `after-boundary`, abort rollback
  cleanly without split-brain loss: immediately re-flip `soleur/prd_cla` back to Soleur via `overwrite-doppler`,
  revoke `P6_CLA_LEGACY_RESTORE_*` on legacy, wait `activity_at + 60s` for in-flight runs to drain, check
  `boundary-check --side legacy --staged`, and if legacy is `after-boundary` fetch `origin/cla-signatures` and
  run `copy --delta` + `verify --frozen-subset` to reconcile any split-brain write onto Soleur before entering
  Branch C) -> ONLY if still `before-boundary`, temporarily set Soleur Lock Rule
  `enabled=false` via direct CF REST PUT, run two-pass `delete-destination`, restore Soleur's 10-year Lock
  Rule + `main.test.sh --live --strict-rule-count`, open an append-only superseding PR removing Step 8's
  provenance files from `origin/cla-signatures` if already merged, sweep failed `cla-evidence.yml` runs, revoke
  Soleur + temporary read tokens, delete `prd_r2_move_13199`, and re-enable `cla-evidence-timestamp.yml`:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID,P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh overwrite-doppler --source legacy
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ENDPOINT,R2_CLA_EVIDENCE_BUCKET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side legacy --live --receipt-manifest <receipt_manifest_sha256>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side soleur --staged --receipt-manifest <receipt_manifest_sha256>
```

- **Branch C (post-T0, `boundary-check --side soleur` == `after-boundary` or `unknown`):** **HALT and FIX
  FORWARD ONLY.** Never repoint `soleur/prd_cla` back to legacy and never disable Soleur's Lock Rule. Escalate
  to CTO + CLO if integrity or WORM posture is impaired (`L6-6`).

## Related

- [infra-credential-tiers-8209.md](infra-credential-tiers-8209.md): the tiers, the O8/O12 history, and
  local init of this root.
- [cloudflare-account-migration.md](cloudflare-account-migration.md): the #12931 zone-resource move.
- [betterstack-log-query.md](betterstack-log-query.md): Better Stack sources and reads.
