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

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** 7 (Phase 1, Phase 2, Phase 3, Phase 4, Guard Contract, Files to Edit, Scope Check), plus new `## Observability` and `## Risks & Mitigations` sections.
**Agents used:** `soleur:engineering:review:test-design-reviewer`, a verify-the-negative and self-audit grep pass, and `soleur:engineering:cto` (rulings DP1-DP4).

### Key Improvements

1. **Rows that would have failed or flaked on a correct implementation were redesigned.** S35, S36,
   S40 and S40b now hold on the event a mutant would cause and kill on an event
   (`kill -ALRM <timeout pid>`), not on fixed sleeps. S40/S40b size their stubs to the real worker
   shape (3 free + 1 chain at J=4). The existing S12 order check is pinned to `--jobs 1`. PM4 gets an
   injection arm, and K-b no longer asserts a line it can never print.
2. **The pooled member could still overrun 900 s through the selector's own test suite.** The suite is
   name-selected by `keyward-host.yml` and `main-health-monitor.yml` edits but priced at the 60000 ms
   floor. It now gets an honest `estimate` duration row (DP1). L4 is reshaped so admission cannot make
   it flaky (DP2).
3. **Admission walks named rows in cap take order, not enumerate order** (DP3, S42b, PM19). This
   restores the rarest-first fairness that F4e' rules.
4. **A process-group repro was run for R7.** It showed that a "no survivor within 5 s" check would pass
   mutant PM17, so S40b now checks at the instant the selector exits.

### New Considerations Discovered

- Planned mutant ids `M1`-`M18` collided with the suite's existing `M3`-`M37`, so they are now `PM<n>`.
- The plan cited a retired rule id for the ADR deliverable. It now cites `plan/SKILL.md` section 2.10.
- Signal-path mutants run isolated where available, and the selector refuses non-numeric or `<= 1`
  pids before it sends any `kill`.
- The plan lacked the `## Observability` section the deepen gate requires for a scripts change. It is
  added: the layer is local tooling, plus a grep probe.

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
  modelled load stays at or below 142000 ms of CI time. A suite that does not fit prints
  `dropped ... reason=cost` (CI still runs it). Census rows are never dropped.
- **New gate:** `--census-check` adds `census-wall`, which models the pooled wall against 142000 ms. The
  modelled wall today is the census chain, about 157000 ms, against about 448000 ms run serially.
  (Note, 2026-12-14 CTO ruling (C), R12: 142000 = floor((720 - 90) / 4.42) x 1000 from acceptance run A2; with
  ship-battery-owed cost-excluded the chain is 125031 ms of census rows, census-budget 416380 ms over 50 rows.)
- **Unchanged:** the lane argv, `COND_TIMEOUT` (900 s), `CENSUS_BUDGET_MS` (450000) and every census row's
  classification (one exclude row's reason text is corrected, DP1).
- **Honest self-price (DP1):** the selector's own test suite, which a `keyward-host.yml` or
  `main-health-monitor.yml` edit name-selects, gets an `estimate` duration row instead of the 60000 ms
  floor price, so admission drops it locally (it cannot be turned red by a workflow edit; CI runs it).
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
amendment runs the local `--affected` gate at pool width 4 (`plugins/soleur/scripts/affected-tests.sh` sets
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
  `census-wall-over-budget` (exit 2), with `CENSUS_WALL_MS=142000` (R10's 270000 lowered by R12, the 2026-12-14 CTO ruling (C): (720 s D5 bar - 90 s) / slowdown 4.42).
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
2. Capture the S32, S32r and S43 goldens. Run `git show origin/main:scripts/workflow-consumer-suites.sh`
   on their fixtures with `--run` and **no** `--jobs` (the old parser rejects the flag), and freeze the
   output as heredocs in the test file. This run is also the instrument check: re-running it must
   reproduce the golden byte for byte, which proves the golden independently of the usage failure the
   new rows show on today's selector.

### Phase 1 — Failing tests first

**`scripts/workflow-consumer-suites.test.sh`.** `mk_repo` copies the real `scripts/lib/test-suite-lanes.sh`
into `$R/scripts/lib/`. Fixtures that need a `*` row append one `lane_declare` to their own copy. A token
stub carries `test-all.sh` in a comment, which makes `_lane_derive` return `lock:test-all`. The fixture
writes `suite-durations.tsv` rows so it controls costs. Every pool row runs the selector with a private
`TMPDIR="$WORK/tmp.<row>"`.

**Determinism rules (deepen-plan test-design review).** No row proves an absence with a fixed sleep.

- Stubs hold on the **event a mutant would cause**, with a cap that a correct run pays at most once and
  that only a failure reaches. A pool-arm cap is about 15 s; a `--jobs 1` arm reads a 2 s cap from a
  fixture file, because there the verdict holds by construction.
- Overlap is read from an append-only event log (`printf 'start X\n' >> "$MARK/events"`), never from
  wall-clock intervals.
- Kills fire on an event: start `timeout -k 10 120 bash ...` in the background, poll (bounded) until the
  expected pid files exist, then `kill -ALRM <timeout pid>`. GNU timeout treats SIGALRM as its own
  expiry (verified on this host, coreutils 9.12: rc 124), so this is the lane's group-kill path fired by
  an event.
- Survivor checks reuse arm 28's pid-reuse-safe pattern (a token in the stub's argv matched against
  `/proc/<pid>/cmdline`, `a28_survivors`) and arm 28's reaper (`a28_reap`) on every arm's exit path,
  mutants included.
- Pool rows that need N in-flight stubs size the fixture to the worker shape: 3 free workers plus 1
  chain worker at J=4. A row that needs 4 concurrent stubs uses 3 token-free stubs plus 1 token stub,
  and its fixture has no extra token-free census row competing for a free slot.

Write each row before Phase 2 and record, in the PR body, **which clause** fails on today's selector.
Today's parser rejects unknown flags with `blocked "usage arg=..."` exit 2, so some rows are RED today
only through that usage error:

- **Usage-only RED today:** S32, S32r, S43, and S35s and S40s. Their discriminating
  evidence comes from elsewhere: PM13 for S43; for S32/S32r, the Phase 0.2 instrument check (the
  origin/main selector run without `--jobs` reproduces the golden byte for byte).
- **Wording-only RED today:** S41 (today's rc is already 2; the row asserts the exact
  `blocked reason=usage jobs=...` line) and S33 (no drain line yet).
- **Regression guards, not TDD rows:** S40p and S40b. Today's serial loop already leaves
  no survivor; these rows are RED today only on their pid-count precondition.
- **Properly RED today:** S32p, S35p, S36, S42b (star stub first in selection order), S38(a)/(b),
  S42, S44, and S34's injection arm.

| Row | Input | Asserts |
|---|---|---|
| S12 (existing, amended) | Unchanged fixture, now run with `--jobs 1` | Unchanged assertions, including `head -n 1 ran.log == census.test.sh`. Under the pool, `census.test.sh` and `names-ci-a` start together on two free workers, so the order check (and existing mutant M13) would become a coin flip. A pool arm instead asserts that on every `assign worker=` line the census rows precede the named rows. |
| S32 serial identity (green) | 6 census + 3 named stubs, `--run --jobs 1` | Output minus `done:` lines equals the frozen origin/main golden, byte for byte. Exactly one `done: <f> rc=0 seconds=<n>` per suite. |
| S32r serial identity (red) | The same, with one red census stub, `--jobs 1` | Exit 1. Output minus `done:` lines equals its frozen golden, with the red block inline right after the failing suite (R6). |
| S32p pool completeness | The same fixture, `--run` (default J=4) | Exit 0. Each selected suite has exactly one `running:` and one `done:` line. One `pool jobs=4 chain=<n> free=<n> star=<n> load1=<x> epoch=<s>` line, one `assign worker=<k> ms=<load> suites=...` line per non-empty worker, one `drain load1=<x> epoch=<s>` line. |
| S33 red off the chain | Pool, one token-free stub red (it is on a free worker, because worker 0 holds only token rows) | Exit 1. `red: bash <stub>` printed once, after the drain line. Every other stub is in `ran.log`. |
| S34 rc contract | Pool, all green (control arm); injection arm: one stub pre-creates `$TMPDIR/wcs.*/rc.<its idx>.tmp` as a **directory**, so the worker's temp write fails and no rc file appears (the row documents that it couples to the internal rc file name) | Control arm exits 0. Injection arm exits 1 with `red: ... (rc-unreadable)` naming that suite. PM2 and PM3 make the control arm red; PM4 makes the injection arm green. |
| S35p chain exclusion (pool) | Two token stubs A and B, two token-free stubs F1 and F2, each appending `start`/`end` events to `$MARK/events`. A holds until `start.B` exists (cap 15 s). F1 and F2 each hold until the partner's `start` exists (cap 15 s) | Token pair: `met` never recorded, where `met` means the partner's `start` exists and its `end` does not at the moment of observation; in the event log every `start B` follows `end A` (or the reverse). Free pair: `met` recorded (anti-vacuity). A correct run pays A's 15 s cap once; PM7 releases A at once and is caught regardless of load. |
| S35s chain exclusion (serial) | The S35p stubs under `--jobs 1`, cap 2 s read from the fixture | Free pair records `alone`. A harness that always records `met` fails this arm. |
| S36 star after drain | A stub whose label the fixture's lane lib declares `*`, placed **first** in selection order, plus 3 token-free stubs that hold until `start.star` exists (cap 15 s) | In the event log, `start star` follows every other `end`. Today's serial loop runs the star stub first, so the row is RED today. Under PM9 the star starts while the holders are still held, so the mutant is caught regardless of load. |
| S38 census-wall | `--census-check` with (a) a token chain of 142001 ms, and (b) a chain of 1000 ms; both fixtures keep the work sum under 450000, so `census-over-budget` cannot exit first | (a) prints `census-wall ms=142001 jobs=4 limit_ms=142000` and `census-wall-over-budget ...`, exit 2. (b) prints `census-wall ms=<n> jobs=4 limit_ms=142000` and `census-check ok`. In both, the `census-budget` line is byte-identical to the origin/main selector's for the same fixture. S15f, S15m and M19 are unchanged. |
| S40p group kill (pool) | 3 token-free stubs plus 1 token stub, each writing its pid first and carrying a row token in argv, then `sleep 60`. `timeout -k 10 120 bash scripts/workflow-consumer-suites.sh --base main --run` in the background; once 4 pid files exist (bounded poll), `kill -ALRM <timeout pid>` | Exactly 4 pids recorded, checked before any survivor check. rc == 124 (137 means the reap outran `-k 10`: the row fails as void, not as a pass). No recorded pid alive (cmdline-token check) and no `wcs.*` under the row's TMPDIR. |
| S40s group kill (serial) | The same, `--jobs 1`, expecting 1 pid | Same outcome. |
| S40b selector-only TERM | 3 token-free stubs plus 1 token stub. Each records its pid; its TERM trap writes `term.<pid>`, then waits for `$MARK/release` (cap 15 s), then exits 143. Start `bash ... --run` directly in the background (no `timeout`; the selector pid is `$!`; a row watchdog KILLs the group after 60 s and fails the row). After 4 pids exist, `kill -TERM <selector pid>` | (1) Within the cap, 4 `term.*` markers appear (PM16 leaves a stub without one). (2) While the stubs are held, the selector is still alive (PM17 has already exited). (3) Create `release`, `wait` the selector: rc == 143, 0 recorded pids alive at the instant `wait` returns, no `wcs.*` under the row's TMPDIR, and the selector printed `killed done=0/<n> in-flight=<4 names> unstarted=<n>`. |
| S41 usage | `--jobs 0`, `--jobs x`, `--jobs ''` | The exact line `blocked reason=usage jobs=<%q value>`, exit 2. |
| S42 named admission (pool) | Census chain 100000 ms, and 3 named token stubs in NAMED_SEL (enumerate) order: N1 50000 ms, N2 30000 ms, N3 20000 ms | N1 prints `dropped suite=<N1> workflow=<w> reason=cost` (100000+50000 > 142000). N2 is admitted (130000). N3 prints `dropped ... reason=cost` (150000). `truncated cap=12 remaining=2` is printed. `selected=` excludes N1 and N3. N1 and N3 never run. Every census stub runs. |
| S42b admission follows take order | Two changed workflows. The more common workflow has 2 expensive named token readers enumerated first (70000 ms each); the rarer workflow has 1 cheap named token reader enumerated last (15000 ms, so an enumerate-order walk drops it at 145000 and PM19 is killed). Census chain 60000 ms | The cheap reader is admitted (the cap takes it in round 1, rarest-first) and at least one expensive reader prints `dropped ... reason=cost`. Under an enumerate-order walk the expensive readers fill the chain first. |
| S43 no admission under `--jobs 1` | The S42 fixture, `--run --jobs 1` | N1, N2 and N3 are all selected and run. No `reason=cost` appears. Output minus `done:` lines equals the origin/main golden for that fixture (R1a). |
| S44 lanes lib missing | A fixture without `scripts/lib/test-suite-lanes.sh`, `--run` and `--census-check` | `blocked reason=lanes-lib-missing`, exit 2. No suite ran. |

**Harness changes.**

- `smrow` takes N old/new pairs (PM6 is a two-edit compound mutant); each pair must land and change the
  file, as today.
- `FLOOR=94` is raised to the new measured assertion count, so a silently dropped row trips the floor.
- Mutants that edit the selector's signal path (PM15-PM17) run under `scripts/soleur-sandbox.sh
  run-isolated` when it is available and report `UNVERIFIED-NO-NAMESPACE` otherwise. No mutant edits the
  `kill` operand line itself, and the selector refuses any pid in `PIDS` that does not match
  `^[1-9][0-9]+$` before signalling it.
- Mutation re-runs target one arm (`S35p`, `S40p`), not both arms.
- **L4 rewrite (DP2).** Run 1 (cap 12, default width): `pr-fanout-ledger.test.sh` is selected (census
  rows are never cost-dropped), and `main-health-monitor-workflow.test.sh` is either selected or named by
  `^WORKFLOW_CONSUMERS dropped suite=plugins/soleur/test/main-health-monitor-workflow.test.sh workflow=[^ ]+ reason=cost$`;
  it is never absent and never cap-dropped (a `dropped` line without `reason=cost`). Run 2 (the TD-7 cap
  200 run) is pinned to `--jobs 1`, with a comment saying it checks the name match, not admission; both
  suites are plainly selected. The row title and the TD-7 comment are updated.

**Mutation rows.** Ids are `PM<n>` because the existing suite already uses `M3`-`M37`. Each copies the
selector and applies the listed edit(s) through `smrow`; every one must go RED on its row:

| Id | Guard | Mutation | Row that goes RED |
|---|---|---|---|
| PM1 | G1 | The assignment loop skips the last token-free suite | S32p (no `running:`/`done:` for it, and `red: ... (rc-unreadable)` printed for it) |
| PM2 | G1 | The rc-file write is removed | S34 control arm |
| PM3 | G1 | The rc file is written empty | S34 control arm |
| PM4 | G1 | The pass test reads `(( rc == 0 ))` arithmetic instead of matching `^0$` (an absent or empty file reads as 0) | S34 injection arm |
| PM5 | G1 | A free worker's red is suppressed (the "second member after a compliant first" row) | S33 |
| PM6 | G1 | Compound (two edits): PM1 plus a verdict walk over the queues instead of ORDERED | S32p (the dropped suite has no `running:`/`done:` and no `rc-unreadable`) |
| PM7 | G2 | Token rows go to free workers (chain predicate inverted) | S35p (token pair `met`) |
| PM8 | G2 | All queues collapse to worker 0 (the pool silently serial) | S35p (free pair never `met`) |
| PM9 | G2 | The star pass moves before the `wait` loop (REORDER, one multi-line literal) | S36 |
| PM10 | G3 | The `census-wall` comparison is deleted | S38(a) |
| PM11 | G3 | The admission check is deleted (named rows always admitted) | S42 |
| PM12 | G3 | Admission stops scanning at the first rejected row (`break` instead of continue) | S42 (N2 not admitted) |
| PM13 | G3 | Admission applies under `--jobs 1` | S43 |
| PM19 | G3 | Admission walks NAMED_SEL in enumerate order instead of `TAKE_SEQ` | S42b |
| PM14 | G3 | `row_cost_ms` stops calling `skip_reason` (a skipped row is priced at 60000) | existing S15m, no new row |
| PM15 | G4 | `set -m` inserted before the worker launch loop (each worker gets its own process group, out of reach of the group kill) | S40p (survivors) |
| PM16 | G4 | The worker's TERM trap stops forwarding to `$sp` | S40b (fewer than 4 `term.*` markers; survivor) |
| PM17 | G4 | The parent's TERM trap exits without waiting for workers | S40b (selector gone while the stubs are held) |
| PM18 | G4 | `(( run )) \|\| exit 0` is rewritten | existing arm 28 K-mut ("did not land"), no new row |

**`scripts/pre-push-ratchet-lane.test.sh`:**

- Arm 28 `a28_infra` also copies `scripts/lib/test-suite-lanes.sh` into the fixture. **K-a** then
  asserts a `pool jobs=` line in the retained member log, so the composed kill path exercises the pool.
  K-b is unchanged: its `enum.hang` stub kills the selector in the enumerate probe, before selection, so
  it can never print `pool jobs=`.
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
   - Walks rows in the order it is given. The run and admission pass census rows in ORDERED order, then
     named rows in the order the round-robin cap **took** them (DP3), recorded as a `TAKE_SEQ` array at
     the existing `TAKEN[...]=1` assignment. `--census-check` passes the runnable census rows.
   - `star` rows go to the STAR list. `chain` rows go to worker 0. `free` rows go to the free worker
     (1..J-1) with the least load, ties to the lowest index.
   - Admission, for named rows only when J>1, R1: a named row is placed only if its target worker's load
     plus `row_cost_ms` is at most `CENSUS_WALL_MS`. Otherwise it is recorded as cost-dropped and the
     walk continues.
   - Outputs: per-worker queues, loads, the STAR list, the cost-dropped list, and
     `WALL_MS = max(load) + sum(star costs)`.
7. **Selection print.**
   - When J>1, call `assign_pool` over CENSUS_SEL then `TAKE_SEQ` before printing. This runs before
     `(( run )) || exit 0`, so selection-only runs print the same admission the lane applies (DP4).
   - Printed `suite=` lines and ORDERED keep today's order (census, then NAMED_SEL in enumerate order);
     only the admission walk uses take order.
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
       - Signal only pids that match `^[1-9][0-9]+$` (a `PIDS` entry that is empty, `0`, `1` or
         non-numeric would turn `kill` into a group or init signal): `kill -TERM` each valid pid, then
         poll until `kill -0` fails for every one, then `exit 143`.
       - The EXIT trap removes `$WORK` only after that. The J==1 path keeps `trap 'exit 143' TERM INT`.
10. **Comments** cite decision ids and this plan.

**`scripts/suite-durations.tsv` (DP1):** replace the `scripts/workflow-consumer-suites<TAB>1658<TAB>floor`
row with `scripts/workflow-consumer-suites<TAB><ms><TAB>estimate`, where `<ms>` is the larger of the
suite's local wall at the head this PR ships (after the new rows land; measure it with
`bash scripts/workflow-consumer-suites.test.sh` under `EPOCHREALTIME`, detached, about 5-8 min) and any
CI time available for it. `estimate` is an accepted source (`scripts/regenerate-shard-manifest.py`
`read_durations`: it supplies weight but stays out of the floor median and measured-only accounting;
no `estimate` row exists in the table today). Then run the durations consumers
`bash plugins/soleur/test/regenerate-shard-manifest.test.sh`,
`bash plugins/soleur/test/scripts-shard-manifest.test.sh` and
`bash scripts/test-all-corpus-weight-budget.test.sh` (each detached with an RC file). If any of them rejects the estimate row, stop and
get a new ruling (DP1); do not invent a mechanism.

**`scripts/workflow-consumer-census.tsv` (DP1):** correct the reason text of the
`exclude scripts/workflow-consumer-suites.test.sh` row to
`fixture-only: S-rows run in synthesized $R; L1-L4 run the selector on the live checkout but read only the registry and suite files, never a workflow file's content`.
Re-run `--census-check` (the reason must still validate).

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
   `CENSUS_WALL_MS` with its derivation and run ids (R10), and that the selector test's duration row is
   an `estimate` and why (DP1).
2. File the token-audit follow-up issue (R1b) before ship: a reasoned `lane_declare` audit of
   grep-false-positive `lock:test-all` tokens. The issue names `scripts/ci-push-dedupe.test.sh` (fixture
   text), `plugins/soleur/test/main-health-monitor-workflow.test.sh` (reads `test-all.sh` as a file at
   lines 47 and 1074; it never invokes it) and `scripts/workflow-consumer-suites.test.sh`. If the L4
   replay recorded in Phase 4 cost-drops `main-health-monitor-workflow.test.sh`, post that output on the
   issue as its re-evaluation trigger (DP2). Write its number into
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

Once, after the final `CENSUS_WALL_MS` is committed, record the L4 replay (selection only, cap 12, default
width) in `acceptance.md` and the PR body:
`printf '%s\n' .github/workflows/ci.yml .github/workflows/keyward-host.yml .github/workflows/main-health-monitor.yml > "$S/l4.list"; bash scripts/workflow-consumer-suites.sh --changed-from "$S/l4.list" --cap 12 > "$S/l4.out" 2>&1`
(about 140 s; run detached), then `grep -E 'main-health-monitor-workflow|pr-fanout-ledger|reason=cost' "$S/l4.out"`.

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
conflict reproduces. A branch-tier red in this suite's own S35p, S40p or S40b under burner load means the
row is flaky under load: fix the row, do not void the run.

## Files to Edit

- `scripts/workflow-consumer-suites.sh`: the pool, `--jobs`, `row_cost_ms`, `row_class`, `assign_pool`
  with R1 admission, `census-wall`, the `pool`/`assign`/`drain`/`done:`/`killed` lines, the rc contract,
  signal handling, `skip_reason()` moved up, and header docs.
- `scripts/workflow-consumer-suites.test.sh`: rows S32, S32r, S32p, S33, S34, S35p, S35s, S36, S38, S40p, S40s, S40b, S41-S44, S42b, the amended S12 and L4 (DP2), the harness changes (multi-edit `smrow`, raised `FLOOR`, isolated signal mutants) and
  mutation rows PM1-PM17 and PM19; `mk_repo` copies the lanes library.
- `scripts/pre-push-ratchet-lane.sh`: the R8 retain-on-PASS line in `tally_member`.
- `scripts/suite-durations.tsv`: the selector test's `estimate` row (DP1).
- `scripts/workflow-consumer-census.tsv`: the corrected reason text of the selector test's exclude row (DP1).
- `scripts/pre-push-ratchet-lane.test.sh`: `a28_infra` copies the lanes library; K-a asserts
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
| PM1 assignment skips the last free suite | S32p (no `running:`/`done:`, and `rc-unreadable` printed) |
| PM2/PM3 rc write removed or emptied | S34 control arm |
| PM4 arithmetic pass test (absent or empty reads as 0) | S34 injection arm |
| PM5 a free worker's red suppressed (second member after a compliant first) | S33 |
| PM6 compound: PM1 plus a queue walk (the guard's own dispatch never reaches the dropped suite) | S32p |

**Harness rows.** S33 is a must-PASS input that differs from the canonical one: a red placed on a free
worker, with the same verdict shape. S34's control arm must exit 0, so a harness that always reports a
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
| PM7 chain predicate inverted | S35p (token pair `met`) |
| PM8 all queues collapse to worker 0 (the guard's dispatch never exercised) | S35p (free pair never `met`) |
| PM9 STAR pass reordered before the `wait` loop (REORDER row: the property is about the window) | S36 |

**Harness rows.** S35p observes INSIDE the window: each stub holds on its partner's `start` event and records `met` only when the partner has started and not ended, and overlap is read from an append-only event log, not by reading state after the selector returns. S35s (`--jobs 1`) is the must-PASS control: the free pair must record `alone`. A harness that always records `met` fails that arm.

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
| PM10 `census-wall` comparison deleted | S38(a) |
| PM11 admission deleted | S42 |
| PM12 admission stops at the first reject (second member after a non-compliant first) | S42 (N2 not admitted) |
| PM13 admission applied under `--jobs 1` | S43 |
| PM19 admission walks enumerate order, not take order | S42b |
| PM14 `row_cost_ms` skips `skip_reason` | S15m (existing) |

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

Arm 28's K rows check the composed lane path with the pool engaged. S40p, S40s and S40b check the selector
alone.

**Mutation matrix.**

| Mutation | Must go RED |
|---|---|
| PM15 `set -m` before the launch loop (workers leave the member's process group) | S40p |
| PM16 worker TERM trap stops forwarding | S40b (missing `term.*` marker) |
| PM17 parent trap exits without waiting | S40b (selector gone while stubs are held) |
| PM18 K-mut anchor rewritten | arm 28 K-mut (existing) |

**Harness rows.**

- S40p and S40b require all 4 pids to be recorded before the kill (anti-vacuity: a stub killed before it
  starts proves nothing).
- S40s (`--jobs 1`) is the serial must-PASS shape.
- S40b's stubs hold in their TERM trap until a `release` file appears, so the window in which PM17 is visible is event-driven, not timed.
- Every arm reaps survivors with arm 28's `a28_reap` on exit, and the PM15-PM17 mutants run isolated where `scripts/soleur-sandbox.sh run-isolated` is available.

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
| ADR-242 amendment | — | inferred — justification: `plugins/soleur/skills/plan/SKILL.md` section 2.10 (Architecture Decision (ADR / C4) Gate; the retired rule id it replaced is not cited); ADR-242 records the member's execution model (CTO D6) |
| `acceptance.md` and `acceptance-A<n>/` | "reproducible local measurement of the member at default bounds as acceptance evidence" | asked |
| Token-audit follow-up issue | — | inferred — justification: `wg-when-deferring-a-capability-create-a` for the coverage R1 drops (CTO R1b) |
| `scripts/suite-durations.tsv` estimate row and census reason text | — | inferred — justification: without an honest price the pooled member itself overruns 900 s on a `keyward-host.yml` or `main-health-monitor.yml` edit, because admission prices the selector's own grown test suite at 60000 ms (CTO DP1) |
| Contingent `lane_declare` overrides | — | inferred — justification: the remedy F4f', R10 and R11 name if the chain is the long pole; no bound may be raised instead |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 10 (+1 contingent, +1 created folder set) | Estimated changed lines: about 720 (selector about 210, its test about 390, durations and census rows 2, lane plus lane test about 40, ready-run-wait about 10, ADR about 30, acceptance about 40)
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

## Observability

This change is local developer tooling (layer: the developer's own host, the ratchet lane). It has no
Sentry or Better Stack surface, and none is added: the lane prints its receipt to the pushing
terminal and writes retained logs under the git common dir, and CI's required `test` context is the
merge gate (ADR-242).

```yaml
liveness_signal:
  what: "the lane receipt line RATCHET_LANE member=workflow-consumers ... verdict=<PASS|RED|ABORT> plus, in the retained member log, one WORKFLOW_CONSUMERS done: <suite> rc=<n> seconds=<s> line per finished suite"
  cadence: per lane run that fires the member (every push or ready of a branch that edits .github/workflows/**)
  alert_target: the pushing operator's terminal (the lane prints the receipt and exits non-zero on RED or ABORT, which blocks gh pr ready per plugins/soleur/skills/ship/references/ready-run-wait.md)
  configured_in: scripts/pre-push-ratchet-lane.sh (tally_member, retain_log, R8 line) and scripts/workflow-consumer-suites.sh (pool, done:, killed, census-wall lines)

error_reporting:
  destination: stdout of the lane plus the retained log under $(git rev-parse --path-format=absolute --git-common-dir)/ratchet-lane/; CI's required test check re-runs every consumer suite and is the merge gate
  fail_loud: "WORKFLOW_CONSUMERS red: <argv> (rc-unreadable or tail of the suite log), WORKFLOW_CONSUMERS killed done=<n>/<total> ..., census-wall-over-budget ..., blocked reason=lanes-lib-missing, and the lane's ABORT reason=budget-exceeded"

failure_modes:
  - mode: the pooled member still overruns the 900 s bound (host slower than modelled)
    detection: lane prints ABORT reason=budget-exceeded and the selector's killed done=<n>/<total> line names the in-flight suites; the retained done: lines give the measured chain slowdown for R10
    alert_route: pushing operator's terminal; ready-run-wait.md routes the remedy
  - mode: the census alone outgrows the modelled pooled wall
    detection: bash scripts/workflow-consumer-suites.sh --census-check exits 2 with census-wall-over-budget, which CI's L2 row runs on every PR
    alert_route: the PR's required test check goes red
  - mode: a pooled suite fails only beside a conflicting neighbour
    detection: red: line after the drain plus the running:/done: timeline in the retained log; reproduced alone per Phase 4
    alert_route: pushing operator's terminal; fix is a reasoned lane_declare
  - mode: a named suite is skipped by cost admission
    detection: printed dropped suite=<f> workflow=<w> reason=cost line, counted in truncated; CI runs the suite
    alert_route: visible in the lane log and receipt; never silent

logs:
  where: $(git rev-parse --path-format=absolute --git-common-dir)/ratchet-lane/<stamp>-workflow-consumers.log (retained on PASS after R8, on RED/ABORT before it)
  retention: until the operator deletes it; the lane does not prune the ratchet-lane directory

discoverability_test:
  command: grep -oF 'census-wall-over-budget' scripts/workflow-consumer-suites.sh
  expected_output: "census-wall-over-budget"
```

The discoverability probe proves the shipped selector carries the new fail-loud line. Reading a live
run's signal is the post-merge AC command below, which reads the retained log; it needs the git
common dir, which Check 10's read-only sandbox may not expose, so it is not the declared probe.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] `bash scripts/workflow-consumer-suites.test.sh` is green, including every new row, the rewritten L4, and PM1-PM17 plus PM19.
  Each new row was observed RED against the pre-change selector, quoted in the PR body.
- [x] `bash scripts/pre-push-ratchet-lane.test.sh` is green, including arm 28 with `pool jobs=` asserted
  and the new retain-on-PASS row.
- [x] `bash scripts/workflow-consumer-suites.sh --census-check` exits 0. Its `census-budget` line equals
  the line recorded after the last `origin/main` merge into the branch. It prints
  `census-wall ms=<n> jobs=4 limit_ms=<CENSUS_WALL_MS>` with `n` at or below the limit.
- [x] `grep -cF '(( run )) || exit 0' scripts/workflow-consumer-suites.sh` prints `1`.
- [x] `grep -nE '^[[:space:]]*[^#[:space:]][^#]*\b(setsid|setpgid)\b' scripts/workflow-consumer-suites.sh`
  prints nothing. The behaviour itself is pinned by PM15.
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

## Risks & Mitigations

### Precedent diff: test-all's parallel pool (`scripts/test-all.sh`, `_pj_launch` / `_pj_reap` / signal drain)

| Concern | test-all pool (precedent) | This plan | Why it differs |
|---|---|---|---|
| Worker shape | One `( exec bash -c '...' )` per suite, so `/proc/<pid>/cmdline` carries the suite argv (the sibling census and ADR-196 refusal read it) | One `( ... ) &` worker per queue, running its suites in turn | Static queues (D2) need a long-lived worker. Nothing reads `/proc` cmdline for `workflow-consumer-suites.sh`. The suites themselves keep their own argv. |
| rc channel | `printf %s "$rc" > "$cap/<idx>.rc"` written directly; file presence means natural completion; a signal-killed worker writes nothing and is read through its wait status | `rc.<idx>.tmp` then `mv` (R9); the verdict walk runs only after every worker is reaped; anything other than exactly `0` is red | The walk never races a writer, so the only torn file comes from a killed worker; temp+mv makes that file absent, not partial, and absent is red. |
| Conflict model | `_pj_launchable`: a free slot and no token conflict against the live set, with backfill | Static: every token row on worker 0, `*` after the drain | All token rows share `lock:test-all` today, so dynamic admission would build the same chain (D2). |
| Signal drain | Prints `RUNNER_SIGNAL_DRAIN ...`, TERMs live workers, polls `kill -0` for a bounded 5 s, then records survivors as unaccounted | Prints `killed done=... in-flight=... unstarted=...`, TERMs workers, which forward TERM to their suite and reap it; the parent waits until every worker is gone (R7) | The bound comes from the caller: the lane's `timeout -k 10` KILLs the group if a suite ignores TERM. A manual selector-only TERM on a TERM-ignoring suite waits until the operator sends KILL; the lane is the only automated caller. |

### Signal-semantics repro (run during deepen-plan, 2026-12-14)

A 20-line model of the R7 pool (4 `( ... ) &` workers, each `stub & sp=$!; trap 'kill -TERM $sp; wait $sp; exit 143' TERM; wait $sp`, parent trap that TERMs workers and polls `kill -0` until all are gone) was run against stubs that record their pid and `sleep 60`:

| Case | Shape | Result |
|---|---|---|
| A | `timeout -k 2 3 bash sel.sh`, stubs exit at once on TERM | rc 124, 4 pids recorded, 0 alive, work dir removed |
| B | Same, stubs take 4 s on TERM (longer than `-k 2`) | rc 137, 0 alive, **work dir left behind** (the KILL skips the EXIT trap) |
| C | No `timeout`; `kill -TERM <selector pid>` only; stubs take 2 s on TERM | rc 143, 0 alive at the instant `wait` returned, 4 `termdone` markers, work dir removed |
| D | Case C against mutant PM17 (parent `exit 143` without waiting) | rc 143 with **4 alive at the instant `wait` returned**; they died about 2 s later |

Consequences written into the plan:

- S40b checks survivors at the instant the selector's `wait` returns, with no grace sleep. A
  "no survivor within 5 s" check would pass mutant PM17 (case D).
- S40b runs the selector without a `timeout` wrapper and expects rc 143 (case C). The earlier "137
  or 143 from timeout" shape mixed cases B and C.
- Case B is acceptable in the lane: the selector's work dir lives under `LANE_TMP="$PARENT/lane-tmp"`,
  and the lane's `cleanup()` removes `$PARENT`. S40p keeps its fast-TERM stubs and `-k 10`, so its "no `wcs.*`
  remains" assertion stays valid.

## Test Scenarios

1. A workflow edit with a healthy tree runs 4-wide. The member prints the `pool`, `assign`, `running:`,
   `done:` and `drain` lines and exits 0 well inside 900 s (Phase 4, S32p).
2. One red suite on a free worker gives exit 1 with one `red:` block after the drain, and every other
   suite still runs (S33).
3. A missing, empty or garbled rc file is red with `rc-unreadable` (S34).
4. Two `lock:test-all` suites never overlap, and two token-free suites do (S35p, S35s).
5. A `*` suite runs alone after the drain (S36).
6. The census outgrowing the modelled wall fails `--census-check` with `census-wall-over-budget` (S38).
7. A heavy named suite on the pool path is `dropped ... reason=cost`, and lighter later ones are still
   admitted (S42). Under `--jobs 1` nothing is cost-dropped (S43).
8. A lane kill or a selector-only TERM leaves no survivors, prints `killed ...`, and removes the work dir
   after the reap (S40p, S40s, S40b, arm 28 K-a).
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
