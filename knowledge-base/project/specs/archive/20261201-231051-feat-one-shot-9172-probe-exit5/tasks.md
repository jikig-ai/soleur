# Tasks — feat-one-shot-9172-probe-exit5

Plan: `knowledge-base/project/plans/2026-12-01-fix-followthrough-9136-probe-exit5-plan.md`

## 1. Setup

- [x] 1.1 Re-read `scripts/followthroughs/archive-kb-staged-rename-9136.sh` and the sibling suite
      `scripts/followthroughs/legacy-cf-final-charge-13198.test.sh`.

## 2. Core Implementation

- [x] 2.1 RED: create `scripts/followthroughs/archive-kb-staged-rename-9136.test.sh` (mode 100755):
      copy the probe into a temp tree, synthetic specs fixtures, stub `gh`, `env -i` sweeper-style run
      with one `CASE_PATH`, stub-resolution pre-check, reporter self-test, assertion floor. Cases T1, T2,
      T4, T5 (stub prints `NOT CLOSED`, exit 1), T6, T7 (`"$BASH" -x`, stderr marker); each asserts exit
      code + stdout/stderr marker. In-suite `mutate` helper with `cmp` landed-check for M1, M2, M4-M7.
- [x] 2.2 Run the suite against the unchanged probe; record T1 and T2 failing.
- [x] 2.3 GREEN: flip the two trigger-arm `exit 0` to `exit 5`; rewrite the header (trigger wording,
      exit-semantics block 5/2/78 + never-0/never-1, NOTIFY-ONLY line, retirement pointer; drop
      `1 = FAIL (unused here)`).
- [x] 2.4 Re-run the suite: all cases and all in-suite mutation rows green.
- [x] 2.5 Register in `scripts/test-all.sh` with label `scripts/followthroughs/archive-kb-staged-rename-9136`.
- [x] 2.6 `python3 scripts/regenerate-shard-manifest.py --incremental --write`; confirm only the new
      rows changed in `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`.

## 3. Testing

- [x] 3.1 AC1 greps: anchored `exit 5` count = 2; code-level `exit 0|1` count = 0.
- [x] 3.2 `bash scripts/followthrough-exec-bit.test.sh`; `shellcheck` both files (suite clean; probe carries two pre-existing SC2010/SC2012 on unchanged lines).
- [x] 3.3 Confirm no change to issue #9172, workflows, or `reaper-archive-stranded-spec-9113.sh`.
- [ ] 3.4 PR body: `Ref #9172` (not `Closes`).
