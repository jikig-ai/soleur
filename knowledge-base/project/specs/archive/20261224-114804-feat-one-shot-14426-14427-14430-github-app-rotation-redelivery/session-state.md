# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14426-14427-14430-github-app-rotation-redelivery/knowledge-base/project/plans/2026-12-24-feat-github-app-rotation-and-redelivery-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14426-14427-14430-github-app-rotation-redelivery-20261224T083549Z

### Errors
None

### Decisions
- T1 (#14426 customer PEM rotation): Add staged Tier-B subcommands (rotate-key-park, rotate-key-install with --resume and doppler_write=committed_verify_failed, rotate-key-verify with SPKI DER-SHA-256 fingerprint and exact 401 proof before --prune-retired) to scripts/bootstrap-customer-github-app.sh, widen G6c3 in tests/scripts/test-infra-privileged-tier-census.sh to ban CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED (+ 3 committed mutants, FLOOR=956 -> 962, CENSUS_ROWS=68), and enroll procedures in runbooks and ADR-350 without modifying ci-deploy.sh, soleur-host-bootstrap.sh, or github-app-key-probe.mjs.
- T2 (#14427 ops webhook-align parity): Create dedicated scripts/ops-github-app-webhook-align.sh and scripts/ops-github-app-webhook-align.test.sh (strictly separated from scripts/restrict-ops-github-app.sh), registered across all 4 test manifests.
- T3 (#14430 audited customer webhook redelivery): Implement --stage redeliver-webhooks inside scripts/bootstrap-customer-github-app.sh (dry-run default, --since required, --apply explicit, no --status flag, optional --installation-id filter in failed-only mode and required with --until <= 72h for --include-2xx, --max-redeliveries 50/200 with non-PII last_queued_delivered_at watermark, fresh JWT per call, fail-closed live binding and admissible DPA verification without touching /api/webhooks/github-customer, neutral stdout/stderr, and closed-schema 0600 O_EXCL O_NOFOLLOW non-repo/non-worktree --audit-log).
- T4 and deepen-plan hardening: Wire both owner_step_pending:github_webhook_secret and dry-run-first owner_step_pending:customer_github_webhook_secret in scripts/key-rotate.sh (updating key-rotate-workflow.test.sh in place at FLOOR=711); migrate all authenticated GitHub calls in bootstrap-customer-github-app.sh onto bc_curl + canonical origin pinning + GET /app slug verification + single shared column-0 parse_customer_gate_a_bindings(); keep assert_fixture_dir strictly for *.test.sh harnesses.
- Legal and Product sign-off (CLO L1-L6, advisory soleur:gdpr-gate, CPO APPROVED WITH CONDITIONS): Keep DOGFOOD_ACCOUNT_IDS, docs/legal/*, knowledge-base/legal/*, P-4, and /api/webhooks/github-customer untouched; enforce strict public neutrality, closed --audit-log allowlist with zero payload fetches, and mandatory CLO L5 runbook honesty disclosures.

### Components Invoked
- soleur:plan
- soleur:deepen-plan
- soleur:gdpr-gate (advisory)
- soleur:engineering:cto
- soleur:product:cpo
- soleur:legal:clo
- soleur:research:repo-research-analyst
- soleur:research:learnings-researcher
- soleur:workflow:spec-flow-analyzer
- soleur:engineering:review:security-sentinel
- soleur:engineering:review:architecture-strategist
- soleur:engineering:review:code-simplicity-reviewer
- soleur:engineering:review:test-design-reviewer
- soleur:engineering:review:observability-coverage-reviewer

## Operator Constraints

- constraint: Keep public PRs, issues, and committed files strictly neutral, never write historical binding counts, private binding identifiers, or non-public repo names into public text.
- constraint: Do not widen DOGFOOD_ACCOUNT_IDS, keep docs/legal, knowledge-base/legal, and P-4 untouched, zero cross-App credential fallback.
- constraint: Re-check live GitHub issue and PR status via gh before asserting state or starting work.
