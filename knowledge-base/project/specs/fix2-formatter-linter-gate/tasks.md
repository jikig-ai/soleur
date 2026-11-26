# Tasks: fix2-formatter-linter-gate

Plan: [2026-11-26-fix-formatter-linter-gate-plan.md](../../plans/2026-11-26-fix-formatter-linter-gate-plan.md)

## Phase 1: Setup

- [ ] 1.1 Re-check the stack-skill branches (`git log main..<branch>` for `fix2-typescript-node-skill-reviewer`, `fix2-nextjs-react-skill`, `fix2-mastra-skill`); merge each one whose `SKILL.md` is committed.
- [ ] 1.2 Record the lifecycle SKILL.md byte headroom (`plugins/soleur/test/skill-body-budget.json` minus `wc -c`).

## Phase 2: Core Implementation

- [ ] 2.1 Write `plugins/soleur/scripts/format-lint-gate.test.sh` first (fixtures, stubs, rows for AC1–AC15) and see it fail.
- [ ] 2.2 Implement `plugins/soleur/scripts/format-lint-gate.py` (resolve, discover, declaration guard, run, setup, defaults parser).
  - [ ] 2.2.1 Resolution: declaration, package.json scripts, configs (biome, prettier, eslint, ruff), go/cargo built-ins.
  - [ ] 2.2.2 Discovery: changed files to nearest manifest; `repo_has_projects` vs gated projects; merge-base ladder.
  - [ ] 2.2.3 DECLARATION-CHANGED guard and `--accept-declaration-change`.
  - [ ] 2.2.4 `setup`: partial refusal, DEFERRED, stack detection, defaults block + `file=` fences + `extends`, install, configs, scripts, re-detect, format once.
- [ ] 2.3 Add `.soleur-format-lint.json` for Soleur's own repository and run `detect` on this worktree.
- [ ] 2.4 Write `plugins/soleur/skills/work/references/format-lint-gate.md` (contract, compatibility table, exit-2 recipe, untrusted heads, Soleur notes moved from work Phase 3).
- [ ] 2.5 Edit work, review and ship SKILL.md (short headed sections); move ship's Merge-Base-Relative Lints rationale to `ship/references/merge-base-relative-lints.md`; keep ≥ 50 B headroom.
- [ ] 2.6 After the stack-skill merges, add the `soleur-format-lint-defaults` block and `file=` tags to each stack skill's defaults section.
- [ ] 2.7 Write ADR-331 and amend the plugin description in `model.c4`; regenerate `model.likec4.json`.

## Phase 3: Testing

- [ ] 3.1 Run `bash plugins/soleur/scripts/format-lint-gate.test.sh` green; run the M1–M8 mutation battery and harness rows on scratch copies; record results.
- [ ] 3.2 Run `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`, `python3 -m pytest tests/scripts/test_lint_ratchet.py -k SkillPointers`, the C4 tests, `scripts/lint-orphan-test-suites.sh`.
- [ ] 3.3 Run `bash scripts/test-all.sh --affected`.
- [ ] 3.4 Run the gate on this branch itself (`check --accept-declaration-change`, since the branch adds the declaration).
