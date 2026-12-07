# Tasks: fix inngest-health awaiting-resume verdict and gate-witness alerts

Plan: `knowledge-base/project/plans/2026-12-07-fix-inngest-health-awaiting-resume-and-witness-alerts-plan.md`.
Closes #13534, #13660. Ref #10390.

## Phase 1: Checkout id and classifiers (TDD)

- [ ] 1.1 Add `id: checkout` to the probe job's checkout in `.github/workflows/scheduled-inngest-health.yml` (B1).
- [ ] 1.2 Add T-D1 `c_case` rows (5th argument: `seen`, absent, `none`, `unread`) and watch them fail.
- [ ] 1.3 Add T-W1 `--file-refusal` rows and watch them fail.
- [ ] 1.4 Implement A1: the `awaiting-resume` arm (exactly `seen`), the header, and the direct-execution mode.
- [ ] 1.5 Implement B2: `--file-refusal` before the `*)` arm, the new `IGW_REFUSAL_FILE_STREAK=8`, selftest rows, usage.
- [ ] 1.6 Run both suites green.

## Phase 2: Dedicated arm (#13534)

- [ ] 2.1 Extend `run_arm` (T-D2): a stub reader routed on `--grep`, a real-shape `gh run list` stub, a `bs-emitter-row.sh` copy, and exports of `OWNER_WINDOW`, `OWNER_LIMIT`, `GH_REPO`, `GH_TOKEN`.
- [ ] 2.2 Add T-D3..T-D9 and T-D13 RED, covering the newest-row rule, host isolation, the emitter anchor, rc and lib failures, and Approve vs Dispatch.
- [ ] 2.3 Implement A2:
  - [ ] 2.3.1 Producer gate on `dedicated`.
  - [ ] 2.3.2 The guard-row read (`--grep inngest-server-flip-guard --limit 500`) and the newest-row jq.
  - [ ] 2.3.3 `seen`/`none`/`unread`.
  - [ ] 2.3.4 The waiting-run lookup filtered to `cutover-inngest resume`.
  - [ ] 2.3.5 The DETAIL arms.
- [ ] 2.4 Implement A4: `run-name: cutover-inngest ${{ inputs.op }}` in `cutover-inngest.yml`.
- [ ] 2.5 Implement A3: title-filter the not-serving dedupe. Its `if:` stays byte-identical.
- [ ] 2.6 Add T-D10 (gha-expr dedicated family), T-D11 (nolive), T-D12 (census plus verdict loop) and T-D14 (text pins).

## Phase 3: Witness arm (#13660)

- [ ] 3.1 Build the T-W2 `if:` matrix harness (`yaml.safe_load` plus `gha-expr.py`, `__job_status`, anti-vacuity, canary).
- [ ] 3.2 Add T-W3 scenarios RED: W-S1..S3, W-R1..R2, W-D1..D2, W-H1..H2, W-C1..C2, W-X1.
- [ ] 3.3 Implement B3: `FILE_REFUSAL=... || FILE_REFUSAL=false`, then output `file_refusal`.
- [ ] 3.4 Implement B4:
  - [ ] 3.4.1 Producer conjuncts and an invariant comment.
  - [ ] 3.4.2 The refusal filer `if:`.
  - [ ] 3.4.3 The storage filer (requires witness success).
  - [ ] 3.4.4 The refusal, storage and crash closes.
- [ ] 3.5 Implement B5 bodies:
  - [ ] 3.5.1 Refusal body without the storage clause.
  - [ ] 3.5.2 Storage body naming the failed steps, with "no action unless still open after 1 hour".
  - [ ] 3.5.3 Close comments.
- [ ] 3.6 Add T-W4..T-W8: executed storage body, count-based negative assert, text pins and shape checks, call-shape pin, selftest.

## Phase 4: Cross-suite fallout

- [ ] 4.1 `watchdog-workflow-idempotence.test.ts`: change the title-filtered count from 20 to 22 and update the label-only comment.
- [ ] 4.2 `gha-expr.py` docstring. Add `scripts/lib/test-affected-paths.sh` declarations for `gha-expr.py`, `bs-emitter-row.sh` and `cutover-inngest.yml`.
- [ ] 4.3 Run:
  - [ ] 4.3.1 `alarm-issue-filing-guard.test.sh`
  - [ ] 4.3.2 `lint-gh-dedupe-shape.py`
  - [ ] 4.3.3 `lint-betterstack-emitter-read.sh`
  - [ ] 4.3.4 `lint-workflow-errexit-capture.py`
  - [ ] 4.3.5 The feeder suite
  - [ ] 4.3.6 `cutover-inngest-workflow.test.sh`
  - [ ] 4.3.7 `grep-q-pipe-guard.test.sh`
  - [ ] 4.3.8 `guard-vacuity-floor.test.sh`
  - [ ] 4.3.9 `actionlint`, run the way `ci.yml` runs it
- [ ] 4.4 Re-derive both `EXPECTED_ASSERTIONS` from green runs. Update `alarm-issue-filing-guard.highwater` only if the guard reports a moved count.

## Phase 5: Docs and ship

- [ ] 5.1 Runbook `inngest-server.md`:
  - [ ] 5.1.1 `:82-85`: awaiting-resume replaces the "UNEXPLAINED" note.
  - [ ] 5.1.2 `:1148-1150`: the verdict list and the evidence rule.
- [ ] 5.2 PR body: `Closes #13534`, `Closes #13660`, `Ref #10390`, a `## Changelog` section, and the `semver:patch` label.
- [ ] 5.3 Post-merge: run the AC12 smoke check on the first scheduled run.
