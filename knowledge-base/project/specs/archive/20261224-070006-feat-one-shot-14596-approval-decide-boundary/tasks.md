---
lane: cross-domain
---

# Tasks: chat approvals with the Owner's own browser session (PR-1, Ref #14596)

Plan: `knowledge-base/project/plans/archive/20261224-070006-2026-12-24-fix-approval-decide-boundary-plan.md`. The plan holds the detail; this list holds the order. Rulings: `decision-challenges.md` in this directory.

Standing limits: no migration, no secret, no flag change, no workflow dispatch, no secret read, no production database call. PR-1 is not a boundary: never write that it is. `Ref #14596`, never a closing keyword. CI is the test gate; run only the touched test files on this host. Failing tests first.

Publication limit (rows F10 and L7): the private notes for #14596 hold the full analysis. Code comments, test names and commit messages never describe a way around the check.

## 1. Measurement

- [x] 1.1 `server/approval/ops.ts`: marker `SOLEUR_APPROVAL_DECIDE_RECEIVED`; update the pinned list in `test/approval/ops.test.ts`
- [x] 1.2 `server/ws-handler.ts` `approval_decide`: arrival line first (approval id, `path=ws`); `path=ws` on the decided marker. Keep the decide call and the wake line byte-identical (`G1-WS1` to `G1-WS3`)
- [x] 1.3 `lib/session-claims.ts`: audience class and sign-in class of an access token, client-safe, closed sets; `test/session-claims.test.ts`

## 2. Server side

- [x] 2.1 `server/approval/waiters.ts`: map on `globalThis` under `Symbol.for`; two-copies test
- [x] 2.2 `server/approval/gate-flow.ts`: `emitStatus(approvalId, "rejected", false)`; turn the existing test around
- [x] 2.3 Decide route: read the session token once, log `ui_surface`, `audience`, `sign_in`; no refresh here
- [x] 2.4 Decide route: 42501 with audience `runtime` answers 403 `web_session_required`; every other 42501 stays 404
- [x] 2.5 Decide route: wake the waiter after a recorded decision, not for a pending row; rewrite the header comment

## 3. Browser side

- [x] 3.1 `lib/chat-state-machine.ts`: final status stays, `approved` never back to `pending`, outcome rule; property test
- [x] 3.2 `lib/approval-decide-client.ts`: refresh once when the audience is runtime (5 s bound), POST (20 s bound), closed result, one report per failure; test with the real auth client and a stubbed fetch
- [x] 3.3 `components/approvals/approval-landing.tsx` onto the shared client; `signed_out` shows the sign-in line
- [x] 3.4 `components/chat/approval-request-card.tsx`: remove the second lock phase; error line only while the card is unchanged since the failure
- [x] 3.5 `lib/ws-client.ts` and `components/chat/chat-surface.tsx`: `sendApprovalDecide` over HTTP with the card's conversation id; `agentWaiting: false` and `agentWaitUnknown: true` when the socket is not open; `signed_out` shows the sign-in line, and the chat stays; `test/ws-client-approval-decide.test.tsx`

## 4. Quiet-period probe

- [x] 4.1 Write the eight rows of the Guard Contract as tests, then `scripts/followthroughs/approval-decide-ws-quiet-14596.sh`

## 5. Records

- [x] 5.1 ADR-309: dated addendum and forward pointer, with the CLO text (ii) as replaced by row L7
- [x] 5.2 `model.c4` edge and store description; regenerate `model.likec4.json`; C4 tests and `c4-count-parity.test.sh`
- [x] 5.3 `compliance-posture.md`: CLO text (i)
- [x] 5.4 Check that no anchor or floor of `test/approval-guard1-mutation.test.sh` moved

## 6. Ship

- [x] 6.1 CLO agent writes `knowledge-base/legal/audits/2026-12-counsel-review-14596.md` against the final head; pointers in the three earlier records
- [x] 6.2 PR body with CLO text (iii); the operator rows O-1 to O-4 stated plainly
- [ ] 6.3 STOP before merge: operator confirmation (row O-1)
- [ ] 6.4 After merge: AC13; file the probe's tracker issue (the mint-hook issue is filed: #14619); dated comment on #9601; #14596 stays open
- [ ] 6.5 Ask for the one read-only count (row O-2)
- [ ] 6.6 `sign_in` ends when PR-2 merges or by 2027-01-31, whichever is first (row L6). If PR-2 has not merged by then, one PR removes `sign_in` from the decide route and the sign-in class from `lib/session-claims.ts`, and removes every `sign_in` read from `scripts/followthroughs/approval-decide-ws-quiet-14596.sh`. Without the second part the probe counts every new line as an older release. The tracker issue of 6.4 names this date.

## Not in this PR

PR-2 (migration, removal of the WebSocket decide path): its own plan, after the measured quiet period. See "Outline of PR-2" in the plan.
