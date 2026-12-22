# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-22-fix-factory-runner-guards-apply-wrapper-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14501-runner-guards-apply-wrapper-20261222T210818Z

### Errors

None unresolved. Main moved during planning (8d75a1bc50 changed scripts/lib/test-affected-paths.sh, also edited by VF-3). show/output/apply with only the AWS state keys is untested against the real s3 backend; Apply 0 is the first real use.

### Decisions

- CTO rulings D1 to D5 are in decision-challenges.md (static window via main.test.sh --guard-only once per run, tree check including ignored files, per-stage plan credentials, revert-worker set).
- One PR kept despite the split threshold, because the #14500 ruling fixed its contents.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto (twice), learnings-researcher, spec-flow-analyzer, code-simplicity-reviewer, architecture-strategist, security-sentinel, test-design-reviewer

run_health_dir: .soleur/runs/feat-one-shot-14501-runner-guards-apply-wrapper-20261222T210818Z

## Operator Constraints

- constraint: Never run terraform apply, never plan against real state, never create Hetzner resources, never read Doppler secrets, unless I give an explicit per-command go inside step 2.
- constraint: A Doppler probe uses an invalid token (dp.st.invalid) against a non-existent name, never an empty token.
- constraint: Review seats make no live credentialed probes and run no gh, doppler or ssh.
- constraint: Merge holds: use Ref #N for #14504 until its last part merges.

## CTO Spawns

cto_spawns=1
