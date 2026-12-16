# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-track-b-decommission-pr-a-teardown/knowledge-base/project/plans/2026-12-15-feat-track-b-decommission-pr-a-teardown-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-track-b-decommission-pr-a-teardown-20261215T151205Z

### Errors
None

### Decisions
- Mode-switch the existing `apply` job of `.github/workflows/apply-ci-ssh-key-root.yml` via the single `confirm` dispatch input (`APPLY-CI-SSH-KEY-ROOT` -> `mode=apply`, `TEARDOWN-CI-SSH-KEY-ROOT` -> `mode=teardown` written to `$GITHUB_OUTPUT`, never `GITHUB_ENV`/`GITHUB_PATH`) (CTO T1–T2).
- Implement Check 1 (`soleur-ci-ssh/prd` 0 service tokens) via `bc_curl` REST API (`GET https://api.doppler.com/v3/configs/config/tokens?project=${target_project}&config=prd`, `readonly target_project="soleur-ci-ssh"` on its own line for `G7d`, explicit `DTF_STANDIN` refusal for `G8g`, `S3_MANIFEST` registration, strict `python3 -I` JSON parser, failing closed on HTTP `404`), and Check 2 via `git -c core.quotePath=true grep -z -lE` excluding the 5 self/test/KB paths (CTO T3a–T3b).
- Keep `allowlist`, `gate`, and `Terraform apply` strictly unconditional (`no if:`), fail closed on 0-resource or all-no-op teardown plans, and split post-apply verification into `publish` (`mode == 'apply'`) and `verify-teardown` (`mode == 'teardown'`) (CTO T4, T6).
- Remove `"soleur-ci-ssh"` only from `G7K_PROJECTS` (`tests/scripts/test-infra-privileged-tier-census.sh:2553`), keeping `G7_PROJECTS`, `G7_OWNER_ROOTS`, `CENSUS_ROWS`, `MUTANT_FLOOR`, and `trio-baseline.tsv` untouched (CTO T5).
- Update `ADR-327`, `ADR-320:31`, `model.c4:991-992` + `model.likec4.json`, and `infra-credential-tiers-8209.md` in PR A (CTO T7).

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`
- `soleur:spec-templates`
- `soleur:gdpr-gate`
- `soleur:engineering:cto`
- `soleur:engineering:research:repo-research-analyst`
- `soleur:engineering:research:learnings-researcher`
- `architecture-c4-and-precedent-researcher`
- `soleur:engineering:infra:terraform-architect`
- `soleur:product:spec-flow-analyzer`
- `soleur:operations:coo`
- `soleur:product:cpo`
- `soleur:engineering:review:code-simplicity-reviewer`
- `soleur:engineering:review:architecture-strategist`
- `soleur:engineering:review:security-sentinel`
- `soleur:engineering:review:test-design-reviewer`

## Operator Constraints

- constraint: Every prod merge or workflow dispatch requires its own explicit per-command typed go-ahead from the operator; never arm auto-merge on rotation or infra PRs.
- constraint: Hold PR A merge and live teardown dispatch until sibling PR-D and Stage O-SSH-3 complete and the operator gives explicit typed go.
