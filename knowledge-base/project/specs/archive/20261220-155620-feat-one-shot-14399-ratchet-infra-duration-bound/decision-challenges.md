---
title: "Decision challenges — ratchet infra duration bound"
date: 2026-12-18
branch: feat-one-shot-14399-ratchet-infra-duration-bound
issue: 14399
---

# Decision Challenges

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Lookup mechanism | technical | Ruled by CTO agent, 2026-12-18: read both readable merged-scratch tables in scripts-then-infra order, give any eligible exact repo-path row global precedence over every label row, resolve duplicate keys by table order, preserve the flat bound when neither table is readable, and leave the existing formula/override/ceiling unchanged - a single ordered awk stream can retain the first eligible label and exit on an exact path from either file; 369500 ms becomes 369 s and derives 554 s, and both input rows were verified on origin/main. Dissent: None. |
| Issue label-fallback premise | technical | Ruled by CTO agent, 2026-12-18: pin the actual group-less shape (no exact scripts-table row and no SUITE_LABEL for the infra path) in its own fixture, separately from explicit cross-table path-over-label precedence - all five lane-equivalent enumeration groups exited 0 and none mapped the infra cloud-init path, while the scripts label mapped only to scripts/followthroughs/inngest-provision-unit-8562.test.sh; the current 300-second result is therefore no matching row, and separate fixtures prevent vacuous coverage. Dissent: none on the current tree; the issue evidence head's historical mechanism is unverified because that head was not read and gh was prohibited. |
| Brand-survival threshold | taste | Default applied: `none` — internal CI tooling with no user data, credential, payment, or production-resource surface; contributor delay is visible and recoverable. |
| Planning coverage | taste | Reviewed-Coverage: sequential-fallback — the planning child hit the OpenCode usage limit; inline assessments are disclosed and no independent domain review is claimed. |

## Plan Review (2026-12-20)

Panel: architecture-strategist (0/2/7), code-simplicity-reviewer (0/2/4), CTO devex seat (0/2/2). Seat guard active: preflight `SEAT_GUARD_ACTIVE reference=origin-main`, canary `canary-reload-5` `CANARY denied`.

| Item | Class | Ruling |
|------|-------|--------|
| R3: heavy duration table | technical | Ruled by CTO agent, 2026-12-20: add `scripts/suite-durations-heavy.tsv` to the table list in last place (scripts, infra, heavy) - its measured `.github/scripts/test/run-all.sh` row (337082 ms) would dispatch bare under a degraded probe at the flat 300 s bound; heavy last leaves ruling 1 intact. |
| R4: table census | technical | Ruled by CTO agent, 2026-12-20: one declared table array plus an Arm 30 parity assertion that the tracked `*suite-durations*.tsv` set equals it, with an empty exclusion list - #14399 was a table the lane did not know about. |
| R5: bound receipt fields | technical | Ruled by CTO agent, 2026-12-20: keep the `RATCHET_LANE bound` line shape; fixtures tell rows apart by distinct values (CTO-2 declined; the only consumers are Arm 30 and ADR-242 prose). |
| R6: fixture set | technical | Ruled by CTO agent, 2026-12-20: accept the duplicate exact-path fixture and the scripts-path vs infra-label fixture; keep the 545 s fixture but rewrite it with the scripts table present without the row. |

Applied mechanical findings (no ruling needed):

| Finding | Disposition |
|---------|-------------|
| P2-1 / PS-1: order untested | Applied: fixtures (d) and (e), mutation rows 3 and 4. |
| P2-2: group-less fixture shape | Applied: fixture (a) carries a stub `test-all.sh` and asserts no `membership-probe=degraded`. |
| PS-2 / P3-4: mutation matrix | Applied: one 7-row matrix; Phase 2 points at it; data-edit and unbacked rows removed; eligibility left to `a3-floor`. |
| P3-1, P3-2, P3-3, P3-6, P3-7, PS-3, PS-4, PS-5, PS-6, CTO-3, CTO-4 | Applied in the plan (a30_suite mkdir, separate fixtures, RED values, metric wording, discoverability, awk text unchanged, a30_table path arg, group-less dependencies, budget note, groups named in ADR). |
| P3-5: heavy rationale | Superseded by R3 (heavy included; ADR states why). |

> **Correction 2026-12-20 (work phase, #14399):** R3's stated reason does not hold. Measured with the lane's own
> `is_suite_file`, `.github/scripts/test/run-all.sh` is not suite-shaped and is never dispatched as a branch member;
> the other two heavy rows are `run_suite` labels of heavy-group suites, which the lane skips as `needs-deps` under a
> whole probe and cannot key by label under a degraded one. R3's decision (include heavy, last) stands on R4's parity
> ground and is unchanged; only its rationale is corrected, in ADR-242's #14399 amendment and the plan.

## Review round — 2026-12-20 (#14399, PR #14407)

- Ruled by CTO agent, 2026-12-20: A=(a) — accept the one-member overshoot past `LANE_BUDGET` (worst case `LANE_BUDGET + COND_TIMEOUT`) and record it in ADR-242's #14399 amendment; clamping a bound to the remaining budget would bring back the false timeouts this change removes.
- Ruled by CTO agent, 2026-12-20: B=(b) — add the live-data invariant "no key appears in more than one tracked suite-durations table" to the lane suite's parity arm, so `branch_bound` and `scripts/workflow-consumer-suites.sh` agree by construction; no change to `workflow-consumer-suites.sh` and no follow-up for aligning its order.
