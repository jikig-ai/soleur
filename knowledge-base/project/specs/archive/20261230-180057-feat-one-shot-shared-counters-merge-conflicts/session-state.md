# Session State

run_health_dir: .soleur/runs/feat-one-shot-shared-counters-merge-conflicts-20261230T094547Z

## Plan phase (2026-12-30)

- Plan: `knowledge-base/project/plans/archive/20261230-180057-2026-12-30-fix-shared-counters-merge-conflicts-plan.md`; tasks and decision rows beside this file.
- plan, plan-review and deepen-plan done; halt gates pass. Next: `soleur:work`, starting with task 0.1 (merge main, recompute the three totals).
- Reduced on purpose: no full deepen-plan agent fan-out, no registry search, repo research done inline.

## Operator Constraints

- constraint: Rely on CI, not local test suites.
- constraint: Do not touch the uncommitted files in the primary checkout, work in a worktree from fresh origin/main.
- constraint: Parts 1 and 2 only, part 3 is dropped. The check is that the merged table passes its own checks, not that it equals a regenerated one.
- constraint: Implement in its own PR, which may also carry the three small points on issue 14976.
- ci-is-the-gate: Rely on CI, not local test suites

## Plan gate (2026-12-30)

- cto_spawns=2 (both inside the planning subagent). Collision re-probe: only 14957, 14899, 14883, 7390 share table files; none has the same scope.

## Review Phase (2026-12-30)

- Panel on ebce78ec8e: 12 of 12 seats returned, no P1. Tier none (plan). Scan receipt: `ok engine=mixed files=22 findings=581 scanned=20 unscannable=0`, all ShellCheck; rows in the scan list are unique (SEC-5, note only).

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| SIMP-1, CQ-1, TD-2, SE-2, SE-3, SEC-3, AN-3, TD-3, PR-4, SIMP-2 | P2 bearer-verdict-hides-mismatches | simplicity, quality, test-design, enumeration, security, agent-native, patterns | review commit 1: one collected verdict, missing section named, controls |
| SEC-1 | P2 bearer-old-fragment-with-count | security | review commit 1: residual named, merge rule beside section_rows |
| AN-1, ARCH-1 | P2 runbook-conflict-recipe-stale | agent-native, architecture | review commit 1: paragraph replaced |
| SE-1, TD-1 | P2 shard-tables-list-can-shrink | enumeration, test-design | review commit 1: list compared with the tracked tables |
| H1 | P2 history-chains-deleted | git-history | review commit 1: pointer to the commit that holds them; the plan decided the removal |
| TS-1 | P2 probe-history-sentence-untrue | typescript | review commit 1: sentence corrected |
| CQ-2, PR-6, AN-4, AN-5, ARCH-4, TD-5, SE-4, SEC-4, TS-2, TS-4, SIMP-3 | P3 probe-list-message-and-marker | quality, patterns, agent-native, architecture, test-design, enumeration, security, typescript, simplicity | review commit 1 |
| CQ-3, AN-6, ARCH-3 | P3 floor-difference-wording | quality, agent-native, architecture | review commit 1 |
| CQ-4, SIMP-5, SIMP-4 | P3 generator-docstrings-and-copy | quality, simplicity | review commit 1 |
| CQ-5, PR-1, SE-5, PR-2, ARCH-6, PR-3, AN-7 | P3 documents-that-still-say-count | quality, patterns, enumeration, architecture, agent-native | review commit 1 |
| AN-2, ARCH-5, SEC-2, SIMP-6, H2 | P3 producer-pin-message-and-residuals | agent-native, architecture, security, simplicity, git-history | review commit 1 (H2 was already named) |
| CQ-6, SIMP-7, TD-4 | P3 queue-script-wording | quality, simplicity, test-design | review commit 1 |
| SAST-1 | P3 printf-without-argument (pre-existing) | semgrep-sast | review commit 1 |
| TS-3, PR-5, ARCH-2 | P3 optional: key of `<feature>/plan.md`, rename of pj_check_triples, sort of DELEGATED_MANIFEST | typescript, patterns, architecture | none: the seats marked them optional; no declaring plan has that name today, the function name is pinned by the wiring checks, and the manifest is outside the three counters of ruling 1 |

dedup: 53 raw → 14 unique

- Structural cause: the PR split one exact total into several pinned lists, and the text and messages around each total still described one number. The fixes cover every place found by a search for the old names, not only the reported ones.

### Fix round 1 (2026-12-30, range ebce78ec8e..ca1f42c29a, 12 of 12 seats)

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| CQF-1 | P1 awk-order-leading-comma (mawk and BusyBox create the element before testing it; a local gawk run is green) | quality | round-1 fix |
| lead | P2 kb-consumer-baseline-row (PJ_MULTI names a suite whose script names a runbook) | lead's ratchet run | round-1 fix |
| SE-6, SEC-7, AF-3, FIX1-2, CQF-3 | P3 missing-section-message-cause | enumeration, security, agent-native, simplicity, quality | round-1 fix |
| F1-1, F1-2 | P3 controls-one-direction | test-design | round-1 fix |
| AF-1, CQF-2, SE-9 | P3 table-list-check-message | agent-native, quality, enumeration | round-1 fix |
| SE-7, SE-8 | P3 bearer-other-suffix-and-subshell-row | enumeration | round-1 fix (SE-8 named as not covered) |
| SEC-6 | P3 variable-named-verb-message | security | round-1 fix |
| AF-2, FIX1-3 | P3 conflict-recipe-duplicates | agent-native, simplicity | round-1 fix |
| ARCH-7, PR-7 | P3 ADR-reasons | architecture, patterns | round-1 fix |
| CQF-4 | P3 queue-script-pointer | quality | round-1 fix |
| F1-3 | P3 heavy-table-band | test-design | round-1 fix |
| FIX1-4, FIX1-5, F1 | P3 small wording | simplicity, git-history | round-1 fix |
| FIX1-1 | P3 optional shorter form of sections_missing | simplicity | none: the seat says leaving it does no harm, and it was not run |

dedup: 23 raw → 13 unique

After round 1, on the merge of main `12ac4b8354` (#14957, no conflict): lead finding, P2 infra-regeneration-mid-merge. The merge-pr steps regenerate before the merge commit; the infra runner lists the suites of `HEAD`, so 15 rows of main would be dropped. Fixed in step 2 of section 3.2b.

### Verification pass (2026-12-30, head 29f3be308f, 1 of 1 seat)

No P1 or P2, five P3 wording points. Correction to the round 1 table: of FIX1-5 only the docstring was fixed, the ADR-240 bullet "A merge driver that recomputes the line" stays. The other four points are in a comment on open issue #13533, which plans the automatic resolver for the same tables.
