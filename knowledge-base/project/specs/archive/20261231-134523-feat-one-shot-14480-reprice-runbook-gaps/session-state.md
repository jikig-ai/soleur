# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-31-chore-reprice-runbook-gaps-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14480-reprice-runbook-gaps-20261231T090200Z
- Plan artifact: complete (selector=branch)

run_health_dir: .soleur/runs/feat-one-shot-14480-reprice-runbook-gaps-20261231T090200Z

### Errors
- print-selection did not finish in 110 s at load 38; the missing 9323 edge was confirmed by reading only. Work phase runs it (AC1).

### Decisions
- Six floor prices are written by the generator from a script-built seed, with an ADR-242 amendment (CTO ruling D1).
- Three more floor suites are out of scope (D2).
- TD-7 to TD-10 and TD-5 need no change.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, code-simplicity-reviewer, architecture-strategist

## Operator Constraints

- constraint: NEVER fix a slow test by raising a timeout or bound.
- constraint: Never edit shard tables by hand, use scripts/regenerate-shard-manifest.py. List other open PRs that edit the tables before arming.
- constraint: Technical forks go to the CTO agent. No admin merge. After each merge, comment before and after numbers on 11556.
- constraint: Six proposals wait in .soleur/retrospective-proposals. Do not apply any without my approval.
- constraint: Larger or self-hosted runners need my explicit go-ahead.
- constraint: tenant-integration flakes under overlap, re-run at most once, never raise its timeout.
- constraint: This machine is overloaded, heavy suites run in CI, only light guards here.
- ci-is-the-gate: This machine is overloaded, heavy suites run in CI, only light guards here.

## Review Findings Ledger

Panel at `2e4b62900e` (9 seats, class code, tier none). dedup: 37 raw → 16 unique. P1 0.

| canonical defect | sev | reporting seat(s) | resolution |
|---|---|---|---|
| floor-row recipe: price not tied to the runs it counts; "real check" cannot fail | P2 | code-simplicity-reviewer, security-sentinel, architecture-strategist, structural-enumeration, code-quality-analyst, pattern-recognition-specialist | fixed: the block builds the scratch table itself |
| floor-row recipe: accepts a table already edited in the tree | P2 | code-quality-analyst, structural-enumeration | fixed: refuses unless both files equal `HEAD` |
| floor-row recipe: restore reported although it failed; silent refusal | P2 | structural-enumeration, security-sentinel, architecture-strategist, code-quality-analyst, code-simplicity-reviewer | fixed: dry run first, restore step deleted |
| ADR-242 has no `amended_by` entry; ADR-240 has no pointer; header limit not stated | P2 | pattern-recognition-specialist, architecture-strategist | fixed |
| ADR-242: "cannot re-price a row" not reconciled | P2 | git-history-analyzer | fixed: one sentence; the generator run shows the seed row is copied |
| commit `9fd21341b8`: generator output edited, not verbatim | P2 | architecture-strategist, pattern-recognition-specialist | verbatim output goes in the PR body; the recipe says to paste it |
| dated learning and archived checks corrected in place | P2 | git-history-analyzer | fixed: original text restored, dated correction appended |
| runbook: priced commit not on main | P2 | git-history-analyzer | fixed; membership in PR #14706 confirmed with `gh` |
| "drift gate skips" lacks "per suite" | P3 | security-sentinel, architecture-strategist, code-quality-analyst | fixed |
| step 4 text repeats itself; "untouched" has an exception | P3 | code-simplicity-reviewer, architecture-strategist | fixed |
| exec-bit floor message names no next step | P3 | test-design-reviewer | fixed |
| 9323 test: "full gated set" is the fixture set; `dx` threshold; causes in one row | P3 | test-design-reviewer, code-simplicity-reviewer | fixed |
| TAB row: refused arm accepts any failure | P3 | test-design-reviewer | fixed |
| comments: "as GitHub does", "empty file" | P3 | code-quality-analyst | fixed |
| no row notices a revert of the two `%.4f` sums | P3 | test-design-reviewer | no change: informational values, the seat accepts it |
| ratchet-lane suite not selected when a table is deleted | P3 | structural-enumeration | no change: a price cannot flip it, and an always-on census fails on a missing table |

Class ledger for the recipe (three P2 in one block): property = only named `floor` rows change, each to the median of at
least three timed runs, and a refusal writes nothing. Chosen: structural rewrite (one source for count and price, check
before write). Rejected: a median comparison, a status check on `undo` and a longer `cmp`, each closing one instance.
Residual: a hand edit already committed passes the block; the final diff and review show it. A failed write between the
two files leaves them apart; the runbook gives the restore command.

### Fix round 1

8 of 8 seats over `2e4b62900e..2cc757a47c`: P1 0, P2 0, P3 17 raw, 11 unique.

| finding | seat(s) | resolution |
|---|---|---|
| count and price read the runs with different filters (flat files, 0 ms rows) | security-sentinel, structural-enumeration, architecture-strategist, code-simplicity-reviewer, code-quality-analyst | fixed: the block refuses a price that is not the median of the values it prints |
| tables edited while the block runs | structural-enumeration | fixed: `clean` runs again before the write |
| "nothing later catches a wrong price" too strong | code-simplicity-reviewer, code-quality-analyst | fixed: names the shard-balance watch |
| `rm -f fresh.tsv` redundant | code-simplicity-reviewer | removed |
| plan summary still says the block restores the tables | architecture-strategist, pattern-recognition-specialist | fixed: superseded note |
| "full gated skip set" left in a comment and two rows | pattern-recognition-specialist, test-design-reviewer | fixed |
| exec-bit floor message offers the measured count after a larger loss | test-design-reviewer | fixed |
| learning correction mixes two ways to count windows | git-history-analyzer | fixed |
| PR #14706 holds `345b057ac2` and `3e07d0873e` | git-history-analyzer | confirmed again with `gh pr view 14706 --json commits` |
| use `--drift-report` for count and price | code-simplicity-reviewer | not taken: it accepts `jobs=4` windows, which the pricing path refuses, and drops the per-run values |
| plan still shows the replaced block | code-simplicity-reviewer | no change: the plan is a record and carries the note |

Replayed on the five runs' artifacts (downloaded again): six labels give both committed tables byte for byte; four runs
give the even-count median. Refused with nothing written: hand edit, measured label, no labels, two timed runs, no
runs, flat timing files, 0 ms rows, an edit made while the block ran.
