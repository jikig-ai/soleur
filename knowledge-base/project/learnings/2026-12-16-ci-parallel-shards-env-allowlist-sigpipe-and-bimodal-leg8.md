---
title: Global GIT_* exports trip strict bootstrap allowlists, awk {exit} races SIGPIPE=SIG_IGN under CI parallel load, and a single monolithic suite masks 11/12 shard speedups
date: 2026-12-16
category: workflow-issues
module: scripts/test-all.sh, scripts/lib/test-suite-lanes.sh, plugins/soleur/skills/compound/test/route-budget-fit.test.sh
tags: [ci, parallel-scheduler, test-all, sigpipe, git-env, bimodal-vm, sharding, epic-11556]
pr: 14206
issues: [14131, 14159, 14252, 11556, 13330]
---

# Learning: global `GIT_*` exports trip bootstrap allowlists, `awk {exit}` races `SIGPIPE=SIG_IGN` under parallel load, and one monolithic suite masks 11/12 shard speedups

## Problem

While executing `#14131` (Epic `#11556` Lever A — unblocking opt-in CI parallel execution in `scripts/test-all.sh` and running a controlled 3-arm × 5-run real-CI A/B on `ubuntu-24.04`), four non-obvious failure and measurement traps surfaced during real-CI execution:

1. **Global `export GIT_OPTIONAL_LOCKS=0` broke archived operator-bootstrap scripts:** Plan-time analysis added `export GIT_OPTIONAL_LOCKS=0` when parallel mode engaged to prevent `.git/index.lock` contention. In pre-flight smoke1 (`49515382807`), `plugins/soleur/test/operator-agent-runnable.test.sh` failed exit 64 (`SOLEUR_P5_ENV_REFUSED name=GIT_OPTIONAL_LOCKS`) because archived `bootstrap.sh` enforces a strict 5-variable `GIT_*` allowlist.
2. **Literal real-script paths in unit tests trigger 1-hop `test-affected-kb-consumers` violations:** Writing literal `scripts/lint-cve-safe-status.py` in `scripts/lib/test-suite-lanes.test.sh` Section 7 caused `scripts/test-affected-kb-consumers` (Leg 12/12) to hop into that script's `knowledge-base/` reads and fail `argv-code`.
3. **`perl -0pe ... | awk '... {exit}'` fails intermittently under GitHub Actions `SIGPIPE=SIG_IGN` + `set -o pipefail`:** In `plugins/soleur/skills/compound/test/route-budget-fit.test.sh` (`region()`), early `awk {exit}` closed the pipe while `perl` was still flushing stdout; under concurrent CI scheduling (`49539970217`), `perl` received `EPIPE` instead of silent `SIGPIPE` and exited `1`.
4. **A single un-split monolithic suite + bimodal GitHub runner VMs masked `-11.5%` to `-43.0%` speedups across 11/12 shards:** Under `W=2` (`SOLEUR_TEST_JOBS=2`), `0/60` shard legs failed and 11/12 shards sped up `-11.5%` to `-43.0%` p50 (`-23.0%` to `-43.0%` on 9/12), yet overall slowest-leg p50 dropped only `-10.7%` and light `--drift-report` landed at `1.3017 > 1.30`. Leg 8/12 hosts monolithic `scripts/test-all-affected-c` (`#14159`), where `W=1` drew 2/5 slow VMs (fast-mode median `1,152 s`) and `W=2` drew 3/5 slow VMs (slow-mode median `1,618 s`) even though per-mode means were within 1% and Leg 8/12 p90 improved `-12.4%`.

## Solution

1. **Removed global `export GIT_OPTIONAL_LOCKS=0`** (`50ec2b92c9`) and inverted A12e in `scripts/test-all-parallel-scheduler.test.sh` to assert `GIT_OPTIONAL_LOCKS=absent`. Zero `.git/index.lock` errors occurred across all 180 kept A/B legs (276 subsequent legs total). Any future untagged live-repo `git` flake should be isolated per-suite via `repo:index` in `scripts/lib/test-suite-lanes.sh`.
2. **Used synthetic paths + existing census map** (`50ec2b92c9`): replaced literal `scripts/lint-cve-safe-status.py` in `test-suite-lanes.test.sh` Section 7 with `scripts/synthetic-py-target.py`, real readable `mktemp` files for fail-closed `bad_case` checks (`6637e6d9f6`), and Section 1's `tok_of[scripts/lint-cve-safe-status-live]` map.
3. **Drained stdin to EOF in `awk`** (`e3ae880e1d`): rewrote `route-budget-fit.test.sh` `region()` from `$0 ~ ENVIRON["E_RE"] {exit} $0 ~ ENVIRON["S_RE"] {f=1} f` to `!d && $0 ~ ENVIRON["E_RE"] {d=1} !d && $0 ~ ENVIRON["S_RE"] {f=1} f && !d`, preserving exact exclusive-end semantics across all anchor orderings while draining `perl` cleanly under `trap '' PIPE`.
4. **Honored CTO T1 NO-ROLLOUT mechanically and sequenced rollout behind `#14159`:** Left `.github/workflows/ci.yml` serial, recorded the full 24-run/12-shard evidence in `ab-measurements.md`, amended `ADR-238`, updated `ci-test-scripts-sharding.md` and `local-gate-parallel-mode.md`, and filed `#14252` (noting the post-rollout ADR-240 provenance split for `+18.2%` `W=2` `BOUND_PERFECT` inflation and the G2f verbatim `run:` pin).

## Key Insight

- **Never export `GIT_*` globally from a test runner** — downstream security/bootstrap scripts legitimately enforce strict `GIT_*` allowlists.
- **Under `set -o pipefail` + `SIGPIPE=SIG_IGN` (GitHub Actions default), every `producer | consumer {exit}` pipe is a latent parallel-load flake** — drain stdin to EOF with a state flag instead of exiting early.
- **When `N=5` bimodal runner variance swings a single monolithic shard's median**, inspect both per-mode means and per-shard p50/p90 before attributing the jump to CPU contention; split the monolithic bottleneck (`#14159`) before turning on intra-shard parallelism (`#14252`).
- **Whenever a mid-implementation commit reverses a planned mechanism (like `GIT_OPTIONAL_LOCKS=0`), grep all spec/plan/test-comment/runbook carriers immediately** so stale prose never reaches review.

## Session Errors

1. **Global `export GIT_OPTIONAL_LOCKS=0` broke `operator-agent-runnable.test.sh` in smoke1 (`49515382807`, exit 64 `SOLEUR_P5_ENV_REFUSED`)** — Recovery: removed global export and pinned `GIT_OPTIONAL_LOCKS=absent` in A12e (`50ec2b92c9`). — **Prevention:** Before exporting any `GIT_*` variable from `scripts/test-all.sh`, grep for `GIT_` allowlists across `scripts/` and `plugins/` (especially operator-bootstrap guards) and test `operator-agent-runnable.test.sh` under the exported var.
2. **Literal `scripts/lint-cve-safe-status.py` in `test-suite-lanes.test.sh` Section 7 tripped `scripts/test-affected-kb-consumers` in smoke1 (`49515382807`)** — Recovery: replaced with `scripts/synthetic-py-target.py` + Section 1 `tok_of` map (`50ec2b92c9`). — **Prevention:** Use synthetic paths in unit tests for path parsers rather than naming real repo scripts that read `knowledge-base/`, and run `scripts/pre-push-ratchet-lane.sh` (which runs `test-affected-kb-consumers` conditionally) before pushing.
3. **`route-budget-fit.test.sh` `region()` `awk {exit}` flaked `rc=1` under `SIGPIPE=SIG_IGN` in `r1_pre_fix w4` (`49539970217`)** — Recovery: changed `awk` to drain stdin to EOF with `!d` flag (`e3ae880e1d`). — **Prevention:** Under `set -euo pipefail`, avoid early-exit pipe consumers (`awk {exit}`, `head`, `sed q`) downstream of multi-KB producers; verify shell test helpers under `trap '' PIPE`.
4. **Five wall-clock/pool-sensitive suites flaked under concurrent CI execution (`49515382807`, `49551880375`, `49583068436`)** — Recovery: tagged `review-seat-guard-hook`, `apply-delivery-gap-follower`, `test-all-parallel-scheduler`, `test-all-parallel-benchmark`, and `keyward-enroll-readback` as `*` in `scripts/lib/test-suite-lanes.sh` (`50ec2b92c9`, `4efd5f2394`, `f4bc08f31d`). — **Prevention:** Run a pre-flight `W=4` smoke before multi-round parallel CI benchmarks and check `workflow-consumer-suites.sh --census-check` after every lane override.
5. **Reversing `GIT_OPTIONAL_LOCKS=0` and unblocking CI parallel left stale prose/comments in `test-all-parallel-scheduler.test.sh:1457`, `plan.md`, `session-state.md`, and `local-gate-parallel-mode.md` (caught by 9-seat review panel)** — Recovery: updated all four files in `6637e6d9f6`. — **Prevention:** After reversing any planned design detail mid-work, run a targeted `git grep` for the reversed identifier/contract across `scripts/` and `knowledge-base/engineering/operations/runbooks/` before launching review.
6. **`tests/scripts/scratch-residue` flaked in `r2 w2` (`49610045238`, pre-existing `#13330` `wait_for: No record of process`)** — Recovery: verified exact match against `#13330`, logged transparently as `discarded_preexisting_13330`, and retried once (`49616454033` 12/12 GREEN). — **Prevention:** Pre-check open CI flake issues before attributing a single-leg failure during multi-run benchmarks; cap retries and log every discarded run in the ledger.
7. **`edit_file` target mismatch on `ci-test-scripts-sharding.md` during review-fix pass** — Recovery: read lines `875–925` verbatim and re-applied the edit cleanly. — **Prevention:** Always read exact target lines immediately before editing files modified earlier in the same session.

## Tags
category: workflow-issues
module: scripts/test-all.sh, scripts/lib/test-suite-lanes.sh, plugins/soleur/skills/compound/test/route-budget-fit.test.sh
