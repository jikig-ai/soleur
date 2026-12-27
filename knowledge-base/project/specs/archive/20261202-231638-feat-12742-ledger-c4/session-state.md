# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-02-feat-inngest-archive-stale-apps-op-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-12742-ledger-c4-20261202T114755Z
- cto_spawns=0 (one-shot parent; the planning subagent ran its own CTO rulings R1-R6, recorded in decision-challenges.md)

### Errors

- A local privacy hook blocked shell reads of tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh; its count change is listed for the implementer.
- A decision-challenges class failed technical-ruling-gate; fixed to operator (production-mutating).
- The probe command first carried a doppler prefix, rejected by preflight Check 10; reverted to bash with a comment.
- The Guard 2 Assembly (R3) label failed lint-guard-contract; fixed.

### Decisions

- R1: restore keyed on archived ids (restore_app_ids plus app(id:)), with refusals restore_ids_unexpected and bad_ids.
- R2/R6: restore succeeds on URL listed once, not archived, counts unchanged; id_match is a warning; idempotent already_active.
- R3/R4: one combined op arm, mode from an op-to-mode table in _archive_call; HMAC copy count 19 to 20; every failure exits 1.
- R5: every Guard Contract mutation row stays a permanent test case; source mutants via sed on a scratch copy.
- Deepen: server data hardened, hook-binding field, EXIT trap carries archived ids; replay and the self-approving reviewer disclosed as accepted gaps.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, the plan-review panel, observability-coverage-reviewer, security-sentinel, lint-guard-contract.py, lint-infra-no-human-steps.py, technical-ruling-gate.sh

run_health_dir: .soleur/runs/feat-12742-ledger-c4-20261202T114755Z

## Operator Constraints

- constraint: Never dispatch inngest-host-replace, inngest-host, cutover-inngest op=resume or any production-mutating workflow without a fresh typed owner go that names the exact command.
- constraint: Only one session dispatches. Check gh run list -w cutover-inngest.yml -L 2 before any resume.

## Review Phase

- Status: complete at ad872f86af (2026-12-02).
- Scan gate: `refuse` with one unscannable file (cutover-inngest-workflow.test.sh, shellcheck timeout/OOM on a contended host); the operator authorized skipping it. No zero-finding SAST claim for the range. Of 158 findings, 1 PR-introduced (SC2155 test-only, matches 15 pre-existing siblings).
- Design-validity pass (simplicity + architecture) then CTO rulings Q1-Q5: op is forward-only (restore removed), reason table single-sourced in the runbook, Guard 2 census trimmed, runbook step 1 requires the dry-run marker row in Better Stack, retirement follow-up #13407.
- Main merged at 34eb6bdf65 (#13153, CLI pin v1.53.0); the hook's GraphQL literals replayed on inngest/inngest:v1.53.0 with responses identical to v1.45.1.
- Panel: 11 seats, 0 P1. Fix round 1 (6 P2 + P3s) and fix round 2 (1 P2 + 7 P3 from the fix-round verifier). New REASONS: link_env_invalid, duplicate_id, postcheck_unexpected_rows, public_row_changed (24 total).
- Filed: #13407 (retire the op), #13412 (rearm hook accepts unknown modes; signed bodies never expire), #13413 (push-infra-config treats 202 as success).
- Final suites: hook 674/0 (64 cases, 27 mutants), workflow 1051/0, staleness 19/0 + 26/26, argv-bearer sweep 829/0, infra-config-apply 269/0, trio census 652/0, guard-vacuity-floor 32/0.
