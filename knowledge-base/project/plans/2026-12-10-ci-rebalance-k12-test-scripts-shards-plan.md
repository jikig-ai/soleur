---
title: "ci: test-scripts (11/12) regressed to 37.6 min critical path — reprice/rebalance K=12 shards (epic #11556)"
type: fix
date: 2026-12-10
slug: ci-rebalance-k12-test-scripts-shards
branch: feat-one-shot-13849-rebalance-k12-shards
issue: 13849
closes: 13849
priority: p2-medium
domain: engineering
lane: cross-domain # Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed)
brand_survival_threshold: none
requires_cpo_signoff: false
---

# ci: test-scripts (11/12) regressed to 37.6 min critical path — reprice/rebalance K=12 shards (epic #11556)

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** Overview, Research Insights, Proposed Solution, Files to Edit, Implementation Phases, Technical Considerations, User-Brand Impact, Observability, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Dependencies & Risks (propagated to `tasks.md`)
**Research & review agents used:** `soleur:engineering:research:repo-research-analyst`, `soleur:engineering:research:learnings-researcher`, `soleur:engineering:cto` (ruling + DevEx advisory lens), `soleur:product:spec-flow-analyzer`, `soleur:plan-review` panel (DHH, Kieran, Code Simplicity, Scoped Advisor), `soleur:deepen-plan` §4.45 Realism Auditor (`verify-the-negative` + `post-edit self-audit`), §4.4/§5 Precedent-Diff & Architecture/Pattern Reviewer, §5 Security/Performance/Observability/User-Impact Reviewer, §5 Test-Design & Code-Quality Reviewer.

### Key Improvements

1. **Caught two guaranteed CI blockers before implementation:** added `scripts/test-affected-kb-consumers.baseline.txt` (`--write-baseline` for the 5 `argv-code` false-positive rows exposed when the two suites leave `ALWAYS_ON_SUITES`) and `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` (hardcoded `realized_saving_min=62.4` / `24.6` literals read live from `scripts/suite-durations*.tsv`, matching `#12698` and `#12964` precedents).
2. **Corrected CLI/test mechanics against source code:** fixed `--rows 33-38` → `--rows 32-38` so row `f1` (block 32) actually runs locally; fixed `--timings-dir` repeated-flag `action="append"` syntax and `--drift-report` prerequisite; tightened heavy exemption check to the two-sided band `739,242 ms <= weight <= 961,014 ms` (`badex` upper cap + `1.3x` `slack` lower bound); collapsed 27 root-level entries in `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` to `"glob:*.*"` + `"LICENSE"` (20× fewer root diff loops).
3. **Hardened negative claims, observability & slow-VM tail expectations:** narrowed runtime fallback (`exit 2` fail-closed on malformed rows/out-of-range legs/duplicates vs positional only on missing/`n`-mismatch), security CI/ship wording (`secret-scan.yml` live `rename-guard` vs `ci-oracle-lane` vs `ship` `--affected`), and `shard-balance-watch` notify-only exit-0 behavior; expanded `Guard Contract` to 3 guards (11 mutation rows) and extended `discoverability_test` to both light and heavy tables.

### New Considerations Discovered

- **Post-rebalance `leg 9/12` slow-VM variance tail:** replaying all 5 runs against the new K=12 packing shows `leg 9/12` (lowest median `1,204.9 s`) co-locates three `1.76×–1.86×` slow-VM-amplifying suites (`cloudflare-readonly`, `lint-orphan-test-suites-mutations-a`, `destructive-command-guard-mutation`), peaking at `1,930.4 s` (`~32–34 min` wall clock on a slow VM cohort) — monitor `9/12` alongside `11/12` post-merge.
- **`scripts-shard-totality-mutations.sh` `M7` heavy leg-2 pin & dirty-tree refusal:** heavy `0 moved` is load-bearing for `M7` (`scripts/battery-tag-authorship-mutations` on leg 2), and running `scripts-shard-totality-mutations.sh` locally requires committing `scripts/test-all.sh` and `scripts/suite-shard-legs.tsv` first.

## Overview

Re-price `scripts/suite-durations.tsv` (and its provenance-paired heavy table `scripts/suite-durations-heavy.tsv`) and regenerate the `K=12` `scripts/suite-shard-legs.tsv` (and `scripts/suite-shard-legs-heavy.tsv`) manifests from the five newest artifact-bearing green `merge_group` `ci.yml` runs (`48463435357`, `48450637398`, `48444516876`, `48436820413`, `48431032452`, refreshed immediately before `--write` if newer full-battery green `merge_group` runs land). Reconcile the downstream committed-weight, fast-tier, kb-consumers, and follow-through gates that the honest 5-run medians move (`scripts/suite-weight-exemptions.tsv`, `scripts/lib/test-affected-paths.sh`, `scripts/always-on-justifications.tsv`, `scripts/test-all.sh`, `scripts/test-all-affected.test.sh`, `scripts/test-affected-kb-consumers.baseline.txt`, and `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`), record the calibration in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, and file two tracking follow-up issues for out-of-shard single-suite regressions surfaced by measurement (`tests/scripts/no-tofu-ssh-mutation` and `plugins/soleur/test/debug-probe-residue.test.sh`).

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues/PRs checked live via `gh issue view` / `gh pr view`:** `#13849` (OPEN, target), `#11556` (OPEN, parent epic), `#12964` (MERGED, widened `K=8→K=12`), `#13104` (OPEN), `#13063` (OPEN, infra 6000 ms floor rows re-floored to 4000 ms), `#13533` (OPEN, `resolve-regenerable-conflicts.sh` shard tables), `#11562` (CLOSED, `--rows` splits), `#13064` (OPEN, infra split), `#13318` (OPEN, `approval-guard1-mutation` split). All premises hold.
- **Collision pre-check (`collision-precheck.sh 13849`):** Returned PR `#13877` (`WIP: feat-one-shot-13849-rebalance-k12-shards`), verified via `gh pr view 13877` to be this branch's own draft PR — zero foreign PR collisions. Foreign `test-all.sh` PIDs belong to unrelated worktrees.
- **ADR corpus check:** Verified `ADR-240` (checked-in derived manifests, sticky-LPT, `--runs`/`--timings-dir` median, `--incremental` add/remove), `ADR-312` (G1 regen drift gate, G2 corpus 600 s cap + `suite-weight-exemptions.tsv`, G3 `always-on-ledger.test.sh` + `NON_LIVE_CAP=95`, G4 dead-registration census), and `ADR-313` (`--rows` arm-split convention and `src=estimate` upgrading to `src=measured` on first real timings pass). No proposed mechanism conflicts with any rejected alternative.
- **Hand-set row check (`#13063` / `#13533`):** Inspected all non-`measured` rows in `scripts/suite-durations.tsv`: 59 `floor` rows (all at standard incremental defaults `1532`/`1535`/`1539` ms — zero custom floor rows like infra's 6000 ms rows in `#13063`) and 8 `estimate` rows (`ci-red-reduced-eligible`, `pqc-provider-probe`, `ready-ratchet-lane-fence`, `shellcheck-polite`, `token-sweep-registry`, `bastion-host-replace-gate`, `bastion-host-replace-workflow`, `keyward-mint-browser`), all seeded by feature PRs before first `merge_group` timing and all measured in 4–5 of the 5 newest green `merge_group` runs.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. Every light `test-scripts` suite in `scripts/suite-durations.tsv` carries an accurate 5-run `merge_group` median price (`0 at floor`) without silently dropping newly-landed or hand-set rows.
2. `scripts/suite-shard-legs.tsv` packs the `K=12` `test-scripts` legs within sticky-LPT tolerance (eliminating the ~698 s observed leg spread and bringing shard `11/12` and secondary tails back below `approval-guard1-mutation`).
3. Both `ci.yml` duration tables (`scripts/suite-durations.tsv` and `scripts/suite-durations-heavy.tsv`) stay provenance-aligned and pass every committed-weight, fast-tier, always-on-ledger, manifest, totality, and oracle-lane guard.
4. Any single suite exceeding ~6–8 min in `11/12` is split/bounded, and out-of-shard single-suite regressions discovered during measurement are tracked as follow-up issues rather than left invisible.

**Cut List:**

- Custom re-pricing script / manual TSV surgery → Properties 1 & 2 → already covered by `scripts/regenerate-shard-manifest.py` with repeated `--timings-dir <scratch>/<run_id>` flags (`action="append"`) and `--write --allow-growth` (`scripts/regenerate-shard-manifest.py:main`).
- Splitting a suite in `11/12` → Property 4 → zero suites in `11/12` exceed 6–8 min median (heaviest is `scripts/lint-orphan-test-suites-mutations-b` at `310.8 s` = 5.18 min, already a `--rows 19-40` half); cut per CTO ruling (Item 2).
- Inline refactor of `plugins/soleur/test/debug-probe-residue.test.sh` or `tests/scripts/test-no-tofu-ssh-mutation.sh` → Properties 3 & 4 → cut per CTO rulings (Items 1 & 2); tracked in dedicated follow-up issues.

### Value-Proposition Measurement (Phase 0.6c)

Measured via `gh run list --workflow=ci.yml --event=merge_group --status=success`, `gh run view <id> --json jobs,createdAt,updatedAt`, and `python3 scripts/regenerate-shard-manifest.py --drift-report` / dry-run over the 5 newest artifact-bearing green `merge_group` runs (`48463435357`, `48450637398`, `48444516876`, `48436820413`, `48431032452`) plus the 2 cited 2026-12-09 runs (`48374501284`, `48365301371`):

- **Current baseline (observed 5-run median leg sums on incumbent K=12 manifest):** range `894.7 s` (leg `6/12`) to **`1,592.9 s`** (leg `11/12`), spread **`698.3 s` (11.6 min)** vs `BOUND_PERFECT = 1,229.0 s` (20.5 min). Observed job wall clocks across the 7 runs: leg `11/12` hit **`37.6–38.7 min`** on 4 of 7 runs (slow VM cohort, ~1.45× scaling); leg `3/12` hit **`35.4–36.2 min`** on 2 runs after PR `#13684` regressed `tests/scripts/no-tofu-ssh-mutation` 5.8× (`62.7 s → 361.9 s` median, `566.4 s` max); leg `2/12` hit **`33.5 min`**; leg `12/12` hit **`31.7–34.3 min`**; leg `8/12` hit **`31.7 min`**.
- **Root-cause drivers in shard `11/12` (`suite-timings-scripts-10`):** prior incumbent overload (`LEG_PREDICTED[11] = 1,335.1 s` vs `1,152.7 s` mean) stacked with unpriced floor row `tests/scripts/cf-old-login-token-remint-bootstrap` (`1,539 ms floor → 200,127 ms measured`, `+198.6 s`), `scripts/lint-orphan-test-suites-mutations-b` (`257.5 s → 310.8 s`, `+53.3 s`), `scripts/test-affected-kb-consumers` (`200.1 s → 228.4 s`, `+28.4 s`), `tests/scripts/cf-lb-overlay-gate` (`4.6 s → 23.7 s`, `+19.2 s`), `scripts/learning-retrieval-bench` (`1.1 s → 20.1 s`, `+19.0 s`), and `scripts/zot-fill-rate-standing-wiring` (`105.4 s → 121.6 s`, `+16.2 s`), partially offset by `tests/scripts/bastion-host-replace-workflow` (`234.9 s estimate → 155.6 s measured`, `-79.3 s`).
- **Predicted post-rebalance (scratch simulation of `regenerate-shard-manifest.py` with repeated `--timings-dir <scratch>/<run_id>` over the 5 newest runs + `--write --allow-growth`):** 835/835 measured (`0 at floor 1555 ms`), total `14,747,713 ms`, 61 rows moved, **per-leg predicted totals `1,204.9–1,266.0 s` (20.1–21.1 min), spread `61.1 s`** (11.4× tighter). Leg `11/12` drops **`1,592.9 s → 1,231.4 s` (`-361.5 s` = `-6.0 min` uncontended, `-9 to -11 min` on slow VM cohorts)**. Replaying raw per-run timings across the new packing also flags `leg 9/12` (`1,204.9 s` median, co-locating three `1.76×–1.86×` slow-VM-amplifying suites) as the widest slow-VM tail (`RunMax = 1,930.4 s` / `32.2 min` suite time, `~34 min` with setup).

### Local Research & Downstream Gate Inventory (Phase 1)

- **Guards & consumers verified by `repo-research-analyst`:**
  - `plugins/soleur/test/scripts-shard-manifest.test.sh` (manifest `n == ci.yml N`, provenance, key parity, sorted labels, `MIN_CASES=45`).
  - `plugins/soleur/test/scripts-shard-totality.test.sh` (totality union across K=12 legs + distinct-legs pin for `-<letter>` `--rows` arms).
  - `plugins/soleur/test/regenerate-shard-manifest.test.sh` (dry-run invariance + Fixture Z3, compatible with `0 at floor`).
  - `scripts/test-all-corpus-weight-budget.test.sh` (`CORPUS_SUITE_CAP_MS=600000`, minimal-ledger invariant — **requires deleting `scripts/test-all-infra-coverage-notice` from `scripts/suite-weight-exemptions.tsv`** because its fresh median dropped `644,654 → 422,441 ms <= 600,000 ms`).
  - `scripts/test-all-fast-tier-budget.test.sh` (`LOCAL_FAST_CAP_MS=10000`, `LOCAL_FAST_TOTAL_CAP_MS=300000` — **breaks on 2 `ALWAYS_ON_SUITES` entries**: `plugins/soleur/test/debug-probe-residue.test.sh` `8,541 → 54,318 ms` and `scripts/rename-guard` `4,463 → 11,196 ms`; total is `224,597 ms <= 300,000 ms`).
  - `scripts/always-on-ledger.test.sh` (bidirectional parity `ALWAYS_ON_SUITES == scripts/always-on-justifications.tsv`, `NON_LIVE_CAP=95` — shrinking non-live 82→80 passes).
  - `scripts/test-all.sh` (`_MIN_ALWAYS_ON_DECLARED=114 → 112`) and `scripts/test-all-affected.test.sh` (row `f1`: `114 → 112`; row `tg6`: `9 → 10` because `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` declares `glob:knowledge-base/**.sh`).
  - `scripts/lint-orphan-test-suites.sh` (every `AFFECTED_*_PATHS` array non-empty, resolves to tracked paths/valid `glob:`, self-includes `"scripts/lib/test-affected-paths.sh"`).
  - `scripts/test-affected-kb-consumers.test.sh` (`always_on` suites are skipped in `oracle.py:violations()`; demoting `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` to `edge:declared` brings both into `violations()` → `suite_refs()` → `argv_code_refs()` → `scan()`, producing 5 new `argv-code` false-positive rows that require regenerating `scripts/test-affected-kb-consumers.baseline.txt` via `--write-baseline` — same `#11648` precedent as `grep-q-pipe-guard.test.sh`, and also triggered automatically by `scripts/pre-push-ratchet-lane.sh`).
  - `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` (`pr-battery-gate-saving-9323.sh` reads committed `scripts/suite-durations.tsv` and `scripts/suite-durations-heavy.tsv` live; the test hardcodes `realized_saving_min=62.4` and `24.6` — guaranteed to shift on re-price, matching `#12698` and `#12964`).
  - `scripts/test-all-weight-drift.test.sh` (verifies `scripts/test-all.sh` wiring anchors `A1–A4`, `scripts/lib/test-weight-drift.sh` comparator `A6`, and `scripts/lib/test-affected-paths.sh` pins `A5` using synthetic duration fixtures; `MIN_ASSERTIONS=47`).
  - `plugins/soleur/test/fixture-relative-assert.test.sh` (fast write-verb baseline check; verified zero write verbs added by our edits, run as regression insurance matching `#12698`/`#12964`).
  - `scripts/ci-oracle-lane.test.sh` (`check_legs` 1,500,000 ms cap — verified all 5 oracle legs at `345.8–570.2 s` against fresh durations: PASS).
- **Institutional learnings applied (`learnings-researcher`):**
  - `2026-10-03-a-manifest-priced-from-staged-runs-misses-a-suite-that-landed-after-them.md`: re-list newest green `merge_group` runs right before `--write` and require dry-run `0 at floor` against the branch's registered set (under `--timings-dir` / `--runs`, `regenerate-shard-manifest.py` does not carry forward incumbent `src=estimate` rows, so any newly landed suite must be covered by a green `merge_group` run before `--write`).
  - `2026-10-30-audit-accept-rows-need-every-boundary-line-and-regen-pricing-can-break-committed-invariants.md` & `2026-11-27-a-guard-that-restates-the-literal-it-verifies-cannot-catch-its-drift.md`: run every dependent of `suite-durations.tsv`.
  - `generated-tsv-conflicts-resolve-semantically-20261116.md` & `2026-12-04-taking-mains-copy-of-a-generated-table-dropped-this-branchs-rows.md`: on any `origin/main` rebase conflict in the shard TSVs, re-run the generator on the merged tree and verify `git diff` against any newly landed hand-set/estimate rows.
  - `editing-test-all-sh-while-a-battery-executes-it-corrupts-by-byte-offset-20261113.md`: never edit `scripts/test-all.sh` while any test battery reading it is executing.
  - Verified `scripts/ci-pr-affected*` (S4 replay) was retired on 2026-11-09 (`ls` returned absent), so no `.accept.tsv` update applies.
- **Discovery & External Research (Phases 1.5, 1.5b, 1.6):** No uncovered stacks; internal CI shard tooling already exists (`scripts/regenerate-shard-manifest.py`) with zero external/community overlap; strong local context and live measurements — external research skipped.

### CTO Technical Rulings (2026-12-10, recorded in `decision-challenges.md`)

1. **Fast-tier budget reconciliation:** Demote `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` from `ALWAYS_ON_SUITES` to `edge:declared` (`scripts/lib/test-affected-paths.sh`, `scripts/always-on-justifications.tsv`, `_MIN_ALWAYS_ON_DECLARED` `114→112` in `scripts/test-all.sh` + `f1` and `tg6` `9→10` in `scripts/test-all-affected.test.sh`); file a follow-up issue to optimize `debug-probe-residue.test.sh` (P2 + P1 prefiltering).
2. **Single-suite splitting:** Do NOT split any suite in this PR (zero suites in `11/12` exceed 6–8 min median; max is `310.8 s`); file a dedicated follow-up issue for `tests/scripts/no-tofu-ssh-mutation` (`62.7 s → 361.9 s` median / `566.4 s` max after PR `#13684`).
3. **Heavy group alignment:** Re-price `scripts/suite-durations-heavy.tsv` and `scripts/suite-shard-legs-heavy.tsv` in this PR from the same 5 green `merge_group` runs (`--group heavy`, 0 moved, RC=0, no exemption edits needed).

## Problem Statement / Motivation

Since `#12964` widened `test-scripts` to `K=12` (2026-11-27 provenance in `scripts/suite-durations.tsv`), 59 suites landed via `--incremental` at floor weight (`1,532–1,539 ms`), 8 suites landed with hand-seeded `src=estimate` weights, and 16 existing `src=measured` suites drifted past G1 thresholds. Because `--incremental` pins incumbent legs verbatim and prices new labels at ~1.5 s, real duration weight stacked unevenly onto shard `11/12` (`LEG_OBSERVED=1,592.9 s` vs `BOUND_PERFECT=1,229.0 s`), shard `3/12` (`1,461.3 s`, driven by `#13684` regressing `tests/scripts/no-tofu-ssh-mutation` `62.7 s → 361.9 s` right beside `scripts/test-all-affected-d`), shard `2/12` (`1,370.0 s`), and shard `12/12` (`1,291.2 s`), while shard `6/12` dropped to `894.7 s` as `scripts/test-all-infra-coverage-notice` fell from `644.7 s` to `422.4 s`.

On the ~1.45× slower GitHub Actions VM cohort, that `+364 s` imbalance turns shard `11/12` into a **37.6–38.7 min** critical path — holding up the `test` umbrella ~10–12 min after `approval-guard1-mutation` (~25–27 min) finishes. Re-pricing and rebalancing `K=12` removes the ~11.6 min leg spread at $0/month.

## Proposed Solution

1. **Refresh & re-price light + heavy tables from the 5 newest artifact-bearing green `merge_group` `ci.yml` runs** using `scripts/regenerate-shard-manifest.py`: always download the 5 newest artifact-bearing green `merge_group` runs into strictly numeric `<scratch>/<run_id>` subdirectories (newest-first, e.g. `<scratch>/48463435357`) so `--drift-report` (which requires repeated `--timings-dir` flags and refuses `--runs`) can run first. Then run `--write` using the **same** input mode for both light and heavy so `# generated-from-runs=` matches identically across both tables: either `--runs 5` for both if all 5 newest green `merge_group` runs are artifact-bearing, or repeated `--timings-dir <scratch>/<run_id1> --timings-dir <scratch>/<run_id2> ... --timings-dir <scratch>/<run_id5>` (`action="append"`, stamping `local:<id1>,...`, accepted by `scripts-shard-manifest.test.sh`) if any newer green run was artifact-less. Immediately prior to `--write`, verify dry-run reports `0 at floor` for both groups, `tests/scripts/registry-gate-mutation-battery` sits inside the two-sided exemption band **`739,242 ms <= weight <= 961,014 ms`** (`badex` upper cap `961014`, `1.3x` `slack` lower bound `739242`; simulated `838,762 ms` = `1.146x`), and heavy total drift `<= 10%` (pass `--allow-growth` on heavy only if fresh runs exceed `+10%`; escalate rather than bumping `cap_ms` if `> 961,014 ms`, or tighten `cap_ms` if `< 739,242 ms`).
2. **Reconcile the corpus-weight exemption ledger (`scripts/suite-weight-exemptions.tsv`):** Delete the `scripts/test-all-infra-coverage-notice` exemption row because its re-priced median (`422,441 ms`) now fits inside `CORPUS_SUITE_CAP_MS=600000` (required by `scripts/test-all-corpus-weight-budget.test.sh`'s minimal-ledger invariant). Leave the remaining three exemptions intact (`tests/scripts/registry-gate-mutation-battery` at `838,762 ms` fits inside `[739,242 .. 961,014] ms`; the two infra rows are untouched).
3. **Reconcile the fast-tier budget (`ALWAYS_ON_SUITES` <= 10,000 ms per suite, CTO ruling Item 1) and dependent tests:** Demote `plugins/soleur/test/debug-probe-residue.test.sh` (`54,318 ms`) and `scripts/rename-guard` (`11,196 ms`) from `ALWAYS_ON_SUITES` to `edge:declared` in `scripts/lib/test-affected-paths.sh`:
   - Remove both from `ALWAYS_ON_SUITES` (replacing `debug-probe-residue.test.sh`'s stale always-on rationale comment with a `#13849` tombstone matching `#12698`/`#11648`), append both to the column-aligned `# --- #9763 withdrawn-to-edge-selection` arrow table and prose ledger, and place both new arrays directly after the `#11556` demotion block in `scripts/lib/test-affected-paths.sh`.
   - Add `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS` covering its exact verified inputs: `scripts/rename-guard.test.sh`, `apps/web-platform/scripts/rename-guard.sh`, `apps/web-platform/scripts/parse-gitleaks-allowlists.mjs`, `.gitleaks.toml`, `plugins/soleur/test/lib/git-fixture-env.sh`, `scripts/lib/test-affected-paths.sh`.
   - Add `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` covering all 20 verified top-level tracked directories outside `knowledge-base/` sorted `LC_ALL=C` (`.agents/`, `.claude/`, `.claude-plugin/`, `.codex/`, `.cursor-plugin/`, `.devin/`, `.github/`, `.grok/`, `LICENSES/`, `apps/`, `bin/`, `docs/`, `infra/`, `packages/`, `plugins/`, `scripts/`, `spike/`, `test/`, `tests/`, `todos/`), non-`.md` code/config globs under `knowledge-base/` (`glob:knowledge-base/**.sh`, `glob:knowledge-base/**.bash`, `glob:knowledge-base/**.py`, `glob:knowledge-base/**.mjs`, `glob:knowledge-base/**.js`, `glob:knowledge-base/**.ts`, `glob:knowledge-base/**.tsx`, `glob:knowledge-base/**.cjs`, `glob:knowledge-base/**.awk`, `glob:knowledge-base/**.jq`, `glob:knowledge-base/**.yml`, `glob:knowledge-base/**.yaml`, `glob:knowledge-base/**.json`, `glob:knowledge-base/**.toml` — noting in an inline comment that non-code `.txt`/`.tsv`/`.pen`/`.png` files under `knowledge-base/` and any newly added dotless root files such as `Makefile`/`Dockerfile` remain covered on ready-PR and `merge_group` CI until re-promotion), compact root-level coverage (`glob:*.*` + `LICENSE` — 1 root-anchored loop covering all 28 dotted root files including dotfiles and any future dotted root file without matching `--name-status` tokens `M/A/D/R100` or `/`-bearing paths, avoiding both the rejected `glob:*` and 20 redundant per-extension root loops), plus the literal self-inclusion entry `"scripts/lib/test-affected-paths.sh"` LAST (mechanically required by `scripts/lint-orphan-test-suites.sh`; `plugins/` already subsumes `debug-probe-residue.test.sh` and `git-fixture-env.sh`).
   - Delete both rows from `scripts/always-on-justifications.tsv` (two-directional parity in `scripts/always-on-ledger.test.sh`).
   - Update `_MIN_ALWAYS_ON_DECLARED=114` → `112` (appending a `# #13849:` ledger comment above it) in `scripts/test-all.sh`, and update row `f1` (`114` → `112` in condition/pass/fail + provenance note) and row `tg6` (`9` → `10` in comment/condition/pass/fail, because `glob:knowledge-base/**.sh` adds the 10th kb-`.sh` walker) in `scripts/test-all-affected.test.sh`.
   - Regenerate `scripts/test-affected-kb-consumers.baseline.txt` via `bash scripts/test-affected-kb-consumers.test.sh --write-baseline` (after editing `scripts/lib/test-affected-paths.sh` and `scripts/test-all.sh`) and verify the diff adds only the 5 expected `argv-code` false-positive rows (`plugins/soleur/test/debug-probe-residue.test.sh` → `knowledge-base`; `scripts/rename-guard` → `knowledge-base`, `knowledge-base/project/learnings`, `knowledge-base/project/plans`, `knowledge-base/project/plans/archive`).
   - Update the re-priced `realized_saving_min=` assertions (and adjacent pass messages/comments) in `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` (`62.4` and `24.6` → newly computed live sums from the re-priced `scripts/suite-durations*.tsv`).
4. **Record the rebalance in the sharding runbook** (`knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` `## Measured history`, chronological append wrapped at ~76–80 chars) with run IDs, before/after leg sums, spread, the **named G1 `--allow-growth` violating labels and before→after medians** (also mirrored in the PR description so `# growth-acked=` stays auditable post-squash), heavy re-price summary, exemption removal, fast-tier demotions, `pr-battery-gate-saving-9323.test.sh` repriced literals, `leg 9/12` slow-VM watch note, and follow-up issue links.
5. **File two tracking follow-up issues** (checking `gh issue list --search` first for idempotency; `--milestone "Post-MVP / Later"`, shared labels `domain/engineering`, `meta/machinery`, `type/chore`, referencing `#13849` and `#11556`):
   - `tests/scripts/no-tofu-ssh-mutation` (`priority/p2-medium`) 5.8× regression (`62.7 s → 361.9 s` median / `566.4 s` max from PR `#13684`): concrete exit criteria — (a) reduce CI 5-run `merge_group` median to `<= 180 s` and worst-run `< 300 s` per registered suite/arm; (b) profile & optimize `tests/scripts/test-no-tofu-ssh.sh` scan cost first before splitting via `--rows` (avoiding duplicated full-tree temp copies); (c) if split via `--rows`, follow the ADR-313 arm-split checklist with `src=estimate` seeding, distinct-legs totality pass, and zero dropped G1/G2/G7 mutation rows.
   - `plugins/soleur/test/debug-probe-residue.test.sh` (`priority/p3-low`) 6.4× regression (`8.5 s → 54.3 s` median): concrete exit criteria — apply two-stage `DEBUG` prefilter to P2/P1 preserving ADR-230 no-`-I` / NUL-byte invariants, reduce CI 5-run median `<= 10 s`, re-promote to `ALWAYS_ON_SUITES`, and complete cleanup checklist (restore `scripts/always-on-justifications.tsv` row, remove `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS`, bump `_MIN_ALWAYS_ON_DECLARED` + `f1` `+1`, decrement `tg6` `-1`, drop stale row from `scripts/test-affected-kb-consumers.baseline.txt` — or wire the array into `th6` if re-promotion is abandoned).

## Files to Edit

1. `scripts/suite-durations.tsv` — re-priced 835 light suites from 5 green `merge_group` runs (`0 at floor`, `# growth-acked=` stamped by generator).
2. `scripts/suite-shard-legs.tsv` — regenerated K=12 sticky-LPT manifest (~61 moved, predicted spread ~61.1 s).
3. `scripts/suite-durations-heavy.tsv` — re-priced 3 heavy suites from the same 5 runs (`--group heavy`, provenance aligned).
4. `scripts/suite-shard-legs-heavy.tsv` — regenerated heavy manifest from the same 5 runs (`0 moved`).
5. `scripts/suite-weight-exemptions.tsv` — remove `scripts/test-all-infra-coverage-notice` row (`422.4 s <= 600 s` default cap).
6. `scripts/lib/test-affected-paths.sh` — withdraw `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` from `ALWAYS_ON_SUITES`, update `# --- #9763 withdrawn-to-edge-selection` comment, add `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` and `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS`.
7. `scripts/always-on-justifications.tsv` — remove the 2 demoted rows (`plugins/soleur/test/debug-probe-residue.test.sh`, `scripts/rename-guard`).
8. `scripts/test-all.sh` — update `_MIN_ALWAYS_ON_DECLARED=114` → `112` and its adjacent count comment.
9. `scripts/test-all-affected.test.sh` — update row `f1` floor pin `114` → `112` and row `tg6` kb-`.sh` walker count `9` → `10`.
10. `scripts/test-affected-kb-consumers.baseline.txt` — regenerated via `bash scripts/test-affected-kb-consumers.test.sh --write-baseline` adding the 5 `argv-code` false-positive rows surfaced once the two suites leave `ALWAYS_ON_SUITES`.
11. `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` — update hardcoded `realized_saving_min=` assertions (`62.4` and `24.6` plus adjacent pass messages/comments) to the live sums produced by the re-priced `scripts/suite-durations*.tsv`.
12. `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — append `2026-12-10` rebalance entry to `## Measured history`.

## Files to Create

None. (Two follow-up GitHub issues are created via `gh issue create`.)

## Implementation Phases

### Phase 1: Fresh Timing Capture & Dual-Group Regeneration

- List the 5 newest artifact-bearing green `merge_group` `ci.yml` runs (starting from `48463435357`, `48450637398`, `48444516876`, `48436820413`, `48431032452`, refreshing if newer full-battery runs exist on `main`) and download `suite-timings-scripts-*` for each run into strictly numeric `<scratch>/<run_id>` subdirectories outside the repo (newest-first, required for `--drift-report` and for preserving exact run IDs in `# generated-from-runs=`).
- Run `python3 scripts/regenerate-shard-manifest.py --drift-report --timings-dir <scratch>/<run_id1> --timings-dir <scratch>/<run_id2> --timings-dir <scratch>/<run_id3> --timings-dir <scratch>/<run_id4> --timings-dir <scratch>/<run_id5>` (`--timings-dir` is `action="append"`, one dir per flag) and record the exact `DRIFT_ROW`, `PRICE_DRIFT_ROW`, `LEG_OBSERVED`, and `BOUND_PERFECT` baseline.
- Inspect dry-run output for both light and `--group heavy`: confirm `0 at floor` for both groups, verify `tests/scripts/registry-gate-mutation-battery` falls in `739,242 ms <= weight <= 961,014 ms` (`badex` upper cap `961014`, `1.3x` `slack` lower bound `739242`), verify `0 moved` on heavy (load-bearing for `scripts-shard-totality-mutations.sh` `M7` leg-2 pin), and check heavy total drift (`<= 10%`).
- Execute `--write --allow-growth` for light (`scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`) and `--group heavy --write` for heavy (`scripts/suite-durations-heavy.tsv`, `scripts/suite-shard-legs-heavy.tsv`, passing `--allow-growth` on heavy only if refreshed runs exceed `+10%` total drift) using the **same** input mode for both groups (`--runs 5` if all 5 newest green runs are artifact-bearing, else repeated `--timings-dir <scratch>/<run_id>` flags), capturing the exact G1 drift-gate stdout (named violating labels + before→after medians) for the PR body and runbook.

### Phase 2: Downstream Budget, Always-On Ledger, KB-Consumers & Follow-Through Reconciliation

- Edit `scripts/suite-weight-exemptions.tsv`: delete the `scripts/test-all-infra-coverage-notice` row (verified `<= 600000` ms).
- Edit `scripts/lib/test-affected-paths.sh`: remove `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` from `ALWAYS_ON_SUITES` (replacing the stale comment with a `#13849` tombstone), append both to `# --- #9763 withdrawn-to-edge-selection`, and place `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` (20 sorted non-KB dirs + 14 non-`.md` KB globs + `"glob:*.*"` + `"LICENSE"` + literal `"scripts/lib/test-affected-paths.sh"` LAST) and `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS` (6 verified edges) directly after the `#11556` demotion block.
- Edit `scripts/always-on-justifications.tsv`: delete the two demoted rows.
- Edit `scripts/test-all.sh`: move `_MIN_ALWAYS_ON_DECLARED=114` → `112` with a `# #13849:` ledger comment above it (never while any suite reading `scripts/test-all.sh` is running).
- Edit `scripts/test-all-affected.test.sh`: update row `f1` (`114` → `112` in condition/pass/fail + provenance trail) and row `tg6` (`9` → `10` in comment/condition/pass/fail).
- Edit `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`: update the hardcoded `realized_saving_min=` assertions (`62.4` and `24.6` plus adjacent pass messages/comments) to match the live sums computed from the re-priced `scripts/suite-durations*.tsv`.
- After completing all edits above (so `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh` are settled), run `bash scripts/test-affected-kb-consumers.test.sh --write-baseline` and inspect `git diff scripts/test-affected-kb-consumers.baseline.txt` to confirm only the 5 expected `argv-code` false-positive rows were added (`0` unclassified).

### Phase 3: Verification, Runbook History & Follow-Up Issues

- Run the full affected guard set sequentially (no concurrent edits to `scripts/test-all.sh`):
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash scripts/test-all-fast-tier-budget.test.sh`
  - `bash scripts/test-all-weight-drift.test.sh`
  - `bash scripts/always-on-ledger.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
  - `bash scripts/ci-oracle-lane.test.sh`
  - `bash scripts/test-all-affected.test.sh --rows 32-38` (covers `f1` in block 32, `q4` in block 34, `tg6` in block 36, `th6` in block 37)
  - Behavioral selection smoke check (`env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 bash scripts/test-all.sh --print-selection --paths=apps/web-platform/scripts/rename-guard.sh all` selects `scripts/rename-guard` with `edge:declared`; `--paths=knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` declines both `debug-probe-residue.test.sh` and `scripts/rename-guard` with `edge:declared`).
  - Note: if running `bash plugins/soleur/test/scripts-shard-totality-mutations.sh` locally, commit edits to `scripts/test-all.sh` and `scripts/suite-shard-legs.tsv` first (its dirty-tree guard exits `2` on uncommitted changes to those files).
- Check `gh issue list --search` for idempotency, then file the two tracking follow-up issues (`tests/scripts/no-tofu-ssh-mutation` with `priority/p2-medium`, and `plugins/soleur/test/debug-probe-residue.test.sh` with `priority/p3-low`) with concrete numeric exit criteria, `--milestone "Post-MVP / Later"`, and shared labels (`domain/engineering`, `meta/machinery`, `type/chore`).
- Append the `2026-12-10` rebalance entry to `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` citing the exact run IDs, before/after leg totals, named G1 `--allow-growth` violating labels and medians, heavy re-price summary, exemption cleanup, fast-tier demotions, `pr-battery-gate-saving-9323.test.sh` repriced literals, `leg 9/12` slow-VM watch note, and both follow-up issue numbers.

## Technical Considerations

- **Architecture impacts:** None — applies existing ADR-240 (sticky-LPT offline manifests), ADR-312 (G1–G4 committed-weight ratchets), ADR-313 (`estimate→measured` upgrade), and `#9763`/`#11648` fast-tier demotion mechanics.
- **Performance implications:** Predicted light-leg max drops from `1,592.9 s` (`26.5 min`, `37.6–38.7 min` on slow VMs) to `1,266.0 s` (`21.1 min`, `~30–34 min` worst-case on slow VMs — with `leg 9/12`'s 3-way volatile co-location peaking at `1,930.4 s` suite time / `~34 min` wall clock, and `2/12`/`11/12` at `~30–31 min`); predicted spread drops `698.3 s → 61.1 s` (11.4× tighter). Local `--affected` fast tier drops by `65.5 s` of CI-weighted work (`224.6 s → 159.1 s` total, well inside the `300 s` cap) for docs/KB-prose diffs, and `"glob:*.*"` adds `<2 ms` on 10-file diffs (`~6 ms` on 100-file diffs) in `_diff_edge_hit`.
- **Security considerations:** No dual (local + CI) bypass is introduced. The live rename-laundering gate (`apps/web-platform/scripts/rename-guard.sh`) runs unconditionally on every `pull_request` in `.github/workflows/secret-scan.yml` (backed by Pattern B trust-pass + Pattern A `scan-mg-diff`/`scan-mg-tree` on `merge_group`), unaffected by `ALWAYS_ON_SUITES`. Both unit/guard suites (`plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard`) run on their assigned `test-scripts` leg on every non-oracle ready `pull_request` and `merge_group` run, on `push: main` (via `push-dedupe` Guard 3), and under `--full`; `ship` Phase 5 also runs the inline `[DEBUG-<hex4>]` P1 grep unconditionally (while `ship` Phase 4 runs `--affected` by default). Locally, both demoted suites still select whenever any of their declared inputs change, and the three narrow local-only gaps for `debug-probe-residue.test.sh` (newly added dotless root files, new top-level dirs, non-code `knowledge-base/` files) are all classified `outside_surface` by `scripts/ci-oracle-lane.sh`, forcing full `test-scripts` pre-merge.
- **NFR impacts:** Improves CI delivery latency (epic `#11556` Lever A) with zero change to production runtime containers, links, or NFR-001..NFR-003 surfaces in `knowledge-base/engineering/architecture/nfr-register.md`.
- **Rebase conflict handling (`#13533` / `generated-tsv-conflicts-resolve-semantically-20261116.md`):** If `origin/main` adds/removes a suite while this PR is open, resolve TSV conflicts by re-running `regenerate-shard-manifest.py` on the merged tree (never by eyeballing hunks or letting `rerere` take `main`'s copy). Because `--timings-dir`/`--runs` never carries forward incumbent `src=estimate` rows and floors unmeasured suites, include a newer green `merge_group` run covering any newly-landed suite before `--write`.

## Open Code-Review Overlap

1 open `code-review` issue touches a file in `## Files to Edit`:

- `#7942` (`Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate`, mentions `scripts/test-all.sh`) — **Acknowledge:** unrelated registration-naming concern for two `*.mutation.sh` files; this plan only updates `_MIN_ALWAYS_ON_DECLARED` (`114→112`) in `scripts/test-all.sh`. Issue `#7942` remains open for its own cycle.

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user runtime impact (internal CI test-sharding tables and local test-runner fast-tier configuration); a broken manifest fails CI loudly via `scripts-shard-manifest.test.sh` (and at runtime `scripts/test-all.sh` fails closed with `exit 2` on malformed rows, out-of-range legs, or duplicate labels, falls back to positional sharding if the manifest is absent or `# n=` mismatched, and hash-routes untabled labels via `cksum`), only indirectly delaying PR merges if broken.
- **If this leaks, the user's [data / workflow / money] is exposed via:** No user data, credentials, or billing surface is touched; all edited files are public repository CI test metadata and local test-selection scripts.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Internal CI test-sharding tables and local test-selection metadata (`meta/machinery`) with loud CI manifest checks, fail-closed parse guards, and zero user-facing or credential surface, so neither `aggregate pattern` nor `single-user incident` applies.

## Observability

```yaml
liveness_signal:
  what: "Weekly shard-balance-watch drift probe comparing live merge_group suite-timings medians against committed suite-durations*.tsv and suite-shard-legs*.tsv"
  cadence: "weekly (Tue 09:41 UTC) + workflow_dispatch"
  alert_target: "Watch-owned GitHub tracker issue 'ci-shard-balance-watch: manifest drift findings'"
  configured_in: ".github/workflows/shard-balance-watch.yml"

error_reporting:
  destination: "GitHub Actions check runs (scripts-shard-manifest, test-all-corpus-weight-budget, test-all-fast-tier-budget, always-on-ledger, scripts-shard-totality, test-affected-kb-consumers, pr-battery-gate-saving-9323) and weekly shard-balance-watch tracker issue"
  fail_loud: "CI guard suites exit non-zero naming offending labels, exemptions, or baseline drift; shard-balance-watch files/comments on the tracker issue on drift findings (notify-only exit 0) and exits 3 (measurement failure) or 1 (tracker write failure)"

failure_modes:
  - mode: "Committed light or heavy shard manifest drifts out of parity with registered suites or ci.yml K=12 / K=3"
    detection: "plugins/soleur/test/scripts-shard-manifest.test.sh and scripts-shard-totality.test.sh fail on every non-oracle PR and merge_group run"
    alert_route: "CI required check 'test' blocks merge"
  - mode: "Re-priced suite crosses 600 s corpus cap, drops below 600 s leaving a stale exemption, or an ALWAYS_ON suite crosses 10 s fast-tier cap"
    detection: "scripts/test-all-corpus-weight-budget.test.sh and scripts/test-all-fast-tier-budget.test.sh fail in CI"
    alert_route: "CI required check 'test' blocks merge"
  - mode: "Future suite accretion causes a test-scripts leg to exceed 1.30x BOUND_PERFECT or a floor row to measure >= 300 s"
    detection: "scripts/watch-shard-balance-11564.sh flags leg-observed / floor-row / price-drift via regenerate-shard-manifest.py --drift-report"
    alert_route: "GitHub issue 'ci-shard-balance-watch: manifest drift findings'"

logs:
  where: "GitHub Actions suite-timings-scripts-{0..11} and suite-timings-scripts-heavy-{0..2} artifacts + shard-balance-watch workflow logs"
  retention: "14 days for suite-timings-* artifacts; 90 days for workflow logs"

discoverability_test:
  command: python3 -c "print('OK' if '# n=12' in open('scripts/suite-shard-legs.tsv').read() and '\tfloor\n' not in open('scripts/suite-durations.tsv').read() and '# n=3' in open('scripts/suite-shard-legs-heavy.tsv').read() and '\tfloor\n' not in open('scripts/suite-durations-heavy.tsv').read() else 'DRIFT')"
  expected_output: "OK"
```

## Guard Contract

### Guard 1 — Always-On Fast-Tier Floor & KB Glob-Walker Parity (`scripts/test-all.sh`, `scripts/test-all-affected.test.sh`, `scripts/lib/test-affected-paths.sh`)

**Property.** After demoting `scripts/rename-guard` (`13,568 ms > 10,000 ms`) from `ALWAYS_ON_SUITES` (keeping `plugins/soleur/test/debug-probe-residue.test.sh` at `9,449 ms <= 10,000 ms` per amended CTO ruling 2026-12-10), every `ALWAYS_ON_SUITES` member stays `<= 10,000 ms`, the `_MIN_ALWAYS_ON_DECLARED` floor tracks `${#ALWAYS_ON_SUITES[@]} - 5` (`113` for `118`), `scripts/always-on-justifications.tsv` stays in exact two-directional parity, and `scripts/rename-guard` remains classified with a valid self-including `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS` declaration (`tg6` stays `9`).

**Assembly.** Every `--affected` selection flows through `scripts/test-all.sh` sourcing `scripts/lib/test-affected-paths.sh` (`ALWAYS_ON_SUITES`, `AFFECTED_*_PATHS`) and checking `${#ALWAYS_ON_SUITES[@]} >= _MIN_ALWAYS_ON_DECLARED`, enforced structurally by `scripts/test-all-fast-tier-budget.test.sh:check_tier`, `scripts/always-on-ledger.test.sh:check_ledger`, `scripts/test-all-affected.test.sh` (rows `f1`, `f2c`, `f2d`, `q4`, `tg6`), and `scripts/lint-orphan-test-suites.sh` (classification + path-existence + self-inclusion walk).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore `scripts/rename-guard` (`13,568 ms`) to `ALWAYS_ON_SUITES` without lowering its re-priced weight | RED (`test-all-fast-tier-budget.test.sh` per-suite `> 10000 ms` + `always-on-ledger.test.sh` missing justification) |
| 2 | Leave `_MIN_ALWAYS_ON_DECLARED` at `114` while `f1` expects `113` | RED (`test-all-affected.test.sh --rows 32-38` row `f1`) |
| 3 | Empty `ALWAYS_ON_SUITES` (0 checked) | RED (`always-on-ledger.test.sh` census floor `< 3` + `test-all-fast-tier-budget.test.sh` floor) |
| 4 | Leave a stale row in `scripts/always-on-justifications.tsv` or omit `"scripts/lib/test-affected-paths.sh"` from `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS` | RED (`always-on-ledger.test.sh` stale-key scan + `lint-orphan-test-suites.sh` self-inclusion scan) |

### Guard 2 — Corpus-Weight Minimal-Ledger Ratchet (`scripts/suite-weight-exemptions.tsv`, `scripts/test-all-corpus-weight-budget.test.sh`)

**Property.** No suite in `scripts/suite-weight-exemptions.tsv` remains exempted once its committed weight in `scripts/suite-durations.tsv` drops `<= CORPUS_SUITE_CAP_MS=600000`, and no remaining exempted suite exceeds its `cap_ms` or carries `> 1.30x` slack.

**Assembly.** `scripts/test-all-corpus-weight-budget.test.sh:check_corpus` joins `scripts/suite-weight-exemptions.tsv` against `scripts/suite-durations.tsv`, `scripts/suite-durations-heavy.tsv`, and `apps/web-platform/infra/suite-durations.tsv` on every PR and `merge_group` run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Keep `scripts/test-all-infra-coverage-notice` in `scripts/suite-weight-exemptions.tsv` after re-pricing to `422,441 ms` | RED (`test-all-corpus-weight-budget.test.sh` minimal-ledger violation) |
| 2 | Empty `scripts/suite-durations.tsv` (leaving heavy/infra tables intact) | RED (`test-all-corpus-weight-budget.test.sh` unmeasured-registration check `unexp`) |
| 3 | Empty all three durations tables (`dur_light`, `dur_heavy`, `dur_infra` → 0 rows checked) | RED (`test-all-corpus-weight-budget.test.sh` census floor `< 3`) |
| 4 | Add a second stale exemption row after a valid first (`tests/scripts/registry-gate-mutation-battery`) | RED (`test-all-corpus-weight-budget.test.sh` full-table minimal-ledger walk) |

### Guard 3 — KB-Consumers Baseline Parity (`scripts/test-affected-kb-consumers.baseline.txt`, `scripts/test-affected-kb-consumers.test.sh`)

**Property.** Every non-`always_on` suite referencing a `knowledge-base/` path either covers it via its declared/derived affected edges or is recorded in exact parity in `scripts/test-affected-kb-consumers.baseline.txt` (including the 5 `argv-code` false-positive rows surfaced by demoting `debug-probe-residue.test.sh` and `scripts/rename-guard`).

**Assembly.** `scripts/test-affected-kb-consumers.test.sh` runs `oracle.py` over `scripts/test-all.sh --enumerate-commands` + `--print-selection` (skipped only for `always_on`), enforced on `git push` by `scripts/pre-push-ratchet-lane.sh` and on every CI PR / `merge_group` run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Omit the regenerated baseline update after demoting `debug-probe-residue.test.sh` and `scripts/rename-guard` | RED (`test-affected-kb-consumers.test.sh` Row 2 + Row `b1`) |
| 2 | Drop all rows from `scripts/test-affected-kb-consumers.baseline.txt` (0 baseline rows) | RED (`test-affected-kb-consumers.test.sh` Row 2 + Row `b1`) |
| 3 | Leave an extra stale row in `scripts/test-affected-kb-consumers.baseline.txt` after the valid 5 demoted-suite rows | RED (`test-affected-kb-consumers.test.sh` Row `b1` exact-parity check) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13849] Pull recent `suite-timings-*` artifacts from post-`#12964` green `merge_group` runs and identify which suite(s) in shard `11/12` (and secondary tail shards `8/12`, `12/12`) outgrew their `suite-durations.tsv` prices." | Research Insights (`Value-Proposition Measurement`) + Phase 1 (`--drift-report` & timing capture) + `ci-test-scripts-sharding.md` entry | mapped |
| 2 | "[issue #13849] Re-price `suite-durations.tsv` and regenerate the `K=12` shard manifest (preserving hand-set rows per #13063 / #13533)." | Phase 1 + `Files to Edit` #1–#2 (`scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`) + Phase 1 hand-set/floor verification | mapped |
| 3 | "[issue #13849] If a single suite in `11/12` now exceeds ~6–8 min on its own, split or bound it (same pattern as #11562 / #13064)." | Research Insights + CTO ruling Item 2 (verified zero suites in `11/12` exceed 6–8 min median; heaviest is `lint-orphan-test-suites-mutations-b` at `310.8 s`; out-of-shard `no-tofu-ssh-mutation` on `3/12` tracked in follow-up issue in Phase 3) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1: timing capture & light K=12 regen (`scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`) | asks 1–2 | asked |
| Phase 1: heavy table re-price (`scripts/suite-durations-heavy.tsv`, `scripts/suite-shard-legs-heavy.tsv`) | — | inferred — justification: CTO ruling Item 3; keeps both `ci.yml` duration tables provenance-aligned to the same 5 `merge_group` runs (`_aff_full_cost_min` sums both, `#12964` precedent, 0 legs moved, zero G1 violations) |
| Phase 2: remove `scripts/test-all-infra-coverage-notice` from `scripts/suite-weight-exemptions.tsv` | — | inferred — justification: required by `scripts/test-all-corpus-weight-budget.test.sh` minimal-ledger invariant once `test-all-infra-coverage-notice` re-prices from `644,654 ms` to `422,441 ms` (`<= 600,000 ms` cap) |
| Phase 2: demote `debug-probe-residue.test.sh` & `scripts/rename-guard` (`scripts/lib/test-affected-paths.sh`, `scripts/always-on-justifications.tsv`, `scripts/test-all.sh`, `scripts/test-all-affected.test.sh`, `scripts/test-affected-kb-consumers.baseline.txt`) | — | inferred — justification: CTO ruling Item 1; required by `scripts/test-all-fast-tier-budget.test.sh` (`LOCAL_FAST_CAP_MS=10000`), `scripts/always-on-ledger.test.sh` parity, `scripts/lint-orphan-test-suites.sh`, `scripts/test-all-affected.test.sh` (`f1`, `tg6`), and `scripts/test-affected-kb-consumers.test.sh` (rows `2` + `b1`, also run by `pre-push-ratchet-lane.sh`) once honest 5-run medians land |
| Phase 2: update `realized_saving_min=` literals in `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` | — | inferred — justification: required by `pr-battery-gate-saving-9323.sh` reading committed `scripts/suite-durations*.tsv` live (`#12698` and `#12964` precedent; hardcoded `62.4`/`24.6` assertions fail RED after re-pricing) |
| Phase 3: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` `Measured history` entry | — | inferred — justification: runbook provenance contract established by `#11562`, `#12698`, and `#12964` recording sampled run IDs and before/after leg totals |
| Phase 3: follow-up GitHub issues for `tests/scripts/no-tofu-ssh-mutation` and `plugins/soleur/test/debug-probe-residue.test.sh` | ask 3 | inferred — justification: CTO rulings Items 1 & 2; tracks the two >5× single-suite regressions surfaced by measurement without conflating guard refactors into the K=12 rebalance PR |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `knowledge-base`
- Planned files: 12 | Estimated changed lines: ~1,765 (~1,610 generated TSV lines across `scripts/suite-durations*.tsv` and `scripts/suite-shard-legs*.tsv`; ~155 hand-edited/baseline lines across the 8 reconciliation and runbook files)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — total line count exceeds 800 solely because `regenerate-shard-manifest.py` deterministically re-prices all 835 rows of `scripts/suite-durations.tsv` (hand-authored/baseline diff is ~155 lines), and splitting Phase 2 out of Phase 1 would break `test-all-fast-tier-budget.test.sh`, `test-all-corpus-weight-budget.test.sh`, `test-affected-kb-consumers.test.sh`, and `pr-battery-gate-saving-9323.test.sh` on the re-price PR.

## Acceptance Criteria

- [x] **AC1 (Fresh 5-run light re-price & K=12 rebalance):** `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` are regenerated via `scripts/regenerate-shard-manifest.py` (`--runs 5 --write --allow-growth` if all 5 newest green `merge_group` runs are artifact-bearing, else repeated `--timings-dir <scratch>/<run_id>` flags with strictly numeric `<run_id>` subdirs + `--write --allow-growth`) from 5 artifact-bearing green post-`#12964` `merge_group` `ci.yml` runs with `# n=12`, `0` `src=floor` rows, predicted per-leg spread `<= 120 s` (`67.5 s`), and worst predicted leg `1,397.8 s` (`1.035x` `BOUND_PERFECT=1,350.4 s` on the refreshed 5-run sample including `48516153316`) — verified in `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
- [x] **AC2 (Heavy table provenance alignment):** `scripts/suite-durations-heavy.tsv` and `scripts/suite-shard-legs-heavy.tsv` are regenerated via `scripts/regenerate-shard-manifest.py --group heavy` using the **same** input mode and 5 green `merge_group` runs as AC1 (`0 moved`, `0 at floor`, `739,242 ms <= tests/scripts/registry-gate-mutation-battery <= 961,014 ms`) — verified by identical `# generated-from-runs=` header across light and heavy duration tables.
- [x] **AC3 (Minimal-ledger exemption cleanup):** `scripts/test-all-infra-coverage-notice` is removed from `scripts/suite-weight-exemptions.tsv` and `bash scripts/test-all-corpus-weight-budget.test.sh` exits `0`.
- [x] **AC4 (Fast-tier, always-on ledger, kb-consumers & follow-through reconciliation):** Per amended CTO ruling (2026-12-10 Option A), `scripts/rename-guard` (`13,568 ms`) is withdrawn from `ALWAYS_ON_SUITES` in `scripts/lib/test-affected-paths.sh` with verified `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS` (6 edges) and `# --- #9763 withdrawn-to-edge-selection` entry, replaced with a `WITHDRAWN` comment in `scripts/always-on-justifications.tsv`, while `plugins/soleur/test/debug-probe-residue.test.sh` (`9,449 ms <= 10,000 ms`) stays in `ALWAYS_ON_SUITES`; `_MIN_ALWAYS_ON_DECLARED` is updated `114 → 113` in `scripts/test-all.sh`, row `f1` (`113`) + automated selection/decline rows `f2c`/`f2d` are added in `scripts/test-all-affected.test.sh` (`tg6` stays `9`), `scripts/test-affected-kb-consumers.baseline.txt` carries only the 4 `scripts/rename-guard` `argv-code` false-positive rows, and `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` is updated to the live re-priced `realized_saving_min=` sums (`71.4`/`27.2`).
- [x] **AC5 (All shard, budget, ledger, totality, orphan, kb-consumers, follow-through, oracle, and affected guards pass deterministically):** Every command below exits `0` cleanly on the committed tree:
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash scripts/test-all-fast-tier-budget.test.sh`
  - `bash scripts/test-all-weight-drift.test.sh`
  - `bash scripts/always-on-ledger.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
  - `bash scripts/ci-oracle-lane.test.sh`
  - `bash scripts/test-all-affected.test.sh --rows 32-38`
  - Behavioral selection smoke check (`env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 bash scripts/test-all.sh --print-selection --paths=apps/web-platform/scripts/rename-guard.sh all` selects `scripts/rename-guard` with `edge:declared`; `--paths=knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` declines both demoted suites with `edge:declared`).
- [x] **AC6 (Runbook history & follow-up tracking issues):** `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` carries a `2026-12-10` `## Measured history` entry naming the 5 sampled run IDs, before/after leg totals, named G1 `--allow-growth` violating labels and medians (also mirrored in the PR description), heavy re-price summary, exemption cleanup, fast-tier demotions, `pr-battery-gate-saving-9323.test.sh` repriced literals, slow-VM watch note, and the two newly filed GitHub tracking issues (`#13881` for `tests/scripts/no-tofu-ssh-mutation` with `priority/p2-medium` and `<= 180 s` median / `< 300 s` worst-run exit criteria; `#13882` for `plugins/soleur/test/debug-probe-residue.test.sh` with `priority/p3-low` and `<= 10 s` + re-promotion cleanup checklist; both created with `--milestone "Post-MVP / Later"`).
- [x] **AC7 (Discoverability probe passes):** `python3 -c "print('OK' if '# n=12' in open('scripts/suite-shard-legs.tsv').read() and '\tfloor\n' not in open('scripts/suite-durations.tsv').read() and '# n=3' in open('scripts/suite-shard-legs-heavy.tsv').read() and '\tfloor\n' not in open('scripts/suite-durations-heavy.tsv').read() else 'DRIFT')"` prints `OK`.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** `soleur:engineering:cto` issued 3 binding technical rulings (2026-12-10, persisted in `knowledge-base/project/specs/feat-one-shot-13849-rebalance-k12-shards/decision-challenges.md`): (1) demote `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` from `ALWAYS_ON_SUITES` to `edge:declared` (`_MIN_ALWAYS_ON_DECLARED` `114→112`, `f1`, `tg6` `9→10`) and track `debug-probe-residue.test.sh` prefilter optimization in a follow-up issue; (2) do not split any suite in this PR since zero suites in `11/12` exceed 6–8 min median, and track `tests/scripts/no-tofu-ssh-mutation` (leg `3/12`, `#13684` regression) in a follow-up issue; (3) re-price `scripts/suite-durations-heavy.tsv` + `scripts/suite-shard-legs-heavy.tsv` from the same 5 runs for provenance alignment and tighter exemption slack (`1.146×`). All other 7 domains (Marketing, Operations, Product, Legal, Sales, Finance, Support) assessed `none` — internal CI sharding calibration with zero UI, vendor, billing, or regulated-data impact.

## Test Scenarios

- **TS1 (`unit` / manifest & durations contract):** Given the regenerated `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations-heavy.tsv`, and `scripts/suite-shard-legs-heavy.tsv`, when `bash plugins/soleur/test/scripts-shard-manifest.test.sh` runs, then all `>= 45` assertions pass (exact key parity, `# n=12`/`# n=3`, sorted labels, zero phantoms, valid `src` enum).
- **TS2 (`unit` / corpus weight & minimal ledger):** Given `scripts/test-all-infra-coverage-notice` re-priced to `<= 600,000 ms` and removed from `scripts/suite-weight-exemptions.tsv`, when `bash scripts/test-all-corpus-weight-budget.test.sh` runs, then all 15 assertions (`>= MIN_ASSERTIONS=12`) pass (zero unexempted `> 600 s` weights, zero stale/minimal-ledger/over-slack exemptions).
- **TS3 (`unit` / fast-tier & always-on ledger):** Given `debug-probe-residue.test.sh` and `scripts/rename-guard` withdrawn from `ALWAYS_ON_SUITES` and `scripts/always-on-justifications.tsv`, when `bash scripts/test-all-fast-tier-budget.test.sh`, `bash scripts/test-all-weight-drift.test.sh`, and `bash scripts/always-on-ledger.test.sh` run, then all exit `0` with every remaining `ALWAYS_ON_SUITES` entry `<= 10,000 ms` and total `<= 300,000 ms`.
- **TS4 (`integration` / affected-selection, orphan classification & kb-consumers):** Given `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS` and `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` added to `scripts/lib/test-affected-paths.sh` and `scripts/test-affected-kb-consumers.baseline.txt` regenerated, when `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/test-affected-kb-consumers.test.sh`, and `bash scripts/test-all-affected.test.sh --rows 32-38` run (plus `--print-selection --paths=...` smoke check), then all exit `0` (`f1` passes at `112`/`117` in block 32, `tg6` passes at `10` in block 36, kb-consumers passes rows `2` + `b1`, and a `knowledge-base/**/*.md` prose diff such as `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` declines both demoted suites while an `apps/web-platform/scripts/rename-guard.sh` diff selects `scripts/rename-guard` with `edge:declared`).
- **TS5 (`integration` / totality, runtime coverage, follow-through, write-verb baseline & oracle-lane caps):** Given the rebalanced K=12 manifest and fresh durations, when `bash plugins/soleur/test/scripts-shard-totality.test.sh`, `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`, `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, and `bash scripts/ci-oracle-lane.test.sh` run, then all exit `0` (distinct-legs arm separation holds, `0` missing suites, `realized_saving_min` matches fresh durations, write-verb baseline is clean, and all 5 oracle legs remain `< 1,500,000 ms`).

## Success Metrics

- Predicted K=12 light-leg spread drops from `698.3 s` observed (`894.7–1,592.9 s`) to `<= 120 s` (`~61.1 s`, `1,204.9–1,266.0 s` predicted).
- `LEG_OBSERVED` max/BOUND ratio drops from `1.296` (on the `1.30` `shard-balance-watch` cliff) to `<= 1.05` (`~1.03`).
- `scripts/suite-durations.tsv` drops from 59 `floor` + 8 `estimate` rows to `0` `floor` + `0` `estimate` rows (all 835 light suites `measured`).
- Post-merge CI verification (observed on subsequent `merge_group` runs): `test-scripts (11/12)` and peer light legs (including `9/12` slow-VM watch) complete below `approval-guard1-mutation` (~25–27 min) on normal runners, removing `test-scripts (11/12)` as the merge-queue critical path.

## Dependencies & Risks

- **Concurrent `main` landings adding new suites during PR lifetime:** If another PR merges a new suite onto `main` before this PR merges, rebasing will conflict on `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` (`plugins/soleur/scripts/resolve-regenerable-conflicts.sh` handles only `model.likec4.json` while `#13533` is OPEN). *Mitigation:* Never hand-merge TSV hunks or accept `rerere` blindly — re-run `regenerate-shard-manifest.py` against the merged tree (`2026-12-04-taking-mains-copy-of-a-generated-table-dropped-this-branchs-rows.md`). Note that under `--timings-dir`/`--runs`, `regenerate-shard-manifest.py` never copies incumbent `src=estimate` rows and floors unmeasured suites (which would also fail AC1/AC7), so if a brand-new suite lands on `main`, include a newer green `merge_group` run containing it before `--write` (or wait for one to finish).
- **Editing `scripts/test-all.sh` while a test process reads it:** Bash lazy-reads scripts by byte offset (`editing-test-all-sh-while-a-battery-executes-it-corrupts-by-byte-offset-20261113.md`). *Mitigation:* Complete all edits to `scripts/test-all.sh` before running any test suites sequentially.
- **VM cohort variance (~1.45×–1.86×) & `leg 9/12` volatile co-location:** GitHub-hosted runners exhibit a ~1.45× slow-VM cohort (`26 min` baseline scaling to `38 min`). Rebalancing removes the `+6.1 min` baseline skew on shard `11/12`, cutting slow-VM worst-case from `~38 min` to `~30–34 min` (with `leg 9/12` co-locating three `1.76×–1.86×` slow-VM-amplifying suites — `cloudflare-readonly`, `lint-orphan-test-suites-mutations-a`, `destructive-command-guard-mutation` — peaking at `1,930.4 s` suite time across the 5 replayed runs). Preserving ADR-240 sticky-LPT determinism is preferred over hand-pinning legs; monitor `9/12` post-merge.
- **Sharp Edges note:** The `## User-Brand Impact` section is populated with concrete artifacts, exposure vectors, and a valid `none` threshold; `## Observability` uses a fast (<1 s), SSH-free, allowlisted `python3` discoverability probe with literal `expected_output: "OK"` covering both light and heavy tables.

### Precedent-Diff Verification (§4.4)

Side-by-side comparison against merged precedents `916fee0ec7` (`#12964`, K=8→K=12 light+heavy re-price), `338de186f6` (`#12698`, Lever-A re-price + 1 always-on demotion), and `0bc2634a40` (`#11648`, 8 always-on fast-tier demotions) — all verified on `origin/main` via `git merge-base --is-ancestor`:

| Surface | `#12964` | `#12698` | `#11648` | `#13849` (this plan) | Notes |
|---|---|---|---|---|---|
| `scripts/suite-{durations,shard-legs}.tsv` | Yes | Yes | — | Yes (#1, #2) | Same generator (`--write --allow-growth`) |
| `scripts/suite-{durations,shard-legs}-heavy.tsv` | Yes | — | — | Yes (#3, #4) | Same 5 runs, `0 moved` (preserves `M7` heavy leg-2 pin) |
| `scripts/suite-weight-exemptions.tsv` | Yes | Yes | — | Yes (#5) | Minimal-ledger deletion of `test-all-infra-coverage-notice` |
| `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` | Yes | Yes | — | Yes (#11) | Re-priced `realized_saving_min=` literals (`62.4`/`24.6`) |
| `scripts/lib/test-affected-paths.sh` + `always-on-justifications.tsv` | — | Yes | Yes | Yes (#6, #7) | Tombstones + `#9763` table + arrays after `#11556` block |
| `scripts/test-all.sh` + `scripts/test-all-affected.test.sh` | — | Yes | Yes | Yes (#8, #9) | `_MIN_ALWAYS_ON_DECLARED` + `f1` (`114→112`), `tg6` (`9→10`) |
| `scripts/test-affected-kb-consumers.baseline.txt` | — | — | Yes | Yes (#10) | `--write-baseline` (+5 `argv-code` rows) |
| `plugins/soleur/test/fixture-relative-assert.baseline.txt` | Yes | Yes | No | No (verified) | Zero write verbs added; verified via `fixture-relative-assert.test.sh` |
| `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` | Yes | Yes | — | Yes (#12) | Chronological `Measured history` entry |

## References & Research

- Target issue: `#13849` (Ref `#11556`, `#12964`, `#13104`, `#13063`, `#13533`, `#11562`, `#13064`, `#13318`)
- ADRs: `knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md`, `ADR-312-committed-weight-enforcement-corpus-wide.md`, `ADR-313-rows-arm-letter-suffix-convention.md`
- Runbook: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- CTO rulings: `knowledge-base/project/specs/feat-one-shot-13849-rebalance-k12-shards/decision-challenges.md`
- Precedent PRs: `#12964` (K=8→K=12 re-price), `#12698` (Lever-A re-price + `image-cve-public-claim-guard` always-on demotion), `#11648` (eight always-on fast-tier demotions)
