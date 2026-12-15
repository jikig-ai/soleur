# ADR-231: Workflow files are byte-budgeted at 490,000 bytes, and job rationale relocates to a runbook

- **Date:** 2026-09-19

## Status

Accepted.

## Context

GitHub does not start a run for a workflow file above its per-file limit, and
it does so with no message (zero jobs; "This run likely failed because of a
workflow file issue"). PR #8312 (`f64b0ebc2`, 2026-09-19) pushed
`.github/workflows/apply-web-platform-infra.yml` over it by adding ~3 KB of
comment prose; every run after it — including the operator-authorized
`inngest-host-replace` dispatch for #8294 — was a zero-job failure (#8361).
The measured bracket that pins the limit at 512,000 bytes lives in the gate's
own header, `plugins/soleur/test/workflow-file-size.test.ts`.

The file is this repository's canonical apply boundary
(`hr-all-infrastructure-provisioning-servers`) and had grown ~1.5 KB per commit
over its previous 12 commits, almost all of it job-header rationale: 246,482 of
its 513,306 bytes were comment lines.

ADR-152 faced the same shape on `cloud-init` payloads (Hetzner's 32,768-byte
`user_data` cap) and chose strip-at-render, explicitly REJECTING relocation of
line-adjacent rationale ("comment-freeze") because it divorces a comment from
the line it explains. That option is unavailable here: GitHub reads the
committed file, so there is no render step to strip at.

## Decision

1. **Every `.github/workflows/*.yml` / `*.yaml` file is gated at 490,000
   bytes** by `plugins/soleur/test/workflow-file-size.test.ts`, which runs in
   the always-on `test-bun` shard and therefore in the required `test` context
   on every PR. The gate constant is pinned at least 20,000 bytes under a
   `GITHUB_WORKFLOW_FILE_LIMIT_BYTES = 512_000` constant, so weakening it is a
   two-constant edit. The walk is checked for totality against `git ls-files`,
   so a narrowed or truncated enumeration reds rather than passing vacuously.

2. **Job-header rationale that no test anchors on relocates to
   `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`**,
   whose preamble is the format contract (one section per job id, first line
   plus test-anchored lines plus a `# Rationale: <runbook> §<job_id>` pointer kept in
   the workflow).

3. **Relocation is the interim; the structural fix is a split.** The
   per-target dispatch jobs (host replaces, recuts, migrations) belong in
   dedicated workflows, as `workspaces-luks-cutover.yml` already is. That is
   tracked separately (#8385) and is the
   remedy the next time the gate trips, not another relocation round.

## Consequences

- A comment-only PR can no longer take the apply boundary offline: the gate
  names the file, the size, the overage and the precedent runbook.
- Readers of the workflow see a first line and a pointer where they used to
  see the essay; the essay is one hop away and greppable by job id. This is the
  cost ADR-152 declined to pay for payloads that are read on-host under
  incident conditions; for a workflow read in an editor with the runbook in
  the same repo, it is the cheaper trade.
- Test-anchored comment lines now exist twice (workflow and runbook). Nothing
  enforces they stay equal; the anchoring suites protect the workflow copy, and
  the runbook copy is documentation.
- The gate's live assertions can only be pinned by review, not by the suite
  itself (no test guards its own presence); the `test-bun` shard runs the file
  by directory glob, so removal is a visible diff.

## Alternatives considered

- **Split the workflow now** — the correct end state, but a multi-workflow
  refactor of a production apply path with its own gates and reviewer
  environments, while main's apply was dead and an authorized cutover was
  blocked. Deferred, not rejected.
- **Strip comments at render (ADR-152)** — no render step exists for
  `.github/workflows/`.
- **Gate in a repo-root `scripts/lint-*.py` ratchet** — those are merge-base
  ratchets needing a full checkout; this is an absolute platform cap, whose
  sibling precedent is `plugins/soleur/test/cloud-init-user-data-size.test.ts`
  (ADR-080/ADR-152), a bun:test with a cap constant and a headroom assertion.
- **A lower gate (e.g. 400,000)** — would force the split immediately for no
  safety gain. The runway that matters is file-to-gate: ~13,000 bytes today,
  roughly 8–9 commits of the growth class that caused #8361 — enough to do the
  split as planned work, which is why the deferral's trigger is a byte counter
  on this file rather than a date.

## References

- #8361 (measured bracket, runs 35431644262 / 35431689935 / 35431766054), #8312, #8294
- ADR-152 (strip-at-render; the rejected comment-freeze option), ADR-116 (content anchors), ADR-080
- `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`
- `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-red-run.md` (zero-jobs diagnosis)

## Addendum — 2026-11-28 (#12879, Q4b): the split's first slice

- **The bastion routes are #8385-shape callees.** `bastion-host-create` and `bastion-host-replace` each run
  as a thin caller job in `apply-web-platform-infra.yml` that calls its own reusable file. They are the first
  slice of the #8385 split.
- **This PR's relocation is the minimum, not the split.** Six dispatch-input comment blocks moved to the
  job-rationale runbook in this format: each keeps its first line, its test-anchored lines and the
  `# Rationale:` pointer. That freed 3,375 bytes, which is what the thin caller needed. The file ends at
  487,285 bytes, under the 490,000 gate and the 488,000 per-file ceiling pinned in workflow-file-size.test.ts.
- **The #8385 counter has tripped.** The file measured 489,485 bytes before the relocation, at or above the
  485,000 trigger.
- **The next PR that adds caller bytes must take the split.** It gets no further relocation round.

## Addendum — 2026-12-03 (#8385): the split's second slice

- **The job moved is `git_data_birth_disclosure`.** Its body is now `.github/workflows/git-data-birth-disclosure.yml`
  (`on: workflow_call`, one job on `ubuntu-24.04`, `timeout-minutes: 5`, `contents: read`, steps copied byte for
  byte). The apply file keeps a thin caller with the same job id, `name`, `if` and `contents: read`, so
  `git_data_host_create`'s `needs: [git_data_birth_disclosure]` edge is unchanged. The `# Rationale:` pointer
  above the job stays where it was.
- **The job's header comment moved with it.** It now sits on the job in the called file, as the bastion callees'
  did in the first slice, rather than in the job-rationale runbook. No suite named the job or its step text, so none
  needed re-pointing. `tests/scripts/test-git-data-birth-disclosure-wiring.sh` now pins the caller, the `needs:`
  edge, and the called file's trigger, runner, timeout, permissions and lack of concurrency.
- **Measured with `wc -c`.** `apply-web-platform-infra.yml` went from 487,998 bytes to 480,954 bytes (7,044 freed;
  the caller is 300 bytes, its six lines without the blank line after it). The 488,000 per-file ceiling in
  workflow-file-size.test.ts is unchanged.
- **Why now.** The 2026-11-28 addendum said the next PR that adds caller bytes must take the split. #13199 P2
  (draft PR #13416) adds three `-target` lines, 233 bytes, which measured 231 bytes over the ceiling, so this
  slice lands first.
- **The merge skips the push-apply.** `apply-web-platform-infra.yml` is in its own push `paths`, so the squash
  commit body carries the line `[skip-web-platform-apply]` (the preflight `kill_switch` step;
  `scripts/apply-delivery-gap.sh` reads the same token). The repository squashes with the branch's commit messages,
  so the line must be in a commit body, not only in the PR body. `git-data-birth-disclosure.yml` is not in those
  `paths`, like the bastion callees, so an edit to it alone starts no push-apply.

## Addendum — 2026-12-10 (#13826, CTO ruling A): a duplicated prelude moved into a sourced script

- **What moved.** The refusal lines #13737 (ruling E1) put byte-identical in two steps of
  `apply-web-platform-infra.yml` (the main `Terraform apply` and the bridge step) now live once in
  `tests/scripts/lib/apply-refusals.sh`. Each step keeps `set -euo pipefail` as line 1 and calls the script with one
  `source` line as its first command after it (behind a `# shellcheck source=` line), byte-identical in both.
  `source`, not `bash`: the script's `exit 1` must stop the step, and the step pipes through the `tf_redact_random_ids`
  function the script sources last. The script was not in the workflow's `on.push.paths` and now is: a merge that touches
  only it runs the full push apply, as one touching the workflow or the destroy-guard filter does.
- **This is not relocation.** Relocation (§2) moves comment prose out and leaves the code. Here the code itself moved:
  the duplicated logic became one sourced script, which `terraform-target-parity.test.ts` pins line for line
  (APPLY_PRELUDE) and runs through the call line. The PR's own new comments (the prelude comment block, the copy
  notes, the `image_tag` and `env -u` notes) moved to the job-rationale runbook in the usual way.
- **Measured with `wc -c`.** The file is 485,121 bytes: 9 bytes under origin/main's 485,130 (the PR adds no net
  caller bytes) and 2,879 under the 488,000 ceiling. Before the extraction the branch measured 491,660, 3,660 over.
- **The #8385 counter stays tripped.** This PR was net-negative only because it removed its own duplicate. The next PR
  that adds caller bytes to this file still takes a split slice, not a relocation round, an extraction or a raised
  ceiling.

## Addendum — 2026-12-12 (#13782, #8385 slice 3): `workspaces_luks_recut` moved into a reusable workflow

- **What moved.** The retired `workspaces_luks_recut` job body (`#6604` PR B) moved from
  `.github/workflows/apply-web-platform-infra.yml` into `.github/workflows/workspaces-luks-recut.yml`
  (`on: workflow_call` only, explicit named `secrets:`, `permissions: { contents: read }`, redeclared `env:`,
  `environment: workspaces-luks-cutover`, retired `exit 1` first step preserved, NO `concurrency:` in the callee).
  The thin caller job `workspaces_luks_recut:` stays in `apply-web-platform-infra.yml` carrying the exact `if:`
  guard, `permissions: { contents: read }`, `concurrency: { group: web-1-swap, cancel-in-progress: false }`, and
  explicit named `secrets:`. Like the bastion callees and `git-data-birth-disclosure.yml`,
  `workspaces-luks-recut.yml` is outside `on.push.paths` so an edit to it alone triggers no push-apply.
- **Why now.** `apply-web-platform-infra.yml` stood at 487,804 bytes (196 bytes under the 488,000 ceiling) when
  `#13782` PR 1 needed 10 new `-target=` lines (8 Leg 1 `webhook-tls.tf` resources + 2 Leg 2 SSH resources).
  Taking `#8385` slice 3 freed ~14.6 KB without raising the ceiling or relocating comments.
- **Measured with `wc -c`.** After extracting `workspaces_luks_recut` and adding the 10 `#13782` `-target=` lines,
  `.github/workflows/apply-web-platform-infra.yml` measures **474,304 bytes** (13,500 bytes below `origin/main`'s
  487,804 and 13,696 bytes under the 488,000 ceiling).

## Addendum — 2026-12-14 (#13890, keyward B-2, ruling C10): the counter re-arms at 485,000 bytes

- **Ruling.** Slice 3 (#14027, the 2026-12-12 addendum) discharged the #8385 split duty. The counter re-arms at
  **485,000 bytes**: a PR that takes `apply-web-platform-infra.yml` to 485,000 bytes or more takes the next split slice
  (slice 4) in the same PR. It does not raise the 488,000 ceiling or run another relocation round.
- **What B-2 added.** Keyward B-2 adds:
  - one per-merge `-target=hcloud_primary_ip.git_data_v4` and a summary line that prints the IPv4;
  - two dispatch inputs, `unpaired_replace` and `unpaired_reason`;
  - one `Keyward preconditions` step in each of `git_data_host_replace` and `git_data_host_create`, as a thin call into
    `scripts/lib/git-data-keyward-preconditions.sh`;
  - one `Keyward enroll readback` step in each of those jobs, calling `scripts/lib/keyward-enroll-readback.sh`;
  - +55 `timeout-minutes` on both jobs (50 to 105; the S19 floor in `tests/scripts/test-git-data-boot-signal-poll.sh`
    prices each term, the pin-load step included).

  The decisions live in the two sourced scripts, not in the workflow.
- **Measured with `wc -c`.** On `main` before B-2 the file was **474,615 bytes**. After B-2 (review fixes included) it is **478,920 bytes** (+4,305).
  That is 6,080 bytes under the 485,000 re-arm point and 9,080 under the 488,000 ceiling, so B-2 takes no split slice.
  `plugins/soleur/test/workflow-file-size.test.ts` asserts the file stays under 485,000 bytes, so the re-arm point is a
  red test, not a number to remember.
