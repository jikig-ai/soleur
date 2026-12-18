---
title: "Tasks: make luks-monitor-install.test.sh fast (D + C) and ratchet _SUITE_BOUNDS shrink-only"
plan: knowledge-base/project/plans/2026-12-17-fix-luks-monitor-install-suite-bound-plan.md
branch: feat-one-shot-13796-luks-monitor-suite-bound
issues: [13349, 13796, 14339]
pr: 14338
lane: cross-domain
---

# Tasks — luks-monitor-install.test.sh speed and the `_SUITE_BOUNDS` ratchet (#13349, #13796, #14339)

**Policy.** Operator policy, 2026-12-17:
- **P1.** Never raise a timeout or bound to fix a slow test.
- **P2.** Drive total test plus merge-queue time toward under 5 minutes (#14345).

**Ruling.** CTO agent, 2026-12-17: D + C. The earlier 720 s rulings are superseded and kept as history in `decision-challenges.md`. Do NOT touch `_SUITE_BOUNDS` values or the 360 s default. Do NOT edit `plugins/soleur/agents/engineering/cto.md`, which the coordinator edits on the main thread.

## Phase 1 — D: exact-output checker speedups

- [x] 1.1 In the checker heredoc of `apps/web-platform/infra/luks-monitor-install.test.sh`, apply the four edits:
  - a `strip()` fast path for lines with no `#` and no `//`;
  - `balanced()` via `re.finditer('[{}]')`, with the same unbalanced-tail result;
  - `yaml` `CSafeLoader` with a `SafeLoader` fallback, plus a loader log line;
  - the G1 scan skips files whose lines contain no `luks-monitor`.

  Leave the `g4_script` extraction, `FORENSIC_PRINT_SHA256` and every `check(...)` untouched.
- [x] 1.2 **Equivalence (AC3).** Done: 77/77 verdict+name columns identical; 76/77 TSVs byte-identical after path normalization, the one detail-cell difference (G4-25) is `cat: /proc/<pid>/cmdline` exit-race stderr in the old run. Diff the old checker (from the merge-base) against the new one over the default configuration and all 76 mutated configurations, normalizing `/tmp/tmp.*` paths. Use a scratch-only harness; commit nothing from it. Expect 77 identical pairs.

## Phase 2 — C: split the rows by group

- [x] 2.1 **Selection.** The outer run accepts no argument (G1+G2) or `--rows=g34` (G3+G4); anything else exits 2. The selection comes from the argument only, never from an env var. Inner runs (`LMI_MUTANT=1`, no argument) are unchanged.
- [x] 2.2 **Gating and partition.**
  - `mutate()`/`extra()` gate on `sel_ok <label>`.
  - Partition verdicts: `mut_rows` equals the selection literal (32 or 44); every `EXPECT_FAIL` key is in exactly one selection; 32 + 44 == 76.
  - The per-selection `MIN_ASSERTIONS` literal stays on the line directly above its `if`, in a form `scripts/guard-vacuity-floor.test.sh` recognises.
- [x] 2.3 Create `apps/web-platform/infra/luks-monitor-install-g34.test.sh`: a thin `exec bash "$DIR/luks-monitor-install.test.sh" --rows=g34` wrapper with a header comment (P1/P2; issue refs; "no assertions here").
- [x] 2.4 **Hand-edit the shard tables.**
  - `suite-durations.tsv`: re-weight the main row to its measured median and add a g34 row, both marked `estimate`.
  - `suite-shard-legs.tsv`: add the g34 row on leg `3`.
  - No `regenerate-shard-manifest.py --write`.
- [x] 2.5 **Run each half directly.** Done 2026-12-17, local host at load 8-11: G1+G2 46/43/46/42/40 s (median 43), G3+G4 64/53/59/68/52 s (median 59), all rc 0; combined grade lines equal the old run's 76; `--rows=g99` and two arguments exit 2. First CI sample (dispatch 50126337883): G1+G2 70 s on leg 2, G3+G4 28 s on leg 3. Both exit 0, with 32 and 44 rows. Their combined grade lines equal the old run's 76. `--rows=g99` exits 2. Record 5 timed runs of each half.

## Phase 3 — Make P1 mechanical

- [x] 3.1 Create `apps/web-platform/infra/suite-bounds-baseline.tsv`:
  - a `# shrink-only — operator policy P1 (2026-12-17)` header;
  - `# default=360`;
  - 20 `path<TAB>secs` rows, sorted with `LC_ALL=C`.
- [x] 3.2 Create `apps/web-platform/infra/suite-bounds-ratchet.test.sh` (Guard 1):
  - a static parse that fails closed;
  - structural checks: one block, no `+=` or indexed assignment, one default line, one export, no `.github/` env override;
  - a P1-naming failure on an added or grown entry or a raised default;
  - a tightness check for a looser baseline;
  - self-tests over synthesized fixtures for Guard 1 rows 1-7;
  - a floor.
- [x] 3.3 Rewrite the H4 comment and the map header in `run-registered-suites.sh`, comment-only, with the text from the plan's Proposed Solution §4.
- [x] 3.4 Add the "Slow or timing-out tests" section to `plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md`, with a cross-reference from the contention paragraph. Add a one-line pointer to `plugins/soleur/skills/plan/references/plan-sharp-edges.md`. Do not touch AGENTS.md or AGENTS.rules.md.

## Phase 4 — Verify locally (targeted only)

- [x] 4.1 Run each of these:
  - `bash apps/web-platform/infra/suite-bounds-ratchet.test.sh`
  - `bash apps/web-platform/infra/run-registered-suites.sh --list | grep -c luks-monitor-install` (prints `2`)
  - `bash .github/scripts/test/test-infra-suite-registration.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `bash apps/web-platform/infra/web-host-provisioner-parity.test.sh`
- [x] 4.2 **AC1:** no `_SUITE_BOUNDS` element line changed, and the default is still 360. **AC4:** the diff of the suite file greps `FORENSIC_PRINT_SHA256` zero times.
- [x] 4.3 Check the merge-base diff under `apps/`. It may list only the suite, the wrapper, the two TSVs, the runner, the ratchet test and the baseline.
- [x] 4.4 Do NOT run `scripts/test-all.sh` or a full `run-registered-suites.sh` locally.
- [x] 4.5 Done inline instead of filed: ADR-133 addendum 2026-12-17. (Was: File the ADR-133 follow-up: its "owned by `_SUITE_BOUNDS`" wording is now superseded by P1.

## Phase 5 — CI and ship

- [x] 5.1 Push. Dispatch Infra Validation at least 4 more times (`gh workflow run infra-validation.yml --ref feat-one-shot-13796-luks-monitor-suite-bound`). Done: dispatched 50126337883, 50127833913, 50142367858, 50145636921; PR run 50127683177.
- [x] 5.2 **AC8.** Across at least 5 observations: every g34-half observation at or under 120 s; none at or above 180 s; no rc=124; each half `PASS`. Read attempt-1 logs for any re-run. Done: G1+G2 (leg 2) 70/52/87/63/51 s; G3+G4 (leg 3) 28/30/30/40/30 s; all PASS, max 87 s, no rc=124. suite-bounds-ratchet 1 s. TSV weights re-set to CI medians (67000/30000, still `estimate`).
- [ ] 5.3 **AC9, the PR body:**
  - **First line:** merging fires `web-platform-release.yml` (identical image) and `apply-web-platform-infra.yml` (expected `No changes`).
  - **Issue refs:** `Closes #13349`, `Closes #13796` and `Closes #14339` on their own lines.
  - **Rulings:** P1/P2 and the CTO D + C ruling, with the superseded rulings as history.
  - **Links:** #13062, #14340, #14345.
  - **ci-deploy caveat:** leg 2/4 can still need a re-run for ci-deploy until #13062 is split.
- [ ] 5.4 **AC10, after merge:** the apply run for the merge SHA plans `No changes` and succeeds; any planned change is unrelated drift to attribute, not to re-apply on this PR's behalf. The release run succeeds or cleanly skips.
- [ ] 5.5 **AC11:** enroll the soak in the follow-through system. Over at least 20 runs, counted from attempt-1 logs, each half has p90 below 180 s and no rc=124.
