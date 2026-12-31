---
title: "fix: stop shared counters from making unrelated PRs conflict"
date: 2026-12-30
type: fix
slug: fix-shared-counters-merge-conflicts
branch: feat-one-shot-shared-counters-merge-conflicts
lane: cross-domain
issue: 14976
closes: 14976
priority: p3-low
domain: engineering
brand_survival_threshold: none
---

# fix: stop shared counters from making unrelated PRs conflict

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed); there is no spec.md on this branch.

## Enhancement Summary

**Deepened on:** 2026-12-30. **Agents:** CTO (twice), learnings search, simplicity reviewer, architecture reviewer, one advisor consult. All deepen-plan halt gates were checked. The full agent fan-out was not run, because the brief limits it for this small change.

What the reviews changed:

1. The red proof for the #14976 row was wrong: an empty answer never reaches the guard line. Corrected with a measured one.
2. The existing merge fixture is extended instead of doubled, with two writes per branch; one write would have hidden the fault.
3. The generator no longer needs code to drop an old header line; the lint is enough.
4. The new forms must add up to the old literals before those are deleted, and again on the merged tree.
5. Four more files name the old pins or select the lint and were added to the list.

## Overview

Two pull requests that have nothing in common still conflict when both must edit the same line that holds a computed value: a header field in a shard table, or the exact total in a test. This plan removes those lines and keeps the protection they gave.

1. The six shard tables lose their `# default-weight-ms=` header. The generator already recomputes that value from the rows on every run, so only the copy goes.
2. Three exact totals become one count per section, next to the section: the bearer sweep, the producer-join pin, and the declared-probes baseline.
3. The three small points of #14976 are carried along and close it.

Source: retrospective proposal 05 (operator approved parts 1 and 2 on 2026-12-29; part 3 dropped). Technical forks were ruled by the CTO agent on 2026-12-30, see `knowledge-base/project/specs/archive/20261230-180057-feat-one-shot-shared-counters-merge-conflicts/decision-challenges.md`.

## Research Insights

**Premise Validation.** #14976 is open, no PR names it. ADR-235 rules out a merge driver (GitHub does not run it); this plan uses none. `proposal-queue.sh` exists at `plugins/soleur/skills/session-retrospective-compound/scripts/` (not in `plugins/soleur/scripts/`). Three premises needed correction:

| Claim | Measured | Consequence |
|---|---|---|
| The header must be computed when the table is read, in every reader | No reader uses the value. `scripts/regenerate-shard-manifest.py` takes the median of the `measured` rows on every run and only writes the header | Part 1 is a removal plus a lint that refuses the line. No new reader code |
| The header is the main cause of table conflicts | Since 2026-12-05 (when `--incremental` began to keep `generated-at`), simulated pairs of landed PRs from one base: durations 12 of 346 conflict, 2 on the header; legs 16 of 338, 3 on the header. The rest are rows inserted at the same place | Part 1 removes every header conflict and leaves about 3 to 4 percent of pairs with adjacent rows. That rest is inherent to git and accepted |
| Open PRs 14899, 14883, 14957 and 7390 each see one last header conflict | None of the four edits the header line. Merge results are the same with and without this change (table under Open PRs) | No PR gets a new table conflict from part 1 |

**Which header lines follow from the rows.** Only `default-weight-ms`.

| Line | Moves when one suite is added? | Decision |
|---|---|---|
| `default-weight-ms` | Yes, when the set of measured rows changed since the last refresh | Remove, all six tables |
| `n`, `group` | No: `ci.yml` leg count, and a constant. Runners read `n` | Keep |
| `generated-from-run(s)` | Changes once to the literal `incremental` after a full regeneration, to the same text on every branch, so git merges it | Keep |
| `generated-at` | No, `--incremental` keeps it byte for byte | Keep |
| `growth-acked` | No, only a re-price with `--allow-growth`. It records an approval | Keep |

Tables in the class: `scripts/suite-durations.tsv`, `scripts/suite-durations-heavy.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/suite-shard-legs-heavy.tsv`, `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv` (one generator writes all six). `scripts/ci-oracle-lane-legs.tsv` is not in the class: hand-packed, no computed header field, no commit since 2026-11-29.

**How a suite is added today.** `python3 scripts/regenerate-shard-manifest.py --incremental --write` inserts one row per table in label order. Labels spread over about 900 rows, so two PRs meet only when their labels are neighbours.

**Exact totals: commit churn on the pin line since 2026-10-01** (`git log -G` on the pin; "near" means less than 24 h after the previous rewrite):

| File, pin | Kind | Rewrites | Near | Decision |
|---|---|---|---|---|
| `.claude/hooks/grep-q-pipe-guard.test.sh`, `PJ_TRIPLES` | exact | 116 | 86 | Convert |
| `plugins/soleur/test/preflight-discoverability-test.test.ts`, `BASELINE_DECLARED_PROBES` | exact | 94 | 66 | Convert |
| `tests/scripts/test-argv-bearer-sweep.sh`, `EXPECTED_TESTS` | exact | 27 | 11 | Convert (the operator's named example) |
| `tests/scripts/test-infra-privileged-tier-census.sh`, `MUTANT_FLOOR` | exact | 29 | 10 | Leave: stacked PRs of one programme, not unrelated PRs |
| same file, `FLOOR` | lower bound | 28 | 9 | Leave |
| `plugins/soleur/test/terraform-target-parity.test.ts`, `TEST_FLOOR` | lower bound | 41 | 16 | Leave: a PR that adds a test need not edit it |
| `scripts/jump-flip-preflight.test.sh`, `MIN_CASES` | lower bound | 13 | 10 | Leave: one programme |
| `scripts/guard-vacuity-floor.test.sh`, `PROMOTED_FILES` | shared list | 101 | 77 | Leave to open issue #13875, which already specifies the fix |
| every other pin | mixed | at most 23 | 5 for the one above 20 (`_MIN_ALWAYS_ON_DECLARED` in `scripts/test-all.sh`, a lower bound); not needed below 20 | Leave |

**Selection rule** (CTO ruling): convert an exact total with at least 20 rewrites since 2026-10-01, at least 10 of them within 24 h of the previous one, that is not mainly the work of one programme; plus the operator's named example. Most of the example's October rewrites belong to one programme (#9757), so it qualifies by name, not by the numbers.

**Institutional learnings applied**

- `2026-12-04-taking-mains-copy-of-a-generated-table-dropped-this-branchs-rows.md`: `--incremental` copies kept rows from the table it reads. The resolution steps in `merge-pr/SKILL.md` §3.2b stay as they are.
- `2026-11-15-byte-identical-row-is-not-a-clean-hunk-and-push-runs-carry-no-timings.md`: prove a clean merge with a merge run, never by comparing values.
- `2026-12-10-a-conflicted-count-pin-is-recomputed-on-the-merged-tree-not-summed.md`: recompute the pins on the merged tree.
- `2026-11-07-a-pin-whose-harness-runs-only-arg-two-passes-vacuously.md`: delete what a new pin protects and see it turn red.
- `best-practices/2026-07-06-migrating-literal-pinned-sync-gate-to-var-referencing-iac-loses-the-number-pin.md`: a derived bound can lose the number. Every count here stays a literal.

**Property List**

- P1. Two PRs that each add one suite merge without a conflict in any header line, and the merged tables pass their own checks.
- P2. Two PRs that change different sections of a converted test merge without a conflict on a count.
- P3. Removing one row, or a whole section, still turns the test red.
- P4. The default weight is still available to whoever judges a `floor` row.

**Cut List**

- A `--default-weight` print flag on the generator (P4): the definition "median ms of the `measured` rows" in the agent text covers it.
- Changing how adjacent-row conflicts are resolved (P1): `merge-pr/SKILL.md` §3.2b and `merge-queue-dequeue.md` already cover it.
- Converting the other pins (P2): the selection rule leaves them.
- A new generator version string (P1): it would rewrite one more header line in six tables.

Not run, on purpose: the functional-overlap search in community registries (the subject is this repo's own CI data) and a separate repo-research agent (done inline). Stack: Python, bash, one TypeScript test; no framework skill applies.

## Research Reconciliation: Spec vs. Codebase

See the three-row table under Premise Validation. One more, from issue #14976: it asks for a test of the guard `[[ -n "$state" ]] || whole parse` in `queue-ahead-conflicts.sh`. **An empty answer does not reach that line.** The loop reads a here-string, which supplies one line even for an empty value, and the shape check inside the loop rejects an empty state first. Measured with a stub `gh` that prints nothing: `reason=parse` with the line and without it. The line matters only when bash cannot create the here-string (up to bash 5.0 it needs a temporary file): the loop then never runs, and without the line the reason would be a false `not-open`. The CTO forced that case on scratch copies. So the line stays and gets a comment that says this. The new row pins the answer for an empty reply, through the check in the loop; its red proof is a scratch copy that skips an empty first line and has no line after the loop. (Corrected during work: relaxing only the shape check and `is_oid "$head"` leaves the row green, because the checks of the queue fields refuse the empty line too; so does the line after the loop.) The PR body says that the row does not cover the line after the loop.

## Proposed Solution

### Part 1: shard tables

`scripts/regenerate-shard-manifest.py`

- `render()` and `render_durations()` stop writing `# default-weight-ms=`; drop their `floor_ms` parameter and the arguments at the call sites.
- `write_durations_delta()` stops refreshing the line and otherwise passes header lines through, as it does for every other field. No code removes an old line: the resolution steps take main's tables first, which no longer have it, and the lint refuses one that is put back by hand. It keeps its `floor_ms` parameter for the new rows.
- Docstrings follow. `GENERATOR_VERSION` stays 3.

Six tables: delete the one header line, nothing else. No regeneration, so no row moves.

`plugins/soleur/test/scripts-shard-manifest.test.sh`

- Take `default-weight-ms` out of the required keys in `check_durations`.
- Add one check: `grep -l '^# default-weight-ms='` over all six paths in one call must return exactly 1. A hit returns 0 and names the file, a missing table returns 2, and both are red. The message says "delete the line; the generator computes the value from the rows".
- Add one control: the same call on six files of which only the last carries the line must return 0.
- Raise `MIN_CASES` to the measured count. It is a lower bound, so another PR that adds a check need not edit it.

`scripts/lib/test-affected-paths.sh`: add the two `apps/web-platform/infra/` tables to `AFFECTED_PLUGINS_SOLEUR_TEST_SCRIPTS_SHARD_MANIFEST_TEST_SH_PATHS`. Without them a change to an infra table does not select this lint locally.

`plugins/soleur/test/regenerate-shard-manifest.test.sh`

- Extend fixture GA2 (two incremental adds from one base merge clean). It misses the fault today only because every price in it is 1000, so both branches compute the same default weight. Give it its own base with prices 1000 to 6000. `ga2_branch` takes a label to retire and runs `--incremental --write` twice, first after the retirement and then after the addition: branch A retires the cheapest suite, branch B the dearest. One combined run is not enough, because the default weight is taken before the retired row is dropped (measured: 3500 and 3500 with one run, 4000 and 3000 with two).
- Rows: neither base table carries the line after the full regeneration; the two new `floor` rows carry different prices (the precondition); `git merge-tree --write-tree A B` exits 0; both new rows are in the merged pair. With the old generator the merge conflicts. The existing control on `generated-at` stays.

`plugins/soleur/agents/engineering/review/test-design-reviewer.md` and its pin in `plugins/soleur/test/test-pyramid-fixtures.test.sh`: replace "differs from that table's `# default-weight-ms` header" by "is not that table's default weight (the median ms of its `measured` rows; a merge can leave an auto-tabled row a few ms off it)". The pin asserts the new phrase.

`knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, "Re-price one row", step 4: take out both `default-weight-ms` mentions and correct the same sentence about `generated-at`, which `--incremental` keeps. That is item 2 of #14480; the issue stays open for its other items.

`knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md`: a dated amendment (see Architecture Decision).

### Part 2a: bearer sweep

`tests/scripts/test-argv-bearer-sweep.sh` and its ten fragments in `tests/scripts/argv-bearer-sweep/`.

```bash
# driver, before the structure row
EXPECTED_TESTS=0; SECTIONS=0; SECTION_MARK=0; SECTION_BAD=""
section_rows() { # <section> <rows>: the exact number of rows this section ran
  local ran=$((pass + fail - SECTION_MARK))
  SECTION_MARK=$((pass + fail)); SECTIONS=$((SECTIONS + 1)); EXPECTED_TESTS=$((EXPECTED_TESTS + $2))
  [[ "$ran" -eq "$2" ]] || SECTION_BAD+="$1: $ran rows ran, its section_rows line says $2"$'\n'
}

# last line of each fragment
section_rows 01-controls 123  # 122 -> 123 at #14551
```

- The driver closes its own rows with `section_rows driver <n>` directly above the `source` block.
- At the verdict, with printf and exit 1, never through `row`: first `SECTIONS` against the literal `EXPECTED_SECTIONS=11`, then `SECTION_BAD` (all sections at once), then the existing total check, which stays.
- The literal section count is needed: the structure check derives its list from the directory, so deleting a fragment together with its count would otherwise pass.
- Changes spread over the fragments: since 2026-10-01 commits touched them 1 to 11 times each, 47 in all, with fragment 05 the most (11).
- Each count line names the issue of its last change. Two PRs that both add one row to the same fragment then still conflict as text. Without it git would merge two equal edits to one wrong number, seen only in the merge queue.
- The retirement note in `scripts/followthroughs/sentry-uptime-billing-12911.sh` ("with EXPECTED_TESTS one lower") points to the `section_rows` line of fragment 01.
- The verdict comment that calls both operands literals is corrected.
- The long history comment above `EXPECTED_TESTS=834` goes; git keeps it. Counts come from one measured run and must sum to 834 on today's tree.

### Part 2b: producer-join pin

`.claude/hooks/grep-q-pipe-guard.test.sh`. Today 517 triples (test file, verb, producer file) form 276 pairs; 189 pairs have one producer and 87 have 2 to 34. Every pair already needs exactly one row in `PRODUCER_JOIN`.

- Replace `PJ_TRIPLES=517` and its 31 KB comment by `PJ_MULTI`, one line `<test file> <verb> <n>` for each of the 87 pairs with more than one producer, in `LC_ALL=C` order. Separated by spaces, not bars, so the guard does not read its own table as pipes.
- `pj_check_triples` compares two texts: the derived multi-producer pairs, sorted, and the table as written. One comparison catches a missing, stale, duplicate or misplaced line and prints the lines that differ.
- A new suite with one producer per verb then edits only its own `PRODUCER_JOIN` row. This also closes the documented swap escape between pairs.
- Rewrite the notes on the pin (the swap escape, the recompute command, the merge-conflict note, the two comments that name `PJ_TRIPLES`, the failure text), the wiring pins `wire_pjtt` and `wire_pjt`, the `pj_tcc` fixtures and their negative controls. The numbers of fixtures (5) and of probe checks (`SWEEP_PROBE_CHECKS=83`) stay, so the change does not meet PR 14957 there.
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md`: the entry that names `PJ_TRIPLES` names `PJ_MULTI`.

### Part 2c: declared-probes baseline

`plugins/soleur/test/preflight-discoverability-test.test.ts`, test G1.

- `BASELINE_DECLARED_PROBES` becomes a sorted `string[]`, one line per declaring plan. The name stays because `scripts/followthroughs/registry-clientip-alert-7530.test.sh` pins a sentence with it.
- Key: the file name without the archive stamp (`YYYYMMDD-HHMMSS-`), the date (`YYYY-MM-DD-`) and `.md`. Archiving renames a plan, so the full name would go stale. Sorting without the date spreads insertions; with it every new plan would land on the last line.
- The test compares the sorted derived keys with the list as written (`toEqual`). Array equality, not a `Set`: a duplicate or an unsorted entry is red.
- G1's title and failure text say "add a line" where they say "raise the baseline" today, and so does the "committed corpus baseline count" sentence in `plugins/soleur/skills/preflight/SKILL.md`.
- The existing justification comments stay as frozen history, with one sentence that says so (CTO ruling: they hold the reason why each declaration is genuine, and `registry-clientip-alert-7530.test.sh` looks for a full plan file name in this file). A new entry carries its reason in a comment on its own line.
- `plan-sharp-edges.md`: the two entries that say "bump" say "add a line". `scripts/followthroughs/inngest-stunnel-pqc-13778.sh`: the retirement note stops naming a number.

### Part 3: the three points of #14976

- `plugins/soleur/scripts/queue-ahead-conflicts.sh` header, under "Not seen", and the "Not seen" paragraph in `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`: an entry printed as `blocked` can still merge and remove this PR, if another entry ahead first removes its conflict with the base branch. It needs an entry that was made later but stands ahead, for example after a queue jump. The `blocked:` sentence in the `--help` text and the `blocked ahead=` sentence under "`clean` or `no-queue`" say "cannot remove this PR" or "needs nothing" without a limit today; both get "while that conflict stands".
- `plugins/soleur/scripts/queue-ahead-conflicts.test.sh`: a row "an answer without a PR state" next to "a merged PR", with an empty `api.json`, expecting `reason=parse`.
- `queue-ahead-conflicts.sh`: a comment at `[[ -n "$state" ]] || whole parse`: a here-string that cannot be created skips the loop.
- Same file: one `chk` that `refs/tags/seen-by-a-fetch` exists in `$ORIGIN` after the push.
- `_min_cases` from 320 to 324 (a `row` counts three, measured 320 of 320 today).

### After the merge

In the primary checkout, from its root: `bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id 14839-05-shared-counters-make-unrelated-prs-conflict --pr 14990 --rationale "<one sentence>"`. The script needs the PR to be merged. It touches only the `.soleur` queue. The pipeline session runs it, not the operator.

## Open PRs

Trial merges against today's main, before and after this change:

| PR | Touches | What it sees after this merges | How it resolves |
|---|---|---|---|
| 14883 | light tables | Clean, before and after | Nothing to do |
| 14957 | infra tables, `grep-q-pipe-guard.test.sh` | Tables clean. It does not edit `PJ_TRIPLES`. It adds producers under new file names, so `PJ_MULTI` counts can differ after the merge | Run the guard on the merged tree and take the lines it prints |
| 14899 | light tables | Conflict in the durations rows, which it already has today from the re-price in #14706 | `merge-pr` §3.2b: main's tables, `--incremental --write`, re-apply its own rows |
| 7390 | light tables, last based on October | Conflicts in header and rows, which it already has today | Same steps. Do not bring `default-weight-ms` back; the lint refuses it |
| 14414, 14408 | the declared-probes baseline | One conflict on the constant, which they would get from any sibling | Take main's list and add the line for their own plan |

## Files to Edit

- `scripts/regenerate-shard-manifest.py`
- `scripts/suite-durations.tsv`, `scripts/suite-durations-heavy.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/suite-shard-legs-heavy.tsv`
- `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv`
- `plugins/soleur/test/scripts-shard-manifest.test.sh`
- `plugins/soleur/test/regenerate-shard-manifest.test.sh`
- `plugins/soleur/agents/engineering/review/test-design-reviewer.md`
- `plugins/soleur/test/test-pyramid-fixtures.test.sh`
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- `knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md`
- `tests/scripts/test-argv-bearer-sweep.sh`
- `tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh` to `10-s8-s9.sh` (ten files, one line each; fragment 01 also has a comment that calls the total a lower bound)
- `.claude/hooks/grep-q-pipe-guard.test.sh`
- `plugins/soleur/test/preflight-discoverability-test.test.ts`
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md`
- `scripts/followthroughs/inngest-stunnel-pqc-13778.sh`
- `plugins/soleur/scripts/queue-ahead-conflicts.sh`
- `plugins/soleur/scripts/queue-ahead-conflicts.test.sh`
- `scripts/lib/test-affected-paths.sh`
- `scripts/followthroughs/sentry-uptime-billing-12911.sh`
- `plugins/soleur/skills/preflight/SKILL.md`
- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`

## Files to Create

None.

## Open Code-Review Overlap

- #14976: folded in, closed by this PR.
- #14543 (serial pricing guard, probe, lane docs in the generator): acknowledge. It concerns the price window, not the header; it stays open.

Related, not labelled code-review: #14480 item 2 is corrected because this plan edits the same sentence; items 1 and 3 stay open. #13875 stays open.

## Implementation Phases

**Phase 0, checks before the first edit.** Merge `origin/main`. Recompute the three totals on that tree (834, 517, 133 are values of 2026-12-30). Check whether any suite reads the six tables by line number; none was found.

**Phase 1, failing tests first.** The merge fixture, the refusal check and its control (part 1); the two rows of part 3, with the red proofs named in the Reconciliation section and under Test Scenarios.

**Phase 2, part 1.** Generator, six tables, lint, agent text and pin, runbook, ADR amendment.

**Phase 3, part 2a, then 2b, then 2c.** One commit each. A new table is derived from the tree it checks, so before each old literal is deleted, show that the new form adds up to it: the section counts to `EXPECTED_TESTS`, the `PJ_MULTI` counts plus one per remaining pair to `PJ_TRIPLES`, the length of the plan list to the old baseline. Then run the mutation rows from the Guard Contract on scratch copies.

**Phase 4, part 3.**

**Phase 5, end-to-end proof.** In a scratch clone of the finished branch, make two branches that each add one real suite file under `plugins/soleur/test/` with labels far apart, run `--incremental --write` on both, merge them, and run `bash plugins/soleur/test/scripts-shard-manifest.test.sh` on the merged tree. Paste the result into the PR body. This proves the whole path with real tables. It does not prove the header fix: new suites get `floor` rows, and the default weight uses `measured` rows only, so both branches would write the same header even with the old generator. The GA2 fixture proves that.

**Phase 6, directly before ready.** Merge `origin/main` again, recompute the pins on the merged tree and repeat the sums of Phase 3 against main's current literals (`git show origin/main:<file>`); these are the most edited lines in the repository. Then run the single suites below on the merged tree, because draft CI does not run all of these guards.

Local runs are single suites only: `scripts-shard-manifest`, `regenerate-shard-manifest`, `test-pyramid-fixtures`, `grep-q-pipe-guard`, `queue-ahead-conflicts` (49 s), the bearer sweep (124 s), the one bun file, `.github/scripts/test/test-infra-suite-registration.sh`, `scripts/guard-vacuity-floor.test.sh` and `registry-clientip-alert-7530.test.sh`. CI's required `test` check on the pushed head is the gate for everything else.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The change touches CI data, tests and texts for sessions; the worst case is a red or a silently weaker check in this repository, which delays or loosens a later product change.
- **If this leaks, the user's data is exposed via:** no path. No credential, user data or network call is added or moved.
- **Brand-survival threshold:** none
- threshold: none, reason: only test files, generated CI tables, one read-only script comment and internal documents change; the infra paths touched are two TSV tables that no host reads.

## Observability

```yaml
liveness_signal:
  what: the required CI check `test` runs the changed suites on every pull request and merge group
  cadence: every push and merge group
  alert_target: the pull request author's session (red required check)
  configured_in: .github/workflows/ci.yml
error_reporting:
  destination: CI job log; every changed check prints the section, pair or plan that differs and exits non-zero
  fail_loud: true
failure_modes:
  - mode: the removed header line comes back through a merge
    detection: scripts-shard-manifest.test.sh refuses it in all six tables
    alert_route: red required check
  - mode: a row or a section disappears from a converted test
    detection: section_rows, PJ_MULTI or the declared-probes list differs
    alert_route: red required check
logs:
  where: GitHub Actions job logs
  retention: GitHub default for this repository
discoverability_test:
  command: bash plugins/soleur/scripts/queue-ahead-conflicts.sh --help
  expected_output: "no-queue"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-240 with a dated entry: a table header holds provenance, configuration and acknowledgements, never a value that follows from the rows. The default weight of a new row is the median of the `measured` rows, computed on each run. The lint refuses the old field. Alternatives considered: keep the field and restore main's line after each conflict (what sessions did until now, costs a CI run each time); a merge driver (ADR-235). ADR-235 itself does not change.

### C4 views

No C4 impact. Checked `model.c4`, `views.c4` and `spec.c4` for: human actors (none added), external systems (GitHub is modelled; no new edge), data stores (the tables are files in the repository, not modelled), access relations (none change). No workflow, cron or monitor is added, so no derived count in an edge text moves. `plugins/soleur/test/c4-count-parity.test.sh` is green on 2026-12-30.

### Sequencing

The amendment is true when this PR merges.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled on the selection of pins, the three designs, `PROMOTED_FILES`, the header lines to keep and the refusal lint. All five rulings are applied; rows in `decision-challenges.md`. No UI file, no product, legal, finance, sales, marketing, operations or support effect.

## Guard Contract

Shared threat model for all four: accidental drift by sessions that edit in good faith. One diff can still edit a count and the thing it counts together; the review of that diff is the anchor, as it was before.

### Guard 1 — No derived value in a table header

**Property.** No committed shard table carries a header value that is computed from its own rows.

**Assembly.** Six tables, one writer. Lines reach a table through three functions in `scripts/regenerate-shard-manifest.py` (`render`, `render_durations`, `write_durations_delta`), through a hand edit, or through a merge. The lint reads the committed files, so it covers every route.

**Threat model.** Accidental drift: a merge resolution on an old branch restores the line. A derived value under a new name is not seen; the ADR text covers that.

**Mutation matrix.**

| # | Edit | Must go RED |
|---|---|---|
| 1 | Put `# default-weight-ms=2188` back into `scripts/suite-durations.tsv` | the lint check, naming the table |
| 2 | Put it back only into `apps/web-platform/infra/suite-shard-legs.tsv`, the last path of the call | the lint check, naming that table |
| 3 | Remove a table from the path list, or track another table named `suite-durations*.tsv` or `suite-shard-legs*.tsv` without listing it | the comparison of the list with the tracked tables (review 2026-12-30; the control alone did not see it) |
| 4 | Rename or delete one of the six tables | the lint check (grep returns 2) |
| 5 | Remove the check | `MIN_CASES` |
| 6 | Let `render` or `render_durations` write the line again | the base-table row of GA2 |

Harness rows: give both branches of GA2 the same prices, and the precondition row must go red. Must pass: a table with `growth-acked` and one without it.

### Guard 2 — Bearer sweep rows

**Property.** Every fragment runs exactly the number of rows its own count line states, and every fragment has a count line.

**Assembly.** All rows go through `row` into `pass` and `fail`. The chokepoint is `section_rows`, called once by the driver and once per sourced fragment. The verdict compares the names it recorded with the fragment files, and prints every mismatch in one run.

**Threat model.** Accidental drift. Accepted, as today: a balanced swap inside one fragment. Accepted, new with counts per section: a fragment put back to an older version together with its count, and a fragment replaced by a new one in the same PR. The merge rule beside `section_rows` (keep the rows of both sides, never one side's whole file) covers the first.

**Mutation matrix.**

| # | Edit | Must go RED |
|---|---|---|
| 1 | Delete one row in fragment 01 | section mismatch, names 01 |
| 2 | Delete one row in fragment 10, and add one in fragment 01 | both sections (the old total stayed green) |
| 3 | Delete a fragment, its `source` line and its count line | `EXPECTED_SECTIONS` |
| 4 | Put `return 0` above a fragment's count line | names that fragment, and `EXPECTED_SECTIONS` |
| 5 | Move a count line above the last row of its fragment (reorder) | that section and the next one |
| 6 | Make `section_rows` a no-op | its control |

Harness rows: raise a count by one without adding a row, which must go red. Must pass: a fragment whose row was added together with its count.

### Guard 3 — Producer pairs

**Property.** The set of (test file, verb, number of producer files) derived from the tree equals the reviewed set.

**Assembly.** `pj_join_pairs` derives all triples. Pairs with one producer are covered by `PRODUCER_JOIN` (one row per pair, both directions, `pj_judge`); pairs with more by `PJ_MULTI` through `pj_check_triples`. Together they cover every triple.

**Threat model.** Accidental drift. Accepted: a pair with one producer whose producer file is replaced by another one; the old total did not see it either.

**Mutation matrix.**

| # | Edit | Must go RED |
|---|---|---|
| 1 | Lower one count in `PJ_MULTI` | names that pair |
| 2 | Delete the last line of `PJ_MULTI` | names that pair |
| 3 | Add a second producer for a pair that has one | the pair is missing in `PJ_MULTI` |
| 4 | Remove one producer of a pair with two and add one to another pair | both pairs (the old total stayed green) |
| 5 | Duplicate a line, or swap two lines | the comparison |
| 6 | Make `pj_check_triples` print nothing | the `pj_tcc` fixtures and their negative controls |
| 7 | Call it with an empty derived text | the zero-pairs exit 3 above it, and the comparison |

Harness rows: a `pj_tcc` that ignores its output goes red through the negative controls. Must pass: a derived set in which every pair has one producer, against an empty table.

### Guard 4 — Declared probes

**Property.** The plans that declare `credentials_required` are exactly the reviewed ones.

**Assembly.** One recursive walk over `knowledge-base/project/plans/`, archive included, through the existing parser; one key function; one comparison.

**Threat model.** Accidental drift: a leftover template line, or a plan that declares the field without a review.

**Mutation matrix.**

| # | Edit | Must go RED |
|---|---|---|
| 1 | Add the field to one plan that lacks it | the plan's key is listed as unexpected |
| 2 | Remove one entry from the list | that key |
| 3 | Swap one declaring plan for another | both keys (the old count stayed green) |
| 4 | Duplicate an entry, or put one out of order | the comparison |
| 5 | Make the walk return nothing | every key |
| 6 | Give two declaring plans the same key | the derived array has a duplicate |

Harness rows: replace `toEqual` by a length comparison, and row 3 must be able to show the difference. Must pass: a declaring plan that moves into `archive/` with a new stamp keeps its key.

## Test Scenarios

- Two incremental adds whose default weights differ merge clean, and the merged pair has equal label sets in sorted order.
- Two PRs that add rows to different sweep fragments merge clean and the merged sweep is green.
- Two PRs that both add a row to the same fragment conflict on its count line.
- An empty answer from `gh` gives `reason=parse`; in a scratch copy that skips an empty first line and has no line after the loop the row turns red.
- With the push of `seen-by-a-fetch` replaced by a no-op, the new `chk` turns red.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Remove `default-weight-ms` from the headers of scripts/suite-durations.tsv and the shard manifest tables (scripts/suite-shard-legs.tsv and any sibling), and compute it when the table is read." [brief] | Part 1 | mapped |
| 2 | "Do the same for other header values that follow from the rows." [brief] | Part 1, header table: no other line follows from the rows | mapped |
| 3 | "the lint that requires the header, plugins/soleur/test/scripts-shard-manifest.test.sh, which must change too" [brief] | Part 1, Guard 1 | mapped |
| 4 | "keep the total as a sum of one count per section, each on its own line next to its section" [brief] | Parts 2a, 2b, 2c | mapped |
| 5 | "removing one row in any section must still turn the test red" [brief] | Guards 2, 3, 4 | mapped |
| 6 | "two branches that each add one suite merge without a conflict, and the merged table passes its own checks" [brief] | Merge fixture, Phase 5 | mapped |
| 7 | "Name the case under \"Not seen\" in `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` and in the script header." [issue #14976] | Part 3 | mapped |
| 8 | "Add a row with an empty state next to \"a merged PR\" in `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` and raise the assertion floor." [issue #14976] | Part 3 | mapped |
| 9 | "One `chk` on the tag in `$ORIGIN` closes it." [issue #14976 comment] | Part 3 | mapped |
| 10 | "mark proposal 05 as applied with proposal-queue.sh" [brief] | After the merge | mapped |
| 11 | "Name in the plan what they will see once after this merges" [brief] | Open PRs | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Part 1 | "Remove `default-weight-ms` from the headers" | asked |
| Part 2a | "example: EXPECTED_TESTS in tests/scripts/test-argv-bearer-sweep.sh" | asked |
| Parts 2b, 2c | "use commit churn since 2026-10-01 to select the files where concurrent PRs really collide" | asked |
| Part 3 | "The PR also carries the three small points on open issue #14976" | asked |
| ADR-240 amendment | none | inferred; justification: the change extends ADR-240, and the plan skill requires the record in the same PR |
| `generated-at` sentence in the runbook | none | inferred; justification: the sentence is edited anyway and is false today |

### Split Assessment

- Subsystems touched: 7 — `scripts/`, `apps/web-platform/infra/` (two TSV lines), `plugins/soleur/`, `tests/scripts/`, `.claude/hooks/`, `knowledge-base/engineering/`, `scripts/followthroughs/`
- Planned files: 35 | Estimated changed lines: 650
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. Two thresholds are exceeded by one-line edits (six table headers, ten fragment lines). The CTO ruled against a split: parts 2b and 2c hold 152 of the 163 near rewrites, and a second PR would cost a second CI run and queue cycle, which is the cost this plan removes.

## Acceptance Criteria

### Pre-merge (PR)

- [x] `git grep -l '^# default-weight-ms=' -- '*.tsv'` prints nothing, and the diff of each of the six tables is exactly one removed line.
- [x] `plugins/soleur/test/scripts-shard-manifest.test.sh` refuses the line in the first and in the last of the six tables, and its control sees the line in a last file.
- [x] The new merge fixture is red with the old generator and green with the new one.
- [x] Phase 5: two branches with one added suite each merge with exit 0, and the lint passes on the merged tree. The output is in the PR body. Not compared with a regenerated table.
- [x] The bearer sweep has eleven `section_rows` calls and `EXPECTED_SECTIONS=11`; their sum equals the measured total on the merged tree.
- [x] `PJ_TRIPLES` is no longer a counter; outside `knowledge-base/project/` one comment names it as a pointer to git history (review 2026-12-30); `PJ_MULTI` equals the derived pairs.
- [x] `BASELINE_DECLARED_PROBES` is a sorted list and G1 compares arrays.
- [x] Every row of the four mutation matrices was run on a scratch copy and turned red; the results are in the PR body.
- [x] `queue-ahead-conflicts.test.sh` runs 324 cases with `_min_cases=324`; the new row is red on a scratch copy that skips an empty first line and has no line after the loop.
- [x] Both texts name the blocked-entry limit.
- [x] ADR-240 has the amendment; the runbook mentions `default-weight-ms` only to say that a line that comes back is deleted (review 2026-12-30).
- [x] The PR body has `Closes #14976`, names what the open PRs will see, and contains nothing outside this plan.
- [ ] CI's required `test` check is green on the pushed head.

### Post-merge (pipeline session)

- [ ] `proposal-queue.sh apply` prints `applied 14839-05-shared-counters-make-unrelated-prs-conflict pr=14990`.

## Dependencies & Risks

- **Advisor consult (plan Step 4.5).** Taken: the sums against the old literals, and the guard run on the merged tree. Not taken: a list of section names in place of `EXPECTED_SECTIONS` (the number changes only when a fragment is added, and rows after the last mark already break the total check), and a lint against the old literals (a second `const` with the same name is a syntax error, a `PJ_TRIPLES` that comes back is unused, and an old `EXPECTED_TESTS=<n>` that comes back is the exact check of today).
- **The pins move while the PR is open.** At today's pace the producer pairs change more than once a day. Phase 6 recomputes them; expect one conflict of our own before ready.
- **A count can be right on both branches and wrong on the merged tree.** A triple can exist only in the merge. Then the text merges clean and the merge queue turns red, where before the text conflict came first. The learning behind the old note names one case. The failure now names the pair.
- **Adjacent rows** still conflict in the tables, `PRODUCER_JOIN`, `PJ_MULTI` and the plan list. Accepted.
- **A plan whose user-impact section is empty fails deepen-plan Phase 4.6.** It is filled above.

## References

- Proposal 05: `.soleur/retrospective-proposals/14839-05-shared-counters-make-unrelated-prs-conflict.md` (primary checkout only)
- ADR-235, ADR-240, ADR-242
- Issues #14976, #13875, #14480, #14543; PRs #14839, #14870, #14706
