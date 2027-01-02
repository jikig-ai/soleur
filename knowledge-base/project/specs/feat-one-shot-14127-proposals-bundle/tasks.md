# Tasks: feat-one-shot-14127-proposals-bundle

Plan: `knowledge-base/project/plans/2027-01-02-fix-14127-push-gate-ci-fail-fast-and-targeted-p2-plan.md`
Closes: `#14127`

## 1. Push-gate false blocks & denial-class accounting (`#14127` / `14839-01`)

- [ ] Add failing regression tests in `.claude/hooks/ship-unpushed-commits-gate.test.sh` covering all `#14127` / `14839-01` non-merge false-positive cases and denial-class assertions (`[trigger: <arm>]` and `.kind = "denial_class:<arm>"`)
- [ ] Implement CTO T3 surgical fixes in `.claude/hooks/ship-unpushed-commits-gate.sh` (quote-aware `brace_exp_seen` with `$SCAN`, scoped `first` glob match, `gh_non_merge`, word-bounded `merge_evidence`, `MERGE_TRIGGER_ARM` in `_deny_json` and `emit_incident` slot 6)
- [ ] Update `T-merged-7` exact-string assertion and `EXPECTED_CASES` in `.claude/hooks/ship-unpushed-commits-gate.test.sh`; verify suite passes

## 2. CI `merge_group` matrix `fail-fast` (`14839-03`)

- [ ] Add `merge_group` `fail-fast` assertions and mutants in `plugins/soleur/test/ci-concurrency-key.test.sh` (updating `MIN_ROWS` and `MUT_TOTAL`)
- [ ] Update `strategy.fail-fast: ${{ github.event_name == 'merge_group' }}` across all 6 matrix jobs in `.github/workflows/ci.yml`
- [ ] Append dated 2027-01-02 amendment to `ADR-276` recording matrix `fail-fast`, `#14920` checkout bound coverage, cross-job residual, and revisit trigger
- [ ] Verify `plugins/soleur/test/ci-concurrency-key.test.sh` passes

## 3. Fail-closed single-use `targeted-p2` fix rounds (`14958-01`)

- [ ] Add tests in `plugins/soleur/skills/review/test/emit-review-trailer.test.sh` (`--p1-findings`, `--mode targeted-p2`, rejection guards, `TRAILER_MIN_ASSERTIONS`) and `plugins/soleur/skills/review/test/fix-round-cap.test.sh` (`targeted-p2` rc 3, degraded exclusion, duplicate/missing/non-zero `Reviewed-Fix-P1`, single-use reset, `N >= CAP` precedence)
- [ ] Implement `--p1-findings` and `--mode targeted-p2` in `plugins/soleur/skills/review/scripts/emit-review-trailer.sh`
- [ ] Implement `fix-round-cap: targeted-p2` (`rc 3`) in `plugins/soleur/skills/review/scripts/fix-round-cap.sh`
- [ ] Update `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` item 4, `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`, `plugins/soleur/test/review-tier-parity.test.ts`, and `ADR-267` addendum
- [ ] Verify changed targeted tests (`emit-review-trailer.test.sh`, `fix-round-cap.test.sh`, `review-tier-parity.test.ts`)

## 4. Review, compound, ship, postmerge

- [ ] Run multi-seat review panel on pushed diff and resolve all findings
- [ ] Run `soleur:compound` and `soleur:ship` (relying on CI for full battery per `ci-is-the-gate`, running pre-ready repo guards)
- [ ] Verify postmerge and record `14839-01`, `14839-03`, and `14958-01` via `proposal-queue.sh apply`
