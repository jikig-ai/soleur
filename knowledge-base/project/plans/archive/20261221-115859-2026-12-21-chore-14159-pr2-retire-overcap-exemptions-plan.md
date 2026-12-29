---
title: "ci: retire the #14159 over-cap soak probe, drop the four temporary weight exemptions, and re-price the four suites to measured merge_group medians"
type: chore
date: 2026-12-21
slug: chore-14159-pr2-retire-overcap-exemptions
branch: feat-one-shot-14159-pr2-remove-overcap-exemptions
issue: 14159
closes: 14159
priority: p2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# ci: retire the #14159 over-cap soak probe, drop the four exemptions, re-price the four suites

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). There is no `spec.md` for this branch.

## Enhancement Summary

**Deepened on:** 2026-12-21. **Mode:** proportionate. This is a mechanical CI-manifest change, so the
40-agent fan-out was skipped. The plan had already been reviewed by four seats against the live repo:
architecture-strategist (replayed Phase 1 and the heavy step 4 in scratch), code-simplicity, and the CTO
twice (once for rulings Q1-Q4, once on the devex lens).

**Halt gates:**

- 4.6 User-Brand Impact: pass (`none`, no sensitive path).
- 4.7 Observability: pass. All 5 fields are present. The command passes `probe-verb-gate.sh`, finishes
  instantly, and the expected output is the literal `0`. Today it prints `4`, as it should before the
  change.
- 4.8 PAT: no match.
- 4.12 Scope Check: 1 unfenced section, no `unmapped` or `BLOCKED`.
- Skipped, with reasons: 4.9 (no UI surface), 4.10 (no store or connection), 4.11 (no new guard; one
  existing test's literals are re-pinned and one probe is deleted), 4.13 (no new autonomous task; one is
  retired).

**Live verification:**

- PR #14263 is MERGED and its stat shows the probe files plus the `test-all.sh` registration.
- #11556, #11679, #14252, #14478, #14480 and #7942 are OPEN. #12780 is CLOSED (recipe PR #13071).
- Rule ids `hr-never-run-commands-with-unbounded-output`, `wg-after-marking-a-pr-ready-run-gh-pr-merge` and
  `wg-use-closes-n-in-pr-body-not-title-to` exist in `AGENTS.md`.
- Verify-the-negative pass:
  - `regenerate-shard-manifest` appears in workflows only as comments (`ci.yml:1991`,
    `infra-validation.yml:919`).
  - The probe holds 0 `curl`, so the argv-bearer census is unaffected.
  - The sweeper's open query (`sweep-followthroughs.sh:1094`) and closed query (`:1132`) both key on the
    label.

### Key Improvements (from plan review + deepen)

1. Phase 1's exact expected stdout is now both the stop condition and the evidence (confirmed by a scratch
   replay).
2. One download feeds both the light and heavy generators, so both tables share one window and the
   evidence loop stays clean. Every scratch `--write` carries `--manifest`, and the legs files are copied
   before the gate runs.
3. Added the 9323 `dx` PASS precondition (`b+c+d >= 1200000` ms; plan-time margin 146856 ms). The values
   are read from the probe directly, because the test's failure output is cut at `head -3`. Prose figures
   are now number-free.
4. Corrected the header-churn expectations: `generated-at` is kept, the heavy legs file changes exactly
   3 lines, the light legs file is byte-identical, and the heavy durations table's own headers stay stale on
   purpose.
5. Label removal moved before `gh pr ready`. Added hand-off comments on #14252 and #14478. The
   single-commit AC was dropped because the repo squash-merges; the rule that remains is "never push a
   half-Phase-2 head".

### New Considerations Discovered

- The full regen the probe prescribes is blocked: 6 drift-gate violations plus 2 new G2 breaches (#14478).
- Three adjacent pre-existing defects are filed rather than folded in (#14480): the 9323 test's missing
  durations edge, the runbook's step-4 header prose, and the stale `MIN_PROBES` floor.

## Overview

This is PR 2 of #14159 (epic #11556). PR 1 (#14263, merged 2026-12-17) brought four corpus suites
under the 600000 ms cap (`CORPUS_SUITE_CAP_MS`). The enrolled soak probe
`scripts/followthroughs/overcap-suites-14159.sh` has exited 5 (ACTION REQUIRED) on every sweeper run since
2026-12-17: across 5 post-merge merge_group runs, all four medians are at or under the cap. PR 2 does three
things:

1. **Retires the probe.** Delete `overcap-suites-14159.{sh,test.sh}`, its `run_suite` registration, and its
   rows in the light shard manifest and light durations table.
2. **Removes the four `#14159` rows** from `scripts/suite-weight-exemptions.tsv`.
3. **Re-prices the four committed weights** to measured merge_group medians. This uses the runbook's sanctioned
   *one-row re-price* recipe (ADR-242 amendment 2026-11-26), not the full regen the probe docstring names.
   That full regen is now refused by the ADR-312 G1 drift gate (see Research Insights).

It then closes #14159 and removes its `follow-through` label. That clears #14159 as a blocker of #14252, but
the leg rebalance #14252's rollout gates need is still open and is tracked in #14478 item 4. This PR does
**not** implement #14252, and it leaves a hand-off comment on #14252 and #14478 (Phase 3).

## Research Reconciliation — Spec vs. Codebase

| Brief / probe claim | Reality (measured 2026-12-21) | Plan response |
|---|---|---|
| Probe docstring step 3: `python3 scripts/regenerate-shard-manifest.py --runs 5 --write` and `--group heavy --runs 5 --write` | **Light: refused** (exit 2, `weight drift refusal`). The G1 drift gate names 6 unrelated rows grown >1.5x and >10 s. With `--allow-growth` it re-prices 868 of 874 rows, moves 52 legs, and prices `scripts/test-all-infra-coverage-notice` at 613359 ms, an unexempted G2 breach. **Heavy:** it re-prices `tests/scripts/registry-gate-mutation-battery` 745997 → 1001108 ms, above that row's 961014 exemption cap (G2 red). | Ruled by CTO agent (Q1): use the runbook's one-row recipe on exactly the 4 rows. The blocked full re-price is filed as **#14478**. |
| Brief: "re-price via ADR-242" | ADR-242's **2026-11-26 amendment** is what sanctions a one-row hand edit, gated by the drift gate plus a `diff` against the generator's row. The recipe lives in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` §"Re-price one row from merge_group medians (#12780)". | Follow that recipe step by step (Phase 2). |
| Brief: median values from the probe window (c 460543, d 354410, group 11670, battery 51314) | The generator's newest window at plan time (`50683728196,50672869161,50646506031,50629181875,50617831074`) gives c **397415**, d **373146**, group **11670**, battery **51314**. The windows differ. | Ruled by CTO agent (Q2): the values that land are the generator medians over the **work-time** newest 5 artifact-bearing runs. The plan-time figures are reference only. |
| Probe step 4: "update `realized_saving_min=` in `pr-battery-gate-saving-9323.test.sh` *if shifted*" | It **will** shift. The probe sums the live committed prices of fixture `skip=relevance` rows, which include affected-c, affected-d and battery-tag-authorship-mutations. The test asserts `realized_saving_min=85.5` (`:360`) and `=41.5` (`:373`), and quotes the figures in prose at `:79`, `:142`, `:155`, `:361` and `:366`. The `dx` row also requires a PASS against `REQUIRED_SAVING_MIN=20` (`pr-battery-gate-saving-9323.sh:102`). Plan-time dx ≈ 22.4 is close to that bar. | Re-pin both asserted literals, make the prose sites number-free (formulas), and check the dx PASS precondition first (Phase 2 step 6). Same push as the re-price (Q4). |
| Brief: check whether `suite-shard-legs.tsv` needs re-seating | No guard requires the legs to match a fresh packing (`scripts-shard-manifest.test.sh` checks keys parity, sort, enum and registration only). `--durations … --write` repacks every leg. | Ruled by CTO agent (Q3): no re-seating (0 moved, header lines only). The rebalance is tracked in #14478. |

## Research Insights

**Premise Validation.** #14159 is OPEN with labels `follow-through`, `type/chore`, `priority/p2-medium`,
`domain/engineering` and `meta/machinery`. Its directive is
`script=scripts/followthroughs/overcap-suites-14159.sh earliest=2026-12-17T09:49:17Z secrets=GH_TOKEN`.
#14252 is OPEN and is out of scope. The collision precheck reports PR #14474, which is this branch's own
auto-created draft PR (head `feat-one-shot-14159-pr2-remove-overcap-exemptions`), not a foreign duplicate.
All cited paths exist on this branch's base (`a2b6ffcd28`). The probe has two PR-2 step lists. Its
RETIREMENT docstring (lines 29-40) has **5** steps; step 4 updates `realized_saving_min=` in
`pr-battery-gate-saving-9323.test.sh` and step 5 is "close #14159 + `gh issue edit 14159 --remove-label
follow-through`". Its ACTION REQUIRED stdout (`:409-414`) has **6** steps, because it splits the light and
heavy regens. The issue comment had truncated these.

**Property List (Phase 0.6b).**

- P1: Once the soak verdict is consumed, no registered suite or tracked probe remains for #14159.
- P2: The weight-exemption ledger holds no row for a suite that fits the 600000 ms cap. This is the G2
  minimal-ledger invariant.
- P3: Each of the four suites' committed weight equals its measured merge_group median, with `src=measured`,
  and is tied to its measurement by a `diff` against the generator's row.
- P4: No unrelated committed weight, leg placement or exemption changes. The diff stays scoped to #14159.
- P5: The sweeper never runs a deleted script against #14159. The label is removed and the issue is closed.

**Cut List.**

- Full `--runs 5 --write` regen (light and heavy) → P3 → already covered by the runbook one-row recipe, which
  buys P3 without breaking P4. Cut, ruling Q1.
- Leg repack (`--durations … --write`) → no property in the list → cut, ruling Q3. Tracked in #14478.

**Measurements (all scratch-only; no committed file touched during planning).**

- Light dry run: `GH_TOKEN=$(gh auth token) python3 scripts/regenerate-shard-manifest.py --runs 5` gives 874
  measured rows, 52 legs moved, spread 102.6 s.
- Light redirected `--write` with `--baseline-durations scripts/suite-durations.tsv` exits 2. Violations:
  `pr-fanout-ledger.test.sh` 40969→92414, `r2-state-move.test.sh` 28236→94280,
  `ready-ratchet-lane-fence.test.sh` 88614→183838, `lint-orphan-test-suites-mutations-b` 305999→555754,
  `tests/scripts/argv-bearer-sweep` 227198→470319, `git-data-root-token-census` 34932→54806.
- Light redirected `--write --allow-growth` into scratch `fresh.tsv` gives the target rows c 397415, d 373146,
  group 11670 and the probe row 9498, all `measured`. One row is over cap: `test-all-infra-coverage-notice`
  613359.
- Heavy redirected `--write` gives `battery-tag-authorship-mutations` 51314, `registry-gate-mutation-battery`
  1001108 and `.github/scripts/test/run-all.sh` 310306.
- `pr-battery-gate-saving-9323` arithmetic, reproduced from the committed tables. `full` fixture = 5128470 ms
  / 60000 = 85.47, printed as 85.5. `dx` fixture = affected-b+c+d = 2492026 / 60000 = 41.53, printed as 41.5.
  The comment figures are 51.1 = 2b+c+d, 59.0 = b+2c+d, 68.6 = 2b+2c+d, and ~1282 = 15 × 85.5. With the
  plan-time medians, `full` becomes ≈55.5 and `dx` ≈22.4. The work phase reads the real values from the
  probe's output on the final tables (ruling Q4), not from this estimate.

**Relevant files.**

- Probe: `scripts/followthroughs/overcap-suites-14159.sh` and `.test.sh`. Registration at `scripts/test-all.sh`
  (the `# #14159: post-merge 5-run merge_group verification probe` comment plus
  `run_suite "scripts/overcap-suites-14159"`). Rows: `scripts/suite-durations.tsv`
  (`scripts/overcap-suites-14159\t1740\tfloor`) and `scripts/suite-shard-legs.tsv`
  (`scripts/overcap-suites-14159\t6`).
- Exemptions: `scripts/suite-weight-exemptions.tsv`, the four rows whose reason ends `tracked in #14159`.
- Target weights: light `scripts/suite-durations.tsv` (`test-all-affected-c 1049311`, `test-all-affected-d
  866420`, `test-all-group-affected 633622`) and heavy `scripts/suite-durations-heavy.tsv`
  (`battery-tag-authorship-mutations 701940`, which is also the heavy `# default-weight-ms=`).
- Consumers of the durations tables (`grep -l 'suite-durations' scripts/*.test.sh plugins/soleur/test/*.sh`):
  `test-all-corpus-weight-budget`, `test-all-fast-tier-budget`, `test-all-weight-drift`, `ci-oracle-lane`
  (per-leg budget; decreases only help), `scripts-shard-manifest`, `regenerate-shard-manifest`,
  `pre-push-ratchet-lane`, `secret-scan-smoke-gate`, `test-all-affected` (synthetic tables),
  `workflow-consumer-suites`, `pr-overlap-preflight`, `test-pyramid-fixtures`. Also
  `scripts/followthroughs/pr-battery-gate-saving-9323.sh:413`, which reads the live tables.
- Censuses over `scripts/followthroughs/*.sh`: `tests/scripts/test-argv-bearer-sweep.sh` derives its
  population from probes "holding a credentialed curl". The overcap probe uses `gh api` only and has no row
  there (`git grep overcap -- tests/` is empty), so `EXPECTED_TESTS=831` is unaffected. Others:
  `scripts/followthrough-exec-bit.test.sh`, `scripts/sweep-followthroughs.test.sh`,
  `plugins/soleur/test/ship-followthrough-directive.test.sh`. `scripts/lib/test-affected-paths.sh` has no
  overcap row.
- `*.json`: no reference (`git grep -l overcap-suites-14159 -- '*.json'` is empty).

**Institutional learnings applied.**

- `knowledge-base/project/learnings/workflow-patterns/2026-11-26-a-growth-only-gate-is-not-proof-the-hand-edited-value-is-right.md`.
  The drift gate never refuses a decrease, so each row needs the step-2 `diff` against the generator row and
  a per-run list with at least 3 non-zero runs. Read rows by exact label (`awk -F'\t' -v l=… '$1 == l'`),
  never by `grep -F`. 31 labels are substrings of other labels, and `test-all-affected-c` is a prefix
  hazard.
- `knowledge-base/project/learnings/workflow-issues/2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`.
  5-run windows are bimodal. Re-check every threshold (600 s cap, 1.3x slack) on the exact work-time window.
  On a post-review `origin/main` merge sync, keep the reviewed tables and run `--incremental --write`; never
  re-sample.
- `knowledge-base/project/learnings/test-failures/2026-10-30-audit-accept-rows-need-every-boundary-line-and-regen-pricing-can-break-committed-invariants.md`.
  A committed generated table feeds several guards. Run its consumers before committing.
- `knowledge-base/project/learnings/workflow-patterns/2026-10-31-shard-reprice-checkpoint-mechanics.md`.
  `gh run download -p` takes a glob (`-n` is exact-name). `--runs N` / merge_group are the only sources of
  timings; main push runs carry none.

**CLI verification.** The `regenerate-shard-manifest.py --help` output was read in this session; it lists
`--group`, `--runs`, `--timings-dir`, `--durations`, `--incremental`, `--durations-out`, `--manifest`,
`--write`, `--allow-growth` and `--baseline-durations`. `gh run download -p` usage is per the 2026-10-31
learning and the runbook.

## Implementation Phases

The repo squash-merges (`origin/main` commits are single-parent `(#N)` commits), so commit boundaries do
not reach `main`. The rule that binds is: **never push a head that carries only half of Phase 2.** That
means exemptions removed with old weights, or new weights with the exemptions still present. G2 reds both
(ruling Q4). The two commits below are for review readability only.

### Phase 1 — Retire the probe (commit A)

1. `git rm scripts/followthroughs/overcap-suites-14159.sh scripts/followthroughs/overcap-suites-14159.test.sh`.
2. In `scripts/test-all.sh`, delete the two-line block: the comment
   `# #14159: post-merge 5-run merge_group verification probe for the 4 over-cap suites.` and
   `run_suite "scripts/overcap-suites-14159" bash scripts/followthroughs/overcap-suites-14159.test.sh`. Touch
   nothing else in the file. Do **not** edit the other `#14159` comments in `test-all.sh` or in the
   affected/battery suites: they document PR 1's code, which stays.
3. `python3 scripts/regenerate-shard-manifest.py --incremental --write` (light group). **Expected stdout, as
   both the stop condition and the evidence:**
   - `dropping unregistered incumbent row 'scripts/overcap-suites-14159'`
   - `vs incumbent: 0 moved, 0 new, 1 no longer registered`
   - `wrote scripts/suite-durations.tsv (parity delta: +0 floor row(s), -1 stale row(s); …)`

   A replay in scratch during plan review confirmed this output, and confirmed that only the probe row
   leaves each table and the headers are untouched. Any `new` row or non-zero `moved` means the
   registration edit is wrong: stop. The heavy group needs no incremental run; the probe was never heavy.
4. Commit: `ci(#14159): retire the over-cap soak probe and its registration`.

### Phase 2 — Re-price the 4 rows, drop the 4 exemptions, re-pin the 9323 literals (commit B)

Follow `ci-test-scripts-sharding.md` §"Re-price one row from merge_group medians (#12780)", with the
deltas below. Do one pass for the light table covering 3 rows, and one pass for the heavy table covering
1 row with `--group heavy` on **every** heavy generator call (ruling Q1). Read rows by exact label
(`awk -F'\t' -v l='<label>' '$1 == l'`), never with `grep -F`.

1. **Measure (scratch), one download for both groups.**
   - Set `WORK="$(mktemp -d)"` and list green merge_group runs:
     `gh run list -R jikig-ai/soleur --workflow ci.yml --event merge_group --status success -L 100 --json databaseId --jq '.[].databaseId'`.
     Keep the newest 5 that have artifacts; at least 3 are required (ruling Q2).
   - For each kept run: `gh run download <id> -R jikig-ai/soleur -p 'suite-timings-scripts-*' -D "$WORK/r<id>"`.
     This glob also matches `suite-timings-scripts-heavy-N`, and the generator filters by artifact name
     (`LIGHT_ARTIFACT` / `HEAVY_ARTIFACT` in `scripts/regenerate-shard-manifest.py`). So one set of dirs
     serves both groups, both tables use the same window, and the runbook's `for d in "$WORK"/r*` evidence
     loop sees no extra empty dirs.
   - `cp scripts/suite-shard-legs.tsv "$WORK/legs.tsv"; cp scripts/suite-shard-legs-heavy.tsv "$WORK/legs-heavy.tsv"`.
   - Light: `python3 scripts/regenerate-shard-manifest.py --timings-dir "$WORK/r<id1>" … --manifest "$WORK/legs.tsv" --durations-out "$WORK/fresh.tsv" --write`.
   - Heavy: `python3 scripts/regenerate-shard-manifest.py --group heavy --timings-dir "$WORK/r<id1>" … --manifest "$WORK/legs-heavy.tsv" --durations-out "$WORK/fresh-heavy.tsv" --write`.
     **Never omit `--manifest`** in a `--write` call here: without it the committed manifest is rewritten.
   - Per-run values, per label, with the runbook awk loop. Light labels read
     `"$d"/suite-timings-scripts-[0-9]*/suite-timings.tsv`. `battery-tag-authorship-mutations` reads
     `"$d"/suite-timings-scripts-heavy-[0-9]*/suite-timings.tsv`.
   - **Stop conditions, per row:**
     - the generator row's third field is not `measured`
     - fewer than 3 non-zero runs
     - the median is over 600000 ms

     On a stop, that row keeps its exemption and its current weight, and the work escalates; never force
     it. `test-all-group-affected` is expected to drop from 633622 to about 11670. Land it only if its
     per-run list is all non-zero.
2. **Edit.** In `scripts/suite-durations.tsv`, replace only the ms field of `scripts/test-all-affected-c`,
   `scripts/test-all-affected-d` and `scripts/test-all-group-affected`. In `scripts/suite-durations-heavy.tsv`,
   replace only the ms field of `scripts/battery-tag-authorship-mutations`. For each of the 4 rows,
   `diff <(awk -F'\t' -v l='<label>' '$1 == l' <fresh>) <(awk -F'\t' -v l='<label>' '$1 == l' <committed table>)`
   must print nothing. Use `fresh-heavy.tsv` against the heavy table.
3. **Gate (scratch).**
   - Snapshot the baselines:
     `MB="$(git merge-base HEAD origin/main)"; git show "$MB":scripts/suite-durations.tsv > "$WORK/base.tsv"; git show "$MB":scripts/suite-durations-heavy.tsv > "$WORK/base-heavy.tsv"`.
   - Copy the legs files: `cp scripts/suite-shard-legs.tsv "$WORK/gate-legs.tsv"; cp scripts/suite-shard-legs-heavy.tsv "$WORK/gate-legs-heavy.tsv"`.
     Without an incumbent legs file, no `vs incumbent` line is printed at all.
   - Light: `python3 scripts/regenerate-shard-manifest.py --incremental --durations scripts/suite-durations.tsv --baseline-durations "$WORK/base.tsv" --manifest "$WORK/gate-legs.tsv" --durations-out "$WORK/gate-out.tsv" --write`.
   - Heavy: `python3 scripts/regenerate-shard-manifest.py --group heavy --incremental --durations scripts/suite-durations-heavy.tsv --baseline-durations "$WORK/base-heavy.tsv" --manifest "$WORK/gate-legs-heavy.tsv" --durations-out "$WORK/gate-out-heavy.tsv" --write`.
   - Expected for each: exit 0 and `0 moved`. **Any** violation line means stop. Never use `--allow-growth`
     on this PR (ruling Q1).
4. **Provenance headers (in tree).**
   - Run `python3 scripts/regenerate-shard-manifest.py --incremental --durations scripts/suite-durations.tsv --write`
     and `python3 scripts/regenerate-shard-manifest.py --group heavy --incremental --durations scripts/suite-durations-heavy.tsv --write`.
   - Each must print `already in parity — untouched` for its durations table and `0 moved`. Capture both
     stdouts.
   - Expected manifest header churn, from a scratch replay in plan review. The incremental path keeps the
     incumbent `generated-at` stamp; the runbook's step-4 prose is wrong on that point, see #14480.
     - **Heavy legs:** exactly three header lines change: `generated-from-run=` and `generated-from-runs=`
       go from `local:4921…` to `incremental`, and `default-weight-ms` goes from 701940 to the heavy
       measured median. That median is the `.github/scripts/test/run-all.sh` row, about 337082.
     - **Light legs:** byte-identical unless the light measured median moved.
     - **Expected and not to be hand-fixed:** `scripts/suite-durations-heavy.tsv` keeps its own
       `# default-weight-ms=701940` and `# generated-from-runs=local:…` headers, which now disagree with
       its legs file. The runbook sanctions this, the work-time run ids live in the commit message, and
       `scripts-shard-manifest.test.sh` checks only that the keys are present.
   - Confirm mechanically with AC4's commands. Do not compare against a list of header names.
5. **Exemptions.** Delete the 4 rows of `scripts/suite-weight-exemptions.tsv` whose label is one of the four
   suites and whose reason ends `tracked in #14159`. The rows for `registry-gate-mutation-battery`,
   `workspaces-boot-unlock` and `ci-deploy`, and the header, stay byte-identical.
6. **9323 re-pin (ruling Q4, probe docstring step 4).**
   - **Precondition:** compute `b + c + d` from the final tables (`scripts/test-all-affected-b` +
     `-c` + `-d`, in ms). The `dx` fixture must still PASS the probe's `REQUIRED_SAVING_MIN=20` bar, so the
     sum must be ≥ 1200000 ms. At plan time it was about 1346856, only 146856 ms above the bar. If it is
     under, re-pinning the literal cannot fix the row; stop and escalate. The dx fixture's rows or expected
     rc would have to change, which is a design question for the CTO, not a re-pin.
   - **Read the new values from the probe, not from a failure message.** The test's `expect`/fail paths
     show only `head -3` of the probe output, and `realized_saving_min=` can fall below that cut. Re-create
     the m11 and dx fixtures with the test's own `build_fx` setup, run the probe on each, and
     `grep -o 'realized_saving_min=[0-9.]*'`. Fallback if that is impractical: compute the values the way
     the probe does. For each fixture label, `%.4f` of ms/60000, summed, printed `%.1f`. Full = the
     `skip=relevance` labels in the `full` fixture list that are gated and priced; dx = b+c+d. Then treat
     the green re-run as the probe's confirmation.
   - Replace the asserted `realized_saving_min=85.5` (`:360`) and `realized_saving_min=41.5` (`:373`)
     literals with those values. Keep them as literals; do not compute them in the test.
   - Make the prose sites number-free so they cannot go stale at the next re-price:
     - `:79`, `:142`, `:155`: change `~85.5 suite-min` to `the full gated skip set`.
     - `:361`: change to `(the m11 value, not 15x it)`.
     - `:366`: change to `b+c+d; without dedupe it reads 2b+c+d, b+2c+d or 2b+2c+d`.
   - Sweep afterwards: `grep -nE '85\.5|41\.5|1282|51\.1|59\.0|68\.6' scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
     prints only lines carrying the two new asserted literals. If a new value happens to equal an old one,
     those lines are the only hits.
   - Re-run `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` (last measured 142.8 s) until
     green.
7. **Commit B.** Message: `ci(#14159): re-price the 4 suites to measured merge_group medians and drop their temporary exemptions`.
   This message is the **canonical evidence**, per the runbook; nothing in CI re-runs the gate. It must
   contain:
   - the run ids
   - each row's per-run values and median
   - a statement that the four step-2 `diff`s printed nothing
   - the step-3 and step-4 stdout lines (`0 moved`, `already in parity — untouched`)
   - the b+c+d precondition value

   The PR body pastes the same block.

### Phase 3 — Verify locally, then ship

1. **Local gate (bounded output).** Run this literal loop. It prints one line per suite; logs go to
   `$WORK`. Last measured durations: scripts-shard-manifest 0.7 s, regenerate-shard-manifest 6.1 s,
   corpus-weight-budget 0.9 s, fast-tier-budget 0.6 s, weight-drift 4.4 s, always-on-ledger 0.1 s,
   lint-orphan-test-suites 88.6 s, guard-vacuity-floor 49.7 s, scripts-shard-totality 27.8 s,
   ci-oracle-lane 46.8 s, 9323 142.8 s.

   ```bash
   for t in plugins/soleur/test/scripts-shard-manifest.test.sh plugins/soleur/test/regenerate-shard-manifest.test.sh \
            scripts/test-all-corpus-weight-budget.test.sh scripts/test-all-fast-tier-budget.test.sh \
            scripts/test-all-weight-drift.test.sh scripts/always-on-ledger.test.sh scripts/lint-orphan-test-suites.sh \
            scripts/guard-vacuity-floor.test.sh plugins/soleur/test/scripts-shard-totality.test.sh \
            scripts/ci-oracle-lane.test.sh scripts/followthroughs/pr-battery-gate-saving-9323.test.sh \
            scripts/followthrough-exec-bit.test.sh scripts/sweep-followthroughs.test.sh; do
     if bash "$t" > "$WORK/$(basename "$t").log" 2>&1; then echo "PASS $t"; else echo "FAIL $t"; fi
   done
   ```

   The work skill's affected local gate runs as well. Do not run `test-all.sh` or `run-registered-suites.sh`
   bare. CI's required `test` check on the pushed head is the full-corpus verdict.
2. **Label removal (P5), before `gh pr ready`.** Run `gh issue edit 14159 --remove-label follow-through`.
   The sweeper lists open follow-throughs with `--label follow-through --state open` and closed ones with
   `--search "label:follow-through closed:>=…"` (`scripts/sweep-followthroughs.sh`). An unlabeled #14159 is
   invisible to both, so a deleted script can never raise `SCRIPT_REFUSAL`, whatever the merge order.
   `wg-after-marking-a-pr-ready-run-gh-pr-merge` chains `--auto` immediately after `gh pr ready`, so there
   is no later window to do this in.
3. **Hand-off comments, after commit B is pushed** (ruled by the CTO agent, devex review).
   - `gh issue comment 14252 --body-file <f>`: the four landed medians and the work-time run ids. State that
     #14159's blocker is discharged but legs were **not** repacked (Q3), and point to #14478 item 4.
   - `gh issue comment 14478 --body-file <f>`: the same values and window. #14478's body quotes the
     plan-time figures, and the next owner needs the new merge-base baseline.
   - Record both comment URLs in the PR body.
4. **PR body:** `Closes #14159`, in the body only, never the title. Also `Ref #11556`, `Ref #14478`,
   `Ref #14480`, and the commit-B evidence block.

## Files to Edit

- `scripts/test-all.sh`: remove the probe's comment and `run_suite` line (2 lines).
- `scripts/suite-durations.tsv`: remove the `scripts/overcap-suites-14159` row (Phase 1, by the generator);
  set the ms field of `test-all-affected-c`, `test-all-affected-d` and `test-all-group-affected` (Phase 2).
- `scripts/suite-shard-legs.tsv`: remove the probe row (Phase 1, by the generator). In Phase 2 it is
  byte-identical, or header lines only.
- `scripts/suite-durations-heavy.tsv`: set the ms field of `battery-tag-authorship-mutations`. Its own
  headers stay as they are (expected mismatch, see Phase 2 step 4).
- `scripts/suite-shard-legs-heavy.tsv`: three header lines (`generated-from-run(s)`, `default-weight-ms`).
- `scripts/suite-weight-exemptions.tsv`: delete the 4 `#14159` rows.
- `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`: re-pin the 2 asserted `realized_saving_min=`
  literals (`:360`, `:373`) and make the prose at `:79`, `:142`, `:155`, `:361` and `:366` number-free.

## Files to Delete

- `scripts/followthroughs/overcap-suites-14159.sh`
- `scripts/followthroughs/overcap-suites-14159.test.sh`

## Files to Create

None.

**Deliberately not edited:**

- `knowledge-base/engineering/architecture/decisions/ADR-238-…md:143-151` and
  `ci-test-scripts-sharding.md:889-936` describe #14252's rollout as "sequenced behind #14159". Those lines
  belong to #14252, which gets the Phase 3 hand-off comment instead.
- The runbook's step-4 `generated-at` prose error, the missing durations-table edge in
  `scripts/lib/test-affected-paths.sh` for the 9323 test, and the stale `MIN_PROBES=80` floor in
  `scripts/followthrough-exec-bit.test.sh`. That floor's lifecycle note (`:88-93`) asks for a re-pin when a
  probe is deleted, but the floor is already stale at 80 against about 253 checked and still passes. All
  three predate this PR and are filed as #14480.
- The provenance prose in `scripts/ci-oracle-lane-legs.tsv`: its rebalance trigger (a leg's projected total
  within about 5 min of the bound) is not met, and decreases only widen headroom.
- Archived plans and learnings that cite the probe are historical records.

## Open Code-Review Overlap

Checked on 2026-12-21 against all 113 open `code-review` issues. One open scope-out names a file in this
plan: #7942 (two mutation batteries in `plugins/soleur/test/` named `*.mutation.sh` that run in no gate).

- #7942: **Acknowledge.** It concerns registering unrelated `plugins/soleur/test/*.mutation.sh` batteries.
  This PR removes only one `run_suite` line from `scripts/test-all.sh` and does not touch that concern. It
  stays open.

## User-Brand Impact

- **If this lands broken, the user experiences:** a red `test` required check or a mis-sharded CI leg on
  operator PRs, which slows merges. No end-user product surface is touched.
- **If this leaks, the user's data is exposed via:** nothing. The change is CI manifest data and a deleted
  read-only probe. No credential, user data or runtime path is involved.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the diff is confined to repo-root `scripts/` test manifests and one
  follow-through probe that only reads (`actions:read`). No sensitive path matches the preflight Check 6
  regex, so `aggregate pattern` does not apply.

## Observability

The change removes a soak probe and edits CI manifest data. It adds no runtime surface. The liveness signal
for these weights is the committed-weight guards themselves.

```yaml
liveness_signal:
  what: "test-all-corpus-weight-budget (G2) runs in CI test-scripts shards over the committed tables; the regen drift gate (G1) is a local commit-time gate only (no workflow invokes regenerate-shard-manifest.py) whose evidence lives in commit B's message"
  cadence: "per PR / per merge_group run"
  alert_target: "red required `test` check on the PR or merge queue"
  configured_in: "scripts/test-all-corpus-weight-budget.test.sh (registered in scripts/test-all.sh)"
error_reporting:
  destination: "GitHub Actions check run (ci.yml test-scripts legs)"
  fail_loud: "G2 prints the over-cap or stale-exemption label and exits non-zero"
failure_modes:
  - mode: "a re-priced suite regresses above 600000 ms after merge"
    detection: "scripts/test-all-corpus-weight-budget.test.sh at the next re-price; scripts/watch-shard-balance-11564.sh drift rows"
    alert_route: "red `test` check"
  - mode: "#14159 stays labeled after the probe is deleted"
    detection: "scripts/sweep-followthroughs.sh SCRIPT_REFUSAL; prevented by removing the label before gh pr ready (Phase 3 step 2)"
    alert_route: "sweeper workflow failure in scheduled-followthrough-sweeper.yml"
logs:
  where: "GitHub Actions run logs and suite-timings-* artifacts"
  retention: "14 days (artifacts), 90 days (logs)"
discoverability_test:
  command: bash -c "grep -c 'tracked in #14159' scripts/suite-weight-exemptions.tsv || true"
  expected_output: "0"
```

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is an infrastructure/tooling change confined to CI test manifests.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] delete scripts/followthroughs/overcap-suites-14159.{sh,test.sh} and its run_suite line in scripts/test-all.sh (plus its manifest rows in scripts/suite-durations.tsv / scripts/suite-shard-legs.tsv)" | Phase 1; Files to Delete; `scripts/test-all.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv` | mapped |
| 2 | "[brief] remove the 4 #14159 rows from scripts/suite-weight-exemptions.tsv" / "[issue #14159] All four temporary rows removed from `scripts/suite-weight-exemptions.tsv`." | Phase 2 step 5 | mapped |
| 3 | "[brief] re-price the 4 suites to measured weights via ADR-242" | Phase 2 steps 1-4 (ADR-242 amendment one-row recipe) | mapped |
| 4 | "[brief] read the probe script source for its exact full PR-2 step list" | Research Insights (docstring steps 1-5, stdout steps 1-6); Phase 2 step 6 (docstring step 4) | mapped |
| 5 | "[brief] remove the follow-through label" | Phase 3 label removal | mapped |
| 6 | "[brief] closes #14159" | Phase 3 `Closes #14159` in the PR body | mapped |
| 7 | "[issue #14159] All four suites measure `<= 600,000 ms` on a 5-run `merge_group` median window." | Phase 2 step 1 stop conditions; already evidenced by the probe's exit 5 | mapped |
| 8 | "[brief] do NOT implement #14252 itself" / "[brief] This unblocks #14252" | No item touches `SOLEUR_TEST_JOBS` or #14252's doc lines; Phase 3 step 3 hand-off comment | mapped |
| 9 | "[brief] do not touch the closed tunnel-connector-drift issue or its alert surface" | No item touches it | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Delete (2 probe files) | asks 1 | asked |
| `scripts/test-all.sh` edit | asks 1 | asked |
| `suite-durations.tsv` / `suite-shard-legs.tsv` probe-row removal | asks 1 | asked |
| `suite-durations{,-heavy}.tsv` 4-row re-price + legs header refresh | asks 3 | asked |
| `suite-weight-exemptions.tsv` | asks 2 | asked |
| `pr-battery-gate-saving-9323.test.sh` re-pin | asks 4 (docstring step 4: "Update `realized_saving_min=` in scripts/followthroughs/pr-battery-gate-saving-9323.test.sh if the manifest rebalance shifts the expected value") | asked |
| "Never push a half-Phase-2 head" rule | — | inferred — justification: G2 (`test-all-corpus-weight-budget.test.sh`) fails in either split order (minimal-ledger and slack checks vs the over-cap check); CTO ruling Q4 |
| Phase 3 step 3 hand-off comments on #14252 / #14478 | asks 8 | inferred — justification: CTO devex review. Closing #14159 discharges #14252's only named blocker while the leg rebalance stays open (#14478 item 4); without the comment the state claims #14252 is ready |
| Follow-up issue #14480 (already filed) | — | inferred — justification: deferral tracking for three pre-existing defects that plan review found adjacent to this change (9323 affected edge, runbook header prose, stale MIN_PROBES), kept out of this PR's scope |
| Follow-up issue #14478 (already filed) | — | inferred — justification: CTO ruling Q3. The full re-price the probe prescribed is blocked, and the blocker needs tracking so the next regen does not hit it blind (deferral-tracking rule) |

### Split Assessment

- Subsystems touched: 1 (`scripts`)
- Planned files: 9 (7 edits, 2 deletes) | Estimated changed lines: ~1,195 (1,172 deleted lines in the two
  probe files, measured with `wc -l`, plus about 20 lines of manifest and test edits)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The line count crosses 800 only because of the two pure deletions; the
  hand-authored diff is about 20 lines.

## Acceptance Criteria

- [ ] AC1: `git grep -n "overcap-suites-14159" -- ':!knowledge-base'` prints nothing. The probe names
  itself in its own docstring, so a surviving file would match.
- [ ] AC2: `grep -c 'tracked in #14159' scripts/suite-weight-exemptions.tsv` prints `0`, and
  `git diff "$MB" -- scripts/suite-weight-exemptions.tsv | grep -cE '^[-+][^-+]'` prints `4` (four deletions,
  no additions).
- [ ] AC3: For each of the 4 labels, `awk -F'\t' -v l=<label> '$1 == l'` on its committed table prints
  `<label>\t<ms>\tmeasured` with `ms <= 600000`. The ms equals the generator row from the work-time window
  (the step-2 `diff` printed nothing). Commit B's message records the run ids, the per-run values (at least
  3 non-zero per label) and the step-3/step-4 stdout lines (`0 moved`, `already in parity — untouched`).
- [ ] AC4 (scope, P4):
  - `git diff "$MB" -- scripts/suite-durations.tsv scripts/suite-durations-heavy.tsv | grep -E '^[-+][^-+#]' | cut -f1 | sed 's/^[-+]//' | sort -u`
    prints exactly 5 labels: the 4 targets plus `scripts/overcap-suites-14159`.
  - `git diff "$MB" -- scripts/suite-shard-legs.tsv scripts/suite-shard-legs-heavy.tsv | grep -E '^[-+][^-+#]'`
    prints only the `-scripts/overcap-suites-14159` line.
  - `git diff "$MB" -- scripts/suite-durations.tsv scripts/suite-durations-heavy.tsv | grep -c 'growth-acked'`
    prints `0`.
- [ ] AC5: `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` exits 0. Its two asserted
  literals equal the probe's own `realized_saving_min=` output on the final tables. The final tables give
  `b+c+d >= 1200000` ms, recorded in commit B's message.
  `grep -nE '85\.5|41\.5|1282|51\.1|59\.0|68\.6' scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
  prints only lines carrying the two new asserted literals.
- [ ] AC6: Every suite in the Phase 3 step 1 loop prints `PASS`, and CI's required `test` check is green on
  the pushed head.
- [ ] AC7: The PR body carries `Closes #14159` (not in the title), the commit-B evidence block, and the two
  hand-off comment URLs (#14252, #14478). `gh issue view 14159 --json labels --jq '[.labels[].name] | index("follow-through")'`
  prints `null` before `gh pr ready` runs.
- [ ] AC8: `git diff --name-only "$MB" -- ':!knowledge-base'` lists only the files in Files to Edit and
  Files to Delete.

(`MB="$(git merge-base HEAD origin/main)"` in every AC command.)

## Test Scenarios

- `unit`: Given the 4 re-priced rows and no `#14159` exemption rows, when `test-all-corpus-weight-budget.test.sh`
  runs, then it passes. There is no stale-exemption failure (minimal ledger) and no over-cap failure.
- `unit`: Given the probe's registration was removed, when `scripts-shard-manifest.test.sh` and
  `lint-orphan-test-suites.sh` run, then keys parity holds, with no phantom durations or leg row and no
  orphaned `.test.sh`.
- `unit`: Given the final tables, when `pr-battery-gate-saving-9323.test.sh` runs, then the m11 and dx rows
  pass with the new literals. Phase 2 step 6 starts from the failing pre-re-pin run, and that run is the
  negative control.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold
  will fail `deepen-plan` Phase 4.6.
- Window drift: by work time the newest 5 runs will differ from the plan-time window. Never copy the plan-time
  figures (397415 / 373146 / 11670 / 51314) into the tables. Take the generator's work-time row and re-check
  the 600 s cap on that window.
- `--group heavy` on every heavy generator call. Leaving it out gates the light set and rewrites the light
  manifest with heavy labels (runbook warning).
- If a post-review `origin/main` merge conflicts on the TSVs, keep this branch's reviewed rows and run
  `--incremental --write`. Do not re-sample a window.
- A step-3 gate violation of any kind is a stop, never `--allow-growth`. This PR only decreases weights, so a
  violation means the edit is wrong.

## References

- #14159 (this issue), PR 1 #14263, epic #11556, follow-up #14478, unblocked #14252
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` §"Re-price one row from merge_group medians (#12780)"
- `knowledge-base/engineering/architecture/decisions/ADR-242-…md` (amendment 2026-11-26), ADR-240, ADR-312
- `knowledge-base/project/specs/feat-one-shot-14159-pr2-remove-overcap-exemptions/decision-challenges.md` (CTO rulings Q1-Q4)
