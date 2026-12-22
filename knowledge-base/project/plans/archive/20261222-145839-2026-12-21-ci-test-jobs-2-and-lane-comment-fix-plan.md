---
title: "ci: stop deriving lock:test-all from comments and make shard pricing serial-only (PR-A of #14252, before the SOLEUR_TEST_JOBS=2 flip)"
type: chore
date: 2026-12-21
slug: ci-test-jobs-2-and-lane-comment-fix
branch: feat-one-shot-14252-test-jobs-2-and-lane-comment-fix
issue: 14252
closes: none (PR body uses `Ref #14252`; #14252 stays open for PR-B, whose AC4 follow-through closes it)
priority: p3
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# ci: stop deriving lock:test-all from comments and make shard pricing serial-only (PR-A of #14252)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** 9 (Phase 1, Phase 2, Phase 3, Phase 4, Guard Contract 1-3, Observability, Acceptance Criteria, Test Scenarios, Dependencies & Risks)
**Research agents used:** general-purpose realism sweep (verify-the-negative + post-edit self-audit), soleur:engineering:research:repo-research-analyst (probe and regen feasibility), soleur:engineering:review:test-design-reviewer (guard harness adequacy), soleur:engineering:cto (rulings D1-D2)

### Key Improvements

1. The precondition probe now fits the sweeper's 300 s per-probe cap: a download-free NOT-YET path, bounded parallel downloads under a 240 s deadline, and a verdict taken only from `drift_violations` imported from regen, never from regen's overloaded exit 2 (CTO D2).
2. `--workflow` is refused under `--drift-report` (which fetches nothing), and `RUN_MODE ... source=` is printed by every window-loading mode (CTO D1, superseding part of S5).
3. Guard harnesses gain the capabilities their rows assumed: a jobs-API stub with pagination and must-skip rows, sentinel-byte checks for "refuse before output", a section 6 predicate run over fixtures (the real table has no empty override left), tab and 1 MiB `pipefail` fixtures, mirror-direction drift rows, and an enumerate seam for the probe test.
4. A committed workflow-parity row replaces reliance on the one-time dry-run dispatch for regression protection.

### New Considerations Discovered

- Merging PR-A triggers the routine release workflows (`version-bump-and-release`, `web-platform-release`, `deploy-docs`, `codex-marketplace`) via the `plugins/soleur/**` edits; the earlier "no push filter matches" claim was wrong. A post-merge AC now verifies those runs.
- Two further `suite-timings.tsv` readers (`debug-probe-residue-budget-13882.sh`, `pr-battery-gate-saving-9323.sh`) select by exact label and are unaffected by the stamp.
- Regen prices the registered set, so a label missing from one window becomes a floor row, not a drift violation; the probe compares measured label sets itself.
- The W=4 local-gate default is confirmed in code (`plugins/soleur/scripts/affected-tests.sh`, `SOLEUR_TEST_JOBS="${SOLEUR_TEST_JOBS:-4}"`).

## Overview

#14252 asks for three things: strip comment-only `lock:test-all` derivations (AC3), confirm W=1 vs
W=2 on real CI and flip `SOLEUR_TEST_JOBS: "2"` in ci.yml's `test-scripts` step (AC1/AC2), and
evaluate shard drift after rollout (AC4). Its 2026-12-16 comment adds a fourth: decide where shard
prices come from once CI timings are parallel (the ADR-240 provenance split).

The CTO agent ruled (2026-12-21, R1, after an advisor consult recommended the same) that this ships as
**two PRs under #14252**:

- **PR-A — this plan, draft PR #14513, `Ref #14252`:**
  1. **AC3.** `_lane_derive()` in `scripts/lib/test-suite-lanes.sh` stops deriving `lock:test-all`
     from full-line `#` comments. Measured today: 197 of 900 enumerated registrations derive
     `lock:test-all`; **126** of them only from a comment such as
     `# Auto-globbed by test-all.sh (scripts/lib/*.test.sh)`.
  2. **Provenance.** `scripts/test-all.sh` stamps the effective pool width (`jobs=N`) on its
     `__run_boundary_start__` timing row; `scripts/regenerate-shard-manifest.py` refuses to WRITE
     prices from any window holding a file that is not effectively `jobs=1` (`--drift-report` still
     runs and prints `RUN_MODE`); a `--workflow` selector (allow-list `ci.yml`, `main-health-monitor.yml`)
     lets regen price from `main-health-monitor.yml`, which now uploads its serial
     `suite-timings-scripts-*` artifacts; ADR-240 is amended.
  3. **Trigger for PR-B.** A follow-through tracker "PR-B serial-source precondition for #14252" with
     probe `scripts/followthroughs/serial-source-ready-14252.sh`; the sweeper closes it the day the
     monitor window prices and agrees with merge_group (CTO S6).
- **PR-B — later, new branch off a main that contains PR-A, `Ref #14252` + its own AC4 follow-through directive on #14252:**
  the flip, the AC4 follow-through probe, and the 5+5 interleaved W=1 vs W=2 A/B record. It opens only
  once the precondition tracker closes. Its spec is recorded in `## PR-B Hand-off`.

Why split (R1): an 8-hour A/B is valid only for a frozen head, and review fixes to classifier, regen or
monitor code inside a combined PR would void it; merging the flip together with the monitor upload
would leave ~30 h with no writable serial price window; and the precondition proves the monitor is a
fair stand-in for merge_group before anything depends on it.

Plan review found that main-health-monitor has had **no green run since 2026-12-10** (40 of the last 40
failed; in the newest 8 the only non-success job is `test-infra`; every scripts leg is green). Regen's
`--status success` selection would therefore never find a serial window, so a monitor run qualifies
by its scripts jobs' own conclusions, not the run's (CTO C1).

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief / #14478) | Reality (measured 2026-12-21) | Plan response |
|---|---|---|
| "#14159 splits `scripts/test-all-affected-c`" | #14159 was closed by PR #14474, which **re-priced** 4 rows to measured medians (test-all-affected-c 1,049,311 -> 397,415 ms); nothing was split. The suite's real runtime had already fallen (334-565 s per merge_group run). | The blocker's purpose holds (no monolith binds a leg). |
| "#14252 is waiting on a balanced Leg 8/12" (#14478 item 4) | Over the 8 green post-#14474 merge_group runs, Leg 8/12 has the **lowest** serial p50 (1,014 s). Binding legs are 12/12 (p50 2,122 s), 9/12, 11/12, 2/12, 4/12. | Not a blocker (CTO Q1). #14478 keeps the rebalance. |
| CTO T1 Gate 3: absolute `max(LEG_OBSERVED)/BOUND_PERFECT <= 1.30` | The serial window 50887865714 50877316616 50864571226 50858166464 50849050776 already reads **1.468** (leg 12: 2,211,550 / 1,506,315 ms), from #14478's imbalance. | PR-B's Gate 3 is a W=2-minus-W=1 delta (CTO Q2/R3). |
| Population 856 suites (issue Gate 4) | `GROUP_SHAPE light 875 12`; 900 `SUITE_COMMAND` rows across all groups. | PR-B Gate 4 uses its frozen head's enumeration. |
| Section 6 of `test-suite-lanes.test.sh` and the #14136 empty override stay valid | After AC3, the override for `tests/scripts/git-data-root-token-census` derives `""`; section 6 requires `derived == lock:test-all` and would go red. | Remove the override; rewrite section 6 (CTO Q5). |
| Fixtures do not depend on comment derivation | `scripts/workflow-consumer-suites.test.sh` `pstub` (`token` class) writes `# drives a sandboxed scripts/test-all.sh ...` so the REAL copied lanes lib derives `lock:test-all`; S35 depends on it. | Make it a code line `: scripts/test-all.sh` (CTO Q5). |
| "post-rollout regen reads serial timings from a serial emitter" (issue comment) | `main-health-monitor.yml` runs the same 12-leg light + 3-leg heavy manifests serially every 6 h (Inngest `cron-main-health-monitor`) but uploads only `monitor-leg-*` reports; regen's `green_main_runs(workflow="ci.yml", ...)` has a `workflow=` parameter the CLI does not expose. | Add the upload and a `--workflow` selector (Phase 3). |

## Research Insights

### Premise Validation (Phase 0.6)

- #14252 OPEN (p3, chore, engineering, meta/machinery; no `blockedBy`). Collision pre-check: only this branch's draft PR #14513 names it; no foreign gate process.
- #14159 CLOSED by PR #14474 (merged 2026-12-21T15:30:01Z) — a re-price, not a split.
- #14478 OPEN — full regen blocked by the G1 drift gate (6 grown rows), a corpus-cap breach and a heavy exemption-cap breach; legs not rebalanced. No open PR names it.
- Cited symbols exist on `origin/main`: `_lane_derive` (the `grep -qE 'test-all\.sh' "$f"` line), `_pj_resolve_run_mode` (called once, before the `_emit_bytes_probe "__run_boundary_start__"` site, so the effective width `_pj_jobs` is known when the row is written), G2f pin (`plugins/soleur/test/terraform-target-parity.test.ts` `g2fCiVerdict`: the runner step must `run:` exactly `bash scripts/test-all.sh scripts`; step `env:` is free — relevant to PR-B).
- ADRs: ADR-238 (2026-12-15 amendment: ci.yml stays serial; #14252 tracks flip + provenance + AC3); ADR-240 (shard assignment is checked-in derived data priced from merge_group medians); ADR-133/ADR-242 (fixed integer, never `auto`). None of the proposed mechanisms sits in a rejected-alternatives table.

### Property List (Phase 0.6b)

- P1. A suite whose only `test-all.sh` mention is a full-line comment is not serialized on `lock:test-all`.
- P2. A suite that mentions `test-all.sh` on any code line (including one with a trailing comment) keeps `lock:test-all`.
- P3. Committed shard prices are never derived from parallel (inflated) timings.
- P4. Serial timings keep being produced and are priceable once ci.yml goes parallel.
- P5 (PR-B). Each `test-scripts` leg runs two suites at a time, shipped only with paired evidence that it is faster, flake-free, and adds no balance drift.
- P6 (PR-B). After merge, W=2 behaviour on real merge_group runs is re-checked automatically and #14252 closes only on evidence.

### Cut List (Phase 0.6b)

- "AC4 needs a brand-new monitor" -> P6 -> partly covered by `scripts/watch-shard-balance-11564.sh` (weekly, absolute 1.30). Not cut: the watch is mode-blind and its absolute bound already fails at W=1, so PR-B still adds a one-shot probe (CTO Q7). The watch stays as-is.
- "Disposable branches for both A/B arms" (#14131 shape) -> P5 -> PR-B's head is the W=2 arm; only W=1 needs a throwaway branch.
- "Also strip `//`, `/*`, `*` comments" -> P1 -> measured: changes nothing for today's population and can hide heredoc code; cut (CTO Q5).
- "Refuse W>1 windows on every regen path" -> P3 -> only price-WRITING paths need it; `--drift-report` must still read W=2 windows (PR-B's Gate 3, the AC4 probe, the weekly watch).

### Value-Proposition Measurement (Phase 0.6c)

The speed case belongs to PR-B and is unmeasured until its series. Baseline, measured with
`gh api repos/jikig-ai/soleur/actions/runs/<id>/jobs` over the 8 green post-#14474 merge_group runs:
slowest test-scripts leg per run sorted `[1976, 2041, 2096, 2249, 2267, 2378, 2670, 2703]` s, median
2,258 s. PR-A's AC3 changes nothing in serial CI (lane tokens are read only when `SOLEUR_TEST_JOBS>1`);
its local effect is on the default `SOLEUR_TEST_JOBS=4` affected gate of `soleur:ship`/`soleur:work` (since
#12013) and the workflow-consumer pooled runner; Phase 1.6-1.7 record the census-check wall and two W=4
scripts runs before/after.

### Relevant files

- `scripts/lib/test-suite-lanes.sh` — `_lane_derive()`, override table (`lane_declare "tests/scripts/git-data-root-token-census" "" ...`), the "Derived signals" doc block in `lane_tokens_for`, the header's DECLARATIONS paragraph.
- `scripts/lib/test-suite-lanes.test.sh` — sections 1-7; section 6 = empty-override masking guard; dispatch floor `PASSES < 9`; one EXIT trap (section 7).
- `scripts/workflow-consumer-suites.test.sh` — `pstub()` token line and its doc comment; S35.
- Suites that copy the REAL lanes lib into fixtures (run all after Phase 1): `scripts/test-all-parallel-scheduler.test.sh`, `scripts/test-all-parallel-contention.test.sh`, `scripts/test-all-parallel-benchmark.test.sh`, `scripts/workflow-consumer-suites.test.sh`, `scripts/pre-push-ratchet-lane.test.sh`, `scripts/lib/test-selection-cache.test.sh`, `plugins/soleur/scripts/affected-tests.test.sh`.
- `scripts/test-all.sh` — `_pj_resolve_run_mode` (sets `_pj_jobs`), `_emit_bytes_probe` (writes `__run_boundary_start__\t0\tbytes_tmp=..\tbytes_tmpdir=..`).
- Boundary-row consumers: `scripts/regenerate-shard-manifest.py` (`merge_tsv` skips `__run_boundary*`), `scripts/lib/test-weight-drift.sh`, `scripts/watch-shard-balance-11564.sh`, `scripts/followthroughs/ci-leg-balance-9232.sh`; fixtures in `scripts/test-all-weight-drift.test.sh`, `scripts/watch-shard-balance-11564.test.sh`, `plugins/soleur/test/regenerate-shard-manifest.test.sh`.
- `scripts/regenerate-shard-manifest.py` — `green_main_runs(workflow="ci.yml", n, event)`, `--event {auto,push,merge_group}`, `--write`, `--durations-out`, `--drift-report`, `--timings-dir`, `DRIFT_SUITE_FACTOR`/`DRIFT_ABS_MS`/`DRIFT_TOTAL_PCT = 0.10`, `PRICE_DRIFT_RATIO`/`PRICE_DRIFT_ABS_MS`/`PRICE_DRIFT_MIN_TIMED`.
- `.github/workflows/main-health-monitor.yml` — `workflow_dispatch` with `dry_run` input (no tracker, no heartbeat); `test-scripts` (timeout 80, matrix 1/12..12/12) and `test-scripts-heavy` (1/3..3/3) via `SCRIPTS_SHARD`; checks out the dispatched ref.
- Prior A/B record: `knowledge-base/project/specs/archive/20261216-024855-feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md`.

### Institutional learnings applied

- `2026-12-16-ci-parallel-shards-env-allowlist-sigpipe-and-bimodal-leg8.md` — no global `GIT_*` exports; `producer | awk {exit}` / `producer | grep -q` under ignored SIGPIPE flakes at W>1; bimodal VM cohorts flip N=5 medians.
- `2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md` — re-check threshold decisions on the exact window; `--incremental --write` after merges.
- `2026-10-08-a-comment-skip-added-in-review-swallowed-the-real-map.md` — anchor comment skips to line start; keep a row that runs the classifier over the real population.
- `2026-10-07-a-comment-that-reproduced-the-call-shape-became-phantom-data.md` — comments satisfy presence greps.
- `2026-11-07-a-second-copy-of-a-predicate-tokenized-differently-and-a-gain-inside-the-noise.md` — one predicate shared by every consumer.
- `2026-12-21-a-test-pin-copied-from-a-priced-table-and-the-three-oracles-it-took-to-replace-it.md` — never pin a number derived from a committed table.
- `2026-07-27-my-ab-could-not-resolve-the-effect-i-concluded-from-it.md` — state the noise floor beside every delta (PR-B).
- `workflow-patterns/2026-12-15-subprocessors-parity-guard-and-shard-registration.md` — a new registered suite needs `run_suite`, affected edges, `--incremental` regen (PR-B's probe).

### Stack Skills

- soleur:typescript-node (repo-level `tsconfig.json`; this PR edits no TypeScript)
- soleur:nextjs-react (detector: `stack=nextjs app_dirs=apps/web-platform`; this PR touches no app code)

### External research and functional overlap

External research skipped: strong local context, no external API/security/payment surface.
Functional-discovery (3/3 registries): no community skill or agent overlaps.

## Open Code-Review Overlap

- #14072 (workflow-consumer selector P3 residuals) names `scripts/workflow-consumer-suites.sh`. **Acknowledge:** this PR edits only the `pstub` fixture line in the `.test.sh`, none of the selector code those findings target.
- #8881 (old K=6->K=7 rebalance review) names `ci.yml`. **Acknowledge:** PR-A does not edit ci.yml.

## Implementation Phases (PR-A)

### Phase 0 — Preconditions

1. `git fetch origin main && git merge origin/main` (no stash).
2. Record the baseline census on the merged tree for the PR body: `lock:test-all` derivations over all enumerated labels (197 of 900 on 2026-12-21) and the census-check wall.

### Phase 1 — AC3: comment-only `lock:test-all` (tests first)

1. In `scripts/lib/test-suite-lanes.test.sh` (CTO Q5, S1, S2):
   - **Section 8** (five synthetic fixtures in one `mktemp -d`, removed by extending the existing EXIT trap — never a second `trap ... EXIT`, which would replace section 7's): `comment-only.sh` (`# Auto-globbed by test-all.sh`) -> `""`; `indented.sh` (four spaces, then `# see scripts/test-all.sh`) -> `""`; `code.sh` (`bash "$REPO_ROOT/scripts/test-all.sh" --enumerate`) -> contains `lock:test-all`; `trailing.sh` (`echo hi  # test-all.sh`) -> contains `lock:test-all`; `mixed.sh` (a comment line mentioning test-all.sh, then a code line mentioning it) -> contains `lock:test-all`. Two harness fixtures beyond S2's five (test-design review): `tabbed.sh` (a TAB, then `# test-all.sh`) -> `""`, which kills a `^ *#` predicate; `large.sh` (the code-line mention on line 2, then ~1 MiB of filler), derived under `set -o pipefail` -> contains `lock:test-all`, which kills the `grep -v | grep -q` pipe form (a small fixture fits the pipe buffer and never trips SIGPIPE). The section counts fixtures checked and asserts the count is 7 (the `PASSES` floor counts `pass()` calls, not fixtures).
   - **Section 8b** (population census, no second copy of the predicate): run `_lane_derive` over every label the section-1 census resolves, print `lock_census locked=<n> total=<m>` for the PR body, assert `locked >= 1` and `total` equals the section-1 count.
   - **Section 6 rewrite** (S1): for each `lane_declare` entry with an empty token set, compute the RAW derivation (call `_lane_derive` on the file directly, bypassing the override table); fail if it is empty (redundant override) or contains `lock:test-all` (masks a real code-line dependency), and fail if the entry's reason does not name a token the raw derivation actually produced (`repo:index`, `cpu:pool` or `artifact:_site`). Implement the check as one function taking label, tokens, reason and file, run it over the real table (zero empty entries after this PR, so the real-table loop alone would check nothing) AND over fixtures that bypass `argv_of`: must-PASS (raw `repo:index` only, reason names `repo:index`); must-FAIL redundant (raw empty), lock-masking (raw contains `lock:test-all`), reasonless, and wrong-token (raw `repo:index`, reason names `cpu:pool`).
   - Raise the dispatch floor 9 -> 11; update the header's section list.
   - Run it against the UNMODIFIED classifier: section 8 (comment-only, indented) and section 6 (the `git-data-root-token-census` override is lock-masking today) must FAIL; quote the failing lines in the PR body.
2. `scripts/lib/test-suite-lanes.sh`: in `_lane_derive`, read the stripped body once into a function-local variable and test that — `local _body; _body="$(grep -vE '^[[:space:]]*#' "$f" 2>/dev/null || true)"; grep -qE 'test-all\.sh' <<<"$_body" && toks+="lock:test-all "` (no `grep | grep -q` pipe in a sourced function under `pipefail`; `local` because the lib is sourced into test-all.sh, workflow-consumer-suites.sh and the lanes test, which itself uses `_body`). The other three signals (`repo:index`, `cpu:pool`, `artifact:_site`) are unchanged and still match comments.
3. Remove the `tests/scripts/git-data-root-token-census` empty override and its comment block. Update the "Derived signals" doc ("test-all.sh mentioned on a non-comment line") and the header's DECLARATIONS paragraph (an empty override may only clear a named non-lock false positive).
4. `scripts/workflow-consumer-suites.test.sh`: `pstub` token line becomes `printf ': scripts/test-all.sh  # fixture: a code-line mention, so the lanes lib derives lock:test-all\n'`; doc comment: "`token` carries test-all.sh on a no-op code line".
5. Rewrite the two fix-it texts that prescribe "a reasoned `lane_declare` override" for a false-positive `lock:test-all` (S1): the `census-wall-over-budget` message in `scripts/workflow-consumer-suites.sh` and the matching sentence in `plugins/soleur/skills/ship/references/ready-run-wait.md`. New remedy: move the test-all.sh mention off a code line, or move the heaviest long-pole row to `exclude` with `cost: <ms> ms`; never raise `CENSUS_WALL_MS`. Keep the `census-wall-over-budget ms=<n> limit_ms=<L>` prefix (S38 pins it).
6. Run (priced durations from `scripts/suite-durations.tsv`): `bash scripts/lib/test-suite-lanes.test.sh` (~5 s), `bash scripts/test-all-parallel-contention.test.sh` (~15 s), `bash scripts/test-all-parallel-benchmark.test.sh` (~6 s), `bash scripts/lib/test-selection-cache.test.sh` (~2 s), `bash plugins/soleur/scripts/affected-tests.test.sh` (~34 s), `bash scripts/test-all-parallel-scheduler.test.sh` (~64 s), `bash scripts/pre-push-ratchet-lane.test.sh` (~108 s), `bash scripts/workflow-consumer-suites.test.sh` (~168 s), and every suite that reads `ready-run-wait.md` (`git grep -l ready-run-wait -- '*.test.*'`; today 9 suites under `plugins/soleur/`). Record `bash scripts/workflow-consumer-suites.sh --census-check` wall before and after (#14136 recorded 143,755 ms against a 142,000 ms limit; removing false locks should lower it).
7. **The changed default path (C4).** The `soleur:ship`/`soleur:work` affected gate hands the runner `SOLEUR_TEST_JOBS=4` itself (`plugins/soleur/scripts/affected-tests.sh`, the `SOLEUR_TEST_JOBS="${SOLEUR_TEST_JOBS:-4}"` call; #12013), so AC3 changes every pipeline's local gate. Before marking PR-A ready, run `SOLEUR_TEST_JOBS=4 bash scripts/test-all.sh scripts` twice on the final head and record pass/fail and wall time of each in the PR body. A suite that newly flakes because it lost a lock gets an explicit `lane_declare` with a reason citing the run.

### Phase 2 — `jobs=N` stamp

1. `_emit_bytes_probe` appends `\tjobs=<_pj_jobs>` to the `__run_boundary_start__` row only (end row unchanged). `_pj_jobs` is the EFFECTIVE width (set once, after every fallback; `1` on any serial fallback), never the requested `SOLEUR_TEST_JOBS`.
2. Boundary-row consumers were checked in plan review: `regenerate-shard-manifest.py` (`merge_tsv`), `scripts/lib/test-weight-drift.sh`, `scripts/watch-shard-balance-11564.sh`, `scripts/followthroughs/ci-leg-balance-9232.sh` all skip the row by a first-field prefix match, so an appended field is safe. Two further readers of `suite-timings.tsv` select rows by one exact suite label (`scripts/followthroughs/debug-probe-residue-budget-13882.sh`, `scripts/followthroughs/pr-battery-gate-saving-9323.sh`), so a boundary row never matches them; confirm the 9323 parse at implementation time. Extend the `scripts/test-all-weight-drift.test.sh` boundary fixture with the new field as the regression pin.
3. `scripts/test-all-parallel-scheduler.test.sh`: one arm asserting the timing log's start row — engaged under `SOLEUR_TEST_JOBS=2`: the banner is present with N >= 2 (otherwise an explicit SKIP line naming host capacity, never a vacuous pass) and the stamp equals that `width=N` (not a literal 2: `_pj_resolve_run_mode` narrows on a small host); the fallback arm writes a real timing file (today's A6 arm logs to `/dev/null`); fallback (the lanes-lib-unavailable arm): `jobs=1`; `SOLEUR_TEST_JOBS` unset: `jobs=1`.

### Phase 3 — Serial-only pricing and the serial source

1. `scripts/regenerate-shard-manifest.py`:
   - **Stamp parse.** There is no single window loader: fetched runs go through `fetch_timings_from_run`, local dirs through `fetch_timings_from_dir`, and both feed `merge_tsv`, which skips `__run_boundary*` rows and collapses files into `{label: max_ms}`. Parse `jobs=` from the `__run_boundary_start__` row inside `merge_tsv` (the one place every file passes through) and return it per file; both fetchers collect the widths per run or dir. Absent stamp = legacy serial (`jobs=1`): every merge_group and monitor artifact before PR-A is serial because neither workflow has ever set `SOLEUR_TEST_JOBS`. A malformed stamp (empty, non-integer, or `0`) counts as not serial (S3). A file with several start rows is not serial if any of them is (cannot happen today: test-all.sh runs `export -n TEST_TIMING_LOG`). The one unstamped parallel population is #14131's A/B dispatches on the deleted `ab-14131-*` branches (artifacts expire ~2026-12-30); no fetched population can contain them, and the runbook warns against passing their directories via `--timings-dir`.
   - **Refusal (one predicate, S3/C3).** `--write` and `--durations-out` die before opening any output when any file in the window is not effectively `jobs=1`. The message starts with the fixed prefix `refusing to price from a non-serial window:` (the Guard 2 rows anchor on it), then lists each offending run id or dir with its `jobs=` value, gives the remedy for the input mode in use (fetch: `--workflow main-health-monitor.yml`; `--timings-dir`: pass serial dirs only), and names `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`.
   - **`RUN_MODE`** (D1): every window-loading mode prints `RUN_MODE <group> jobs=<sorted distinct widths> source=<ci.yml|main-health-monitor.yml|timings-dir> files=<n>` — on stdout for `--drift-report` (which never refuses a non-serial window and always reads `source=timings-dir`, since it fetches nothing), on stderr for the fetch and price paths.
   - **`--workflow`** (default `ci.yml`; closed allow-list `ci.yml`, `main-health-monitor.yml`; anything else refused) is passed to `green_main_runs(workflow=...)`. Refused with `--group infra`, with `--incremental`, and with `--drift-report` (D1, same report-mode-fetches-nothing wording as `--event`). Under `main-health-monitor.yml`, `--event auto` resolves to `--branch main --event workflow_dispatch`, and an explicit `--event merge_group` or `push` is refused (C2). A monitor run qualifies when it completed, every `test-scripts` (or `test-scripts-heavy`) matrix job concluded `success` (jobs API), and 12/12 (or 3/3) artifacts are listed and unexpired (artifacts-list API, no download); the whole-run conclusion is ignored (C1). The selector drops `--status success` for `--status completed` plus that check, and lives in ONE function (e.g. `qualifying_runs(workflow, group, n)`) that regen's fetch path calls and the precondition probe imports, so qualification has one copy. Cost: one jobs call and one artifacts-list call per candidate examined (~5-6 typical, at most the candidate cap). Dry-run dispatches are accepted (identical suites). Leg counts stay read from ci.yml's matrices; assert the monitor's matrices match (`read_ci_leg_count` already parses the monitor's job blocks).
2. `plugins/soleur/test/regenerate-shard-manifest.test.sh`: the Guard 2 rows (see Guard Contract), plus one workflow-parity row read from the real files, so the one-time dry-run evidence has a committed regression check: the monitor's upload names match regen's artifact pattern, `TEST_TIMING_LOG` is set on both monitor scripts runner steps, the monitor's `actions/upload-artifact` SHA equals ci.yml's, `read_ci_leg_count` returns the same leg counts for both workflows (12 and 3 today), and the monitor sets no `SOLEUR_TEST_JOBS`. Capture regen output to a file and grep the file; never `regen ... | grep -q` under ignored SIGPIPE.
3. `.github/workflows/main-health-monitor.yml`: on the runner step of `test-scripts` and `test-scripts-heavy`, add `TEST_TIMING_LOG: ${{ runner.temp }}/suite-timings.tsv`, and an `if: always()` upload step named exactly as ci.yml's (`suite-timings-scripts-${{ strategy.job-index }}`, `suite-timings-scripts-heavy-${{ strategy.job-index }}`; `retention-days: 14`; `if-no-files-found: warn`), pinned to the same `actions/upload-artifact` SHA ci.yml uses. Artifact names are run-scoped, so they cannot collide with ci.yml's, and the report job downloads only `monitor-leg-*`. Do not set `SOLEUR_TEST_JOBS`. Run every suite that reads `main-health-monitor.yml` (`git grep -l main-health-monitor -- '*.test.*' scripts plugins tests`) and the workflow-consumer lane for the edited workflow.
4. Validate on the branch: `gh workflow run main-health-monitor.yml --ref feat-one-shot-14252-test-jobs-2-and-lane-comment-fix -f dry_run=true` (files no tracker, sends no heartbeat), arm a Monitor until-loop on completion (the dry run shares the `main-health-monitor-dry-run` concurrency group; a run cancelled while pending is re-dispatched, not read), then confirm 12 `suite-timings-scripts-<k>` + 3 `suite-timings-scripts-heavy-<k>` artifacts, each start row stamped `jobs=1`, and that `python3 scripts/regenerate-shard-manifest.py --drift-report --group light --timings-dir <the 12 dirs>` prints `RUN_MODE light jobs=1 source=timings-dir files=12` and `GROUP_SHAPE light <n> 12` (n = the head's light count, 875 today).

### Phase 4 — Precondition probe, records and hand-off

1. **Precondition probe (CTO S6, S4).** `scripts/followthroughs/serial-source-ready-14252.sh` + `scripts/followthroughs/serial-source-ready-14252.test.sh`, registered with `run_suite` in `scripts/test-all.sh`, its affected edges in `scripts/lib/test-affected-paths.sh`, then `python3 scripts/regenerate-shard-manifest.py --incremental --write`. Contract (`ci-leg-balance-9232.sh` template, `secrets=GH_TOKEN`):
   - Runtime contract (CTO D2): the sweeper kills a probe at `FT_PROBE_TIMEOUT` = 300 s (`scripts/sweep-followthroughs.sh`) and the convention treats a slow probe as a probe defect. Skeleton from `scripts/followthroughs/ci-leg-balance-9232.sh` (xtrace refusal, `GH_TOKEN` check, hardcoded `REPO=jikig-ai/soleur` because the launcher forwards no `GH_REPO`); resolve repo scripts from the probe's own dir (`ci-push-dedupe-soak-9512.sh` pattern).
   - **Cheap pass (no downloads).** Import regen via importlib (it has a `__main__` guard) and call its qualification function: window M = newest 5 qualifying main-health-monitor runs (C1); window G = newest 5 green merge_group ci.yml runs with 12/12 unexpired light artifacts. Fewer than 5 in either -> exit 2. Most sweeps end here after a few API calls.
   - **Deciding pass.** Download the 10 runs' light artifacts with parallelism 4, each download under its own timeout, all under a 240 s internal deadline, into per-run dirs; run regen `--group light --durations-out <tmp> --timings-dir <dirs>` once per window (each must exit 0 — a non-zero regen exit is never read as a verdict). Compare the two tables both ways by calling the imported `drift_violations` (each table as baseline of the other; existing rule: no row over 1.5x and over 10 s, total within 10%). The label sets must be equal except labels whose registration differs between the two windows' newest head SHAs: when the SHAs differ, `git archive <sha> | tar -x -C <dir>` (full tree; the sweeper checks out with fetch-depth 0) and `bash scripts/test-all.sh --enumerate-commands scripts` there (~3 s each; keep `SUITE_COMMAND` rows), each such label listed.
   - Exit 0 = both windows full and agreeing (the sweeper closes the tracker; the closing comment carries both windows' run ids). 2 = NOT YET (fewer than 5 qualifying runs, or artifacts expired mid-sweep). 1 = the windows disagree (comment the offending rows; stays open). 3 = gh/API failure, download failure, non-zero regen exit, or the 240 s deadline. 78 = refused under xtrace. Never 0 on an empty or partial window.
2. **ADR-240 amendment** via `soleur:architecture` (amend, not a new ADR): shard pricing stays serial; the run mode is stamped in suite-timings; regen refuses non-serial price windows and reports `RUN_MODE` on drift reports; `main-health-monitor.yml` is the serial price source once ci.yml runs W>1, qualifying runs by scripts-job conclusion. Alternatives: adopt W=2 prices (rejected: `DRIFT_TOTAL_PCT = 0.10` against +18.2% inflation measured in #14131, plus more 600 s cap crossings); a serial emitter with no stamp (rejected: nothing stops a W=2 window being priced by accident).
3. Runbooks: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — the stamp, the refusal message and both remedies, `RUN_MODE ... source=`, `--workflow main-health-monitor.yml` in the regen recipe (mandatory once ci.yml is parallel), that same-named artifacts of the two workflows are told apart only by run id, the `ab-14131-*` `--timings-dir` warning, and the AC3 change (comments no longer derive `lock:test-all`; the other three signals still do). `knowledge-base/engineering/operations/runbooks/local-gate-parallel-mode.md` — drop the closed #14159 from the CI row's blocker list; name the precondition tracker and #14252 (C4).
4. **Tracker and comments (ship phase).** File the follow-through tracker "PR-B serial-source precondition for #14252" (labels `follow-through`, `domain/engineering`, `chore`; milestone of #14252) whose body states the close criteria above, points at this plan's `## PR-B Hand-off` and `decision-challenges.md`, carries the verbatim resume prompt `/soleur:one-shot #14252 PR-B: flip SOLEUR_TEST_JOBS=2 per the PR-B Hand-off in knowledge-base/project/plans/<archived plan path>`, and ends with the directive `<!-- soleur:followthrough script=scripts/followthroughs/serial-source-ready-14252.sh earliest=<filing ISO time> secrets=GH_TOKEN -->` (before merge the probe reports NOT YET: no merged monitor run carries artifacts). Comment on #14252: the split, PR-A's scope, the tracker link (no directive on #14252 until PR-B). Comment on #14478: once ci.yml is parallel its regen must use `--workflow main-health-monitor.yml` (or the newest serial merge_group runs while they remain serial).

## PR-B Hand-off (spec for the next pipeline run under #14252)

Starts when the precondition tracker closes. PR-B writes its own plan; the binding rulings are rows Q2,
Q3, Q7, Q8, R2-R4, C6 and S4-S5 of
`knowledge-base/project/specs/feat-one-shot-14252-test-jobs-2-and-lane-comment-fix/decision-challenges.md`
(archived alongside this plan), which this section only indexes.

- **Deliverables.** `SOLEUR_TEST_JOBS: "2"` in the `env:` of ci.yml's `test-scripts` runner step (fixed integer, never `auto`; never on the `run:` line — G2f pin in `plugins/soleur/test/terraform-target-parity.test.ts`); `test-scripts-heavy` and `main-health-monitor.yml` stay serial. The AC4 probe `scripts/followthroughs/w2-rollout-drift-14252.sh` + `.test.sh` + `run_suite` + affected edges + `--incremental --write`. `ab-measurements.md`. ADR-238 amendment (verdict). The directive `<!-- soleur:followthrough script=scripts/followthroughs/w2-rollout-drift-14252.sh earliest=<merge ISO time> secrets=GH_TOKEN -->` + `follow-through` label on #14252.
- **A/B protocol.** One W=2 smoke dispatch first (Q8), freeze the head, throwaway `ab-14252-w1` = frozen head + one commit removing only the flip line, 5+5 interleaved `workflow_dispatch` runs with one in flight (Q3). Gate 1 paired (R2); Gate 2 zero failed W=2 legs with bounded open-flake retries (Q3); Gate 3 as a W=2-minus-W=1 delta plus the differential `PRICE_DRIFT_ROW` clause (Q2/R3); Gate 4 artifact completeness, label set, no `FAIL`/`KILLED`/`TRIPWIRE`/`skip=` rows, and every start row stamped with its arm's width. Re-measurement rule fixed before the run (R4).
- **AC4 probe.** Q7 with C6 (at most one failed leg, traced to an open serial-flake issue) and S5 (baseline = the newest 5 green serial merge_group runs at PR-B's ready time, run ids and recomputed ratio and slowest-leg p50 pinned in `ab-measurements.md`; 1.468 and 2,258 s today). Its test reads the job name and artifact-name pattern from ci.yml.
- **Verdict.** All gates PASS -> keep the flip and enroll the probe on #14252. Any FAIL -> PR-B is not merged; post the gate table on #14252 (stays open). Delete `ab-14252-w1` either way.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| One PR with flip + AC3 + provenance (the first CTO placement) | Review fixes would void the 8 h A/B; ~30 h with no writable serial window (CTO R1). |
| Wait for #14478's rebalance before any of this | Imbalance is W-independent (1.468 at W=1) (CTO Q1). |
| Keep Gate 3 absolute (<= 1.30) | Fails at W=1, so it cannot separate W=2 from W=1 (CTO Q2). |
| Gate 1 as "p50 cut >= 15% AND > W=1 spread" | Unpaired; at a 727 s spread it demands ~32% (CTO R2). |
| W=1 arm from merge_group runs + W=2 dispatches | Mixed events and code, not interleaved (CTO Q3). |
| Adopt W=2 merge_group timings as prices | Blocked by the 10% total-growth drift gate and the 600 s cap (CTO Q6). |
| Rely on the weekly shard-balance watch for AC4 | Absolute bound already fails at W=1; mode-blind (CTO Q7). |

Nothing here is deferred without a tracker: PR-B is tracked by #14252 (stays open) and triggered by the precondition follow-through tracker PR-A files; the rebalance by #14478.

## Architecture Decision (ADR/C4)

### ADR

- **Amend ADR-240** (`knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md`) via `soleur:architecture` in this PR (Phase 4.1).
- **ADR-238** is amended by PR-B with the rollout verdict; its 2026-12-15 amendment ("ci.yml remains serial") stays true after PR-A.

### C4 views

No C4 impact, checked against all three files (`model.c4` 1,367 lines, `views.c4` 210, `spec.c4` 54): (a) external human actors — none added or changed; (b) external systems — only GitHub Actions, modeled as `github`; the new artifacts stay inside it; (c) containers/data stores — none new (timing artifacts are GitHub Actions artifacts, as ci.yml's are today); (d) access relationships — unchanged. No workflow, heartbeat or Sentry check-in is added, so no count in `model.c4` edge prose moves; backed by a green `bash plugins/soleur/test/c4-count-parity.test.sh` (Phase 5).

### Sequencing

ADR-240's amendment is true from PR-A's merge (stamp, refusal and serial source all ship here). ADR-238 changes only with PR-B.

## User-Brand Impact

- **If this lands broken, the user experiences:** the operator (this repo's only CI user) sees a red `test-scripts` leg or a red main-health-monitor run, or a regen run that refuses a window it should price; locally, the default W=4 affected gate or the workflow-consumer pooled runner could flake if a suite that needed `lock:test-all` lost it.
- **If this leaks, the user's workflow is exposed via:** nothing new — no credential, data, or network surface is added; the new monitor artifacts carry suite labels and millisecond timings, the same as ci.yml's today.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** internal CI machinery; serial CI behaviour is unchanged by PR-A, and every change reverts in one commit.
- `threshold: none, reason: the touched workflow file gains only a timing-log env var and an artifact upload, with no secrets, deploy, or user-data path.`

## Observability

```yaml
liveness_signal:
  what: "main-health-monitor runs upload suite-timings-scripts-* artifacts whose __run_boundary_start__ rows stamp jobs=1; regen prints RUN_MODE on every drift report; the precondition probe reports on its tracker every sweep"
  cadence: "every 6 h (Inngest cron-main-health-monitor dispatch), every ci.yml run, and every follow-through sweep"
  alert_target: "the main-health-monitor tracker issue and Sentry check-in its report job already owns (a red scripts leg); the precondition tracker's sweeper comments (exit 1 posts the disagreeing rows); regen's non-zero exit in the session that runs it"
  configured_in: ".github/workflows/main-health-monitor.yml (test-scripts and test-scripts-heavy jobs), scripts/test-all.sh (_emit_bytes_probe), scripts/regenerate-shard-manifest.py, scripts/followthroughs/serial-source-ready-14252.sh"

error_reporting:
  destination: "GitHub Actions job status (ci.yml required test aggregator; main-health-monitor report job); regenerate-shard-manifest.py stderr; follow-through sweeper comments on the precondition tracker"
  fail_loud: "refusing to price from a non-serial window: <run id or dir> jobs=<n> ... (remedy for this input mode; see ci-test-scripts-sharding.md)"

failure_modes:
  - mode: "a W>1 timing window is priced into suite-durations.tsv"
    detection: "regen refuses --write and --durations-out on any file not effectively jobs=1 (Guard 2)"
    alert_route: "regen exits non-zero naming the runs, in the agent or operator session running it"
  - mode: "main-health-monitor stops producing serial timing artifacts, or they disagree with merge_group"
    detection: "the precondition probe exits 2 (too few qualifying runs) or 1 (disagreement, offending rows listed)"
    alert_route: "the precondition tracker stays open with a sweeper comment each sweep (Guard 3)"
  - mode: "a suite that needed lock:test-all lost it via AC3"
    detection: "the two pre-ready SOLEUR_TEST_JOBS=4 scripts runs (C4); PR-B's W=2 smoke and series"
    alert_route: "a red suite in the local gate or the PR-B smoke leg, named by label"

logs:
  where: "GitHub Actions run logs and suite-timings-scripts-* artifacts of ci.yml and main-health-monitor.yml; sweeper comments on the precondition tracker"
  retention: "14 days for artifacts (retention-days: 14); run logs per repo default; issue comments indefinitely"

discoverability_test:
  command: "grep -o -m1 -e 'RUN_MODE' scripts/regenerate-shard-manifest.py"
  expected_output: "RUN_MODE"
```

## Guard Contract

### Guard 1 — comment-only test-all.sh mentions derive no lock

**Property.** For every suite file the classifier maps, `_lane_derive` yields `lock:test-all` if and only if `test-all.sh` appears on a line that is not a full-line `#` comment, and no override silently restores or masks that.

**Assembly.** One chokepoint: `_lane_derive()` in `scripts/lib/test-suite-lanes.sh`, reached through `lane_tokens_for` (pooled dispatch in `scripts/test-all.sh`, `scripts/workflow-consumer-suites.sh`, `scripts/pre-push-ratchet-lane.sh`) after the override lookup misses. The override table is the second way to set tokens; rewritten section 6 admits an empty override only when it clears a named non-lock false positive. Population = every label `bash scripts/test-all.sh --enumerate-commands all` emits (section 8b census).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore the raw `grep -qE 'test-all\.sh' "$f"` (no strip) | RED: section 8 comment-only + indented |
| 2 | Strip only column-0 comments (`^#`) | RED: section 8 indented |
| 3 | Drop every line containing `#` (loses trailing-comment code lines) | RED: section 8 trailing |
| 4 | Test only the first line that mentions test-all.sh | RED: section 8 mixed |
| 5 | Delete the derivation line (never `lock:test-all`) | RED: section 8 code, trailing, mixed; 8b `locked >= 1` |
| 6 | Section 8/8b iterate zero fixtures or labels (own dispatch) | RED: section 8's fixture count == 7 and 8b's `total` equal to the section-1 count |
| 7 | Re-add the `git-data-root-token-census` empty override, or add an empty override on a suite with a code-line mention | RED: section 6 (redundant or lock-masking) |
| 8 | An empty override whose reason names no token, or names a token the raw derivation did not produce | RED: section 6 reasonless and wrong-token fixtures |
| 9 | Predicate `^ *#` (spaces only) | RED: section 8 tabbed |
| 10 | `grep -vE ... "$f" \| grep -qE 'test-all\.sh'` pipe under `pipefail` | RED: section 8 large (SIGPIPE on the producer) |
| 11 | Delete section 6's check body | RED: the must-FAIL fixtures (the real table has no empty entry left) |

**Harness rows:** (H1) Make section 6 read tokens through `lane_tokens_for` (which honours the override) instead of `_lane_derive` on the file — the override then hides its own raw derivation and row 7 stays green; RED on row 7 under the real harness proves section 6 bypasses the table. (H2) Must-PASS non-canonical input: a fixture empty override on a suite whose raw derivation is only `repo:index` from a comment, with a reason naming `repo:index`, passes section 6.

**Anchor.** No stored value: fixtures are synthetic and the census is recomputed every run.

### Guard 2 — no committed price comes from a parallel window

**Property.** `regenerate-shard-manifest.py` writes durations (via `--write` or `--durations-out`) only from a window whose every timing file is effectively `jobs=1` (stamped `jobs=1` on its start boundary row, or unstamped legacy), whichever input mode supplied it.

**Assembly.** Producer: the single `_emit_bytes_probe "__run_boundary_start__"` call in `scripts/test-all.sh`, after `_pj_resolve_run_mode`. Consumer chokepoint: `merge_tsv`, the one function every file passes through from both `fetch_timings_from_run` (gh-fetched) and `fetch_timings_from_dir` (`--timings-dir`); both write paths pass the refusal before any output is opened. `--incremental` reads no timings and is outside the window set. `--drift-report` reads windows but never writes prices, so it is deliberately not refused.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the refusal | RED: the `jobs=2` `--timings-dir` window writes |
| 2 | Check only the first file of the window | RED: two shapes — two `--timings-dir` args, and one dir with two artifact subdirs — with `jobs=2` in the one that sorts last (`sorted()` puts `-12` before `-2`) |
| 3 | Refuse on `--write` but not `--durations-out`, or open an output before refusing | RED: the `--durations-out` row pre-seeds the manifest and the `--durations-out` file with sentinel bytes and asserts both are byte-identical after the refusal |
| 4 | Refuse only in `fetch_timings_from_dir` | RED: the gh stub serves a `jobs=2` artifact zip and both `--runs 1 --write` and `--run <id> --write` must refuse (separate branches in `main()`) |
| 5 | Stamp the requested `SOLEUR_TEST_JOBS` instead of the effective `_pj_jobs` | RED: scheduler fallback arm must stamp `jobs=1` |
| 6 | Refuse on `--drift-report` too | RED: the W=2 drift-report row must print `RUN_MODE light jobs=2 source=timings-dir` and leg rows |
| 7 | Treat a malformed stamp (`jobs=`, `jobs=x`, `jobs=0`) as serial | RED: malformed-stamp row refuses |
| 8 | Select monitor runs by whole-run `success` | RED: stub run with a red `test-infra` job and green scripts jobs must price (C1) |
| 9 | Pass `--event merge_group` through under the monitor workflow | RED: the stub asserts the full gh argv (`--workflow main-health-monitor.yml --branch main --event workflow_dispatch`) (C2) |
| 10 | Accept any `--workflow` value | RED: `--workflow deploy.yml` refused; `--group infra`, `--incremental` and `--drift-report` with `--workflow` refused (D1) |
| 11 | Qualify every completed monitor run | RED: must-skip rows — a red or cancelled `test-scripts` leg; a red `test-scripts-heavy` leg with green light legs (kills a prefix match on `test-scripts`); 11/12 artifacts; a red leg on page 2 of the jobs API (the monitor has ~25+ jobs; the stub paginates) |
| 12 | Print `RUN_MODE` only under `--drift-report` | RED: a fetch-path row asserts stderr carries `RUN_MODE light jobs=1 source=main-health-monitor.yml` |

**Harness rows:** (H1) a fixture with `jobs=2` on the END boundary row only must not count as W=2 — proves the test reads the start row. (H2) Must-PASS: a legacy unstamped serial window (today's artifact shape) still writes.

**Anchor.** The stamp is written by the runner at run time, not by a PR author. A weakening must red two independent suites: the regen suite (consumer) and the scheduler suite (producer).

### Guard 3 — the precondition probe never reports ready on missing evidence

**Property.** `scripts/followthroughs/serial-source-ready-14252.sh` exits 0 only when both windows hold 5 qualifying runs with complete artifacts and agree both ways under the S4 label rule.

**Assembly.** One probe, one exit site for 0. Run qualification and drift thresholds are imported from regen (its qualification function and `drift_violations`), never re-implemented, so Guard 2's selection and this probe cannot diverge; regen's exit status is never a verdict input.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Exit 0 when the monitor window is empty | RED: zero-runs row expects 2 |
| 2 | Accept 4 qualifying runs | RED: four-runs row expects 2 |
| 3 | Compare one way only (either direction) | RED: two mirror rows — a monitor window 20% lower than merge_group expects 1, and 20% higher expects 1 (the drift rule flags growth only, so each direction needs its own row) |
| 4 | Ignore missing labels | RED: a monitor leg missing two labels (registration unchanged) expects 1. Regen prices the registered set, so a missing label becomes a floor row, not a violation: the probe compares the MEASURED label sets of the two windows itself |
| 5 | Treat a gh API failure as NOT YET or PASS | RED: API-failure row expects 3 |
| 6 | Read regen's non-zero exit as a disagreement | RED: a stub regen exiting 2 expects 3, not 1 |
| 7 | Copy the drift thresholds into the probe | RED: changing `DRIFT_SUITE_FACTOR` in a copied regen flips the verdict row |
| 8 | Ignore the internal deadline | RED: a download stub that sleeps past a lowered deadline expects 3 |
| 9 | Treat artifacts expired mid-sweep as disagreement | RED: the expired-artifact row expects 2 |
| 10 | Treat a non-serial merge_group file in window G as NOT YET | RED: a `jobs=2` merge_group artifact expects 3 with `merge_group window is no longer serial` (after PR-B the precondition can no longer be established from merge_group) |

**Harness rows:** (H1) a stub `gh` that ignores its arguments and returns the same canned list must not keep the zero-run and API-failure rows green — the stub asserts its argv. (H2) Must-PASS: a label added between the two windows' head SHAs is listed and does not fail. The label rule's enumerate step goes through a seam (`SOLEUR_SSR_ENUMERATE_CMD`, default `git archive` + `--enumerate-commands scripts`) so the suite feeds per-SHA label lists without touching the live `.git`. Failure injection runs inside the regen subprocess (a stub artifact or jobs call returning 500) and the suite asserts the exit class from the probe's own stderr line, not only its exit code.

**Anchor.** Thresholds and qualification are regen's own code, imported, not copied (row 7 proves it).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Strip comment-only `lock:test-all` false positives in `scripts/lib/test-suite-lanes.sh` (`_lane_derive()` `grep -qE 'test-all\.sh'`) so comments mentioning `test-all.sh` do not serialize unrelated suites, pinned by a regression guard in `scripts/lib/test-suite-lanes.test.sh` (CTO T2)." [issue #14252 AC3] | Phase 1, Guard 1 | mapped |
| 2 | "decide whether post-rollout `regenerate-shard-manifest.py --runs 5 --write` adopts `W=2` `merge_group` timings (with a one-time G1/census reconciliation) or reads serial timings from a serial emitter." [issue #14252 comment 2026-12-16] | Phases 2-3, ADR-240 amendment, Guard 2 | mapped |
| 3 | "run a controlled `W=1` vs `W=2` confirmation (N=5 interleaved runs) verifying all 4 CTO T1 rollout gates pass" [issue #14252 AC1] | `## PR-B Hand-off` (A/B protocol) | descoped — justification: CTO R1 sequences it into PR-B under the same issue; a frozen head is required and the serial source must be proven first. Tracked by #14252 (stays open). |
| 4 | "Flip `SOLEUR_TEST_JOBS: \"2\"` in `.github/workflows/ci.yml`'s `test-scripts` step `env:` (keeping `main-health-monitor.yml` serial per CTO T3)" [issue #14252 AC2] | `## PR-B Hand-off` (Deliverables) | descoped — justification: CTO R1; PR-B under #14252. |
| 5 | "after 5 post-merge parallel `merge_group` runs, run `scripts/regenerate-shard-manifest.py --drift-report --group light` and only re-seat `scripts/suite-shard-legs.tsv` if `max(LEG_OBSERVED) / BOUND_PERFECT > 1.30`" [issue #14252 AC4] | `## PR-B Hand-off` (AC4 probe); re-seat stays with #14478 | descoped — justification: CTO R1/Q7; the probe ships with the flip in PR-B; the absolute 1.30 re-seat is #14478's. |
| 6 | "pass `SOLEUR_TEST_JOBS: \"2\"` via step `env:`, never `--jobs=2` on `run:`, and pin fixed integer `\"2\"` rather than `\"auto\"`" [issue #14252 comment] | `## PR-B Hand-off` (Deliverables) | descoped — justification: CTO R1; PR-B. |
| 7 | "The plan must decide (via the CTO, never the operator) whether the SOLEUR_TEST_JOBS flip is gate-ready now, what evidence the W=1 vs W=2 confirmation needs ... and whether to ship the independent lane-classifier fix (AC3) on its own while the flip stays held behind measurable gates." [brief] | `decision-challenges.md` Q1-Q8, R1-R4 | mapped |
| 8 | "#14252 implement and ship." [brief] | Phases 0-5 (PR-A) + PR-B Hand-off | mapped (sequenced; see `decision-challenges.md` U1) |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/lib/test-suite-lanes.sh` edit | asks 1 | asked |
| `scripts/lib/test-suite-lanes.test.sh` sections 8/8b | asks 1 | asked |
| `scripts/lib/test-suite-lanes.test.sh` section 6 rewrite | — | inferred — justification: section 6 goes red after ask 1, and its purpose (no override masks a real lock) needs restating for the post-AC3 predicate (CTO S1) |
| `scripts/workflow-consumer-suites.test.sh` pstub line | — | inferred — justification: the fixture depends on comment derivation; S35 goes red when ask 1 lands |
| Removal of the `git-data-root-token-census` empty override | — | inferred — justification: section 6 fails it after ask 1 (CTO Q5) |
| Fix-it text edits in `scripts/workflow-consumer-suites.sh` and `ready-run-wait.md` | — | inferred — justification: their remedy becomes a section 6 violation after ask 1 (CTO S1) |
| `SOLEUR_TEST_JOBS=4` scripts runs before ready | — | inferred — justification: the default local gate is the path ask 1 changes (CTO C4) |
| `scripts/test-all.sh` `jobs=` stamp | asks 2 | asked |
| `scripts/test-all-weight-drift.test.sh`, `scripts/test-all-parallel-scheduler.test.sh` arms | asks 2 | asked |
| `scripts/regenerate-shard-manifest.py` refusal, `--workflow`, `RUN_MODE` | asks 2 | asked |
| `plugins/soleur/test/regenerate-shard-manifest.test.sh` rows | asks 2 | asked |
| `.github/workflows/main-health-monitor.yml` timing upload | asks 2 ("reads serial timings from a serial emitter") | asked |
| Dry-run monitor dispatch on the branch | — | inferred — justification: verification that the edited workflow's real matrix uploads what regen reads, before a broken health monitor reaches main |
| Precondition probe + tracker | asks 3-5, 8 | asked (the trigger that makes the sequenced asks happen; CTO S6) |
| ADR-240 amendment, runbooks | asks 2 | asked (`wg-architecture-decision-is-a-plan-deliverable`) |
| `## PR-B Hand-off` section, #14252/#14478 comments | asks 3-6, 8 | asked |

### Split Assessment

- Subsystems touched: 4 — `scripts/`, `.github/workflows/`, `plugins/soleur/` (one test, one skill reference), `knowledge-base/`
- Planned files: 18 | Estimated changed lines: ~650
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — already applied (CTO R1): this PR is PR-A; the flip, AC4 probe and A/B are PR-B under #14252. The remaining 4-root count is one test and one skill reference under `plugins/` and docs under `knowledge-base/`; splitting further would separate a guard or a fix-it text from its subject.

## Files to Edit

- `scripts/lib/test-suite-lanes.sh` — `_lane_derive` comment strip (`local _body`); remove the empty override; doc blocks.
- `scripts/lib/test-suite-lanes.test.sh` — section 6 (rewrite), 8 (five fixtures), 8b (census); floor 9 -> 11; header list.
- `scripts/workflow-consumer-suites.test.sh` — `pstub` token line + doc comment.
- `scripts/workflow-consumer-suites.sh` — `census-wall-over-budget` remedy text.
- `plugins/soleur/skills/ship/references/ready-run-wait.md` — the matching remedy sentence.
- `scripts/test-all.sh` — `jobs=` on the start boundary row; `run_suite` for the new probe test.
- `scripts/test-all-weight-drift.test.sh` — boundary fixture carries `jobs=`.
- `scripts/test-all-parallel-scheduler.test.sh` — stamp arm.
- `scripts/regenerate-shard-manifest.py` — stamp parse in `merge_tsv`, refusal, `RUN_MODE`, `--workflow` (allow-list, event mapping, job-level qualification).
- `plugins/soleur/test/regenerate-shard-manifest.test.sh` — Guard 2 rows.
- `.github/workflows/main-health-monitor.yml` — `TEST_TIMING_LOG` + `suite-timings-scripts-*` uploads on the two scripts jobs.
- `scripts/lib/test-affected-paths.sh` — edges for the new probe and any edge the affected-derive check reports missing.
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` — `--incremental --write` for the new suite only.
- `knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md` — amendment.
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — stamp, refusal, `RUN_MODE`, `--workflow` recipe, AC3 note.
- `knowledge-base/engineering/operations/runbooks/local-gate-parallel-mode.md` — blocker list (C4).

## Files to Create

- `scripts/followthroughs/serial-source-ready-14252.sh` — PR-B precondition probe (Guard 3).
- `scripts/followthroughs/serial-source-ready-14252.test.sh` — its suite.

(PR-B creates `scripts/followthroughs/w2-rollout-drift-14252.sh`, its `.test.sh`, and `ab-measurements.md`.)

## Acceptance Criteria

### Pre-merge (PR-A)

- [ ] `_lane_derive` derives `lock:test-all` iff `test-all.sh` is on a non-full-line-comment line; the seven section 8 fixtures (S2's five plus `tabbed`, `large`) and the 8b census pass; section 8 and section 6 were shown RED against the unmodified classifier (failing lines quoted in the PR body).
- [ ] The PR body records the 8b census (`locked`/`total`) before and after on the final head (197 locked of 900 today; about 71 after).
- [ ] Section 6 admits an empty override only when its raw derivation is non-empty, lacks `lock:test-all`, and its reason names the cleared token; `tests/scripts/git-data-root-token-census` has no override.
- [ ] Both fix-it texts prescribe moving the mention off a code line or moving the row to `exclude`; S38 and the `ready-run-wait.md` readers pass.
- [ ] The Phase 1.6 suites pass (S35 included); `--census-check` wall before/after in the PR body.
- [ ] Two `SOLEUR_TEST_JOBS=4 bash scripts/test-all.sh scripts` runs on the final head, pass/fail and wall time of each in the PR body.
- [ ] Every `__run_boundary_start__` row carries `jobs=<effective width>`; the scheduler arm proves engaged-width, fallback `jobs=1` and unset `jobs=1`.
- [ ] Guard 2 rows green: regen refuses `--write`/`--durations-out` on any non-serial or malformed-stamp file from either input mode, before opening output, naming each run or dir with its `jobs=` and the mode's remedy; `--drift-report` prints `RUN_MODE ... source=`; legacy windows write; `--workflow` allow-list, event mapping and scripts-job qualification hold.
- [ ] Guard 3 rows green for `serial-source-ready-14252.sh`; registered with `run_suite`, affected edges, `--incremental --write`.
- [ ] `main-health-monitor.yml` scripts legs upload `suite-timings-scripts-<k>` (12) and `suite-timings-scripts-heavy-<k>` (3) and set no `SOLEUR_TEST_JOBS`; the branch `dry_run=true` dispatch produced all 15 artifacts stamped `jobs=1`, and a drift report over its 12 light dirs printed `RUN_MODE light jobs=1 source=timings-dir files=12` (run id in the PR body).
- [ ] `.github/workflows/ci.yml` is unchanged (`git diff --quiet origin/main...HEAD -- .github/workflows/ci.yml`).
- [ ] ADR-240 amended; both runbooks updated; `bash plugins/soleur/test/c4-count-parity.test.sh` green.
- [ ] PR body uses `Ref #14252` (never `Closes`) and `Ref #14478`; the precondition tracker is filed with its directive and resume prompt; comments posted on #14252 (split, tracker link) and #14478 (serial price source).
- [ ] CI's required `test` check is green on the pushed head.

### Post-merge (automated)

- [ ] The first main-health-monitor run whose `headSha` contains the merge commit uploads 15 `suite-timings-scripts*` artifacts with `jobs=1` start rows (postmerge phase: `gh run list --workflow main-health-monitor.yml --json databaseId,headSha`, `git merge-base --is-ancestor <merge> <headSha>`, then `gh run download <id> -p 'suite-timings-scripts-*'`).
- [ ] The push-triggered runs on the merge commit — `version-bump-and-release.yml`, `web-platform-release.yml`, `deploy-docs.yml`, `codex-marketplace.yml` — conclude `success` (postmerge phase, `gh run list --commit <merge sha>`).
- [ ] The follow-through sweeper runs `serial-source-ready-14252.sh` on the precondition tracker; exit 0 closes it, the signal to resume #14252 with PR-B.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled Q1-Q8, R1-R4, C1-C6, S1-S6 and D1-D2 (`knowledge-base/project/specs/feat-one-shot-14252-test-jobs-2-and-lane-comment-fix/decision-challenges.md`): measure without waiting for #14478; paired Gate 1; AC3 inside the W=2 arm; serial-only pricing with a `jobs=N` stamp and main-health-monitor as the serial source qualified by scripts-job conclusion; split into PR-A (this plan) and PR-B with a machine-checked precondition tracker; AC4 as a follow-through probe on a merge_group baseline; a pre-registered re-measurement rule. Plan review (architecture-strategist, code-simplicity-reviewer, CTO devex lens) produced the C and S rulings; the deepen pass (realism sweep, repo research, test-design review) produced D1-D2. No operator decision is required; the sequencing is surfaced as U1. Product, Marketing, Legal, Finance, Operations, Sales, Support: no implications (internal CI scheduling; no user-facing surface, spend, or data).

## Test Scenarios

- (unit) Given a suite whose only `test-all.sh` mention is `# Auto-globbed by test-all.sh`, when `_lane_derive` runs, then it prints `""`.
- (unit) Space- and tab-indented comments -> `""`; a code-line mention followed by ~1 MiB under `pipefail` -> `lock:test-all`; `bash "$REPO_ROOT/scripts/test-all.sh"` -> `lock:test-all`; `echo hi  # test-all.sh` -> `lock:test-all`; comment line then code line -> `lock:test-all`.
- (unit) An empty override whose raw derivation is only `repo:index` and whose reason names it passes section 6; redundant, lock-masking, reasonless and wrong-token ones fail.
- (integration) Given the real enumerated population, section 8b prints `locked`/`total` with `locked >= 1`.
- (integration) Given the workflow-consumer pooled fixture with two `token` stubs, S35's pair never overlaps and the token-free pair does.
- (integration) Given `SOLEUR_TEST_JOBS=2` with the pool engaged, the start row stamps the banner's width; forced fallback and unset stamp `jobs=1`.
- (unit) Regen workflow-parity row: monitor upload names, `TEST_TIMING_LOG`, upload-artifact SHA and leg counts match ci.yml.
- (unit) Regen: a `jobs=2` file from `--timings-dir` or from a stubbed artifact zip refuses `--write` and `--durations-out` (no output file left); malformed stamps refuse; `--drift-report` prints `RUN_MODE light jobs=2 source=timings-dir`; a legacy window writes; an end-row-only stamp does not count; a monitor run with red `test-infra` and green scripts jobs prices; the gh argv under the monitor is `--branch main --event workflow_dispatch`.
- (unit) Precondition probe: zero or four qualifying runs -> 2; agreeing windows -> 0; a monitor window 20% lower or 20% higher, or missing measured labels -> 1; API failure, regen failure, deadline, or a non-serial merge_group file -> 3; artifacts expired mid-sweep -> 2; a label added between head SHAs is listed and passes; a changed `DRIFT_SUITE_FACTOR` in a copied regen changes the verdict.
- (e2e, `pyramid-justified: proves the monitor workflow's real matrix uploads the artifacts regen reads`) The branch `dry_run=true` main-health-monitor dispatch.

## Success Metrics

- 126 suites no longer serialize on `lock:test-all` (measured census delta).
- After merge, main-health-monitor produces a serial, priceable timing window every 6 h, which PR-B's precondition consumes.

## Dependencies & Risks

- **The default local gate changes behaviour.** Since #12013 the `soleur:ship`/`soleur:work` affected gate runs at `SOLEUR_TEST_JOBS=4`, so 126 suites run beside each other locally for the first time; the workflow-consumer pooled runner also changes. Mitigation: two `SOLEUR_TEST_JOBS=4` scripts runs before ready (C4), the Phase 1.6 suites and the census-check wall. Grouped by wording, nearly all 126 mentions are "Auto-globbed/Registered by test-all.sh" notes; the 2 that say "invoke" are descriptive. A suite that turns out to need serialization gets an explicit `lane_declare` with a reason.
- **The monitor is red on `test-infra`.** Job-level qualification (C1) keeps scripts timings usable; if a scripts leg itself goes red the window just has fewer candidates and the probe reports NOT YET.
- **No dispatcher starts PR-B.** The tracker's close (sweeper comment with both windows' run ids) and its resume prompt are the hand-off (S6, stated residual).
- **#14478 interaction:** until PR-B merges, merge_group windows stay serial and priceable; afterwards its regen must pass `--workflow main-health-monitor.yml` — the refusal makes the wrong window fail loudly. #14478 landing a manifest change before PR-B's series triggers R4's both-arms re-run.
- **Merging PR-A triggers the routine release workflows.** `plugins/soleur/**` edits (the regen test and `ready-run-wait.md`) match the push filters of `version-bump-and-release.yml`; `ready-run-wait.md` also matches `web-platform-release.yml` (which excludes only `plugins/soleur/docs/**` and `plugins/soleur/test/**`), `deploy-docs.yml` (`plugins/soleur/skills/**`) and `codex-marketplace.yml`. This is the same release path every skill edit takes; no app code changes. The postmerge phase verifies each of those runs concludes `success` (`wg-after-a-pr-merges-to-main-verify-all`). `scripts/`, `knowledge-base/` and `main-health-monitor.yml` (dispatch-only) match no push filter.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Anchor the comment predicate (`^[[:space:]]*#`); an unanchored `#` match drops code lines that carry a trailing comment (Guard 1 row 3).
- In a sourced function under `pipefail`, never `grep ... | grep -q`; capture the stripped body once, in a `local`.
- Extend section 7's EXIT trap instead of adding a second `trap ... EXIT` (the second replaces the first and leaks section 7's temp dir).
- Section 6 must compute the raw derivation with `_lane_derive` on the file, never through `lane_tokens_for`, or the override hides itself (Guard 1 H1).
- The stamp must be the effective width `_pj_jobs`, written after `_pj_resolve_run_mode`; the requested `SOLEUR_TEST_JOBS` lies on every fallback.
- The `jobs=` parse belongs in `merge_tsv`; a refusal in only one fetcher leaves the other price path open (Guard 2 row 4).
- Never select monitor runs with `--status success`: `test-infra` has kept every run red since 2026-12-10.
- A follow-through probe's exit 0 closes the issue it sits on; the precondition directive goes on its own tracker, never on #14252.
- The `discoverability_test` grep (`RUN_MODE` in regen) returns nothing until Phase 3 lands; it is a post-implementation probe.
- Do not touch ci.yml in PR-A; the flip and its G2f-pinned shape belong to PR-B.
