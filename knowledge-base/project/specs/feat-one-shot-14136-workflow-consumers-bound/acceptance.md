# Acceptance evidence — feat-one-shot-14136-workflow-consumers-bound

Plan: `knowledge-base/project/plans/2026-12-14-chore-workflow-consumers-member-fits-default-bound-plan.md`
(Phase 0 baseline, Phase 4 measurement).

## Baseline

Recorded after the latest `origin/main` merge into the branch. Re-record after every later merge (#13966 learning).

| Date | origin/main | Command | Line |
|---|---|---|---|
| 2026-12-14 | `1544eb3e92` (already an ancestor of the branch; nothing to merge) | `bash scripts/workflow-consumer-suites.sh --census-check` (rc 0) | `WORKFLOW_CONSUMERS census-budget total_ms=448456 limit_ms=450000 rows=51 unmeasured=0` |

### Serial goldens (Phase 0.2)

The S32, S32r and S43 goldens in `scripts/workflow-consumer-suites.test.sh` were captured by running
`git show origin/main:scripts/workflow-consumer-suites.sh` (byte-identical to the branch head before the change) on
the rows' own fixtures with `--run` and no `--jobs`. The instrument check ran each capture twice; both runs were
byte-identical for all three goldens.

## Phase 4 runs

TBD (Phase 4). The A1-A3 table (member receipt, terminal lane verdict, `meta.txt`, member-window load, chain and
overall slowdown, `dropped ... reason=cost` lines) and the L4 replay are recorded here when Phase 4 runs.
