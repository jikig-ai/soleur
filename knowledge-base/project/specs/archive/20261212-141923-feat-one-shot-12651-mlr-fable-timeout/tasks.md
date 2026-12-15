# Tasks: fix-one-shot-12651-mlr-fable-timeout

Derived from `knowledge-base/project/plans/2026-12-12-fix-mlr-fable-test-timeout-plan.md` (Issue `#12651`, Epic `#11556` Lever D).

## Phase 1: Setup

- [x] 1.1 Verify worktree CWD and baseline test pass (`bun test plugins/soleur/test/model-launch-review.test.ts` exits 0 with 33 pass, 0 fail, 173 expect() calls)
- [x] 1.2 Verify `apps/web-platform/node_modules/.bin/eslint` is present for `lint-ratchet.py` (if absent in worktree, run `npm ci --ignore-scripts --prefix apps/web-platform`)

## Phase 2: Core Implementation

- [x] 2.1 Add module-level timeout constants in `plugins/soleur/test/model-launch-review.test.ts` immediately after `run()` (between `run()` and `makeFixtureRoot`)
  - [x] 2.1.1 Define `const SPAWN_TEST_TIMEOUT_MS = 30_000;` with rationale comment referencing `#12651`, `#4096`, `skill-security-scan.test.ts`, and the authoring invariant ("Pass on every `test(...)` that spawns `audit-models.sh` (`run()` / `spawnSync()`)") — symbol anchors only, zero line numbers, zero `knowledge-base/...` literals
  - [x] 2.1.2 Define `const ALL_PAIRS_FIX_TIMEOUT_MS = 60_000;` with rationale comment referencing `AUTOFIX_PAIRS`, O(P²) `sed -i -E` forks in `audit-models.sh`, and the ~1s uncontended upgrade trigger — symbol anchors only, zero line numbers, zero `knowledge-base/...` literals
- [x] 2.2 Add compact single-line numeric 3rd-argument timeouts (`}, SPAWN_TEST_TIMEOUT_MS);` / `}, ALL_PAIRS_FIX_TIMEOUT_MS);`) without re-indenting test bodies or altering assertions/fixtures (warning: do NOT blind-replace `^  \}\);$` — lines L54 in `run()` and L64/L78 in `makeFixtureRoot()` also match)
  - [x] 2.2.1 Add `}, SPAWN_TEST_TIMEOUT_MS);` to the `#12651` Fable 5.2 convergence test (`fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched`)
  - [x] 2.2.2 Add `}, ALL_PAIRS_FIX_TIMEOUT_MS);` to `EVERY declared pair maps its stale id to its own target`
  - [x] 2.2.3 Add `}, SPAWN_TEST_TIMEOUT_MS);` to the remaining 23 `spawnSync`-invoking `test(...)` blocks (audit classification, no-silent-green, `--detect` mode, auto-fix safety spawn tests, multi-tier auto-fix spawn tests, and Haiku 5.5 spawn tests)
  - [x] 2.2.4 Confirm the 8 pure in-process `test(...)` blocks retain Bun's 5000ms default (no 3rd argument), all 8 `describe(...)` closings remain bare `});`, and `plugins/soleur/skills/model-launch-review/scripts/audit-models.sh` is untouched

## Phase 3: Testing & Verification

- [x] 3.1 Run `bun test plugins/soleur/test/model-launch-review.test.ts` and confirm `33 pass`, `0 fail`, `173 expect() calls`
- [x] 3.2 Run the comment-safe Python verification one-liner from `## Test Scenarios` in the plan and confirm it exits 0 and prints `OK: 33 tests (24 SPAWN_TEST_TIMEOUT_MS, 1 ALL_PAIRS_FIX_TIMEOUT_MS, 8 pure)`
- [x] 3.3 Verify diff scope: `git diff --name-only origin/main...HEAD -- ':!knowledge-base/' ':!specs/'` outputs only `plugins/soleur/test/model-launch-review.test.ts`, `git diff --quiet origin/main...HEAD -- plugins/soleur/skills/model-launch-review/scripts/audit-models.sh` exits 0, and diff hunks contain zero `expect(...)`, `run()`, `makeFixtureRoot`, `rootWith`, or fixture edits
- [x] 3.4 Run repo-global ratchets: `bash scripts/test-affected-kb-consumers.test.sh` and `python3 plugins/soleur/scripts/lint-ratchet.py eslint-test-dirs --check` — both exit 0
- [x] 3.5 Run `npx --no-install markdownlint-cli2` on plan and spec markdown artifacts
