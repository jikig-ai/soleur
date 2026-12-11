# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13850-docs-only-merge-group-wallclock/knowledge-base/project/plans/2026-12-11-ci-cut-docs-only-merge-group-wallclock-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13850-docs-only-merge-group-wallclock-20261211T113119Z

### Errors
None

### Decisions
- **CTO Ruling T1 (`oracle-index-check` pure-docs scoping):** Add a fail-closed 6th output `docs_only` (`true|false`, default `false`) to `oracle-selection` (`scripts/ci-oracle-lane.sh`) and keep `oracle-index-check` job-level `if:`/`needs:` and the `test` aggregator byte-identical (`AGG_DIGEST` unchanged); gate `oracle-index-check` checkout on `oracle_only == 'true' && docs_only != 'true'` and exit 0 early in the manifest step strictly after `ORACLE_LEG` validation and before `[ ! -f "$legs" ]`.
- **CTO Ruling T2 (`docs_only` eligibility & Status-A residual):** Emit `docs_only=true` iff `oracle_only=true` and `plain_docs=1` (no `scripts/lib/test-affected-paths.sh`, no `is_oracle_data_path`, no `diagrams/*`, and every row strictly `(A, 000000->100644)` or `(M, 100644->100644)` — keeping deletions `D` and mode `100755` validated by `oracle-index-check`), accepting the narrow Status-A `test-affected-kb-consumers` residual backstopped by the post-merge `push` full battery (`push-dedupe` Guard 3).
- **CTO Ruling T3 (`#12262` `fetch-depth: 0` debt retirement):** Default `_diff_detect_ok=1; _diff_head_ok=1` in `scripts/test-all-affected.test.sh::build_sandbox` whenever `SANDBOX_DIFF_NAMES` is set (strictly before explicit `0` overrides for rows `h`, `i`, `p3`, `sc7`), drop `oracle-index-check` to `fetch-depth: 1`, remove the `#12274` `Fetch origin/main` step, and empirically verify all 10 rows of `scripts/ci-oracle-lane-suites.txt` in a real `git clone --depth 1` with no `origin/main` ref.
- **CTO Ruling T4 (`#10287` fix + `e2e` `merge_group` fast-path + `ADR-276` amendment):** Fix `#10287` (`fatal: detected dubious ownership` as `uid=0` / `git 2.34.1` inside Playwright container) via container-local `mktemp -d /tmp/e2e-classify.XXXXXX` + `GIT_CONFIG_GLOBAL` (`safe.directory=$(pwd -P)`, `core.quotePath=true`) inside `Classify e2e applicability`, extend base-sourced `e2e` docs-only skip to `merge_group` (`fetch-depth: '0'` on `pull_request || merge_group`, 40-hex commit + `HEAD` + `is-ancestor` + two-dot batch diff, literal `APPLICABLE=true` on `push`/other, `!= 'false'` on all 4 heavy/upload step gates, static `apps/web-platform/e2e/` fs-read disjointness pin), and append a dated `ADR-276` amendment in the same PR.
- **CTO Ruling T5 (scope & concurrent-PR isolation):** Single PR (~11 existing files, 0 new files, `brand_survival_threshold: aggregate pattern`), zero edits to sibling PR `#13920`/`#13763` overlapping files (`scripts/required-check-wallclock-bounds.tsv`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/test-all.sh`) and only a disjoint 1-line hunk in `scripts/test-all-affected.test.sh`.

### Components Invoked
- `soleur:plan`, `soleur:plan-review`, `soleur:deepen-plan`
- Subagents: Repo Research Analyst, Learnings Researcher, CTO Technical Ruling Agent, SpecFlow Analyzer, Scoped Advisor Consult, Sharp Edges Verifier, Architecture Strategist, Code Simplicity Reviewer, CTO DevEx Panel, Deepen Verify-Negative & Precedent-Diff Agent, Deepen Security / Test-Design / Performance Agent

## Operator Constraints

- constraint: Avoid colliding on overlapping files with sibling sessions and skip any claimed issue.
- constraint: On this shared dev host, run targeted suites or pre-push-ratchet-lane.sh rather than contending on a full-gate run if a sibling gate is in flight.
