# Follow-up issue body (R1b) — NOT FILED

Title: `chore(lanes): audit grep-false-positive lock:test-all tokens on workflow-consumer suites`

Suggested labels: `type/chore`, `domain/engineering`, `deferred-scope-out`. Milestone: as for #14136.

---

## What

Give the suites below a reasoned `lane_declare` entry in `scripts/lib/test-suite-lanes.sh` when their
`lock:test-all` token turns out to be a grep false positive. The classifier derives `lock:test-all` when a suite's
file contains the string `test-all.sh` anywhere, including comments and fixture text. It then runs these suites on
the workflow-consumers pool's one chain worker, and #14136's cost admission prices them against that chain.

| Suite | Why the token looks false | CI ms (`scripts/suite-durations.tsv`) |
|---|---|---|
| `scripts/ci-push-dedupe.test.sh` | `test-all.sh` appears only in fixture YAML text (`run: bash scripts/test-all.sh bun`, about lines 1257-1274). The suite never invokes the runner. | 166546 (`scripts/ci-push-dedupe`) |
| `plugins/soleur/test/main-health-monitor-workflow.test.sh` | Reads `scripts/test-all.sh` as a file (`RUNNER_SH="$REPO_ROOT/scripts/test-all.sh"`, line 47) and says it never invokes it (comment at line 1074). | 7773 |
| `scripts/workflow-consumer-suites.test.sh` | Mentions `test-all.sh` in its stub runner and comments; its fixtures use a stub `scripts/test-all.sh` in synthesized repos, never the live runner. Its live rows L2 and L4 run the selector's `--enumerate-commands` probe on the live checkout. Whether that justifies the lock is part of the audit. | `estimate` row (DP1 of #14136) |

## Why

On a `ci.yml` edit, 9 of the 12 name-matched suites derive `lock:test-all`. That adds about 312 s of CI time to the
chain. #14136's admission keeps the member inside its 900 s bound by printing those suites as
`dropped suite=<f> workflow=<w> reason=cost` (CI still runs them). Each false token removed returns local coverage
before ready.

## Why it was deferred from #14136

An override in the lanes library also changes test-all's own ADR-242 parallel pool (CTO ruling R1). Each entry needs
its own evidence that the suite does not drive a nested runner, beyond what one PR's scope allows. Rulings:
`knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/decision-challenges.md` (R1, R1b, DP2).

## Acceptance

- Each suite above gets either a `lane_declare "<label>" "" "<reason citing the evidence>"` entry (or a narrower
  token set), or a written reason why the lock is real.
- `bash scripts/lib/test-suite-lanes.test.sh` is green.
- `bash scripts/workflow-consumer-suites.sh --census-check` exits 0, and its `census-wall` line is recorded.
- The L4 replay (selection only, cap 12, default width) is re-run and its `reason=cost` lines are recorded.

## Re-evaluation trigger

When `census-wall` or R1's `reason=cost` drops become the binding constraint on the workflow-consumers member. If
#14136's Phase 4 L4 replay cost-drops `main-health-monitor-workflow.test.sh`, that output is posted here as the
trigger (DP2).

Ref #14136
