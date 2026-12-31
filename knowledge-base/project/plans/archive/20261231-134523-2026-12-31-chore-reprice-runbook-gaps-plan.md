---
title: "chore(ci): close the re-price and runbook gaps of #14480, and price six floor suites"
type: chore
date: 2026-12-31
slug: chore-reprice-runbook-gaps
branch: feat-one-shot-14480-reprice-runbook-gaps
issue: 14480
closes: 14480
priority: p3
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# chore(ci): close the re-price and runbook gaps of #14480

## Enhancement Summary

Deepened on 2026-12-31. Reviewed by the CTO (ruling), code-simplicity-reviewer and architecture-strategist; the fan-out
was kept small to match the change. The reviews made the seed block restore both tables on any failure (superseded
by the review: it checks a dry run and writes nothing on a refusal), read a label
file without a final newline, made the step 4 wording true before and after #14990, and tightened the 9323 floor.

## Overview

One PR closes #14480 (Ref #11556): three small defects, every open note in its six comments, and prices for six
light suites that still sit at the 2188 ms floor. No leg moves and CI does not get faster now; later packing
gets true prices. Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

Checked on 2026-12-31 against `origin/main` at `242eedf6a5`.

**Premise Validation.** #14480 and #11556 are open. #14706 landed as `c8fc6d567c` (2026-12-29); more than five
green `merge_group` runs contain it, so the runbook's wait before a `merge_group` re-price is over.

| Note | State on main | Action |
|---|---|---|
| Item 1, affected edge | open; the array lists neither durations table | P1.1 |
| Item 2, step 4 header list | open; **#14990 rewrites the same lines** | P3.1 |
| Item 3, `MIN_PROBES=80` | open; measured `checked` = 259 | P1.2 |
| TD-7, TD-8, TD-9, TD-10 | fixed (`%.4f` run sum, `BAR` row, "13 gated labels (a subset)", rc in the message) | none |
| TD-4 | same rounding class as TD-11 | closed by P1.3 |
| TD-5, heavy table dropped | caught by value in scratch: 26.6 against 36.6 | none |
| TD-11, exact tie | open; modelled at 137 of 670431 prices before the fix, 0 after | P1.3 |
| TD-13, `($1 in gate)` mutant | open | P1.4 |
| `sum_min` / `qwait_sum`; s1, b1, pw1 | open | P1.5, P1.6 |
| `phase-1-checks.md` sentence | open; file moved to `specs/archive/20261228-201633-…` | P3.7 |
| TAB after a key | open; confirmed on the real script: judged with libyaml, refused without | P2.1 |
| gh shim shortcut | open | P2.2 |
| Four docs findings | open | P3.2, P3.3, P3.8, P3.9 |
| "Priced before main's last edits" bullet | open; the three named scripts did change after `345b057ac2` | P3.4 |

**Measured prices.** Generator medians in scratch, runs 52879968109, 52876183113, 52872132023, 52866513042 and
52862341409, five timed values each:

| Suite | Brief | Median | Leg |
|---|---|---|---|
| `plugins/soleur/test/push-after-commit.test.sh` | 14.3 s | 13032 ms | 8 |
| `tests/scripts/web1-luks-rehearsal-workflow` | 6.7 s | 5730 ms | 8 |
| `scripts/followthroughs/claude-5-6-watch-14844` | 5.1 s | 4728 ms | 1 |
| `tests/scripts/web-worktree-flush-workflow` | 1.7 s | 1636 ms | 1 |
| `tests/scripts/web1-luks-rehearsal-plan-shape` | 1.5 s | 1264 ms | 8 |
| `scripts/inngest-stunnel-pqc-13778` | 1.4 s | 1330 ms | 1 |

Predicted leg 8 goes from 1301.0 to 1314.4 s and leg 1 from 1293.1 to 1294.3 s. In a scratch clone the P2.3
block changed exactly six rows and no header, moved 0 legs, and the shard-manifest, corpus-weight and
fast-tier guards passed.

**Conflict in the brief, ruled.** The one-row recipe and ADR-242 (#12780) bar turning a `floor` row into
`measured` by hand, and `--incremental` reads no timings. Ruled by CTO agent, 2026-12-31: the generator writes the
table from a script-built seed (P2.3), six named rows only.

**Traps found.**

- The issue's `glob:scripts/suite-durations*.tsv` is refused by the #9813 edge grammar. Use the two literal paths,
  as the sibling arrays do.
- `--allow-growth` does not change the table's `generated-at` either, so step 4 is wrong in two places.
- `3e07d0873e` is on GitHub but not an ancestor of main. It does hold the second window's numbers.
- `--print-selection` did not finish in 110 s here at load 38. Run it in the background and let it end.

**Property List.** (1) A durations-only diff selects the 9323 test. (2) The runbook describes what the generator
does. (3) A mass deletion of probes is red. (4) The 9323 oracle and probe round alike, and dropping the gated
filter is red. (5) Six suites carry measured prices written by the generator.

**Cut List.** New generator mode for one label (the seed block already buys property 5). Full `--runs 5`
regen (moves 29 legs, conflicts with #14990). Wrapper script for the seed block (used once, the runbook holds it).

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Response |
|---|---|---|
| "documented incremental path" prices floor rows | the documented path forbids it | CTO ruling, ADR-242 amendment |
| `checked` is about 253 | 259 | pin the count measured on the final merged tree |
| Six suites are at the floor | 16 are; three others measure 12.2, 5.6 and 5.4 s | keep the six; the others are an `operator (scope)` row |

## Implementation Phases

### P0. Before editing

Merge `origin/main` and read the state of #14990. If it has landed, its step 4 text stands and P3.1 only checks it.

### P1. Selection edge, floor, 9323 suite

1. `scripts/lib/test-affected-paths.sh`: add `"scripts/suite-durations.tsv"` and `"scripts/suite-durations-heavy.tsv"`
   to `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_PR_BATTERY_GATE_SAVING_9323_PATHS`.
2. `scripts/followthrough-exec-bit.test.sh`: set `MIN_PROBES` to the reported `checked` count (259 today).
3. `pr-battery-gate-saving-9323.test.sh`, `price_sum`: end with `printf "%.1f", sprintf("%.4f", s) + 0`. RED first:
   with `.github/scripts/test/run-all.sh` priced at 349983 ms in a scratch copy, the model gives 36.6 for the oracle
   and 36.5 for the probe.
4. Same file, `dx`: add one priced, non-gated `skip=relevance` row to `zd2`
   (`scripts/pre-push-ratchet-lane`, 130.9 s; a label that is a file path made `test-affected-kb-consumers` red).
   Extend the existing `dx_want` condition:
   `price_sum strict` of this label must be at least 0.2, otherwise the row proves nothing. Name the label in the
   `else` message. `dx_want` stays b+c+d.
5. `pr-battery-gate-saving-9323.sh`: accumulate `sum_min` and `qwait_sum` with `printf "%.4f", a + b`.
6. Test file: compute `m_want` before the first PASS row and add one check, "the full gated set clears the bar":
   `want_rc "$m_want"` is 0. Its failure names `m_want` and `BAR` and says that every PASS row depends on it, which
   covers s1, b1, pw1 and the later PASS rows. It replaces the later `BAR` readability line. Set
   `PBGS_MIN_ASSERTIONS` (50 today, while 86 run) to the count the finished suite reports.

### P2. Small test gaps, then prices

1. `scripts/jump-flip-preflight.sh`: a comment at the loader (libyaml reads a TAB after a key, PyYAML's own loader
   refuses it, exit 4). `scripts/jump-flip-preflight.test.sh`: one row with an `on:<TAB>push` workflow in the
   `web-1-swap` group, in its own directory (`$EMPTY` already holds `broken.yml`). Expect it listed when `env -i PATH=/usr/bin:/bin python3 -I` has `yaml.CSafeLoader`, a
   non-zero exit otherwise. Same shape as row L1 of `lint-workflow-errexit-capture.test.sh`. Raise `MIN_CASES` by one.
2. `plugins/soleur/test/fixtures/apply-delivery-gap/shim/gh`: extend the comment above `is_text`: "The two callers skip
   `jq` on an empty file, so only rows with a non-empty state or jobs file test those filters." Prove it once in
   scratch: change `.[:$pp]` to `.[:0]`, then separately `select(.state == "open")` to `select(false)`.
   `apply-delivery-gap-follower.test.sh` must go red each time. If one stays green, the comment says so.
3. Prices, last. Commit the rest and merge main first. Take the newest five artifact-bearing green `merge_group`
   runs with step 1 of the one-row recipe, keep only those five under `$WORK/r*`, write the six exact labels to
   `$WORK/labels`, then (Superseded by the review, 2026-12-31: the runbook's block builds `fresh.tsv` from `$WORK/r*`,
   refuses a table that differs from `HEAD` and checks a dry run, so it has no `undo`, `nohdr` or `cmp`):

   ```bash
   : "${WORK:?set WORK to the step 1 path}"; T=scripts/suite-durations.tsv
   seed() {
     local l n d v vals
     while IFS= read -r l || [ -n "$l" ]; do   # the last line may lack a newline
       n=0; vals=
       for d in "$WORK"/r*/; do
         v="$(cat "$d"/suite-timings-scripts-[0-9]*/suite-timings.tsv | awk -F'\t' -v l="$l" \
           '$1 == l && $3 !~ /^(FAIL|KILLED|TRIPWIRE|skip=)/ { if ($2 + 0 > m) m = $2 + 0 } END { print m + 0 }')"
         vals="$vals $v"; [ "$v" -gt 0 ] && n=$((n + 1))
       done
       echo "$l:$vals"
       [ "$n" -ge 3 ] || { echo "REFUSED: $l has $n timed runs, need 3"; return 1; }
     done < "$WORK/labels"
     awk -F'\t' '
       FILENAME == ARGV[1] { if (!($1 in want)) { want[$1]; n++ }; next }
       FILENAME == ARGV[2] { if (($1 in want) && $3 == "measured") fresh[$1] = $0; next }
       ($1 in want) && $3 == "floor" && ($1 in fresh) { print fresh[$1]; hit++; next }
       { print }
       END { exit !(n > 0 && hit == n) }' "$WORK/labels" "$WORK/fresh.tsv" "$T" > "$WORK/seed.tsv" ||
       { echo "REFUSED: a label is absent, not a floor row, or not measured in fresh.tsv"; return 1; }
   }
   nohdr() { grep -v '^# default-weight-ms=' "$1"; }   # needed only while the generator writes this line
   undo() { git checkout HEAD -- scripts/suite-durations.tsv scripts/suite-shard-legs.tsv; echo "REFUSED: tables restored"; return 1; }
   seed && { python3 scripts/regenerate-shard-manifest.py --incremental --durations "$WORK/seed.tsv" \
       --durations-out "$T" --write > "$WORK/out.txt" &&
     grep -qF 'vs incumbent: 0 moved, 0 new, 0 no longer registered' "$WORK/out.txt" &&
     cmp <(nohdr "$WORK/seed.tsv") <(nohdr "$T") || undo; } &&
     cat "$WORK/out.txt" && git diff --stat -- scripts/
   ```

   Never pass `--allow-growth`; a refusal ends the recipe. The commit message carries the run ids, the per-run values
   that `seed` prints and the generator's output. After this last merge of main, run `followthrough-exec-bit.test.sh`
   again and set `MIN_PROBES` to its count.

### P3. Docs

`ci-test-scripts-sharding.md`:

1. "Re-price one row", step 4. If #14990 has landed, keep its text. Otherwise replace the header sentences with: "The
   manifest diff is empty or header lines only: `generated-from-run(s)`, if the manifest last came from a full regen.
   `--incremental` keeps `generated-at` in both files. Without `--allow-growth` the durations table is untouched; with
   it, its `# growth-acked=` line changes. While the generator still writes a `default-weight-ms` line, that line
   changes too, in each file it writes, when the measured median moved."
2. "Re-price from a branch", step 2: "a priced suite, or a script it tests".
3. Topology table: heavy floor "≈ 5.9 min + setup on 2026-12-28 medians" (354.1 s).
4. "Priced before main's last edits": say that the list covers test files, and name `scripts/lint-orphan-test-suites`,
   `scripts/betterstack-emitter-read-live` and `scripts/lint-anthropic-content-position-live` as suites whose tested
   script main edited. Replace "until a later re-price measures them" with "which
   #14480 priced from five `merge_group` runs", with the run ids, and delete the closing sentence with the approximate
   times. No separate history entry.
5. New light-table subsection after the one-row recipe with the P2.3 block, and a pointer to it from "Out of bounds".

Other files:

6. ADR-242: append an amendment for #14480 (see below).
7. `phase-1-checks.md` (archived), second window: its numbers are in the runbook at `3e07d0873e`, a commit of
   PR #14706 that is not on main.
8. Learning `2026-12-28-i-froze-the-commit-…md`: refused on seven rows, five of them outside the agreed list; and
   reviewing first would have saved the second window only.
9. Archived plan of #14478, AC7: add that `phase-1-checks.md` lists the other differences (live counts, added rows).

### P4. Verify and ship

Run the light checks here; the heavy suites (`jump-flip-preflight`, `lint-orphan-test-suites`, the `affected` arms)
run in CI. Before arming, list the open PRs that edit a shard table (runbook "Re-price from a branch", step 6). On
2026-12-31 these are #14990 (ready, conflicting) and #7390 (WIP). If one lands first, take main's tables, repeat
P2.3 with the same runs and check P3.1 again. No admin merge. Re-run `tenant-integration` at most once. Leave the known red
`web-hosts-generic.test.sh`.

After the merge, comment on #11556: the six prices before and after, legs 1 and 8 predicted before and after, and
that no leg moved, so no wall-clock gain is claimed.

## Files to Edit

- `scripts/lib/test-affected-paths.sh`
- `scripts/followthrough-exec-bit.test.sh`
- `scripts/followthroughs/pr-battery-gate-saving-9323.sh`
- `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
- `scripts/jump-flip-preflight.sh`
- `scripts/jump-flip-preflight.test.sh`
- `plugins/soleur/test/fixtures/apply-delivery-gap/shim/gh`
- `scripts/suite-durations.tsv` (generator only)
- `scripts/suite-shard-legs.tsv` (generator only; header lines at most, usually no diff)
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- `knowledge-base/engineering/architecture/decisions/ADR-242-*.md`
- `knowledge-base/project/specs/archive/20261228-201633-feat-one-shot-14478-full-shard-reprice/phase-1-checks.md`
- `knowledge-base/project/learnings/workflow-patterns/2026-12-28-i-froze-the-commit-and-priced-it-before-the-review-that-would-edit-it.md`
- `knowledge-base/project/plans/archive/20261228-201633-2026-12-25-ci-full-shard-reprice-plan.md`

## Files to Create

None.

## Open Code-Review Overlap

#14542 (heartbeat `.tf` files not declared for `heartbeat-reprovision-parity`) also names `test-affected-paths.sh`.
Acknowledge: another array and another suite; it stays open.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-242. Supersede by name only the `floor` clause of "What stays absolute" (2026-11-26) and the `floor` half
of its last Alternatives row: a `floor` row may become `measured` when the generator writes it from a seed whose row
is copied from a scratch timings pass with at least 3 timed runs. Typed edits, `estimate` rows, new rows and
hand-merged conflicts stay barred. State the limit: the generator does not validate the seed, and the drift gate
exempts `floor→measured` per suite, so the comparison with `fresh.tsv` is the real check. (Superseded by the review: the price is right
because the script builds that table from the runs it counts.)

### C4 views

No C4 edit. The change adds no person, outside system, data store or access path: it edits CI scripts and tables. A
search of `model.c4`, `views.c4` and `spec.c4` for the shard tables and `test-all` finds no element describing them.
No workflow, monitor or heartbeat count changes; `c4-count-parity.test.sh` confirms that in CI.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly; a contributor sees a red or unbalanced CI leg.

**If this leaks, the user's data is exposed via:** no path; no user data, secret or production surface is touched.

**Brand-survival threshold:** none

- threshold: none, reason: test selection, test fixtures, CI price rows and internal docs only.

## Observability

No production code or infrastructure changes. The signals are CI's own.

```yaml
liveness_signal:
  what: the re-priced rows read `measured` in the committed table
  cadence: every CI run
  alert_target: the required `test` check on the PR
  configured_in: .github/workflows/ci.yml
error_reporting:
  destination: CI job log
  fail_loud: true
failure_modes:
  - mode: a price drifts from what CI measures
    detection: shard-balance-watch, PRICE_DRIFT_ROW
    alert_route: the tracking issue that watch files
logs:
  where: GitHub Actions job logs and suite-timings artifacts
  retention: 14 days for the artifacts
discoverability_test:
  command: grep -E "^scripts/inngest-stunnel-pqc-13778" scripts/suite-durations.tsv
  expected_output: "measured"
```

## Guard Contract

### Guard 1 — 9323 oracle rows

**Property.** The probe's realized saving equals the sum of the gated labels' committed prices, rounded one way.

**Assembly.** `price_sum`, the probe's `PRICE` table and run-sum `awk`, and the rows `m11` and `dx`.

**Threat model.** accidental drift

**Mutation matrix:**

| # | Mutation | Must go red |
|---|---|---|
| 1 | drop `($1 in gate) &&` from the probe | `dx` |
| 2 | restore `printf "%.1f", s` with `run-all.sh` at 349983 ms | `m11` |
| 3 | drop the heavy table from the probe's `PRICE` read | `m11` |
| 4 | raise `REQUIRED_SAVING_MIN` above `m_want`, or make it unreadable | the new precondition check |
| 5 (harness) | replace the non-gated label with an unpriced one | the `dx` price condition |

Must pass: the unmutated tree, and the same tree with `run-all.sh` at 349983 ms.

### Guard 2 — probe count floor

**Property.** Followthrough scripts cannot disappear from the executable-bit check unnoticed.

**Assembly.** The one index listing that feeds `checked`, and `MIN_PROBES`.

**Threat model.** accidental drift

**Mutation matrix:**

| # | Mutation | Must go red |
|---|---|---|
| 1 | remove one probe from the index, leave the floor | floor |
| 2 | make the listing glob match nothing | floor |
| 3 (harness) | make `ok()` a no-op | accounting check |

Must pass: one probe added without touching the floor.

### Guard 3 — TAB row

**Property.** A workflow with a TAB after a key is judged or refused, never skipped.

**Assembly.** The single loader call in `f7_set` and its `except` arm.

**Threat model.** accidental drift

**Mutation matrix:**

| # | Mutation | Must go red |
|---|---|---|
| 1 | force `yaml.SafeLoader` on a host with libyaml | TAB row |
| 2 | `continue` in place of `sys.exit(4)` | existing "unparseable workflow" row |
| 3 | stop reading the boolean `True` key in `triggers()` | TAB row |

Must pass: the same workflow with a space in place of the TAB.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "add the missing affected-selection edge" | P1.1 | mapped |
| 2 | "correct the "Re-price one row" step 4 header list" | P3.1 | mapped |
| 3 | "re-pin MIN_PROBES" | P1.2 | mapped |
| 4 | "TD-11, TD-13, the smaller P3s listed with them" | P1.3 to P1.6 | mapped |
| 5 | "the phase-1-checks.md sentence" | P3.7 | mapped |
| 6 | "the jump-flip-preflight tab-row and comment" | P2.1 | mapped |
| 7 | "the apply-delivery-gap gh shim note" | P2.2 | mapped |
| 8 | "the four docs findings" | P3.2, P3.3, P3.8, P3.9 | mapped |
| 9 | "the "Priced before main's last edits" bullet" | P3.4 | mapped |
| 10 | "re-price six light suites still at the floor price" | P2.3 | mapped |
| 11 | "comment before and after numbers on the epic issue 11556" | P4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Every P1, P2, P3 and P4 item except the next row | asks 1–11 | asked |
| P3.5, P3.6: seed subsection and ADR-242 amendment | — | inferred — justification: ask 10 breaks a written ADR rule without them (CTO condition) |

### Split Assessment

- Subsystems touched: 3 — `scripts/`, `plugins/soleur/test/`, `knowledge-base/`
- Planned files: 14 | Estimated changed lines: about 250
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1. `bash scripts/test-all.sh --print-selection --paths=scripts/suite-durations.tsv` selects
      `scripts/followthroughs/pr-battery-gate-saving-9323`, and so does the heavy table's path.
- [x] AC2. `bash scripts/followthrough-exec-bit.test.sh` passes with `MIN_PROBES` equal to the count it reports.
- [x] AC3. The 9323 test passes with `PBGS_MIN_ASSERTIONS` equal to the count it reports, and every Guard 1 mutation, run in scratch, is red at its named row.
- [ ] AC4. `--print-f7` over a TAB fixture lists the file with libyaml and exits non-zero with `yaml.SafeLoader`
      forced. The new row is green in CI.
- [x] AC5. Each of the two P2.2 mutations turns the follower suite red, or the `is_text` comment names the untested filter.
- [x] AC6. Against the merge base, `scripts/suite-durations.tsv` has exactly six changed data rows, each `floor` →
      `measured` and equal to its `fresh.tsv` row, and `scripts/suite-shard-legs.tsv` has no changed data row. The
      commit has the run ids, the per-run values and the generator's output.
- [x] AC7. `scripts-shard-manifest`, `test-all-corpus-weight-budget` and `test-all-fast-tier-budget` pass.
- [x] AC8. Every row of the note table marked open is changed as P1 to P3 say. No timeout, cap or bound is raised to
      pass a slow test; only the assertion floors named above go up.
- [ ] AC9. The required `test` check is green on the pushed head, and the PR body has `Closes #14480` and `Ref #11556`.
- [ ] AC10. The open-PR list for shard tables was read again right before arming. After the merge, #11556 has the
      before and after comment.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled on the floor-to-measured path (generator seed, six rows, ADR-242 amendment). No other
domain is touched: CI tooling and internal docs only.

## Test Scenarios

The Guard Contract tables are the test list. The Guard 1 rows were run once on a trimmed copy with the real probe, and
each went red at its named row. P2.3 was rehearsed for refusal: an unknown label, a label with one timed run (also with
no newline at the end of the file), a row that is already `measured`, an empty label file, and an extra registered
suite. Each printed `REFUSED` and left both tables as they were.

## Sharp Edges

- `MIN_PROBES` has no slack. If main deletes a probe first, measure again after the last merge of main.
- The seed block counts every `$WORK/r*/` directory. Delete runs that are not in the median.
- This diff selects many suites locally. Do not start a full local battery on the shared machine.
- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` Phase 4.6.
