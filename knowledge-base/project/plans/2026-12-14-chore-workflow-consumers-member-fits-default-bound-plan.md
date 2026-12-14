---
title: "chore: run the workflow-consumers selector's suites in a bounded token-aware pool so the lane member fits its 900 s bound"
date: 2026-12-14
slug: chore-workflow-consumers-member-fits-default-bound
branch: feat-one-shot-14136-workflow-consumers-bound
issue: 14136
type: chore
closes: 14136
lane: cross-domain
priority: p2
domain: engineering
brand_survival_threshold: none
---

# workflow-consumers lane member fits its default bound

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). (No `spec.md` exists for this branch.)

## Overview

The ratchet lane's `workflow-consumers` conditional member runs
`bash scripts/workflow-consumer-suites.sh --changed-from __BRANCH_ALL__ --run --cap 12` under the lane's
900 s conditional bound (`COND_TIMEOUT`, `scripts/pre-push-ratchet-lane.sh`). The selector runs every
runnable census row of `scripts/workflow-consumer-census.tsv` (46 today), then up to 12 name-matched
suites, **one at a time** (the loop after `(( run )) || exit 0`).

The census cost check prices those rows at CI speed: `census-budget total_ms=448456 limit_ms=450000
rows=51`. This host runs them 2.0x to 2.8x slower than CI at the loads the lane has seen, and 4.5x on
the two heaviest suites timed during this planning session (load 13 to 39 on 16 cores). So the serial
selection needs roughly 1,000 to 1,300 s, and every branch that edits a workflow ends
`ABORT reason=budget-exceeded retry=load`.

**Chosen fix (CTO ruling D1): option 3 of the issue, run the selected suites in a bounded pool.**

- **Width:** a fixed 4 (R2); `--jobs N` overrides it, and `--jobs 1` is today's loop, unchanged (R6).
- **Schedule:** static, reusing the lane tokens of test-all's parallel pool (`scripts/lib/test-suite-lanes.sh`).
  One chain worker runs every token-bearing row in turn. Three free workers take token-free rows,
  least-loaded, in selection order (R4). Any `*` row runs alone after the drain.
- **Named-suite admission (R1, pool only):** a name-matched suite is admitted only while its worker's
  modelled load stays at or below 270000 ms of CI time. A suite that does not fit prints
  `dropped ... reason=cost` (CI still runs it). Census rows are never dropped.
- **New gate:** `--census-check` adds `census-wall`, which models the pooled wall against 270000 ms. The
  modelled wall today is the census chain, about 157000 ms, against about 448000 ms run serially.
- **Unchanged:** the lane argv, `COND_TIMEOUT` (900 s), `CENSUS_BUDGET_MS` (450000) and every census row.
- **Lane change:** one line, so the member's log (with the new per-suite `done:` timing lines) survives a
  PASS (R8).

Acceptance is three lane runs on a throwaway local commit that edits one workflow (Phase 4). All three
must PASS at default bounds, with member-window load between 0.9x and 1.25x the core count and member
time at most 720 s.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality (verified 2026-12-14) | Plan response |
|---|---|---|
| Prior lane logs under `$(git rev-parse --git-common-dir)/ratchet-lane/` "carry measured per-suite wall times on this host" | They do not. The three `workflow-consumers` logs (`20261213-234259`, `20261214-002214`, `20261214-013924`) hold only the selection print and `running: <suite>` lines, with no timestamps: 41, 39 and 36 `running:` lines; `selected=58`, `53`, `53`; no `red:` | Slowdown is inferred from how many suites completed inside 900 s (about 2.4x to 2.8x), plus two direct timings this session (4.5x at about 2.3x cores). D8 adds `done: <f> rc=<n> seconds=<s>`, and R8 keeps the log on PASS, so later lanes carry the times. |
| "it measured 1026 s against 900 s at load 9.5/16" | Not found in any local log or in PR #13857's comments; taken from the brief as reported | Corroborating only (about 2.05x); no plan number depends on it. |
| The issue's reproduction branch edits `.github/workflows/egress-chain-measure.yml` | That file does not exist here or on `origin/main`; it is #13857's new workflow, and #13857 must not be touched | Acceptance edits `reusable-release.yml` (7 name-matched consumers, the shape of the #13857 runs) and `ci.yml` (worst case: about 43 consumers). |
| "Census rows ... run one at a time" (issue) | Confirmed: the `--run` loop is serial and sources no library | Phase 2 adds the pool; `--jobs 1` keeps the loop. |
| "This host runs about 2.7x slower" (issue) | 2.0x to 2.8x across three lane runs (load 9.5 to 19.6); 4.5x on two suites at load 13 to 39 | `CENSUS_WALL_MS` starts from a 3x factor (D4); R10 lowers it to the measured chain slowdown whenever that exceeds 3x on a valid run. |
| Census-only modelling bounds the member (initial D4) | False on a `ci.yml` edit. 9 of the 12 named suites derive `lock:test-all` (e.g. `ci-push-dedupe` 166546 ms, which mentions `test-all.sh` only in fixture text), adding about 312 s of CI time to the chain (plan review, architecture seat) | R1: cost admission for named rows on the pool path. |

## Research Insights

**Premise validation.** #14136 is OPEN with no closing PR. The collision pre-check reported PR #14158
(this branch's draft) and PR #13857 (the PR this fix unblocks; it must not be touched). Neither is a
duplicate. #14072 (P3 residuals of #13966) is OPEN and names the selector; one of its findings is folded
in (D7).

Cited files exist; `egress-chain-measure.yml` does not (see Reconciliation). Prior CTO rulings bind the
design (`knowledge-base/project/specs/archive/20261213-173634-feat-one-shot-retro-13762-guards-from-worktree/decision-challenges.md`):

- F4b': no selector time budget, because a self-truncation below `COND_TIMEOUT` is a false PASS. The cap
  is printed, never red.
- F4e: census rows dispatch first and are never cut.
- F4f' and TD-1: the 450000 ms ceiling stays, and over-budget census rows move to `exclude cost:`.
- L1 and L4: pin `pr-fanout-ledger.test.sh` (the #13884 incident suite) as a census row.

The mechanism-vs-ADR grep covered ADR-242, the lane's ADR. It already carries the #13762 member amendment
and the #12013 pool amendments. Pooled execution is in no rejected-alternatives table. ADR-242's #12013
amendment runs the local `--affected` gate at pool width 4 (`affected-tests.sh` sets
`SOLEUR_TEST_JOBS=4`), so these scripts-group suites already run 4-wide under the same tokens on this
host.

**Property List** (Phase 0.6b):

- P1. A branch that edits one workflow gets `RATCHET_LANE member=workflow-consumers ... verdict=PASS` at
  default bounds on this 16-core host with load up to the core count.
- P2. Every selected runnable census suite still runs. A red in any launched suite still makes the
  member red. A named suite that is not run is printed as `dropped` (no silent coverage loss, no false
  PASS).
- P3. Two suites whose resources conflict are never in flight together.
- P4. A lane kill at the bound leaves no suite or worker alive (F4b').
- P5. The member's modelled wall stays inside the bound for any changed workflow, and the cost gate fails
  before a lane run when the census alone can no longer fit.
- P6. Lane logs show per-suite wall times, including on PASS, so the slowdown is measured, not inferred.

**Cut List:**

- Fix 1 "derive the member's bound from census cost times a measured slowdown" -> P1 -> cut. It adds
  about 8 min to every workflow PR and spends about 1400 of the lane's 1800 s budget (D1).
- Fix 2 "lower `CENSUS_BUDGET_MS`, move the heaviest rows to `cost:`" -> P1 -> cut. It breaks P2: about 9
  rows go, including `pr-fanout-ledger.test.sh` (L1 and L4) (D1).
- Fix 3 "run census rows in parallel with a cap" -> P1 -> kept. For P3 it reuses
  `scripts/lib/test-suite-lanes.sh` and adds no classifier.
- Ported test-all `_pj_*` backfill scheduler -> P1, P3 -> cut. All token rows share `lock:test-all`, so a
  backfill would still run them as one chain (D2).
- Width clamp plus `WORKFLOW_CONSUMERS_CORES` seam -> no property -> cut (R2).
- Lanes-lib-missing serial fallback -> P2 already met by a fail-closed exit 2 -> cut (R3).
- Heaviest-first (LPT) sort -> P1 met equally by least-loaded in selection order -> cut (R4).

**Measured inputs** (commands named so they can be re-run):

- `bash scripts/workflow-consumer-suites.sh --census-check`: 43.7 s wall at load about 25, printed
  `census-budget total_ms=448456 limit_ms=450000 rows=51 unmeasured=0`.
- Lane tokens of the census rows (a loop sourcing `scripts/lib/test-suite-lanes.sh` and calling
  `lane_tokens_for` per row; the CTO re-ran it independently):
  - 16 runnable rows carry tokens: 15 `lock:test-all`, plus `changed-path-readers.test.sh` with
    `lock:test-all repo:index`. None carries `*`.
  - Token rows sum to about 157 s CI; token-free rows to about 291 s CI.
- Heaviest census rows (CI ms): pr-fanout-ledger 40244, ship-battery-owed 32076,
  test-git-data-wipe-wedge 31724, codeql-main-alert-gate 30761, test-trio-baseline-census 27564,
  cto-interface-selector 24410, test-jump-holder-gate 23048, lint-workflow-local-action-checkout.test
  22021, test-cf-account-migration-scope 21143.
- Direct per-suite timings this session (`TMPDIR=/var/tmp`, `EPOCHREALTIME`):
  - `pr-fanout-ledger.test.sh`: 183.0 s at load 12.80 -> 38.81 (CI 40244 ms, 4.5x).
  - `ship-battery-owed.test.sh`: 143.8 s at load 38.81 -> 35.64 (CI 32076 ms, 4.5x).

  Both ran at about 2.3x cores, outside the acceptance band. Both are chain rows, so at 4.5x the chain
  alone would take about 706 s. R10 handles a measured factor above 3x.
- `ci.yml` named selection (architecture seat, live selector): 12 named suites, 9 deriving
  `lock:test-all`, about 312 s CI.
- Serial controls: in `20261214-002214-workflow-consumers.log`, 38 of 46 census suites completed (about
  341 s CI) before the 900 s kill at load 19.57/16. In `20261214-013924`, 35 completed (about 296 s CI)
  at 19.26/16.

**Relevant files** (content anchors):

- `scripts/workflow-consumer-suites.sh`:
  - The `--run` loop after `(( run )) || exit 0`. Lane arm 28 K-mut lands its mutant on that literal
    line, so it must survive verbatim.
  - The census-cost loop under `if [[ "$mode" == census ]]`, whose `CAND_GROUP`/`ROWSPLIT` tests
    duplicate `skip_reason()` (#14072 SIMP-E2).
  - The traps `trap 'rm -rf "$WORK"' EXIT` and `trap 'exit 143' TERM INT`.
  - `say()` is one `printf`.
  - The cap's `dropped suite=<f> workflow=<w>` and `truncated cap=<N> remaining=<n>` lines.
- `scripts/workflow-consumer-suites.test.sh`:
  - S14 checks presence, not order.
  - S15f, S15m and M19 pin the `census-budget` line with `$`.
  - P1 is the probe-timeout row.
  - The `smrow` table pins selection, not execution order.
- `scripts/pre-push-ratchet-lane.sh`:
  - `run_bounded` is `timeout -k 10 <secs>` (no `--foreground`), which signals the group it leads.
  - `LANE_ENV` is `env -i`, so a width env knob would be stripped.
  - `tally_member` (`local tn="$1" tlog="$2" tv="$3" tto="$4"`) calls `retain_log` only when
    `tv != PASS`.
  - `retain_log` copies into `$(git rev-parse --path-format=absolute --git-common-dir)/ratchet-lane/`.
  - The lane's `cleanup()` removes `$PARENT`, the member log included.
- `scripts/pre-push-ratchet-lane.test.sh` arm 28: the K rows assert no survivor after a 5 s member
  kill. `a28_infra` copies only the selector into its fixture, so without the lanes library it would
  exercise the new `blocked` path, not the pool.
- `scripts/lib/test-suite-lanes.sh`:
  - Pure at source time.
  - An override wins over derivation.
  - An unreadable suite derives `*`.
  - `lane_tokens_for "" argv...` falls through to `_lane_derive`.
- `scripts/lib/test-affected-paths.sh`: `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS` already lists
  the selector, its test, the census TSV, the durations glob and `scripts/lib/test-suite-lanes.sh`.
  Editing the selector or the lane does not trigger the runner-changed full fallback; only
  `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh` do.
- `plugins/soleur/skills/ship/references/ready-run-wait.md`: lists a remedy per exit-2 line of the
  selector and reads the `dropped`/`truncated` lines. A new red line needs a remedy (R11).

**Institutional learnings applied:**

- `2026-08-09-the-monitor-reported-success-and-i-read-the-field-that-cannot-say-otherwise.md` (#7376):
  `-P` on a saturated host produced different failing suites on an unchanged tree. This is why D5 asks
  for three runs, and why a red that only shows up in the pool is reproduced alone before anyone calls it
  a regression.
- `2026-10-09-committed-ci-weights-are-not-local-costs.md`: local wall time differs from CI weights by
  2x to 3x. This drives the 3x start factor, the `done:` line and R10.
- `2026-08-19-the-budget-was-shorter-than-the-thing-it-was-waiting-for.md`: no runtime budget is added
  (F4b'). R1 is static and printed.
- `2026-05-12-pgid-inheritance-and-bash-trap-defer-on-foreground-commands.md`: workers share the lane's
  process group, so the group kill reaches them. Never `setsid`. The generic advice to detach pools does
  not apply here.
- `2026-11-07-a-second-copy-of-a-predicate-tokenized-differently-and-a-gain-inside-the-noise.md`
  (#12231): use `lane_tokens_has_star` for the star test.
- `2026-07-21-...both-batteries-were-blind...md`: wall time on a shared box is noisy. This drives the
  720 s headroom, the load band and load measured in the same window.
- `2026-12-13-the-merge-brought-a-reader-my-census-never-saw...md` (#13966): re-run `--census-check`
  after every `origin/main` merge.

**Conventions:**

- `cq-write-failing-tests-before`
- `hr-never-git-stash-in-worktrees`
- `hr-never-run-commands-with-unbounded-output`
- `hr-monitor-not-run-in-background-for-polling`
- `cq-cite-content-anchor-not-line-number`
- `wg-when-deferring-a-capability-create-a`

**Stack skills:** `soleur:typescript-node` matches the repository but no touched file, so it is not
applicable. **External research:** skipped. The token model, the pool precedent and the kill semantics
are all in the repository and its learnings.

## Technical Decisions

Every ruling, with its rationale, is in
`knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/decision-challenges.md`.
Where a later ruling supersedes an earlier one, the later one is listed here:

- **D1:** fix 3, the pool. No bound, ceiling or census row moves.
- **D2 + R2 + R4:** fixed width 4, overridden by `--jobs N`. One chain worker takes the token rows and
  three free workers take the token-free rows. Assignment is least-loaded in selection order, with ties
  going to the lowest worker index. `*` rows run after the drain. The parent `wait`s on each worker pid.
  There is no clamp, no seam and no sort.
- **D3:** named suites join the pool behind the census rows. Because assignment follows selection order,
  that is structural.
- **D4 + R10:** the `census-budget` line stays byte-identical. Add
  `census-wall ms=<largest worker + star sum> jobs=4 limit_ms=$CENSUS_WALL_MS` and
  `census-wall-over-budget` (exit 2), with `CENSUS_WALL_MS=270000` lowered by R10 when measured.
- **R1 + R1a:** named-row cost admission on the pool path only (J>1). `--jobs 1` keeps today's selection.
- **R3:** a missing lanes library is `blocked reason=lanes-lib-missing`, exit 2.
- **R5:** one `assign worker=<k> ms=<load> suites=...` line per worker on the pool path, and one
  `killed done=<n>/<total> in-flight=<...> unstarted=<n>` line in the TERM trap.
- **R6:** `--jobs 1` stays today's foreground loop, byte-identical, with red blocks inline. The pool path
  prints red blocks in selection order after the drain.
- **R7:** each worker runs its suite as `& sp=$!; wait $sp` and traps TERM to kill and reap it. Workers
  start with `trap - INT QUIT`. The parent's TERM trap waits until every worker is gone. Nothing calls
  `setsid`.
- **R8:** the lane keeps the workflow-consumers log on PASS.
- **R9:** an rc file counts as PASS only when its content is exactly `0`. It is written to a temp file
  and moved into place. A missing, empty or garbled file prints `red: ... (rc-unreadable)`.
- **R11:** `ready-run-wait.md` gets a `census-wall-over-budget` remedy.
- **D6:** an ADR-242 amendment. **D7:** fold in #14072 SIMP-E2 (`Ref #14072`).
- **D8:** a `done: <f> rc=<n> seconds=<s>` line on both paths. A killed suite gets none.
- **R1b:** the token-audit follow-up issue is filed at work time, before ship.

## Implementation Phases

### Phase 0 — Re-baseline (no code)

1. Merge `origin/main`. Run `bash scripts/workflow-consumer-suites.sh --census-check` and record the
   `census-budget` line in `knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/acceptance.md`
   under "baseline". Repeat this after every later `origin/main` merge. The census-budget AC compares
   against the latest recording. If main pushed the work sum past 450000, the remedy is F4f''s
   `exclude cost:` and is outside this fix.
2. Capture the S32 goldens. Run `git show origin/main:scripts/workflow-consumer-suites.sh` on the S32
   and S32r fixtures (defined below) and freeze the output as heredocs in the test file.

### Phase 1 — Failing tests first

**`scripts/workflow-consumer-suites.test.sh`.** `mk_repo` copies the real `scripts/lib/test-suite-lanes.sh`
into `$R/scripts/lib/`. Fixtures that need a `*` row append one `lane_declare` to their own copy. A token
stub carries `test-all.sh` in a comment, which makes `_lane_derive` return `lock:test-all`. The fixture
writes `suite-durations.tsv` rows so it controls costs. Every pool row runs the selector with a private
`TMPDIR="$WORK/tmp.<row>"`.

Write each row RED against today's selector before Phase 2:

| Row | Input | Asserts |
|---|---|---|
| S32 serial identity (green) | 6 census + 3 named stubs, `--run --jobs 1` | Output minus `done:` lines equals the frozen origin/main golden, byte for byte. Exactly one `done: <f> rc=0 seconds=<n>` per suite. |
| S32r serial identity (red) | The same, with one red census stub, `--jobs 1` | Exit 1. Output minus `done:` lines equals its frozen golden, with the red block inline right after the failing suite (R6). |
| S32p pool completeness | The same fixture, `--run` (default J=4) | Exit 0. Each selected suite has exactly one `running:` and one `done:` line. One `pool jobs=4 chain=<n> free=<n> star=<n> load1=<x> epoch=<s>` line, one `assign worker=<k> ms=<load> suites=...` line per non-empty worker, one `drain load1=<x> epoch=<s>` line. |
| S33 red off the chain | Pool, one token-free stub red (it is on a free worker, because worker 0 holds only token rows) | Exit 1. `red: bash <stub>` printed once, after the drain line. Every other stub is in `ran.log`. |
| S34 rc contract | Pool, all green; mutation rows M2-M4 remove, empty or garble one rc file | The mutants exit 1 with `red: ... (rc-unreadable)` naming that suite. The unmutated selector exits 0. |
| S35 chain exclusion | Two token stubs and two token-free stubs, using a rendezvous: each stub writes `start.<name>`, waits up to 10 s for its partner's `start` marker, records `met` or `alone`, then writes `end.<name>` | The token pair records `alone` (never `met`), and its intervals do not overlap. The free pair records `met` under the default width (anti-vacuity) and `alone` under `--jobs 1`. |
| S36 star after drain | A stub whose label the fixture's lane lib declares `*`, plus 3 token-free stubs | The star stub's `start` comes after every other `end`. |
| S38 census-wall | `--census-check` with (a) a token chain of 270001 ms, and (b) a chain of 1000 ms | (a) prints `census-wall ms=270001 jobs=4 limit_ms=270000` and `census-wall-over-budget ...`, exit 2. (b) prints `census-wall ms=<n> jobs=4 limit_ms=270000` and `census-check ok`. In both, the `census-budget` line is byte-identical to the origin/main selector's for the same fixture. S15f, S15m and M19 are unchanged. |
| S40 group kill | 4 token-free stubs. Each writes its pid as its first statement, then `sleep 60`. Run `timeout -k 2 8 bash scripts/workflow-consumer-suites.sh --base main --run` (no `--foreground`) | Exactly 4 pids were recorded (the row fails otherwise, before any survivor check). Exit 124 or 137. Within 5 s no recorded pid is alive and no `wcs.*` remains under the row's private TMPDIR. A `--jobs 1` arm records exactly 1 pid, with the same outcome. |
| S40b selector-only TERM | 4 stubs with `trap 'sleep 8; exit 143' TERM` that record pids. Start `timeout -k 2 12 bash ... --run` in the background. After 4 pids are recorded, `kill -TERM <selector pid>` only | No stub survives, and timeout's exit is 137 or 143 (never 124 with a survivor). The selector printed `killed done=0/<n> in-flight=<4 names> unstarted=<n>` before exiting. `$WORK` is removed only after the last stub is gone. |
| S41 usage | `--jobs 0` and `--jobs x` | `blocked reason=usage jobs=...` (printed `%q`), exit 2. |
| S42 named admission (pool) | Census chain 200000 ms, and 3 named token stubs in cap order: N1 100000 ms, N2 50000 ms, N3 60000 ms | N1 prints `dropped suite=<N1> workflow=<w> reason=cost` (200000+100000 > 270000). N2 is admitted (250000). N3 prints `dropped ... reason=cost` (310000). `truncated cap=12 remaining=2` is printed. `selected=` excludes N1 and N3. N1 and N3 never run. Every census stub runs. |
| S43 no admission under `--jobs 1` | The S42 fixture, `--run --jobs 1` | N1, N2 and N3 are all selected and run. No `reason=cost` appears. Output minus `done:` lines equals the origin/main golden for that fixture (R1a). |
| S44 lanes lib missing | A fixture without `scripts/lib/test-suite-lanes.sh`, `--run` and `--census-check` | `blocked reason=lanes-lib-missing`, exit 2. No suite ran. |

**Mutation rows** (one table, each copying the selector and editing one literal; every one must go RED on its row):

| Id | Guard | Mutation | Row that goes RED |
|---|---|---|---|
| M1 | G1 | The assignment loop skips the last token-free suite | S32p |
| M2 | G1 | The rc-file write is removed | S34 |
| M3 | G1 | The rc file is written empty | S34 |
| M4 | G1 | The pass test reads `(( rc == 0 ))` arithmetic instead of matching `^0$` (garbled content passes) | S34 |
| M5 | G1 | A free worker's red is suppressed (the "second member after a compliant first" row) | S33 |
| M6 | G1 | Compound: M1 plus a verdict walk over the queues instead of ORDERED (the dropped suite is never checked) | S32p (missing `running:`/`done:`); the M1-only mutant must ALSO print `red: ... (rc-unreadable)` for the dropped suite, asserted in S32p |
| M7 | G2 | Token rows go to free workers (chain predicate inverted) | S35 (token pair `met`) |
| M8 | G2 | All queues collapse to worker 0 (the pool silently serial) | S35 (free pair `alone`) |
| M9 | G2 | The star pass moves before the `wait` loop (REORDER, not delete) | S36 |
| M10 | G3 | The `census-wall` comparison is deleted | S38(a) |
| M11 | G3 | The admission check is deleted (named rows always admitted) | S42 |
| M12 | G3 | Admission stops scanning at the first rejected row (`break` instead of continue) | S42 (N2 not admitted) |
| M13 | G3 | Admission applies under `--jobs 1` | S43 |
| M14 | G3 | `row_cost_ms` stops calling `skip_reason` (a skipped row is priced at 60000) | existing S15m, no new row |
| M15 | G4 | Workers launched under `setsid` | S40 (survivors), and arm 28 K-a |
| M16 | G4 | The worker's TERM trap stops forwarding to `$sp` | S40b (survivor) |
| M17 | G4 | The parent's TERM trap exits without waiting for workers | S40b (rc 124 with a survivor, or `$WORK` gone while a stub still writes) |
| M18 | G4 | `(( run )) \|\| exit 0` is rewritten | existing arm 28 K-mut ("did not land"), no new row |

**`scripts/pre-push-ratchet-lane.test.sh`:**

- Arm 28 `a28_infra` also copies `scripts/lib/test-suite-lanes.sh` into the fixture. K-a and K-b then
  assert a `pool jobs=` line in the retained member log, so the composed kill path exercises the pool.
- New arm row: with a PASS member named `workflow-consumers`, its log is retained under the fixture's
  `ratchet-lane/`. With a PASS member under another name, it is not.

### Phase 2 — Implementation

**`scripts/workflow-consumer-suites.sh`:**

1. **Args.** `--jobs N`, where N must match `^[1-9][0-9]*$`; anything else is
   `blocked "usage jobs=$(printf %q ...)"`. Default 4. Update USAGE, rewrite the `NO TIME BUDGET OF ITS
   OWN` paragraph to say R1 admission is static and printed, and add a `POOL` paragraph citing D1-D8 and
   R1-R11.
2. **Lanes library.** After `cd "$TOP"`:
   `[[ -r scripts/lib/test-suite-lanes.sh ]] && source scripts/lib/test-suite-lanes.sh || blocked lanes-lib-missing`.
   This applies in every mode except `--print-idiom`.
3. **`skip_reason()` moves above the census block**, unchanged (D7).
4. **`row_cost_ms <f>`.**
   - Returns 0 when `skip_reason` is non-empty.
   - Otherwise returns the file-keyed non-`floor` duration row, else the sum of the label rows, else
     `UNMEASURED_MS`.
   - The census loop prints its existing `census-cost` lines from it, byte-identical.
5. **`row_class <f>`.**
   - Returns `star` if any label's `lane_tokens_for <label> <argv...>` contains `*` (tested with
     `lane_tokens_has_star`), `chain` if any label yields tokens, `free` otherwise.
   - A suite with no label uses `lane_tokens_for "" <argv...>`.
   - A failed lookup yields `star`.
6. **`assign_pool <J> <rows...>`.** One function for `--census-check`, the run and admission.
   - Walks rows in the given (selection) order.
   - `star` rows go to the STAR list. `chain` rows go to worker 0. `free` rows go to the free worker
     (1..J-1) with the least load, ties to the lowest index.
   - Admission, for named rows only when J>1, R1: a named row is placed only if its target worker's load
     plus `row_cost_ms` is at most `CENSUS_WALL_MS`. Otherwise it is recorded as cost-dropped and the
     walk continues.
   - Outputs: per-worker queues, loads, the STAR list, the cost-dropped list, and
     `WALL_MS = max(load) + sum(star costs)`.
7. **Selection print.**
   - When J>1, call `assign_pool` over CENSUS_SEL then NAMED_SEL before printing.
   - Print each cost-dropped row as `dropped suite=<f> workflow=<WHY> reason=cost` after the existing
     cap `dropped` lines.
   - Add cost-dropped rows to `remaining`, so `truncated` counts them.
   - Exclude them from ORDERED and from `selected=`.
   - J==1 prints exactly today's lines.
8. **`--census-check`.** After the existing loop and the unchanged `census-over-budget` check, call
   `assign_pool 4` over the runnable census rows and print
   `census-wall ms=$WALL_MS jobs=4 limit_ms=$CENSUS_WALL_MS`. If the wall exceeds the limit, print
   `census-wall-over-budget ms=... limit_ms=... (the token chain is the long pole: give a row whose lock:test-all is a grep false positive a reasoned lane_declare override, or move the heaviest chain census row to exclude with cost: <ms> ms, CI runs it; never raise CENSUS_WALL_MS)`
   and exit 2.
9. **`--run`.** Keep `(( run )) || exit 0` verbatim. Then branch on J.
   - **J==1:** today's loop, untouched, plus one `done: <f> rc=<rc> seconds=<s>` line after each suite
     and before any inline `red:` block.
   - **J>1:**
     - **Before launch.** Print `pool jobs=<J> chain=<n> free=<n> star=<n> load1=<x> epoch=<s>`, then one
       `assign worker=<k> ms=<load> suites=<f1>,<f2>,...` line per non-empty worker.
     - **Workers.** Each worker is a `( ... ) &` subshell (never `setsid`) whose pid goes into `PIDS`. It
       starts with `trap - INT QUIT` and runs its queue. For each suite:
       - print `running: <f>`;
       - start `"${argv[@]}" < /dev/null > "$WORK/log.<idx>" 2>&1 & sp=$!`, with worker
         `trap 'kill -TERM "$sp" 2>/dev/null; wait "$sp" 2>/dev/null; exit 143' TERM`;
       - `wait "$sp"`, then write the rc to `$WORK/rc.<idx>.tmp` and `mv` it to `$WORK/rc.<idx>` (R9);
       - print `done: <f> rc=<rc> seconds=<s>` (D8).

       `<idx>` is the suite's ORDERED index.
     - **Drain.** The parent waits on each pid in `PIDS`, runs the STAR list itself with the same
       per-suite body, then prints `drain load1=<x> epoch=<s>`.
     - **Verdict walk.** The parent walks ORDERED. Content other than exactly `0` prints
       `red: <argv> (rc-unreadable)`. A non-zero rc prints `red: <argv>` and `tail -n 20` of
       `log.<idx>`. It exits 1 if anything is red.
     - **Parent TERM/INT trap (pool path only).**
       - Print `killed done=<n>/<total> in-flight=<first suite without rc in each queue> unstarted=<n>`.
       - `kill -TERM ${PIDS[@]+"${PIDS[@]}"}`, then loop until `kill -0` fails for every pid, then
         `exit 143`.
       - The EXIT trap removes `$WORK` only after that. The J==1 path keeps `trap 'exit 143' TERM INT`.
10. **Comments** cite decision ids and this plan.

**`scripts/pre-push-ratchet-lane.sh` (R8):** in `tally_member`, add one line:
`[[ "$tv" == PASS && "$tn" == workflow-consumers ]] && retain_log "$tn" "$tlog"`. Add a header comment
naming #14136.

**`plugins/soleur/skills/ship/references/ready-run-wait.md` (R11):**

- Add a `census-wall-over-budget` remedy entry: correct a false `lock:test-all` with a reasoned
  `lane_declare`, or move the heaviest chain census row to `exclude ... cost:`; never raise
  `CENSUS_WALL_MS`.
- Add one sentence saying a `dropped ... reason=cost` line is a printed cut that CI runs, the same as a
  cap cut.
- Add one sentence saying the member log is retained on PASS.

### Phase 3 — ADR, follow-up, receipts

1. ADR-242: add an `amended_by` row,
   `"#14136 (2026-12-14) — the workflow-consumers selector runs its selection in a bounded pool (fixed width 4, chain/free/star over test-suite-lanes.sh tokens, least-loaded in selection order); named rows pass a static cost admission (reason=cost); census-check adds census-wall beside the unchanged 450000 ms work sum; --jobs 1 is the byte-identical serial reference; the lane retains the member log on PASS; see ## Amendment — 2026-12-14 (#14136)"`.
   Add a matching `## Amendment — 2026-12-14 (#14136)` section that links `decision-challenges.md` (do
   not restate D1-D8 or R1-R11), records the Phase 4 table, the measured chain slowdown, and the final
   `CENSUS_WALL_MS` with its derivation and run ids (R10).
2. File the token-audit follow-up issue (R1b) before ship: a reasoned `lane_declare` audit of
   grep-false-positive `lock:test-all` tokens, `ci-push-dedupe.test.sh` first. Write its number into
   decision-challenges.md `## Deferrals`. The PR body says `Ref #<n>`.
3. Comment on #14072 naming the folded part (SIMP-E2/ARCH-E5/CQ-E1). The PR body says `Closes #14136`,
   `Ref #14072`, and `Ref #<follow-up>`.

### Phase 4 — Acceptance measurement (reproducible, local)

The runs happen after Phases 1-3 are committed. They are **sequential, never concurrent**, all driven by
one detached driver. Each scratch commit lives in a throwaway worktree off this branch and is never
pushed. PR #13857 and its worktree are never touched.

Write the driver to the session scratchpad (it is not committed):

```bash
# drive.sh — runs A1, A2, A3 in sequence; launched once with nohup, watched with one Monitor until-loop
set -uo pipefail
TOP="$(git rev-parse --show-toplevel)"; S="$(dirname "$0")"
for spec in "A1 reusable-release.yml" "A2 reusable-release.yml" "A3 ci.yml"; do
  set -- $spec; bash "$S/acceptance-run.sh" "$2" "$1" || echo "run $1 setup-failed rc=$?"
done
echo DRIVER_DONE > "$S/drive.done"
```

```bash
# acceptance-run.sh <workflow-basename> <run-id>
set -euo pipefail                                  # setup steps fail loudly
WF="$1"; ID="$2"
TOP="$(git rev-parse --show-toplevel)"
OUT="$TOP/knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/acceptance-$ID"
RL="$(git -C "$TOP" rev-parse --path-format=absolute --git-common-dir)/ratchet-lane"
mkdir -p "$OUT"
[[ -f "$TOP/.github/workflows/$WF" ]]              # a mistyped name must not run a 25-minute no-op lane
BURN=(); SAMP=""; LANE=""; SCR=""; BR="wcm-accept-$ID-$$"
cleanup() {
  kill ${LANE:+"$LANE"} ${SAMP:+"$SAMP"} ${BURN[@]+"${BURN[@]}"} 2>/dev/null || true
  [[ -n "$SCR" ]] && git -C "$TOP" worktree remove --force "$SCR" 2>/dev/null || true
  git -C "$TOP" branch -D "$BR" >/dev/null 2>&1 || true
}
trap cleanup EXIT; trap 'exit 143' TERM INT HUP    # traps first, before any burner
SCR="$(mktemp -d /var/tmp/wcm-accept.XXXXXXXX)"
git -C "$TOP" worktree add -q -b "$BR" "$SCR" HEAD
printf '# acceptance probe %s (never pushed)\n' "$ID" >> "$SCR/.github/workflows/$WF"
git -C "$SCR" -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qam "acceptance probe $ID (never pushed)"
set +e
CORES="$(getconf _NPROCESSORS_ONLN)"
until awk -v l="$(cut -d' ' -f1 /proc/loadavg)" -v c="$CORES" 'BEGIN{exit !(l <= c)}'; do sleep 30; done
AMB="$(cut -d' ' -f1 /proc/loadavg)"
NB="$(awk -v c="$CORES" -v a="$AMB" 'BEGIN { n = int(c - a + 0.5); print (n > 0 ? n : 0) }')"
for ((i = 0; i < NB; i++)); do timeout 2700 yes > /dev/null & BURN+=($!); done    # self-bounded
( end=$(( $(date +%s) + 2700 )); while (( $(date +%s) < end )); do
    printf '%s %s\n' "$(date +%s)" "$(cut -d' ' -f1 /proc/loadavg)"; sleep 15; done ) > "$OUT/load.tsv" & SAMP=$!
printf 'workflow=%s cores=%s ambient_load1=%s burners=%s\n' "$WF" "$CORES" "$AMB" "$NB" > "$OUT/meta.txt"
before="$(ls -1 "$RL" 2>/dev/null | sort)"
( cd "$SCR" && exec bash scripts/pre-push-ratchet-lane.sh ) > "$OUT/lane.log" 2>&1 & LANE=$!
wait "$LANE"; echo "RC=$?" > "$OUT/rc"; LANE=""
new="$(comm -13 <(printf '%s\n' "$before") <(ls -1 "$RL" | sort) | grep -- '-workflow-consumers.log$' | tail -1)"
[[ -n "$new" ]] && cp "$RL/$new" "$OUT/member.log"
grep -E '^RATCHET_LANE ' "$OUT/lane.log" > "$OUT/receipt.txt"
```

Launch the driver and wait on it:

```bash
nohup bash "$S/drive.sh" > "$S/drive.out" 2>&1 < /dev/null &
```

Then wait with one Monitor until-loop on `"$S/drive.done"` (`hr-monitor-not-run-in-background-for-polling`).
Each run takes about 15 to 25 min.

Runs: A1 and A2 on `reusable-release.yml` (7 name-matched consumers, the shape of the #13857 runs), and
A3 on `ci.yml` (the worst case; it expects `dropped ... reason=cost` lines, `truncated`, and every census
row run).

Per run, compute and record in `acceptance.md`:

- the member receipt line and the terminal lane verdict;
- `meta.txt`;
- **member-window load:** the mean of `load.tsv` rows whose epoch lies between the `pool ... epoch=` and
  `drain ... epoch=` values in `member.log`;
- **chain slowdown:** the sum of `seconds` over worker-0 `done:` lines, divided by the sum of their CI ms
  over 1000 (the `assign worker=0` line names them);
- overall slowdown;
- the `dropped ... reason=cost` lines.

**Bar (D5 + R10), every run:**

- (a) member `verdict=PASS`;
- (b) member-window load1 mean of at least 0.9 x cores, with at least one run at or above 1.0 x cores;
- (c) member `seconds <= 720`.

A run whose member-window mean exceeds 1.25 x cores is **void**: record it and re-run it. It is never
counted as a miss. The terminal lane verdict is recorded, but the bar is the member verdict. The serial
control is `20261214-002214-workflow-consumers.log`.

**Limit derivation (R10).** If the chain slowdown on any valid run exceeds 3, set
`CENSUS_WALL_MS = floor((900 - 90) / chain_slowdown) * 1000` (taking the highest valid chain slowdown),
commit it, record it with the run ids in the ADR-242 amendment, and re-run `--census-check`. If the
census chain then exceeds the limit, apply the remedy F4f' and R11 name: a reasoned `lane_declare` for a
false `lock:test-all`, or move the heaviest chain census row to `exclude cost:`. Never raise a bound or
the limit. Re-run A1 to A3 after any such change.

**A red in the pool:** reproduce the suite alone twice in the scratch tree under the lane's env shape
(`env -i PATH=... HOME=... TMPDIR=<disk dir> bash <suite>`), then once beside the suites that were in
flight with it (read off the `running:`/`done:` timeline). Add a reasoned `lane_declare` only when the
conflict reproduces. A branch-tier red in this suite's own S35, S40 or S40b under burner load means the
row is flaky under load: fix the row, do not void the run.

## Files to Edit

- `scripts/workflow-consumer-suites.sh`: the pool, `--jobs`, `row_cost_ms`, `row_class`, `assign_pool`
  with R1 admission, `census-wall`, the `pool`/`assign`/`drain`/`done:`/`killed` lines, the rc contract,
  signal handling, `skip_reason()` moved up, and header docs.
- `scripts/workflow-consumer-suites.test.sh`: rows S32, S32r, S32p, S33-S36, S38, S40, S40b, S41-S44 and
  mutation rows M1-M17; `mk_repo` copies the lanes library.
- `scripts/pre-push-ratchet-lane.sh`: the R8 retain-on-PASS line in `tally_member`.
- `scripts/pre-push-ratchet-lane.test.sh`: `a28_infra` copies the lanes library; K-a and K-b assert
  `pool jobs=`; a new retain-on-PASS row.
- `plugins/soleur/skills/ship/references/ready-run-wait.md`: the `census-wall-over-budget` remedy and
  the `reason=cost` and retained-on-PASS sentences.
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`:
  the `amended_by` row and the amendment section.
- `knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/decision-challenges.md`:
  the follow-up issue number in `## Deferrals`.
- `scripts/lib/test-suite-lanes.sh`: contingent only (the Phase 4 limit-derivation path). Reasoned
  `lane_declare` overrides, with `scripts/lib/test-suite-lanes.test.sh` kept green.

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/acceptance.md`: the
  baseline lines and the A1-A3 evidence table.
- `knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/acceptance-A<n>/`: per run,
  `meta.txt`, `load.tsv`, `rc`, `receipt.txt` and `member.log`.

## Open Code-Review Overlap

1 open scope-out touches these files: #14072 (workflow-consumer selector and lane ready flow, P3
residuals).

- **Fold in:** SIMP-E2 / ARCH-E5 / CQ-E1 (the census-cost loop repeats `skip_reason()`), per D7.
  `Ref #14072`, plus a comment naming the fixed part.
- **Acknowledge:** every other #14072 item (CQ-E6, CQ-E3, SEC-E2..E7, PAT-5, CQ-E4, TD-E3..E5, SIMP-E6,
  CQ-E7, the ready-run-wait.md items ARCH-E1..E3, PAT-3, AN-ESC-3..9, SIMP-E7). They are guard and
  wording gaps on paths this plan does not change. #14072 stays open for them. R11's remedy entry does
  not settle AN-ESC-3 (`census-over-budget` names no command), which stays open.

## Guard Contract

Mutation ids refer to the single Phase 1 mutation table.

### Guard 1 — pooled run is complete and fail-closed

**Property.** Under `--run` with J>1, every suite in ORDERED is launched exactly once and yields a
verdict, and the member exits non-zero if any launched suite exited non-zero or left an rc file whose
content is not exactly `0`.

**Assembly.** The chokepoint is the `rc.<idx>` file. Only one per-suite function writes it, and that
function serves both the worker subshells and the parent's STAR pass. The parent's verdict walk iterates
ORDERED (the selection), never the queues, so a suite the assignment dropped surfaces as
`rc-unreadable`. The J==1 path is today's loop. It writes no rc file, it is guarded by S32 and S32r, and
it is outside this property by design (R6).

**Mutation matrix.**

| Mutation | Must go RED |
|---|---|
| M1 assignment skips the last free suite | S32p (no `running:`/`done:`, and `rc-unreadable` printed) |
| M2/M3/M4 rc write removed, emptied, or arithmetic pass test | S34 |
| M5 a free worker's red suppressed (second member after a compliant first) | S33 |
| M6 compound: M1 plus a queue walk (the guard's own dispatch never reaches the dropped suite) | S32p |

**Harness rows.** S33 is a must-PASS input that differs from the canonical one: a red placed on a free
worker, with the same verdict shape. S34's unmutated arm must exit 0, so a harness that always reports a
red fails it.

**Anchor.** The S32 and S32r goldens are frozen text in the test file, captured from the origin/main
selector. A diff that changes both the serial output and a golden shows up in review as a golden edit.

### Guard 2 — no conflicting suites in flight together

**Property.** Two suites whose lane-token sets conflict are never running at the same instant, and a `*`
suite runs with nothing else in flight.

**Assembly.** The chokepoint is `row_class`, the selector's only caller of `lane_tokens_for` and
`lane_tokens_has_star`. It feeds `assign_pool`'s three-way split: worker 0, free workers, and the STAR
list. Exclusion holds by construction, given three facts:

- every token row is on one serial worker;
- token-free rows conflict only with `*`;
- the STAR list runs after every worker is reaped.

Two paths could break it: a second classification site, or the STAR pass moved before the `wait` loop.

**Mutation matrix.**

| Mutation | Must go RED |
|---|---|
| M7 chain predicate inverted | S35 (token pair `met`) |
| M8 all queues collapse to worker 0 (the guard's dispatch never exercised) | S35 (free pair `alone`) |
| M9 STAR pass reordered before the `wait` loop (REORDER row: the property is about the window) | S36 |

**Harness rows.** S35 observes INSIDE the window through a rendezvous, not by reading state after the
selector returns. Its `--jobs 1` arm is the must-PASS control: the free pair must record `alone`. A
rendezvous harness that always records `met` fails that arm.

**Anchor.** None stored. Tokens come from the live `scripts/lib/test-suite-lanes.sh`, whose census suite
gates overrides.

### Guard 3 — the member's modelled wall stays inside the bound

**Property.** On the pool path, every worker's modelled load is at most max(census chain,
`CENSUS_WALL_MS`) for any changed workflow, because named rows that would exceed it are printed as
cost-dropped. `--census-check` exits 2 when the census alone models a pooled wall above
`CENSUS_WALL_MS` at a fixed jobs=4.

**Assembly.** The chokepoint is one function, `assign_pool`, called three ways: by `--census-check` at
J=4, by the run's selection at J, and by admission inside it (named rows, J>1 only). Costs come only from
`row_cost_ms`, which calls `skip_reason()` (D7). The existing work-sum gate is a separate site and must
stay byte-identical.

**Mutation matrix.**

| Mutation | Must go RED |
|---|---|
| M10 `census-wall` comparison deleted | S38(a) |
| M11 admission deleted | S42 |
| M12 admission stops at the first reject (second member after a non-compliant first) | S42 (N2 not admitted) |
| M13 admission applied under `--jobs 1` | S43 |
| M14 `row_cost_ms` skips `skip_reason` | S15m (existing) |

**Harness rows.** S38(b) is the must-PASS input below the limit. S43 is the must-PASS serial input that
contains a heavy named row. S15f and S15m pin the work-sum line.

**Anchor.** `CENSUS_WALL_MS` is a literal in the selector. The ADR-242 amendment records its derivation
(R10) and run ids, so a change to the literal without an amendment edit is the unanchored weakening a
reviewer must reject.

### Guard 4 — a lane kill leaves nothing alive

**Property.** When the member is signalled, whether through the lane's group kill or as a TERM to the
selector alone, no worker subshell and no suite process survives. The work dir is removed only after the
suites are reaped.

**Assembly.** There are three chokepoints:

- the launch: plain `( ... ) &` in the member's process group, with no `setsid`;
- each worker's TERM trap, which forwards to `$sp` and reaps it;
- the parent's TERM trap, which waits until every worker is gone before `exit 143` lets the EXIT cleanup
  run.

Arm 28's K rows check the composed lane path with the pool engaged. S40 and S40b check the selector
alone.

**Mutation matrix.**

| Mutation | Must go RED |
|---|---|
| M15 workers under `setsid` | S40, arm 28 K-a |
| M16 worker TERM trap stops forwarding | S40b |
| M17 parent trap exits without waiting | S40b |
| M18 K-mut anchor rewritten | arm 28 K-mut (existing) |

**Harness rows.**

- S40 and S40b require all 4 pids to be recorded before the kill (anti-vacuity: a stub killed before it
  starts proves nothing).
- The S40 `--jobs 1` arm is the serial must-PASS shape.
- The stubs' slow TERM traps make the S40b window observable.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "make the ratchet lane's workflow-consumers member pass at default bounds on this host" [brief] | Phase 2 (pool, admission), Phase 4 | mapped |
| 2 | "Pick one of the issue's fixes" [brief] | Technical Decisions D1 (fix 3) | mapped |
| 3 | "A branch that edits one workflow gets `workflow-consumers verdict=PASS` at default bounds on this host, with load up to the core count." [issue #14136] | Phase 4 bar (a)-(c) | mapped |
| 4 | "Separate PR; it unblocks PR #13857 (which must NOT be touched in this run)." [brief] | Phase 4 throwaway worktree, never pushed; no #13857 file in Files to Edit | mapped |
| 5 | "The plan must include a reproducible local measurement of the member at default bounds as acceptance evidence." [brief] | Phase 4 driver and `acceptance.md` | mapped |
| 6 | "rule it via `soleur:engineering:cto` (do NOT ask the operator)" [brief] | decision-challenges.md D1-D8, R1-R11, R1a, R1b | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Pool in `scripts/workflow-consumer-suites.sh` | "run census rows in parallel with a cap" | asked |
| R1 named cost admission | — | inferred — justification: without it a `ci.yml` edit puts about 469 s of CI time on the chain and fails ask 3 (CTO R1) |
| `census-wall` gate | "derive the bound from census cost times a measured slowdown" (the factor the wall model applies) | inferred — justification: without it the census's 1.5 s of slack returns under the pool, and the next census row overruns the bound behind a green check (CTO D4) |
| Test rows and mutation rows in `scripts/workflow-consumer-suites.test.sh` | — | inferred — justification: `cq-write-failing-tests-before`; Guard Contract 1-4 need them, or the pool can drop a suite or turn a red into a PASS unnoticed |
| `done:` line plus the lane retain-on-PASS line (`scripts/pre-push-ratchet-lane.sh`) | "reproducible local measurement of the member" | inferred — justification: on a PASS the member log is deleted, so the measurement (and the R10 limit derivation) has no data without R8 |
| `scripts/pre-push-ratchet-lane.test.sh` rows | — | inferred — justification: arm 28 would otherwise exercise the blocked path, not the pool; the R8 line needs a row |
| `ready-run-wait.md` remedy | — | inferred — justification: every red line the gate prints needs a named remedy, and CI's L2 row reds on the new line (CTO R11) |
| D7 fold of #14072 SIMP-E2 | — | inferred — justification: the shared cost function would otherwise add a third copy of the skip rule (CTO F1) |
| ADR-242 amendment | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; ADR-242 records the member's execution model (CTO D6) |
| `acceptance.md` and `acceptance-A<n>/` | "reproducible local measurement of the member at default bounds as acceptance evidence" | asked |
| Token-audit follow-up issue | — | inferred — justification: `wg-when-deferring-a-capability-create-a` for the coverage R1 drops (CTO R1b) |
| Contingent `lane_declare` overrides | — | inferred — justification: the remedy F4f', R10 and R11 name if the chain is the long pole; no bound may be raised instead |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 8 (+1 contingent, +1 created folder set) | Estimated changed lines: about 650 (selector about 200, its test about 330, lane plus lane test about 40, ready-run-wait about 10, ADR about 30, acceptance about 40)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## User-Brand Impact

- **If this lands broken, the user experiences:** for the operator, two failure modes on a
  workflow-editing PR. The local ratchet lane may wrongly PASS: a red consumer is missed locally, and
  CI's required `test` context catches it later. Or it may wrongly RED: a false red from the pool blocks
  `gh pr ready`. No end user of the product sees anything, because the lane is local developer tooling
  and CI stays the merge gate (ADR-242).
- **If this leaks, the user's data / workflow / money is exposed via:** nothing new. The pool runs the
  same suites under the same `env -i` allowlist and scratch TMPDIR. It reads no credential. It writes
  only inside the selector's mktemp work dir, plus one retained log under `.git/ratchet-lane/`.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** this is local pre-ready tooling behind an unchanged CI merge
  gate. The worst outcome is one PR's ready step delayed, or one local miss that CI catches.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] `bash scripts/workflow-consumer-suites.test.sh` is green, including every new row and M1-M17.
  Each new row was observed RED against the pre-change selector, quoted in the PR body.
- [ ] `bash scripts/pre-push-ratchet-lane.test.sh` is green, including arm 28 with `pool jobs=` asserted
  and the new retain-on-PASS row.
- [ ] `bash scripts/workflow-consumer-suites.sh --census-check` exits 0. Its `census-budget` line equals
  the line recorded after the last `origin/main` merge into the branch. It prints
  `census-wall ms=<n> jobs=4 limit_ms=<CENSUS_WALL_MS>` with `n` at or below the limit.
- [ ] `grep -cF '(( run )) || exit 0' scripts/workflow-consumer-suites.sh` prints `1`.
- [ ] `grep -nE '^[[:space:]]*[^#[:space:]][^#]*\b(setsid|setpgid)\b' scripts/workflow-consumer-suites.sh`
  prints nothing. The behaviour itself is pinned by M15.
- [ ] `scripts/lib/test-suite-lanes.test.sh` is green, if the contingent overrides were added.
- [ ] ADR-242 carries the `#14136 (2026-12-14)` `amended_by` row and the amendment section, with the
  final `CENSUS_WALL_MS`, its derivation and the run ids.
- [ ] `acceptance.md` holds A1-A3, and each satisfies bar (a)-(c) with member-window load at or below
  1.25 x cores. Void runs are listed with their reason. A3 shows `dropped ... reason=cost` lines and
  every census row run.
- [ ] `git worktree list | grep -c wcm-accept` and `git branch --list 'wcm-accept-*' | grep -c .` both
  print `0`. Nothing was pushed from the scratch branches.
- [ ] The token-audit follow-up issue is filed, and its number is in decision-challenges.md
  `## Deferrals`.
- [ ] A comment on #14072 names the folded finding.
- [ ] The PR body says `Closes #14136`, `Ref #14072` and `Ref #<follow-up>`.
- [ ] CI's required `test` check is green on the pushed head.

### Post-merge

- [ ] On this host, after the next lane run that fires the member, this command prints at least one
  `done:` line and no `killed` line:
  `f="$(ls -1t "$(git rev-parse --path-format=absolute --git-common-dir)/ratchet-lane/"*-workflow-consumers.log | head -1)"; grep -cE '^WORKFLOW_CONSUMERS done: ' "$f"; grep -c '^WORKFLOW_CONSUMERS killed ' "$f"`
  The R8 line makes the log present on PASS.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change. The change is local developer
tooling (`scripts/`), one ship-skill reference doc and an ADR amendment. No product, marketing, legal,
finance, sales, operations or support surface is touched. No UI file is in Files to Edit or Files to
Create, so the mechanical UI-surface override did not fire.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-242 (Phase 3.1): add an `amended_by` row and a `## Amendment — 2026-12-14 (#14136)` section.
No new ADR (CTO D6).

### C4 views

No C4 impact. This was checked against
`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`:

- (a) External human actors: `founder` and `contributor` exist. Whoever pushes runs the lane, and no
  actor's access changes.
- (b) External systems: none are added. The lane's only external call is the existing
  `git fetch origin main` to `github`.
- (c) Containers or stores: the local ratchet lane, the selector and `scripts/` tooling are not modelled
  as elements. The element inventory (`actor`/`system`/`container`/`component` declarations in
  `model.c4`) contains none of them, and
  `grep -niE 'ratchet|pre-push|lefthook|workflow-consumer|test-all|census'` over the three files matches
  only unrelated prose.
- (d) Relationships: none changes.

The work phase also runs `bash plugins/soleur/test/c4-count-parity.test.sh` green.

### Sequencing

None.

## Test Scenarios

1. A workflow edit with a healthy tree runs 4-wide. The member prints the `pool`, `assign`, `running:`,
   `done:` and `drain` lines and exits 0 well inside 900 s (Phase 4, S32p).
2. One red suite on a free worker gives exit 1 with one `red:` block after the drain, and every other
   suite still runs (S33).
3. A missing, empty or garbled rc file is red with `rc-unreadable` (S34).
4. Two `lock:test-all` suites never overlap, and two token-free suites do (S35).
5. A `*` suite runs alone after the drain (S36).
6. The census outgrowing the modelled wall fails `--census-check` with `census-wall-over-budget` (S38).
7. A heavy named suite on the pool path is `dropped ... reason=cost`, and lighter later ones are still
   admitted (S42). Under `--jobs 1` nothing is cost-dropped (S43).
8. A lane kill or a selector-only TERM leaves no survivors, prints `killed ...`, and removes the work dir
   after the reap (S40, S40b, arm 28 K rows).
9. `--jobs 1` is byte-identical to today, red blocks included, apart from the `done:` lines (S32, S32r).
10. A missing lanes library gives `blocked reason=lanes-lib-missing` (S44).
11. A PASS keeps the member log (lane retain-on-PASS row).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- K-mut in `scripts/pre-push-ratchet-lane.test.sh` lands its mutant on the literal `(( run )) || exit 0`.
  Rewriting that line breaks an arm in another file, with a "did not land" failure.
- Never `setsid` workers. The lane's `timeout` kill reaches them only through the shared process group.
  A `( ... ) &` worker inherits SIGINT/SIGQUIT ignored, hence `trap - INT QUIT`.
- The parent must not exit on TERM before its suites are gone. Otherwise `timeout` sees its child exit,
  returns 124 and never sends the `-k` KILL, and a slow-TERM suite survives (measured by the architecture
  seat).
- `LANE_ENV` is `env -i`. The width is a selector default, and there is no env knob and no clamp (R2).
- `census-wall` and admission share `assign_pool`. A second estimate anywhere makes the gate and the run
  disagree.
- R1 admission is pool-only. `--jobs 1` must keep today's selection and output (S43).
- Re-run `--census-check` and re-record the baseline after every `origin/main` merge (#13966 learning).
- Acceptance runs are sequential and detached (`nohup` driver plus one Monitor until-loop). A foreground
  Bash call dies at the 600 s tool limit, and concurrent runs corrupt each other's load reading.
- A red that only appears in the pool is reproduced alone and beside its in-flight neighbours before it
  counts. The fix for a real conflict is a reasoned `lane_declare`, never a lower width or a raised bound.
