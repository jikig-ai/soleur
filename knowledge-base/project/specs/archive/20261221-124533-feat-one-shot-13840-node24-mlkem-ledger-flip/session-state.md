# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13840-node24-mlkem-ledger-flip/knowledge-base/project/plans/2026-12-21-feat-promote-web-platform-pqc-ledger-retire-13769-probe-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13840-node24-mlkem-ledger-flip-20261221T102504Z

### Errors
None

### Decisions
- CTO T1: Leave `apps/web-platform/infra/ci-deploy.sh` untouched to avoid `sha256sum` parity drift and firing `apply-deploy-pipeline-fix.yml` on merge.
- CTO T2: Remove `FT_SCRIPT` and Case 11 from `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` and lower `MIN_CASES=11` to `MIN_CASES=10`.
- CTO T3: Hand-delete the single retired suite row from `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
- CTO T4 + CLO: Set `brand_survival_threshold: none` (explicit scope-out for test-only `ci-deploy-pqc-probes.test.sh`), keep `disclosed_as: "not-publicly-claimed"`, zero legal-doc edits, update `does_not_defend` residuals, cite hostnames `soleur-web-platform`/`soleur-web-2` with zero `10.0.1.10`/`"web-1"` literals.
- SpecFlow: Remove `follow-through` label from `#13840` before merging PR `#14484` (`Closes #13840`).

### Components Invoked
- `soleur:plan`, `soleur:plan-review`, `soleur:deepen-plan`, `soleur:spec-templates`, `cto-agent`, `clo-agent`, `spec-flow-agent`

## Operator Constraints
- Never run a host replace, terraform apply on prd, or any production-mutating command without explicit per-command go-ahead.
- Never git stash.
- Review seats never read prd credentials or run gh/doppler/ssh.
- No PQC overclaim: a ledger row flips only on measured evidence (probe output, run id).
- Out of scope: at-rest umbrella #6893 (#6897, #8620).
