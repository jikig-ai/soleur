---
title: "infra(cloudflare): #13199 P3 pilot, move the git-data-root-key privileged state to the Soleur-account R2 bucket"
type: chore
date: 2026-12-13
slug: infra-r2-p3-privileged-state-pilot
branch: feat-one-shot-13199-p3-privileged-state-pilot
issue: 13199
closes: none
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# #13199 P3 pilot: privileged Terraform state to the Soleur-account R2 bucket

## Overview

The `apps/web-platform/infra/git-data-root-key` root keeps its one state object,
`web-platform/git-data-root-key/terraform.tfstate`, in the bucket `soleur-terraform-state-privileged` on
the legacy Cloudflare account (`4d5ba6f0…`). That object holds the git-data root SSH private key, which is
root on the host storing every connected user's repositories. P2 (#13416, 2026-12-04) created an empty
bucket of the same name on the Soleur account (`66d4f93f…`). This pilot moves the object there.

The bucket name stays the same; the backend **endpoint** picks the account. So the code change is small:
one endpoint literal in the root's `main.tf`, a notice in the apply workflow that prints which endpoint a
run used, one line deleted from the shrink-only census, and the records (ledger, ADRs, C4, legal
registers) that describe where the object lives. The hard part is the cutover: a cross-account copy that
cannot be done server-side, a fence built from credential revocation, and a proof that the copy is exact.

This plan ships everything an agent can prepare in one PR (#14068): the endpoint flip, tests, a committed
copy-and-proof wrapper, the records, and a new runbook. Every irreversible act is a named hold under
`## Operator Holds`, and the cutover runs before the merge.

Ref #13199, #12931; epic #13201. This plan closes nothing: #13199 stays open for P4 to P7.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation — Spec vs. Codebase

| Brief / prior-ruling claim | Reality (verified 2026-12-13) | Plan response |
|---|---|---|
| Copy like O8 (`infra-credential-tiers-8209.md` §State migration: server-side `x-amz-copy-source`) | R2 `CopyObject` copies "within R2" on one account endpoint (developers.cloudflare.com/r2/api/s3/api/, CopyObject); the two buckets sit on two accounts, so no single request can read one and write the other | In-memory stream on the operator workstation, from the legacy read pair to the Soleur pair, with a validated first read and a `Content-MD5` PUT. Ruled by CTO agent (F2, Q2) |
| Item 4 fence: disable every Terraform workflow between the 06:00Z drift run and 18:00Z | This object has one writer, `apply-git-data-root-key.yml` (dispatch-only); drift does not plan this root; `infra-validation.yml` inits it with `-backend=false` | Disable only that workflow, revoke the legacy pair (which every Tier-B job receives through the loader's generic export), no time-of-day window; a 4-hour revoke-to-verdict limit instead. Ruled by CTO agent (F1, Q5) |
| Item 4: "new pairs in Doppler (old staged `_PREV`)" | The loader exports every `soleur-infra-privileged/prd` key to every Tier-B job (generic loop skips only the App-runtime token, the R2 stem and `DOPPLER_TOKEN_TF`), so a `_PREV` would be exported everywhere | Stage no `_PREV`; record only the old access key id prefix in the receipt. Ruled by CTO agent (F3 iii), recorded as a departure |
| The loader's `git-data-root-state-bucket` output tells which bucket a run used | Both accounts hold a bucket named `soleur-terraform-state-privileged`, so `git_data_root_state=privileged` reads the same before and after the move, and the `GIT_DATA_ROOT_STATE_MIGRATED=1` latch compares names only | A notice in the init step prints the endpoint host Terraform configured, read from `.terraform/terraform.tfstate`; it never fails the step; authentication is the guard. No loader code change. Ruled by CTO agent (F4 as amended by R1, R2) |
| Unchanged-plan proof needs a plan-only mode | The workflow has none; adding one needs an `if:` on the apply, which `git-data-root-key.test.sh` forbids (no `if:` from the allowlist through the apply) | Baseline = one normal dispatch from `main` on the legacy account before the fence; proof = the post-merge dispatch prints `verdict=ok` with zero `change` lines and the fingerprint equals the committed anchor. Ruled by CTO agent (F5) |
| Brief: every irreversible act is an `Operator-authorizes:` hold | `operator-holds.md` section 1 puts credential minting on the closed physical list (`Operator-reserved:`); `standing-delegation.md` keeps Doppler credential writes owner-only; a read-only check is never a hold line | Mints, dashboard revokes/deletes and Doppler secret writes are `Operator-reserved:`; disable/enable, the copy, the conditional delete, the dispatches, the config delete and the merge are `Operator-authorizes:`; the probes are `## Class R Checks`. Ruled by CTO agent (F8, G2, R7), recorded as a departure |
| A full 32-hex legacy id in a workflow next to `-backend-config` | `r2-legacy-endpoint-shrink.test.ts` `namesLegacy()` scans every tracked file outside `knowledge-base`; `apply-git-data-root-key.yml` already has the `-backend-config` opener, so a legacy literal there turns the census red; a split literal is a residual the census header says it cannot see | The workflow holds no account literal and no R2 host; the wrapper holds literal hosts but no opener string; both suites build the legacy id and host at runtime from pieces, as the shrink test does, with synthesized ids in fixtures. Ruled by CTO agent (R1) |
| Comment fixes in `r2-soleur-account.tf` and `infra-privileged-environment.tf` go stale after P3 | Any edit under `apps/web-platform/infra/` (outside `git-data-root-key/`) fires a production push apply during the cutover | Defer both to the P4 PR as a checklist line on #13199; edit only the loader comment and the ledger rows in P3. Ruled by CTO agent (F6) |

## Research Insights

### Premise Validation

- #13199 open (`gh issue view 13199`). Its comments were read in full; binding rulings: CTO 7279117255
  (items 3-5), CTO 7359531352 (P2 scope), CTO 7405905577 (token reach; satisfied by #13615, #13690,
  #13788), CLO 7279103731, CLO checklist 7360880788.
- P2 is done: `cloudflare_r2_bucket.terraform_state_privileged_soleur` exists in
  `apps/web-platform/infra/r2-soleur-account.tf` (push-apply run 47389572661, comment 7419418531).
- O8 already moved this object from the shared `soleur-terraform-state` to the legacy
  `soleur-terraform-state-privileged`: repo variable `GIT_DATA_ROOT_STATE_MIGRATED=1` set 2026-09-29;
  last `apply-git-data-root-key.yml` runs 2026-09-29 (success) and 2026-09-16.
- No Soleur-account R2 endpoint exists anywhere in the repo yet (`git grep 66d4f93f…\.r2` returns nothing):
  this is the first.
- `apply-git-data-root-key.yml` is the only reader of the loader's `git-data-root-state-bucket` output and
  the only workflow that uses `GIT_DATA_ROOT_STATE_*` (architecture review, 2026-12-13).
- `soleur-infra-privileged` has exactly one Doppler config, `prd` (names-only read, 2026-12-13).
- `main` has a merge queue (rulesets API, CTO R9).
- Collision pre-check (`collision-precheck.sh 13199`): one hit, PR #14068, which is this branch's own
  draft. No foreign run.
- Open draft PR #13557 (org cutover, updated 2026-12-06) edits other hunks of
  `git-data-root-key/main.tf` (the `github` provider owner and installation id) and `model.c4`.
  Textual conflict risk only; rebase it after this PR merges and merge nothing else that touches this root
  during the fence (CTO F9).

### Property List (Phase 0.6b)

1. P1. After the cutover, every Terraform run of this root reads and writes the state on the Soleur account.
2. P2. During the cutover, no run can write the state on either account (split-brain fence).
3. P3. The Soleur-account object is byte-identical to the legacy one, with equal `lineage` and `serial`,
   proven by re-downloading both sides.
4. P4. A run log shows which account endpoint a run used.
5. P5. The root's plan is unchanged by the move (zero `change` lines, fingerprint equals the anchor).
6. P6. No S3 write pair reaches the legacy copy after the cutover, and it is deleted at T+30 days on its own go.
7. P7. The records (shrink census, encryption ledger, ADR-329, ADR-241, C4, compliance registers, legal
   pages) say where the object lives.
8. P8. The Soleur account is confirmed to be held by the controller before the first object is written.

### Cut List

- `_PREV` staging of the old pair → P2/rollback → a revoked value cannot roll back and a live one widens
  reach; rollback is a fresh mint (CTO F3 iii).
- A plan-only `mode` input → P5 → the normal dispatch's allowlist output plus the remint guard already
  prove it (CTO F5).
- A loader change or new key names → P1/P4 → the endpoint in `main.tf` picks the account and the init
  notice reports it (CTO F3 i, F4).
- A fail-closed account assert and a separate tooling PR before the flip → P4 → the expected id and the
  `main.tf` literal would come from the same commit, so the check is tautological; authentication is the
  guard and a notice gives the signal (CTO R2).
- Disabling every Terraform workflow and the 06:00Z/18:00Z window → P2 → revoking the only write pair
  covers every holder (CTO F1).
- A new dispatch workflow for the copy → P3 → adds one more place that holds the privileged pair (CTO F2).
- An old-SHA re-run as a negative test → P1 → it would apply on legacy if init unexpectedly passed;
  `probe-legacy` under `prd` tests the same values (CTO Q3).
- A merge freeze on all of `main` → P2 → the agent holds back only its own merges on this PR's paths; a
  freeze of `main` is a schedule decision (CTO R9).
- A `--group` selector and multi-object loop in the wrapper → P3 → one group today; added in P4 (CTO R10).

### Relevant files

- `apps/web-platform/infra/git-data-root-key/main.tf`: partial s3 backend (bucket from
  `-backend-config`), endpoint literal on the `endpoints = { s3 = … }` line, `use_lockfile = false`.
- `.github/actions/infra-credentials/action.yml`: `PRIV_BUCKET`/`LEGACY_BUCKET` literals, the
  all-or-none `GIT_DATA_ROOT_STATE_*` pair, the `GIT_DATA_ROOT_STATE_MIGRATED` latch, output
  `git-data-root-state-bucket`, notice `git_data_root_state=privileged|legacy`; loads only `-c prd` and
  exports every name into `$GITHUB_ENV` and as `TF_VAR_*`.
- `.github/workflows/apply-git-data-root-key.yml`: dispatch-only, environment `web-platform-infra-apply`
  (reviewer + main-only branch policy), concurrency `git-data-state`, additive allowlist with the
  anchored-fingerprint remint guard, the init step `Terraform init (root-key root, readonly lock)`, which
  already contains the `-backend-config` census opener.
- `apps/web-platform/infra/git-data-root-key.test.sh`: pins the init step's `-input=false`,
  `-lockfile=readonly` and `-backend-config="bucket=…"` (rows M13, M26 anchor on those exact lines) and
  forbids `if:` from the allowlist through the apply. Editing it would fire the push apply (it sits outside
  the negated glob), so the new pin goes under `plugins/soleur/test/` (CTO F4).
- `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`: `LIVE.roots` holds
  `"apps/web-platform/infra/git-data-root-key/main.tf"`; P3 deletes that line only (P1_BASELINE and
  `CAPS` stay; header §HOW A PHASE SHRINKS IT). It builds the legacy id from pieces at runtime; a split
  literal in another file is a stated residual, not an allowed pattern.
- `scripts/encryption-posture-ledger.json`: rows `cloudflare_r2_bucket.terraform_state_privileged` and
  `cloudflare_r2_bucket.terraform_state_privileged_soleur` (the latter says "P3 must re-evaluate before
  the privileged state moves in").
- `apps/cla-evidence/scripts/_r2-sigv4-curl.sh`: the repo's credential-on-config-channel curl shape
  (ADR-280). Not reusable as is: its argument allowlist refuses `--data-binary @…`, and a body in argv
  would expose the root key in `/proc/<pid>/cmdline`. The new wrapper copies the shape.
- `knowledge-base/engineering/architecture/diagrams/model.c4`: the `cloudflare` system description and the
  `github -> cloudflare` edge description both say the R2 state backend stays on the legacy account; a
  description edit needs `scripts/regenerate-c4-model.sh` (byte-diffed by `ci.yml`).
- `knowledge-base/engineering/architecture/decisions/ADR-329-…-r2-stays.md`: the 2026-12-01 amendment keeps
  the legacy endpoint "until each group's cutover is recorded" and names no place for that record.
- Release/apply triggers: `web-platform-release.yml` fires on `apps/web-platform/**`;
  `apply-web-platform-infra.yml` fires on `apps/web-platform/infra/**` minus `git-data-root-key/**`;
  `version-bump-and-release.yml` fires on `plugins/soleur/**`. This PR fires the web-platform release
  (`main.tf` path, `legal-doc-shas.ts`) and a plugin release, but not the push apply.

### Institutional learnings applied

- `2026-03-21-terraform-state-r2-migration.md`: keep `use_lockfile = false`; a stale `.terraform` from a
  `-backend=false` init breaks the next init. CI runners start clean; the runbook's local recipe says
  `rm -rf .terraform` first.
- `2026-09-11-a-post-write-probe-cannot-be-referenced-to-a-capture-taken-before-the-write.md`: the proof
  re-downloads the destination after the write; nothing is compared to a pre-write capture.
- `2026-03-20-verify-both-source-and-dest-before-migration-planning.md`: the wrapper lists the destination
  first and refuses to copy into a non-empty bucket.
- `2026-05-18-cla-evidence-r2-s3-creds-not-derived.md`: a length check passed on a wrong secret; only a live
  request caught it. Each minted pair is proven by a live signed request before it is relied on, and the
  owner pastes the dashboard's S3 key id and secret, not the API token value.
- `2026-11-18-a-revocation-fix-closed-the-window-i-named-not-the-windows-between-grant-read-and-register.md`:
  the fence is proven by a signed request with the revoked pair (403), not by the dashboard state.
- `2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md`: the cutover gates are
  wrapper refusals and `Gate:` lines, not prose.
- `2026-12-06-key-custody-is-every-copy-not-the-disk.md`: each copy of the object is custody: the legacy
  copy gets a dated deletion issue; the stream never touches disk or argv.
- `2026-12-09-hand-picked-suites-missed-three-readers-of-the-loader-prose.md`: run
  `scripts/test-all.sh --affected` after the loader comment edit, not hand-picked suites.
- `2026-12-03-a-comment-only-sweep-of-one-stale-state-needs-the-subject-grep-not-the-edited-lines.md`:
  the records sweep greps the subject (`soleur-terraform-state-privileged`, `git-data-root-key`, the
  legacy id, "stays on the legacy account") rather than the edited lines.

### External references and CLI verification

- R2 S3 API, CopyObject: "Copies an object from one location to another within R2", one account endpoint
  (developers.cloudflare.com/r2/api/s3/api/, via Context7, 2026-12-13). The same page lists `Content-MD5`,
  `If-None-Match` and `If-Match` for PutObject and does not list `x-amz-checksum-sha256` (CTO Q2).
- curl 8.23.0 locally: `--aws-sigv4`, `-K/--config`, `--data-binary`, `--fail-with-body` present
  (`curl --help all`).
- gh 2.106.0: `gh workflow disable|enable`, `gh workflow run -f`, `gh run watch` present.
- Doppler CLI 3.77.1: `doppler run --only-secrets`, `doppler configs create --environment --name`,
  `doppler configs delete -p --yes` present (`--help`).
- Terraform backend file layout: Terraform 1.17.3 locally wrote `.backend.config.endpoints.s3`. The pinned
  1.10.5 layout is first seen on the post-merge run; the notice degrades to a `::warning::` rather than
  blocking if the read fails (CTO R2).
- tls provider 4.3.0 `resource_private_key.go` implements no `ImportState` (CTO Q6).

### Functional overlap

`soleur:engineering:discovery:functional-discovery`: community Terraform state tools (e.g.
`terraform-state-manager`) exist but none covers a cross-account copy proof or a revocation fence.
Nothing installed.

## Stack Skills

- soleur:typescript-node (repo has `tsconfig.json`; this plan edits one `.ts` test by deleting a line and
  re-pins one `.ts` constant file)
- soleur:nextjs-react (detector: `stack=nextjs`, `app_dirs=apps/web-platform`; no app code is touched)

## Proposed Solution

### One PR (Ruled by CTO agent, 2026-12-13, R2, replacing the F4 two-PR follow-up)

#14068 on this branch carries everything: the endpoint notice, the wrapper and its suite, the runbook,
the endpoint flip, the census line, and the records. The copy runs before the merge; the merge makes the
next dispatch read the Soleur object. A split would add a merge go and a plugin release and buy nothing:
the tooling has no use before the cutover, and the records must be true at the moment the object moves.

Nothing dispatches from this branch: `web-platform-infra-apply` has a main-only branch policy, so the
flipped `main.tf` is inert until merge.

### The endpoint notice (Guard 1)

After `terraform init` succeeds, the init step reads `.backend.config.endpoints.s3` from
`.terraform/terraform.tfstate` and prints `::notice::git_data_root_state_endpoint=<host>`. If the file or
the key cannot be read it prints `::warning::git_data_root_state_endpoint_unreadable` and the step goes on.
It never fails the step, and the workflow holds no account literal and no R2 host, so the shrink census
never matches it (CTO R1, R2). Authentication is the guard: the legacy pair is revoked and the new pair is
refused on the legacy host, both proven at cutover.

### The copy-and-proof wrapper

`scripts/r2-state-move.sh <mode> [args]`, run by the agent, as
`doppler run -p soleur-infra-privileged -c <cfg> --only-secrets <names> -- bash scripts/r2-state-move.sh <mode> …`.
`<cfg>` is `prd` (whose `GIT_DATA_ROOT_STATE_AWS_*` holds the old pair until the overwrite) or the branch
config `prd_r2_move_13199` (whose `GIT_DATA_ROOT_STATE_AWS_*` is overridden with the new Soleur pair and
which adds `R2_MOVE_13199_LEGACY_READ_*`). The loader reads only `-c prd`, so no CI job sees the branch
config (CTO Q1, R6).

- **Constants** sit in one top block: both hosts, the bucket, the expected key set, the validator resource
  address, the credential names (CTO R10). The listing check is "exactly this key set". The block holds
  literal hosts but no census opener string (no `-backend-config`, no `backend "s3"`), so the shrink census
  never matches the file (CTO R1).
- **Mode-to-config fit:** branch-config modes require `R2_MOVE_13199_LEGACY_READ_*` present; `prd` modes
  require it absent; a misfit exits 2 before any request. `--help` prints a table of mode, config, exact
  command and expected output.
- **Credentials:** each pair reaches curl only as a `user = "<id>:<secret>"` line on curl's config channel
  via process substitution (ADR-280 shape); never argv, never a file. Values are judged by the token
  alphabet before any request (refusal prints `SOLEUR_CREDENTIAL_REFUSED`, no value). curl runs under
  `env -i PATH=/usr/bin:/bin`.
- **Key-prefix binding:** every probe and `state-meta` takes `--expect-key-prefix <8>` or, on the control
  run only, `--reject-key-prefix <8>`; it prints the loaded access key id's first 8 characters and exits 2
  on a mismatch. This stops a probe passing on whichever pair a config happens to load (CTO R3).
- **Object bytes** never sit in a shell variable or on disk (CTO F2, Q2; a 0600 buffer file was rejected).
  A command substitution would also drop a trailing newline and change the hash.
- **Output:** only verdict words and non-secret metadata (keys, sizes, ETags, account ids, HTTP codes,
  key id prefixes, the copied SHA-256 and serial), each verdict line with a UTC timestamp.
- **HTTP outcomes** are a closed set per mode: anything outside it (000, 400, 404, 5xx) prints
  `error code=<n>` and exits 2, never a pass.
- **Modes:**
  - `copy-and-prove` (branch config): (1) legacy listing must be exactly the expected key set;
    (2) Soleur listing must be empty, else refuse; (3) GET #1 of the legacy object streams through `tee`
    into in-process MD5 and SHA-256 and a validator: `jq` parses, `lineage` non-empty, `serial` an
    integer, `tls_private_key.git_data_root` present, byte count equal to the listing size, and MD5 equal
    to the listing ETag where it is single-part; (4) GET #2 with `--fail` piped to
    `curl PUT --data-binary @-` carrying `Content-MD5: <base64 from GET #1>` and `If-None-Match: *`, so R2
    rejects a truncated or empty body and refuses to overwrite an object that appeared after the listing
    (412); (5) re-download both sides and compare SHA-256, then `lineage` and `serial`, printing `equal`
    per limb; (6) list both sides again: Soleur exactly the key set, legacy unchanged (same key, size,
    ETag); (7) print `copied sha256=<hex> serial=<n> lineage=<id> new_key_prefix=<8>` for the receipt.
  - `verify` (branch config): steps (5) and (6) only, no PUT (CTO Q1).
  - `probe-legacy --expect open|refused (--expect-key-prefix <8> | --reject-key-prefix <8>) [--poll 300]`
    (`prd`): signed GET of the legacy object. `--expect refused` passes on 401/403 (`refused`); with
    `--poll` it retries every 15 s up to the cap and prints `STILL-OPEN`, exit 1, if 200 persists.
    `--expect open` passes on 200 (`open`); 401/403 prints `UNEXPECTED-REFUSED`, exit 1 (CTO R3).
  - `state-meta --expect-key-prefix <8> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>`
    (`prd`): one read of the Soleur object; prints `before-boundary` (SHA-256 equal to the receipt),
    `after-boundary` (same lineage, serial greater), else `unknown`, exit 1 (CTO Q4).
  - `delete-destination` (branch config): deletes the Soleur object only when a fresh legacy read returns
    200, its lineage equals the destination's, and the destination serial is not greater than the legacy
    serial; the DELETE carries `If-Match: <destination ETag>`. A legacy read that is unreadable or not
    200 refuses, exit 2. Equal hashes delete (CTO R4).

### Cutover sequence (CTO Q1-Q7, R3, R4, R9; spec-flow review)

Copy and prove **before** anything production-affecting, then revoke, re-verify and overwrite. Each step's
command, expected output and failure branch is in `## Operator Holds`, `## Class R Checks` and the
runbook. After each step the agent posts a progress comment on #13199 (step, verdict, UTC time).

0. Pre-flight (runbook): tool versions, Doppler write access, `gh auth status`, approver reachable.
1. The agent files the T+30 deletion issue (no go needed; step B10) and records its number.
2. Baseline dispatch from `main` on the legacy account (hold). Expected: `git_data_root_state=privileged`,
   `verdict=ok`, zero `change` lines, fingerprint diff against the anchor equal. Any `change` line: stop
   for a new CTO ruling.
3. Readiness: the entity read is `Checked:` Jikigai, France; B8 is written; this PR is marked ready, every
   required check is green and `mergeStateStatus` is `CLEAN` on the current head.
4. Owner mints both tokens immediately before step 5. Abort if 20 hours pass since the mint (the
   temporary token's 1-day TTL).
5. Owner creates the branch config (empty). Class R: a names-only read with the `prd`-scoped Tier-B token
   is refused; if not, delete the config and take the before-revoke rollback. Owner sets the four keys;
   Class R: a names-only read lists all four.
6. One go, in order: `gh workflow disable` (gated on no in-flight run), then `copy-and-prove`. On
   `refused` (destination not empty), `error code=412` or exit 2: run `verify`; `equal` continues at step
   7, anything else takes the before-revoke rollback.
7. Control: `probe-legacy --expect open --reject-key-prefix <new>` under `prd` prints `open` and the old
   prefix.
8. Re-check readiness (step 3's PR conditions). Owner revokes the legacy read/write token. **T0: the
   4-hour window starts.** The owner stays reachable until the window closes.
9. `probe-legacy --expect refused --expect-key-prefix <old> --poll 300` under `prd` prints `refused`. On
   `STILL-OPEN`: run it once more; if still open, the owner confirms in the dashboard that the token id is
   gone; do not go on until it prints `refused`.
10. `verify` (branch config) prints `equal` on every limb. On `differ`: `delete-destination` (hold), then
    `copy-and-prove` again; the legacy object is frozen now, so the second copy is final and its receipt
    replaces the first. If `delete-destination` refuses or the second copy fails: `state-meta`; `unknown`
    goes to a CTO ruling.
11. Owner overwrites `GIT_DATA_ROOT_STATE_AWS_*` in `prd` with the new pair.
12. `probe-legacy --expect refused --expect-key-prefix <new>` under `prd` prints `refused` (the values an
    old-SHA run would load cannot reach the legacy account).
13. `state-meta --expect-key-prefix <new>` with the receipt values under `prd` prints `before-boundary`
    (positive control: the new `prd` pair reads the new object; a half-done overwrite fails here).
14. Owner deletes the temporary legacy token; the agent deletes the branch config; a names-only listing
    prints only `prd`.
15. One go: merge through soleur:ship; wait until `gh pr view 14068 --json state,mergeCommit` shows
    `MERGED`; `gh workflow enable`; dispatch `--ref main`; check `gh run view <id> --json headSha` equals
    the merge commit; `gh run watch <id>`. Expected: `git_data_root_state_endpoint=` the Soleur host,
    `git_data_root_state=privileged`, `verdict=ok`, zero `change` lines, fingerprint diff equal. **The
    window closes at `verdict=ok`.** Cut: if auto-merge is not armed by T0+2h30, take the rollback.
16. `state-meta` again (`before-boundary` or `after-boundary`); receipt comment on #13199.

**Window limit:** 4 hours from T0 to a post-merge `verdict=ok`; the temporary token's 1-day TTL is the
outer cap. **Abort triggers:** the 4 hours run out; auto-merge not armed by T0+2h30; any git-data host
incident needing a key apply or a host create or replace (including a `git-data-cutover.yml` "remedy:
dispatch apply-git-data-root-key.yml", which is disabled during the fence); any unexpected output. Each
trigger takes `## Rollback` first, choosing the branch by `state-meta`. If the window runs out after step
11, no pair can write either object until the owner mints one; users are not affected (the running host
reads its key from Doppler).

## Implementation Phases

### Phase A — tooling (no production meaning until merge)

A1. Write the Guard 1 suite first (`plugins/soleur/test/git-data-root-key-state-account.test.sh`), RED
    against the current workflow: it extracts the init step `run:` body by step name with PyYAML (the
    `git-data-root-key.test.sh` technique), runs it under `bash -e` in a scratch dir with a PATH stub
    `terraform` that, for `init`, writes a fixture `.terraform/terraform.tfstate`, and asserts the notice
    and the warning. Fixture hosts use synthesized 32-hex ids built at runtime; no real account id appears
    in the file. Rows per §Guard Contract, Guard 1.
A2. Add the notice to `.github/workflows/apply-git-data-root-key.yml`, init step, as NEW lines after the
    init command: do not append `&&`, `| tee` or anything else to the
    `terraform init -input=false -lockfile=readonly \` line or the `-backend-config="bucket=${STATE_BUCKET}"`
    line (`git-data-root-key.test.sh` M13 and M26 anchor on them). Read with
    `jq -r '.backend.config.endpoints.s3 // empty'`, strip the scheme, print the host; no account literal,
    no R2 host text, no new `env:` key, no `${{ inputs.* }}`, no `if:`, never a non-zero exit. One header
    comment line names the notice and #13199 P3. Green: the new suite,
    `bash apps/web-platform/infra/git-data-root-key.test.sh` (run, not edited),
    `bash tests/scripts/test-infra-privileged-tier-census.sh`,
    `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`.
A3. Write `plugins/soleur/test/r2-state-move.test.sh` first (RED), then `scripts/r2-state-move.sh`. The
    suite stubs `curl` on PATH with a fake R2 that serves listings and objects from a fixture dir, enforces
    `Content-MD5`, `If-None-Match` and `If-Match`, and records argv and the config channel; it builds the
    legacy id and host at runtime from pieces and uses synthesized ids in fixtures. Rows per §Guard
    Contract, Guard 2. Location is deliberate: `scripts/test-all.sh` `SUITE_GLOBS` auto-registers
    `plugins/soleur/test/*.test.sh`, while each `scripts/*.test.sh` needs a hand-added `run_suite` line
    (checked 2026-12-13). `shellcheck` clean; the shrink census green with the wrapper present.
A4. Create `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`: the shared
    model for P3-P7 (fence by revocation, copy proof, rollback boundary by `state-meta`, never repoint;
    multi-object groups and a `--group` selector are P4 work), and the P3 section with one copy-paste line
    per step of the cutover sequence (no placeholders for credential names), expected outputs, failure
    branches, the receipt template (old/new key id prefixes, both account ids, copied SHA-256, serial and
    lineage, ETags, run URLs, operator, UTC times), rollback per stage, the Q6 recovery path, and the
    observability reads (`gh run view --log` filtered to `verdict=` and `git_data_root_state`). No SSH
    anywhere. It also carries:
    - a pre-flight block run before the mints: tool versions (curl, jq, doppler, gh), Doppler login with
      write access to `soleur-infra-privileged`, `gh auth status`, and the `web-platform-infra-apply`
      approver reachable for the whole window;
    - the owner's exact paste lines (`doppler secrets set <NAME> -p soleur-infra-privileged -c <cfg> --silent`
      reading stdin), with a warning against shell history and `!` pastes, and that the values are the
      dashboard's S3 Access Key ID and Secret Access Key, not the API token value;
    - the progress protocol and a "resume mid-window" section that rebuilds the current step from the
      #13199 progress comments;
    - the fingerprint check: diff the run's `git_data_root_key_fingerprint=` log line against
      `apps/web-platform/infra/git-data-root-key.fingerprint` and record the result (the workflow's own
      fingerprint step compares state with Hetzner, not with the anchor file);
    - the revert note (B12).
A5. `infra-credential-tiers-8209.md`: in §State migration and §"The `git-data-root-key` root now needs
    `-backend-config=bucket=…`", add a dated note (2026-12-13, #13199 P3) that O8/O12 are historical, the
    endpoint moves to the Soleur account with #14068, and the procedure is the new runbook. No other edit.
A6. Add `AFFECTED_PLUGINS_SOLEUR_TEST_GIT_DATA_ROOT_KEY_STATE_ACCOUNT_TEST_SH_PATHS=(.github/workflows/apply-git-data-root-key.yml)`
    and `AFFECTED_PLUGINS_SOLEUR_TEST_R2_STATE_MOVE_TEST_SH_PATHS=(scripts/r2-state-move.sh)` to
    `scripts/lib/test-affected-paths.sh` (the file's existing naming). `--affected` may degrade to
    INDEX-UNBOUND when that file changes: then run the consumer suites of the touched registration files
    and the ratchets, and treat CI's full battery as the gate.

### Phase B — flip and records

B1. Shrink census first: delete `"apps/web-platform/infra/git-data-root-key/main.tf",` from `LIVE.roots`
    only. The suite goes RED (`new: … still names the legacy endpoint`) until B2.
B2. `git-data-root-key/main.tf`: endpoint literal to `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`;
    rewrite the backend comment so the file names no legacy id (shrink header: "drop every mention of the
    old id") and says the object lives on the Soleur account since #13199 P3, bucket-scoped pair still
    `GIT_DATA_ROOT_STATE_AWS_*`. `terraform fmt -check`, `terraform init -backend=false && terraform validate`
    in that dir.
B3. (Retired: the expected-id flip. The guard is a notice with no expected id, CTO R2.)
B4. `.github/actions/infra-credentials/action.yml`: comment above `PRIV_BUCKET` and the
    `git-data-root-state-bucket` output description: the root's endpoint is on the Soleur account since
    #13199 P3; the name is shared by both accounts, so the endpoint is reported by the workflow's notice,
    not here. Comment only. `bash .github/actions/infra-credentials/infra-credentials.test.sh` green.
B5. `scripts/encryption-posture-ledger.json`: `terraform_state_privileged_soleur` evidence (holds the
    root-key state from the merge of #14068) and `does_not_defend` re-evaluated (CTO F6): a leaked
    `CF_API_TOKEN_R2_SOLEUR` (three opted-in jobs plus `DOPPLER_TOKEN_TF` holders) or the bucket-scoped
    `GIT_DATA_ROOT_STATE_AWS_*` pair, which the loader exports to every Tier-B job, reads the root key;
    `retrieved_on` refreshed. `terraform_state_privileged` (legacy): holds a stale copy with no S3 write pair
    until its dated deletion; its `does_not_defend` names the legacy-account `CF_API_TOKEN_R2`, which reaches
    objects through the R2 object REST API. `python3 scripts/lint-encryption-posture.py` green.
B6. ADR-329: append "### 2026-12-13 (#13199 P3): the privileged state group is cut over", worded as taking
    effect at the merge: object on the Soleur account, legacy copy read-only until its deletion issue,
    AP-003's "backend and its endpoint are unchanged" no longer true for this root. No status change.
    ADR-241: amendment-log entry: the `GIT_DATA_ROOT_STATE_*` pair is a Soleur-account bucket-scoped
    token; the workflow reports the endpoint beside the `MIGRATED=1` latch; no `_PREV`; the legacy pair is
    revoked.
B7. C4: edit two descriptions in `model.c4`: the `cloudflare` system description, and the
    `github -> cloudflare` edge description, whose part (b) says the R2 state backend "stays on the legacy
    account" and describes the privileged bucket. Both say the privileged state bucket is on the Soleur
    account since #13199 P3 and the other R2 buckets stay legacy until their phases. Run
    `bash scripts/regenerate-c4-model.sh`, then
    `cd apps/web-platform && npx vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts test/c4-canonical-mirror.test.ts`
    (vitest suites, not bun), `bun test plugins/soleur/test/c4-canonical.test.ts`,
    `bash plugins/soleur/test/c4-count-parity.test.sh` and `bash plugins/soleur/test/c4-model-freshness.test.sh`.
B8. Legal records, only after the contracting-entity read (Class R) returns Jikigai, France:
    - `knowledge-base/legal/compliance-posture.md` Cloudflare row and
      `knowledge-base/legal/article-30-register.md` vendor mapping row: the confirmation (entity, country,
      read date; activities 1, 2, 4, 5 on the Soleur account, unconfirmed from 2026-11-18 to the read
      date) and the custody note (CLO L4: first object moves to account `66d4f93f…` with the merge of
      #14068; root and contents, no personal data; same processor and terms, no new recipient, location or
      transfer; no versioning (#7992), provider-managed encryption; legacy copy kept until verified).
      Worded as conditional on the merge, with a dated HTML-comment pointer like the existing ones.
    - The Cloudflare bullet "DPA self-executing via Self-Serve Agreement (verified 2026-03-19)" in
      `docs/legal/gdpr-policy.md`, `docs/legal/privacy-policy.md`, `docs/legal/data-protection-disclosure.md`
      and the three `plugins/soleur/docs/pages/legal/` mirrors: date → the read date, plus each file's Last
      Updated note. Before that, record Cloudflare's public DPA page and its version date in the PR body
      (CLO L5.3).
    - Re-pin `apps/web-platform/lib/legal/legal-doc-shas.ts`;
      `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts` green; run the five
      `docs/legal` gates, then read the edited prose.
    - If the read cannot happen, B8 is not written and the PR does not merge.
B9. Post the F6 checklist line on #13199 for P4 (fix the comments in `r2-soleur-account.tf` header and
    above `cloudflare_r2_bucket.terraform_state_privileged` in `infra-privileged-environment.tf`).
B10. Before the fence starts (cutover step 1; CTO Q7, CPO condition 4), file the deletion issue: "Delete
    the legacy copy of the git-data root-key state (T+30 after #13199 P3)". Body: the date rule (T+30 from
    the post-merge dispatch, filled in from the receipt), its own mint (temporary legacy Object Read &
    Write, TTL 1 day), the delete command, verification (`list-type=2` key count 0), the owner go, and the
    Rollback recovery path for the then single copy. Milestone from `knowledge-base/product/roadmap.md`.
    The merge go cites its number.
B11. `scripts/test-all.sh --affected` green (or the A6 fallback); `npx markdownlint-cli2 --fix` on changed
    `.md`. The PR body carries `## Operator Holds` and `## Class R Checks` verbatim and states that merging
    fires the web-platform release, deploy-docs and a plugin release, and no infra apply.
B12. Revert recipe (CTO R8): the runbook cites the shrink test header (lines 15-17) and its live-tree row
    to record that a revert restoring `main.tf` and its LIVE line stays green; a scratch detached worktree
    runs `git revert --no-commit <merge commit>` (simulated against the PR head before it leaves draft)
    with `legal-doc-shas-guard.test.ts` and `c4-count-parity.test.sh`, and the runbook records the result,
    the legal re-pin and the release and deploy-docs runs a revert triggers.

## Files to Edit

- `.github/workflows/apply-git-data-root-key.yml` (init step notice, header comment line)
- `apps/web-platform/infra/git-data-root-key/main.tf` (endpoint literal, backend comment)
- `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` (one LIVE line deleted)
- `.github/actions/infra-credentials/action.yml` (comments only)
- `scripts/encryption-posture-ledger.json` (two rows)
- `scripts/lib/test-affected-paths.sh` (two `AFFECTED_*_PATHS` arrays, A6)
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (dated pointer, two places)
- `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`
- `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `model.likec4.json` (regenerated)
- `knowledge-base/legal/compliance-posture.md`, `knowledge-base/legal/article-30-register.md`
- `docs/legal/gdpr-policy.md`, `docs/legal/privacy-policy.md`, `docs/legal/data-protection-disclosure.md`
- `plugins/soleur/docs/pages/legal/gdpr-policy.md`, `…/privacy-policy.md`, `…/data-protection-disclosure.md`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`

## Files to Create

- `plugins/soleur/test/git-data-root-key-state-account.test.sh`
- `scripts/r2-state-move.sh`
- `plugins/soleur/test/r2-state-move.test.sh`
- `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`
- `knowledge-base/project/specs/feat-one-shot-13199-p3-privileged-state-pilot/decision-challenges.md` (planning)
- `knowledge-base/project/specs/feat-one-shot-13199-p3-privileged-state-pilot/tasks.md` (planning)

## Open Code-Review Overlap

Checked 2026-12-13: `gh issue list --label code-review --state open --limit 200` (104 open) bodies
searched with `jq contains` for every path in the two lists above. Four open scope-outs touch these files:
#7942 (`scripts/test-all.sh`), #14067 and #14066 (`compliance-posture.md`, the three legal pages),
#8436 (`gdpr-policy.md`).

- #7942 (mutation batteries named `*.mutation.sh` run in no gate): **acknowledge**. Different concern;
  this PR does not touch `scripts/test-all.sh`, and both new suites are named `*.test.sh` under an
  auto-registered glob, so this plan adds no instance of that defect.
- #14067 (document the provider-skills hydrate's outbound GitHub requests in `docs/legal/*` and mirrors):
  **acknowledge**. Different disclosure; but both edit the same legal files and `legal-doc-shas.ts`, so
  whichever merges second rebases and re-pins (a conflict, not a fold-in).
- #14066 (gate `sync-providers check-updates`): **acknowledge**. Unrelated code; it names
  `compliance-posture.md` only in passing.
- #8436 (CCLA execution docs evidence): **acknowledge**. Unrelated section of `gdpr-policy.md`.

## Operator Holds

<!-- lint-infra-ignore start: authorization holds required by #13199 ruling 7279117255 item 5 and hr-menu-option-ack-not-prod-write-auth; the agent runs each non-reserved act after a typed go naming it -->

A hold STANDS until the owner's typed go names the exact act (a menu click or a bare "go" is not a go).
Prefixes per CTO F8/G2; order per `### Cutover sequence`. Read-only probes are in `## Class R Checks`.

- Hold: Operator-authorizes: the baseline dispatch from main, gh workflow run apply-git-data-root-key.yml --ref main -f confirm=APPLY-GIT-DATA-ROOT-KEY, then gh run watch on it. Expected: git_data_root_state=privileged, verdict=ok with zero change lines, fingerprint diff against apps/web-platform/infra/git-data-root-key.fingerprint equal. Any change line: stop for a new CTO ruling.
- Hold: Operator-reserved: approve the web-platform-infra-apply environment review for the baseline dispatch and for the post-merge dispatch, and stay reachable from the revoke until the post-merge verdict=ok (at most 4 hours).
- Hold: Operator-reserved: immediately before the fence, mint on account 66d4f93f7397f196544e9fe84c3557c2 (R2 > Manage API tokens > Create Account API token) a token with Object Read & Write on bucket soleur-terraform-state-privileged only, and on account 4d5ba6f096b2686fbdd404167dd4e125 a temporary token with Object Read on bucket soleur-terraform-state-privileged only, TTL 1 day. Paste no value into any session.
- Hold: Operator-reserved: create the branch config, doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged, then, after the reach check is refused, set by stdin with --silent in prd_r2_move_13199: GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID and GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY to the new Soleur pair, R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID and R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY to the temporary legacy read pair.
- Hold: Operator-authorizes: one go, in order: gh workflow disable apply-git-data-root-key.yml ; then doppler run -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- bash scripts/r2-state-move.sh copy-and-prove . Runs only after the entity read is Checked, B8 is written and the PR is ready, green and CLEAN. Expected: copied sha256=<hex> serial=<n> lineage=<id> new_key_prefix=<8>, every limb equal, Soleur listing the key set, legacy listing unchanged.
  Gate: no-inflight-run apply-git-data-root-key.yml
- Hold: Operator-reserved: after re-checking that the PR is CLEAN, delete (revoke) the O8 read/write token on account 4d5ba6f096b2686fbdd404167dd4e125 whose token id equals the access key id in soleur-infra-privileged/prd GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID. This starts the 4-hour window.
- Hold: Operator-authorizes: only if verify prints differ: doppler run -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- bash scripts/r2-state-move.sh delete-destination , then the copy-and-prove command above again.
- Hold: Operator-reserved: after verify prints equal, overwrite GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID and GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY together in soleur-infra-privileged/prd with the new Soleur pair (stdin, --silent).
- Hold: Operator-reserved: delete the temporary legacy Object Read token in the legacy account dashboard.
- Hold: Operator-authorizes: doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes
- Hold: Operator-authorizes: one go naming all of it, run in order, each stopping the chain on an unexpected result: merge #14068 through soleur:ship (it arms gh pr merge 14068 --squash --auto after the review-evidence arm check); wait until gh pr view 14068 --json state,mergeCommit shows MERGED; gh workflow enable apply-git-data-root-key.yml ; gh workflow run apply-git-data-root-key.yml --ref main -f confirm=APPLY-GIT-DATA-ROOT-KEY ; check gh run view <id> --json headSha equals the merge commit; gh run watch <id>. Expected: git_data_root_state_endpoint= the Soleur host, git_data_root_state=privileged, verdict=ok, zero change lines, fingerprint diff equal. The go cites the T+30 deletion issue number.

<!-- lint-infra-ignore end -->

## Class R Checks

The agent runs each read and rewrites the line as `Checked: <UTC date> <output>`; the PR body carries
this list. An `Unverified:` line blocks the act that follows it in the cutover sequence.

- Unverified: the Soleur account billing profile names Jikigai, France (CLO L1/L3: agent read, navigation only, in the owner's signed-in session after the owner's go, or the owner's typed quote; record entity, country, date only). Precedes the copy go.
- Unverified: after the branch config is created and before its keys are set, a names-only read of prd_r2_move_13199 with the prd-scoped Tier-B service token is refused (CTO G1). If not refused: delete the config, take the before-revoke rollback.
- Unverified: doppler secrets -p soleur-infra-privileged -c prd_r2_move_13199 --only-names lists the four names.
- Unverified: control, before the revoke: doppler run -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- bash scripts/r2-state-move.sh probe-legacy --expect open --reject-key-prefix <new_key_prefix> prints open and the old prefix.
- Unverified: after the revoke: the same prefix with probe-legacy --expect refused --expect-key-prefix <old prefix> --poll 300 prints refused.
- Unverified: doppler run -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- bash scripts/r2-state-move.sh verify prints equal on every limb.
- Unverified: after the prd overwrite: the prd prefix with probe-legacy --expect refused --expect-key-prefix <new_key_prefix> prints refused.
- Unverified: after the prd overwrite: the prd prefix with state-meta --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id> prints before-boundary.
- Unverified: doppler configs -p soleur-infra-privileged --json | jq -r '.[].name' prints only prd (the project held only prd on 2026-12-13).
- Unverified: after the post-merge dispatch: state-meta under prd with the receipt values prints before-boundary or after-boundary.

## Rollback

Ruled by CTO agent, 2026-12-13 (F9, refined by Q1, Q4, Q6, R4), refining item 3 of 7279117255.

- **Before the revoke (steps 4-7):** nothing production-affecting has happened. Rollback, in order:
  `delete-destination` (its own go; needs the branch config), delete the branch config,
  `gh workflow enable`, the owner deletes both minted tokens.
- **After the revoke, `state-meta` prints `before-boundary`** (Soleur object SHA-256 equal to the copy
  receipt, even after a dispatch, because a zero-change apply may skip the state write): the legacy object
  is still current. Rollback: `gh workflow disable` first if step 15 enabled it; a fresh legacy Object
  Read & Write mint (Operator-reserved); restore it into `prd` `GIT_DATA_ROOT_STATE_AWS_*`
  (Operator-reserved); revert the merge if it landed (its own go, recipe B12); `gh workflow enable`.
- **`state-meta` prints `after-boundary`** (same lineage, serial greater than the copy): fix forward.
  Never repoint the endpoint back. A reverse copy needs a new wrapper mode and a new CTO ruling
  (`copy-and-prove` only copies legacy to Soleur).
- **`state-meta` prints `unknown`:** stop and get a new CTO ruling.
- **The legacy object:** no S3 write pair reaches it; deleted at T+30 days by the deletion issue (B10), on
  its own mint and go. The legacy bucket itself is retired in P7 with `removed { destroy = false }`.
- **Losing the Soleur object after T+30** (the only copy; R2 keeps no versions) is a state rebuild, not a
  key rotation (CTO Q6): the private key survives in Doppler `soleur-git-data-root/prd
  GIT_DATA_ROOT_SSH_PRIVATE_KEY`; `tls_private_key` has no import (tls 4.3.0), so the
  `tls_private_key.git_data_root` instance is hand-built from the Doppler key and `terraform state push`ed,
  the hcloud key and three Doppler resources are imported (import support unverified), and only a
  zero-change plan with a fingerprint equal to `git-data-root-key.fingerprint` is accepted. A full
  rotation (ADR-220) is needed only if the Doppler secret is lost too. The runbook carries this path.

## Infrastructure (IaC)

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->

Phase 2.8 reviewed. The only non-Terraform writes are the owner's Doppler secret writes of two R2 S3
pairs, and they cannot be routed through a `doppler_secret` resource: R2 S3 pairs can only be minted in
the dashboard (ADR-130), and a Terraform-managed value would put a pair that reads the root private key
into Terraform state and `TF_VAR_*`. Both writes are `Operator-reserved:` holds; the runbook's paste lines
are the owner's own hands, not an agent step.

### Terraform changes

- Root `apps/web-platform/infra/git-data-root-key` (existing, separate state): backend endpoint literal
  only. No resource, provider, variable or lock change. Bucket stays `-backend-config=bucket=` from the
  loader (`soleur-terraform-state-privileged`, now resolved on the Soleur account).
- Root `apps/web-platform/infra` (parent): untouched. `cloudflare_r2_bucket.terraform_state_privileged`
  (legacy) and `…_soleur` both stay managed, `prevent_destroy = true`.
- Sensitive inputs: none new. The backend pair keeps its names (`GIT_DATA_ROOT_STATE_AWS_*`, Tier B,
  `soleur-infra-privileged/prd`); its value changes account at the hold. R2 S3 pairs cannot be minted by
  any credential held here (ADR-130), so the mint is a dashboard act.

### Apply path

No host and no SSH. The state object moves by the wrapper before the merge; the merge changes only where
the next dispatch reads. The post-merge dispatch of `apply-git-data-root-key.yml` is a no-op apply
(expected zero changes). Downtime: none for users; `apply-git-data-root-key.yml` is disabled for the fence
(last run 2026-09-29, so no waiting work). Blast radius of a mistake: this root cannot apply (auth fails
closed); the running git-data host is not touched (it reads its key from Doppler `soleur-git-data-root`,
not from state).

### Host fan-out

None: no `terraform_data` provisioner is added or reached.

### Distinctness / drift safeguards

- A pair from one account and an endpoint from the other fail authentication; `probe-legacy` proves it
  for the old pair after the revoke and for the new pair after the overwrite, each bound to its key id
  prefix. The bucket-name latch `GIT_DATA_ROOT_STATE_MIGRATED=1` stays as is.
- Every run prints the endpoint host it used (Guard 1 notice).
- `use_lockfile = false` stays (R2 has no conditional writes for Terraform's lock); `git-data-state`
  concurrency stays the serializer.
- The state holds the root private key; it never leaves the stream (no disk, no argv, no log).

### Vendor-tier reality check

R2 Paid is active on the Soleur account (comment 7357865718); one 6,357-byte object and a handful of
Class A/B operations are inside the included quotas: $0. Legacy `R2 Paid` is not cancelled (item 5).

## Architecture Decision (ADR/C4)

### ADR

No new ADR. ADR-329 gets a dated cutover note for this group (B6): its 2026-12-01 amendment says the legacy
endpoint stays "until each group's cutover is recorded", and this is that record. ADR-241 gets an
amendment-log entry (B6) because D7's privileged bucket now resolves on another account and the workflow
reports the endpoint. Status unchanged on both.

### C4 views

All three model files were read for this decision (`model.c4`, `views.c4`, `spec.c4`). External actors:
none new (operator only, already modeled). External systems: Cloudflare, already one node spanning the
accounts (ADR-329); its system description and the `github -> cloudflare` edge description say the R2
state backend stays legacy, which becomes false for this bucket, so both are edited (B7) and
`model.likec4.json` regenerated. Containers/data stores: no C4 element models the state buckets or this
root; none is added (state storage is folded into the `cloudflare` node, as in P2). Access relationships:
unchanged (same writer, same environment). `views.c4` and `spec.c4` need no edit. Count parity and
freshness are re-run (B7).

### Sequencing

The ADR-329 note and the C4 edits ship in this PR and are worded as taking effect at its merge, which is
when the object is first read on the Soleur account.

## Encryption Posture

```yaml
at_rest:
  - store: cloudflare_r2_bucket.terraform_state_privileged_soleur
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "Cloudflare R2 encrypts objects at rest with AES-256-GCM (developers.cloudflare.com/r2/reference/data-security/); SOC 2 Type II with R2 in scope, https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on refreshed in the ledger row at B5. From the merge of #14068 it holds the git-data root-key state."
    defends_against: "physical-media compromise of the stored state object in Cloudflare's infrastructure"
    does_not_defend: "a leaked GIT_DATA_ROOT_STATE_AWS_* pair (bucket-scoped, exported by the loader to every Tier-B job) or a leaked CF_API_TOKEN_R2_SOLEUR (account-wide; three opted-in jobs plus DOPPLER_TOKEN_TF holders): either reads the root private key; a provider-managed key is not customer-held; R2 has no object versioning, so an overwrite or delete has no vendor undo; custody by Cloudflare, Inc. (US) is a Chapter V transfer wherever the bytes rest"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; SOC 2 report NDA-gated, public attestation cited"
  - store: cloudflare_r2_bucket.terraform_state_privileged
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "same attestation; after the merge it holds a stale copy of the root-key state with no S3 write pair, deleted at T+30 by the deletion issue"
    defends_against: "physical-media compromise of the stale copy"
    does_not_defend: "a legacy-account credential that reaches this bucket: no S3 pair after the temporary token is deleted, but the legacy-account CF_API_TOKEN_R2 the loader handles reaches objects through Cloudflare's R2 object REST API, and any later mint re-opens the stale root key until the T+30 deletion"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; SOC 2 report NDA-gated, public attestation cited"
in_transit:
  - connection: "operator workstation curl -> R2 S3 API, legacy account host and Soleur account host (the copy wrapper)"
    enforced_at: "scripts/r2-state-move.sh (https literals for both hosts, --aws-sigv4, curl default certificate verification, no -k)"
    tls: "https, TLS 1.2+"
    cert_verification: on
    does_not_defend: "a compromised workstation: the stream passes through its memory"
    disclosed_as: not-publicly-claimed
  - connection: "GitHub Actions runner (apply-git-data-root-key.yml) -> R2 S3 API, Soleur account host (Terraform s3 backend)"
    enforced_at: "apps/web-platform/infra/git-data-root-key/main.tf backend s3 endpoints literal (https)"
    tls: "https, TLS 1.2+"
    cert_verification: on
    does_not_defend: "a leaked backend pair; TLS protects the channel, not the credential"
    disclosed_as: not-publicly-claimed
```

## Observability

```yaml
liveness_signal:
  what: "the apply-git-data-root-key.yml run annotations: ::notice::git_data_root_state_endpoint=<host> (new, init step), the loader's git_data_root_state=privileged notice, and the allowlist's verdict=ok with zero change lines"
  cadence: "per dispatch (dispatch-only workflow): the baseline, the post-merge run and every later run"
  alert_target: "notify-root-key-apply job emails ops on any non-success (existing, .github/workflows/apply-git-data-root-key.yml)"
  configured_in: ".github/workflows/apply-git-data-root-key.yml"
error_reporting:
  destination: "GitHub Actions run log + notify-ops-email; no Sentry surface (CI and workstation only)"
  fail_loud: "the backend's auth error fails the init step for a wrong-account run; ::warning::git_data_root_state_endpoint_unreadable when the endpoint cannot be read; the wrapper's STILL-OPEN, UNEXPECTED-REFUSED, differ, refused, unknown, error code=<n> or SOLEUR_CREDENTIAL_REFUSED lines with exit 1 or 2"
failure_modes:
  - mode: "a run initializes against the wrong account (stale SHA, wrong pair)"
    detection: "the backend returns an auth error at init; the endpoint notice names the host the run tried"
    alert_route: "notify-root-key-apply email"
  - mode: "the Soleur object is missing or empty after the move"
    detection: "the allowlist refuses a create of tls_private_key.git_data_root (verdict=git_data_root_key_remint_refused)"
    alert_route: "notify-root-key-apply email"
  - mode: "the copy is not exact or was truncated"
    detection: "R2 rejects the PUT on Content-MD5, or copy-and-prove / verify prints differ, exit 1, before the merge"
    alert_route: "the agent stops the sequence and reports on #13199"
  - mode: "the legacy pair is not actually revoked"
    detection: "probe-legacy --expect refused prints STILL-OPEN after 300 s, exit 1"
    alert_route: "the agent stops the sequence and reports on #13199"
  - mode: "the prd overwrite is half-done (id and secret from different pairs)"
    detection: "state-meta under prd fails to read the Soleur object (error code=403, exit 2) instead of before-boundary"
    alert_route: "the agent stops the sequence and reports on #13199"
  - mode: "the endpoint file layout differs on Terraform 1.10.5"
    detection: "::warning::git_data_root_state_endpoint_unreadable on the post-merge run; the run still proceeds"
    alert_route: "run log; the receipt records it and a follow-up fixes the read"
logs:
  where: "GitHub Actions logs for apply-git-data-root-key.yml; the wrapper's stdout in the agent session, summarized into the #13199 progress and receipt comments"
  retention: "90 days (GitHub Actions default); the #13199 comments are permanent"
discoverability_test:
  command: gh run list --workflow apply-git-data-root-key.yml --branch main --limit 1 --json conclusion
  expected_output: "\"conclusion\":\"success\""
```

## Guard Contract

### Guard 1 — the git-data root-key state endpoint notice

**Property.** Every run of `apply-git-data-root-key.yml` whose init succeeds prints the endpoint host
Terraform configured, or a warning that it could not be read, and the notice never fails the step. The
workflow holds no account literal and no R2 host.

**Assembly.** The init step body of `.github/workflows/apply-git-data-root-key.yml` (the only CI init of
this root with a backend; `infra-validation.yml` uses `-backend=false`). Residual (stated): a local
attended init outside CI prints nothing; the runbook's local recipe runs the same `jq` read.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fixture backend file with a synthesized host; the notice line removed or its key renamed | RED (notice with that exact host required) |
| 2 | Fixture backend file absent, or `.backend.config.endpoints.s3` missing; the warning removed or the step made to exit non-zero | RED (warning required and the step must exit 0) |
| 3 | The suite's step extraction replaced by an empty string, or `0 passed` | RED (exactly one init body required; zero assertions fails) |

**Anchor.** Not a comparison guard: the account is anchored by authentication (Class R probes at cutover).

### Guard 2 — the copy-and-proof wrapper

**Property.** `scripts/r2-state-move.sh` prints `equal` for a limb only when the re-downloaded legacy and
Soleur objects match on that limb; writes the destination only with a body whose MD5 matches a validated
read of the source and only when no destination object exists; passes a probe only on the expected HTTP
class and only with the expected key id prefix; deletes the destination only when a fresh legacy read
shows an equal or newer copy of the same lineage; and never puts a credential or object byte in argv, on
disk or on stdout.

**Assembly.** Every curl invocation in the script (one function builds all of them; the suite asserts no
other `curl` call site exists), the listing reads, the validated read, the PUT, the comparison streams,
the probe, `state-meta` and the conditional delete.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fake R2 serves a destination object differing by one byte after the PUT | RED (`differ`, exit 1) |
| 2 | Destination listing non-empty before the copy | RED (refused, zero PUTs recorded) |
| 3 | Destination listing shows a second key after the copy | RED |
| 4 | Legacy listing differs from the expected key set (zero keys, two keys, other key) | RED (refused before any PUT) |
| 5 | A credential substring appears in any recorded curl argv, or in stdout/stderr | RED |
| 6 | Credential with a `"` or newline | RED (`SOLEUR_CREDENTIAL_REFUSED`, zero requests) |
| 7 | Object ends with a trailing newline (must-PASS: hashes equal) and the copy path swapped for `$(curl …)` capture | RED on the swapped path |
| 8 | GET #2 truncated by the fake | RED (fake enforces `Content-MD5`, PUT rejected, exit 1) |
| 9 | An object appears between the listing and the PUT | RED (412 from `If-None-Match: *`) |
| 10 | GET #1 body is not state JSON, lacks `tls_private_key.git_data_root`, or its size differs from the listing | RED (refused before any PUT) |
| 11 | A fake that ignores `Content-MD5` and `If-None-Match` | RED (the suite asserts both headers on the recorded PUT) |
| 12 | `probe-legacy --expect refused --poll` given 200 for the whole window | RED (`STILL-OPEN`, exit 1) |
| 13 | `probe-legacy --expect refused --poll` given 200 then 403 at 30 s | PASS (`refused`) |
| 14 | `probe-legacy` given 404, 400, 5xx or 000 | RED (`error code=<n>`, exit 2) |
| 15 | `probe-legacy --expect open` given 403 | RED (`UNEXPECTED-REFUSED`, exit 1) |
| 16 | `probe-legacy --expect refused --expect-key-prefix <new>` with the old pair loaded, fake 403 | RED (prefix mismatch, exit 2) |
| 17 | `probe-legacy` or `state-meta` with neither `--expect-key-prefix` nor `--reject-key-prefix` | RED (usage, exit 2) |
| 18 | A branch-config mode without `R2_MOVE_13199_LEGACY_READ_*`, or a `prd` mode with it | RED (misfit, exit 2, zero requests) |
| 19 | `delete-destination` with equal hashes, same lineage | PASS (one DELETE with `If-Match`) |
| 20 | `delete-destination` when the destination serial is greater, the lineage differs, the legacy read fails, or `If-Match` gets 412 | RED (refused or exit 2; zero completed DELETEs) |
| 21 | `state-meta` given same lineage and lower serial | RED (`unknown`, exit 1) |
| 22 | A second curl call site added outside the builder function (second member) | RED |

Harness rows: (H1) a must-PASS run where the fake serves identical bytes and ETags in a different header
order; (H2) the suite's fake curl replaced by one that records nothing must RED (argv-recording floor);
(H3) the suite fails on zero assertions. The poll interval and cap are injectable in the suite (env
override of 15 s and 300 s) so rows 12-13 run in seconds.

**Anchor.** Not applicable for the copy (both sides re-read live). `state-meta` compares to the copy
receipt values passed as arguments; the receipt is the #13199 comment written at copy time.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at once; the running git-data host keeps its
  key from Doppler. The harm is delayed: if the state is lost or split, the root key can no longer be
  rotated or re-applied through Terraform, and the next git-data host birth or replace that needs the
  anchored key stalls, which delays recovery of the store that holds every connected user's repositories.
- **If this leaks, the user's data is exposed via:** the state object holds the git-data root SSH private
  key. A leaked copy (workstation memory, a mis-scoped token, a staged `_PREV`, the stale legacy copy) gives
  root on the host storing every connected user's repositories. For users, a leak means a personal-data
  breach notice to every connected user (Art. 33 to the authority, Art. 34 to users); the wording and
  the decision to notify are the CLO's, per the breach section of `docs/legal/gdpr-policy.md` and the
  runbook `knowledge-base/engineering/operations/runbooks/breach-access-log-investigation.md`.
- **During the cutover window, the user experiences:** nothing, unless the git-data host fails or is
  compromised between the legacy revoke and the post-merge dispatch. Then the root key cannot be
  re-applied or rotated through Terraform until the window closes or Rollback is taken, so recovery of
  the store waits on the sequence. Bounded by the 4-hour limit and abort triggers in `### Cutover sequence`.
- **After T+30, the user experiences:** nothing, but the Soleur object is the only copy of the state and
  R2 keeps no versions; one bad overwrite or delete leaves no copy to restore from. The recovery path is
  named under `## Rollback`.
- **When the PR merges, the user sees:** a changed "verified" date on three legal pages, and a production
  release whose image content does not change (no session disruption beyond a normal deploy).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one leak of this object exposes every user's repositories at
  once, which is above the single-user bar; `single-user incident` is the strictest tier the schema has.

CPO sign-off required at plan time before `soleur:work` (recorded under `## Domain Review`).
`soleur:engineering:review:user-impact-reviewer` runs at review time.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent rulings on 2026-12-13, all in `decision-challenges.md`: F1-F9 and G1-G2 (fence,
copy, credentials, notice, proof, comment deferral, runbook, hold classes, rollback, staging); Q1-Q7
(copy-first order, copy integrity, no old-SHA re-run, rollback boundary, window limit, single-copy
recovery, early deletion issue); R1-R10 after plan review (census-safe literals, notice-only guard and one
PR, merged probe with key-prefix binding, delete rule, `If-None-Match` kept, branch config kept, Class R
kept, revert recipe, readiness gate and cut, constants block).

### Legal

**Status:** reviewed
**Assessment:** CLO agent ruled L1-L5 on 2026-12-13: the contracting-entity read precedes the copy; the
register and legal-page edits ride this PR and need the read in hand before merge; the read is an agent
read after the owner's go (or the owner's typed quote); P3 adds a custody note, no new processing row;
deleting the legacy object is a separate go. Internal sign-off, not legal advice.

**gdpr-gate (plan time, 2026-12-13, trigger (b)):** path scan complete, 11 examined, 0 matched (no
migration, auth, API-route or `.sql` path); corpus 6 days since last-verified (no banner). v1 checks:
Art. 6, Art. 5(1)(e), Art. 17, Art. 9: no schema change, no finding. Chapter V: no new vendor; Cloudflare
is the existing processor with a Vendor DPA row in `compliance-posture.md`, so no finding. Suggestion
(Art. 30/32): the custody note of B8 and the T+30 deletion issue of B10 are the register and erasure
records for the second copy; already planned. No Critical finding, so no escalation block.

### Operations / Finance

R2 Paid already active on the Soleur account; one 6 KB object: $0. No vendor, no new subscription.

### Product/UX Gate

**Tier:** none (no UI surface); CPO consulted only for the `single-user incident` sign-off.
**Decision:** reviewed (CPO agent, 2026-12-13: approved with conditions; all five applied: window limit
and abort trigger, window and single-copy failure modes, written recovery path, deletion issue filed
before the fence, breach-notice line routed to the CLO)
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the P3 pilot, moving the privileged Terraform state of the `apps/web-platform/infra/git-data-root-key` root from the legacy-account bucket `soleur-terraform-state-privileged` to the same-named, already-created empty bucket on the Soleur account" [brief] | B2, cutover sequence | mapped |
| 2 | "copy proof (full listing, SHA-256 of each object re-downloaded from both sides, equal serial and lineage, unchanged plan address/verb set at the same SHA)" [brief] | Guard 2, `copy-and-prove`, `verify`, baseline and post-merge dispatch holds | mapped |
| 3 | "split-brain fence by credential revocation rather than concurrency groups" [brief] | disable + revoke holds, `probe-legacy` checks | mapped |
| 4 | "rollback rules" [brief] | `## Rollback` | mapped |
| 5 | "item 5's owner typed go list (each mint/Doppler overwrite, each revoke, workflow disable/enable, each copy, the merge)" [brief] | `## Operator Holds` | mapped |
| 6 | "the loader's `git-data-root-state-bucket` output and `GIT_DATA_ROOT_STATE_MIGRATED` input" [brief] | B4 (comment), latch kept, Guard 1 notice | mapped |
| 7 | "Keep `r2-legacy-endpoint-shrink.test.ts` shrink-only (only delete lines from LIVE)" [brief] | B1 | mapped |
| 8 | "Consumers needing object access use bucket-scoped S3 credentials, not the account token" [brief] | bucket-scoped pairs in mints and wrapper | mapped |
| 9 | "The CLO checklist on #13199 (comment 7360880788) … must be carried into the plan" [brief] | entity-read Class R check, B8 | mapped |
| 10 | "repoint code, tests, runbook section for the P3 fence with the exact copy/verify commands" [brief] | Phases A and B, A4 | mapped |
| 11 | "every irreversible act … left as an `Operator-authorizes:` hold that names the action and the command" [brief] | `## Operator Holds` (mints, revokes, Doppler writes as `Operator-reserved:`) | mapped, departure recorded (CTO F8/G2) |
| 12 | "Technical forks go to soleur:engineering:cto, not the operator" [brief] | `decision-challenges.md` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `git-data-root-key/main.tf` endpoint | asks 1, 10 | asked |
| `r2-legacy-endpoint-shrink.test.ts` | ask 7 | asked |
| `scripts/r2-state-move.sh` + suite | asks 2, 10 ("the exact copy/verify commands") | asked |
| `r2-soleur-account-move-13199.md` | ask 10 ("runbook section for the P3 fence") | asked |
| Guard 1 notice + suite (`apply-git-data-root-key.yml`, `git-data-root-key-state-account.test.sh`) | — | inferred — justification: the bucket name is shared by both accounts, so without it no run log shows which account a run used (CTO F4, R2) |
| `infra-credential-tiers-8209.md` pointer | — | inferred — justification: its §State migration describes a server-side copy that cannot work cross-account; a stale procedure next to the live one is a mis-run risk (CTO F7) |
| `action.yml` comment | ask 6 | asked |
| `encryption-posture-ledger.json` rows | — | inferred — justification: the ledger row itself says "P3 must re-evaluate before the privileged state moves in", and `lint-encryption-posture.py` resolves plan posture against it (CTO F6) |
| ADR-329 note, ADR-241 entry, `model.c4`/json | — | inferred — justification: plan Phase 2.10 makes the record a deliverable of the change; ADR-329 keeps the legacy endpoint "until each group's cutover is recorded" |
| Legal registers, legal pages, `legal-doc-shas.ts` | ask 9 | asked |
| `scripts/lib/test-affected-paths.sh` arrays | — | inferred — justification: a new workflow-subject suite under `plugins/soleur/test/` needs an `AFFECTED_*_PATHS` declaration or `--affected` misses it |
| Deletion issue (T+30 delete) | ask 4 ("rollback rules": old buckets read-only 30 days) | asked |

### Split Assessment

- Subsystems touched: 6 — `.github`, `apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base`, `docs`
- Planned files: 29 | Estimated changed lines: ~1000 (wrapper + two suites ~600, runbook ~250, rest small)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: keep one PR (Ruled by CTO agent, R2): the tooling has no use before the cutover, the
  records must be true at the moment the object moves, and a split would add a merge go and a plugin
  release; the earlier two-PR seam existed only for a fail-closed assert that is now a notice.

## Acceptance Criteria

### Pre-merge (in repo)

- [ ] AC1 `bash plugins/soleur/test/git-data-root-key-state-account.test.sh` passes with every Guard 1 row
      and its summary reporting the measured assertion count.
- [ ] AC2 `bash apps/web-platform/infra/git-data-root-key.test.sh` passes unchanged (file not in the diff).
- [ ] AC3 `bash plugins/soleur/test/r2-state-move.test.sh` passes with every Guard 2 row, and
      `bash scripts/lint-orphan-test-suites.sh` reports neither new suite as orphaned.
- [ ] AC4 `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` green;
      `git diff --numstat origin/main...HEAD -- plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` prints `0`, `1` and the path.
- [ ] AC5 `grep -c 4d5ba6f0 apps/web-platform/infra/git-data-root-key/main.tf .github/workflows/apply-git-data-root-key.yml`
      prints `0` for each file; `grep -c 'r2.cloudflarestorage' .github/workflows/apply-git-data-root-key.yml`
      prints `0`; an rc of 2 (file missing) fails the AC.
- [ ] AC6 `python3 scripts/lint-encryption-posture.py`, `bash .github/actions/infra-credentials/infra-credentials.test.sh`
      and every C4 command of B7 green; `model.likec4.json` regenerated; `grep -c 'stays on the legacy account'
      knowledge-base/engineering/architecture/diagrams/model.c4` prints `0`.
- [ ] AC7 `grep -c 'ssh ' knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`
      prints `0` (rc 1; rc 2 fails the AC), and the runbook carries every act of `## Operator Holds` and
      every read of `## Class R Checks` with its command.
- [ ] AC8 The entity read is `Checked:` (entity Jikigai, country France, date) and B8's edits use that date;
      `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts` green.
- [ ] AC9 CI green on the head SHA (full battery; `--affected` may be INDEX-UNBOUND, see A6).

### Cutover (before the merge go)

- [ ] AC10 The baseline run printed `git_data_root_state=privileged` and `verdict=ok` with zero `change`
      lines, and the fingerprint diff was equal; its run URL is on #13199.
- [ ] AC11 `copy-and-prove` printed `copied sha256=<hex> serial=<n> lineage=<id> new_key_prefix=<8>`,
      every limb `equal`, Soleur listing the key set, legacy listing unchanged; recorded on #13199.
- [ ] AC12 Every `## Class R Checks` line up to and including the branch-config deletion reads `Checked:`
      with the expected output.

### Post-merge

- [ ] AC13 The post-merge dispatch's `headSha` equals the merge commit and it printed
      `git_data_root_state_endpoint=66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`,
      `git_data_root_state=privileged`, `verdict=ok`, zero `change` lines, and an equal fingerprint diff,
      within 4 hours of the revoke.
- [ ] AC14 The last Class R line (`state-meta` after the dispatch) reads `Checked:` with `before-boundary`
      or `after-boundary`.
- [ ] AC15 The receipt comment on #13199 carries both key id prefixes, both account ids, the copied
      SHA-256, serial and lineage, the run URLs, the UTC times and the deletion issue number; the P4
      checklist line (B9) is posted.

## Test Scenarios

- Given a backend file with a synthesized host, when the init step runs, then it prints
  `git_data_root_state_endpoint=<host>` and exits 0. (unit, Guard 1)
- Given no backend file, when the init step runs, then it prints the unreadable warning and exits 0. (unit)
- Given a non-empty Soleur listing, when `copy-and-prove` runs, then it refuses with zero PUT requests. (unit, Guard 2)
- Given an object ending with a newline, when copied and proven, then both hashes are equal. (unit)
- Given the fake serves a differing destination, when proven, then `differ` and exit 1. (unit)
- Given a truncated second GET, when `copy-and-prove` runs, then the fake rejects the PUT on `Content-MD5`
  and the run exits 1. (unit)
- Given the old pair loaded and a fake 403, when `probe-legacy --expect refused --expect-key-prefix <new>`
  runs, then it exits 2 on the prefix mismatch. (unit)
- Given a 200 for the whole poll window, when `probe-legacy --expect refused --poll` runs, then
  `STILL-OPEN`, exit 1; given 404, then `error code=404`, exit 2. (unit)
- Given equal hashes and the same lineage, when `delete-destination` runs, then one DELETE with `If-Match`;
  given a newer destination, then refused. (unit)
- Given the live accounts, when the holds and Class R checks run in order, then AC10-AC15 hold. (live,
  attended; not a test suite: the holds are the procedure)

## Dependencies & Risks

- **Doppler branch-config reach (CTO G1):** the loader reads only `-c prd`, so CI jobs never load the
  branch config; whether the `prd`-scoped Tier-B service token could read it is measured by a names-only
  read before any key is set (Class R). `DOPPLER_TOKEN_TF` can read it until it is deleted at step 14.
- **Terraform 1.10.5 backend file layout:** first seen on the post-merge run; a mismatch only downgrades
  the notice to a warning (CTO R2).
- **R2 token revocation propagation time:** unknown; `probe-legacy --poll 300` retries every 15 s.
- **R2 PutObject `Content-MD5` / `If-None-Match`:** listed on Cloudflare's R2 S3 API page (CTO Q2); the
  Guard 2 fake enforces both, and the live `copy-and-prove` is their first real use, made before any
  production-affecting step.
- **The legacy object holds a live root key for 30 more days** (no S3 credential after the temporary
  token's deletion; `CF_API_TOKEN_R2` still reaches it through the REST API). Accepted per item 3;
  deletion is dated in B10.
- **Workstation custody:** the stream passes through the operator workstation's memory; the operator can
  already read this object today, so no new reader is added (CTO F2).
- **Merge queue time inside the window:** covered by the readiness gate before the revoke and the T0+2h30
  cut (CTO R9).
- **#13557** conflicts textually on `git-data-root-key/main.tf` and `model.c4`; rebase it after this PR.
- **#14067** edits the same legal files and `legal-doc-shas.ts`; whichever merges second re-pins.
- **The merge fires a production release** (`apps/web-platform/**`: `main.tf` path and
  `legal-doc-shas.ts`). Image content does not change; deploy-docs also runs for the legal mirrors, and
  `version-bump-and-release.yml` cuts a plugin release (`plugins/soleur/**`).
- **AC-M2 of #13199** (due 2026-12-21) and #13861, #13505, #14047 stay open and do not gate P3.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Never write the full legacy id, or an R2 host built from a variable, into a tracked file outside
  `knowledge-base` that also holds a census opener (`-backend-config`, `backend "s3"`): the shrink census
  goes red. Never split the literal to dodge it; that is a stated census residual. Build it at runtime in
  tests, and keep openers out of the wrapper.
- Never compare the object through a shell variable: `$(curl …)` drops trailing newlines, so a correct
  copy would print `differ`, and the body would sit in the environment of every child. Stream it.
- The bucket name is identical on both accounts; never reason "bucket = privileged, so it is the new one".
  Read the endpoint from `git_data_root_state_endpoint=`.
- Every probe binds to a key id prefix; a probe without one can pass on the wrong pair.
- Put no `_PREV` key and no temporary pair in `soleur-infra-privileged/prd`: the loader exports every key
  there to every Tier-B job.
- Do not edit `apps/web-platform/infra/*.tf` outside `git-data-root-key/`: that fires a production push
  apply during the cutover (the two stale comments go to P4).
- Do not edit `apps/web-platform/infra/git-data-root-key.test.sh`: same push-apply trigger; the new pin
  lives under `plugins/soleur/test/`.
- Do not append to the init command's lines; M13 and M26 anchor on them.
- Do not re-run an old-SHA dispatch as a negative test: if init unexpectedly passed it would plan and
  apply on the legacy account. `probe-legacy` under `prd` tests the same values (CTO Q3).
- "A dispatch ran" is not the rollback boundary: a zero-change apply may skip the state write. Read
  `state-meta` (CTO Q4).
- Arming `--auto` is not a merge: wait for `MERGED` and check the run's `headSha` before trusting the
  post-merge dispatch.
- The legal date is the date of the read, not the merge date.
