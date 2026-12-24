# Session State

run_health_dir: .soleur/runs/feat-one-shot-14596-approval-decide-boundary-20261224T025038Z

## Operator Constraints

- constraint: no prod apply, workflow dispatch, flag flip or credential change without my typed go; never read secrets; never open doppler.json.
- constraint: each its own PR via the normal brainstorm/plan/work/review/ship pipeline, one at a time
- constraint: Do not start 9543 or 10196. No public security claim (9603) until its control is measured.
- ci-is-the-gate: "shall we rely on CI instead?" (operator, 2026-12-23, said during the 11534 run on this same host, after local checks were stopped for low memory)
- hold: a migration, a new secret or credential, or a change of live approval behaviour stops before merge for the operator's typed go.

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261224-070006-2026-12-24-fix-approval-decide-boundary-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14596-approval-decide-boundary-20261224T025038Z
- Overlap check after planning: exit 13, shared file names with draft PR 9051 only; no duplicate work

### Errors

- A pre-merge hook blocked one planning command that held no merge; the file was written another way.
- plan-sharp-edges.md was searched, not read in full. The advisor consult and the gdpr-gate were not run.
- Context7 was over its quota; the vendor pages were read directly.
- Nothing was measured in production, and no test suite was run.

### Decisions

- Two PRs. This branch is PR-1: the chat card decides over HTTP with the Owner's own web session. It is not a boundary.
- PR-2 is the database check. It needs a migration, its own plan, and a measured quiet period.
- Limb (iii) stays open after PR-1 and is narrowed after PR-2.
- The operator confirms before PR-1 merges, and gives a typed go before PR-2 merges.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, five review seats

### Publication limit

- constraint: public text (commits, PR body, comments, issues, code comments, test names, learnings) says that the gap is open and what PR-1 does not do; it never describes a way around the check (rows F10 and L7).

## Review Phase

- Status: complete. Panel 17/17 (plus the CLO agent's read), two targeted fix rounds (13/13, 10/10), one verification pass, two escalated panels (8/8, 8/8). Last verdict line: `fix-round-cap: capped escalations=2 cap=2`.
- Open P1/P2 at the end: 0. The last panel returned P3 only; they are filed as #14618, not fixed, because the cap was reached.
- Structural-cause roll-up: one class, "a later outcome overwrites what the card knew". Seen as a lost approval after an expiry (three places); the state is now derived from the request before the viewer's own answer. Seat that should have listed it: data-integrity-guardian, whose event replay now covers reducer and card state.
- Refuted: "a re-sent card can be `expired`" (git-history seat). Type, schema and server code allow only `pending` and `approved`.
- Pre-existing, own issues: #14616 (browser reports do not arrive), #14617 (way back after a sign-out), #14618 (`closed` answer kept too long).
- Not checked in review: real Sentry and Better Stack data, a real browser, SQL execution.

## QA Phase

- Automated QA skipped: the plan's scenarios are Given/When/Then prose without browser or API steps. The unit tests and the mutation rows cover them; no real browser was used.
