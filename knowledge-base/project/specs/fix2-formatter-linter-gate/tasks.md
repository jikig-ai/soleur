# Tasks: fix2-formatter-linter-gate

Plan: [2026-11-26-fix-formatter-linter-gate-plan.md](../../plans/2026-11-26-fix-formatter-linter-gate-plan.md) (v3, deepened)

## Phase 1: Setup

- [ ] 1.1 Merge the stack-skill branches whose `SKILL.md` is committed (`fix2-typescript-node-skill-reviewer`, `fix2-nextjs-react-skill`, `fix2-mastra-skill`); merge, never rebase.
- [ ] 1.2 Record the lifecycle SKILL.md byte headroom (`plugins/soleur/test/skill-body-budget.json` minus `wc -c`).

## Phase 2: Core Implementation

- [ ] 2.1 Write `plugins/soleur/scripts/format-lint-gate.test.sh` first (fixtures, stubs with argv + refused-call logs, rows for AC1–AC15b) and see it fail.
- [ ] 2.2 Implement `plugins/soleur/scripts/format-lint-gate.py`.
  - [ ] 2.2.1 Resolution: declaration (nearest wins), package.json scripts via the lockfile's package manager, configs (biome, prettier, eslint; ruff incl. ratchet composition), go/cargo built-ins; walks bounded at the git root.
  - [ ] 2.2.2 Discovery: changed files to nearest manifest or declaration; `repo_has_projects` vs gated projects; merge-base ladder.
  - [ ] 2.2.3 GATE-COMMAND-CHANGED marker (declaration and resolved script bodies vs merge base) and the RESULT line.
  - [ ] 2.2.4 `setup`: partial refusal, DEFERRED, stack detection, structured defaults (`extends`, `merge=json`, script keys), install, symlink-safe writes, scripts, re-detect, format once.
  - [ ] 2.2.5 Hardening: process-group timeouts, env filter, output sanitising, git hardening.
- [ ] 2.3 Add `.soleur-format-lint.json` (root) and `apps/web-platform/.soleur-format-lint.json`; run `detect` on this worktree.
- [ ] 2.4 Write `plugins/soleur/skills/work/references/format-lint-gate.md` (contract, RESULT line, compatibility table, exit-2 recipe, pre-existing findings, untrusted heads, Soleur notes moved from work Phase 3).
- [ ] 2.5 Edit work, review and ship SKILL.md (short headed sections; never name `lint-ratchet.py`); move ship's Merge-Base-Relative Lints rationale to `ship/references/merge-base-relative-lints.md`; keep ≥ 50 B headroom.
- [ ] 2.6 Write `plugins/soleur/skills/{typescript-node,nextjs-react,mastra}/references/format-lint-defaults.md` from the merged sections and add one link line in each section.
- [ ] 2.7 Write ADR-331 (cite ADR-290 and ADR-229) and amend the plugin description in `model.c4`; regenerate `model.likec4.json`.

## Phase 3: Testing

- [ ] 3.1 Run `bash plugins/soleur/scripts/format-lint-gate.test.sh` green; run the M1–M8 mutation battery and harness rows on scratch copies; record results.
- [ ] 3.2 Run `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`, `python3 -m pytest tests/scripts/test_lint_ratchet.py -k SkillPointers`, the C4 tests, `scripts/lint-orphan-test-suites.sh`, the fixture ratchets.
- [ ] 3.3 Run `bash scripts/test-all.sh --affected`.
- [ ] 3.4 Run the gate on this branch itself (`check`; expect `commands=changed` for the new declarations).
