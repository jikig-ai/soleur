# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261228-151414-2026-12-28-feat-untrusted-remaining-surfaces-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-10194-untrusted-remaining-surfaces-20261228T103241Z
- cto_spawns=0 in the parent run (planning used three CTO rounds)

### Errors

- No blocking errors. No suites were run at plan time.
- A first planning session stopped with nothing on disk; the research was redone.
- The first CTO ruling on write results was wrong for the board write tools and was corrected (R9).
- The settings deny reading .env files, so the flag comment in .env.example was not checked; the PR body must say so.
- Delivery of the drain label in a real run is not verified.

### Decisions

- Every label and note is off after merge; the CTO agent ruled on all technical forks (F1 to F14, R1 to R11).
- Ref, never Closes, for #10194 and #9601. One PR.
- Before ready: update #14836 and #10195; reproduce and file the follow-up message defect.

### Components Invoked

soleur:plan, soleur:deepen-plan, CTO, CPO, CLO, simplicity, typescript, architecture, security, test-design, observability, learnings-researcher

## Operator Constraints

- constraint: Scope is the Work list in the 2026-12-27 comment on #10194 and the 2026-12-27 addendum of ADR-287. Dark or flag-gated, annotate-only. Widening the notes to more sessions waits for my answer on #14836.
- constraint: Do not start #9543 or #10196. Operator-gated, report only: #9826 W3, #11237, #10111, #4672 flag-on, #9776, #9851. #14596 stays open; its first change is not a security boundary, never call it one.
- constraint: no prod apply, workflow dispatch, flag flip or credential change without my typed go; never read secrets; never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent.
- constraint: After each merge, post a short dated comment on #9601. No public security claim, and never describe in public text how a check could be got around.
- ci-is-the-gate: CI is the test gate, keep local runs small.

## Work Phase

- Status: complete (plan phases 1 to 6). Post-merge comments are left.
- Checks run: typecheck rc 0; eslint on changed files, 0 errors; the named suites pass; 17 planned mutations all red; C4, drain and pin suites pass.
- One timing test ("stays linear on adversarial 256 KB inputs") failed locally at machine load above 40; its code is not changed here. CI decides.
- Affected gate: NOT run (operator: CI is the gate). The ratchet lane is owed before ready.
- Follow-up message defect reproduced and filed as #14871. #14836 and #10195 updated.

## Review Phase

- Panel on `f2e0c32cf1`: 14 seats plus simplicity, all returned. P1 0, P2 4, P3 the rest. cto_spawns=1 (rulings D1, D2).

| Key | Sev | Seats | Disposition |
|---|---|---|---|
| PAT-1 eval suite broken by the wrapped union | P2 | pattern | fixed |
| CQ-1, CQ-2 failure semantics of the flag read misdescribed | P2 | code-quality | fixed in the runbook and three comments |
| T1 timeout value unpinned; T2 user id unpinned | P2 | test-design | fixed |
| T3, T4, T5 = ST-2 test gaps | P3 | test-design, structural | fixed |
| TS-1 required `labelAsData`; PAT-2, PAT-3, PAT-4; CQ-3 | P3 | typescript, pattern, code-quality | fixed |
| S1 chapter closing-tag pattern | P3 | security | fixed per D2 |
| PERF-1 board flag read awaited alone | P3 | performance | fixed per D1 |
| PERF-2, UI-2, AN-1, AN-2, ST-1 | P3 | performance, user-impact, agent-native, structural | recorded in the ADR addendum; #10195 to be commented |
| ST-3 label words unpinned on older inline arms (pre-existing) | P3 | structural | fixed |
| UI-1, UI-3, H1 plan wording | P3 | user-impact, git-history | fixed |
| SIM-4, SIM-5, SIM-6 repeated fields, condition and flag list | P3 | simplicity | fixed |
| SIM-1 merge the leader label suite into the chunked suite | P3 | simplicity | declined: separate suites with their own mocks are the pattern here, and the two need different resolver mocks |
| SIM-2, SIM-3 trim test rows | P3 | simplicity | declined: the rows are the plan's test matrix |

- Fix round 1 over `f2e0c32cf1..6e2879ed9c`: 13 of 13 seats, P1 0, P2 0, P3 8.

| Key | Sev | Seats | Disposition |
|---|---|---|---|
| CQ-4 = UI-4 an unreachable Flagsmith does raise `flag-unresolved` | P3 | code-quality, user-impact | fixed in the resolver comment and the runbook (corrects the CQ-1, CQ-2 row) |
| PERF-3 plan and task 4.1 still gave the old order | P3 | performance | fixed |
| H1-a, H1-b which code the null-argument wording cites | P3 | git-history | fixed |
| UI-5 when the board label stops | P3 | user-impact | fixed |
| ST-4 "not instructions to you" unpinned in two labels | P3 | structural | fixed |
| T6 failed write together with a failed flag read | P3 | test-design | fixed |
| FX-1 two catches for one fault | P3 | simplicity | kept: D1 requires the catch where the read starts, and T6 now covers it |

- Verification pass over `f2e0c32cf1..514dabb74e`: 1 of 1 seat, P1 0, P2 0, P3 2. Every sampled fix closes its finding.

| Key | Sev | Seat | Disposition |
|---|---|---|---|
| V1 in a Flagsmith outage only the read that hits the 2 s cap counts as off; a read in the 5 s after the failed fetch uses the env mirror and sends no `flag-unresolved` | P3 | verify | recorded here, text not changed: a fix after this pass needs the full panel again, and no behaviour is wrong. It narrows the CQ-4 row |
| V2 two plan lines describe the code before the fixes (`labelAsData` is required; the board flag read starts with the write) | P3 | verify | recorded here, same reason |

- cto_spawns=1. Review evidence is posted on PR #14860.

## QA Phase
- Skipped by rule: the plan has no `## Test Scenarios` section.

## Ship Phase

- Completeness check (advisor tier): COMPLETE against the nine criteria. One nit at about 10% confidence, not acted on: a board write result is now turned into JSON outside the write's own error handling.
- Marketing disposition: skip (nothing is switched on; public wording stays "built and switched off").
- Incident gate: matched two "what if" sentences in the plan about Flagsmith being unreachable. No event took place, so no report was written; the two sentences were reworded.
- Pre-flight: the database-isolation check was not run (it needs a Doppler read). No environment setting changes here.
- Net issue flow: +1 (#14871), override recorded in the PR body.
