---
title: "Stage-0 Spike S9 Phase B: Uncontended Caveat-Schema Regression, Micro-Denominator I/O Ratios, and CTO Ruling T6"
date: 2026-12-30
category: test-failures
tags:
  - gvisor
  - runsc
  - luks
  - warm-pool
  - zod-schema
  - benchmarking
  - quarantine
issue: 9864
epic: 9842
---

# Stage-0 Spike S9 Phase B: Uncontended Caveat-Schema Regression, Micro-Denominator I/O Ratios, and CTO Ruling T6

## Context

Phase B of Stage-0 Spike S9 (`#9864`, Epic `#9842`, `ADR-355`) executed the `$0.00` uncontended live `run-s9-live.ts` verification on real dm-crypt `ext4` (`/data/tmp/s9-bench-ext4`) at `loadavg 3.94 -> 3.97` (`< 8.0` on 16 cores) while Hetzner `cpx32` spend approval `#14941` remained unapproved.

## Problem & Root Causes

1. **Unverified post-review string edit broke live `run-s9-live.ts` schema validation (`S9_FATAL: too_big`):** During PR `#14991`'s post-capture review hardening (when shared-host loadavg spiked to `134.16` and prevented a full live rerun), an inline `hostParityDisclosure.caveats[0]` string in `apps/web-platform/test/s9-warm-pool-luks-spike/attach-candidates-bench.ts` was expanded to `251` characters, exceeding `S9_EVALUATION_INPUT_SCHEMA`'s `.max(240)` constraint. Because `s9-evaluator.test.ts` constructed its own inline caveats instead of importing the production default, all `27/27` offline unit tests passed while the live runner crashed post-benchmark.
2. **Micro-denominator relative ratios conflate gVisor `systrap` startup + syscall floor with steady-state degradation:** On uncontended NVMe dm-crypt `ext4`, native `bun 1.5.0` offline install + `bun test` completed in `23.55 ms` p95 (`21.88 ms` p50). Inside rootless `runsc` `systrap --directfs=true`, execution took `221.38 ms` p95 (`45.2x` under the `10,000 ms` ceiling, `9.0x` under CTO `T5`'s `2,000 ms` bar, `0` `SIGABRT`/`ENOSYS`), yet `ratioVsNativeP95 = 9.40x` (`8.02x` p50) breached the `<= 5.0x` relative ratio ceiling because `+197.83 ms` of unsplit `systrap` startup + syscall overhead divided by `23.55 ms` exceeds `5.0x` mathematically.

## Solution

1. **Extracted, tested, and wired `buildDefaultHostParityDisclosure()`:** Exported `S9_DEFAULT_HOST_PARITY_CAVEATS` (4 concise caveats `<= 193/240` chars preserving every disclosure) and `buildDefaultHostParityDisclosure()` in `apps/web-platform/test/s9-warm-pool-luks-spike/attach-candidates-bench.ts`, wired it into `runS9LiveBenchmarks()` and `s9-evaluator.test.ts`'s `makeCleanInput()` (exercising real `evaluateS9Results` + `serializeS9Report` CLO C2 redaction offline), and added negative boundary controls (`>240` caveat, `>200` Candidate 1 disqualifier, host-path `S9RedactionError`) plus a comment-stripped source-wiring pin in `runsc-pin-and-bench.test.ts` (`4/4` files, `28/28` tests PASS).
2. **Discharged `#9864` via append-only CTO Ruling `T6` without mutating `S9_THRESHOLDS`:** Recorded verbatim Phase-B capture `s9-local-ext4-uncontended` (`SHA-256 e7601a39f4d5cf5c19016d2821ab6fda5ccdf621b17c4a33a2248f71ff0a7109`, `loadavg 3.94 -> 3.97`, `5/7` raw evaluator output) alongside binding CTO Ruling `T6` in `knowledge-base/project/s9-warm-pool-luks-attach-results.md` and `ADR-355`: Stage-1 primary = Candidate 3 cold-claim direct LUKS bind (`173.30 ms` ready / `180.18 ms` first-token p95); Stage-3 multi-host hydration = Candidate 4 `git-data` one-time host hydration onto LUKS + cold-claim; `requires_cpx32_verification = true` retained for target `cpx32` verification of `gitWorkingTreeCycle` (`5.61x` tight margin) and multi-second `bun 1.5.0` scaling under `N=4` concurrency before `ADR-355` exits `status: proposed`.

## Session Errors

1. **Pre-existing 251-char `caveats[0]` crashed first live capture (`S9_FATAL: too_big`):** PR `#14991`'s post-capture edit lengthened an inline caveat past `S9_EVALUATION_INPUT_SCHEMA`'s `240`-char cap with no offline test exercising the live default.
   **Prevention:** Export default report-metadata builders (such as `buildDefaultHostParityDisclosure()`), consume them directly in evaluator redaction/schema unit suites instead of duplicating inline test fixtures, and pin the live call site with a comment-stripped wiring assertion.
2. **Plan prose tripped `lint-cve-safe-status.py` (4 findings):** Quoting a literal advisory ID beside banned status words inside the plan's own warning section caused `lint-cve-safe-status.py` to flag the plan file.
   **Prevention:** When documenting `lint-cve-safe-status.py` traps in plans or reviews, refer to "the S6 advisory id" rather than repeating the literal advisory ID beside status-claim words, and run `python3 -I scripts/lint-cve-safe-status.py` during plan verification.
3. **Wrong error-class import & partial `serializeS9Report` input in first review-fix attempt (`S9ReportRedactionError` vs `S9RedactionError`) + stray untracked file `24` after killing background task:** Cancelling the chained command after observing the Vitest failure left an untracked `24` file in the worktree root.
   **Prevention:** Always grep exported symbol names before writing test imports, put `set -euo pipefail` at the top of multi-step validation-plus-commit shell calls so a test failure halts before downstream commands, and check `git status --short` before final ship.

## Key Takeaways

- Never inline schema-constrained metadata arrays inside live-only runner code paths; share the builder between the live runner and the offline schema + CLO C2 redaction suite.
- For gVisor `systrap` I/O gates on Stage-1/Stage-2 benchmarks, pair realistic multi-second workloads with absolute latency budgets rather than gating on relative ratios over sub-50 ms native NVMe micro-fixtures, and keep `requires_cpx32_verification = true` whenever a local ratio sits within `< 20%` of its ceiling.
