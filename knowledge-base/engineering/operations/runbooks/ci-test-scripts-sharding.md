---
title: "Runbook: test-scripts sharding — leg composition, re-derivation, and runner-availability data"
category: observability
tags: [ci, test-sharding, timings, fail-closed]
date: 2026-09-22
triggers: []
---

# Runbook: test-scripts sharding

**TL;DR:** `test-scripts` leg membership comes from the committed manifest
`scripts/suite-shard-legs.tsv` — a sticky-LPT assignment regenerated from CI
timing artifacts (ADR-240). The runner only looks labels up; labels the
table does not know hash onto a leg deterministically, and an absent/stale/
n-mismatched table degrades to the old positional round-robin — coverage
never depends on the table. The four heavy suites live in the dedicated
`test-scripts-heavy` matrix (#8006) with their own manifest
`scripts/suite-shard-legs-heavy.tsv` under the identical contract; the
light group runs K=13. Regenerate the manifests when legs skew or when
`scripts-shard-manifest.test.sh` reds. For a suite add/remove use
`python3 scripts/regenerate-shard-manifest.py --incremental --write`
(`--group heavy` for the heavy table) — incumbent rows pin verbatim and only
newly-registered labels place, so the diff stays confined to the changed
rows; for leg-balance corrections use the full
`python3 scripts/regenerate-shard-manifest.py --run <green-ci-run> --write`.

## Current topology (post-#8006 phase 2, duration-aware)

| Job | Legs | Contents | Worst leg |
|---|---|---|---|
| `test-scripts` | K=13 | light `scripts` group, manifest lookup + hash fallback | read the committed `scripts/suite-shard-legs.tsv` totals — per-leg predicted suite time drifts with every regen (the ~9.5-min figure once written here measured 54.9 min on the worst leg by #11562). Post-#11562 the atomic mega-suites register as `--rows` arms: `scripts/test-all-affected-{a,b,c,d}` (DECLARED_TOTAL=38 → 1-13/14-32/33-35/36-38); the orphan-suite battery is two `--rows` halves (Measured history 2026-09-26). The replay triple's arms retired with S4 on 2026-11-09. |
| `test-scripts-heavy` | K=2 | heavy manifest lookup + hash fallback | add up `scripts/suite-durations-heavy.tsv` per leg (slowest leg ≈ 8.0 min + setup on 2026-12-28 medians) |
| `shard-totality-mutations` | 3 | battery rows split `--rows 1-14` / `15-28` / `29-42` | ~6 min each + setup |

Heavy legs (manifest-assigned, sticky-LPT over measured durations):
`1/2` → `.github/scripts/test/run-all.sh` + `scripts/battery-tag-authorship-mutations`,
`2/2` → `tests/scripts/registry-gate-mutation-battery` + `scripts/jump-flip-preflight`
(the last one moved from the light group by #12867 PR 2: then ~8.5 min, too slow for the ratchet
lane). If `want_scripts_heavy` gains a
registration the untabled label hash-falls onto a leg — total but
unbalanced until a regen; widen the matrix deliberately, and let
`scripts-shard-totality.test.sh` prove the union still covers the
reference set.

## The manifests: `suite-shard-legs{,-heavy}.tsv`

Generated data (ADR-235 product artifact — committed). Header carries `n`
(the leg count of the matrix it was generated for) plus provenance
(`generated-from-run`, `generated-at`, `generator`); rows are
`label<TAB>leg`, sorted by label so refreshes diff minimally. Two files,
one format, one parser: `suite-shard-legs.tsv` serves `TEST_GROUP=scripts`,
`suite-shard-legs-heavy.tsv` serves `TEST_GROUP=scripts-heavy`. Separate
files keep a heavy regen from rewriting the light table's
insertion-stable surface (ADR-240 amendment).

**Runtime engagement is narrow.** The runner uses the group's table only
when all of: `SCRIPTS_SHARD` set, `TEST_GROUP` is `scripts` or
`scripts-heavy`, that group's `n` == the spec's N. Anything else — absent
file, an unrelated group, a K bump pending regen — takes the positional
path with a stderr notice. Malformed rows, duplicate labels, or
out-of-range legs exit 2 at parse. `SOLEUR_SHARD_MANIFEST` /
`SOLEUR_SHARD_MANIFEST_HEAVY` override the paths for tests (`off`
disables; set-but-empty, relative, or missing paths all exit 2). The
lookup is parallel indexed arrays scanned with literal `==` — a packed
`"|label=leg|"` string searched by glob was measured at 6+ CPU-minutes
per enumerate (glob backtracking); if the structure is ever revisited,
benchmark the lookup, not the parse.

**Regeneration.**

```bash
# Routine add/remove regen (#9402): incumbent rows pin verbatim, unregistered
# rows drop, registered-but-untabled labels deal onto least-loaded legs priced
# from the committed durations table (floor = median of measured rows). No
# timing fetch; the durations table takes only the parity delta (stale rows
# out, new labels in at floor with src=floor; measured rows byte-identical) —
# the manifest diff is exactly the added/removed rows. Refuses
# --run/--runs/--timings-dir/--event.
python3 scripts/regenerate-shard-manifest.py --incremental --write
python3 scripts/regenerate-shard-manifest.py --group heavy --incremental --write
# Full regen — the balance-correction path; median over up to 5 most recent
# artifact-bearing green merge_group runs of ci.yml (scanning up to max(4*N, 20)
# candidates to skip docs-only runs; the ci.yml groups default --event to
# merge_group: only queue runs carry the full required battery — push runs on
# main are selection-reduced and ship no suite-timings artifacts. Override
# with --event {auto,push,merge_group}; infra-validation keeps its
# main-branch population). This is the only mode that rebalances incumbents
# and the only one that re-aggregates the durations tables from fresh
# measurements. A committed --write whose sample contains ZERO measured rows
# is refused (exit 2) — pass --allow-all-floor only when an all-floor rewrite
# is genuinely intended.
python3 scripts/regenerate-shard-manifest.py --runs 5 --write
python3 scripts/regenerate-shard-manifest.py --run <green-ci-run-id> --write   # single-run override
python3 scripts/regenerate-shard-manifest.py --group heavy --runs 5 --write
# Changing K itself is a bigger sweep than the matrix literal: grep the repo
# for RESTATED copies of the count (`eight legs`, `K=8`, `range(8)`, `x8`,
# `legs=18`, `/18`, `scripts-7`-adjacent lists) across workflows, tests,
# fixture censuses (EXPECTED_LEGS and its mirrors), and this file — a guard
# that restates the count stays green on the stale value (#12964 review).
# With --timings-dir (offline inputs) re-list the newest green merge_group runs right
# before --write and require "0 at floor" in the dry-run summary: a suite that
# landed after your staged runs is priced at the floor until a run carries its
# timing, and the leg it shares then looks lighter than it is (#9449). One
# exception: a branch-priced window cannot take newer runs, so a suite that
# reached main after its commit stays at the floor and the commit names it (see
# "Re-price from a branch" below).
# INFRA (#8736): the infra table lives at apps/web-platform/infra/suite-shard-legs.tsv.
# Its runs are green infra-validation.yml runs on main (the suite-timings-infra-N
# artifacts — paths-filtered, so many green runs contribute nothing). --runs N
# scans up to max(4*N, 20) candidate green runs newest-first, skips artifact-less
# runs with a WARN, and stops as soon as N artifact-bearing runs are collected (#14042).
python3 scripts/regenerate-shard-manifest.py --group infra --runs 5 --write
```

Without `--write` it prints predicted per-leg totals and the incumbent diff.
`--runs N` (default 5, must be >= 1) scans up to `max(4*N, 20)` recent green runs in the
resolved `--event` population (merge_group for the ci.yml groups, main-branch
runs for infra) to aggregate up to N artifact-bearing runs by
**median** per label — a sustained drift moves a weight, a one-run contention
spike does not; `--timings-dir` (repeatable — one run per dir) reads local
`suite-timings.tsv` files instead. Sticky-LPT keeps incumbent legs within 5%
of optimal, so each refresh moves only what balance requires — but "what
balance requires" still re-seats drifted rows, which is why a suite-add PR's
regen once moved 10 unrelated suites (#9402). `--incremental` exists for the
add/remove case precisely to avoid that churn; it never rebalances, so a
suite that lands on a crowded leg stays put until the next full regen —
reach for `--runs 5 --write` when leg balance, not membership, is the
problem.

**Serial-only pricing (#14252, ADR-240 amendment 2026-12-21).** Prices come
only from serial runs. `scripts/test-all.sh` stamps the effective pool width
on the start boundary row of every `suite-timings.tsv`
(`__run_boundary_start__ ... jobs=<N>`; `1` on any serial fallback; an
unstamped file is legacy serial). Regen parses the stamp in `merge_tsv`;
`refuse_non_serial` in `main()` refuses `--write` and `--durations-out` before
opening any output when any file in the window is not `jobs=1` (a malformed
`jobs=`, `jobs=x`, `jobs=0` or a non-ASCII digit also refuses). The message
starts `ERROR: refusing to price from a non-serial window:`, lists each run id
or dir with its `jobs=` value, and ends with a `rerun:` line holding the full
command for the input mode used. Remedies:

- `--timings-dir`: drop the non-serial dirs; if none is serial, fetch the
  monitor instead.
- `--run <id>`: `--run` wins over `--workflow`, so drop `--run` (or pass a
  monitor run id).
- ci.yml fetch: re-run with `--workflow main-health-monitor.yml`.
- Monitor fetch already: no flag fixes it. Dispatch a fresh serial run
  (`gh workflow run main-health-monitor.yml --ref main -f dry_run=true`), wait
  for its scripts legs to succeed, then re-run.

- Monitor as source: the monitor's
  `test-scripts` and `test-scripts-heavy` legs upload the same artifact names
  as ci.yml (`suite-timings-scripts-<k>`, `suite-timings-scripts-heavy-<k>`)
  and never set `SOLEUR_TEST_JOBS`. Under that workflow `--event auto` means
  `--branch main --event workflow_dispatch`; `--event merge_group` or `push`
  is refused. A monitor run qualifies when every scripts leg concluded
  `success` and all its artifacts are listed and unexpired; the whole-run
  conclusion is ignored (`test-infra` has kept it red since 2026-12-10).
  Every leg of the CURRENT matrix must be there, so after a leg-count change no
  older monitor run qualifies: wait for its next run, or dispatch one as above.
  `--workflow` is refused with `--group infra`, `--incremental` and
  `--drift-report`.
- `--timings-dir`: pass serial dirs only. Same-named artifacts of the two
  workflows are told apart only by run id, so record the run id with each
  dir. Never pass the `ab-14131-*` A/B dirs: they ran at W=2 before the stamp
  existed and read as legacy serial.

Every window-loading mode prints `RUN_MODE <group> jobs=<widths>
source=<ci.yml|main-health-monitor.yml|timings-dir> files=<n>` (stdout for
`--drift-report`, stderr otherwise). `--drift-report` never refuses. Once
ci.yml runs W>1, every full regen must pass `--workflow
main-health-monitor.yml`; until then the newest merge_group runs stay serial
and priceable. The flip was tried twice and not merged (ADR-238, amendments of
2026-12-24 and 2026-12-25); the amendment of 2027-01-01 holds the third trial and
its result.

**Lane derivation (#14252).** A suite derives `lock:test-all` only when
`test-all.sh` appears on a line that is not a full-line `#` comment
(`^[[:space:]]*#`). "Auto-globbed by test-all.sh" notes no longer serialize a
suite. The other three signals (`repo:index`, `cpu:pool`, `artifact:_site`)
still match comments. If `--census-check` goes over budget, move the
`test-all.sh` mention off a code line or move the heaviest row to `exclude`
with `cost: <ms> ms`; never raise `CENSUS_WALL_MS`.

**Floor rule (#9232).** A registered label absent from every timing input is
still tabled — at `floor_ms`, the median of the group's measured labels, or
`DEFAULT_SUITE_MS = 60000` when nothing measured at all (an all-floor,
count-balanced manifest with a WARN). One bound: a *committed* `--write`
whose sample carries zero `src=measured` rows refuses outright — an all-floor
rewrite of committed prices was exactly what a battery-less `--runs` sample
produced; `--allow-all-floor` acknowledges the intent (redirected emissions
stay ungated — fixtures and local packs). Floor rows carry
`src=floor` in the durations table so a later aggregation re-derives the
estimate rather than entrenching it as a measurement.

**The durations tables.** The same `--write` emits `suite-durations.tsv`
(light), `suite-durations-heavy.tsv`, and `apps/web-platform/infra/
suite-durations.tsv` — `label<TAB>ms<TAB>src` rows, label-sorted, the single
duration source both consumers read. `--durations <path>` repacks from a
table instead of fetching; `--durations-out <path>` redirects the write.

**Arbitrary-K emission (`--legs K`, #8231).** The packing can be emitted at
any leg count for offline consumers — the local parallel scheduler packs W
host-chosen workers from the committed table with zero `gh` calls:

```bash
python3 scripts/regenerate-shard-manifest.py \
  --durations scripts/suite-durations.tsv --legs "$W" \
  --manifest "$WORK/local-legs.tsv" --write
# then W workers, each: SCRIPTS_SHARD=k/W \
#   SOLEUR_SHARD_MANIFEST="$WORK/local-legs.tsv" bash scripts/test-all.sh scripts
```

`--write` to the group's *committed* manifest with K != the workflow's
declared leg count is refused (exit 2) — a committed n-mismatch degrades
every leg to positional while reading as applied. Dry-run or an explicit
`--manifest` path is the sanctioned K-simulation surface.

Regenerate when:

- a suite was added, removed, or renamed → `--incremental --write` (pins all
  incumbent rows, drops the phantom, tables the new label — the diff is
  exactly the membership change),
- `scripts-shard-manifest.test.sh` reds (n drift, phantom rows, malformed —
  the same lint now covers the durations tables: well-formed rows, `src`
  enum, keys == sibling manifest keys),
- the `suite-timings-*` artifacts show one `test-scripts*` leg drifting well
  past its peers → the full `--runs 5 --write` rebalance (the
  `ci-leg-balance-9232` soak probe passed and closed its tracker on
  2026-09-30, so nothing sweeps this daily any more; run the dry-run by hand),

**Merge conflict on a TSV → follow section 3.2b of the merge-pr skill** (main's
copy of both tables, then the manifest's `# regen:` command; no `gh`, no run
id). Do not run a full `--runs` regeneration for a conflict: it re-prices every
row and then conflicts with every other open PR that touches the tables. When
the branch is itself a re-price, repeat the re-price on the merged tree. If
`scripts-shard-manifest.test.sh` names a `# default-weight-ms=` line, an older
branch brought it back: delete the line.

### Re-price one row from merge_group medians (#12780)

Use this to re-price ONE existing `src=measured` row of `scripts/suite-durations.tsv` or
`scripts/suite-durations-heavy.tsv` to its CI `merge_group` median, ms field only. Every
generator pricing mode re-aggregates the whole table, and `--incremental` fetches no timings,
so a one-row re-price is a hand edit. Why that edit is sanctioned, and its bounds: ADR-242,
amendment 2026-11-26. Precedent: #12419 (replay-a, `measured` 1033094 → 160004 ms from three
green merge_group runs; it predates this recipe and ran no drift gate).

Out of bounds for this recipe, use the generator instead: adding a row, turning a `floor` or
`estimate` row into `measured`, and any re-price whose gate violations name another label. For a
few named `floor` rows of the light table, see "Price named floor rows" below. The
infra table (`apps/web-platform/infra/suite-durations.tsv`) is out of scope too; its re-measure
path is in `run-registered-suites.sh` beside its bound.

**Heavy table.** The commands below are for the light table. For
`scripts/suite-durations-heavy.tsv`, change every step: download `-p 'suite-timings-scripts-heavy-*'`,
read per-run values from `suite-timings-scripts-heavy-[0-9]*`, copy
`scripts/suite-shard-legs-heavy.tsv` wherever the light legs file is copied, use
`scripts/suite-durations-heavy.tsv` wherever the light table is named (including the `git show`
in step 3), and pass `--group heavy` to every generator call in steps 1, 3 and 4. Leaving out
`--group heavy` is not harmless: step 3 then gates the light set and passes a heavy edit it
should refuse, and step 4 rewrites the committed light manifest and writes light labels into the
heavy table.

1. **Measure in scratch.** List green merge_group runs, download each run's timings into its own
   dir, and keep the newest 5 that received artifacts (at least 3; artifacts live 14 days). Then
   let the generator take the median, writing to scratch only, and read the one row by exact
   label (repeat `--timings-dir` once per kept run). Later steps reuse `$WORK`; if your shell
   does not keep variables between commands, re-set `WORK=<the printed path>` first.

   ```bash
   WORK="$(mktemp -d)"; echo "$WORK"
   gh run list -R jikig-ai/soleur --workflow ci.yml --event merge_group \
     --status success -L 100 --json databaseId --jq '.[].databaseId'
   # per run id, newest first:
   gh run download <id> -R jikig-ai/soleur -p 'suite-timings-scripts-*' -D "$WORK/r<id>"
   cp scripts/suite-shard-legs.tsv "$WORK/legs.tsv"
   python3 scripts/regenerate-shard-manifest.py \
     --timings-dir "$WORK/r<id1>" --timings-dir "$WORK/r<id2>" --timings-dir "$WORK/r<id3>" \
     --manifest "$WORK/legs.tsv" --durations-out "$WORK/fresh.tsv" --write
   awk -F'\t' -v l='<label>' '$1 == l' "$WORK/fresh.tsv"
   # per-run values (max across legs, failed and skipped rows dropped; 0 = not timed):
   for d in "$WORK"/r*; do
     printf '%s\t' "${d##*/r}"
     cat "$d"/suite-timings-scripts-[0-9]*/suite-timings.tsv | awk -F'\t' -v l='<label>' \
       '$1 == l && $3 !~ /^(FAIL|KILLED|TRIPWIRE|skip=)/ { if ($2 + 0 > m) m = $2 + 0 } END { print m + 0 }'
   done
   ```

   Go on only if the `fresh.tsv` row's third field is `measured` and the per-run list shows a
   non-zero value in at least 3 kept runs. Otherwise stop: the runs carry no measurement for
   this label, and the row's value would be a floor. Take the median from the generator, not
   by hand.

2. **Edit the one row.** In the committed table, replace only the ms field of
   `<label><TAB><ms><TAB>measured` with the median from step 1. Leave the label, `src`, row
   order, headers and every other row as they are. Then confirm the edited row is the measured
   one: `diff <(awk -F'\t' -v l='<label>' '$1 == l' "$WORK/fresh.tsv") <(awk -F'\t' -v l='<label>' '$1 == l' scripts/suite-durations.tsv)`
   must print nothing. The gate in step 3 bounds growth only; a decrease of any size passes it.

3. **Gate it (required, scratch only).**

   ```bash
   : "${WORK:?set WORK to the step 1 path}"
   git show "$(git merge-base HEAD origin/main)":scripts/suite-durations.tsv > "$WORK/base.tsv"
   cp scripts/suite-shard-legs.tsv "$WORK/gate-legs.tsv"
   python3 scripts/regenerate-shard-manifest.py --incremental \
     --durations scripts/suite-durations.tsv --baseline-durations "$WORK/base.tsv" \
     --manifest "$WORK/gate-legs.tsv" --durations-out "$WORK/gate-out.tsv" --write
   ```

   Exit 0 with `0 moved` means accepted. The gate refuses (exit 2, `weight drift refusal`) a row
   that grows more than 1.5x and by more than 10000 ms, or a total measured growth above 10
   percent. If it refuses, read each violation line it prints. Go on only if every line is
   about the row you re-seated (its `per-suite drift '<label>'` line and/or the
   `total measured weight` line when only your row changed), and then run step 4 with
   `--allow-growth` so the generator writes the `# growth-acked=` stamp into the in-tree table
   (never type the stamp by hand). Paste the violation lines into the commit message next to the
   run ids. If any line names another label, stop: this recipe does not acknowledge that
   growth, so use the full `--timings-dir … --write` regen instead.

4. **Refresh the provenance headers in the tree.** This committed write runs the same drift gate
   against the merge-base:

   ```bash
   python3 scripts/regenerate-shard-manifest.py --incremental \
     --durations scripts/suite-durations.tsv --write   # add --allow-growth on the step 3 refusal path
   ```

   Without `--allow-growth` it must print `already in parity — untouched` for the durations
   table and `0 moved`. The manifest diff is header lines only: `generated-from-run(s)`, and only
   if the manifest last came from a full regen (`--incremental` keeps `generated-at`). The table's
   own headers stay as they were, so its `generated-from-runs` no longer covers the re-seated
   row; that is why the run ids go in the commit message. With
   `--allow-growth` it prints `wrote scripts/suite-durations.tsv (parity delta: +0 floor row(s),
   -0 stale row(s); …)` and `drift gate: N violation(s) acknowledged (--allow-growth)` instead
   (N = the violation lines from step 3), and the table's `# growth-acked=` line changes too
   (the new stamp replaces any existing one). A repeat run without `--allow-growth`, on a table that
   already carries that stamp, also prints `wrote` (with `acknowledged (recorded ack)`), not
   `already in parity`; it changes nothing in the table.

5. **Verify and commit.** Run the table's consumers, at least
   `bash plugins/soleur/test/scripts-shard-manifest.test.sh`,
   `bash scripts/test-all-corpus-weight-budget.test.sh` and
   `bash scripts/test-all-fast-tier-budget.test.sh`
   (`git grep -l 'suite-durations' -- '*.test.sh'` lists the rest, `scripts/followthroughs/`
   included). A consumer can pin a number summed from several rows, which no grep for the old
   value finds, so run them all. Replace such a pin with an oracle derived from the tables, not a
   new literal; see
   `knowledge-base/project/learnings/2026-12-21-a-test-pin-copied-from-a-priced-table-and-the-three-oracles-it-took-to-replace-it.md`. A
   price that crosses the 600000 ms per-suite cap, or makes a `scripts/suite-weight-exemptions.tsv`
   row stale, reconciles that ledger in the same commit (#12419 deleted one). Commit the row, the
   manifest header lines and, on the `--allow-growth` path, the table's changed header lines
   together. The commit message carries the run ids, the step 1 per-run values and step 4's
   stdout (its `drift gate:` lines and its `already in parity` or `wrote` line). Nothing in CI
   re-runs the gate, so that pasted output is the reviewer's evidence that step 4 ran on the
   edited table.

### Price named floor rows (#14480)

Use this to turn a few named `floor` rows of the light table into `measured` ones without a full
regen, which would re-price every row and move legs. The generator writes the table; you never type
a price. Bounds and reasons: ADR-242, amendment 2026-12-31.

1. Merge main and commit your other work first: the block refuses if either light file differs from `HEAD`.
2. Do the listing and the downloads of step 1 of the one-row recipe, for the newest five green runs that carry
   artifacts. Only those five may be under `$WORK/r*`: the block prices from every directory there. Write the
   exact labels, one per line, to `$WORK/labels`.
3. Run the block. It prints each label's per-run values and its price, the median of the non-zero values. It
   refuses a label with fewer than three timed runs, one whose generator price is not that median, and one that is not
   a `floor` row. It writes nothing if a leg would move or a row would come or go.

```bash
: "${WORK:?set WORK to the step 1 path}"; T=scripts/suite-durations.tsv; M=scripts/suite-shard-legs.tsv
clean() { git diff --quiet HEAD -- "$T" "$M" || { echo "REFUSED: $T or $M differs from HEAD"; return 1; }; }
fresh() {   # price from exactly the runs that seed counts
  local d dirs=()
  for d in "$WORK"/r*/; do dirs+=(--timings-dir "$d"); done
  cp "$M" "$WORK/legs.tsv" &&
    python3 scripts/regenerate-shard-manifest.py "${dirs[@]}" --manifest "$WORK/legs.tsv" \
      --durations-out "$WORK/fresh.tsv" --write > "$WORK/fresh.out" || { echo "REFUSED: no timings pass"; return 1; }
}
seed() {
  local l n d v vals p m
  while IFS= read -r l || [ -n "$l" ]; do   # the last line may lack a newline
    n=0; vals=
    for d in "$WORK"/r*/; do   # the same row filter as step 1 and the generator's own merge
      v="$(cat "$d"/suite-timings-scripts-[0-9]*/suite-timings.tsv | awk -F'\t' -v l="$l" \
        '$1 == l && $3 !~ /^(FAIL|KILLED|TRIPWIRE|skip=)/ { if ($2 + 0 > m) m = $2 + 0 } END { print m + 0 }')"
      vals="$vals $v"; [ "$v" -gt 0 ] && n=$((n + 1))
    done
    p="$(awk -F'\t' -v l="$l" '$1 == l { print $2, $3 }' "$WORK/fresh.tsv")"; echo "$l:$vals -> $p"
    [ "$n" -ge 3 ] || { echo "REFUSED: $l has $n timed runs, need 3"; return 1; }
    m="$(tr ' ' '\n' <<<"$vals" | awk '$1 + 0 > 0' | sort -n |
      awk '{ a[NR] = $1 } END { print NR % 2 ? a[(NR + 1) / 2] : int((a[NR / 2] + a[NR / 2 + 1]) / 2) }')"
    [ "$p" = "$m measured" ] || { echo "REFUSED: $l: the printed values give $m measured"; return 1; }
  done < "$WORK/labels"
  awk -F'\t' '
    FILENAME == ARGV[1] { if (!($1 in want)) { want[$1]; n++ }; next }
    FILENAME == ARGV[2] { if (($1 in want) && $3 == "measured") fresh[$1] = $0; next }
    ($1 in want) && $3 == "floor" && ($1 in fresh) { print fresh[$1]; hit++; next }
    { print }
    END { exit !(n > 0 && hit == n) }' "$WORK/labels" "$WORK/fresh.tsv" "$T" > "$WORK/seed.tsv" ||
    { echo "REFUSED: a label is absent, not a floor row, or not measured in fresh.tsv"; return 1; }
}
gen() { python3 scripts/regenerate-shard-manifest.py --incremental --durations "$WORK/seed.tsv" --durations-out "$T" "$@"; }
check() {   # the dry run prints both lines and writes nothing
  gen > "$WORK/dry.txt" && grep -qF 'durations delta: +0 floor row(s), -0 stale row(s)' "$WORK/dry.txt" &&
    grep -qF 'vs incumbent: 0 moved, 0 new, 0 no longer registered' "$WORK/dry.txt" ||
    { grep -E '^(durations delta|vs incumbent):' "$WORK/dry.txt"; echo "REFUSED: nothing written"; return 1; }
}
clean && fresh && seed && check && clean && gen --write && git diff -U0 HEAD -- "$T" "$M"
```

Never pass `--allow-growth` here; a refusal ends the recipe. The drift gate exempts `floor` → `measured`
rows per suite (they still count toward its 10% total), so nothing before the merge catches a
wrong price, and the shard-balance watch reports only large errors after it. The diff at the end
must show your labels and otherwise only header lines, such as `generated-from-run(s)` in the manifest. The
block writes the two files one after the other: if the write itself fails, `git checkout HEAD --` both of them.
Commit what changed. The message carries the run ids, the lines the block prints for each label and the generator's
output, pasted and not retyped: nothing in CI runs it again. The table's `generated-from-runs` header does not cover
these rows. Then run the consumers in step 5 of the one-row recipe.

### Re-price from a branch (ADR-240, #14478)

Use this when the PR itself changes what suites cost. The runs `--runs 5` fetches
measured the code before the PR. The rules and their reasons are in ADR-240,
"Amended 2026-12-26 (#14478)". The steps:

1. Commit two things: the number of runs (nine for #14478, never fewer than five) and
   the list of suites whose growth may be acknowledged. Only a suite that gained
   coverage may be on the list.
2. Finish every suite edit **and the code review**, merge main and push. That commit is
   **S**. A review fix to a priced suite, or a script it tests, after S voids the window: it
   cost #14478 nine runs. Keep the PR a draft with auto-merge off, and push nothing until the window is
   full, review attestation commits included: a dispatch runs the branch head.
3. Dispatch one run per workflow at a time. `ci.yml` groups dispatches by commit and
   the monitor has one dry-run group for all branches, so a third run cancels the
   pending one:

   ```bash
   gh workflow run ci.yml -R jikig-ai/soleur --ref <branch>
   gh run list -R jikig-ai/soleur --workflow main-health-monitor.yml -L 5 --json databaseId,status,headBranch
   gh workflow run main-health-monitor.yml -R jikig-ai/soleur --ref <branch> -f dry_run=true
   ```

4. Qualify each run before reading a price: head commit S, event `workflow_dispatch`,
   every light and heavy scripts leg `success`, one timing file per leg. Never drop a
   run for being slow.

   ```bash
   W="$(mktemp -d)"   # once; keep it for step 5
   gh api repos/jikig-ai/soleur/actions/runs/$RUN -q '[.head_sha,.event]|@tsv'
   gh api "repos/jikig-ai/soleur/actions/runs/$RUN/jobs?per_page=100" --paginate \
     -q '.jobs[]|select(.name|test("^test-scripts"))|[.name,.conclusion]|@tsv'
   gh run download $RUN -R jikig-ai/soleur -p 'suite-timings-scripts-*' -D "$W/r$RUN"
   find "$W/r$RUN" -name suite-timings.tsv | wc -l   # one per leg
   ```

5. Merge main, commit the merge, then regenerate. The merge comes first because the gate
   compares with the merge base of `origin/main`. `--allow-growth` acknowledges every
   violation in that write, so compare the refusal with the list first. A refused
   `--write` leaves the tables untouched.

   ```bash
   DIRS=(); for r in <run ids>; do DIRS+=(--timings-dir "$W/r$r"); done
   LISTED="'(<label regex>|<label regex>)':"   # the list from step 1, as labels from column 1 of the durations table
   undo() { git checkout HEAD -- scripts/suite-durations.tsv scripts/suite-shard-legs.tsv scripts/suite-durations-heavy.tsv scripts/suite-shard-legs-heavy.tsv; exit 1; }
   python3 scripts/regenerate-shard-manifest.py --group heavy "${DIRS[@]}" --write || undo
   python3 scripts/regenerate-shard-manifest.py "${DIRS[@]}" --write 2>"$W/refusal.txt"; rc=$?
   cat "$W/refusal.txt"
   if [ "$rc" -eq 2 ] && grep -q 'weight drift refusal' "$W/refusal.txt" &&
      ! grep -E 'per-suite drift|total measured weight' "$W/refusal.txt" | grep -qvE "$LISTED"; then
     python3 scripts/regenerate-shard-manifest.py "${DIRS[@]}" --allow-growth --write || undo
   elif [ "$rc" -ne 0 ]; then undo
   fi
   ```

   Copy each label exactly. Most end in `.test.sh`, but some do not: `scripts/lint-encryption-posture`.
   `cut -f1 scripts/suite-durations.tsv | grep -xE '<label regex>'` must print it. Correcting a
   spelling in `LISTED` is not extending the list. If the heavy write is refused for a listed suite,
   run it with the same check on its refusal.

   A refusal that names any other suite, or the total weight: make that suite faster, then take a new S
   and a new window. Do not add runs, drop runs or extend the list.
6. Before marking the PR ready, and again just before arming, list the other open PRs that
   edit a `scripts/` shard table (`pr-overlap-preflight.sh` skips them as generated noise):

   ```bash
   gh pr list -R jikig-ai/soleur --state open -L 200 --json number,autoMergeRequest,files \
     -q '.[]|select(any(.files[];.path|test("^scripts/suite-(durations|shard-legs)")))|[.number,(.autoMergeRequest!=null)]|@tsv'
   ```

   The list includes this PR. A queued PR prints `false`, because GitHub clears the field when the
   PR enters the queue. So for each `false` read its queue state (keep the flag: without it the
   script syncs a branch):

   ```bash
   bash plugins/soleur/scripts/sync-pr-behind.sh <N> --queue-state
   ```

   One that is armed (`true`) or `queued` goes first: do step 5 after it lands.
   Comment on each of the others that this PR arms first and that they rebuild their rows afterwards. With no
   reply, arm; a later PR takes main's tables.
   If main changes a shard table before the PR lands, take main's tables, commit the
   merge and repeat step 5 on the same runs. Never merge the tables by hand. The write
   replaces every row that main priced after S, with the floor when S never ran that
   suite: name those rows in the commit. The generator prints only the ones that went from
   `measured` to the floor, so list them with
   `git fetch origin main && git diff <S>...origin/main -- scripts/suite-durations.tsv scripts/suite-durations-heavy.tsv`.
   Use three dots: two would also list every row this PR priced.
   An `estimate` row is replaced too, and the legs are packed with the floor price. If the
   suite is known to be slow, take a new S that has it.
7. After landing, do not re-price from `merge_group` runs until five of them contain
   the landing commit, and do not act on a drift-watch finding from older runs: they
   measured the code before the PR. A growth refusal in that time is not a reason to
   pass `--allow-growth`; it would bring the old prices back.

## The drift watch (`shard-balance-watch`, #11564)

A weekly advisory probe (`Tue 09:41 UTC` + `workflow_dispatch`) scans up to
`SAMPLE * 4` (20) recent green `merge_group` `ci.yml` runs newest-first until
`SAMPLE` (5) artifact-bearing runs (`suite-timings-scripts-*`) are collected —
skipping docs-only runs that emit zero timings artifacts (#14042) — and runs
`python3 scripts/regenerate-shard-manifest.py --drift-report
--timings-dir <run-dir> ...` — a read-only mode that emits `DRIFT_ROW` (a
`src=floor` or `src=estimate` durations row that finally measured —
`FLOOR_UNMEASURED` counts both src classes; the token stays literal because
the watcher greps it), `PRICE_DRIFT_ROW` (a `src=measured` row whose fresh
median diverges >=4x committed in either direction AND |delta| >= 120000 ms,
timed >=3 sampled runs — the bound lives generator-side, #12016),
`GROUP_SHAPE <group> <n_suites> <n_legs>` (suite count vs distinct leg count
from the incumbent manifest), `LEG_PREDICTED`,
`LEG_OBSERVED` (light only — heavy artifacts must not enter light sums),
`BOUND_PERFECT` (light only), and `FLOOR_UNMEASURED` rows against the committed tables.
`scripts/watch-shard-balance-11564.sh` thresholds them (floor rows >= 300 s,
leg ratio > 1.30 — gating `leg-predicted` on packability `n_suites > n_legs`
from `GROUP_SHAPE`, so a group with one suite per leg never emits an unactionable alert, and the check
arms by itself once a group has more suites than legs. Heavy has four suites on two legs, so its check is armed;
`PRICE_DRIFT_ROW` arrives pre-gated)
and manages ONE watch-owned tracker issue
(`ci-shard-balance-watch: manifest drift findings`, sentinel
`<!-- shard-balance-watch:v1 drift=<set-sha1> -->`): comment only when the
flagged-set hash changes, resolution comment + close on all-clear.

Why `merge_group` and `--timings-dir`, not `--runs`: `push-dedupe` elides the
shards job on main `push` runs, so they routinely carry no timings artifacts;
merge_group runs are the canonical as-merged full-matrix run and artifacts
live 14 days. After a branch re-price, first wait as step 7 above says. To re-price the
whole table from the probe's population:
`gh run download <id> -R jikig-ai/soleur -p 'suite-timings-scripts-*' -D <dir>`
per run, then `--timings-dir <dir> … --write` (without `--drift-report`; the
probe's measurement path and the regen path are one generator). That
re-aggregates every row. To re-price one row, use
[the one-row recipe](#re-price-one-row-from-merge_group-medians-12780)
instead. `bash scripts/watch-shard-balance-11564.sh --dry-run` prints
findings and posts nothing; `--print-report` prints the raw rows.
Retirement checklist: the workflow header.

## The wall-clock ratchet (`wallclock-p90-watch`, #11774)

A weekly RATCHET (`Fri 09:07 UTC` + `workflow_dispatch`, deliberately ahead
of the operator digest's Friday 13:00 UTC run that reads its tracker) — the standing
instrument for epic #11556's 20-min/15-min required-check wall-clock goals.
`scripts/watch-wallclock-p90-11774.sh` samples the last 30 completed,
conclusion=success `ci.yml` runs per surface (`pull_request` AND
`merge_group`), and per run makes ONE
`repos/{r}/commits/{head_sha}/check-runs` call that covers every required
context across all workflows. The measured population is DERIVED from the
non-comment rows of `scripts/required-checks.txt` — a required check added
later is measured with no code change, and a required context with no row
in `scripts/required-check-wallclock-bounds.tsv` is itself a finding (the
untracked-member class).

Metric: `latency_s = check.completed_at − run.created_at` — queue wait +
runner acquisition + every serialized predecessor + execution, i.e. the
wall clock a PR or merge-queue entry actually experiences (the cohort
model in "Runner-availability data" below); `duration_s` p90 is carried
only as an execution-isolating diagnostic column. Success-only sampling
keeps the percentile an honest green-path figure; a timeout-cancelled or
skipped check run contributes no sample and the row's `n` shows the
surviving count. Same-sha suites (push + pull_request + retry on one sha)
resolve by own-`check_suite.id` match, else nearest `started_at` to the
run's `created_at` — a check run that completed BEFORE the sampled run was
created belongs to an earlier trigger batch and is dropped, never
misattributed.

Verdict: nearest-rank p50/p90 of latency per (check, surface); breach iff
p90 > bound × (1 + margin). Exit `1` on a breach, an unbound required
context, or a required context unmeasured on a live surface — the run goes
red and the offenders are named; `0` ok/no-data (zero qualifying samples
is a reported state, never a ratchet failure); `3` cannot-establish (gh
API failure, empty derived population, malformed bounds TSV). The report
home is ONE standing tracker, `ci-wallclock-p90: required-check wall-clock
report`, labelled `ci/wallclock-p90` (the digest's §6 read selects on that
label; the watch re-adds it on every run so a stripped label self-heals),
whose body the watch rewrites in place every run — it is also the
sixth source the weekly operator digest reads (aggregate-only, ADR-057) —
and it NEVER auto-closes (the deliberate divergence from
shard-balance-watch: standing report, not episode tracker). Drift comments
post only on flagged-set identity change (sentinel
`<!-- wallclock-p90-watch:v1 drift=<sha1> -->`).

Bounds seeding method: `bound = measured p90 latency rounded up to the
next minute`, margin `0.30`, seeded from the 2026-11-02 measured baseline
in Measured history below — NOT the epic target (seeding `test` at the
20-min goal would have fired immediately at a measured p90 of ~51 min).
Re-derive a row when a required check is added (in the same change as the
required-checks.txt row) or when a sustained improvement justifies a
tighter bound; record the measurement that moved a bound here. A required
check that legitimately runs on only one surface reports `unmeasured` on
the other every week — intended loud signal; silence it only by editing
`required-checks.txt`, never by removing its bound row (bound-row removal
is itself an unbound finding).

`bash scripts/watch-wallclock-p90-11774.sh --dry-run` prints the would-be
table/comments and posts nothing; `--print-report` prints the derived
population + raw rows + flagged set. Retirement checklist: the workflow
header.

### On-demand latency decomposition (`decompose-check-latency-14041.sh`, #14041)

When `wallclock-p90-watch` flags a multi-minute latency breach on a check whose
execution duration is seconds, run the sibling developer-shell instrument to
telescope `latency_s` into `anchor_skew_s`, `concurrency_wait_s`,
`dag_position_s` (sweep-line split into upstream queue vs upstream exec),
`runner_queue_s`, and `execution_s` over a 30-run sample (strictly ADR-057
aggregate-only; refuses `GITHUB_ACTIONS=true` in live mode to protect the
1,000 req/hr `GITHUB_TOKEN` budget; `--fixture <DIR>` runs offline anywhere):

```bash
( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch /var/tmp/decomp-fetch --format markdown > /var/tmp/decomp.md )
bash scripts/decompose-check-latency-14041.sh --fixture /var/tmp/decomp-fetch --sample 30 --format tsv > /var/tmp/decomp.tsv
rm -rf /var/tmp/decomp-fetch
```

First full 30-run audit report and attribution dispositions:
`knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md`
(follow-ups #14319 and #14320).

## Why the OLD positional method is retained

`SCRIPTS_SHARD=k/K` keeps suites whose registration ordinal ≡ k−1 (mod K)
under C collation — it remains the degrade path for both groups. Any
change to the registered set shifts every later ordinal and
silently re-composes every leg: during the #7931 review, adding two suites
and removing one swung K=3's worst leg between 15.09 and 20.73 minutes
purely from ordinal position, and on the post-carve-out light group the
positional tail measured 797s vs 237s on the best leg (run 35840517639) —
the asymmetry the manifest exists to remove. A positional K table is a
fact about a commit, not about the repo; the manifest is the same shape
made honest — derived, provenance-stamped, and degradable.

## Re-deriving leg composition (reproducible method)

Per-suite durations come from the run's own `suite-timings-scripts-*` /
`suite-timings-scripts-heavy-*` artifacts (uploaded with `if: always()`,
retention 14 days), each a TSV written in execution order. To reconstruct
the registration order that produced them:

1. Download all legs' TSVs for one run (`gh run download <run-id> -p
   'suite-timings-scripts-*' -D <dir>` or via the artifacts API — `-p` is the
   glob flag; `-n/--name` is exact-name and matches nothing here).
2. Interleave the legs back into ordinal order: leg k holds ordinals
   k−1, k−1+K, k−1+2K, … under the runner's C-collation sort — recover the
   sequence by round-robin merge, NOT by concatenating legs.
3. To simulate a different K, replay that ordinal order through
   `ordinal % K == leg−1` and sum durations per leg. Sanity check: the
   attributed total must equal the group's wall clock; a shortfall means
   a nested-runner suite's span was attributed to its child marks rather
   than folded into the parent registration.

Alternative source (pre-artifact method, still valid): a job log's
`--- <label> ---` marks, filtered to labels in
`bash scripts/test-all.sh --enumerate scripts`, attributing each mark's
span to the NEXT registered mark.

## Measured history

- **#7902 (pre-shard):** 35.25 min single job, 374 suites, run
  34152496134. K-simulation on that order:
  K=2 → 21.91, K=3 → 15.09, K=4 → 16.09, K=5 → 10.37, K=6 → 10.05,
  K=7 → 9.44 (slowest-leg minutes).
- **#8006 (this topology):** on the 480-suite order, the three heaviest
  suites shared leg 2/3 → measured 31–39 min on every sampled run.
  K-only alternatives simulated: K=5 → ~21.5 min, K=8 → ~13.6 min —
  round-robin cannot separate the heavies at any K. Carve-out was chosen;
  suite timings: battery 523 s, tag-authorship 380 s, run-all.sh 371 s
  (run 35743569887 artifacts).
- **The floor no K beats** is the longest single suite:
  `registry-gate-mutation-battery`, declared budget 41.67 min
  (~1.5× its own measured max; load alone moves it ~1.9×, measured
  14.3–27.9 min under contention). `timeout-minutes: 60` on both jobs is
  the hang cap, sized above the DECLARED expectation — a silent bound must
  never fire below a duration the repo calls legitimate (#7902 review).
- **2026-09-25 K=6→K=7 rebalance:** suite growth (374→502 light
  registrations) drifted the K=6 manifest's worst leg to 13.0 min wall
  on run 36123485360 (12.9 min suite + ~0.4 min setup). Dry-run regen at K=6
  predicted a 614 s worst leg — above the ~10-min ceiling even after
  rebalancing — so the matrix moved to K=7 and the manifest regenerated
  from run 36125573947: legs 486–589 s, leg 5 = the atomic
  `lint-orphan-test-suites-mutations` (588.8 s alone — no K splits a single
  suite; the suite-internal split is a deferred follow-up).
- **2026-09-26 suite-internal `--rows` split (#8864):** the deferred
  follow-up landed — `lint-orphan-test-suites-mutations` registers as
  `-a`/`--rows 1-8` and `-b`/`--rows 9-16` (DECLARED_TOTAL=16 in the
  battery; the union tiles it, asserted by the run_suite-argv tiling block
  in `scripts-shard-totality.test.sh`). Interim pins: `-b` stays on leg 5
  (the emptied suite leg), `-a` on leg 3 — one pre-regen run can overshoot
  (~780 s on the -a leg); the first green run carrying both halves'
  timings is the regen input, and the predicted equilibrium worst leg is
  ~9 min ((2989139 ms + ~590 s + ~170 s duplicated preamble)/7 — each
  half pays the suite's build+control overhead, so the split is ~76%-of-
  suite per leg, not a halving). Re-splitting later = bump
  DECLARED_TOTAL + move the range boundary in the SAME commit; the battery
  records per-row elapsed seconds in its replay table so the next boundary
  choice is a data lookup.

- **2026-10-03 K=7→K=8 bump (#9449, umbrella #9307):** a K=7 dry-run on the five newest main
  runs (37111686980, 37112007418, 37116885720, 37130724002, 37148301745)
  predicts every leg at 651.0-657.7 s of suite time (10.9-11.0 min), above
  the ~10-min target, so the matrix moved to K=8 and the manifest was
  regenerated wholesale from the same runs: legs 566.1-578.2 s, spread
  12.1 s. (A first K=8 regeneration on an earlier five runs gave 567.2-596.8 s,
  but it priced `scripts/infra-drift-autoclose`, which had no CI timing yet,
  at the floor; run 37148301745 measured it at 11.7 s.) `audit-suite-reads`
  has two CI samples (68.0 s and 78.2 s; the median is used). **Limit of the
  claim:** measured K=7 job wall on run 37130724002 was 444-746 s per leg
  (suite time plus ~30 s setup), a spread of ~300 s against a predicted
  ~7-12 s, so per-leg run-to-run variance dwarfs the ~22 s of headroom; the
  600 s target is on predicted suite time, and individual K=8 legs can still
  run longer. **Cost:** one more runner per CI run. After the first K=8 run,
  read per-leg wall and start delay from
  `gh run view <run> --json jobs,createdAt` (start delay = a job's
  `startedAt` minus the run's `createdAt`) and compare against the cohort
  shape in the section below; if the 8th leg's start delay dominates, revisit.
- **2026-10-30 pre-split baseline (#11562):** jobs-API read over three green
  PR/merge_group runs (41037175716, 41036790949, 41030652561) — worst
  `test-scripts` leg wall clocks 49.4 / 51.0 / 43.2 min, per-run leg
  spreads ~31 / ~32 / ~22 min. The two atomic suites carried it:
  the retired replay battery's median 1,322,511 ms (~22 min) and
  `scripts/test-all-affected` median 1,746,404 ms (~29 min) across five
  green runs, both on legs already holding ~10 min of other work. Suite
  sums ≈ wall clock (queue time was not the driver). Split to
  the retired replay triple's `--rows` arms (1-158/159-316/317-473 of 473)
  and `test-all-affected-{a,b,c,d}` (`--rows 1-13/14-32/33-36/37-38` of 38)
  inside the same relevance gates; arm prices seeded at CI-median × local
  arm-share — the first green run carrying real arm timings is the
  re-price input (interim-pin pattern from 2026-09-26). Post-split
  manifest: incumbent rows kept their committed prices (a full
  `--timings-dir` re-price showed the always-on fast-tier budget breaks
  on pre-existing main drift — 8 always-on labels at 11-378 s CI real —
  tracked separately), arms placed on least-loaded legs by seeded weight
  on distinct legs per the `-<letter>` rule. The ~28-min bound is
  delivered only after real arm timings re-price; until then
  `--incremental` regens only, since a `--runs` pass would floor-price
  the estimated arm rows. **Ownership checkpoint:** re-check leg spread
  and worst leg on the first green PR run after merge — that run's
  `suite-timings-*` artifacts carry the real arm prices and are the
  `--runs 5 --write` input (note: `--timings-dir` requires PR/merge_group
  artifact runs — main `push` runs elide the shards job).
- **2026-11-02 wallclock-p90 baseline (#11774 seed):** last 30
  completed+success `ci.yml` runs per surface (30 `pull_request` head
  SHAs plus 30 `merge_group` SHAs), one `commits/{sha}/check-runs` call per run
  (**must be paginated — ~55-80 check runs per head sha vs the API's
  30-item default page**; the probe uses `--paginate` + `per_page=100`),
  latency = check.completed_at − run.created_at, nearest-rank percentiles.
  **Commit-time probe-verified `test` required-check p90: 3246 s
  pull_request / 2803 s merge_group** (p50 2400 / 2426 s — the aggregate
  `test` job's own execution is ~4 s, so the figure IS pipeline depth);
  next-slowest p90s (s): `e2e` 700/440, `Bash fixture tests` 503/260,
  `marketplace-manifest-guard` 358/432, `grok-fidelity` 374/427,
  `rule-body-lint` 325/370, `service-role-allowlist-gate` 338/368,
  `lockfile-sync` 418/335; every other required context p90 ≤ 379/299 on
  both surfaces; every context n ≥ 28/29 per surface. These p90s (rounded
  up to the minute) seed `scripts/required-check-wallclock-bounds.tsv` at
  margin 0.30 — every committed bound is ≥ the probe-verified p90 for its
  (check, surface). An earlier same-day hand pass produced smaller p90s
  for several small checks (`dependency-review` PR measured 349 s at
  commit time, `cla-check` PR 185 s) plus uniformly lower merge-queue
  p90s — consistent with non-paginated truncation of the ~55-80-check-run
  payload and/or a same-day merge-queue latency step-up; the rows raised
  at commit time are recorded in the bounds-TSV header note. Reproduced by
  `bash scripts/watch-wallclock-p90-11774.sh --dry-run` — the standing
  tracker's report body carries the same aggregate table (per-check
  percentiles only, no per-run rows, ADR-057).
- **2026-10-31 post-merge re-price (#11562 ownership checkpoint, CLOSED):**
  8 green post-merge ci.yml runs carried the arm timings — merge_group
  41132662609, 41136687119, 41138355176, 41141190932, 41146395715,
  41180934660 and pull_request 41133279254, 41135223254 (each dir held all 8
  light legs; `-p` also fetched the 3 heavy-leg artifacts, which
  `LIGHT_ARTIFACT` excludes). **Observed on the seeded topology:** worst-leg
  suite-times per run (in the run-id order above) 35.9 / 35.0 / 36.2 /
  33.7 / 34.9 / 35.2 / 36.8 / 35.2 min, leg spreads 16.1 / 11.5 / 13.5 /
  10.5 / 12.0 / 12.9 / 17.2 / 8.9 min; jobs-API wall clocks worst 37 / 36 /
  37 / 35 / 36 / 36 / 38 / 36 min, wall spreads 16 / 11 / 14 / 11 / 12 /
  13 / 17 / 9 min — improved vs the 43–51 min pre-split baseline but
  **above the ~28-min bound on every run** (seeded
  prices were off: replay-a seeded 635 s vs measured 1033 s; affected-b
  913 s vs 502 s). **Measured arm medians (ms, seeded → measured):**
  replay-a 635037→1033094, replay-b 336324→399378, replay-c 351151→326172,
  affected-a 153713→53969, affected-b 912865→502348, affected-c
  297241→517988, affected-d 382585→610788. **Committed re-price:**
  incumbent-preserving `--durations` seed (the merge commit's own
  mechanism) — a full `--timings-dir --write` would have re-priced the 8
  always-on drifters #11648 tracks and red `test-all-fast-tier-budget`;
  21 manifest rows re-seated plus 3 new labels seated; 94 incumbent floor
  rows re-derived at the 1222 ms floor (2 stale rows moved 1200→1222);
  budget suite stays green. Post-reprice
  predicted packing ~1230–1277 s/leg (~21.3 min worst) on committed
  prices — nominally under the bound but inherits incumbent staleness; the
  honest all-measured table predicts ~1824.7 s/leg (~30.4 min, spread
  10 ms). **Verdict:** the split delivers ~35 min worst legs — below the
  old 43–51 min but short of ~28; the residual is incumbent-price
  staleness (see next) plus 9–17 min of per-run variance, not arm packing.
  **#11648 corroborated:** the 8 always-on drifters' fresh 8-run medians
  (ms): test-all-group-affected 356,915; lint-ratchet 26,575;
  check-deps-adapter-drift 24,513; token-drift-workflow-causes 19,777;
  grep-q-pipe-guard 15,618; lint-encryption-posture 11,375;
  gitleaks-merge-commit 11,791; lint-gh-argv-arg-live 13,212 — consistent
  with the issue's 5-run table (sustained cost, not a measurement
  artifact); evidence posted as an issue comment. 1 floor row in the
  measured table: `tests/scripts/cf-lb-overlay-gate` (registered after the
  staged runs — no CI timing yet).
- **2026-11-12 post-#12654 re-price + Lever-A re-rank (epic #11556 AC
  chain):** five fresh green `merge_group` runs — 43308874521,
  43286327218 (post-`34634d7431`), 43278615612, 43185108804, 43138951876 —
  all 8 light + 3 heavy legs present per run (runs 43275115845 and
  43272862450 had already lost their timing artifacts to expiry and
  contribute nothing). `--drift-report`: 140 floor→measured rows and 2
  measured-price breaches — `followthroughs/pr-battery-gate-saving-9323`
  11,826→149,646 ms (12.6×) and `test/sync-pr-behind.test.sh`
  32,366→161,367 ms (5.0×). Incumbent-manifest leg sums observed
  371–2,469 s vs the 1,789 s perfect-bound — the skew the committed
  prices hid. `--write --allow-growth` (32 violations acknowledged, the
  gate's recorded channel): total measured weight 9.45 M→14.32 M ms,
  42 rows re-seated, predicted legs 1,761–1,817 s (spread 89 s). The
  stale `ci-push-dedupe-soak-9512` row reconciled 185,400→**81,308 ms**
  (run medians 63,170 / 69,116 / 81,308 / 81,427 / 97,965 — the earlier
  single-run observation of 80,676 ms was within noise of the median).
  Heavy group: zero drift rows, no write. **Fresh top-15 suite medians
  (ms):** test-all-group-affected 424,950; real-sdk-ask-probe-workflow
  397,520; monitor-pr-checks 394,189; ci-head-verdict 357,205;
  launch-check/issues-resume 296,569; git-commit-secret-scan 250,950;
  test-all-infra-coverage-notice 231,458; destructive-command-guard-mutation
  195,532; ci-push-dedupe 191,818; check-web-host-escrow-config 191,632;
  git-data-birth-readiness-gate 184,390; playwright-mcp-redact-proxy
  179,156; betterstack-roundtrip-latency 166,467; ship-phase-7-poll-fixtures
  163,409; sync-pr-behind 161,367.
- **2026-11-08 post-#12296 re-price (replay-a only, exemption dropped):**
  after the observation-window retirement, 3 green merge_group runs
  42447940669 / 42442159415 / 42439386564 carried arm medians (ms):
  replay-a **160004** (was 1033094 — now the fastest arm), replay-b
  225993, replay-c 165824. Committed: `-a` re-seated 1033094→160004 with a
  provenance comment naming the run ids; the `-a`
  `suite-weight-exemptions.tsv` row (cap 1343022) was DELETED — 160004
  fits the default 600000 cap, so both the minimal-ledger and the ~1.3x
  slack invariants forbade keeping or adjusting it. `-b`/`-c` rows are
  stale the same direction but violate no invariant; their re-price is
  deferred to the #11679 umbrella. Headers refreshed by a real
  `--incremental --durations` pass (no `--runs 5`: same drifter trap as
  the 2026-10-31 entry).
- **2026-11-17 `oracle-review-required` bound-row seed:** the check went
  required via #12329 (2026-11-08) without a
  `required-check-wallclock-bounds.tsv` row, so every scheduled
  wallclock-p90-watch run since flagged `unbound` (a required context with
  no bound row is itself a ratchet finding). Probe dry-run 2026-11-17,
  last ~30 completed+success `ci.yml` runs per surface: PR p90 **139 s**
  (n=30, p50 35, p90 dur 28) / merge_group p90 **100 s** (n=29, p50 27,
  p90 dur 29) — the sentinel's latency is queue+predecessor serialization,
  its execution is sub-30 s. Committed bounds 180/120 (next-minute
  ceilings) at margin 0.30 — comfortably inside the epic goals
  (PR ≤ 1200 s / MQ ≤ 900 s).
- **2026-11-19 K=8→K=12 light-matrix reprice (#12964):** five green
  `merge_group` runs — 44422317370, 44367783886, 44361074603,
  44341020337, 44334556285 — each carrying 762 timed labels over 8
  light + 3 heavy artifact dirs (a sixth green run, 44485722708, was a
  reduced 25-job battery with no timing artifacts and was excluded).
  Motivation: median `test` umbrella wall ~37 min — critical path was a
  light leg (run 44422317370's `test-scripts (5/8)` at ~37.7 min).
  Fresh-median simulation: K=8 repacks to ~26.6 min/leg (the serial-work
  floor itself, not balance, was the binding constraint); K=10 worst leg
  1,506 s; K=14 ~911.9 s. Chosen **K=12**: all 12 legs 1,028.8–1,082.0 s
  (~17.1–18.0 min) of predicted suite time, spread 53.2 s — inside the
  <30-min target with headroom, while K=14 buys ~2.5 min more for +2
  runners/run. `--write --allow-growth` (4 violations acknowledged, the
  gate's recorded channel): 758 tabled, 758 measured, 0 at floor
  (1,520 ms), total measured weight 12,765,937 ms, 246 rows re-seated.
  Heavy group repriced from the same runs: 0 moved (three atomic legs —
  `tests/scripts/registry-gate-mutation-battery` median 744.9 s binds
  the heavy wall at ~12.4 min, under the K=12 light wall; the observed
  1,133 s on run 44422317370 was a spike, range 731–1,133 s). Both
  matrix consumers moved in lockstep: `ci.yml` `test-scripts` and
  `main-health-monitor.yml` `test-scripts`. Same-diff generator
  hardening: `--event {auto,push,merge_group}` (ci.yml groups now
  default --runs to merge_group — push runs carry no suite-timings
  artifacts) and a committed-write refusal on zero `src=measured` rows
  (ack: `--allow-all-floor`).
- **2026-11-19 `tenant-integration-required` PR bound re-seed:** the
  300 s bound mis-seeded a bimodal population — probe dry-run
  2026-11-19T11:02Z (755 qualifying samples, 0 failed check-runs reads;
  sentinel `drift=46676c5b…`): PR p90 **915 s** (n=26, p50 51, p90 dur 21)
  / merge_group p90 **70 s** (n=30, p50 50, p90 dur 21). 23/26 PR
  samples sat at 11–76 s; the 3-sample slow mode at 915–970 s
  (2026-11-18T14:52Z, 14:56Z, 23:08Z) is the path-gated
  tenant-integration suite's own needs-chain — the heavy suite ran
  ~835–910 s and the aggregator completed ~20 s later. Discriminator:
  same-run *independent* sibling checks stayed ≤~355 s while the
  needs-chain umbrellas ran longer inside their own bounds
  (`quality-guards` ~478–556 s, `test` ~2228 s), so this is leg
  serialization, not queue congestion; p90 dur 21 s rules out an
  aggregator execution regression. NOSAMPLE classes: 3 earlier-batch
  exclusions (check completed before the sampled run's `created_at`) +
  1 suite cancelled mid-flight on 2026-11-18T11:45Z (trigger
  unattributed — the job was executing, so not the third-arrival
  pending-entry eviction arm; recorded as an accepted residual). The
  2026-11-13 breach (~900 s) was the same slow mode rolling through the
  window, not a transient. Re-seeded to 960/180 (next-minute ceiling of
  p90; margin 0.30 unchanged) — `merge_group` emits `tenant=false` and
  skips the heavy suite, so the MQ bound stays 180. Headroom is thin
  (~50 s of margin-adjusted cover vs the suite's 19-min cap); #12905's
  test-set narrowing is the structural follow-up.
- **2026-11-30 `test` umbrella wallclock re-seed (#13104):** first post-K12
  recalibration of the umbrella row. Probe `--print-report --dry-run`
  reported 2026-11-30T12:05:35Z over the last 30 completed+success `ci.yml`
  runs per surface: 830 qualifying samples, 0 failed/empty check-runs reads,
  0 flagged findings. `test` measured PR p90 **2192 s** (n=30, p50 1685,
  p90 dur 4) / merge_group p90 **2091 s** (n=30, p50 1702, p90 dur 4).
  Windows were entirely post-#12964: PR 2026-11-28T22:48:44Z through
  2026-11-30T11:02:34Z; merge_group 2026-11-28T12:00:29Z through
  2026-11-30T11:20:48Z. Re-seeded to
  **2220/2100** (next-minute ceilings of p90; margin 0.30 unchanged), so the
  breach lines tighten from 4290/3666 s to 2886/2730 s. The umbrella's own
  execution remains seconds; this is queue plus serialized predecessor wall
  clock, not a test-runtime budget. Scope boundary: the mutation-battery
  narrowing/splitting evaluation in #13104 remains separate follow-up work.
  This entry neither implements that follow-up nor closes #13104; #12905 is
  the separate tenant-integration narrowing issue and is not altered here.

- **2026-12-01 `approval-guard1-mutation` rows-split re-price (#12717):**
  these direct mutation-battery jobs emit no `suite-timings-*` artifacts, so
  the honest measurement source is the jobs API on green `merge_group` runs.
  Seven fresh successful runs — 46740171780, 46734369507, 46727039510,
  46721536853, 46713698951, 46705889131, 46692090730 — measured
  `test-webplat-mutations (approval-guard1-mutation)` durations of
  **1654 / 1266 / 1213 / 1267 / 1242 / 1245 / 1501 s** (sorted
  1213, 1242, 1245, 1266, 1267, 1501, 1654): median **1266 s = 21.1 min**,
  latest **1654 s = 27.6 min**. The deferred `--rows` split threshold is
  therefore still met. #12717 files rather than lands the split because its
  acceptance criteria also require the `test` aggregator conclusion and
  matrix leg-count contract to remain unchanged; the implementation was
  filed as #13318 and needs the arm-split checklist below plus deliberate
  updates to the workflow mirrors that census mutation legs. Review of the
  same seven-run sample added an important economic qualification: approval
  was never the umbrella critical path because a `test-scripts` sibling
  finished later, so #13318 must validate same-run critical-path benefit and
  duplicated fixed control/setup cost before implementing the split. The
  applicability classifier added in the same issue saves setup+battery cost
  only on qualifying markdown-only pull requests (action-independent: opened,
  synchronize, reopened and ready_for_review alike) and does not reduce the
  merge-queue measurement above.
- **2026-12-10 `approval-guard1-mutation` rows-split post-merge measurement
  (#13318/#13374):** merge commit `ae1bb0f4338155c553f76ca86d5f8b7a9ffc0dab`
  split the 430-row approval table into `1-180`, `181-285`, and `286-430`.
  The first fully green real `merge_group` validation, run **48516153316**,
  measured the arms at **501 / 701 / 498 s** respectively (longest **701 s =
  11.7 min**). The next fully green real `merge_group` validation, run
  **48537647371**, measured **460 / 687 / 533 s** (longest **687 s = 11.5
  min**). Both green runs kept the arm union exact: selected
  `180+105+145=430`, killed `178+102+144=424`, equivalent survivors
  `1+2+1=4`, residual gaps `1+1+0=2`, unresolved `0`; per-arm assertion
  counts were exactly `670`, `595`, and `635` against the measured
  `unconditional-check-base=488`. Two intervening real `merge_group`
  attempts corroborated the duration shape at arm level even though their
  umbrella runs were failed by unrelated pre-existing flakes: run
  **48522972247** measured **673 / 784 / 521 s** before failing
  `test-scripts (10/12)` on #13892, and run **48529642468** measured
  **524 / 770 / 513 s** before failing `test-scripts (3/12)` on #9791.
  The worst approval arm across those four attempts was therefore **784 s =
  13.1 min**, well below the ~20-minute goal. Approval did not bind the
  `test` umbrella in any of the four samples. In run 48516153316 the
  longest approval arm completed at 09:48:01Z while `test-scripts (11/12)`
  ran until 10:14:26Z (**2287 s**) and `test` completed at 10:14:31Z; in
  run 48537647371 the longest approval arm completed at 11:51:55Z while
  `test-scripts (12/12)` ran until 12:14:09Z (**1934 s**) and `test`
  completed at 12:15:12Z. In both intervening attempts the approval arms
  had completed while `test-scripts` siblings were still running. The moved
  critical path is therefore factual, but these samples are not a re-seed
  population for the umbrella row. Runner-start evidence is mixed rather
  than free: approval-arm start spread was **1 s** in run 48516153316,
  **19 s** in run 48522972247, **161 s** in the heavily loaded run
  48529642468, and **2 s** in run 48537647371. The duplicated control cost
  remains real and visible in every arm as the 488-assertion unconditional
  control base.

- **2026-12-10 K=12 full rebalance & dual-group re-price (#13849, epic
  #11556):** re-priced `scripts/suite-durations.tsv` (834/834 measured from
  the 5-run sample + 1 incremental floor row from `#13836` added at merge
  sync = 835 rows, floor `1658 ms`, measured total `16,204,602 ms`) and
  `scripts/suite-durations-heavy.tsv` (3/3 measured, `0` at floor
  `512902 ms`, total `1,615,774 ms`, `0 moved`) from the five newest
  artifact-bearing green `merge_group` `ci.yml` runs — `48516153316`,
  `48463435357`, `48450637398`, `48444516876`, `48436820413`
  (`local:48516153316,48463435357,48450637398,48444516876,48436820413`).
  Baseline incumbent `LEG_OBSERVED` ranged `1,051.6 s` (leg `6/12`) to
  `2,224.2 s` (leg `11/12`, `1.647x` `BOUND_PERFECT = 1,350.4 s`), spread
  `1,172.6 s` (`19.5 min`). Sticky-LPT moved 59 light suites, packing all 12
  legs to `1,330.2–1,397.8 s` (predicted spread `67.5 s`, `1.035x`
  `BOUND_PERFECT`); leg `11/12` dropped `2,224.2 s -> 1,362.6 s` (`-861.5 s`
  predicted; replayed 5-run actuals `1,019.1–1,374.3 s`). Replaying the five
  runs against the new packing flags `leg 2/12` (`1,400.6 s` med /
  `1,946.3 s` slow-VM max, hosting `scripts/test-all-affected-b` at
  `575.2 s`, `24.8 s` below the `600 s` cap) and `leg 3/12` (`1,334.5 s` med
  / `1,906.8 s` max, hosting `scripts/test-all-affected-d` +
  `destructive-command-guard-mutation`) as the widest post-merge slow-VM
  tails to watch (`tests/scripts/no-tofu-ssh-mutation` moved from leg `3/12`
  to `leg 5/12`; `scripts/lint-orphan-test-suites-mutations-b` on leg `11/12`
  measured `523.8 s` = `2.44x` arm `-a`, both arms `< 600 s` and noted on
  epic `#11556` per CTO ruling 2026-12-10 Option A1). Heavy medians:
  `registry-gate-mutation-battery` `838,762 ms` (within
  `[739,242..961,014] ms`), `battery-tag-authorship-mutations` `512,902 ms`,
  `.github/scripts/test/run-all.sh` `264,110 ms`. Light `--allow-growth`
  acknowledged 21 G1 drift-gate violations (`# growth-acked=`): total
  measured `13,442,189 -> 16,204,602 ms` (`+20.6%`) plus 20 per-suite drifts:
  `.claude/hooks/pre-merge-auto-close-scan.test.sh` (`9799 -> 44051 ms`),
  `.claude/hooks/ship-kb-archive-gate.test.sh` (`22444 -> 62273 ms`),
  `.claude/hooks/ship-unpushed-commits-gate.test.sh` (`2509 -> 50743 ms`),
  `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`
  (`24608 -> 54170 ms`),
  `plugins/soleur/skills/review/test/review-scan-gate.test.sh`
  (`874 -> 32284 ms`), `plugins/soleur/test/cloudflare-readonly.test.sh`
  (`304104 -> 470538 ms`),
  `plugins/soleur/test/destructive-command-guard-hook.test.sh`
  (`101692 -> 154741 ms`), `plugins/soleur/test/gitleaks-rules.test.sh`
  (`11205 -> 26124 ms`), `scripts/infra-credentials-loader`
  (`2232 -> 62327 ms`), `scripts/learning-retrieval-bench`
  (`1116 -> 27997 ms`), `scripts/lint-encryption-posture`
  (`11471 -> 24400 ms`), `scripts/lint-orphan-test-suites-mutations-b`
  (`257480 -> 523755 ms`), `scripts/pre-push-ratchet-lane`
  (`10803 -> 22168 ms`), `scripts/test-affected-kb-consumers`
  (`200070 -> 358060 ms`), `tests/scripts/argv-bearer-sweep`
  (`122589 -> 266939 ms`), `tests/scripts/cf-lb-overlay-gate`
  (`4568 -> 34325 ms`), `tests/scripts/deploy-access-token-forget`
  (`1250 -> 12765 ms`), `tests/scripts/infra-privileged-tier-census`
  (`23942 -> 43205 ms`), `tests/scripts/no-tofu-ssh-mutation`
  (`62740 -> 361931 ms`, `PRICE_DRIFT_ROW`), and `tests/scripts/scratch-residue`
  (`40600 -> 141908 ms`). Downstream reconciliations: deleted
  `scripts/test-all-infra-coverage-notice` (`542,140 ms <= 600,000 ms`) from
  `scripts/suite-weight-exemptions.tsv`; per amended CTO ruling (2026-12-10
  Option A), demoted `scripts/rename-guard` (`13,568 ms`, `>10 s` on 5/5
  runs) from `ALWAYS_ON_SUITES` to `edge:declared` (`_MIN_ALWAYS_ON_DECLARED`
  `114 -> 113`, `f1` `113`, `f2c`/`f2d` selection/decline rows added,
  `test-affected-kb-consumers.baseline.txt` +4 `argv-code` rows) while
  keeping `plugins/soleur/test/debug-probe-residue.test.sh` in
  `ALWAYS_ON_SUITES` (`9,449 ms <= 10,000 ms`, 118 suites = `182,851 ms <=
  300,000 ms`); updated `pr-battery-gate-saving-9323.test.sh`
  `realized_saving_min=` literals (`62.4 -> 71.4`, `24.6 -> 27.2`). Follow-up
  issues filed: #13881 (`tests/scripts/no-tofu-ssh-mutation`, moved to leg
  `5/12`, `<= 180 s` median / `< 300 s` max) and #13882
  (`plugins/soleur/test/debug-probe-residue.test.sh`, eliminate `54.5 s`
  slow-VM spikes via P2/P1 prefilter to keep every run `<= 10 s`).
- **2026-12-14 K=12 full rebalance, queue-vs-execution attribution, and
  drift-watch hardening (#14042, epic #11556 Lever A):**
  - **Queue vs. execution attribution (Ref #14041 dependency):** measured via
    the GitHub Actions jobs API across the 10 newest full green `merge_group`
    runs (`49216741884`..`49165238455`) and 10 newest full green `pull_request`
    runs (`49211761809`..`49161241441`):
    - `merge_group`: queue wait (`started_at - created_at`) median max `~81 s`
      (`34..975 s`, 6/10 runs `<= 82 s`) vs `test-scripts` max execution
      (`completed_at - started_at`) median `~2,264 s` (`2,148..3,343 s`, leg
      spread `902..2,300 s`, median `1,119 s`); `test-scripts` bound the `test`
      aggregate on **10/10** runs (`heavy` max `803..1,524 s`).
    - `pull_request`: queue wait median max `~128 s` (`41..2,809 s`, 7/10 runs
      `<= 254 s`, 3 burst spikes `667..2,809 s`) vs `test-scripts` max
      execution median `~2,087 s` (`1,708..3,531 s`, leg spread `984..2,475 s`,
      median `1,359 s`); execution dominated **9/10** runs.
  - **Dual-group K=12 / K=3 rebalance (constant runner count, CTO ruling T2/T4):**
    re-priced `scripts/suite-durations.tsv` (`848/848` measured, `0` at floor
    `1,746 ms`, total `18,024,946 ms`) and `scripts/suite-durations-heavy.tsv`
    (`3/3` measured, `0` at floor `701,940 ms`, total `1,785,019 ms`, `0 moved`)
    from the five newest full artifact-bearing green `merge_group` `ci.yml`
    runs — `49216741884`, `49206999248`, `49201971520`, `49195417995`,
    `49188793201` (skipping leading docs-only run `49241946744`). Baseline
    incumbent `LEG_OBSERVED` ranged `1,010.7 s` (leg `11/12`) to `2,163.5 s`
    (leg `10/12`, `1.440x` `BOUND_PERFECT = 1,502.1 s`, spread `1,152.8 s`).
    Sticky-LPT moved 39 light suites, packing all 12 legs to `1,470.8–1,540.8 s`
    (predicted spread `70.1 s`, `1.026x` `BOUND_PERFECT`); 5-run actual replay
    cuts median slowest-leg suite time `2,474.6 s -> 1,892.9 s` (`-581.7 s` /
    `-23.5%`), worst slowest-leg `3,285.6 s -> 2,458.3 s` (`-827.3 s` /
    `-25.2%`), and median spread `1,473.9 s -> 862.9 s` (`-41.5%`). Heavy
    medians: `registry-gate-mutation-battery` `745,997 ms` (within
    `[739,242..961,014] ms`), `battery-tag-authorship-mutations` `701,940 ms`,
    `.github/scripts/test/run-all.sh` `337,082 ms`.
  - **G1 `--allow-growth` violations acknowledged (`# growth-acked=`):** 14
    light (`total 16,204,602 -> 18,024,946 ms`, `+11.2%`, plus 13 per-suite
    drifts: `.claude/hooks/hook-suite-dep-unresolved.test.sh` `10,837 ->
    255,494 ms`, `plugins/soleur/test/destructive-command-guard-mutation.test.sh`
    `160,362 -> 258,567 ms`, `plugins/soleur/test/fixture-relative-assert.test.sh`
    `24,802 -> 38,593 ms`, `plugins/soleur/test/go-hold-routing.test.sh`
    `22,829 -> 37,074 ms`, `scripts/ci-oracle-lane` `27,942 -> 46,836 ms`,
    `scripts/followthrough-varq-ban` `58,320 -> 99,151 ms`,
    `scripts/pre-push-ratchet-lane` `22,168 -> 107,995 ms`,
    `scripts/test-all-affected-c` `503,936 -> 1,049,311 ms`,
    `scripts/test-all-affected-d` `551,692 -> 866,420 ms`,
    `scripts/test-all-parallel-contention` `4,239 ->
    15,377 ms`, `scripts/watch-wallclock-p90-11774` `5,834 -> 35,462 ms`,
    `tests/scripts/git-data-root-token-census` `19,415 -> 34,932 ms`,
    `tests/scripts/infra-privileged-tier-census` `43,205 -> 81,789 ms`) plus 1
    heavy (`total 1,615,774 -> 1,785,019 ms`, `+10.5%`), plus 14 floor->measured
    promotions led by `scripts/jump-flip-preflight` (`509,421 ms`) and
    `scripts/workflow-consumer-suites` (`63,290 ms`); `scripts/test-all-group-affected`
    also crossed the 600 s cap (`529,375 -> 633,622 ms`).
  - **Downstream reconciliations & hardening:** added 4 bounded temporary
    exemptions (`~1.14x` cap, CTO ruling T1) in `scripts/suite-weight-exemptions.tsv`
    for `scripts/test-all-affected-c` (`1,196,214 ms`), `scripts/test-all-affected-d`
    (`987,719 ms`), `scripts/test-all-group-affected` (`722,329 ms`), and
    `scripts/battery-tag-authorship-mutations` (`800,212 ms`), all tracked in
    #14159; moved non-pinned `plugins/soleur/test/ship-battery-owed.test.sh`
    (`43,137 ms`) to `exclude` in `scripts/workflow-consumer-census.tsv`
    (`477,520 -> 434,383 ms <= 450,000 ms`) and refreshed row 61
    (`scripts/jump-flip-preflight.test.sh` -> `509,421 ms`); updated
    `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
    `realized_saving_min=` literals (`71.4 -> 85.5`, `27.2 -> 41.5`); hardened
    `scripts/regenerate-shard-manifest.py` and `scripts/watch-shard-balance-11564.sh`
    with artifact-bearing over-fetch (`max(4*N, 20)` / `SAMPLE * 4`) and
    `GROUP_SHAPE`-gated `leg-predicted` packability (CTO ruling T3).
- **2026-12-15 intra-shard parallel execution A/B & runner unblocking (#14131,
  epic #11556 Lever A — NO-ROLLOUT on `ci.yml` until `#14159`):** unblocked
  opt-in CI parallel scheduling in `scripts/test-all.sh` (explicit
  `SOLEUR_TEST_JOBS > 1` under `CI` without session lock unless
  `SOLEUR_DISABLE_SESSION_STATE=1`, `export -n TEST_TIMING_LOG` child-process
  isolation, and fail-closed `python3` flag-skipping in
  `scripts/lib/test-suite-lanes.sh`), fixed the `route-budget-fit.test.sh`
  `SIGPIPE`/`awk {exit}` pipe race, and serialized 5 wall-clock/pool-sensitive
  suites as `*` in `scripts/lib/test-suite-lanes.sh` (`review-seat-guard-hook`,
  `apply-delivery-gap-follower`, `test-all-parallel-scheduler`,
  `test-all-parallel-benchmark`, `keyward-enroll-readback`). Controlled 3-arm ×
  5-run interleaved real-CI `workflow_dispatch` A/B on `ubuntu-24.04` (60 legs/arm,
  856 suites/run; full 24-run ledger, 12-shard table, and flake triage in
  `*-feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md` under
  `knowledge-base/project/specs/archive/`):
  - **`W=1` (serial control):** slowest-leg `duration_s` **p50 `2,158 s` (36.0 m) /
    p90 `2,664 s` (44.4 m)**, spread `832 s` (`IQR 200 s`), `0/60` failed legs,
    light `--drift-report` `obs_max / BOUND_PERFECT = 1.2399`.
  - **`W=2` (`SOLEUR_TEST_JOBS=2`):** slowest-leg `duration_s` **p50 `1,928 s`
    (32.1 m, `-10.7%`) / p90 `2,334 s` (38.9 m, `-12.4%`)**, **`0/60` failed legs**,
    `856/856` exact `suite-timings.tsv` parity across all 5 runs, light
    `obs_max / BOUND_PERFECT = 1.3017` (missed `<= 1.30` by `0.0017`). **11 of 12
    shards sped up `-11.5%` to `-43.0%` p50** (`-23.0%` to `-43.0%` on 9/12; max
    p50 among those 11 = `1,379 s`); **only Leg 8/12 saw a p50 increase
    (`1,655 s -> 1,928 s`, `+16.5%`, while its p90 dropped `-12.4%`)** because it
    hosts monolithic `scripts/test-all-affected-c` (`1,147–1,963 s`, `#14159`),
    where a `3/5` vs `2/5` slow-VM draw swung the `N=5` median.
  - **`W=4` (`SOLEUR_TEST_JOBS=4`):** slowest-leg `duration_s` **p50 `1,642 s`
    (`-23.9%` / `-516 s < 832 s` spread) / p90 `1,948 s` (`-26.9%`)**, failed
    Gate 2 (`2/60` 4-wide CPU-starvation failures: `filing-shape.test.sh`,
    `cf-token-scope.test.sh`) and Gate 3 (`obs_max / BOUND_PERFECT = 1.5694`).
  - **Decision & non-repricing policy (CTO rulings T1/T5):** `.github/workflows/ci.yml`
    and `.github/workflows/main-health-monitor.yml` remain serial today, and
    `scripts/suite-durations.tsv` / `scripts/suite-shard-legs.tsv` are NOT
    re-priced from A/B parallel timings (serial durations remain the canonical
    manifest baseline while `ci.yml` stays serial). Follow-up `#14252` tracks
    (the flip was tried twice since and not merged: `ADR-238`, amendments of
    2026-12-24 and 2026-12-25):
    flipping fixed integer `SOLEUR_TEST_JOBS: "2"` (not `auto`, via step `env:`
    to preserve `run: bash scripts/test-all.sh scripts` verbatim for G2f) after
    `#14159` splits Leg 8/12, settling the post-rollout ADR-240 provenance split
    (at the time `main-health-monitor.yml` uploaded no timing artifacts; it has
    since `#14513`, see §Serial-only pricing; `W=2` inflates
    `BOUND_PERFECT` by `+18.2%`), and stripping comment-only `lock:test-all`
    derivations in `scripts/lib/test-suite-lanes.sh`.
- **#14478 (full light and heavy re-price, 2026-12-28):**
  - **Growth acknowledged for this re-price (list fixed before any pricing run):**
    `plugins/soleur/test/r2-state-move.test.sh`, `scripts/pre-push-ratchet-lane`
    and `scripts/lint-encryption-posture`. Each one gained real coverage since its
    last price; the assertion floors below are from git. Every other suite the
    ADR-312 gate refused on 2026-12-26 was made faster instead. A refusal that
    names a suite outside this list is not acknowledged: make that suite faster.

    | Suite | Reason | Assertion floor | Price growth with main's code, before the speed-ups (final prices below) |
    |---|---|---|---|
    | `r2-state-move` | the second state-move phase and its index pins (`b6a9003d69`, `c706e51402`) | 1343 → 2893 (2.15x) | 28 s → 95 s (3.4x) |
    | `pre-push-ratchet-lane` | duration-scaled bounds, host-overload sampling and the `origin/main` comparison (#14357, #14407, #14476, #14477) | 304 → 386 (1.27x) | 108 s → 185 s (1.7x) |
    | `lint-encryption-posture` | the stage-runner ledger rows (#14442) | 394 → 468 (1.19x) | 24 s → 43 s (1.8x) |

  - **Runs.** Nine `workflow_dispatch` runs of one commit, `345b057ac2` (a commit of PR #14706, which was
    squashed, so it is not on main), on two workflows: `ci.yml`
    52312074518, 52324736747, 52336950594, 52350394752 and `main-health-monitor.yml` (dry run)
    52299849565, 52311984019, 52321587612, 52330819835, 52342945983. The count was fixed before the first
    dispatch and no price was read before the last run ended. One run was replaced: 52299840441, whose leg 1
    lost its runner. Two earlier nine-run windows did not land: `d07c3142f6` was refused on five unlisted suites,
    which were made faster together with 13 others, and `e4960b94e5` was accepted but voided when review fixes
    edited priced suites.
  - **Light.** 902 suites, 896 measured and 6 at the floor, total 15150.1 s (main's table: 16007.9 s). Predicted
    legs 1 to 12: 1293.1, 1244.2, 1257.0, 1242.8, 1241.8, 1291.0, 1260.9, 1294.4, 1235.7, 1241.1, 1263.3 and
    1284.6 s. Spread **58.7 s**; 60 rows sit on another leg than on main. Main's assignment at these same prices has a slowest
    leg of 1788 s and a spread of 963 s, so moving the rows alone cuts the slowest light leg by 28%. That is a
    model of the assignment, not a measurement of main before this PR; the saving from the faster suites comes
    on top.
  - **Heavy.** 4 suites, all measured, total 893.9 s. Predicted legs: 247.7, 292.1 and 354.1 s. Spread
    **106.4 s**; `battery-tag-authorship-mutations` moved to leg 1/3. Leg 3/3 is one suite,
    `.github/scripts/test/run-all.sh`, so no assignment can shorten it. Accepted without `--allow-growth`.
  - **Refused, then acknowledged** (both on the list above; medians of the nine runs, after the speed-ups):
    `r2-state-move` 28.2 s → 99.6 s (3.5x, for 2.15x the assertions) and `lint-encryption-posture` 24.1 s →
    43.4 s (1.8x, for 1.19x). `pre-push-ratchet-lane` priced at 130.9 s (1.21x) and was not refused.
  - **Priced before main's last edits.** Main edited the test files of these suites after `345b057ac2`, so they
    keep the price of that commit. It also edited the script that `scripts/lint-orphan-test-suites`,
    `scripts/betterstack-emitter-read-live` and `scripts/lint-anthropic-content-position-live` test. Heavy: `jump-flip-preflight` and `battery-tag-authorship-mutations`. Light: `affected-tests`,
    `argv-bearer-sweep`, `bastion-boot-verify`, `bastion-host-replace-gate`, `battery-tag-authorship`,
    `break-glass-git-data-refusal`, `cf-account-migration-scope`, `changed-path-readers`, `compound-promote`,
    `context-sanitize`, `destroy-guard-counter-web-platform`, `dispatch-web-redeploy`, `fanout-suite-scope`,
    `git-data-host-replace-gate`, `grep-q-pipe-guard`, `guard-vacuity-floor`, `infra-privileged-tier-census`,
    `infra-triggers`, `infra-validation-detect`, `jump-holder-gate`, `lint-encryption-posture`, `npm-publish-oidc`,
    `operator-script`, `r2-p4-fence`, `r2-state-move`, `scheduled-egress-injector-watch`, `scratch-session`,
    `seat-liveness`, `sentry-events-dataset-pins`, `ship-battery-refusal-wait`, `test-affected-derive`,
    `test-affected-derive-cache`, `test-all-affected-{a,b,c,d}`, `test-all-group-affected`, `test-selection-cache`,
    `tunnel-connector-census` and `web1-quiesce-gate`. Main added six suites after it at the 2.2 s
    floor, which #14480 priced from five `merge_group` runs (52879968109, 52876183113, 52872132023, 52866513042 and
    52862341409): `web1-luks-rehearsal-plan-shape`, `web1-luks-rehearsal-workflow`,
    `push-after-commit`, `inngest-stunnel-pqc-13778` (it replaced `inngest-tls-soak-10136`),
    `web-worktree-flush-workflow` and `claude-5-6-watch-14844`.
  - **Regenerated before landing.** Main changed the light tables while this PR waited to merge (#14872, #14890,
    #14891, #14870, #14839). The tables above come from main's tables and the same nine runs (runbook step 6); no
    price was edited by hand.
  - **Caps.** `test-all-infra-coverage-notice` prices at 208.1 s against the 600 s cap.
    `registry-gate-mutation-battery` prices at 189.6 s, so its 961 s exemption row is gone (#11679). No
    cap, bound or timeout was raised.
  - **Reading a slow leg.** Runner speed alone moves a leg a lot: in these nine runs the median suite of a light
    leg took 0.74x to 1.27x its final price (108 legs). In the second window one leg of run 52097729854 took
    58 min because `actions/checkout` hung for 1713 s; its suites took 1718 s, as usual. Read the step times
    before blaming a suite.
- **#14955 (13 light + 2 heavy legs on the same 15 runners, 2026-12-31):**
  - **Why.** In the 12 merge-queue runs listed on epic #11556 for this change, the slowest light leg (1540 to 1720 s)
    took at least 990 s longer than the slowest heavy leg (351 to 598 s), setup included. The light legs set the
    length of `test`.
  - **No re-price.** Both tables were packed again from the committed prices (`--durations`), so only the two legs
    tables changed and their headers name the durations table as source.
  - **Light.** 912 suites, total 15186.5 s. Predicted legs 1126.8 to 1185.2 s, spread **58.4 s** (before: 1241.8 to
    1314.4 s, spread 72.6 s); 91 suites moved. The monitor's old comment "every leg under ~1100 s" (K=12 re-price,
    2026-11) no longer held and is gone.
  - **Heavy.** 4 suites, total 893.9 s. Predicted legs 412.1 and 481.7 s, spread **69.6 s**, the smallest that four
    whole suites allow (before: 247.7, 292.1 and 354.1 s); 2 suites moved.
  - **Replay, not a measurement.** The suite times of the same 12 runs, added up under the new assignment: the
    slowest light leg goes from a median of 1534 s to 1378 s (111 to 214 s less in every run), the slowest heavy leg
    from 355 s to 473 s (highest 557 s). The light legs stay the slowest by at least 774 s. In the replay a moved
    suite keeps the speed of its old runner, which flatters the new leg; a model that corrects for this gives a
    median gain of about 100 to 125 s, so judge the real runs against that.
  - **Bounds unchanged.** No timeout, cap or budget was raised. The sum that keeps a shared heavy leg below 60 min
    is in the comment on `test-scripts-heavy` in `ci.yml`.

## Runner-availability data (why extra legs are not free)

Measured 2026-09-09 over 29 consecutive `main` push CI runs. "Group
occupied" = the predecessor run's `test` had not completed when this run
was created; jobs with `runner_id: null` or zero steps excluded; start
spread measured over the 23 no-`needs:` jobs.

| cohort | n | first-job delay | queue term | start spread |
|---|---|---|---|---|
| group OCCUPIED | 7 (24%) | med 460 s, max 1249 s | med 393 s, max 1245 s | med 68 s, max 913 s |
| group DRAINED | 22 (76%) | med 4 s, max 731 s | 0 | med 412 s, max 1708 s |

The model is additive: time-to-`test` = queue (only when occupied) +
runner availability + execution. The queue binds on ~a quarter of runs;
the window's worst time-to-`test` (4156 s) came from a run whose group
was EMPTY. Cite the cohort shape, not a median — the medians did not
reproduce between the 35-run and 29-run readings while every maximum and
the entire occupied cohort reproduced to the second.

Reproduction (two-stage jq: `gh --jq` does NOT forward `--arg`):

```bash
for p in 1 2 3 4 5 6; do
  gh api "/repos/{owner}/{repo}/actions/runs?event=push&branch=main&per_page=100&page=$p" \
    --jq '.workflow_runs[] | select(.name=="CI") | [.created_at,.id,.conclusion] | @tsv'
done | sort -ru | awk -F'\t' '$1>="<start>" && $1<="<end>"' > ci-win.tsv
while IFS=$'\t' read -r created rid concl; do
  gh api "/repos/{owner}/{repo}/actions/runs/$rid/jobs?per_page=100" > j.json
  jq -r --arg rid "$rid" --arg created "$created" \
    '.jobs[] | [$rid,$created,.name,(.started_at//""),(.completed_at//""),
                (.conclusion//""),(.runner_id|tostring),(.steps|length|tostring)] | @tsv' j.json
done < ci-win.tsv > jobs.tsv
```

`sort -ru` is load-bearing: GitHub's pagination is not stable while new
runs are being created, so a plain `sort -r` can carry the same run on
two pages and inflate the population. The raw `jobs.tsv` is committed at
`knowledge-base/project/specs/archive/20261013-051752-feat-one-shot-7931-5806-ci-concurrency-and-workflow-run-deploy/measurement-jobs-2026-09-09.tsv`.

## Verification surfaces

- `plugins/soleur/test/scripts-shard-totality.test.sh` — both partitions
  union exactly to their statically extracted reference sets; no drop, no
  duplicate, no valid-but-empty assignment.
- `plugins/soleur/test/scripts-shard-manifest.test.sh` — manifest hygiene:
  n == ci.yml leg count, labels ⊆ registered, no dups, every leg pinned,
  provenance present.
- `plugins/soleur/test/scripts-shard-runtime-coverage.test.sh` — toolchain
  parity asserted on both jobs (bun, gitleaks on both; likec4 on test-scripts only).
- `plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh` — the
  synthetic `test` check has six `needs:` jobs; a failed or skipped heavy
  matrix fails it.

- `plugins/soleur/test/ci-shard-wiring.test.ts` (#15088, runs in `test-bun`) refuses
  the edits that make a sharded job stop testing unnoticed: a changed `SCRIPTS_SHARD`,
  group or timeout, an `if:` or `continue-on-error` on a job or its run step, a misspelled
  `want_*` gate, a leg count that disagrees with its table. Each refusal has a mutation
  row. If it goes red on an edit you meant, change the expected value in that file in the
  same commit.
- `legs_ok` in `ci.yml` (job `push-dedupe`) counts the children of every sharded job
  exactly. A leg-count change needs the new number there too, or a merge to `main` runs
  the whole battery again.
- `exit 3` with "owns N suite(s) and started none" from `scripts/test-all.sh`: a CI leg
  that is not on a pull request ran nothing. Look at the `--pr-gated` declarations and the
  relevance check of that leg's suites, not at the matrix (ADR-262, amendment of 2027-01-01).

## Arm-split checklist (#11562 convention, ADR-313)

Splitting a too-long battery into `--rows` `-<letter>` arms touches every
site below — the same commit bumps `DECLARED_TOTAL` and re-splits the
registered ranges, because the bounds check refuses a range the battery
cannot execute.

1. **Registrations**: `run_suite "<stem>-<letter>" bash <file> --rows A-B`
   pairs, one per arm, every registration flagged (a mixed contract reds);
   each `skip_suite` re-run text carries the same `bash <file> --rows A-B`
   line, and `_relevance_declined` counts stay in step (pr-gated arms only).
   A `ci.yml` `rows:` matrix is the other style — its run step consumes
   `--rows "${{ matrix.rows }}"`.
2. **Relevance**: shared `<NAME>_PATHS` array in
   `scripts/lib/test-relevance-paths.sh` + `RELEVANCE_ARRAYS` row in
   `scripts/lint-orphan-test-suites.sh`; `AFFECTED_CONSUMED_EDGES` rows per
   arm label in `scripts/lib/test-affected-paths.sh`; `GATED` rows in
   `scripts/test-all-infra-coverage-notice.test.sh`; pr-battery-gate
   constants (`L_*`/`ARRAYS`/`own_file`/`add_arm`/`arm_id`) in
   `scripts/test-all-pr-battery-gate.test.sh`.
3. **Battery**: `DECLARED_TOTAL` beside the gate comment; source
   `scripts/lib/rows-range.sh`, call `rows_parse_args "$@"`, `in_range`
   once per gated site in file order (ordinal arg where declared),
   `rows_gate_floor` + battery extras at EOF. Optional `ROWS_COUNT_VAR` +
   `ROWS_BLOCK_CASES` per-block case floors.
4. **Regen**: `python3 scripts/regenerate-shard-manifest.py --incremental
   --write` for both TSVs — the distinct-legs post-pass must pin each
   `-<letter>` sibling on a different leg.
5. **Guards**: re-pin totality-mutations' verbatim `run_suite … --rows`
   anchors if the argv lines moved; add declared edges in
   `scripts/lib/test-affected-paths.sh` for every newly flagged (suite, path)
   pair (the accept-table path retired with S4, 2026-11-09).
6. **Adding a row to a `ci.yml` `rows:` matrix battery** (no re-split, the
   last arm only grows) still touches every literal mirror of the arm list.
   For `approval-guard1-mutation` (PR #13848 bumped 430 to 432, PR #14584 bumped it to 440, PR #14681 to 466): in the
   battery, `DECLARED_TOTAL`, `MIN_MUTANTS`, the must-kill census check and
   `MIN_KILLED` (when the row is must-kill), and `MIN_CHECKS` with its
   comment (a new control file or named-detector row also moves the base:
   raise the floor `MIN_UNCONDITIONAL_CHECKS` to the number a rows arm
   prints as `unconditional-check-base=`, and its literal in
   `ci-webplat-mutations-skip.test.sh`; nothing fails if you forget); the last arm in
   `.github/workflows/ci.yml` and in `.github/workflows/main-health-monitor.yml`
   (both `rows:` and the `EXPECTED_LEGS` leg name); and the literal arm lists
   in `plugins/soleur/test/ci-webplat-mutations-skip.test.sh` (including its
   out-of-bounds `--rows 1-<total+1>` probe),
   `plugins/soleur/test/main-health-monitor-workflow.test.sh`,
   `scripts/test-all-webplat-gate.test.sh`, and the mutation anchors in
   `plugins/soleur/test/scripts-shard-totality-mutations.sh`. CI never runs
   the battery without `--rows`, so `MIN_KILLED` and `MIN_CHECKS` are checked
   only by a local full run.
   When the last arm would come near its 1,200 s step limit, move the arm
   boundaries instead of growing it: the same files change, plus every
   earlier arm (PR #14924: 544 to 555 rows, arms 1-202, 203-363, 364-555).
7. **Seeding prices**: a hand-seeded arm price stamps `src=estimate` in
   `scripts/suite-durations.tsv` — never `measured`. An estimate supplies
   weight but stays out of the floor median and the measured-only drift
   accounting; it upgrades to `measured` only when a `--runs`/`--timings-dir`
   pass has real timing rows. (`estimate→measured` / `measured→estimate`
   emit named drift-gate notes; `DRIFT_ROW`/`FLOOR_UNMEASURED` count both
   src classes.)
