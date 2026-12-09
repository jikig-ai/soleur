# Tasks: fix inngest-health awaiting-resume verdict and gate-witness alerts

Plan: `knowledge-base/project/plans/2026-12-07-fix-inngest-health-awaiting-resume-and-witness-alerts-plan.md`.
Closes #13534, #13660. Ref #10390.

## Phase 1: Checkout id and classifiers (TDD)

- [x] 1.1 Add `id: checkout` to the probe job's checkout in `.github/workflows/scheduled-inngest-health.yml` (B1).
- [x] 1.2 Add T-D1 rows and watch them fail:
  - [x] 1.2.1 `c_case` rows with a 5th argument of `seen`, empty, `none` and `unread`.
  - [x] 1.2.2 A direct call with exactly 4 arguments.
- [x] 1.3 Add T-W1 `--file-refusal` rows and watch them fail.
- [x] 1.4 Implement A1:
  - [x] 1.4.1 The `awaiting-resume` arm (exactly `seen`).
  - [x] 1.4.2 The header.
  - [x] 1.4.3 The direct-execution mode, as an `if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then …; exit 0; fi` block and never a `&&` tail.
  - [x] 1.4.4 Confirm that sourcing under `set -e` with a non-empty `"$@"` returns 0.
- [x] 1.5 Implement B2: `--file-refusal` before the `*)` arm, the new `IGW_REFUSAL_FILE_STREAK=8`, selftest rows, usage.
- [x] 1.6 Run both suites green.

## Phase 2: Dedicated arm (#13534)

- [x] 2.1 Extend `run_arm` (T-D2):
  - [x] 2.1.1 A strict stub reader routed on `--grep`. It refuses unmodeled argv with exit 64 and a log line, and the suite asserts that log is empty.
  - [x] 2.1.2 A strict `gh` stub, placed via the PATH-prefix argument, with the live-captured shape.
  - [x] 2.1.3 A copy of `bs-emitter-row.sh` in the sandbox.
  - [x] 2.1.4 Exports of `OWNER_WINDOW`, `OWNER_LIMIT`, `GH_REPO` and `GH_TOKEN`.
- [x] 2.2 Add T-D3..T-D9 and T-D13 RED, covering the newest-row rule, host isolation, the emitter anchor, rc and lib failures, and Approve vs Dispatch.
- [x] 2.3 Implement A2:
  - [x] 2.3.1 Producer gate on `dedicated`.
  - [x] 2.3.2 The guard-row read (`--grep inngest-server-flip-guard --limit 500`) and the newest-row jq.
  - [x] 2.3.3 `seen`/`none`/`unread`.
  - [x] 2.3.4 The waiting-run lookup filtered to `cutover-inngest resume`.
  - [x] 2.3.5 The DETAIL arms.
- [x] 2.4 Implement A4:
  - [x] 2.4.1 Add `run-name: cutover-inngest ${{ inputs.op }}` to `cutover-inngest.yml`.
  - [x] 2.4.2 In the same commit, update `cutover-inngest-workflow.test.sh` L2 to allow the `OP:` line plus the exact `run-name:` line.
- [x] 2.5 Implement A3: title-filter the not-serving dedupe. Its `if:` stays byte-identical.
- [x] 2.6 Add the remaining dedicated-arm tests:
  - [x] 2.6.1 T-D10: `gha-expr.py` over the dedicated family.
  - [x] 2.6.2 T-D11: nolive.
  - [x] 2.6.3 T-D12: the census plus the verdict loop.
  - [x] 2.6.4 T-D14: the text pins and sourcing.
  - [x] 2.6.5 T-D15: the executed not-serving filer under title collisions.
  - [x] 2.6.6 The feeder-suite row `activating 000 done` → `serving=not-serving`.

## Phase 3: Witness arm (#13660)

- [x] 3.1 Build the T-W2 `if:` matrix harness (`yaml.safe_load` plus `gha-expr.py`, `__job_status`, anti-vacuity, canary).
- [x] 3.2 Add T-W3 scenarios RED: W-S1..S3, W-R1..R2, W-D1..D2, W-H1..H2, W-C1..C2, W-X1.
- [x] 3.3 Implement B3:
  - [x] 3.3.1 `FILE_REFUSAL=... || FILE_REFUSAL=false`, capturing the rc.
  - [x] 3.3.2 Write every output.
  - [x] 3.3.3 On a failed or non-boolean helper result, emit `::error::#13660 file-refusal helper failed` and exit 1 as the last statement.
- [x] 3.4 Implement B4:
  - [x] 3.4.1 Producer conjuncts and an invariant comment.
  - [x] 3.4.2 The refusal filer `if:`.
  - [x] 3.4.3 The storage filer (requires witness success).
  - [x] 3.4.4 The refusal, storage and crash closes. The storage close also fires on `suppressed && flag == 'done'`.
- [x] 3.5 Implement B5 bodies:
  - [x] 3.5.1 Refusal body without the storage clause.
  - [x] 3.5.2 Storage body naming the failed steps, with "no action unless still open after 1 hour".
  - [x] 3.5.3 Close comments.
- [x] 3.6 Add T-W4..T-W8:
  - [x] 3.6.1 The executed storage body: failed ids present, the other ids absent, and a create despite an open refusal issue.
  - [x] 3.6.2 T-W4b: the helper-failure witness body.
  - [x] 3.6.3 The count-based negative assert.
  - [x] 3.6.4 The text pins and shape checks.
  - [x] 3.6.5 The call-shape pin.
  - [x] 3.6.6 Selftest.

## Phase 4: Cross-suite fallout

- [x] 4.1 `watchdog-workflow-idempotence.test.ts`: change the title-filtered count from 20 to 22 and update the label-only comment.
- [x] 4.2 Update the dependency wiring:
  - [x] 4.2.1 The `gha-expr.py` docstring.
  - [x] 4.2.2 `scripts/lib/test-affected-paths.sh` declarations for `gha-expr.py`, `bs-emitter-row.sh` and `cutover-inngest.yml`. Not added: infra suites are not individual registrations (see the implementation deviation in decision-challenges.md); CI coverage rides 4.2.3.
  - [x] 4.2.3 `infra-validation.yml` `paths:` entries for `gha-expr.py`, `bs-emitter-row.sh` and both classifier scripts.
- [x] 4.3 Run:
  - [x] 4.3.1 `alarm-issue-filing-guard.test.sh`
  - [x] 4.3.2 `lint-gh-dedupe-shape.py`
  - [x] 4.3.3 `lint-betterstack-emitter-read.sh`
  - [x] 4.3.4 `lint-workflow-errexit-capture.py`
  - [x] 4.3.5 The feeder suite
  - [x] 4.3.6 `cutover-inngest-workflow.test.sh`
  - [x] 4.3.7 `grep-q-pipe-guard.test.sh`
  - [x] 4.3.8 `guard-vacuity-floor.test.sh`
  - [x] 4.3.9 `actionlint`, run the way `ci.yml` runs it
- [x] 4.4 Re-derive both `EXPECTED_ASSERTIONS` from green runs. Update `alarm-issue-filing-guard.highwater` only if the guard reports a moved count.

## Phase 5: Docs and ship

- [x] 5.1 Runbook `inngest-server.md`:
  - [x] 5.1.1 `:82-85`: awaiting-resume replaces the "UNEXPLAINED" note.
  - [x] 5.1.2 `:1148-1150`: the verdict list and the evidence rule.
- [ ] 5.2 PR body: `Closes #13534`, `Closes #13660`, `Ref #10390`, a `## Changelog` section, and the `semver:patch` label.
- [ ] 5.3 Post-merge: run the AC12 smoke check on the first scheduled run.
