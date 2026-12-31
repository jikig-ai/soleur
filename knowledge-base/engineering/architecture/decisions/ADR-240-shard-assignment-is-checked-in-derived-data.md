---
title: "ADR-240: Shard assignment is checked-in derived data — an offline label→leg manifest, a runtime lookup, a deterministic fallback"
status: Accepted
date: 2026-09-23
supersedes: []
amends:
  - ADR-238
tags: [ci, test-sharding, fail-closed, generated-artifact, adr-235]
---

# ADR-240: Shard assignment is checked-in derived data

## Status

Accepted — 2026-09-23. Delivers the duration-aware arm of #8006 that
ADR-238 deferred; amends ADR-238's rejected-alternative entry for LPT.

**Amended 2026-09-23 (phase 2):** per-group manifests are now ADOPTED —
`scripts/suite-shard-legs-heavy.tsv` covers `TEST_GROUP=scripts-heavy` under
the same contract, and the "Per-group manifests" rejected-alternative entry
below records why the earlier deferral stopped holding.

**Amended 2026-09-29 (#9232):** the aggregation horizon, the untimed-label
gap, and the leg-count coupling are all widened:

- **Weights aggregate across the last N green main runs by per-label median**
  (`--runs N`, default 5; `--run` remains the single-run override), not a
  single run's snapshot. Median — not max or mean — so a sustained drift
  moves a weight while a one-run contention spike does not entrench itself.
- **Registered-but-untimed labels are tabled at a floor weight** (median of
  the group's measured labels, else `DEFAULT_SUITE_MS = 60000`) instead of
  hash-falling at effective weight 0; timings-empty input produces an
  all-floor count-balanced manifest with a WARN rather than dying.
- **The generator emits at arbitrary K** via `--legs K` — the consumption
  surface #8231's local parallel scheduler needs. `--write` to a group's
  committed manifest with K != the workflow's declared leg count is refused
  (a committed n-mismatch degrades every leg to positional while reading as
  applied); dry-run and an explicit `--manifest` path accept any K.
- **`suite-durations*.tsv` tables are committed alongside each group's
  manifest** (`label<TAB>ms<TAB>src`, `src` ∈ `measured|floor`,
  label-sorted) — ADR-235 artifacts, the single duration source both
  consumers read: CI regen writes them, the local scheduler repacks from
  them via `--durations` with zero `gh` calls. `src=floor` marks an estimate
  so a later aggregation never launders it into a measurement.

**Amended 2026-10-01 (#9402):** regeneration gains two modes. Routine
suite-add/remove regens run `--incremental` — incumbent rows pin verbatim,
unregistered rows drop, and only newly-registered labels place (least-loaded
leg by incumbent leg loads, priced from the committed durations table; new
labels carry the floor median of measured rows). The durations table
receives only the parity delta needed to keep its label set equal to the
manifest's (the committed keys==keys lint): dropped rows leave, new labels
merge in as `floor`-stamped rows, and every retained row stays
byte-identical — incremental mode stamps no estimates and recomputes no
measurements. The full sticky-LPT `--runs N --write` pass remains, now
explicitly the balance-correction path; an add/remove PR's regen diff is
confined to the changed rows instead of the 10 unrelated moves #9402
measured on a routine refresh.

**Amended 2026-12-21 (#14252, PR-A):** shard prices stay serial.
`scripts/test-all.sh` runs suites in parallel when `SOLEUR_TEST_JOBS` > 1,
and a parallel window inflates every suite's wall time. So a price must
come only from runs where suites ran one at a time.

- **The run mode is stamped.** The `__run_boundary_start__` row of
  `suite-timings.tsv` carries `jobs=<N>`, where N is the effective pool
  width after every fallback (1 when the runner fell back to serial), never
  the requested `SOLEUR_TEST_JOBS`. A file with no stamp is legacy serial:
  no workflow set `SOLEUR_TEST_JOBS` before this amendment.
- **Regen refuses a non-serial price window.** `--write` and
  `--durations-out` exit before opening any output when any timing file in
  the window is not `jobs=1`. A malformed stamp (`jobs=`, non-integer, `0`,
  a non-ASCII digit) counts as not serial. The stamp is parsed in
  `merge_tsv`, which every file passes through from both the fetch path and
  `--timings-dir`. The single refusal is `refuse_non_serial`, which `main()`
  runs over the window's collected stamps before any output opens. A new
  window-loading source must append to `stamps` and set `window_source`, or
  it is unguarded. The stderr line starts `ERROR: refusing to price from a
  non-serial window:`, names each offending run or dir, and gives a remedy
  for its input mode (`--timings-dir`, `--run`, the ci.yml window, or the
  monitor window itself) plus a full `rerun:` command. `--drift-report`
  never refuses: it reports.
- **Every window-loading mode prints `RUN_MODE <group> jobs=<widths>
  source=<ci.yml|main-health-monitor.yml|timings-dir> files=<n>`**, so a
  reader can see which population a number came from.
- **`main-health-monitor.yml` is the serial price source once `ci.yml`
  runs W>1.** Its scripts legs upload `suite-timings-scripts-<k>` and
  `suite-timings-scripts-heavy-<k>` and never set `SOLEUR_TEST_JOBS`. Regen
  reads it with `--workflow main-health-monitor.yml`. A monitor run
  qualifies on its own `test-scripts` and `test-scripts-heavy` jobs (all
  `success`, all artifacts listed and unexpired), not on the whole-run
  conclusion: `test-infra` has kept every whole run red since 2026-12-10.

Rejected alternatives:

- **Adopt W=2 prices.** `DRIFT_TOTAL_PCT = 0.10`, and the #14131 A/B
  measured +18.2% inflation at W=2. Every price would drift past the
  threshold, and more suites would cross the 600 s corpus cap.
- **A serial emitter with no stamp.** Nothing would stop a W=2 window from
  being priced by accident; the stamp is what makes the refusal possible.

Rulings: `knowledge-base/project/specs/archive/*feat-one-shot-14252-test-jobs-2-and-lane-comment-fix/decision-challenges.md`
(R1, C1-C3, S3, D1). The `ci.yml` flip was tried twice and not merged
(ADR-238, amendments of 2026-12-24 and 2026-12-25).

**Amended 2026-12-26 (#14478):** a PR that changes what suites cost may price
from its own branch. The runs the generator fetches by default measured the
code before the PR, so a PR that makes suites faster would land prices for
code it has just replaced.

- **Source.** `workflow_dispatch` runs of one frozen commit S on the PR's
  branch, passed with `--timings-dir`. `ci.yml` and `main-health-monitor.yml`
  both serve, because both run the scripts legs one suite at a time.
- **Window.** The number of runs is fixed and written down before the first
  dispatch: nine for #14478, never fewer than five. Every qualifying run is
  used. The window is closed before any suite price is read, and it is never
  extended because of a refusal. A refusal caused only by runner speed is not
  acknowledged: the suite is made faster and a new window is taken. Every
  suite of a leg shares that leg's runner, and in the nine runs of #14478 the
  median suite of a light leg took 0.74 to 1.27 times its final price, so a
  short window refuses rows that did not grow.
- **Acknowledged growth.** Only a suite that gained coverage may be acknowledged,
  from a list fixed before the first dispatch. `--allow-growth` acknowledges
  every violation in the write, so the refusal is compared with the list first.
- **Checks on each run, made before its prices are read.** Head commit S,
  event `workflow_dispatch`, every light and heavy scripts leg `success`, one
  timing artifact per leg. The window is the first runs that qualify. A run is
  never dropped for being slow.
- **After S** the PR may change only the tables, their ledgers, docs, and the
  selection lists that a new price forces: which suites always run in a local
  `--affected` run, with their count pins and declared edges, and the consumer
  census. They decide where a suite runs, not what it does. Only the suite that
  tests a list may gain cases for it, and it keeps its price from S. Any other
  edit by the PR to a suite, or to a script it tests, voids the window.
- **Merging main after S is allowed.** A suite that main edited keeps its price
  from S, the same lag every re-price has. A suite that main added is priced at
  the floor. The commit that carries the tables names both. If main changed a
  table, take main's table and regenerate from the same runs. That replaces every
  row main priced after S, with the floor when S never ran the suite, also
  where main had an `estimate`. A suite known to be slow needs a new S that has it.
- **The generator does not enforce this.** It checks that a window is serial.
  It does not check the commit or the event of a `--timings-dir`. So the commit
  that carries the tables must name S, the run ids and the generator's output.

The commands are in the runbook `ci-test-scripts-sharding.md`, "Re-price from a
branch".

Rejected alternatives:

- **Price from the default population.** It measured the old code.
- **Price from `pull_request` runs.** Gated batteries decline there unless the
  diff touches them, and a declined suite has no price.
- **Re-price in a second PR after the first lands.** The legs would run
  unbalanced in between, on prices the first PR had made wrong.

**Amended 2026-12-30 (#14990):** a table header holds provenance,
configuration and acknowledgements, never a value that follows from the rows.

- **What changed.** The `default-weight-ms` line is gone from all six tables.
  The default weight is still the median of the `measured` rows, computed on
  every generator run. No script reads the header line.
- **Why.** The median moves when a measured suite is retired or re-priced. The
  generator wrote the current median on every run, so any later PR, also one that
  only adds a suite, could rewrite the line. Two such PRs from different bases
  wrote different values, and the merge conflicted although no row did.
- **What a merge leaves behind.** Two merged branches can carry `floor` rows with
  different prices, and neither has to equal the median of the merged table. The
  merged table is valid when it passes its lint. It is not compared with a
  regenerated one.
- **Enforced.** `scripts-shard-manifest.test.sh` refuses the line in any of the
  six tables. A branch made before this amendment that brings the line back
  deletes it. `regenerate-shard-manifest.test.sh` merges two branches with
  different medians and requires a clean merge.

Rejected alternatives:

- **Put main's line back in every PR.** A manual step on every suite-adding PR,
  for a number nothing reads.
- **A merge driver that recomputes the line.** GitHub's merge queue does not
  run custom drivers, and ADR-235 rules them out.

## Context

ADR-238's carve-out + K=5 cut the worst `test-scripts*` leg from 31–39 min
to 13m50s (run 35840517639). The remainder is positional luck: leg 5/5
carried 797s of suite time against 237s on the best leg because three
network-bound suites happened to land adjacent. Positional round-robin
cannot separate them — membership is registration order, not cost, and the
composition re-drifts on every suite addition.

ADR-238 rejected duration-aware partitioning for two reasons:

1. The shard chokepoint cannot compute it — `_shard_selects` is invoked once
   per streaming registration and never sees the set.
2. A static weights table is a second, driftable copy of the suite registry.

Both objections are about WHERE assignment is computed, not WHETHER it can
be. #8006's own analysis sketched the resolution: move the computation
offline and let the runtime do a lookup.

Meanwhile ADR-235 supplies the artifact rule: a generated file with a
product reader is a product — committed, regenerated on conflict, never
hand-merged. Its cautionary data (rule-metrics.json conflicted on ~every
main landing) constrains the shape: minimal, stable diffs only.

## Decision

1. **Assignment data is generated offline and committed — per group.**
   `scripts/regenerate-shard-manifest.py` merges the `suite-timings-scripts-*`
   artifacts of a chosen green CI run, drops boundary/skip/failed
   rows, filters to the runner's own enumerated registered set, and emits
   `scripts/suite-shard-legs.tsv` via **sticky-LPT**: least-loaded leg wins,
   but a label keeps its incumbent leg when that leg is within 5% of the
   minimum — so each regeneration diffs only what rebalancing requires.
   `--group heavy` repeats the same mechanics over the
   `suite-timings-scripts-heavy-*` artifacts and the `scripts-heavy`
   registered set, writing `scripts/suite-shard-legs-heavy.tsv` with the
   heavy job's own `n` (3). Two files, one parser, one contract — a heavy
   regen never rewrites the light table's insertion-stable surface, and a
   wrong-group label can never land in the wrong file (each run filters to
   its own enumerate).

2. **The runner does a lookup, never a computation.** `_shard_selects`
   gains the registration label and runs two modes: manifest-active (table
   lookup; untabled labels fall back to a deterministic `cksum` hash) and
   positional (the original `ordinal % N`, verbatim). The manifest engages
   only when `SCRIPTS_SHARD` is set, `TEST_GROUP` is `scripts` or
   `scripts-heavy`, and THAT group's file declares `n` equal to the spec's
   N; every other shape degrades to positional. Each group binds its own
   override (`SOLEUR_SHARD_MANIFEST` / `SOLEUR_SHARD_MANIFEST_HEAVY`) with
   identical fail-closed semantics. Malformed, duplicated, or out-of-range
   tables exit 2 at parse; absent/stale/n-mismatched tables degrade with a
   stderr notice — coverage is a property of the registration walk, never
   of the table.

3. **Insertions are stable by construction.** A new suite is not in the
   table, so it hash-falls-back to a leg no other suite moved off; the
   committed diff shows exactly which assignments a refresh moved and why.

4. **The guard stays mechanism-agnostic; a lint owns table hygiene.**
   `scripts-shard-totality.test.sh` still unions independently-enumerated
   legs against the independently-derived reference — it does not know or
   care how legs were chosen. The new `scripts-shard-manifest.test.sh`
   asserts the table's contract: `n` equals ci.yml's declared leg count,
   legs in range, no duplicates, labels ⊆ registered (strict — a phantom is
   a stale-table defect the runtime deliberately tolerates), every leg
   pinned. Six new mutation rows score the fallback contract: absent label
   covered, phantom inert, empty table total, untabled labels on distinct
   legs, dropped label argument refused, skip/run label parity.

5. **Refresh is manual and named.** The repo convention for generated
   artifacts is an explicit `--write` command plus drift *detection*, not
   scheduled auto-commit (stale-bot-PR learning). Regenerate on leg skew or
   when the ⊆ lint/N-pin reds; a merge conflict on the TSV resolves by
   regeneration, not hand-merge.

6. **Routine add/remove regen is `--incremental`; full sticky-LPT is the
   balance-correction path.** `--incremental` builds the output set as
   {incumbent rows whose label is still registered, leg pinned verbatim} ∪
   {registered labels absent from incumbent → least-loaded leg under
   incumbent leg loads priced from the committed durations table}; a pinned
   leg outside 1..n is refused, an empty incumbent falls back to full floor
   assignment with a WARN, and `--run/--runs/--timings-dir` are refused as
   contradictory inputs. New labels carry `floor_ms` (median of the table's
   measured rows, else `DEFAULT_SUITE_MS`) — no timing fetch exists for a
   suite that has never run. The durations table receives only the delta
   rows needed to keep the two tables' label sets equal (drop unregistered,
   add `floor`-stamped rows for new labels; measured rows byte-identical) —
   no re-measurement in incremental mode. (A few named `floor` rows may be
   priced through its `--durations` seed: ADR-242, amendment 2026-12-31.) Sticky-LPT's
   within-epsilon repinning remains correct for correcting drift — it is
   simply no longer the tool for membership changes.

## Consequences

- Predicted light-leg load: ~449s each vs measured 237–797s positional —
  worst `test-scripts` leg ~9 min including setup (vs 13m50s).
- `SOLEUR_SHARD_MANIFEST` / `SOLEUR_SHARD_MANIFEST_HEAVY` are test/debug
  seams (`off` disables; set-but-empty, non-absolute, or missing paths all
  exit 2); each is consumed and unset with `SCRIPTS_SHARD` so fixture paths
  cannot reach nested runners.
- Manifest-mode assignment is collation-INDEPENDENT — the LC_COLLATE caveat
  that made positional membership non-portable no longer applies to tabled
  or hashed labels.
- The `test-scripts-heavy` job now runs duration-aware too (phase-2
  amendment): its own `n=3` table engages only when the manifest's n
  equals `_SHARD_N`; without the file it degrades to positional exactly
  like the light group.
- A K bump on `test-scripts` without a regen degrades quietly at runtime
  but reds the lint's n-pin — fail-safe at runtime, loud in CI.

## Rejected alternatives

- **Runtime LPT in `_shard_selects`.** Still rejected (ADR-238): the
  chokepoint sees one registration at a time and cannot know the set, and
  an order-dependent global re-optimization would move arbitrary labels on
  every insertion. The manifest is the offline form of the same algorithm,
  minus both defects.
- **Hash-of-path for everything (no table).** ~24 registrations name no
  bash path at all, and a pure hash scatters adjacent slow suites onto the
  same leg with no recovery path.
- **Auto-committed refresh workflow.** Rejected per the scheduled-PR
  learnings: bot diffs go stale and encode drift; detection-and-file is the
  house pattern.
- **Full rebalance on every add/remove.** Rejected 2026-10-01 (#9402):
  sticky-LPT's 5%-of-mean epsilon pins only *nearly-optimal* incumbents, so
  a routine suite-addition regen still re-seated 10 unrelated suites in one
  diff — pure review noise on an unrelated PR, and every moved row is
  generated-artifact conflict surface on each sibling PR per ADR-235. The
  incremental row-pinning contract keeps the membership diff exact; drift
  correction remains available as the explicit `--runs N --write` pass.
- ~~**Per-group manifests (heavy included).**~~ **ADOPTED in the 2026-09-23
  amendment.** The original rejection rested on "3 suites / 3 legs is
  already optimal", which confused the PARTITION's shape with the
  ASSIGNMENT's provenance: positional was optimal only by ordinal luck,
  the heavy leg measured 8m32s against a 6m42s sibling, and the
  registration-order dependence re-rolls the split on the next heavy
  suite. Separate files (not an n-keyed section in one file) preserve the
  light table's insertion stability — a heavy regen diffs zero light rows —
  and keep one uniform parse contract per file rather than teaching the
  loader a second grammar.
