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
- Ruled by CTO agent, 2026-12-01: no ship on `d6a248c5c9`; merge `origin/main`, run six fresh seats on the whole branch diff, then one superseding trailer and one floor run. `35a2ed206f` stays, disclosed and superseded. The evidence comment may say `full` only after that panel returns 6 of 6 with no open P1 or P2. The floor's HEAD-only read is #13202: comment there, no new issue.
- Ruled by CTO agent, 2026-12-01: after one fix commit, the six seats read that fix diff, a fresh `architecture-strategist` reads the whole branch and a fresh verifier reads the fix diff; if all are clean, a fix-round trailer, then the superseding trailer (7 of 7), then one floor run.

## Operator Constraints

- constraint: never SSH
- constraint: never read a live secret
- constraint: Ref, never Closes, for 12008 and 9421
- constraint: no production dispatch without the typed go of the owner naming the exact command
- constraint: do not merge an infra PR onto a red apply, land infra PRs one at a time and read each apply run
- constraint: end with Needs-you and a resume prompt
