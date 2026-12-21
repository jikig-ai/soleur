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

### P6 holds, actors and where to run

The labels below are the plan's `## Operator Holds` labels, unchanged, plus `H0`, which the CLO UIR-1 ruling
added (Step 0 **Gate 0**). `Operator-authorizes:` means the agent runs the act after a typed go that names the
hold. `Operator-reserved:` means the owner does it with their own hands. Read-only checks need no go.

| Hold | Label | Who acts | Doppler writes inside the hold |
|---|---|---|---|
| H0 | `Operator-authorizes:` | agent opens and merges the legal-only exception PR (`#14330`) after CLO sign-off | none |
| H1 | `Operator-authorizes:` | agent | none |
| H2 | `Operator-authorizes:` | agent | `doppler configs create` of `prd_r2_move_13199` (agent) |
| H3 | `Operator-reserved:` | owner | both pair mints through `scripts/r2-mint-receive.py` (owner) |
| H4 | `Operator-authorizes:` | agent | none |
| H5 | `Operator-authorizes:` | agent; owner for the fallback token only | fallback `CF_ADMIN_TOKEN_BOOTSTRAP` stage and delete (owner, reserved) |
| H6 | `Operator-reserved:` | owner | none (dashboard revokes) |
| H7 | `Operator-authorizes:` | agent | `overwrite-doppler` into both `soleur-cla-evidence/prd` (the soleur-ai second writer, `#14361`) and `soleur/prd_cla`, delete of deprecated `R2_CLA_EVIDENCE_ADMIN_*` keys (agent) |
| H8 | `Operator-authorizes:` | agent | none |
| H9 | `Operator-authorizes:` | agent | none |
| H10 | `Operator-authorizes:` | agent | none |
| H11a | `Operator-reserved:` | owner | none (dashboard delete and audit-log export) |
| H11b | `Operator-authorizes:` | agent | `doppler configs delete` of `prd_r2_move_13199` (agent) |

**P6 exception to "Who does what".** The shared rule gives Doppler secret writes to the owner. P6 follows
the plan's H7 ruling instead: `overwrite-doppler` is `Operator-authorizes:` and the agent runs it after the
go. The wrapper moves the already-staged pair from `prd_r2_move_13199` into `soleur-cla-evidence/prd` and then
`soleur/prd_cla` on stdin, so no secret
value passes through a person or the session. Every act that brings a new secret value into Doppler stays
`Operator-reserved:` (owner): the H3 mints, the H5 fallback admin token, and the rollback RESTORE mint.

**Rollback holds.** Each rollback command needs its own typed go. Mints and dashboard revokes there are
`Operator-reserved:` (owner). Lock Rule toggles, `delete-destination`, Doppler restores, PR changes and the
staging teardown are `Operator-authorizes:` (agent), one go per command.

**Where to run.** Run Steps 0 to 9 from the root of a checkout whose `HEAD` is PR `#14284`'s head SHA, not
`main`. Until Step 9 merges, `main` still has `apps/cla-evidence/infra/iam.tf`, no `removed` blocks and no
legacy-ID validation, so a Terraform run from `main` would target the wrong account. Check it before Step 2
and again before Step 5:

```bash
git rev-parse HEAD
gh pr view 14284 --json headRefOid --jq .headRefOid
```

Expected: the two SHAs are equal. Record the SHA printed before Step 2 as `<step2_head>`. Run Steps 10 and 11
from an up-to-date `main` after the merge.

If the SHAs differ, or the head printed before Step 5 is not `<step2_head>`, the PR head moved between Step 2
and Step 5. Do not run any Terraform command. Abort the step and re-plan: first check whether the move
touched this root (`<new_head>` is the `headRefOid` just printed):

```bash
git fetch --no-tags origin
git diff --quiet <step2_head> <new_head> -- apps/cla-evidence/infra && echo infra-unchanged
```

On `infra-unchanged`, fast-forward the checkout (`git merge --ff-only <new_head>`), re-run Step 0 item 4 (every
required check other than `test` passes on the new head, and a new `workflow_dispatch` full-battery `test`
passes on that same head) and this check, then continue. No output (a diff under
`apps/cla-evidence/infra`): stop for a CTO ruling before any Terraform command.

### P6 steps

**P6 progress comments and resume.** Each P6 progress comment on `#13199` starts with a `p6_step=<n>` line
(`<n>` is the step number, or `RB` for a rollback comment), then one `name=value` line per field, using only the
**P6 receipt allowlist** fields, each copied from the wrapper line that printed it. Values one step produces and a
later step consumes live only in those comments: Step 4's comment carries `<ledger_pin>` and `<exclusion_manifest>`,
Step 6's carries `<ledger_pin_t0>`, `<exclusion_manifest_t0>` and `<receipt_manifest_sha256>`. A new session (an
owner hold such as H5 or H6 can end one) reads them back from the latest comment by its own login for that step,
never from a re-run:

```bash
gh issue view 13199 --json comments | jq -r --arg me "$(gh api user --jq .login)" --arg s 'p6_step=4' '[.comments[] | select(.author.login == $me and ((.body | split("\n") | index($s)) != null))] | last // error("no comment by this login for \($s)") | .body'
```

Use `p6_step=6` for the T0 values. An error (no such comment) means stop: the value cannot be rebuilt.

**Unlisted wrapper errors (P6-wide default).** Any `error reason=<r>` (exit 1 or 2) that the step's own routing
does not list: stop before the next command, post `p6_step=`, `reason=<r>` and any `index=` in the progress
comment, and get a CTO ruling. An exit-2 transport error (`reason=list-failed`, `get-legacy-failed`,
`get-soleur-failed`, `soleur-get-failed`, `put-soleur-failed`, `ledger-fetch-failed`, `probe-failed`,
`worm-probe-failed` or `freetsa-post-failed`) may first be re-run once, the same line unchanged. Between the H6
revoke and Step 7's `overwritten config=prd_cla` line (Window W3), "stop" means halt with W3 open (Branch C rules:
never repoint back) and the CTO rules how it closes. A step's own routing always wins over this default.

**Named non-transport refusals (every step that fetches a ledger or seals).** Each is an `error reason=<r>` line. They are never re-run as
transport errors, whatever their exit code:

- `ledger-git-config-unsafe` (exit 2): the checkout's own git config or git dir could redirect or rewrite
  the ledger (an `insteadOf` that rewrites a ledger URL, a repo-scope `http.*` key, a `remote.<name>.proxy` or
  `vcs` key, a `[remote]` section named as a ledger URL, a `refs/replace` ref, or an `info/grafts` file). Halt.
  Inspect `git config --show-scope --get-regexp '^(url|http|remote)\.'`, `git for-each-ref refs/replace` and the
  git dir's `info/grafts`, remove the offending entry (never add a bypass), post what was removed in the progress
  comment, and re-run the same line once.
- `hash-invalid` (exit 1): a computed SHA-256 was empty or malformed before it reached a manifest or a
  provenance row. Halt: an integrity failure. Escalate to the CTO; do not re-run.
- `ledger-pin-malformed` (exit 1): the pin `provenance-seal` was about to seal is not
  `jikig-ai@<40hex>,soleur-ai@<40hex>`. Halt and escalate to the CTO; do not re-run.

#### Step 0: draft the PR, legal-only exception gate (H0), merge `main`, pre-flight checks and the T+30 deletion issue

Step 0 is not read-only: it converts PR `#14284` to draft, may merge the legal-only PR under hold `H0`, and
pushes a merge of `origin/main` to this PR's branch.

**Draft gate (first, before Gate 0 and before any push to this PR's branch).** Convert PR `#14284` to draft
and disarm auto-merge, so no later push (the Rebase rule below) can make it mergeable before Step 9. The
public legal text it carries is only true after the cutover. This is a reversible PR-state change that blocks
merging only, so it needs no hold:

```bash
gh pr ready 14284 --undo
gh pr merge 14284 --disable-auto 2>/dev/null || true
gh pr view 14284 --json isDraft,autoMergeRequest --jq '"draft=\(.isDraft) auto=\(.autoMergeRequest)"'
```

The first two lines may print an error when the PR is already draft or has no auto-merge armed; the third
line is the control. Expected: exactly `draft=true auto=null`. Any other output: stop. Do not run Gate 0's
Rebase rule, and do not push anything to this PR's branch. Re-run the third line immediately before every
push to this PR's branch in Steps 0 to 9 (the same expected output, the same stop). Do NOT mark the PR ready
or arm `--auto` before Step 9.

**Gate 0 (CLO UIR-1, blocking, before item 1 and before H1): the legal-only exception PR is merged and live.**
The aborted-migration Lock Rule override exception must be public before any Soleur Lock Rule can exist,
because rollback Branches A2/B toggle that rule. A separate legal-only PR publishes only that exception in
PP §5.11, DPD §2.3(n) and GDPR §3.4 (canonical, Eleventy mirror and `LEGAL_DOC_SHAS`; GDPR §6 excluded),
reusing this PR's exception sentence verbatim. It is tracked in issue `#14330`, and its body carries
`Closes #14330`. Hold `H0`
(`Operator-authorizes:`): the agent opens and merges it on its own go, after CLO sign-off. Do not ask for the
H1 go until every check below passes. Checking does not need a go:

```bash
gh issue view 14330 --json state --jq .state
gh pr list --search "14330 in:body" --state merged -L 100 --json number,mergedAt --jq '.[] | "\(.number) \(.mergedAt)"'
for p in privacy-policy data-protection-disclosure gdpr-policy; do printf '%s ' "$p"; curl -fsS --max-time 20 "https://soleur.ai/legal/$p/" | grep -c -F 'aborted-migration cleanup of a duplicate bucket copy'; done
for p in privacy-policy data-protection-disclosure gdpr-policy; do if body=$(curl -fsS --max-time 20 "https://soleur.ai/legal/$p/"); then printf '%s post-cutover=%s\n' "$p" "$(printf '%s' "$body" | grep -c -F 'Cloudflare Self-Serve Subscription Agreement (verified 2026-12-13)')"; else echo "$p post-cutover=fetch-failed"; fi; done
```

Expected: `CLOSED`; at least one `<legal_pr> <mergedAt>` line (record `<legal_pr>`); then three lines, each
`<page> <n>` with `<n>` >= 1; then three lines, each `<page> post-cutover=0`. The marker phrase comes
verbatim from the exception sentence in all three documents. The Draft gate made PR `#14284` draft, so before
Step 9 only the legal-only PR can put it on soleur.ai. A `0` on the marker lines (the docs deploy has not
landed, or the page lacks the sentence), a `curl` error, or no merged PR: stop and wait. Re-run the checks
after the deploy.

The `post-cutover=` lines are the negative check (CLO UIR-9): the legal-only PR must publish the exception
only, never this PR's post-cutover text. The probe phrase is this PR's GDPR §6 Cloudflare R2 row, which dates
the DPA verification for the Soleur account. It is absent from `origin/main` and from this PR's privacy policy
and data protection disclosure, which carry no other post-cutover-only public text (their whole delta is the
exception sentence and its `Last Updated` entry), so the probe runs on all three pages and must print `0` on
each. Re-confirm the phrase is still absent from `main` before relying on it:
`git show origin/main:docs/legal/gdpr-policy.md | grep -c -F 'Cloudflare Self-Serve Subscription Agreement (verified 2026-12-13)'`
(expected `0`). Any `post-cutover=` value other than `0`, including `fetch-failed`: stop. The live site states post-cutover text before
the cutover; escalate to CLO for a corrective legal-only PR before H1.

**Rebase rule.** After the legal-only PR merges, merge `origin/main` into this PR's branch before item 1:

```bash
git fetch --no-tags origin main
git merge origin/main
```

On a conflict in the three canonical documents, their mirrors or `LEGAL_DOC_SHAS`, the merged legal-only text
is authoritative. Keep it as merged and reapply only this PR's own delta on top (the GDPR §6 Cloudflare R2
DPA date and this PR's `Last Updated` entries). Never use a blanket "keep ours". Then recompute the three pins
and check them:

```bash
sha256sum docs/legal/privacy-policy.md docs/legal/data-protection-disclosure.md docs/legal/gdpr-policy.md
bash apps/web-platform/scripts/check-tc-document-sha.sh
```

Copy each printed hash into its `LEGAL_DOC_SHAS` entry in `apps/web-platform/lib/legal/legal-doc-shas.ts`
before the second line. Expected: the check exits 0. Commit the merge, re-run the Draft gate's third line
(expected `draft=true auto=null`; anything else: stop, do not push), then push. Before H1, get a one-line CLO
re-confirmation of the merged delta, recorded as a dated addendum in
`knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md`. The push moves the PR head, so item 4's
required-check line must pass on the new head.

1. Confirm zero in-flight runs of `cla-evidence-timestamp.yml`, list the secret names in both configs that hold
   the CLA pair (capture any deprecated `R2_CLA_EVIDENCE_ADMIN_*` key names), re-check that the soleur-ai reusable
   workflow still has exactly the known callers, and read the second writer's config metadata (`#14361`):

```bash
gh run list --workflow cla-evidence-timestamp.yml --limit 5 --json databaseId,status --jq '[.[] | select(.status != "completed")] | length'
doppler secrets -p soleur -c prd_cla --only-names
doppler secrets -p soleur-cla-evidence -c prd --only-names
gh search code cla-evidence-reusable.yml --owner soleur-ai --json repository,path --jq '.[] | "\(.repository.nameWithOwner) \(.path)"'
doppler configs get prd -p soleur-cla-evidence --json --jq '"locked=\(.locked)"'
```

Expected: `0`; the `prd_cla` name list (record every `R2_CLA_EVIDENCE_ADMIN_*` name as `<admin_key_names>`); the
`soleur-cla-evidence/prd` name list holding `R2_CLA_EVIDENCE_ACCESS_KEY_ID`, `R2_CLA_EVIDENCE_SECRET`,
`R2_CLA_EVIDENCE_ENDPOINT` and `R2_CLA_EVIDENCE_BUCKET`; exactly three callers (`soleur-ai/.github README.md`,
`soleur-ai/.github templates/cla-evidence.yml`, `soleur-ai/soleur-benchmark .github/workflows/cla-evidence.yml`,
measured 2026-12-18); and `locked=true`. A Doppler config lock blocks only rename and delete, not secret writes,
so `locked=true` does not stop the Step 7 write. Any other caller list: stop for a CTO ruling before H4 (a new
caller may read the pair from a config `overwrite-doppler` does not write); once ruled, add that repository to the
Step 7 item 3 sweep and continue. The reads above prove READ access only, not the write right Step 7 needs.

**Second-writer write right (read-only, before H4).** Read the agent's Doppler identity and the project roles on
`soleur-cla-evidence` (project member list, `GET /v3/projects/project/members`; members carry a `roles` array,
each with `access_all_environments`, `environments` and `configs`: docs.doppler.com "Project permissions"). The
token goes to `curl` on stdin, never on the command line or in output:

```bash
doppler me --json | jq -r '"type=\(.type)"'
printf 'authorization: Bearer %s\n' "$(doppler configure get token --plain)" | curl -sS --fail -H @- 'https://api.doppler.com/v3/projects/project/members?project=soleur-cla-evidence' | jq -c '.members[] | {type, slug, roles}'
```

Expected: a `type=` that is not a service token (a service token reaches only its own config), and a member entry
for this identity, or for a group it belongs to, holding a role that covers `prd` (`access_all_environments: true`,
or `prd` in `environments` or `configs`) and carries the **Manage Secrets** permission
(`enclave_project_config_secrets_write`, docs.doppler.com "Custom roles"). A role that is only View Secrets, no
entry, or an HTTP error (the identity cannot list the members): stop before H4; the owner grants the role
(`Operator-reserved:`, Doppler dashboard), then re-run both lines.

This read is evidence, not proof. A workplace Owner or Admin reaches every project without a member entry, and a
change-request policy on `prd` can still refuse a direct write; only a write proves the right, and a no-op write
as a probe is a production write that ruling R12 rejected. The residual case is routed at Step 7:
`overwrite-doppler` writes `soleur-cla-evidence/prd` FIRST, so a missing right fails there before
`soleur/prd_cla` is touched (`error reason=write-secret-failed config=soleur-cla-evidence-prd`, no `live_config=`).

The wrapper fetches both CLA ledgers itself (`jikig-ai/soleur` and `soleur-ai/.github`, branch `cla-signatures`,
fixed `https` URLs) into this checkout's `refs/worktree/soleur-ledger/<owner>`, so no `git fetch` is needed for
the signer gate. Each record is classified against the ledger of the owner of its `pr_of_record.repo`.

2. Read the live legacy S3 key prefix (never `bb4a334a` / `CF_API_TOKEN_R2`):

```bash
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh key-prefixes
```

Expected: one 8-hex prefix `<old_cla_prefix>`, not `bb4a334a`.

3. Probe read-only whether `CF_API_TOKEN_R2_SOLEUR` (`soleur-r2-account-tokens/prd`) can call the R2 Lock Rule
   endpoint, on the existing Soleur bucket `soleur-terraform-state`:

```bash
doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'set -o pipefail; source scripts/lib/bearer-curl.sh && bc_curl p6-lock-probe "Authorization:Bearer :CF_API_TOKEN_R2_SOLEUR" -- -sS --max-time 30 https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/soleur-terraform-state/lock | jq -c "{success, errors: [.errors[]?.code], rule_count: ((.result.rules // []) | length)}"'
```

Expected: `{"success":true,"errors":[],"rule_count":<n>}`. Record `lock_token=soleur`: Step 5 reuses
`CF_API_TOKEN_R2_SOLEUR`. On `"success":false` with an auth error code, record `lock_token=fallback`: Step 5
uses the 1-hour fallback token. A GET proves read scope only. If Step 5's Lock Rule PUT later fails with an
auth error, switch to `lock_token=fallback` and re-run Step 5.

4. Re-confirm that PR `#14284` is still draft with auto-merge disarmed (the Draft gate above did the
   conversion), that every required check other than `test` passes on the current head (after any Rebase rule
   push), and that a full-battery `test` passes on that same head. While `CI_DRAFT_LIGHT` is `on`, the PR's own
   `test` concludes red by design on a draft (`draft: full battery owed at ready`, ADR-276 S3), so the test
   evidence comes from a `workflow_dispatch` run of `ci.yml` on this branch, which has no draft-light skip.
   The dispatch is not a push and does not change the draft state, so it needs no hold:

```bash
gh pr view 14284 --json state,isDraft,autoMergeRequest --jq '"\(.state) draft=\(.isDraft) auto=\(.autoMergeRequest)"'
gh pr checks 14284 --required --json name,bucket --jq '.[] | select(.name != "test") | "\(.bucket) \(.name)"'
head=$(gh pr view 14284 --json headRefOid --jq .headRefOid); test "$(git rev-parse HEAD)" = "$head" && echo "head-ok $head"
gh workflow run ci.yml --ref feat-13199-p6-cla-evidence-r2-move
gh run list --workflow ci.yml --event workflow_dispatch --branch feat-13199-p6-cla-evidence-r2-move --limit 1 --json databaseId,headSha,createdAt --jq '.[0] | "\(.databaseId) \(.headSha) \(.createdAt)"'
gh run watch <dispatch_run_id> --interval 60 > /dev/null; gh run view <dispatch_run_id> --json headSha,jobs --jq '"\(.headSha) " + ([.jobs[] | select(.name == "test") | .conclusion] | join(","))'
```

`<dispatch_run_id>` is the first field of the `gh run list` line. Use it only if its `headSha` is `$head` and its
`createdAt` is after the dispatch; otherwise wait a few seconds and re-run that line.

Expected: `OPEN draft=true auto=null`; every line of the second command starts `pass`; `head-ok <sha>`; and the
last command prints exactly `<head> success` for the same `<head>`. A `pending` line: wait and re-run the second
command. Any other `bucket`, a `test` conclusion other than `success`, or a SHA mismatch: stop, and do not start
H1. Anything other than `OPEN draft=true auto=null`: stop and re-run the Draft gate. The PR's own `test` is not
read here; the ready run at Step 9 owes the full battery on the PR itself. The PR stays draft until Step 9. Do
NOT mark it ready or arm `--auto` before Step 9. (Ruled by CTO agent, 2026-12-17: a light-run `test` gives no
test evidence before the irreversible holds, so the dispatched full run on the same head is the evidence. A
failure that appears only on the merge with `main` stays unseen until the Step 9 ready run and the merge queue;
if `main` changes `apps/cla-evidence` between Step 0 and H1, re-run the Rebase rule first.)

5. File the dated, CLO-gated **T+30 legacy `soleur-cla-evidence` deletion issue** carrying the
   `<receipt: post-cutover date + 30 days>` placeholder, separate typed go `O-2`, fresh Soleur manifest proof,
   zero active/threatened IP/DMCA/Art. 17 dispute or litigation hold (`L6-6`), the SEC-1 reverse completeness
   check (every legacy object present on Soleur under the 10-year Lock Rule, SHA-256 identical, before any
   override; any miss keeps the legacy copy), direct CF REST Lock Rule
   `enabled=false` (never `gdpr-override.sh`), `KeyCount=0` verify, P7 cleanup of `scripts/r2-cla-evidence-move.sh`,
   `plugins/soleur/test/r2-cla-evidence-move.test.sh`, `apps/cla-evidence/infra/removed-legacy-tokens.tf`, and
   test-registry files (`scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`,
   `scripts/suite-shard-legs.tsv`), plus CLO L5 register closure. Filed as `#14317` (SEC-1 gate (e) added 2026-12-17); if it is
   open, do not file another.

#### Step 1: pre-copy legacy final timestamp and freeze monthly cron (`Operator-authorizes:` H1)

1. Dispatch the timestamp run, capture its run id (the newest row whose `createdAt` is after the dispatch), and
   wait for it to finish:

```bash
gh workflow run cla-evidence-timestamp.yml --ref main
gh run list --workflow cla-evidence-timestamp.yml --event workflow_dispatch --branch main --limit 1 --json databaseId,createdAt,status --jq '.[0] | "\(.databaseId) \(.createdAt) \(.status)"'
gh run watch <step1_run_id> --exit-status --interval 30 > /dev/null && echo run-ok
```

Expected: `run-ok`. Then read the month, line count and hash from the run log, and the attempt number:

```bash
gh run view <step1_run_id> --log | grep -oE 'Target month: [0-9]{4}-[0-9]{2}|Manifest lines: [0-9]+, sha256: [0-9a-f]{64}' | sort -u
gh run view <step1_run_id> --json attempt --jq .attempt
```

Record `<step1_yyyy_mm>`, `step1_lines`, `<step1_sha256>` and `<step1_attempt>`. The versioned R2 key is
`<step1_r2_key>` = `timestamps/<step1_yyyy_mm>/manifest-<step1_run_id>-<step1_attempt>.jsonl` (the `.tsr` sits
beside it). The run squash-merges its own PR into `cla-signatures`, so fetch it and pin the commit and file:

```bash
git fetch --no-tags origin +refs/heads/cla-signatures:refs/remotes/origin/cla-signatures
git rev-parse origin/cla-signatures
git show origin/cla-signatures:timestamps/<step1_yyyy_mm>/manifest.jsonl > <out_dir>/step1-manifest.jsonl
sha256sum <out_dir>/step1-manifest.jsonl
wc -l < <out_dir>/step1-manifest.jsonl
```

Record the SHA as `<step1_git_sha>` (`pre_migration_git_sha`). Expected: the file hash equals `<step1_sha256>`
and the line count equals `step1_lines`. A mismatch means the run's PR did not merge yet: re-fetch, then stop
if it still differs. `<out_dir>` is a local directory outside the repository that is kept until Step 11.

2. Disable ONLY `cla-evidence-timestamp.yml` (keep required check `cla-evidence.yml` enabled):

```bash
gh workflow disable cla-evidence-timestamp.yml
```

#### Step 2: provision unlocked Soleur bucket, verify posture and create staging config (`Operator-authorizes:` H2)

1. From the PR-head checkout (see **Where to run**), drop any cached backend, then run the guarded state-forget
   and the targeted bucket apply in one launch. The launch supplies the state-backend pair from
   `soleur-infra-privileged/prd` (`TF_STATE_AWS_*`, mapped to `AWS_*`) and `CF_API_TOKEN_R2_SOLEUR` from
   `soleur-r2-account-tokens/prd` (mapped to `TF_VAR_cf_api_token`). `TF_VAR_cf_account_id` is the public Soleur
   account id. `cf_admin_token` is not needed: the targeted plan does not touch the Lock Rule resource.

```bash
rm -rf apps/cla-evidence/infra/.terraform
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c '
set -euo pipefail
export AWS_ACCESS_KEY_ID="$TF_STATE_AWS_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$TF_STATE_AWS_SECRET_ACCESS_KEY"
export TF_VAR_cf_api_token="$CF_API_TOKEN_R2_SOLEUR" TF_VAR_cf_account_id=66d4f93f7397f196544e9fe84c3557c2
unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY CF_API_TOKEN_R2_SOLEUR
D=apps/cla-evidence/infra
P=$(mktemp -p /dev/shm p6-step2.XXXXXXXX)
trap "shred -u $P 2> /dev/null; rm -f $P" EXIT
terraform -chdir=$D init -input=false -reconfigure -no-color > /dev/null
st=$(terraform -chdir=$D state list) || { echo state-read-failed; exit 2; }
s=""
if printf "%s\n" "$st" | grep -Fxq cloudflare_r2_bucket.cla_evidence; then
  s=$(terraform -chdir=$D state show -no-color cloudflare_r2_bucket.cla_evidence) || { echo state-read-failed; exit 2; }
fi
case "$s" in
  *4d5ba6f096b2686fbdd404167dd4e125*) echo state-owner=legacy && terraform -chdir=$D state rm cloudflare_r2_bucket.cla_evidence ;;
  *66d4f93f7397f196544e9fe84c3557c2*) echo state-owner=soleur; exit 0 ;;
  "") echo state-owner=absent ;;
  *) echo state-owner=unknown; exit 2 ;;
esac
out=$(terraform -chdir=$D plan -input=false -no-color -target=cloudflare_r2_bucket.cla_evidence -out="$P") || { echo plan-failed; exit 2; }
p=$(printf "%s\n" "$out" | sed -n "/^Plan:/p")
echo "$p"
[ "$p" = "Plan: 1 to add, 0 to change, 0 to destroy." ] || { echo plan-unexpected; exit 2; }
terraform -chdir=$D apply -input=false -no-color "$P" | tail -n 3
'
```

Expected on the first run: `state-owner=legacy`, the `Removed 1 resource instance(s).` line,
`Plan: 1 to add, 0 to change, 0 to destroy.` and `Apply complete! Resources: 1 added, 0 changed, 0 destroyed.`
The `state rm` runs only when `state show` names the legacy account, so a retry can never forget the Soleur
bucket. On a retry, `state-owner=soleur` means the bucket is already created and tracked: go to item 2.
`state-owner=absent` means an earlier attempt forgot the legacy instance but did not finish the create: the
launch goes on to plan and apply. `absent` is printed only when `state list` succeeded and does not hold the
address; a failed state read prints `state-read-failed` instead. `state-read-failed`, `state-owner=unknown`,
`plan-failed`, `plan-unexpected`, or an apply `409` (the bucket exists but state lost it): stop for a CTO ruling
before any other Terraform command. The plan file holds variable values, including the token, so it is
written to a `mktemp` file on tmpfs (`/dev/shm`), never inside the checkout, and the `trap` shreds it on exit.

2. Run the read-only posture GETs on Soleur `soleur-cla-evidence` (`L6b`, `L6c`) and the Lock endpoint:

```bash
doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'set -o pipefail; source scripts/lib/bearer-curl.sh || exit 1; B=https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/soleur-cla-evidence; for p in bucket domains/managed domains/custom lifecycle lock; do u="$B/$p"; [ "$p" = bucket ] && u="$B"; bc_curl p6-posture "Authorization:Bearer :CF_API_TOKEN_R2_SOLEUR" -- -sS --max-time 30 "$u" | jq -c --arg p "$p" "{p: \$p} + ." || exit 1; done' | jq -c 'if .success != true then {p, success, errors: [.errors[]?.code]} elif .p == "bucket" then {p, location: .result.location, jurisdiction: .result.jurisdiction} elif .p == "domains/managed" then {p, enabled: .result.enabled} elif .p == "domains/custom" then {p, count: ((.result.domains // []) | length)} elif .p == "lifecycle" then {p, deleting_rules: ([(.result.rules // [])[] | select(.deleteObjectsTransition != null)] | length)} else {p, rule_count: ((.result.rules // []) | length)} end'
```

Expected, five lines: `bucket` with `location` WEUR (in the API's casing) and `jurisdiction` `default` (stop on
`eu` or `fedramp`); `domains/managed` `"enabled":false` (r2.dev off); `domains/custom` `"count":0`;
`lifecycle` `"deleting_rules":0`; `lock` `"rule_count":0` (no Lock Rule before Step 5). Any line with
`"success":false`, or any other value: stop.

3. Create the staging branch config and confirm it has no service tokens:

```bash
doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged
doppler configs tokens -p soleur-infra-privileged -c prd_r2_move_13199 --json | jq length
```

Expected: the second command prints `0`.

#### Step 3: bucket-scoped S3 token mints and legacy admin-token audit (`Operator-reserved:` H3)

1. **`Operator-reserved:` H3, owner.** Mint 2 single-bucket R2 S3 API tokens, one receiver per mint. Record
   the mint UTC (abort at +20h TTL or a +4h cutover window). Start the receiver, then mint on the dashboard:

```bash
python3 -I scripts/r2-mint-receive.py P6_CLA_SOLEUR_ACCESS_KEY_ID P6_CLA_SOLEUR_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199
python3 -I scripts/r2-mint-receive.py P6_CLA_LEGACY_READ_ACCESS_KEY_ID P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199
```

Expected per receiver: `listen http://127.0.0.1:<port>/<nonce>`, `readback <NAME> len=64`,
`readback <NAME> len=32`, last line `ok`. The first takes the Soleur (`66d4f93f...`) Object Read & Write
token on `soleur-cla-evidence` only. The second takes the Legacy (`4d5ba6f0...`) Object Read only token on
`soleur-cla-evidence` only, TTL 1 day. The owner then posts one `H3 token-row` paste line per token
([P6 owner paste lines](#p6-owner-paste-lines)).

Current Chrome blocks the dashboard's `fetch` to `127.0.0.1` (Local Network Access: "Permission was denied
for this request to access the `loopback` address space") unless `https://dash.cloudflare.com` holds the
`local-network-access` permission. In a Playwright-driven browser, grant it before the first mint
(`page.context().grantPermissions(['local-network-access'], { origin: 'https://dash.cloudflare.com' })`) and
probe with a no-cors `GET` to `http://127.0.0.1:<port>/` (a non-nonce path, so the receiver is not consumed).
The success page shows the secret once: on a failed hand-off the token is unusable and must be deleted before
re-minting (observed 2026-12-17, H3).

2. **`Operator-reserved:` H3, owner.** Read the legacy account's R2 token list and post the `H3 admin-audit`
   paste line, saying whether any live legacy token backs a deprecated `R2_CLA_EVIDENCE_ADMIN_*` name. This
   runbook stages no legacy-account credential with API-token read scope, so this read stays with the owner.
3. Verify the staged prefixes are distinct and differ from `<old_cla_prefix>` (read-only):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh key-prefixes --staged --reject-key-prefix <old_cla_prefix>
```

Expected: `key-prefixes soleur_prefix=<8hex> legacy_prefix=<8hex> ...`, each equal to the `key_prefix` in the
owner's matching `H3 token-row` line.

#### Step 4: positive controls, signer stop-gate, copy, dual-side verify and scope probe (`Operator-authorizes:` H4)

1. Run the positive control (`probe-legacy --expect open`), `inventory` (legacy non-empty, Soleur empty, zero
   unknown keys, `probe_count` noted), and `L6-4c` `classify-signers` (MUST emit `hard_abort_count=0`; any
   `hard_abort_count > 0` exits 1 and escalates to CLO with its `hard-abort reason=<class> index=<i>` lines).
   `classify-signers` fetches both ledgers and prints the pin it classified at:

```bash
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-legacy --expect open --expect-key-prefix <old_cla_prefix>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh inventory --side legacy --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh inventory --side soleur --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh classify-signers --staged
```

Expected: `open key_prefix=<old_cla_prefix>`, `inventory side=legacy count=<n> ...` with `<n>` > 0,
`inventory side=soleur count=0 ...`, and
`classified signer_count=<s> excluded_count=<x> hard_abort_count=0 ... exclusion_manifest=<exclusion_manifest> ledger_pin=<ledger_pin>`.
Record `<ledger_pin>` and `<exclusion_manifest>`. `excluded_count` counts CLO class C4 records (an enrolled actor's
comment that is not in the ledger and does not carry the sign phrase): they are not copied, and provenance
carries one hash-only row for each (CLO ruling, `2026-12-counsel-review-13199-p6.md` addendum 2026-12-18).
Passing `<exclusion_manifest>` to `copy` and `verify` is the acknowledgement of that exact set; any other set is
refused (`reason=exclusion-manifest-differ`) before any PUT.

A `hard-abort reason=phrase-unknown index=<i>` line (decision-challenges R13, counsel addendum C5) is an enrolled
actor's comment that is not in the ledger and whose body was never captured (`live-degraded`, null body), so it
can be placed in neither C3 nor C4 from the record. Halt: run nothing further in this step (`copy`, `verify` and
`provenance-seal` all die on it before any PUT). The operator fetches the live comment by the record's
`comment_id`; the CLO places the record in C3 (signer) or C4 (excluded) by a dated ruling; the rerun cites that
ruling in its `p6_step=4` progress comment.

2. Run `copy` (excludes `bootstrap-probe/*`), dual-side `verify`, and the 5-target negative `probe-scope`.
   `<manifest_sha256>` is the `manifest=` field of `copy`'s final `copied mode=… manifest=<hex>` line:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh copy --ledger-pin <ledger_pin> --exclusion-manifest <exclusion_manifest>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh verify --receipt-manifest <manifest_sha256> --ledger-pin <ledger_pin> --exclusion-manifest <exclusion_manifest>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-scope --staged
```

Expected: `copied mode=initial count=<n> excluded_count=<x> copied_count=<n> ... manifest=<manifest_sha256> ...`,
`verified mode=strict-equal count=<n> excluded_count=<x> extra_count=0 probe_count=<n> manifest=<manifest_sha256> exclusion_manifest=<exclusion_manifest> signer_check=on`,
`scope-ok key_prefix=<soleur_prefix>` (HTTP `200` own Soleur bucket; `401`/`403` on all 5 negative targets).
`verify` re-classifies at the pin and checks Soleur against the legacy inventory minus the exclusion set; an
excluded key found on Soleur is refused (`reason=excluded-key-present`). Post a redacted progress comment on `#13199`
with `p6_step=4` and these lines, copied from the wrapper output: `ledger_pin=`, `exclusion_manifest=`,
`excluded_count=` and `hard_abort_count=` from the `classified` line, and `manifest=` from the `copied` line. Step 6
reads `<ledger_pin>` back from this comment (see **P6 progress comments and resume**), never from a fresh
`classify-signers`: a newer tip passes the ancestry check and would silently move the `exclusion-flipped` baseline.

#### Step 5: forget dead legacy tokens, activate 10-year Lock Rule and live-verify WORM (`Operator-authorizes:` H5)

**Blocking precondition (CLO UIR-1):** Step 0 **Gate 0** already passed before H1. Before item 1, re-run its
three live `curl` lines (the `for p in ...` line). Each page must still print `<n>` >= 1. On a `0` or a `curl`
error (the exception was reverted, or a docs deploy rolled back), stop. Do not activate the Lock Rule until
Gate 0 passes again.

1. **Fallback only (`lock_token=fallback` from Step 0.3), `Operator-reserved:` H5, owner.** Mint a 1-hour
   Soleur-account admin token (Account → Cloudflare R2 → Edit, User → API Tokens → Edit) and stage it with the
   `H5 fallback` paste line ([P6 owner paste lines](#p6-owner-paste-lines)). Skip this item when
   `lock_token=soleur`.
2. From the PR-head checkout (re-run the **Where to run** check), run the state-only forget of both dead legacy
   `iam.tf` tokens (`-refresh=false`, zero `/user/tokens/{id}` API calls), then the full root apply that
   activates the bucket-wide 10-year R2 Lock Rule (`null_resource.cla_evidence_object_lock`, `prefix: ""`,
   `enabled: true`, `maxAgeSeconds = 315360000`). With `lock_token=soleur` the launch maps
   `CF_API_TOKEN_R2_SOLEUR` to both `TF_VAR_cf_api_token` and `TF_VAR_cf_admin_token`:

```bash
rm -rf apps/cla-evidence/infra/.terraform
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c '
set -euo pipefail
export AWS_ACCESS_KEY_ID="$TF_STATE_AWS_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$TF_STATE_AWS_SECRET_ACCESS_KEY"
export TF_VAR_cf_api_token="$CF_API_TOKEN_R2_SOLEUR" TF_VAR_cf_account_id=66d4f93f7397f196544e9fe84c3557c2
export TF_VAR_cf_admin_token="${CF_ADMIN_TOKEN_BOOTSTRAP:-$CF_API_TOKEN_R2_SOLEUR}"
unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY CF_API_TOKEN_R2_SOLEUR CF_ADMIN_TOKEN_BOOTSTRAP
D=apps/cla-evidence/infra
PA=$(mktemp -p /dev/shm p6-step5a.XXXXXXXX)
PB=$(mktemp -p /dev/shm p6-step5b.XXXXXXXX)
trap "shred -u $PA $PB 2> /dev/null; rm -f $PA $PB" EXIT
terraform -chdir=$D init -input=false -reconfigure -no-color > /dev/null
s=$(terraform -chdir=$D state show -no-color cloudflare_r2_bucket.cla_evidence) || { echo state-read-failed; exit 2; }
case "$s" in *66d4f93f7397f196544e9fe84c3557c2*) echo state-owner=soleur ;; *) echo state-owner=not-soleur; exit 2 ;; esac
terraform -chdir=$D plan -input=false -no-color -refresh=false -target=cloudflare_api_token.cla_evidence_object_write -target=cloudflare_api_token.cla_evidence_state_write -out="$PA" > /dev/null || { echo plan-failed; exit 2; }
sa=$(terraform -chdir=$D show -no-color "$PA") || { echo show-failed; exit 2; }
d=$(printf "%s\n" "$sa" | awk "/will be (created|destroyed)|must be replaced/ {n++} END {print n+0}")
[ "$d" = 0 ] || { echo forget-plan-unexpected; exit 2; }
terraform -chdir=$D apply -input=false -no-color "$PA" | tail -n 3
terraform -chdir=$D plan -input=false -no-color -out="$PB" > /dev/null || { echo plan-failed; exit 2; }
sb=$(terraform -chdir=$D show -no-color "$PB") || { echo show-failed; exit 2; }
printf "%s\n" "$sb" | awk "/^  # |^Plan:/"
c=$(printf "%s\n" "$sb" | awk "/^  # cloudflare_r2_bucket\.cla_evidence / {n++} END {print n+0}")
[ "$c" = 0 ] || { echo plan-touches-bucket; exit 2; }
terraform -chdir=$D apply -input=false -no-color "$PB" | tail -n 3
terraform -chdir=$D state list
'
```

With `lock_token=fallback`, insert
`doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets CF_ADMIN_TOKEN_BOOTSTRAP --`
after the second `doppler run ... --` and before `/usr/bin/env`; the script then maps `CF_ADMIN_TOKEN_BOOTSTRAP`
to `TF_VAR_cf_admin_token`. Expected: `state-owner=soleur`; the forget plan creates, destroys and replaces
nothing (it only forgets the two token addresses, or is empty on a retry); the full plan prints only
`# null_resource.cla_evidence_object_lock must be replaced` (its account trigger changed; on a retry after
success it is empty) and never touches the bucket; then `state list` prints exactly
`cloudflare_r2_bucket.cla_evidence` and `null_resource.cla_evidence_object_lock`. `state-read-failed`,
`state-owner=not-soleur`, `plan-failed`, `show-failed`, `forget-plan-unexpected` or `plan-touches-bucket`:
stop for a CTO ruling. Every Terraform read is captured and checked before it is counted, so a failed `show`
or `plan` stops the launch instead of counting as zero matches. Both plan files go to `mktemp` files on
`/dev/shm` and the `trap` shreds them on exit (they hold the token values). If Terraform refuses `-target` on the
two addresses that now live only in `removed` blocks, stop: the fallback is
`terraform -chdir=apps/cla-evidence/infra state rm cloudflare_api_token.cla_evidence_object_write cloudflare_api_token.cla_evidence_state_write`
in the same launch (equally state-only), on its own go. A Lock Rule PUT auth failure with `lock_token=soleur`: do item 1,
then re-run this item with the fallback insert.

3. Verify the live 10-year Lock Rule and run `probe-worm` (it selects the first canonical key and asserts
   `409`/`403 ObjectLockedByBucketPolicy`). `main.test.sh --live` needs `CF_ADMIN_TOKEN_BOOTSTRAP`,
   `CF_ACCOUNT_ID` and `R2_CLA_EVIDENCE_BUCKET`; the launch maps `CF_API_TOKEN_R2_SOLEUR` onto the first (with
   `lock_token=fallback`, launch from `-p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets CF_ADMIN_TOKEN_BOOTSTRAP`
   instead and drop the mapping):

```bash
doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'CF_ADMIN_TOKEN_BOOTSTRAP="$CF_API_TOKEN_R2_SOLEUR" CF_ACCOUNT_ID=66d4f93f7397f196544e9fe84c3557c2 R2_CLA_EVIDENCE_BUCKET=soleur-cla-evidence /usr/bin/bash --noprofile --norc apps/cla-evidence/infra/main.test.sh --live --strict-rule-count'
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-worm --staged
```

Expected: `OK: apps/cla-evidence/infra static + live checks passed.` and `worm=ok`.

4. **Fallback only, `Operator-reserved:` H5, owner.** Self-revoke the 1-hour token and delete it from the
   branch config (never self-revoke `CF_API_TOKEN_R2_SOLEUR`):

```bash
r=$(doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets CF_ADMIN_TOKEN_BOOTSTRAP -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'red() { printf "%s\n" "$*" >&2; }; green() { printf "%s\n" "$*"; }; yellow() { printf "%s\n" "$*" >&2; }; source apps/cla-evidence/scripts/_cf-admin-token.sh && id=$(cf_token_verify "$CF_ADMIN_TOKEN_BOOTSTRAP") && cf_token_self_revoke "$CF_ADMIN_TOKEN_BOOTSTRAP" "$id"'); printf '%s\n' "$r"
case "$r" in *"admin token self-revoked"*) doppler secrets delete CF_ADMIN_TOKEN_BOOTSTRAP -p soleur-infra-privileged -c prd_r2_move_13199 --yes > /dev/null && echo bootstrap-deleted ;; *) echo self-revoke-unconfirmed ;; esac
```

Expected: the line `admin token self-revoked` (indented by two spaces), then `bootstrap-deleted`. The helper returns 0 even when the revoke
fails, so the Doppler delete is chained on that stdout line, not on the exit code. On `self-revoke-unconfirmed`
(a `WARN:` line on stderr): the owner revokes the token on the Soleur dashboard, posts the `R revoke` paste
line with `fallback_admin_revoked=yes`, then deletes the Doppler key with the `doppler secrets delete ...` part
of the second line by itself. Never delete the key while the token may still be live.

#### Step 6: T0 — pre-revoke drain check, revoke legacy tokens (`Operator-reserved:` H6) and frozen re-verify

**Window W3.** The required check `cla-evidence.yml` fails on every run from the item 2 revoke until the
Step 7 `overwrite-doppler` flip. The window lasts minutes, not seconds: it holds `probe-legacy --poll 300`
(up to 5 minutes), `inventory`, `classify-signers`, `copy --delta` and a full `verify`, run back to back with no
pause. Each failed run, including CLA signing comments, is rerun by the Step 7 item 3 sweep, so no check is lost.
**The same revoke cuts off the soleur-ai second writer (`#14361`):** `soleur-cla-evidence/prd` holds the same legacy
pair (`<old_cla_prefix>`), so `soleur-ai/soleur-benchmark`'s `cla-evidence.yml` also fails until Step 7 rewrites
that config; the Step 7 item 3 sweep reruns those runs too.

1. Confirm zero in-flight `cla-evidence.yml` runs in both writers' repositories (the revoke cuts off both),
   then record `T0_UTC`:

```bash
gh run list --workflow cla-evidence.yml --limit 10 --json databaseId,status --jq '[.[] | select(.status != "completed")] | length'
gh run list -R soleur-ai/soleur-benchmark --workflow cla-evidence.yml --limit 10 --json databaseId,status --jq '[.[] | select(.status != "completed")] | length'
date -u +%Y-%m-%dT%H:%M:%SZ
```

Expected: `0`, `0`, then the UTC time to record as `<T0_UTC>`. Any other count: wait 30 s and re-run the two
count lines; the owner does not revoke until both print `0`.

2. **`Operator-reserved:` H6, owner.** Revoke on the legacy Cloudflare dashboard ONLY: (a) the legacy
   `soleur-cla-evidence` S3 token matching `<old_cla_prefix>`, (b) both dead legacy `iam.tf` tokens
   (`cla_evidence_object_write`, `cla_evidence_state_write`, `#14141`), and (c) any live legacy token backing
   `R2_CLA_EVIDENCE_ADMIN_*`. **NEVER revoke `bb4a334a` (`CF_API_TOKEN_R2`).** Post the `H6 revoke` paste line
   confirming zero write tokens remain on `soleur-terraform-state` beyond `CF_API_TOKEN_R2` and account-admin
   tokens (`#14141`).
3. Confirm legacy revocation (`--poll 300`), take the frozen legacy inventory, re-classify at the current ledger
   tips (so any contributor who signed between Step 4 and T0 is enrolled), then run `copy --delta` (a no-op when
   nothing arrived after Step 4) and `verify`. `<ledger_pin_t0>` and `<exclusion_manifest_t0>` are the
   `ledger_pin=` and `exclusion_manifest=` fields of this `classify-signers` line. `copy --delta` refuses a pin
   older than Step 4's (`ledger-pin-regressed`), a record already on Soleur that is no longer a signer
   (`classification-regressed`) and a Step 4 exclusion that became a signer (`exclusion-flipped`), all before any
   PUT. `<receipt_manifest_sha256>` is the `manifest=` field of `copy --delta`'s final `copied mode=… manifest=<hex>` line:

```bash
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-legacy --expect refused --expect-key-prefix <old_cla_prefix> --poll 300
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh inventory --side legacy --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh classify-signers --staged
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh copy --delta --ledger-pin <ledger_pin_t0> --prior-ledger-pin <ledger_pin> --exclusion-manifest <exclusion_manifest_t0>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh verify --receipt-manifest <receipt_manifest_sha256> --ledger-pin <ledger_pin_t0> --exclusion-manifest <exclusion_manifest_t0>
```

Expected: `refused key_prefix=<old_cla_prefix> code=<401|403>`, the `inventory side=legacy count=...` summary,
`classified ... hard_abort_count=0 ... exclusion_manifest=<exclusion_manifest_t0> ledger_pin=<ledger_pin_t0>`,
`copied mode=delta … manifest=<receipt_manifest_sha256> …`, and
`verified mode=strict-equal count=<n> excluded_count=<x> extra_count=0 probe_count=<n> manifest=<receipt_manifest_sha256> exclusion_manifest=<exclusion_manifest_t0> signer_check=on`.
Record `<receipt_manifest_sha256>` and `frozen_3prefix_count` = `signature_count + allowlist_count + tombstone_count`
from the `inventory side=legacy` summary line (the three prefixes the monthly manifest lists). Post the progress
comment with `p6_step=6` and these lines, copied from the wrapper output: `ledger_pin=` (this is
`<ledger_pin_t0>`), `exclusion_manifest=` (`<exclusion_manifest_t0>`), `excluded_count=` and `hard_abort_count=`
from the `classified` line, and `manifest=` (`<receipt_manifest_sha256>`) from the `copied mode=delta` line.
Step 7, Step 8 and the rollback read these three values back from this comment.

Routing for item 3 (Window W3 is open: both writers' `cla-evidence.yml` fail until Step 7). Step 7 needs
`<receipt_manifest_sha256>` from a passing `copy --delta` and `verify`, so no route below goes on to H7 before
both lines pass. Never re-run with a different pin or exclusion manifest to make a refusal pass. Post `reason=` and
any `index=` in the progress comment on every route:

- `STILL-OPEN code=200` (exit 1, after `--poll 300`): the legacy pair still works, so the revoke has not taken.
  The owner re-checks H6 (a) on the legacy dashboard, then the agent re-runs the `probe-legacy` line. Nothing
  else in item 3 runs until it prints `refused`.
- Exit 2 transport errors (`reason=ledger-fetch-failed`, `list-failed`, `get-legacy-failed`, `get-soleur-failed`,
  `put-soleur-failed`, `probe-failed`): re-run from the failing line once (`copy --delta` skips keys already
  byte-equal on Soleur). On a repeat: halt with W3 open and escalate to the CTO, who rules retry or Branch B.
- Ledger and classification refusals (exit 1): `reason=ledger-pin-not-on-branch` (the `cla-signatures` ledger was
  rewritten), `ledger-pin-regressed`, `cla-ledger-invalid`, `classifier-error`, a `classified ... hard_abort_count=`
  greater than `0` (with its `hard-abort reason=<class> index=<i>` lines), `classification-regressed`,
  `exclusion-flipped` or `exclusion-manifest-differ`: halt with W3 open (`copy --delta` checks all of these before its first PUT).
  Escalate to the CLO for `hard-abort` (including `phrase-unknown`, routed as in Step 4 item 1), `classification-regressed`
  and `exclusion-flipped` (decision-challenges R2)
  and to the CTO for the rest, and to the CTO in every case for how W3 closes. Branch B is not entered on the
  agent's own call here: its legacy check takes `<receipt_manifest_sha256>`, which this step did not produce, so
  the CTO names the manifest it uses (or rules a fix forward). A retry after the ruling re-enters at Step 2.
- Integrity refusals (exit 1): `copy --delta`'s `reason=delta-existing-differ` (an object already on Soleur
  differs from the frozen legacy one), `copy`'s `put-retry-precondition-mismatch` (a PUT retried after a 5xx met
  an object that already exists with different bytes; decision-challenges R18), and `verify`'s `key-set-differ`, `differ`, `manifest-differ`,
  `excluded-key-present`, `empty-object`, `content-sha-mismatch` or any other integrity reason: Soleur's
  content is in doubt. Halt with W3 open and escalate to the CTO, who rules Branch B or a fix forward. Never re-run `copy --delta` to repair it.
- Any other `error reason=`: the P6-wide default (top of **P6 steps**), halting with W3 open.

#### Step 7: close Window W3 — flip live Doppler `soleur-cla-evidence/prd` and `soleur/prd_cla`, live-verify and sweep runs (`Operator-authorizes:` H7)

1. Immediately overwrite both configs that hold the CLA pair, `soleur-cla-evidence/prd` (the soleur-ai reusable
   workflow) first and then `soleur/prd_cla`, each `R2_CLA_EVIDENCE_SECRET` -> `R2_CLA_EVIDENCE_ACCESS_KEY_ID` ->
   `R2_CLA_EVIDENCE_ENDPOINT`, stdin-only, in one run by the agent under H7. Then run live
   `boundary-check --side soleur --live` and the live 5-target `probe-scope` under EACH config. The wrapper names
   the config from the `DOPPLER_PROJECT`/`DOPPLER_CONFIG` that `doppler run` injects, so those two names are in
   every `--only-secrets` list below:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh overwrite-doppler
date -u +%Y-%m-%dT%H:%M:%SZ
doppler run --no-fallback -p soleur-cla-evidence -c prd --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ENDPOINT,R2_CLA_EVIDENCE_BUCKET,DOPPLER_PROJECT,DOPPLER_CONFIG -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side soleur --live --receipt-manifest <receipt_manifest_sha256>
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ENDPOINT,R2_CLA_EVIDENCE_BUCKET,DOPPLER_PROJECT,DOPPLER_CONFIG -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side soleur --live --receipt-manifest <receipt_manifest_sha256>
doppler run --no-fallback -p soleur-cla-evidence -c prd --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,DOPPLER_PROJECT,DOPPLER_CONFIG -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-scope
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,DOPPLER_PROJECT,DOPPLER_CONFIG -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh probe-scope
```

Expected, in order:

- `overwritten config=soleur-cla-evidence-prd source=soleur key_prefix=<soleur_prefix> activity_at=<UTC>`,
  then `overwritten config=prd_cla source=soleur key_prefix=<soleur_prefix> activity_at=<overwrite_activity_at>`.
  Record the second one's `<overwrite_activity_at>` (the later of the two writes).
- The `date` line: the wall-clock end of the overwrite, recorded as `<overwrite_end_utc>`.
- `before-boundary side=soleur config=soleur-cla-evidence-prd endpoint_ok=true bucket_ok=true count=<n> manifest=<receipt_manifest_sha256>`,
  then the same with `config=prd_cla`.
- `scope-ok key_prefix=<soleur_prefix> config=soleur-cla-evidence-prd`, then `scope-ok key_prefix=<soleur_prefix> config=prd_cla`.
- An `error reason=config-unidentified` (exit 2) means the line ran without `DOPPLER_PROJECT`/`DOPPLER_CONFIG`
  in `--only-secrets`, or under another config: fix the line and re-run it; nothing was read.

Routing for the `overwrite-doppler` line (exit 2, on stderr). `config=` names the config the error is about;
`live_config=` lists the configs already written AND read back on Soleur by this run (absent: none is):

- `error reason=activity-lookup-failed config=<cfg>` (not `-after-write`), with or without `live_config=`: this
  run wrote no key to `<cfg>`. Either a Doppler activity read failed before any write, or all three keys of `<cfg>`
  already held the staged values (a re-run) and the read after the readback failed; on `config=prd_cla` with
  `live_config=soleur-cla-evidence-prd` the second case means `prd_cla` is in fact live too. Either way a re-run is
  harmless: re-run the `overwrite-doppler` line and the `date` line.
- Any `error reason=write-*-failed ...` or `readback-mismatch ...` with `live_config=soleur-cla-evidence-prd`: the
  second writer is live on Soleur and `prd_cla` is not (`written=` names its keys already written). Re-run the
  `overwrite-doppler` line (idempotent: it skips keys already holding the staged value); if it repeats, stop and
  escalate (Branch C rules: never repoint back).
- `error reason=write-key-id-failed config=soleur-cla-evidence-prd ...` or
  `error reason=write-endpoint-failed config=soleur-cla-evidence-prd ...` with no `live_config=` (`written=` names
  the keys already written): the first config is half-written and `prd_cla` is untouched, so neither writer has a
  working pair. Re-run the `overwrite-doppler` line once: it skips each key that already holds the staged value
  and writes only the rest. If it repeats, stop and escalate (Branch C rules: never repoint back).
- `error reason=write-secret-failed config=soleur-cla-evidence-prd` with no `live_config=`: nothing was written
  to either config; the agent's Doppler identity most likely lacks the write right that the Step 0 item 1 role
  read could not prove. Fallback: the owner grants a Manage Secrets role on `soleur-cla-evidence` `prd`
  (`Operator-reserved:`, Doppler dashboard); the agent re-runs the Step 0 item 1 role read, then the unchanged
  `overwrite-doppler` line under the same H7 go. Writing `soleur/prd_cla` alone is not a fallback: the
  wrapper has no single-config mode and ruling R4 fixes the order. A Branch B flip back fails on the same first
  config, so if the grant cannot be made, halt with W3 open and escalate to the CTO.
- `error reason=activity-lookup-failed-after-write config=<cfg> keys_written=<1-3> readback=ok live_config=<cfgs>`
  (normally `keys_written=3`): the configs in `live_config=` ARE written and read back. If `prd_cla` is not in
  `live_config=`, re-run the `overwrite-doppler` line once to finish it (the first config reports
  `activity=unchanged`). Otherwise do NOT re-run
  `overwrite-doppler`: a re-run prints `activity=unchanged` and still no `activity_at`. Use `<overwrite_end_utc>`
  (the `date` line) as `<overwrite_activity_at>`. The writes finished before it, so it is a safe upper bound for
  the item 3 sweep cutoff. Record `activity_source=write-time-bound` in the progress comment, then go on to the
  `boundary-check` line.
- `error reason=readback-mismatch ...` or `error reason=activity-missing ...`: stop (Branch C rules: never
  repoint back) and escalate.

Routing for the `boundary-check` line:

- `error reason=endpoint-mismatch ...` or `error reason=bucket-mismatch ...` (exit 2): that config does not
  hold the Soleur endpoint or the canonical bucket. Re-run `overwrite-doppler` (idempotent) and re-check.
  If it repeats, stop (Branch C rules: never repoint back).
- `after-boundary side=soleur config=<cfg> endpoint_ok=true bucket_ok=true ...`: a legitimate live CI write landed between
  the flip and the check. Run `verify --frozen-subset` (below) to confirm every frozen legacy key is still
  byte-identical on Soleur. Expected:
  `verified mode=frozen-subset count=<n> excluded_count=<x> extra_count=<n> probe_count=<n> manifest=<hex> exclusion_manifest=<exclusion_manifest_t0> signer_check=on`.
- `unknown side=soleur ...`: Branch C (halt, fix forward).

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh verify --frozen-subset --receipt-manifest <receipt_manifest_sha256> --ledger-pin <ledger_pin_t0> --exclusion-manifest <exclusion_manifest_t0>
```

2. Remove each deprecated `R2_CLA_EVIDENCE_ADMIN_*` key found in Step 0 (agent, H7; never touch
   `R2_CLA_EVIDENCE_BUCKET`). When Step 0 found no such name, run only the second line (it must list none):

```bash
( names='<admin_key_names>'; [ -n "${names//[[:space:]]/}" ] || { echo "REFUSED name=empty"; exit 2; }; for n in $names; do [[ "$n" =~ ^R2_CLA_EVIDENCE_ADMIN_[A-Z0-9_]+$ ]] || { echo "REFUSED name=$n"; exit 2; }; done; doppler secrets delete $names -p soleur -c prd_cla --yes > /dev/null && echo admin-keys-deleted )
doppler secrets -p soleur -c prd_cla --only-names
```

Expected: `admin-keys-deleted`, then a name list with no `R2_CLA_EVIDENCE_ADMIN_*` name. The guard checks every
name before any delete runs: one name that does not start with `R2_CLA_EVIDENCE_ADMIN_` prints `REFUSED` and
deletes nothing. An empty list prints `REFUSED name=empty` (exit 2) and never calls the delete. On any
`REFUSED`, stop: re-read the Step 0 list and fix `<admin_key_names>`; never widen the pattern.

3. Sweep the runs that failed in Window W3. First compute the two bounds (whole seconds, `Z` suffix, so they
   compare as strings with GitHub's `createdAt`):

```bash
date -u -d "@$(( $(date -u -d '<T0_UTC>' +%s) - 900 ))" +%Y-%m-%dT%H:%M:%SZ
date -u -d "@$(( $(date -u -d '<overwrite_activity_at>' +%s) + 60 ))" +%Y-%m-%dT%H:%M:%SZ
```

Record them as `<sweep_from>` and `<drain_cutoff>`. Then wait for the drain: re-run this line every 30 s until
it prints `0` (stop and escalate after 20 minutes):

```bash
gh run list --workflow cla-evidence.yml --created ">=<sweep_from>" --limit 200 --json databaseId,status,createdAt --jq '[.[] | select(.createdAt <= "<drain_cutoff>" and .status != "completed")] | length'
```

List the failed, cancelled and timed-out runs that ended after T0, then rerun each one whose PR does not
target `cla-signatures`:

```bash
gh run list --workflow cla-evidence.yml --created ">=<sweep_from>" --limit 200 --json databaseId,conclusion,updatedAt --jq '.[] | select((.conclusion == "failure" or .conclusion == "cancelled" or .conclusion == "timed_out") and .updatedAt >= "<T0_UTC>") | .databaseId'
for id in <run_ids>; do b=$(gh api "repos/jikig-ai/soleur/actions/runs/$id" --jq '.pull_requests[0].base.ref // "main"') || { echo "base-ref-read-failed id=$id"; continue; }; if [ "$b" = cla-signatures ]; then echo "skip id=$id base=$b"; else gh run rerun "$id" > /dev/null && echo "rerun id=$id base=$b"; fi; done
```

Then the soleur-ai second writer's caller (`#14361`; add any other caller Step 0 item 1 found). Its runs are
not filtered by base ref: `soleur-ai/soleur-benchmark` has no `cla-signatures` branch:

```bash
gh run list -R soleur-ai/soleur-benchmark --workflow cla-evidence.yml --created ">=<sweep_from>" --limit 200 --json databaseId,status,createdAt --jq '[.[] | select(.createdAt <= "<drain_cutoff>" and .status != "completed")] | length'
gh run list -R soleur-ai/soleur-benchmark --workflow cla-evidence.yml --created ">=<sweep_from>" --limit 200 --json databaseId,conclusion,updatedAt --jq '.[] | select((.conclusion == "failure" or .conclusion == "cancelled" or .conclusion == "timed_out") and .updatedAt >= "<T0_UTC>") | .databaseId'
for id in <benchmark_run_ids>; do gh run rerun -R soleur-ai/soleur-benchmark "$id" > /dev/null && echo "rerun repo=soleur-benchmark id=$id"; done
```

Expected: `0` (re-run the first line every 30 s, as above), then the id list, then one `rerun repo=soleur-benchmark id=<id>`
line per id.

`<run_ids>` is the id list the first jikig-ai/soleur listing printed (skip the loop when it is empty). Expected: one
`rerun id=<id> base=<ref>` or `skip id=<id> base=cla-signatures` line per id. Rerun the whole run, without
`--failed` (plan ruling: a `cancelled` run needs a full rerun). Never filter on `headBranch`. A
`base-ref-read-failed` line, or a `gh run rerun` error: re-run the loop for that id alone. If it repeats, stop
and escalate. Never skip a run whose base is unknown.

#### Step 8: Step 3 provenance seal and `origin/cla-signatures` PR (`Operator-authorizes:` H8)

1. Generate the PII-minimized provenance JSONL over the frozen legacy copy set, obtain and verify the FreeTSA
   `.tsr` (`openssl ts -verify` -> `Verification: OK`), persist both files to `--out-dir` before PUTting, and
   upload `timestamps/migration-13199-p6/provenance.{jsonl,tsr}` to Soleur R2 (if a transient 5xx aborts
   mid-upload, resume with `--resume-from <out_dir>`):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh provenance-seal --pre-migration-manifest <step1_sha256> --pre-migration-r2-key <step1_r2_key> --pre-migration-git-sha <step1_git_sha> --out-dir <out_dir> --ledger-pin <ledger_pin_t0> --exclusion-manifest <exclusion_manifest_t0>
```

Expected: `provenance-sealed count=<n> excluded_count=<x> provenance_sha256=<hex> tsr_sha256=<hex> tsr_verified=ok`.
The first line of the JSONL is one `{"disposition":"ledger_pin","ledger_pin":"<ledger_pin_t0>"}` row (decision-challenges
R8): it is not indexed and not counted in `count=`. Each copied record is then a `disposition:"copied"` row; each
excluded record is one `disposition:"excluded"` row holding only `key_sha256` and `sha256`, after the copied rows.
Record `<ledger_pin_t0>` in the receipt and the PR body too: all three must name the same pin.

To resume after a transient failure mid-upload, pass the same `--ledger-pin` and `--exclusion-manifest` and the
legacy read credentials (decision-challenges R16). The resume re-fetches and re-proves the pin, re-walks and
re-classifies both buckets, and refuses before any PUT unless the sealed `ledger_pin` row equals `--ledger-pin`
(`reason=ledger-pin-mismatch`) and the resumed JSONL is byte-identical to the one the walk rebuilds
(`reason=resume-provenance-differ`). `--out-dir` is refused on resume:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh provenance-seal --resume-from <out_dir> --ledger-pin <ledger_pin_t0> --exclusion-manifest <exclusion_manifest_t0>
```

Expected: the same `provenance-sealed ...` line. `ledger-pin-mismatch`, `resume-provenance-differ` or
`resume-files-invalid`: stop; the out-dir is not the seal of this pin and copy set. Never edit it to pass.

2. Open a PR against `cla-signatures` adding the two files from `<out_dir>`, merge it, and check the merged
   bytes. Work in a separate worktree under `<out_dir>`, so this checkout stays on the PR head:

```bash
git fetch --no-tags origin +refs/heads/cla-signatures:refs/remotes/origin/cla-signatures
git worktree add -b p6-provenance-13199 <out_dir>/cla-sig-wt origin/cla-signatures
mkdir -p <out_dir>/cla-sig-wt/timestamps/migration-13199-p6
cp <out_dir>/provenance.jsonl <out_dir>/provenance.tsr <out_dir>/cla-sig-wt/timestamps/migration-13199-p6/
git -C <out_dir>/cla-sig-wt add timestamps/migration-13199-p6/provenance.jsonl timestamps/migration-13199-p6/provenance.tsr
git -C <out_dir>/cla-sig-wt commit -m "chore(cla-evidence): P6 migration provenance seal (#13199)"
git -C <out_dir>/cla-sig-wt push -u origin p6-provenance-13199
gh pr create --base cla-signatures --head p6-provenance-13199 --title "chore(cla-evidence): P6 migration provenance seal" --body "Adds timestamps/migration-13199-p6/provenance.{jsonl,tsr} (RFC 3161 provenance bridge, L6-2 Step 3). pre_migration_git_sha=<step1_git_sha>. ledger_pin=<ledger_pin_t0> exclusion_manifest=<exclusion_manifest_t0>. Ref #13199."
git worktree remove <out_dir>/cla-sig-wt
gh pr merge <prov_pr> --squash
if [ "$(gh pr view <prov_pr> --json state --jq .state)" = MERGED ]; then
  git push origin --delete p6-provenance-13199 && git branch -D p6-provenance-13199 && echo "merged branch-deleted"
else
  echo "not-merged: stop (keep the branch; do not close the PR)"
fi
git fetch --no-tags origin +refs/heads/cla-signatures:refs/remotes/origin/cla-signatures
git show origin/cla-signatures:timestamps/migration-13199-p6/provenance.jsonl | sha256sum
git show origin/cla-signatures:timestamps/migration-13199-p6/provenance.tsr | sha256sum
```

`<prov_pr>` is the number in the URL `gh pr create` prints. Its body carries `ledger_pin=` and
`exclusion_manifest=` (the `p6_step=6` comment's values). The sealed JSONL's first line carries the same pin
(decision-challenges R8); the PR body, the receipt and that row must all name the same value, and a mismatch is a
hard stop. The worktree is removed before
the merge and the merge runs without `--delete-branch`, so gh never tries to delete a branch that is checked out in a worktree;
the two branch deletes run after the state check. Expected: `MERGED`, then the two hashes equal
`provenance_sha256` and `tsr_sha256` from item 1. A mismatch, or a state other than `MERGED`: stop, and
never re-upload to R2 (the R2 copies are WORM-locked).

#### Step 9: live PR `#14284` check on Soleur and merge (`Operator-authorizes:` H9)

Before item 1 (still draft), check the date of this PR's own GDPR `Last Updated` entry (CLO, 2026-12-17: the
entry must carry the day the PR publishes, and #14337's December 17 entry after it stays exactly as merged):

```bash
grep -m1 -o '^\*\*Last Updated:\*\* [A-Z][a-z]* [0-9]*, [0-9]* \*(Updated Section 6' docs/legal/gdpr-policy.md
date -u '+%B %-d, %Y'
```

If the two dates differ, change only that first entry's date (and the mirror's header and first entry in
`plugins/soleur/docs/pages/legal/gdpr-policy.md`) to the second line's date, re-pin `gdpr-policy` in
`LEGAL_DOC_SHAS`, run `bash apps/web-platform/scripts/check-tc-document-sha.sh` (expected exit 0), commit,
re-run the Draft gate's third line (expected `draft=true auto=null`), push, and re-run Step 0 item 4 on the new
head. Equal dates: nothing to change.

1. Mark PR `#14284` ready (the first act of H9; it was draft since Step 0), find its `cla-evidence` run, rerun
   it (without `--failed`) and wait for green against Soleur (`worm-duplicate-quarter` or HTTP `200` on a
   quarter boundary):

```bash
gh pr ready 14284
gh pr checks 14284 --json name,state,link --jq '.[] | select(.name | test("cla-evidence")) | "\(.state) \(.link)"'
gh run rerun <run_id>
gh run watch <run_id> --exit-status --interval 30 > /dev/null && echo run-ok
```

`<run_id>` is the number after `/actions/runs/` in the printed link. Expected: `run-ok`.

2. Arm merge via `soleur:ship` (`gh pr merge 14284 --squash --auto --match-head-commit <sha>`) through the
   normal merge queue and monitor via `plugins/soleur/scripts/monitor-pr-checks.sh` until `MERGED`
   (automatically closing `#14141`).

#### Step 10: post-merge Soleur timestamp seal (`Operator-authorizes:` H10)

1. Re-enable and dispatch `cla-evidence-timestamp.yml` on post-merge `main`, then capture and wait for the run
   exactly as in Step 1 (record `<step4_run_id>`, `<step4_yyyy_mm>`, `step4_lines`, `<step4_sha256>`):

```bash
gh workflow enable cla-evidence-timestamp.yml && gh workflow run cla-evidence-timestamp.yml --ref main
gh run list --workflow cla-evidence-timestamp.yml --event workflow_dispatch --branch main --limit 1 --json databaseId,createdAt,status --jq '.[0] | "\(.databaseId) \(.createdAt) \(.status)"'
gh run watch <step4_run_id> --exit-status --interval 30 > /dev/null && echo run-ok
gh run view <step4_run_id> --log | grep -oE 'Target month: [0-9]{4}-[0-9]{2}|Manifest lines: [0-9]+, sha256: [0-9a-f]{64}' | sort -u
git fetch --no-tags origin +refs/heads/cla-signatures:refs/remotes/origin/cla-signatures
git show origin/cla-signatures:timestamps/<step4_yyyy_mm>/manifest.jsonl > <out_dir>/step4-manifest.jsonl
```

2. Define `audited_post_cutover_3prefix_count` = `step4_lines - 1 - frozen_3prefix_count`: the number of
   `signatures/`, `allowlist/` and `tombstones/` keys written to Soleur by live CI after the Step 7 flip (the
   `1` is the manifest's header line). Check it right after the Step 4 run, with the Soleur staged pair (still
   present until Step 11):

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh inventory --side soleur --staged
jq -n --slurpfile a <out_dir>/step1-manifest.jsonl --slurpfile b <out_dir>/step4-manifest.jsonl '[$a[1:][] | del(.last_modified)] - [$b[1:][] | del(.last_modified)] | length'
jq -n --slurpfile a <out_dir>/step1-manifest.jsonl --slurpfile b <out_dir>/step4-manifest.jsonl '[$b[1:][].key] - [$a[1:][].key] | length'
```

Expected:

- `audited_post_cutover_3prefix_count` >= 0, so `step4_lines == frozen_3prefix_count + 1 + audited_post_cutover_3prefix_count`.
- The Soleur `inventory` summary's `signature_count + allowlist_count + tombstone_count` >= `step4_lines - 1`
  (equal unless a CI write landed after the Step 4 listing).
- The first `jq` prints `0`: every Step 1 row (minus `last_modified`) is in Step 4.
- The second `jq` prints `step4_lines - step1_lines`: the keys new since Step 1 are the Step 6 delta keys plus
  the post-cutover keys.

Any other result: stop for a CTO ruling, and compare the rows locally (never post keys). The Step 1 manifest
stays preserved at `<step1_git_sha>` and at `<step1_r2_key>`, even though Step 4 overwrites the month's file
at `origin/cla-signatures` HEAD.

#### Step 11: teardown temp creds, archive audit logs, post receipt and populate T+30 date (`Operator-reserved:` H11a, `Operator-authorizes:` H11b)

1. **`Operator-reserved:` H11a, owner.** In one final Cloudflare dashboard session, delete the temporary 1-day
   legacy Object Read token (`P6_CLA_LEGACY_READ_*`) and export/archive Cloudflare Account Audit Logs (legacy + Soleur) off-repo (`L6-2` Step 4; never commit raw
   audit logs to the public repository). Never revoke the `P6_CLA_SOLEUR_*` token: since Step 7 it is the live
   `soleur/prd_cla` runtime pair. Post the `H11a teardown` paste line.
2. **`Operator-authorizes:` H11b, agent.** Delete the branch config and clean Doppler's fallback files:

```bash
doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes
doppler run clean --all
```

3. Post the redacted P6 receipt on `#13199` (strictly adhering to the allowlist table below), populate the
   concrete earliest T+30 date (`cutover_date + 30d`) in the T+30 deletion issue, and delete `<out_dir>`.

### P6 receipt allowlist (public repo `#13199`, CLO `L6-5b` redaction rules)

Never post contributor GitHub logins, numeric account IDs, comment bodies, PR numbers, full R2 object keys
(especially `allowlist/<principal>/<quarter>.json`), full R2 key IDs, or raw Cloudflare Audit Logs. Only these
bounded fields may appear in `#13199` comments:

| Field | Allowed shape |
|---|---|
| `index` | `1..N` (opaque lexicographic ordinal) |
| `key_class` | `signature`, `allowlist`, `tombstone`, `timestamp`, `provenance`, or `probe` |
| `key_sha256` / `sha256` / `manifest` / `exclusion_manifest` | 64 lowercase hex chars |
| `ledger_pin` | `jikig-ai@<40 hex>,soleur-ai@<40 hex>` (public ledger commit SHAs) |
| `config` / `live_config` | `prd_cla`, `soleur-cla-evidence-prd`, or `soleur-cla-evidence-prd,prd_cla` |
| `disposition` | `ledger_pin` (one row, first line of the provenance JSONL), `copied` or `excluded` |
| `bytes` | integer byte length |
| `etag` / `legacy_etag` / `soleur_etag` | 32 lowercase hex chars (optional `-N` multipart suffix on `legacy_etag`) |
| `key_prefix` / `account_prefix` | 8 lowercase hex chars |
| `count` / `extra_count` / `probe_count` / `signer_count` / `excluded_count` / `hard_abort_count` / `rule_count` | non-negative integer |
| `hard-abort reason=` | `bot-actor`, `unknown-ledger-owner`, `comment-id-other-owner`, `actor-not-enrolled`, `signer-hard-abort`, `phrase-unknown` (with `index`) |
| `mode` | `strict-equal` or `frozen-subset` |
| `signer_check` | `on` (`verify` always classifies since `#14361`) |
| `activity_source` | `write-time-bound` (Step 7 `activity-lookup-failed-after-write` route only) |
| `p6_step` | `0` to `11`, or `RB` (first line of every P6 progress comment) |
| `reason` | a wrapper `reason=` token, `[a-z0-9-]+` (a fixed name from `scripts/r2-cla-evidence-move.sh`, never free text) |
| `step1_sha256` / `provenance_sha256` / `step4_sha256` | 64 lowercase hex chars |
| `boundary` / `worm` / `scope` | `before-boundary\|after-boundary\|unknown` / `ok` / `scope-ok` |

### P6 owner paste lines

After each `Operator-reserved:` act the owner types one line back to the agent. A line carries only
allowlist-safe fields: 8-hex key prefixes, 8-hex account prefixes, permission names, the bucket name, TTLs and
counts. Never a full key id, a secret, a token value or a token id. The agent checks each line against the
wrapper output named in the step (for example the `key_prefix` against `key-prefixes --staged`) before it asks
for the next go.

```text
H3 token-row role=soleur account_prefix=66d4f93f permission="Object Read & Write" buckets=soleur-cla-evidence ttl=forever key_prefix=<8hex> mint_utc=<YYYY-MM-DDTHH:MM:SSZ>
H3 token-row role=legacy-read account_prefix=4d5ba6f0 permission="Object Read" buckets=soleur-cla-evidence ttl=1d key_prefix=<8hex> mint_utc=<YYYY-MM-DDTHH:MM:SSZ>
H3 admin-audit live_legacy_tokens_backing_admin_names=<n> key_prefixes=<8hex,...|none>
H5 fallback staged=CF_ADMIN_TOKEN_BOOTSTRAP config=prd_r2_move_13199 account_prefix=66d4f93f scopes="R2 Edit, API Tokens Edit" ttl=1h
H6 revoke revoked_key_prefix=<old_cla_prefix> iam_tokens_revoked=2 admin_tokens_revoked=<n> other_write_tokens_on_soleur-terraform-state=none bb4a334a=untouched
H11a teardown legacy_read_deleted_key_prefix=<8hex> audit_logs_archived=legacy,soleur offsite=yes
RB restore-mint role=legacy-restore account_prefix=4d5ba6f0 permission="Object Read & Write" buckets=soleur-cla-evidence key_prefix=<8hex>
RB read-remint role=legacy-read account_prefix=4d5ba6f0 permission="Object Read" buckets=soleur-cla-evidence ttl=1d key_prefix=<8hex>
R revoke revoked_key_prefixes=<8hex,...> fallback_admin_revoked=<yes|n/a>
```

The H5 fallback admin token is the one value the owner types into Doppler by hand. Use this line (same rules as
[Owner paste lines](#owner-paste-lines): one block at a time, silent `read`, value on stdin only):

```bash
IFS= read -rsp 'CF_ADMIN_TOKEN_BOOTSTRAP: ' v; echo; if [[ "$v" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then printf '%s' "$v" | doppler secrets set CF_ADMIN_TOKEN_BOOTSTRAP -p soleur-infra-privileged -c prd_r2_move_13199 --silent > /dev/null; else echo REFUSED; fi; unset v
```

### P6 rollback (`P6-8`, CTO `P4-28`)

**Precondition (CLO UIR-1):** Step 0 **Gate 0** (legal-only exception PR, `#14330`, merged and live before H1)
and its Step 5 re-check mean the Soleur Lock Rule only ever exists while the aborted-migration override
exception is published. Before any Branch A2/B Lock Rule toggle, re-run Gate 0's three live `curl` lines. If
any page prints `0` or `curl` fails (the exception was reverted, or a docs deploy rolled back), do NOT toggle:
leave the locked duplicate in place, finish the rest of the branch, and defer cleanup until Gate 0 passes again.

Never invoke `apps/cla-evidence/scripts/gdpr-override.sh` for rollback, never erase Soleur credentials before
`delete-destination` completes, and never repoint back to legacy if `boundary-check` reports `after-boundary`
or `unknown` (halt and fix forward). Any pre-merge Soleur Lock Rule `enabled=false` toggle invoked in Branch A2
or B must be recorded in the CLO audit trail (`knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md`
or addendum). Every rollback command needs its own typed go (see **Rollback holds**).

**Disarm the PR** (first act of every branch). The PR is draft since Step 0, so this only confirms it and
drops any auto-merge:

```bash
gh pr view 14284 --json isDraft,autoMergeRequest --jq '"draft=\(.isDraft) auto=\(.autoMergeRequest)"'
gh pr merge 14284 --disable-auto
```

Run the second line only when `auto` is not `null`. Expected end state: `draft=true auto=null`. If the PR is
not draft, run `gh pr ready 14284 --undo`.

**Lock Rule toggle** (Branch A2 and B only, `Operator-authorizes:` per command, by direct CF REST PUT, never
`gdpr-override.sh`). Disable:

```bash
doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'set -o pipefail; source scripts/lib/bearer-curl.sh && bc_curl p6-lock-put "Authorization:Bearer :CF_API_TOKEN_R2_SOLEUR" -- -sS --max-time 30 -X PUT -H "Content-Type: application/json" --data-raw "{\"rules\":[{\"id\":\"cla-evidence-10yr-retention\",\"enabled\":false,\"prefix\":\"\",\"condition\":{\"type\":\"Age\",\"maxAgeSeconds\":315360000}}]}" https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/soleur-cla-evidence/lock | jq -c "{success, errors: [.errors[]?.code]}"'
```

Restore: the same command with `\"enabled\":true`, then the Step 5 item 3 `main.test.sh --live --strict-rule-count`
line. Expected: `{"success":true,"errors":[]}` each time, then `OK: apps/cla-evidence/infra static + live checks passed.`
With `lock_token=fallback`, the Step 5 fallback token was already self-revoked: the owner mints and stages a
fresh one first (`Operator-reserved:`, `H5 fallback` paste line), the launch uses
`-p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets CF_ADMIN_TOKEN_BOOTSTRAP` and the
`:CF_ADMIN_TOKEN_BOOTSTRAP` spec, and the token is self-revoked and deleted after the restore (Step 5 item 4).

**Terraform state after any rollback (A, A2, B): left as-is, on purpose.** No branch re-imports the legacy
bucket or the forgotten tokens.

- After Branch A (before Step 5), state holds the Soleur bucket (emptied, kept), the legacy-trigger
  `null_resource.cla_evidence_object_lock` and both `iam.tf` token resources.
- After A2 or B, state holds the Soleur bucket (emptied, kept), the Soleur-trigger `null_resource` (the branch
  restores the canonical Lock Rule, so state matches the live rule) and no token resources.
- Why not restore it: the only config allowed to plan this root during and after P6 is the PR-head config. It
  rejects the legacy account id by validation, so a re-imported legacy bucket could not be planned at all. A
  retry of P6 re-enters Step 2, whose guard prints `state-owner=soleur` and moves on to the posture GETs. The
  empty Soleur bucket stays (`prevent_destroy`), and the retry reuses it.
- How the root is planned afterwards: only from a PR `#14284` head checkout (or its successor branch) with the
  Step 2 / Step 5 launch. Never from `main` and never through `bootstrap.sh` until a retry merges: `main`'s
  config still has `iam.tf` and the legacy account, so its plan stops on `prevent_destroy` for the bucket.
  Only after A2 or B (Step 5 forgot the token resources) would that plan also try to create the two `iam.tf`
  tokens; after A they are still in state. A Branch B revert of PR `#14284` (below) puts `main` back on that
  config: the same rule applies. No scheduled job plans this root (`scheduled-terraform-drift.yml` does not
  cover it).
- The dead `iam.tf` tokens: after A or A2 they are still live on the legacy dashboard (H6 never ran). The owner
  may revoke them in the rollback dashboard session (zero consumers), otherwise the retry's Step 6.2 does.
- Record the state contents (resource addresses only) in the rollback progress comment on `#13199`. If P6 is
  abandoned rather than retried, file an issue for a CTO ruling on re-pointing this root's state at legacy
  (`state rm` of the Soleur bucket plus `terraform import` of the legacy bucket) and on disposing of the empty
  Soleur bucket.

- **Branch A (before Step 5 Lock Rule activation — Soleur unlocked, legacy S3 pair still live):** Disarm the
  PR -> run `delete-destination` on unlocked Soleur under `prd_r2_move_13199` (expected `listing-empty side=soleur`)
  -> owner revokes the `P6_CLA_SOLEUR_*` and `P6_CLA_LEGACY_READ_*` tokens and any fallback
  `CF_ADMIN_TOKEN_BOOTSTRAP` (`Operator-reserved:`, `R revoke` paste line) -> delete `prd_r2_move_13199` and
  `doppler run clean --all` (the Step 11 item 2 lines) -> `gh workflow enable cla-evidence-timestamp.yml`:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh delete-destination
```

- **Branch A2 (pre-T0, after Step 5 Lock Rule activation — Soleur WORM-locked, legacy S3 pair still live):**
  Disarm the PR -> Lock Rule toggle disable (recorded in CLO audit trail) -> run the Branch A
  `delete-destination` command (`listing-empty side=soleur`) -> immediately Lock Rule toggle restore and verify
  -> self-revoke any fallback `CF_ADMIN_TOKEN_BOOTSTRAP` -> owner revokes the `P6_CLA_SOLEUR_*` and
  `P6_CLA_LEGACY_READ_*` tokens (`Operator-reserved:`) -> delete `prd_r2_move_13199` and
  `doppler run clean --all` -> `gh workflow enable cla-evidence-timestamp.yml`.
**Branch B (post-T0, `boundary-check --side soleur` == `before-boundary`).**

**Precondition: an unexpired legacy READ pair.** The wrapper's `boundary-check --side legacy --staged`,
`copy --delta` and `delete-destination` read only `P6_CLA_LEGACY_READ_*`. None of them can read the
`P6_CLA_LEGACY_RESTORE_*` pair; only `overwrite-doppler --source legacy` and `key-prefixes --staged` read it.
The READ token has a 1-day TTL from its Step 3 mint. If it has expired (an `unknown side=legacy code=401`
or `code=403` on the legacy staged check), the owner re-mints it first (`Operator-reserved:`, `RB read-remint`
paste line). That `unknown` comes from the expired token, not from the bucket, so it is NOT a Branch C signal:

```bash
python3 -I scripts/r2-mint-receive.py P6_CLA_LEGACY_READ_ACCESS_KEY_ID P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199
```

Sequence: Disarm the PR -> the owner mints one fresh legacy `soleur-cla-evidence` Object R&W pair into
`prd_r2_move_13199` (`Operator-reserved:`, `RB restore-mint` paste line) -> check the three staged prefixes
-> prove legacy is still at the receipt with the READ pair (`before-boundary side=legacy ...`) -> flip
`soleur-cla-evidence/prd` and `soleur/prd_cla` back to legacy FIRST, while Soleur's 10-year Lock Rule is still
active (expected `overwritten config=soleur-cla-evidence-prd source=legacy ...`, then
`overwritten config=prd_cla source=legacy key_prefix=<restore_prefix> activity_at=<restore_activity_at>`) ->
live-check legacy (`before-boundary side=legacy endpoint_ok=true bucket_ok=true ...`) -> wait for the
in-flight `cla-evidence.yml` drain barrier (every run with `createdAt <= <restore_activity_at + 60s>`
`completed`, read as in Step 7 item 3) -> re-check Soleur with `boundary-check --side soleur --staged`:

```bash
python3 -I scripts/r2-mint-receive.py P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY,P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY,P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID,P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh key-prefixes --staged --reject-key-prefix <old_cla_prefix>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_READ_ACCESS_KEY_ID,P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side legacy --staged --receipt-manifest <receipt_manifest_sha256>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID,P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh overwrite-doppler --source legacy
doppler run --no-fallback -p soleur-cla-evidence -c prd --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ENDPOINT,R2_CLA_EVIDENCE_BUCKET,DOPPLER_PROJECT,DOPPLER_CONFIG -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side legacy --live --receipt-manifest <receipt_manifest_sha256>
doppler run --no-fallback -p soleur -c prd_cla --only-secrets R2_CLA_EVIDENCE_ACCESS_KEY_ID,R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ENDPOINT,R2_CLA_EVIDENCE_BUCKET,DOPPLER_PROJECT,DOPPLER_CONFIG -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side legacy --live --receipt-manifest <receipt_manifest_sha256>
doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets P6_CLA_SOLEUR_ACCESS_KEY_ID,P6_CLA_SOLEUR_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-cla-evidence-move.sh boundary-check --side soleur --staged --receipt-manifest <receipt_manifest_sha256>
```

**Branch B abort.** If the Soleur re-check prints `after-boundary` (a CI write reached Soleur before the flip back drained),
abort the rollback cleanly without split-brain loss: immediately re-flip both configs to Soleur with the
Step 7 `overwrite-doppler` line -> the owner revokes the `P6_CLA_LEGACY_RESTORE_*` token on legacy
(`Operator-reserved:`) -> wait `<activity_at + 60s>` for in-flight runs to drain -> run the legacy staged
check above -> if legacy prints `after-boundary`, reconcile any split-brain write onto Soleur with three lines,
none of which reuses a T0 value except `--prior-ledger-pin`: run the Step 6 `classify-signers` line and record its
`ledger_pin=` and `exclusion_manifest=` as `<ledger_pin_rb>` and `<exclusion_manifest_rb>`; run the Step 6
`copy --delta` line with
`--ledger-pin <ledger_pin_rb> --prior-ledger-pin <ledger_pin_t0> --exclusion-manifest <exclusion_manifest_rb>`
and record its final `copied mode=delta ... manifest=<hex>` as `<rb_manifest>`; then run the Step 7
`verify --frozen-subset` line with
`--receipt-manifest <rb_manifest> --ledger-pin <ledger_pin_rb> --exclusion-manifest <exclusion_manifest_rb>`
(the T0 values no longer describe legacy, which gained records during the rollback, so they would die
`exclusion-manifest-differ` or `manifest-differ`). Expected:
`verified mode=frozen-subset count=<n> excluded_count=<x> extra_count=<n> probe_count=<n> manifest=<rb_manifest> exclusion_manifest=<exclusion_manifest_rb> signer_check=on`.
`<ledger_pin_t0>` comes from the `p6_step=6` comment. Post the three values in a `p6_step=RB` comment, route a
refusal as in the Step 6 item 3 routing (W3 is not open here; "halt" means halt in Branch C), then -> enter
Branch C.

**Branch B finish.** ONLY if Soleur is still `before-boundary`: Lock Rule toggle disable -> run the Branch A
`delete-destination` command (it needs the READ pair, see the precondition) -> Lock Rule toggle restore and
verify -> open an append-only superseding PR removing Step 8's provenance files from
`origin/cla-signatures` if already merged -> if PR `#14284` already merged, revert it (below) so the published
legal text and registers no longer say the archive is on Soleur -> sweep failed `cla-evidence.yml` runs (Step 7 item 3, from
`<T0_UTC>`) -> the owner revokes the `P6_CLA_SOLEUR_*` and `P6_CLA_LEGACY_READ_*` tokens
(`Operator-reserved:`; the RESTORE pair is now the live legacy runtime pair and stays) -> delete
`prd_r2_move_13199` and `doppler run clean --all` -> `gh workflow enable cla-evidence-timestamp.yml`.

**Branch B revert of PR `#14284`** (`Operator-authorizes:`, its own go; only if the first line prints `MERGED`).
Work in a separate worktree under `<out_dir>`:

```bash
gh pr view 14284 --json state,mergeCommit --jq '"\(.state) \(.mergeCommit.oid // "none")"'
```

Expected: `MERGED <merge_sha>`. Record the second field as `<merge_sha>`. Any other state (or `none`): skip
this block; there is nothing to revert. Only on `MERGED`, create the worktree and read the parent count:

```bash
git fetch --no-tags origin main
git worktree add -b revert-14284-p6-rollback <out_dir>/revert-wt origin/main
git -C <out_dir>/revert-wt rev-list --parents -n 1 <merge_sha> | awk '{print NF - 1}'
```

On `1` (the Step 9 squash merge), revert with `git -C <out_dir>/revert-wt revert --no-edit <merge_sha>`. On `2`
(a true merge commit), use `git -C <out_dir>/revert-wt revert -m 1 --no-edit <merge_sha>`. The revert covers
code, Terraform, legal docs, Eleventy mirrors, `LEGAL_DOC_SHAS` pins and registers only. Never revert the
legal-only exception from `#14330`: it stays published.

On a conflict (the revert exits non-zero because a later PR changed the same files), list the conflicted paths:

```bash
git -C <out_dir>/revert-wt diff --name-only --diff-filter=U
```

In each listed file, keep the later text and drop only `#14284`'s delta. Then stage each listed path by name
(never `-A`) and finish the revert without an editor:

```bash
git -C <out_dir>/revert-wt add <conflicted_path> [<conflicted_path> ...]
GIT_EDITOR=true git -C <out_dir>/revert-wt revert --continue
```

If a conflict cannot be resolved that way, run `git -C <out_dir>/revert-wt revert --abort` and stop for a
CTO + CLO ruling.

The revert deletes the counsel-review audit (added by `#14284`) and strips this runbook's P6 section. Both are
records that must survive the rollback, and the CLO addendum below goes into that audit. Restore both from the
merge commit and fold them into the revert commit:

```bash
git -C <out_dir>/revert-wt log --oneline <merge_sha>..origin/main -- knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md
git -C <out_dir>/revert-wt checkout <merge_sha> -- knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md
git -C <out_dir>/revert-wt commit --amend --no-edit
git -C <out_dir>/revert-wt diff --quiet origin/main -- knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md && echo audit-kept
```

Expected: the first line prints nothing (no later commit touched either record), then `audit-kept`. If the first
line prints any commit, run the `checkout` line with `origin/main` in place of `<merge_sha>` (so later addenda
are kept), then the `commit --amend` line again. Then re-pin and open the PR:

```bash
sha256sum <out_dir>/revert-wt/docs/legal/privacy-policy.md <out_dir>/revert-wt/docs/legal/data-protection-disclosure.md <out_dir>/revert-wt/docs/legal/gdpr-policy.md
(cd <out_dir>/revert-wt && bash apps/web-platform/scripts/check-tc-document-sha.sh)
git -C <out_dir>/revert-wt push -u origin revert-14284-p6-rollback
gh pr create --base main --head revert-14284-p6-rollback --title "revert: PR #14284 (P6 rollback Branch B)" --body "Reverts #14284 after P6 rollback Branch B: the CLA evidence archive is back on the legacy account, so the PP/DPD/GDPR text, Eleventy mirrors, LEGAL_DOC_SHAS and registers that describe Soleur hosting are reverted in lockstep. The #14330 override exception, the P6 counsel-review audit and the P6 runbook section stay. CLO review required before merge. Ref #13199."
```

Expected: each `LEGAL_DOC_SHAS` entry for the three documents equals its printed hash (on a mismatch, fix the
entry, `git -C <out_dir>/revert-wt add apps/web-platform/lib/legal/legal-doc-shas.ts`, then
`git -C <out_dir>/revert-wt commit --amend --no-edit`, before the push), and the check exits 0. `<revert_pr>`
is the number in the URL `gh pr create` prints. Route the revert PR through CLO before merge: a
`soleur:legal:clo` review of the reverted text and registers. After the review, append the dated Branch B
addendum to the restored audit and push it on the same branch:

```bash
git -C <out_dir>/revert-wt add knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md
git -C <out_dir>/revert-wt commit -m "docs(legal): P6 Branch B CLO addendum (#13199)"
git -C <out_dir>/revert-wt push
```

After CLO sign-off and green checks, remove the worktree first, then merge without `--delete-branch` (gh
cannot delete a branch that a worktree has checked out), then delete the branch:

```bash
git worktree remove <out_dir>/revert-wt
gh pr merge <revert_pr> --squash
if [ "$(gh pr view <revert_pr> --json state --jq .state)" = MERGED ]; then
  git push origin --delete revert-14284-p6-rollback && git branch -D revert-14284-p6-rollback && echo "merged branch-deleted"
else
  echo "not-merged: stop (keep the branch; do not close the PR)"
fi
```

Expected: `MERGED`. Any other state: stop and escalate.

- **Branch C (post-T0, `boundary-check --side soleur` == `after-boundary` or `unknown`):** **HALT and FIX
  FORWARD ONLY.** Never repoint `soleur/prd_cla` back to legacy and never disable Soleur's Lock Rule. Escalate
  to CTO + CLO if integrity or WORM posture is impaired (`L6-6`).

## Related

- [infra-credential-tiers-8209.md](infra-credential-tiers-8209.md): the tiers, the O8/O12 history, and
  local init of this root.
- [cloudflare-account-migration.md](cloudflare-account-migration.md): the #12931 zone-resource move.
- [betterstack-log-query.md](betterstack-log-query.md): Better Stack sources and reads.
