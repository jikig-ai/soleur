---
plan: knowledge-base/project/plans/2026-12-26-feat-factory-runner-access-token-rotation-plan.md
issue: 14450
lane: cross-domain
---

# Tasks: rotate the runner Access service token in place (#14450)

The plan holds the detail. The issue has no `spec.md`; the lane is set from the plan (infra, Worker and documents).
The holds of #14503 apply to every task: no apply, no plan against real state, no Doppler secret read.

## 0. Read and confirm

- [ ] 0.1 Merge `origin/main` if it moved; read every file in "Files to Edit".
- [ ] 0.2 Record the state of PR #14706.

## 1. The set and Guard 1

- [ ] 1.1 Rows first: Guard 1 rows 1 to 6 and Guard 2 rows 1 to 8 in `tests/runner-closed-sets.sh`; see them fail.
- [ ] 1.2 Both fixture builders emit the captured token fields.
- [ ] 1.3 `runner-expected-sets.json`: `token-rotation`. `runner-access.tf`: the comment only.
      `tests/runner-closed-sets.sh`: `want_sets`, the two-row pin, the literal rule for both attributes.
- [ ] 1.4 `runner-plan-shape.sh`: version rule and header.
- [ ] 1.5 Baseline loop derived from the JSON.

## 2. Wrapper arms and the check after the apply

- [ ] 2.1 Rows first: three matrix rows, Guard 3 rows 1 to 9, the stub for `show -json` of the state.
- [ ] 2.2 `runner-apply.sh`: header, `SETS`, `stage_check`, the DNS arm of `preflight`.
- [ ] 2.3 `check_rotated_token`, called before the signal exit.

## 3. Items of #14501

- [ ] 3.1 AS-19, with the header of `mint-runner-read-token.sh`.
- [ ] 3.2 TDE-2, proved with a sandbox copy without `START`.
- [ ] 3.3 SHIP-1, Guard 4 rows 1 to 5.
- [ ] 3.4 SHIP-2: result file, file before stderr, `exit 141` before the apply, PIPE ignored from it on, the `no-status` text.
- [ ] 3.5 SHIP-3: flag, comment, stub arguments and the `on_signal` hook.
- [ ] 3.6 Raise the three case floors to the printed counts.

## 4. Purge Workflow (#14460)

- [ ] 4.1 Tests first, as Phase 4 item 1 lists them.
- [ ] 4.2 `runner-purge-workflow.ts`: port type, step names, fall-through, reduced event, header (V-2).
- [ ] 4.3 The double in `worker-runner.integration.test.ts`.
- [ ] 4.4 Rebuild the bundle, run `--check`, commit it with the source.

## 5. Documents

- [ ] 5.1 Rotation runbook, the five parts.
- [ ] 5.2 Cutover runbook: §3, §3.0, §3.2, §5, §6 item 6 (V-3), §7.2 step 3, Diagnosis step 2.
- [ ] 5.3 ADR-352: V-1 and the addendum of 2026-12-26.

## 6. Verify and hand over

- [ ] 6.1 Light local checks within the CPU and memory limit; state the Terraform version of each.
- [ ] 6.2 `terraform validate` of the bumped form in a scratch copy.
- [ ] 6.3 Push as a draft; review; CI green on Terraform 1.10.5.
- [ ] 6.4 Merge gate: PR #14706 merged, `main` merged into this branch, light checks repeated, then ready.
- [ ] 6.5 Comments on #14501, #14460 and #14327.
