# Tasks: feat-one-shot-retro-proposals-13353

Plan: `knowledge-base/project/plans/2026-12-03-chore-apply-retro-proposals-budget-fit-infra-receipt-pipe-hint-plan.md`

Operator constraint: do NOT run `inngest-host-replace` or any `op=resume` without the operator's explicit go. Run touched suites one at a time; the host is contended.

## 1. Setup

- [x] 1.1 Re-measure `wc -c plugins/soleur/skills/compound/SKILL.md` (expect 56960) and the compound ceiling in `plugins/soleur/test/skill-body-budget.json` at the merge base (expect 57000).
- [x] 1.2 Confirm the staged learning copy is tracked, and that its sha256 is `f3284278cbe8c57b21fdf58a0e21d0eef244e8e9e494f1c4524bbf02301566aa`.

## 2. Core implementation

### 2.1 compound route budget fit (plan 1a to 1c)

- [x] 2.1.1 Write the RED test first: `plugins/soleur/skills/compound/test/route-budget-fit.test.sh`. It uses an exclusive-end awk slice with whitespace normalized (`tr '\n' ' ' | tr -s ' '`), the anchor-count checks, three step-3 pins, one reference pin, here-string matching (`grep -qF -- "$n" <<<"$s"`), and `print_results N`.
- [x] 2.1.2 Create `plugins/soleur/skills/compound/references/route-budget-fit.md` with the plan 1a text.
- [x] 2.1.3 Replace compound step 3 with the plan 1b block, verbatim and keeping the trailing blank line. Verify the file is 56944 bytes (at most 56950).
- [x] 2.1.4 Register the suite: `python3 scripts/regenerate-shard-manifest.py --incremental --write`, plus the `AFFECTED_PLUGINS_SOLEUR_SKILLS_COMPOUND_TEST_ROUTE_BUDGET_FIT_TEST_SH_PATHS` array in `scripts/lib/test-affected-paths.sh`.
- [x] 2.1.5 Commit with the clause inventory in the commit body.

### 2.2 affected-gate contract receipt (plan 2a to 2d)

- [x] 2.2.1 Write the RED pins first: F4n1/F4n2 in `plugins/soleur/scripts/affected-tests.test.sh` after F4l2.
  - Resolve the contract from `$REPO_ROOT`.
  - Match with a normalized here-string.
  - F4n2 needs 11 needles, including `no red was printed` and `rc 1 stays stop-and-fix`.
  - Raise the `print_results` floor to `:-512`.
- [x] 2.2.2 Add the rc 1 cell clause (2a) and the `### rc 1 runner-signal under contention` subsection (2b).
- [x] 2.2.3 Add the contract path to `AFFECTED_PLUGINS_SOLEUR_SCRIPTS_AFFECTED_TESTS_TEST_SH_PATHS`.
- [x] 2.2.4 Confirm `battery-owed.sh` and `ship-battery-owed.test.sh` are untouched against the merge base.

### 2.3 ruling-gate pipe hint (plan 3a, 3b)

- [x] 2.3.1 Add the 3b assertion block, which must be RED against the old printf.
  - The filter is narrowed to `bad-class - the row must have exactly three cells`.
  - Add the source-parity assertion.
  - Raise `pr_exp` to 506, and the value without `timeout` to 503.
- [x] 2.3.2 Replace the arity printf with the approved line (3a).

### 2.4 Learning capture (plan 4)

- [x] 2.4.1 `git mv` the staged copy to `knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md`, verify the sha256, and run `lint-fixture-content.mjs`.

## 3. Testing and verification

- [x] 3.1 `bash plugins/soleur/skills/compound/test/route-budget-fit.test.sh`, then Guard 1 mutation rows 2 and 3 (each RED).
- [x] 3.2 `bash plugins/soleur/scripts/affected-tests.test.sh`, then Guard 2 row 1 (RED).
- [x] 3.3 `bash plugins/soleur/test/technical-ruling-gate.test.sh`, then Guard 3 rows 1 and 2 (RED); the mutation control stays green.
- [x] 3.4 (CI receipt: the operator directed CI as the gate on a contended host) `bash plugins/soleur/test/ship-battery-owed.test.sh` and `bun test plugins/soleur/test/components.test.ts`.
- [x] 3.5 `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base HEAD origin/main)"`, `bash scripts/lint-orphan-test-suites.sh`, and `bash scripts/markdown-lint.sh` on the touched `.md` files.
- [x] 3.6 `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`.
