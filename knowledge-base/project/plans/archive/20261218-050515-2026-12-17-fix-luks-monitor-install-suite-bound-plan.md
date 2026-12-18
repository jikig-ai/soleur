---
title: "fix(ci): make luks-monitor-install.test.sh fast (exact-output checker speedups + G1G2/G3G4 split) and ratchet _SUITE_BOUNDS shrink-only"
type: fix
date: 2026-12-17
slug: fix-luks-monitor-install-suite-bound
branch: feat-one-shot-13796-luks-monitor-suite-bound
issue: 13796
closes: [13349, 13796, 14339]
priority: p3-low
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix(ci): make luks-monitor-install.test.sh fast, and make `_SUITE_BOUNDS` shrink-only

## Enhancement Summary

**Re-planned on:** 2026-12-17. This is the third shape of this plan. The two earlier shapes (a 720 s `_SUITE_BOUNDS` entry) are superseded, kept below as history, and recorded in `decision-challenges.md`.

**Why it was re-planned.** The operator set two binding policies on 2026-12-17:
- **P1.** Never fix a slow or timing-out test by raising its timeout or bound, in a PR, a workflow or a skill.
- **P2.** Work steadily toward a total test-suite plus merge-queue time under 5 minutes. Every fix reduces wall time and never adds to it.

These override the CTO's Option A (720 s). The CTO ruled again under P1/P2: **D + C** (see Overview).

**Agents used:**
- across plan, plan-review, deepen and the re-plan:
  - `soleur:engineering:cto` (×4: Option A; a devex review; a second ruling on slow-runner evidence; the P1/P2 ruling D + C)
  - `repo-research-analyst`
  - `learnings-researcher`
  - `functional-discovery`
  - `architecture-strategist`
  - `code-simplicity-reviewer`
  - a sharp-edges catalogue pass
  - a verify-the-negative and attribution pass
- my own work:
  - a cProfile of the checker
  - a scratch prototype of the D edits, with a verdict-equivalence diff
  - the P2 baseline measurements

### Key Improvements

1. **The fix reduces work instead of allowing more time (P1).** It makes four exact-output checker edits. In a scratch prototype they cut checker CPU from 3.2-3.9 s to 1.3-1.7 s per run, and all 111 verdict rows came out byte-identical apart from random tmpdir paths. It also splits the 76 mutation rows by group across two legs.
2. **The rule becomes mechanical.** Three changes:
   - A shrink-only ratchet test over `_SUITE_BOUNDS` and the 360 s default fails when an entry is added or a value grows, with a message that names P1.
   - The runner's H4 attribution comment and the map header are rewritten.
   - The rule has one owning reference, `plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md`, with a pointer from `plan-sharp-edges.md`.
3. **#14339's deferred speed-up is folded in.** This PR closes #13349, #13796 and #14339.

### New Considerations Discovered

- **The artifact sample hid kills.** When a leg is re-run, both attempts upload a `suite-timings-infra-1` artifact, and `gh run download -n` returns only the re-run's copy. Attempt-1 logs show 5 kills on 2026-12-17 alone.
- **The kills follow slow runners, not leg contents.** On the same SHA with the same co-tenant suites, a failed attempt ran the leg about 1.35-1.45x longer than its re-run. ci-deploy also went RED at its 900 s bound once; the evidence is on #13062.
- **The G1 scan dominates the checker.** It visits about 333k lines in about 1M regex searches. Every pattern it applies needs the literal `luks-monitor`, so skipping files without that literal is exact.
- **A cross-run parse cache (D+) would mostly miss.** 56 of the 76 rows mutate an input that feeds the concatenated `.tf` blob.
- **P2 baseline (filed as #14345).**
  - Merge-queue `ci.yml` run wall time: p50 2357 s, p90 3255 s.
  - Infra Validation run wall time: p50 1081 s.
  - `deploy-script-tests` legs 1-4: p50 702, 642, 551 and 819 s.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

**The suite.** `apps/web-platform/infra/luks-monitor-install.test.sh` guards the web-1 LUKS monitor installer.
- Its outer run executes one Python checker that emits 111 verdicts.
- It then runs 76 mutation rows (G1 15, G2 17, G3 14, G4 30). Each row edits a copy of one input and re-runs the **whole** file against it with `LMI_MUTANT=1`, so one run is about 77 serial inner runs.

**The failure.** A normal CI runner takes about 230 s for the suite. On a slow runner it is killed at the 360 s default bound (rc=124) while every assertion is green. The kill fails `deploy-script-tests (2/4)`, and each one costs a leg re-run. Issues #13349 and #13796 track this flake, and #14339 tracks the deferred speed-up. This PR closes all three.

**Fix: CTO ruling under operator policy P1/P2, 2026-12-17: D + C.**

1. **D — four exact-output checker edits:**
   - a `strip()` fast path for lines with no `#` and no `//`;
   - `balanced()` via `re.finditer('[{}]')`;
   - `yaml` `CSafeLoader` with a `SafeLoader` fallback, logged;
   - the G1 scan skips files that do not contain `luks-monitor`.
2. **C — split the rows by group:**
   - With no argument, `luks-monitor-install.test.sh` keeps the outer run plus G1+G2 (32 rows), on leg 2.
   - A new thin wrapper, `luks-monitor-install-g34.test.sh`, runs `exec bash "$DIR/luks-monitor-install.test.sh" --rows=g34`, i.e. the outer run plus G3+G4 (44 rows). It is pinned to leg 3.
   - Inner runs (`LMI_MUTANT=1`, no argument) always run the full 111-verdict checker. There is one checker source, so the G4 sha256 pin cannot drift.
3. **The rule becomes mechanical:**
   - a shrink-only `_SUITE_BOUNDS` ratchet test plus a baseline TSV;
   - the H4 comment and map-header rewrite;
   - the owning rule in `determinism-checklist.md`;
   - a pointer in `plan-sharp-edges.md`.
   - `plugins/soleur/agents/engineering/cto.md` gets a P1 pointer as well. **The coordinator makes that edit on the main thread, not this PR's work phase.**

**Projection** (CTO, from the prototype's 1.0-1.8 s per inner run, using 1.6 s):

| Suite | Inner runs | Normal | At the 1.56x slow-runner factor | Fraction of the 360 s bound (slow runner) |
|---|---|---|---|---|
| main (G1+G2) | 33 | about 53 s | about 82 s | 0.23x |
| `-g34` (G3+G4) | 45 | about 72 s | about 112 s | 0.31x |

Target: p90 under 180 s on a slow runner (0.5x the bound). Both halves project at or under 0.32x of the bound.

**Leg effects:**
- **Leg 2** loses about 177 s of luks CPU. That also eases the pressure on its co-tenant `ci-deploy.test.sh`, which sits at 878 s against a 900 s bound (#13062).
- **Leg 3** gains about 72 s. Its p50 goes from 551 s to at most about 625 s, still below legs 1, 2 and 4.
- **Max-of-legs wall time does not rise (P2).**
- **Total CPU** for the suite falls about 1.8x.

### Superseded rulings (history)

- **CTO, 2026-12-17, first ruling, Option A:** add `"apps/web-platform/infra/luks-monitor-install.test.sh=720"` to `_SUITE_BOUNDS`.
- **CTO, 2026-12-17, second ruling** (on the coordinator's slow-runner evidence): keep Option A, no split, no rebalance.
- **Both superseded by operator policy P1** (raised bounds are forbidden). The earlier analysis still stands as evidence: the measurements, the slow-runner mechanism, and why a base/mutation split or a rebalance does not help. It is kept in Research Insights.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality | Plan response |
|---|---|---|
| "Re-measure on CI (`regenerate-shard-manifest.py --runs 5`)" (#13796) | Ran in dry-run mode (`--group infra --runs 5`, no `--write`). The median over green main runs is about 230 s, matching the committed `234000 measured`. The regen reads green runs only, so it cannot see the slow tail. Attempt-1 job logs can (§Attempt-1 kills). | Do **not** `--write`: a full pass moves 17 unrelated suites. The two luks rows in `suite-durations.tsv` and `suite-shard-legs.tsv` are edited by hand (C forces it, because the registration gate requires both TSVs to list the same suites). |
| "…or split the G1–G4 mutation matrix into a sibling `-mutation` suite" (#13796) | A base/mutation split moves about 231 s into the sibling, because the base part is about 3 s. Only a split of the rows themselves (G1+G2 vs G3+G4) shortens each suite. | C splits the rows by group and adds the D speedups. One checker source; the sibling is a thin `exec` wrapper. |
| "raise the bound with a recorded reason" (#13796, #13349) | Forbidden by operator policy P1 (2026-12-17). | Not done. A ratchet test now blocks it mechanically. |
| "move it to the critical-path front of its leg" (#13349) | It already starts at `start_offset=+0s`. | Nothing to change. |
| "Infra Validation is not a required check (#6480)" | Correct. | The fix still matters: kills cost leg re-runs and teach people to ignore the signal. |
| Runner header: "Default 360s is ~1.75x the heaviest measured suite (205 s…)"; "nine override entries" in the workflow | Stale (#14340). | The map-header text this PR rewrites is limited to the P1 sentence. The rest of the stale prose stays in #14340. |

## Research Insights

### Premise Validation (Phase 0.6)

- #13349, #13796 and #14339 are all **OPEN** (verified 2026-12-17). No merged PR closes any of them.
- Collision precheck: the only open PR naming #13796 is **#14338**, this branch's draft.
- Paths exist on this branch, which is cut from main `e1e717fad2`:
  - the suite (1354 lines; checker heredoc at lines 95-1031; mutation block from `if [[ -z "${LMI_MUTANT:-}" ]]`; floor `MIN_ASSERTIONS=$((111 + ${_lmi_mut_floor:-76}))`);
  - the runner (`_SUITE_BOUNDS=(`, 20 entries; `SOLEUR_SUITE_TIMEOUT_DEFAULT="${SOLEUR_SUITE_TIMEOUT_DEFAULT:-360}"`; `export SOLEUR_SUITE_TIMEOUTS="${_SUITE_BOUNDS[*]}"`);
  - the TSV rows `luks-monitor-install.test.sh	234000	measured` and `luks-monitor-install.test.sh	2`.
- ADR corpus: ADR-133 says "Contention-slowdown stays owned by `_SUITE_BOUNDS`". P1 overrides that ownership. This PR changes the attribution comment so the H4 class is owned by "make it faster or split it", with the map shrink-only. ADR-133's wording is now stale on this point and is not amended in this PR. It is noted under Dependencies & Risks as an ADR follow-up for the work phase to file.

### Property List (Phase 0.6b)

1. **P1-prop:** A green run of each luks half on a slow CI runner finishes well inside the existing 360 s default bound. Target: p90 under 180 s.
2. **P2-prop:** No change adds wall time to any leg's critical path or to the merge queue. No bound is added or raised, here or later (ratchet).
3. **P3-prop:** Guard coverage is unchanged:
   - all 111 checker verdicts and all 76 mutation rows still run (32 + 44, partitioned exactly);
   - `EXPECT_ONLY` sole-failure rows still prove isolation;
   - the G4 `FORENSIC_PRINT_SHA256` pin and the bytes it hashes are unchanged.
4. **P4-prop:** A real hang still turns RED under the suite's own name (rc=124 at 360 s), inside the leg's `timeout-minutes`.
5. **P5-prop:** `_SUITE_BOUNDS` and the default can only shrink. Growth fails a test whose message names policy P1.

### Cut List (Phase 0.6b)

- **Raising a bound (A, 720 s):** forbidden by P1. **Cut.**
- **Cross-run parse cache (D+):** 56/76 rows mutate an input that feeds the concatenated `all_tf` blob or the G1 scan, so whole-blob keys miss on about 70% of rows. A per-file cache projects about 168 s on a slow runner (a 7% margin, unverified) and adds a trust surface to a checker that guards against secrets in public logs. **Cut** (CTO).
- **In-suite row parallelism (E):** adds CPU to leg 2, where `ci-deploy.test.sh` is already at 878 s against 900 s. Pushing it over adds re-runs and wall time, which breaks P2. **Cut** (CTO).
- **Base/mutation sibling (B):** only moves about 231 s. **Cut.**
- **Leg rebalance (G):** the failed and passing attempts had the same leg contents. **Cut.**
- **`regenerate-shard-manifest.py --write`:** moves 17 unrelated suites. **Cut**, in favour of a 2-row hand edit.

### Value-Proposition Measurement (Phase 0.6c)

The saving is measured, not asserted:
- **Per run:** checker CPU per inner run goes from 3.2-3.9 s to 1.3-1.7 s, by `bash /tmp/…/prof/cpu.sh` (bash `time` around `python3 <checker>` with the suite's `LMI_*` env), 3 rounds, local, load 10-23.
- **Totals:** total suite CPU falls about 1.8x. The leg-2 share falls from about 230 s to about 53 s.
- **Failure rate:** at least 4/40 artifact runs and 5 attempt-1 legs on 2026-12-17 were killed. Each kill cost a re-run of about 640-720 s.

### CI measurement (evidence; first measured for the superseded 720 ruling)

40 `suite-timings-infra-1` artifacts (leg 2/4) from the most recent Infra Validation success/failure runs, 2026-12-16..17:

| Stat | Value |
|---|---|
| n | 40 |
| min | 201 s |
| p50 | 231 s |
| p75 | 301 s |
| p90 | 357 s |
| killed at 360 s | 4 of 40: 50099447170 (main push), 50041808254, 50019911044, 49973100820 |

The killed rows are censored at 360 s, so p90 is a lower bound.

### Attempt-1 kills and the slow-runner mechanism (2026-12-17)

- **The artifact sample hides kills.** When a failed leg is re-run, both attempts upload an artifact with the same name. Run 50063050478 holds two `suite-timings-infra-1` artifacts (13:41:49Z and 14:04:22Z), and `gh run download -n` returned only the re-run's.
- **Authoritative source:** `gh api repos/jikig-ai/soleur/actions/runs/<id>/attempts/1/jobs`, then `gh api --allow-escape-sequences repos/jikig-ai/soleur/actions/jobs/<job-id>/logs | grep 'suite exceeded its'`.
- **Kills on 2026-12-17:** runs 50063050478 (PR #14289), 50081621602 (PR #14307), 50101270541 (PR #14308), 50108381650 (PR #14293) and 50019911044. Each read `rc=124 elapsed=360s start_offset=+0s` and cost one leg re-run.
- **Leg weights are balanced:** 1969, 2227, 2261 and 2302 s for legs 1-4, all `-P 4`.

| Run | attempt 1 leg 2 | re-run leg 2 | ci-deploy finished (attempt 1) | ci-deploy on re-run |
|---|---|---|---|---|
| 50063050478 | 922 s | 718 s | +861 s | 659 s |
| 50081621602 | 969 s | 676 s | **RED, rc=124 at its 900 s bound** | 625 s |
| 50101270541 | 929 s | 642 s | +866 s | — |
| 50108381650 | 913 s | (re-run in progress) | +855 s | — |
| 50019911044 | 771 s | 558 s | +696 s | — |

**The mechanism.** A slow runner stretches the whole leg about 1.35-1.45x. luks dies once its normal ~230 s stretches past about 1.56x. Because the cause is the runner, the fix has to be less work per suite. ci-deploy's matching evidence is on #13062.

### Why the suite is slow: the profile and the prototype

**cProfile of the checker** (one inner run; 9.27 s profiled, about 3.3 s real):

| Function | Calls | Cumulative | Notes |
|---|---|---|---|
| `strip()` | 27,766 | 3.38 s | called per line by the G1 scan, and on whole files |
| `local_lists` | — | 1.88 s | mostly `balanced()` |
| `balanced()` | — | 1.79 s | char-by-char brace matcher |
| `yaml.safe_load` | 1 | 0.73 s | the 6447-line `apply-web-platform-infra.yml` |
| module-level loops | — | 0.98 s | |
| `re.search` | 997k | 0.82 s | mostly the G1 scan over about 333k lines of `infra/`, `.github/workflows`, `.github/actions` and `scripts/` |
| subprocess runs | 14 | about 0.4 s | |

The checker is about 90% of an inner run: 3.3 s of 3.7 s.

**Prototype.** Built in scratch, not committed. The edits are made by `/tmp/claude-1000/s/396542970789/scratchpad/prof/mkfast.py` and `mkfast2.py`.

| Edit | Why it is exact |
|---|---|
| `strip()`: return a line unchanged when it contains neither `#` nor `//` | The loop would append every character unchanged. |
| `balanced()`: walk `re.finditer('[{}]', src, start)` | Same depth arithmetic. When the braces never balance it returns `src[start:len(src)-1]`, as before. |
| `yaml.load(…, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))` | 0.373 s → 0.011 s, with output `==` equal on this file. |
| G1 scan: `if not any("luks-monitor" in l for l in lines): continue` | START, DEP and BUS all require that literal on the matched line. Comment-dropping and `strip` only remove characters, so they cannot create the literal. |

| | CPU per checker run | Wall per checker run |
|---|---|---|
| Before | 3.2-3.9 s | 3.0-4.2 s |
| After | 1.3-1.7 s | 1.0-1.8 s |

All 111 rows were byte-identical except random `/tmp/tmp.*` paths in the detail column (`sed -E 's#/tmp/tmp\.[A-Za-z0-9]+#TMP#g'`, then `cmp`).

**Why D alone is not enough.** 77 × about 1.6 s ≈ 120 s normal, about 190 s on a slow runner. That misses the 180 s target, hence C.

### P2 baseline (2026-12-17, filed as #14345)

| Surface | n | p50 | p90 | max |
|---|---|---|---|---|
| `ci.yml` merge-queue runs (success, created → updated) | 33 | 2357 s | 3255 s | 4073 s |
| Infra Validation runs (created → updated, includes re-runs) | 25 | 1081 s | 1803 s | 2459 s |
| `deploy-script-tests (1/4)` job wall time | 25 | 702 s | 878 s | — |
| `deploy-script-tests (2/4)` job wall time (latest attempt) | 25 | 642 s | 776 s | — |
| `deploy-script-tests (3/4)` job wall time | 25 | 551 s | 658 s | — |
| `deploy-script-tests (4/4)` job wall time | 25 | 819 s | 893 s | — |

The commands are recorded in #14345.

### Repo-research findings

- **Infra suite registration.** Infra suites are registered by being a `*.test.sh` under `apps/web-platform/infra/`, which `run-registered-suites.sh` finds with `find "$SOLEUR_INFRA_DIR" -type f -name '*.test.sh'`. `.github/scripts/test/test-infra-suite-registration.sh` requires `suite-durations.tsv` and `suite-shard-legs.tsv` to list the same suites (around lines 520-528). Suites missing from the tables hash into a leg by design (around line 88). The ratchet test needs no table row: its name hashes to leg 3.
- **Consumers of the suite's file name or floor.** Each must be checked at work time:
  - `scripts/guard-vacuity-floor.test.sh`. The suite is a `PROMOTED_FILES` member, and around line 1086 the guard builds a mutant from its `MIN_ASSERTIONS` floor shape, the line directly above the `if`. The g34 wrapper has no floor of its own (it `exec`s), so the work phase must confirm the guard neither misclassifies the wrapper nor loses the main file's floor.
  - `scripts/lib/test-affected-paths.sh` (around line 4391, declared edge #11631).
  - `.claude/hooks/grep-q-pipe-guard.test.sh`.
  - `apps/web-platform/infra/web-host-provisioner-parity.test.sh` and `web-host-provisioner-parity-mutation.test.sh`.
  - `apps/web-platform/infra/workspaces-boot-unlock.test.sh`.
  - `apps/web-platform/infra/workspaces-luks-provision.sh`.
- **The G4 pin.** `FORENSIC_PRINT_SHA256 = "9686b7fdc5f0b1b91b115d212469248cc5056171455a3e676b2c16271ec96400"` hashes `g4_script`, the forensic print extracted from the workflow/tf. It does not hash the checker's own code, so D and C cannot move it as long as the extraction code and its inputs are untouched.
- **What already parses `_SUITE_BOUNDS`.** Nothing: no test or lint parses it today. The ratchet is the first.
- **Closest precedents for a ratchet:**
  - `scripts/guard-vacuity-floor.test.sh`, the shrink-only deferred ledger ("the ledger SHRINKS rather than the ratchet grow");
  - `scripts/required-check-wallclock-bounds.tsv` with `wallclock-p90-watch.yml`, a committed-bounds ratchet.

### Applicable learnings

- `2026-10-18-a-bound-sized-from-one-contended-sample-was-1-12x-not-1-35x.md` led the superseded ruling. Under P1 its lesson now reads: a measured bound is never the fix.
- `2026-12-09`: a runner edit switches on the nested infra battery, which takes hours locally. Run targeted suites only.

### Stack skills and network gate

- Shell and Python only, so no stack-skill match. Phase 1.4 / 4.5: the `timeout` token here is the runner's own per-suite `timeout`, not a network symptom. Not applicable.

## Proposed Solution

### 1. D — exact-output checker speedups (`luks-monitor-install.test.sh`, checker heredoc)

The four edits listed under §Why the suite is slow, applied to the heredoc between `python3 - > "$SCRATCH/verdicts.tsv" <<'PY'` and its closing `PY`. Add one line that logs the loader in use (e.g. `print("NOTE\tyaml loader=%s" % …, file=sys.stderr)`, or a verdict-neutral stderr line), so a runner without libyaml is visible. Do not touch:
- the `g4_script` extraction;
- `FORENSIC_PRINT_SHA256`;
- any `check(...)` name or condition.

### 2. C — row selection by group, plus a thin sibling wrapper

- **Argument parsing.** The outer run takes an optional argument: none means G1+G2; `--rows=g34` means G3+G4; anything else is `exit 2`. Selection comes **only** from the argument, never from an inherited env var, so a stray env cannot silently empty a half.
- **Inner runs** (`LMI_MUTANT=1 bash "$SELF"`, always with no argument) skip the mutation block and run the full checker, as today.
- **Per-row gating.** Each `mutate`/`extra` call is guarded by its group (G1/G2 vs G3/G4). The cleanest form is a `sel_ok <label>` predicate inside `mutate()`/`extra()` that returns early for out-of-selection labels without counting them.
- **Exact-partition checks in the outer run.** Each is an `ok`/`no` verdict:
  - `mut_rows` equals the selection's literal: 32 for g12, 44 for g34.
  - Every `EXPECT_FAIL` key's group prefix (`G1-`…`G4-`) belongs to exactly one selection, and 32 + 44 == 76. A row routed to neither half reds.
- **Floor.** `MIN_ASSERTIONS` keeps its shape on the line directly above its `if` (`scripts/guard-vacuity-floor.test.sh` slices it). The mutation term becomes the per-selection literal: `111 + 32` for the default selection and `111 + 44` for g34, plus the new partition verdicts. Inner runs stay at 111. The exact arithmetic form must be one the floor guard recognises; verify by running it.
- **New file `apps/web-platform/infra/luks-monitor-install-g34.test.sh`.** A shebang, `set -euo pipefail`, a header comment (why it exists: P1/P2; #13349/#13796/#14339; "do not add assertions here — the checker is single-sourced"), and `exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/luks-monitor-install.test.sh" --rows=g34`.

### 3. Shard tables (hand edit, two files)

- `suite-durations.tsv`: change the main row from `234000 measured` to its half's local measured median, marked `estimate` until CI measures it. Add a `luks-monitor-install-g34.test.sh` row the same way. Keep the file's sort order.
- `suite-shard-legs.tsv`: keep the main row on leg `2`, and add the g34 row on leg `3`.
- Do not run `regenerate-shard-manifest.py --write`.

### 4. Runner comments (`run-registered-suites.sh`, comment-only)

- **H4 lines (around 107-108).** Replace with: "H4 CPU/disk contention → suite exceeds its bound (rc=124) — CONFIRMED class. Fix by making the suite faster or splitting it; never by adding or raising a `_SUITE_BOUNDS` entry or the default (operator policy P1, 2026-12-17; pinned by suite-bounds-ratchet.test.sh)."
- **Map header (around 709-714).** Replace "add an entry when a suite lands that legitimately exceeds the default" with "the map is shrink-only: a suite over the default is made faster or split, never given an entry (P1)".
- No entry is added, and no value or default changes.

### 5. Ratchet test (`apps/web-platform/infra/suite-bounds-ratchet.test.sh`, plus `apps/web-platform/infra/suite-bounds-baseline.tsv`)

**Baseline file.**
- A header: `# shrink-only — operator policy P1 (2026-12-17)`, then `# default=360`.
- Then 20 rows of `path<TAB>secs`, sorted with `LC_ALL=C`.

**How the map is read.** A static parse; never `source` the runner or call `--list`, which does not print bounds. Inside the `^_SUITE_BOUNDS=(` … `^)` block, each line must be blank, a comment, or `^  "<path>=<int>"$`. Anything else fails closed.

**Structural checks on the runner:**
- exactly one `_SUITE_BOUNDS=(` line;
- no `_SUITE_BOUNDS+=` and no `_SUITE_BOUNDS[` assignment anywhere;
- exactly one `SOLEUR_SUITE_TIMEOUT_DEFAULT=` line, carrying the literal;
- exactly one `export SOLEUR_SUITE_TIMEOUTS="${_SUITE_BOUNDS[*]}"`;
- no file under `.github/` sets `SOLEUR_SUITE_TIMEOUT_DEFAULT` or `SOLEUR_SUITE_TIMEOUTS`.

**Verdicts:**
- An added entry, a grown value or a raised default fails with a message naming **policy P1** and pointing to `determinism-checklist.md`.
- A baseline looser than the runner (a value shrank, or an entry was removed) fails with "tighten the baseline in this PR", so a later PR cannot regrow it unnoticed.

**Self-tests.** Synthesized runner fixtures in a `mktemp -d`. Each of these must fail:
- a raised value;
- an added entry;
- a raised default;
- a `+=` append;
- a workflow env override;
- a second `_SUITE_BOUNDS=(` block.

A shrunk value must pass the P1 check and fail the tightness check.

**Floor.** A `MIN_ASSERTIONS`-style floor in the shape `scripts/guard-vacuity-floor.test.sh` recognises.

### 6. Rule reference (one owner, one pointer)

- **`plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md`:** add a short section, "Slow or timing-out tests". It says:
  - fix by reducing work: exact-output speedups, removing redundant re-runs, splitting into sibling suites on other legs;
  - **never** raise a timeout, a suite bound, a `_SUITE_BOUNDS` entry or the default;
  - it cites operator policies P1 and P2 (2026-12-17) and the ratchet test;
  - the contention paragraph's "never bump a timeout" sentence cross-references the new section.
- **`plugins/soleur/skills/plan/references/plan-sharp-edges.md`:** one bullet pointing to that section.
- AGENTS.md and AGENTS.rules.md are **not** edited (`cq-agents-md-tier-gate`: the rule is domain-scoped).

### 7. `plugins/soleur/agents/engineering/cto.md`: outcome and trade-off bar (main-thread edit)

The coordinator edits this file on the main thread, in this worktree. The work phase must **not** touch it. The CTO's suggested content was one bullet after the "PQC compatibility rulings" bullet: never rule to raise a test timeout or bound; rule to make the suite faster or split it. The coordinator owns the final wording.

## Implementation Phases

### Phase 1 — D (checker speedups)

1. Apply the four edits to the checker heredoc, plus the loader log line.
2. **Equivalence check.**
   - Extract the checker from `git show "$(git merge-base origin/main HEAD)":apps/web-platform/infra/luks-monitor-install.test.sh` (the old one) and from the working tree (the new one).
   - Run both with the suite's default `LMI_*` env (see `/tmp/…/prof/bench.sh` for the env block).
   - Normalize `/tmp/tmp.*` paths and `cmp` the verdict TSVs. They must be identical.
   - Repeat for every mutation configuration. Use a scratch-only copy of the suite whose `mutate`/`extra` also run the old checker on the same mutated input and `cmp` the two TSVs. That copy is not committed.
   - Expected result: 77 identical pairs.

### Phase 2 — C (row split, wrapper, tables)

1. Add `--rows` parsing, the `sel_ok` gating, the partition verdicts and the per-selection floor.
2. Create the g34 wrapper.
3. Hand-edit both TSVs.
4. Run each half directly:
   - `bash apps/web-platform/infra/luks-monitor-install.test.sh`
   - `bash apps/web-platform/infra/luks-monitor-install-g34.test.sh`

   Both must exit 0. Combined, their `mutation … -> rc N via […]` grade lines must equal the old single run's 76 grade lines (after stripping the `$RANDOM` copy suffixes).
5. Record 5 runs of each half under local load (wall seconds).

### Phase 3 — the ratchet, comments, rule

1. Create the baseline TSV from the current map. Expect 20 rows and `default=360`.
2. Create the ratchet test, including its self-tests.
3. Rewrite the H4 comment and map header (comment-only).
4. Edit `determinism-checklist.md` and `plan-sharp-edges.md`.

### Phase 4 — Verify locally (targeted; no full battery)

Run these and nothing broader:
- `bash apps/web-platform/infra/suite-bounds-ratchet.test.sh`
- `bash apps/web-platform/infra/run-registered-suites.sh --list | grep -cF luks-monitor-install` (prints `2`)
- `bash .github/scripts/test/test-infra-suite-registration.sh`
- `bash scripts/guard-vacuity-floor.test.sh` (or its targeted form, if it has one)
- `bash .claude/hooks/grep-q-pipe-guard.test.sh`
- `bash apps/web-platform/infra/web-host-provisioner-parity.test.sh`

Then `git diff --stat "$(git merge-base origin/main HEAD)" HEAD`. Under `apps/` it may list only:
- the suite;
- the wrapper;
- the two TSVs;
- the runner;
- the ratchet test;
- the baseline.

Also check that `git diff "$(git merge-base origin/main HEAD)" HEAD -- apps/web-platform/infra/luks-monitor-install.test.sh | grep -c FORENSIC_PRINT_SHA256` prints `0`.

Do **not** run `scripts/test-all.sh` or a full `run-registered-suites.sh` locally. A runner edit switches on the nested battery, which takes hours.

### Phase 5 — CI evidence

1. Push. Then dispatch Infra Validation at least 4 more times on the PR head (`gh workflow run infra-validation.yml --ref feat-one-shot-13796-luks-monitor-suite-bound`; `workflow_dispatch` exists in `infra-validation.yml`), for at least 5 observations.
2. For each run, read each half's elapsed time:
   - from the leg logs: `RED`/`PASS` lines, `SOLEUR|` timing lines;
   - or from the `suite-timings-infra-*` rows of that run's **latest** attempt;
   - plus attempt-1 logs for any re-run.

## Files to Edit

- `apps/web-platform/infra/luks-monitor-install.test.sh`: the D edits, `--rows` selection, the partition verdicts and the per-selection floor.
- `apps/web-platform/infra/suite-durations.tsv`: main row re-weighted, g34 row added.
- `apps/web-platform/infra/suite-shard-legs.tsv`: g34 row pinned to leg 3.
- `apps/web-platform/infra/run-registered-suites.sh`: the H4 comment and map-header comment only. No entry or value change.
- `plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md`: the "Slow or timing-out tests" section and the cross-reference.
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md`: a one-line pointer.
- cto.md: outcome and trade-off bar (main-thread edit). `plugins/soleur/agents/engineering/cto.md` is edited by the coordinator on the main thread, not by the work phase.

## Files to Create

- `apps/web-platform/infra/luks-monitor-install-g34.test.sh`: a thin `exec … --rows=g34` wrapper.
- `apps/web-platform/infra/suite-bounds-ratchet.test.sh`: the shrink-only ratchet, with self-tests.
- `apps/web-platform/infra/suite-bounds-baseline.tsv`: the committed baseline (20 entries plus the default).
- Planning artifacts: this plan, `tasks.md`, `decision-challenges.md`.

## Open Code-Review Overlap

- #8890 (review record for #8763, the K=4 matrix) mentions "serial-calibrated `_SUITE_BOUNDS` under `-P4` contention". **Acknowledge:** this PR removes the need for a bound for this suite and makes the map shrink-only, but #8890 is a multi-finding ledger and stays open.

## Alternative Approaches Considered

| Option | Verdict | Why |
|---|---|---|
| A. `_SUITE_BOUNDS` entry at 720 s | **Superseded / forbidden** (operator policy P1) | Chosen by the CTO twice earlier on 2026-12-17. A raised bound adds CI and merge-queue time and hides growth. |
| B. Move the 76 rows into a base/mutation sibling | Rejected | Moves about 231 s; the base part is about 3 s. |
| **C. Split rows G1+G2 / G3+G4 across two legs** | **Chosen** (with D) | The only split that shortens each suite. It is a thin wrapper with one checker source, so the G4 pin cannot fork. |
| **D. Exact-output checker speedups** | **Chosen** | About 2.5x less checker CPU, verdicts byte-identical (prototype). Not enough alone: about 190 s on a slow runner. |
| D+. A cross-run parse cache in TMPDIR | Rejected (CTO) | Misses on about 70% of rows. Thin margin. Adds a trust surface to a secrets-leak guard. |
| E. Parallel mutation rows inside the suite | Rejected (CTO) | More CPU on the leg ci-deploy shares at 878/900 s, so more re-runs and more wall time (P2). |
| F. `regenerate-shard-manifest.py --write` | Rejected | Moves 17 unrelated suites. |
| G. Rebalance leg 2/4 | Rejected | Leg contents are not the variable. |
| H. Physically duplicate the checker into two files | Rejected (CTO) | Doubles the surface of the security-reviewed G4 pin. |
| I. Scope inner runs to one group | Rejected (CTO) | Changes what the rows prove (EXPECT_ONLY needs every check) and needs a floor per scope. |

**CTO dissent (recorded):**
- **Residual risk.** The G3/G4 rows now depend on the wrapper staying registered. The partition verdicts and floors catch a misrouted row, but not a deleted wrapper. The work phase must check whether any registration or nesting check rejects a suite that `exec`s another.
- **What would remove C.** If D alone measures 1.0 s or less per inner run on CI, D alone gives about 120 s on a slow runner, and C could be dropped.
- **Ratchet strictness.** The tightness check goes beyond the brief's "shrinking passes" on purpose: it closes the regrow loophole.

## Non-Goals

- Adding, raising or re-pinning any `_SUITE_BOUNDS` value or the default (P1). The ratchet forbids it.
- `ci-deploy.test.sh` (878 s weight against a 900 s bound) and its split: tracked in #13062. The slow-runner evidence is posted there.
- The stale runner prose beyond the two P1 sentences, and the boot-unlock 1200 s bound equal to the leg ceiling: #14340. Under P1, #14340's fix must be a speedup or split, never a raise.
- Amending ADR-133's "owned by `_SUITE_BOUNDS`" wording: the work phase files an ADR follow-up (see Dependencies & Risks).
- The repo-wide 5-minute target (P2): tracked in #14345. This PR is one step toward it.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing. The worst cases are a red Infra Validation leg (a broken suite, wrapper or ratchet) or a silently weakened guard. A misrouted or dropped mutation row is caught by the partition verdicts and floors. A weakened checker is caught by the Phase 1 equivalence check and by review.
- **Not production-inert.** The diff is under `apps/web-platform/infra/`, so the merge fires two push workflows:
  - **`web-platform-release.yml`** (`paths: apps/web-platform/**`): cuts a release and redeploys an identical image. `apps/web-platform/.dockerignore` excludes `infra/` and re-includes only named host files. None of the files this PR touches are among them, so the image bytes do not change.
  - **`apply-web-platform-infra.yml`** (`paths: apps/web-platform/infra/**`): runs its push-triggered targeted apply against prd state. No `.tf` reads or hashes any touched file, so the expected plan is `No changes`.

  Merging authorizes both runs, so the PR body's first line says so (AC9), and AC10 verifies both.
- **If this leaks, the user's data / workflow / money is exposed via:** no new exposure. The suite guards a public-log forensic print. Its `FORENSIC_PRINT_SHA256` pin and the extraction it hashes are unchanged (AC4). No cache or new env input is trusted for verdicts.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** test-only and CI-only changes. A total failure produces a red CI check, or a guard regression that the equivalence check and review catch before merge.
- `threshold: none, reason: every touched path under apps/web-platform/infra/ is a CI/local test suite, a shard table, a test-runner comment or a ratchet test; none executes on a production host, enters the web-platform image (.dockerignore excludes infra/), or handles user data.`

## Observability

```yaml
liveness_signal:
  what: Infra Validation deploy-script-tests legs render each luks half (main on leg 2/4, -g34 on leg 3/4) and suite-bounds-ratchet as PASS or `RED <path>`, and upload each suite's duration to that leg's suite-timings-infra-N artifact
  cadence: every Infra Validation PR run touching the infra tree, plus workflow_dispatch; on main pushes only when the run is not a proven duplicate of the merged PR's green run (pr_duplicate gate, #8919)
  alert_target: the PR's Infra Validation check status, and main-health-monitor for main
  configured_in: .github/workflows/infra-validation.yml (deploy-script-tests job, Upload suite timings step), apps/web-platform/infra/suite-shard-legs.tsv (leg pins), apps/web-platform/infra/run-registered-suites.sh (per-suite bound and RED rendering)

error_reporting:
  destination: GitHub Actions check run on the PR or main commit (Infra Validation)
  fail_loud: the leg log line `RED  <suite path>` with rc and elapsed seconds, plus the infra-suite-logs-N artifact; the ratchet's failure line names operator policy P1

failure_modes:
  - mode: a luks half is slow again on a slow runner (suite growth or runner degradation)
    detection: its elapsed seconds in suite-timings-infra-N; at the extreme, an rc=124 RED at the unchanged 360 s bound
    alert_route: Infra Validation check red; the fix path is a speedup or a further split (determinism-checklist.md), never a bound
  - mode: a mutation row is dropped or routed to neither half
    detection: the outer run's partition verdicts (mut_rows equals the selection literal; every EXPECT_FAIL key in exactly one selection; 32 + 44 == 76) and the MIN_ASSERTIONS floor
    alert_route: Infra Validation check red on the PR
  - mode: someone adds or raises a _SUITE_BOUNDS entry or the default
    detection: suite-bounds-ratchet.test.sh fails, naming policy P1
    alert_route: Infra Validation check red on the PR
  - mode: the g34 wrapper is deleted or unregistered
    detection: no automated detection inside the suite (CTO dissent). The registration gate's TSV parity check (test-infra-suite-registration.sh) reds if the TSV rows remain without the file. A silent drop of both is caught only by review and the shard tables.
    alert_route: Infra Validation check red (TSV parity), otherwise review

logs:
  where: GitHub Actions run logs, the infra-suite-logs-N artifact (on failure), the suite-timings-infra-N artifact (always)
  retention: 14 days for artifacts (retention-days in infra-validation.yml); Actions log retention for run logs

discoverability_test:
  command: grep -c "luks-monitor-install-g34" apps/web-platform/infra/suite-shard-legs.tsv
  expected_output: "1"
```

## Guard Contract

### Guard 1 — `_SUITE_BOUNDS` shrink-only ratchet (`suite-bounds-ratchet.test.sh`)

**Property.** No per-suite bound in the infra runner can be added or raised, and the default cannot rise, without this test failing with a message naming operator policy P1.

**Assembly.** Every effective per-suite bound flows through the chokepoints below, so the test quantifies over them, not over today's 20 members:
- the single `_SUITE_BOUNDS=(` … `)` array literal in `apps/web-platform/infra/run-registered-suites.sh`;
- its one export, `SOLEUR_SUITE_TIMEOUTS="${_SUITE_BOUNDS[*]}"`, which is the only thing the xargs worker loop reads;
- the one `SOLEUR_SUITE_TIMEOUT_DEFAULT=` assignment.

It also covers the side doors that bypass the literal: `_SUITE_BOUNDS+=`, `_SUITE_BOUNDS[...]=`, a second array literal, and an env override of either variable from any file under `.github/`. The baseline is compared as a whole set: every row of the parsed block against every row of the baseline, plus the default.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Raise one existing entry's value (e.g. `=600` → `=601`) in a fixture runner | RED (names P1) |
| 2 | Add a new entry after a compliant last entry | RED (names P1) |
| 3 | Raise the default literal `360` → `361` | RED (names P1) |
| 4 | Append via `_SUITE_BOUNDS+=("x=1")` outside the literal | RED |
| 5 | Set `SOLEUR_SUITE_TIMEOUT_DEFAULT` in a fixture `.github/workflows/*.yml` | RED |
| 6 | The parser finds zero entries (an empty or renamed block): the guard's own dispatch | RED (fail closed, never "0 checked, pass") |
| 7 | Shrink one value without updating the baseline | RED ("tighten the baseline"); P1 check passes |

### Guard 2 — luks mutation-row exact partition (in `luks-monitor-install.test.sh`)

**Property.** Every one of the 76 mutation rows runs in exactly one of the two halves, and each half runs exactly its declared count.

**Assembly.**
- The `mutate()` and `extra()` helpers are the only places a row executes. Both pass through the `sel_ok <label>` predicate keyed on the label's `G<n>-` prefix.
- The `EXPECT_FAIL` associative array is the registry of row keys.
- The `mut_rows` counter is incremented in `grade()`, which every executed row reaches.
- The partition is checked over the whole `EXPECT_FAIL` key set, never against a list of today's labels.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change one G3 row's label to a prefix no selection claims (e.g. `G5-1`) | RED (partition: in no selection) |
| 2 | Make `sel_ok` return true for every label (both halves run all rows) | RED (`mut_rows` ≠ selection literal) |
| 3 | Delete the last G4 row after a compliant first G4 row | RED (`mut_rows` 43 ≠ 44, and the floor) |
| 4 | Pass an unknown selection (`--rows=g99`) | RED (exit 2) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Re-measure the suite on CI with `regenerate-shard-manifest.py --runs 5`." [issue #13796] | Research Insights §CI measurement and the dry-run regen (Research Reconciliation) | mapped |
| 2 | "Then either raise its per-suite bound with a recorded reason, or split its mutation matrix (G1–G4) into a sibling `-mutation` suite" [issue #13796] | Proposed Solution §2 (split G1+G2 / G3+G4, plus D) | mapped |
| 3 | "measure the suite's wall time on the CI leg and either raise its declared bound with the measurement cited, or move it to the critical-path front of its leg." [issue #13349] | Measurement: Research Insights. Critical-path front is already true. The raise is forbidden by P1, so it is replaced by D + C. | mapped |
| 4 | "One PR closing both issues." [brief] | `closes: [13349, 13796, 14339]`; PR body `Closes` lines | mapped |
| 5 | "Put this in the plan's evidence and hand it to the CTO ruling." [coordinator] | §Attempt-1 kills; CTO rulings 2-3 | mapped |
| 6 | "splitting G1–G4 into a sibling -mutation suite and rebalancing leg 2/4" [coordinator] | Split: Proposed Solution §2 (by group). Rebalance: Alternative G | descoped — justification: the rebalance part only. The CTO ruled (2026-12-17) that leg contents are not the variable (identical on the failed and passing attempts); the split part is mapped. |
| 7 | "check whether leg 2/4 is overloaded in suite-shard-legs.tsv" [coordinator] | §Attempt-1 kills (leg weight sums) | mapped |
| 8 | "Never fix a slow or timing-out test by raising its timeout or bound" (P1) [operator via coordinator] | No bound change; ratchet (Guard 1); H4 and header comments; determinism-checklist section | mapped |
| 9 | "Work steadily toward a total test-suite plus merge-queue time under 5 minutes" (P2) [operator via coordinator] | D + C reduce CPU and leg-2 load without raising any leg's wall time; tracking issue #14345 with the baseline | mapped |
| 10 | "Rewrite the runner's H4 comment" [coordinator 2(a)] | Proposed Solution §4 | mapped |
| 11 | "Add a shrink-only ratchet test … register the test where infra tests are registered" [coordinator 2(b)] | Proposed Solution §5; Guard 1; registered by its location under `apps/web-platform/infra/` | mapped |
| 12 | "Put the rule in ONE owning reference … Add a one-line pointer in … plan-sharp-edges.md" [coordinator 2(c)] | Proposed Solution §6 | mapped |
| 13 | "check whether plugins/soleur/agents/engineering/cto.md needs a pointer" [coordinator 2(d)], then "I am editing … cto.md myself … record it … as 'cto.md: outcome and trade-off bar (main-thread edit)'" | Files to Edit (main-thread edit); Proposed Solution §7 | mapped |
| 14 | "Fold #14339's deferred speed-up into this PR and plan for it to close #14339" [coordinator] | Frontmatter `closes`; D | mapped |
| 15 | "File one tracking issue for P2, whose body records today's measured baseline" [coordinator] | #14345 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| D checker edits | asks 9, 14 ("Fold #14339's deferred speed-up") | asked |
| C split and g34 wrapper | ask 2 ("split its mutation matrix") | asked |
| Shard TSV edits | — | inferred — justification: the registration gate (`test-infra-suite-registration.sh`) requires both TSVs to list the same suites, so adding the g34 suite forces a row in each. Pinning it to leg 3 keeps it off ci-deploy's leg (P2). |
| Partition verdicts (Guard 2) | — | inferred — justification: the split creates a new way to silently drop guard coverage (a row in neither half). Without these verdicts the split could pass green with fewer than 76 rows, weakening a security-reviewed guard. |
| Ratchet tightness check | ask 11 ("a test that fails when an entry is added or a value grows") | inferred — justification: CTO; without it a shrunk value could later regrow to the stale baseline unnoticed, defeating ask 11. |
| H4 and map-header comment rewrite | ask 10 | asked |
| Ratchet test and baseline | ask 11 | asked |
| determinism-checklist section, plan-sharp-edges pointer | ask 12 | asked |
| #14345 (P2 tracking) | ask 15 | asked |
| Evidence comments on #13062 and #14339 (earlier passes) | ask 5 | asked |
| #14340 (stale prose, boot-unlock ceiling) | — | inferred — justification: `wg-when-an-audit-identifies-pre-existing`; found while checking the leg ceiling |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `plugins/soleur`
- Planned files: 9, plus 1 main-thread edit | Estimated changed lines: about 400 (ratchet about 200, suite about 70, wrapper about 15, baseline about 25, TSVs 3, runner comments about 8, checklist about 20, sharp-edges 1)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [ ] **AC1 — no bound change (P1).** `git diff "$(git merge-base origin/main HEAD)" HEAD -- apps/web-platform/infra/run-registered-suites.sh | grep -E '^[-+]  "' ` prints nothing: no `_SUITE_BOUNDS` element line changed. `grep -c 'SOLEUR_SUITE_TIMEOUT_DEFAULT:-360' apps/web-platform/infra/run-registered-suites.sh` prints `1`.
- [ ] **AC2 — the ratchet works.**
  - `bash apps/web-platform/infra/suite-bounds-ratchet.test.sh` exits 0 on the branch.
  - Its self-tests cover Guard 1 rows 1-7.
  - A local throwaway copy of the runner with one value raised makes it exit non-zero with a line containing `P1` (scratch only, not committed).
- [ ] **AC3 — verdict equivalence (P3-prop).** The Phase 1 check reports 77 identical normalized verdict-TSV pairs (old checker vs new) over the default configuration and every mutation configuration. The command and its output summary are in the PR body.
- [ ] **AC4 — G4 pin untouched.** `git diff "$(git merge-base origin/main HEAD)" HEAD -- apps/web-platform/infra/luks-monitor-install.test.sh | grep -c FORENSIC_PRINT_SHA256` prints `0`. The `g4_script` extraction lines are unchanged.
- [ ] **AC5 — the split is exact (Guard 2).**
  - Both halves exit 0 locally.
  - The main half reports 32 mutation rows and the g34 half 44.
  - Their combined grade lines equal the old single run's 76 grade lines (after normalizing the copy-name suffixes).
  - `bash apps/web-platform/infra/luks-monitor-install.test.sh --rows=g99` exits 2.
- [ ] **AC6 — registration and consumers.**
  - `bash apps/web-platform/infra/run-registered-suites.sh --list | grep -c luks-monitor-install` prints `2`.
  - `bash .github/scripts/test/test-infra-suite-registration.sh` exits 0.
  - `scripts/guard-vacuity-floor.test.sh` exits 0 and still covers the main file's floor.
  - `.claude/hooks/grep-q-pipe-guard.test.sh` and `web-host-provisioner-parity.test.sh` exit 0.
- [ ] **AC7 — rule reference.**
  - `grep -c 'Slow or timing-out tests' plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md` prints at least 1.
  - `grep -c 'determinism-checklist.md' plugins/soleur/skills/plan/references/plan-sharp-edges.md` prints at least 1.
  - `git diff --name-only "$(git merge-base origin/main HEAD)" HEAD -- AGENTS.md AGENTS.rules.md` prints nothing.
- [ ] **AC8 — CI timing evidence on the PR head.**
  - At least 5 Infra Validation runs (pushes plus `workflow_dispatch`).
  - Every observation of the g34 half at or under 120 s; none at or above 180 s; no rc=124 for either half.
  - Each half's row reads `PASS` in its leg's suite-timings artifact.
  - Not required: every leg green. An unrelated suite's red is not a property of this diff (`cq-ac-must-not-depend-on-concurrent-sessions`).
- [ ] **AC9 — PR body.**
  - **First line:** merging fires `web-platform-release.yml` (a redeploy of an identical image) and `apply-web-platform-infra.yml` (a targeted apply, expected `No changes`).
  - **Issue refs:** `Closes #13349`, `Closes #13796` and `Closes #14339` on their own lines.
  - **Rulings:** the operator policy P1/P2 and the CTO D + C ruling line, plus the superseded rulings as history.
  - **Links:** #13062, #14340, #14345.
  - **ci-deploy caveat:** leg 2/4 can still need an occasional re-run for ci-deploy until #13062 is split.

### Post-merge

- [ ] **AC10 — merge workflows.**
  - Get the merge commit: `SHA=$(gh pr view 14338 --json mergeCommit --jq .mergeCommit.oid)`.
  - The `apply-web-platform-infra.yml` push run for `$SHA` concludes `success` and plans `No changes`. Find it with `gh run list -R jikig-ai/soleur --workflow apply-web-platform-infra.yml --branch main --event push -L 10 --json databaseId,headSha,conclusion`.
  - No `.tf` reads any touched file, so any planned change is unrelated drift: attribute it and do not re-apply on this PR's behalf.
  - The `web-platform-release.yml` run for `$SHA` succeeds, or skips cleanly.
- [ ] **AC11 — soak (a follow-through issue, filed at ship).** Over at least 20 main or PR Infra Validation runs after merge, counted from **attempt-1** logs (§Attempt-1 kills), each luks half has p90 below 180 s and no rc=124. The ship phase enrolls this in the follow-through system (Phase 2.9.1).

## Test Scenarios

- **Speedups are exact.** Given the old and new checkers and identical inputs (default and all 76 mutated configurations), the normalized verdict TSVs are byte-identical (AC3).
- **Halves are exact.** Given `--rows` absent and `--rows=g34`, the two outer runs execute 32 and 44 rows, every `EXPECT_FAIL` key is in exactly one, and the union equals the old 76 (AC5, Guard 2 rows 1-4).
- **Unknown selection.** Given `--rows=g99`, the suite exits 2 before running any row.
- **Ratchet.** Given synthesized runner fixtures, each Guard 1 mutation (raise, add, default raise, `+=`, workflow env, empty block, an unreflected shrink) reds, and the unmodified runner passes (AC2).
- **Hang (P4-prop).** A real hang still ends as `RED <path>` rc=124 at the unchanged 360 s bound, inside the leg ceiling. This rests on the runner's existing mechanism (`run-registered-suites.test.sh` T11f fixture). No new test is added.

## Domain Review

**Domains relevant:** none

No cross-domain implications: test-suite speed, a CI shard table, a CI ratchet, and a skill reference. Product/UX gate not triggered (no UI-surface file in the Files lists).

## Dependencies & Risks

- **Checker edits touch a security-reviewed guard.** The operator accepted this cost, and the review phase covers it. Mitigations: AC3 (77-way verdict equivalence) and AC4 (G4 pin bytes untouched).
- **CSafeLoader availability.** A runner without libyaml falls back to SafeLoader. That is correct but slower, and the loader log line makes it visible. The CTO's flip condition still holds: a measured ≥1.6 s per run with C still projects under 180 s.
- **The wrapper's registration (CTO dissent).** See the Observability failure mode. The TSV parity gate covers a file deleted without its rows.
- **guard-vacuity-floor interaction.** The floor-shape change must stay in a form the guard recognises (AC6). If it does not, adjust the literal form; do not exempt the file.
- **ADR-133 wording.** It says contention is "owned by `_SUITE_BOUNDS`", which P1 supersedes. The work phase runs the architecture skill's ADR-amendment path, or files a follow-up issue in the same PR, per `wg-when-an-audit-identifies-pre-existing`.
- **ci-deploy remains a coin-flip on slow runners** until #13062 is split. Not fixed here.
- **Other suites.** Every existing `_SUITE_BOUNDS` entry is now frozen by the ratchet: a suite that grows past its entry must be sped up or split. That is the intended P1 effect.
- **No `.tf`, host, secret, persistent store or new autonomous task.** The IaC, GDPR, Encryption Posture and Task Design gates skip. The Guard Contract gate applies (above).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, placeholder, or missing its threshold fails deepen-plan Phase 4.6. This one is filled.
- **Never** fix a slow suite by touching `_SUITE_BOUNDS` or the default: operator policy P1, now pinned by `suite-bounds-ratchet.test.sh`. If a half is still slow on CI, speed it up further or split it further, and re-raise to the CTO.
- Do **not** run `regenerate-shard-manifest.py … --write`, `scripts/test-all.sh`, or a full local `run-registered-suites.sh`. Use the targeted Phase 4 list and CI.
- Do **not** edit `plugins/soleur/agents/engineering/cto.md`: the coordinator owns that edit.
- Do **not** change the `g4_script` extraction or `FORENSIC_PRINT_SHA256`. Any change there needs a security re-review and a pin update, which is out of scope.
- **Count kills from attempt-1 logs, not artifacts.** A re-run's artifact hides the failed attempt (§Attempt-1 kills).

## References

- **Issues:**
  - #13349, #13796, #14339 (all closed by this PR)
  - #13062 (ci-deploy split)
  - #14340 (stale prose, boot-unlock ceiling)
  - #14345 (P2 tracking, with the baseline)
  - #11556 (epic: required-check time), #12755 (wall-clock report)
  - Draft PR #14338
- **Runner:** `apps/web-platform/infra/run-registered-suites.sh`: the ATTRIBUTION block's H4 line, the `_SUITE_BOUNDS=(` array, `SOLEUR_SUITE_TIMEOUT_DEFAULT`, and `timeout -k 30 "$bound"`.
- **Workflow:** `.github/workflows/infra-validation.yml` (`deploy-script-tests`, `timeout-minutes: 20`, Upload suite timings, `workflow_dispatch`).
- **Registration:** `.github/scripts/test/test-infra-suite-registration.sh`; shard tables `suite-durations.tsv` and `suite-shard-legs.tsv` (ADR-240).
- **ADRs:** ADR-133 (contention ownership, now superseded on this point by P1), ADR-188, ADR-240.
- **Prototype scripts** (scratch, not committed): `/tmp/claude-1000/s/396542970789/scratchpad/prof/{mkfast.py,mkfast2.py,bench.sh,cpu.sh,profile.sh}`.
