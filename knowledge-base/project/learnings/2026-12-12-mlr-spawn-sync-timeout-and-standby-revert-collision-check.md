---
title: "Model-launch-review spawnSync timeout audit and standby-revert collision checks"
date: 2026-12-12
category: test-failures
module: plugins/soleur/test/model-launch-review
tags:
  - bun-test
  - timeout-flake
  - ci-contention
  - collision-check
  - standby-revert
issue: 12651
pr: 14026
epic: 11556
---

# Learning: Model-launch-review spawnSync timeout audit and standby-revert collision checks

## Problem

Post-merge `main-health-monitor` run `42969580089` failed `test-bun` when the Fable 5.2 convergence test in `plugins/soleur/test/model-launch-review.test.ts` hit Bun's default 5000ms per-test timeout (`5007.34ms`, 40.6x over its `123.45ms` uncontended local max). Auditing all 33 tests in the file showed 24 sibling `spawnSync` tests sharing the same cliff — notably `EVERY declared pair maps its stale id to its own target` (`509.72ms` uncontended with `P^2 + 6P + 5 = 192` forks at `P = 11`, projecting to `20.7s-30.6s` under 40.6x-60x CI contention).

Additionally, during epic candidate selection before claiming `#12651`, candidate `#13881` looked clear against merged PR `#13763`, until inspecting open PRs surfaced active READY standby revert PR `#13944` (`revert: J-b1 jump-holder flip arm`) overlapping `tests/scripts/test-no-tofu-ssh*.sh` during J-b1's soak window.

## Solution

1. **Per-test numeric timeouts across the full `spawnSync` class (CTO T1/T2):** Declared `const SPAWN_TEST_TIMEOUT_MS = 30_000;` (24 `spawnSync`-invoking tests, including Fable 5.2) and `const ALL_PAIRS_FIX_TIMEOUT_MS = 60_000;` (`EVERY declared pair`, with an explicit `~1s` uncontended upgrade trigger to batch `sed -e` in `audit-models.sh`), passed via Bun's numeric 3rd-argument syntax (`}, SPAWN_TEST_TIMEOUT_MS);`) matching 34/34 inline numeric timeout sites across `plugins/soleur/test/*.ts`. Left all 8 pure in-process tests at Bun's 5s default and `audit-models.sh` untouched.
2. **Standby-revert collision avoidance:** Checked open READY revert PR `#13944`'s file list before touching `#13881`, skipped `#13881` to preserve `#13944`'s clean rollbackability during soak, and picked non-overlapping `ci/main-broken` candidate `#12651`.

## Key Insight

- **Audit the full subprocess-spawning class in one file, not just the test that timed out first:** A `123ms` test timing out at `5007ms` proves a ~40x-60x contention multiplier on shared runners, meaning any sibling `50ms-510ms` `spawnSync` test in the same file is already in the flake zone.
- **Check open standby-revert PRs after a predecessor merges:** A recently merged PR (`#13763`) can still carry an active READY standby revert PR (`#13944`) during its soak window; editing overlapping files turns the standby revert conflicting.

## Session Errors

1. **Installed plugin `review-scan-gate.sh` refused with semgrep rule-id parse error (`..gemini...`)** — Recovery: ran the checked-out repository copy (`./plugins/soleur/skills/review/scripts/review-scan-gate.sh`), which already carried the fix (`SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=1 rules=220 findings=0`). — **Prevention:** Keep the local plugin install synced with `origin/main` so both the installed plugin-root and checked-out repo copies required by `review/SKILL.md` emit `ok` receipts.
2. **Initial `session-state.md` write tripped 7 `markdownlint-cli2` MD022/MD032 blank-line errors** — Recovery: added blank lines around headings and lists and re-ran `markdownlint-cli2` (0 issues) before committing. — **Prevention:** Always insert a blank line after every markdown heading in generated spec/session-state templates and lint before committing.
3. **Called nonexistent `seat-liveness.sh mark --status completed` (`unknown argument --status`)** — Recovery: read the `seat-liveness.sh` header (`init|heartbeat|sweep|decide|cleanup|--self-test`, with `sweep --run-dir <dir> --seat <id> --exited true --exit-code 0 --floor-passed true` for completion) and verified all 8 seats completed cleanly via subagent return receipts. — **Prevention:** Read the subcommand header of `plugins/soleur/scripts/seat-liveness.sh` before invoking subcommands or flags not quoted verbatim in the skill text.
4. **Candidate `#13881` appeared clear against merged `#13763` until checking open standby revert `#13944`** — Recovery: inspected `#13944`'s file list and lifecycle before creating any worktree and pivoted to unclaimed `#12651`. — **Prevention:** When a predecessor PR recently merged, check `gh pr list --state open` for `revert-*` standby PRs touching the same files before claiming an issue.

## Tags

category: test-failures
module: plugins/soleur/test/model-launch-review
