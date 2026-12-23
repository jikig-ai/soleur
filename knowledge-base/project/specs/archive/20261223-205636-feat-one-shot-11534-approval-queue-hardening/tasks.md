# Tasks: approval-queue deferred hardening (PR 1, Ref #11534)

Plan: `knowledge-base/project/plans/2026-12-23-chore-approval-queue-deferred-hardening-plan.md`. The plan holds the detail and the exact texts; this list holds the order. Rulings: `decision-challenges.md` in this directory.

Standing limits: no migration, no flag change, no prod apply, no workflow dispatch, no secret read, no public security claim. Do not state that the flag is off or on.

## 0. Before code
- [x] 0.1 Rebase on `origin/main`; check that no other open PR touches `server/approval/`
- [x] 0.2 #13931 was not started when PR 1 was ready, so the literals are hand-edited here (R19)
- [x] 0.3 Put U1 and U2 to the operator (needed before merge, not before code)

## 1. Session slot reservation (`Closes #12657`)
- [x] 1.0 Shared `FakeDb` helper and the new `setup` (plan 1.6)
- [x] 1.1 Write `test/approval/session-slot-reservation.test.ts` (Guard 1 cases) and see it fail
- [x] 1.2 `permission-callback.ts`: `reservedGates`, `openGates()`, per-call `releaseSlot`, `finally`; log `held` and `reserved`
- [x] 1.3 `gate-flow.ts`: required `reserveSlot`, called directly above `let submitted`
- [x] 1.4 `gate-flow.ts`: bound the role read and the `refineConsumeReason` read; move `combineSignals` above the `submit` switch
- [x] 1.5 Session-full and pending-cap texts; reword the `capReached` message
- [x] 1.6 Update the test files that build `RunApprovalGateArgs`, and those that pin the old texts

## 2. Wait loop
- [x] 2.1 Tests for the default schedule (12/13 boundary, full wait at minimum jitter)
- [x] 2.2 `waiters.ts`: bounded read with its tests, two intervals, header promise, `WaitStatus` alias

## 3. Bind failures
- [x] 3.1 Tests: malformed id, no row, unusable sender, read error, tenant-client failure
- [x] 3.2 `gate.ts` split and the `gate-flow.ts` bind branch; `APPROVAL_REPLY_TARGET_DENY`

## 4. Refused decisions and the silent read
- [x] 4.1 `ops.ts`: `decideRefused`
- [x] 4.2 `ws-handler.ts` and `decide/route.ts`, with tests
- [x] 4.3 `notifications.ts` workspace-name read, thrown and returned error, with tests

## 5. Input caps
- [x] 5.1 Extend `canonical-schema-drift.test.ts` (Guard 2) and see it fail
- [x] 5.2 `TOOL_INPUT_CAPS`, `overCapField`, `SPECS`, the three tool files, the early check
- [x] 5.3 Named "cap + 1 is refused as invalid_input" test in `canonical.test.ts`; fix the over-cap fixtures in `render.test.ts` and `canonical.test.ts`, keeping their titles
- [x] 5.4 Replace the "no length cap" header rule

## 6. Client half of the per-requester cap
- [x] 6.1 `service.ts`: `AP432` to `requester`, with test and comment

## 7. Mutation battery (last code commit)
- [x] 7.1 Add eight rows, re-anchor `G1-LO7`, `G1-CAP3`, `G1-C12`, `G1-GD18`; counts and `FLOOR` from a run
- [x] 7.2 `--check-anchors`, then the edited rows; `tsc --noEmit` (changed files locally, rc 0; the whole project is owed to CI)

## 8. Records and issues
- [x] 8.1 ADR-309 addendum
- [ ] 8.2 CLO record at ship against the final head (records the `EMAIL_DENY_BODY` change of 2026-12-23, the kept subject text, and #14598 as a known earlier gap); pointer in the #4672 audit; posture row
- [x] 8.3 File three issues (ref-sha pinning, limb (iii), 9b(a)) and the outbound compliance-text issue, after a duplicate check (#14595, #14596, #14597, #14598)
- [ ] 8.4 Rewrite the #11534 table; it stays open. Reopen #12606 for U1
- [x] 8.5 PR body: changed texts, flag ON per the 2026-12-23 listing, #12668 stays open, `Ref #11534`, `Closes #12657`

## 9. After merge
- [ ] 9.1 Check Sentry and the `SOLEUR_APPROVAL_REQUESTED` marker; record "not exercised" if there was none
- [ ] 9.2 Comment on #7893
- [ ] 9.3 PR 2 as its own pipeline, held for the operator's typed go (U3)
