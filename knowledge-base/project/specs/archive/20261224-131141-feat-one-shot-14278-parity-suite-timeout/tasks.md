---
feature: feat-one-shot-14278-parity-suite-timeout
lane: single-domain
plan: knowledge-base/project/plans/archive/20261224-131141-2026-12-24-fix-provisioner-parity-mutation-suite-bound-plan.md
---

# Tasks

> 1.2 and 2.2 record the first version. Review changed `restore()` to one `cp --parents` over the file list and
> added `control-E`, so the battery is now 144 cases; see the plan's amendment.

## 1. Implementation

- [x] 1.1 `web-host-provisioner-parity.test.sh`: add the `tokens` line filter as the first statement of the line loop in `written_by()`, with its reason comment.
- [x] 1.2 `web-host-provisioner-parity-mutation.test.sh`: replace the per-file loop in `restore()` with one `cp -R "$PRISTINE_REPO/." "$TF_REPO/"`, keep the FATAL text and `exit 2`, add the comment about extra files in `PRISTINE_REPO`, and update the "copy and restore loops" comment above `TF_FILES`.

## 2. Verification

- [x] 2.1 Run the guard: `18 passed, 0 failed`.
- [x] 2.2 Run the battery once (about 4 to 5 minutes on the shared machine): `143 passed, 0 failed (143 cases)`.
- [x] 2.3 Check the diff against AC2 and AC5.
- [x] 2.4 Run the tests listed in AC3, and check once that a failing copy in `restore()` prints the FATAL text and exits 2.
- [x] 2.5 Push, then read the suite's row in `suite-timings-infra-0` from the first completed leg 1/4 run (AC4).
- [x] 2.6 PR body: `Closes #14278` if AC4 is met, `Ref #14278` if the row is PASS but above 360000 ms.
