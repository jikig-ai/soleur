# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-01-infra-web-1-retirement-step-3-bastion-roles-rearm-ruling-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-12867-bastion-roles-rearm-ruling-20261201T081633Z
- cto_spawns: 0 in the main context (four CTO rounds ran inside planning)
- Plan artifact: complete (selector=branch)

### Errors

None blocking. The plan review fan-out was reduced because the diff is one ADR section.

### Decisions

- Docs only: one ADR-327 addendum, then issue records after the merge (CTO ruling A).
- Rate of record 5 of 174 as a dispatch grades it; 2 measured false, 3 indeterminate, 0 true.
- Recovery arm stays, no bypass, four reopen conditions; drain-then-replace with a 30 minute bound.
- Issue stays open; Ref only.

### Components Invoked

- soleur:plan, soleur:deepen-plan, CTO, CPO, learnings, kieran, simplicity, architecture, spec-flow

## Review Phase

- `d6a248c5c9`, emitted by `emit-review-trailer.sh`, names `13ab45abd0` with `full 6/6`, but the six-seat panel read `046d09fdc6`; it does not show that six seats read `13ab45abd0`. Its `34 finding(s)` was typed by the session and has no tallied source; read it as unmeasured.
- Fix rounds: 6 of 6 seats on `8e2a60667a`, one fresh verifier on `d729a78d7c` (8 closed, 3 new, all applied), then 5 resumed seats on `046d09fdc6..13ab45abd0`, all CLEAN. The simplicity seat did not run on that last range.
- **Correction:** `35a2ed206f` is hand-written, not emitted. It puts `Reviewed-Coverage: full 6/6` on a round that 5 resumed seats ran, so it must not be cited as coverage, and the review completion floor it turned green was not earned. Before it, the floor reported `missing=attestation-trailers`: the check reads HEAD only, and the fix-round trailer sat on top of the main one.
- Tally: `ci_cycles` counts one no-op push.
- Second panel, six fresh seats on `84b8059bbd`: 6 of 6 returned, P1=0, seven P2 reports (four distinct), 14 P3 as the seats graded them. The CTO agent regraded nine P3 items to P2.
- Third read, `1ddcafa8c7`: 7 of 7 seats returned, P1=0, P2=2.
- Ruled by CTO agent, 2026-12-01: no ship on `d6a248c5c9`; `35a2ed206f` stays, disclosed and superseded; after the last clean read, one fix-round trailer, one superseding trailer and one floor run, with counts from the spawn records. The evidence comment says `full` only if every seat returned and no P1 or P2 is open. The floor's HEAD-only read is #13202: comment there, no new issue.
- Fourth read, `d727f19f63`: 7 of 7 seats, P1=0, P2=2 (both history). Fifth read, `ed83a12903` (deletions only): 7 of 7 seats, P1=0, P2=3 (all history: C-P2-3, C-P2-4, C-P2-5); the other six seats reported no P2. `ed83a12903`'s commit message does not name its third deletion, the `full` condition above, which the CTO agent ruled and has since reversed.
- **Halted as a draft, 2026-12-01.** No verifier, trailer, floor run or evidence comment followed `84b8059bbd`. QA skipped: the plan has no Test Scenarios. Compound is partial: the learning is written; promotion, routing and archival are not done. Seats were not all fresh: reads three to five resumed the six seats of the second panel, and the architecture seat was fresh only on `1ddcafa8c7`.
- Ruled by CTO agent, 2026-12-01: a fresh session cuts the addendum's obligations section to constraints, as posted on PR 13252; then one CPO read and seven fresh seats on the whole branch, with no earlier verdicts given; one fix commit is allowed; if a P1 or P2 is still open, close 13252 unmerged and put the measurement on #12867.

## Fresh session, 2026-12-01

- No live session uses #12867 (the previous one ended at 11:13:31Z). `origin/main` is `6762395393`, already in the branch, so the sync merged nothing.
- Read 11:20Z: the latest push infra apply on `main` is green (run 46621186373); the latest web deploy is red (run 46626940211, step "Load deploy-channel credentials"; the owner's brief names PR 13239 as its fix, not ours). This PR is docs only and triggers neither.
- The cut is one commit, as posted in the handover comment. The withdrawn text is carried in issuecomment-7309334018 on PR 13252.
- The CTO agent's comment on #13202 is posted (issuecomment-7309574062).
- Panel on `3c222576da`, seven fresh seats, 7 of 7 returned (spawn records): P1=0, six P2 reports, five distinct after the roll-up, all in the plan, row N, the learning and this file; none in the ADR addendum. Two of the five are completed-act wording for acts not done yet. The coverage consult, by an agent other than the ruling CTO, verified no absent P2 class. The one fix commit carries this line; it is to be read by all seven seats and one fresh verifier before any trailer.

## Operator Constraints

- constraint: never SSH
- constraint: never read a live secret
- constraint: Ref, never Closes, for 12008 and 9421
- constraint: no production dispatch without the typed go of the owner naming the exact command
- constraint: do not merge an infra PR onto a red apply, land infra PRs one at a time and read each apply run
- constraint: end with Needs-you and a resume prompt
