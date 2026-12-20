# Tasks: one shared infra trigger source (#14381)

Plan: `knowledge-base/project/plans/2026-12-20-chore-shared-infra-trigger-source-plan.md`.
Lane: cross-domain. The spec lacks a valid `lane:`, so it defaulted to cross-domain (TR2 fail-closed).
Rulings D1-D13 and D7a: `decision-challenges.md` in this directory.

## Phase 1: Setup

- [ ] 1.1 Run the sandbox census
  `git grep -nE 'cp[^#]*(test-relevance-paths\.sh|test-all\.sh|\$RUNNER|\$TARGET)' -- '*.test.sh'`.
  Reconcile it with the 13-file sweep list in the plan's Files to Edit.
- [ ] 1.2 Record the pinned customer-shaped verdict. Run the merge-base blob
  (`git show 92cc452a74:plugins/soleur/skills/ship/scripts/battery-owed.sh`) on the fixture, and keep
  the result as a literal.

## Phase 2: RED tests first (cq-write-failing-tests-before)

- [ ] 2.1 Create `scripts/lib/infra-triggers.test.sh` with the Guard 1 rows:
  - the five-consumer manifest: an existence row for each of five, and a names-the-lib row for four
    (all but `test-affected-paths.sh`);
  - P4 exact set equality;
  - the P5 `.md` count pattern;
  - the lib shape rows, including declarations-only.
- [ ] 2.2 Add Guard 3's test-all.sh receipt rows to the same suite:
  - `index-missing` sandboxes only (copying `repo-write-boundary.sh`, under `ENV_SCRUB`), with an
    instrument-control row first; the ready-path receipt is one added assertion in
    `scripts/test-all-affected.test.sh`;
  - child paths for prefix entries;
  - rc 0 asserted before the receipt is read.
- [ ] 2.3 Edit `plugins/soleur/test/ship-battery-refusal-wait.test.sh`:
  - delete F loop, F13, F13b, M8a, M29 and M30, and keep F13c;
  - re-create the three mutants against the fixture lib;
  - `build_repo` takes the lib contents and writes them into the seed commit on main; rows expecting
    42 assert the lib is not in the branch diff;
  - add the Guard 2 and Guard 3 wait-script rows.
- [ ] 2.4 Edit `plugins/soleur/test/ship-battery-owed.test.sh`:
  - delete T11 (`:572-608`) and reword the `T11` mentions at `:493` and `:684`;
  - add the Guard 4 rows 1-5, 7 and 8 (lib-keyed, D7a), the Guard 2 owed rows, and the
    customer-shaped row with the pinned oracle.
- [ ] 2.5 Run each new row against the unchanged tree and record which rows are RED (AC11).

## Phase 3: Core implementation

- [ ] 3.1 Create `scripts/lib/infra-triggers.sh`:
  - the seven entries;
  - a header carrying the D3 criterion, the entry grammar, the `.`-only-metachar note, the
    consumers, the two-file rule and the #14449 pointer;
  - no count.
- [ ] 3.2 Edit `scripts/test-all.sh`:
  - the `_INFRA_TRIG_LIB` load (`unset`, sourced inside `if`, the declare-a, non-empty and charset
    checks, the exact `ERROR:` line from the plan's test-all.sh step 1);
  - `_infra_trigger_hit`;
  - the block, keeping its notice-suite anchors;
  - the comment rewrite;
  - the `INFRA_IN_DIFF` receipt in the `--print-selection` report block.
- [ ] 3.3 Edit `battery-refusal-wait.sh`:
  - the `env -u` subshell load, with the per-cause stderr detail;
  - one `trigger-set-unreadable` chokepoint arm;
  - the header.
- [ ] 3.4 Edit `battery-owed.sh`:
  - the D7a lib-presence probe (ls-tree after the origin/main guard);
  - the empty arm for customer repos;
  - the list load, with UNDECIDABLE plus the static hint;
  - the `${e//./[.]}` ERE builder;
  - keep the hard-coded sentinel;
  - the comments.
- [ ] 3.5 Edit `scripts/lib/test-affected-paths.sh`:
  - the array equals the lib plus THIS FILE;
  - the comment directly above the array;
  - rewrite `:423` and `:441-446`.
- [ ] 3.6 Edit `battery-refusal-wait.md`: drop the enumeration and the count, and add the
  unreadable cause line with the D11 hint.
- [ ] 3.7 Document the `INFRA_IN_DIFF` receipt in `affected-gate-contract.md`.
- [ ] 3.8 Sandbox sweep: add one `cp` of the lib to every census builder, including
  `scripts/test-all-infra-coverage-notice.test.sh`.

## Phase 4: Verification

- [ ] 4.1 Run the touched suites through the affected gate:
  - the new parity suite;
  - the two ship suites;
  - the notice suite;
  - each sweep suite.
- [ ] 4.2 Per-consumer revert check: revert each consumer's wiring alone and name the row that turns RED (AC11).
- [ ] 4.3 Run `bash scripts/lint-orphan-test-suites.sh` and
  `bash scripts/test-all.sh --affected --print-affected-set`. Record the `AFFECTED_CLASS` for
  `scripts/lib/infra-triggers`, and add the declared edge if it is unclassified.
- [ ] 4.4 Run the AC8 and AC9 greps, the AC2 `INFRA_RE='` count, and AC12 (no workflow in the diff).
- [ ] 4.5 Check that CI's required `test` check is green on the pushed head (AC14).
