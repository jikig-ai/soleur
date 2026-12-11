# Tasks — feat-one-shot-13104-test-wallclock-reseed

Plan: `knowledge-base/project/plans/2026-11-30-chore-test-wallclock-bound-reseed-plan.md`
Issue: #13104 | Epic context: #11556 | Adjacent narrowing context: #12905 (tenant-integration, not the mutation leg)
Disposition: measured post-K12 bound re-seed; calibration only, no CI-topology or mutation-battery change

## Phase 1 — Re-seed the bound row

- [x] 1.1 Edit `scripts/required-check-wallclock-bounds.tsv`: change the
  existing `test` row from `test<TAB>3300<TAB>2820<TAB>0.30` to
  `test<TAB>2220<TAB>2100<TAB>0.30` (literal tab bytes, exactly 4 columns;
  margin and row position unchanged; every other data row byte-identical).
- [x] 1.2 Same file: add a `# ROW RE-SEED` provenance comment block in the
  dated-notes header area, field shape per prior row-seed blocks: measurement
  timestamp, per-surface `n`, `p50`, `p90`, `duration_p90`, zero failed/empty
  check-run reads, post-K12 sample-window boundaries, and the short evidence
  note that the umbrella's own execution stays seconds while the bound covers
  queue plus serialized predecessor wall clock.
- [x] 1.3 Append a dated measured-history bullet to
  `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
  under `## Measured history`: seed values (2220/2100), measured values
  (final commit-time values: PR n=30 p50=1685 p90=2192 duration_p90=4;
  MQ n=30 p50=1702 p90=2091 duration_p90=4), probe timestamp/window, zero
  failed reads, and the explicit scope boundary that mutation narrowing
  remains separate follow-up work.

## Phase 2 — Commit-time verification (TSV-header-mandated)

- [x] 2.1 `( set +x; GH_TOKEN="$(gh auth token)" bash scripts/watch-wallclock-p90-11774.sh --print-report --dry-run )`
  — the `test` row must appear on both surfaces; the probe exits 0; no `::error::wallclock p90
  breach` line for `test`; zero failed/empty check-run reads. If a fresh p90
  exceeds the planned seed, use 2.2 rather than treating window roll as a
  failure. If the API is
  unreachable, treat as blocked — never green.
- [x] 2.2 Conditional re-seed arm: if either re-measured p90 drifted above its
  planned seed, re-seed that surface to the next-minute ceiling of the fresh
  p90 and update the ROW RE-SEED comment, the runbook bullet, and the plan's
  recorded numbers in the same commit. Abort and re-triage instead if the new
  window shows cannot-establish, failed check-run reads, elevated
  duration_p90, or another new failure signature.
- [x] 2.3 Parser spot-check:
  `awk -F'\t' '$1=="test"{print NF, $2, $3, $4}' scripts/required-check-wallclock-bounds.tsv`
  prints `4 2220 2100 0.30` unless 2.2 legitimately re-measured and all
  provenance/AC values were updated consistently.
- [x] 2.4 Focused fixture suite: `bash scripts/watch-wallclock-p90-11774.test.sh`
  exits 0.
- [x] 2.5 Diff scope: `git diff --name-only origin/main...HEAD` is limited to
  the bounds TSV, the sharding runbook, this plan file, and artifacts under
  `knowledge-base/project/specs/feat-one-shot-13104-test-wallclock-reseed/`
  (plus generated index/session-state artifacts if the pipeline commits them).
- [x] 2.6 PR body: use `Ref #13104` (never a closing keyword: the issue also
  carries the separate mutation-narrowing follow-up); reference #11556,
  #12964, and #12905 contextually; do NOT use a closing keyword against
  #13104, #12905, or the standing wall-clock tracker; include the
  `## Changelog` section the version-bump workflow reads.
