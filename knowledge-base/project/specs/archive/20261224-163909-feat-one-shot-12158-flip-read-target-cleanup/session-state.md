# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-24-chore-drop-flip-read-leftover-target-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-12158-flip-read-target-cleanup-20261224T135006Z
- cto_spawns=2

### Errors

- deepen-plan was scaled down to two review seats (four deleted lines); no test suite was run in planning.

### Decisions

- Four deleted lines, one runbook paragraph, one learning file. No .tf file, no destroy, no ack.
- Rulings D1 to D7 are in decision-challenges.md.
- Two load-only time limits (four web-platform source-walk tests, opencode-npm-package) have no issue: green alone, seen only at load 24-31.

### Components Invoked

- soleur:plan, soleur:deepen-plan (scaled down), soleur:engineering:cto

## Operator Constraints

- constraint: PRs use Ref, never Closes, for #12158, #9927 and #10390.
- constraint: No relay stage, not even a plan, without the owner's go quoting the exact command.
- constraint: Any host replace, op=resume, op=rollback, arm-token revoke or workflow dispatch needs the owner's typed go naming the exact command.
- constraint: V4 (#14448) and #14449 are out of scope; do not add the infra-credentials loader to any apply workflow on.push.paths.
- constraint: Never re-run an apply run from before bf5d0914a7.
- constraint: Leave .worktrees/owner-12158-tierb-seed locked and untouched until step 1 is merged. Leave other sessions' worktrees alone.
- constraint: Always export PU_TIERB=0 for local test runs.
- constraint: Technical questions go to the CTO agent, not to the owner.

## Review Phase

- Panel head: `4d6d28a64c`. Class code, tier none, 8 of 8 seats reported: 0 P1. Findings are in the run directory, `seats/`.
- CTO rulings on the findings: rows R1 to R6 of `decision-challenges.md`. Rejected: F3 and F4.
- Owed after this PR: TDR-2 and the relay rollback text go on #12158, SEC-2b goes on #13337.
- Fix round 1 on `6bf5ad719b`: 7 of 7 seats reported, 0 P1. Answers: rows A1 to A7. The build-limit date was corrected too.
- Verification seat on `d3e6d9800e`: 0 P1, 1 P2, 2 P3. Answers: rows V-1 to V-3. An escalated panel over the fix range follows.
- Escalated panel on `85715ad8e3`: 4 of 4 seats, 0 P1. The new dispatch steps contradicted the red-run runbook and are gone. Answers: rows W-1 to W-5.
- Second escalated panel on `bdcb8d2467`: 4 of 4 seats, 0 P1, 3 P2. Answers: rows X-1 to X-8. The escalation cap is reached; one seat reads the last edit.
- Last verification seat on `d9e52fd743`: 0 P1, 0 P2, 1 P3 (VF-1), carried to #12158 for the next PR. Review evidence: PR comment 8037641117.
- Coverage consult: three classes named, all checked and clear.

## QA Phase

- Skipped: the plan has no test scenarios and the change has no user interface. The plan's pre-merge commands were run and pass.

## Compound Phase

- Learning file extended with the review lesson and six session errors. No rule went to AGENTS.md (budget in its warning tier).
- The skill rule for fix rounds is on #12158 (comment 8037786223), because ruling D6 limits what this PR may hold.
- The plan and this directory stay live until ship archives them: ship still reads both.
