---
title: "feat: run central-list tests before ready and in queue-ahead checks"
type: feat
date: 2027-01-02
slug: feat-14839-06-list-tests
branch: feat-one-shot-14839-06-list-tests
pr: 15145
brand_survival_threshold: none
---

# Plan: Run Central-List Tests Before Ready and in Queue-Ahead Checks (Proposal 14839-06)

## Overview

Implement approved retrospective proposal `14839-06-run-the-list-tests-before-ready` ("Run the tests that keep a list of files before a PR is marked ready", PR 3, draft PR #15145):

1. Introduce a dedicated TSV registry (`scripts/list-tests-registry.tsv`) and a single `<2 min` group runner (`scripts/run-list-tests.sh`) covering both `vitest` and `shell`/`bun`/`python` central-list tests (26 v1 members: 22 vitest + 4 shell/bun), excluding `apps/web-platform/infra/` (`#13898` stays open for infra suites) and zero duplicates of `scripts/pre-push-ratchet-lane.sh`'s `LANE_MEMBERS`.
2. Enforce running `scripts/run-list-tests.sh` before `gh pr ready` (inside `<!-- ready-repo-guards:start -->` of `plugins/soleur/skills/ship/references/ready-run-wait.md`, pinned by a new `G-A3` row + mutation rows in `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`) and after every `git merge origin/main` (in `plugins/soleur/skills/merge-pr/SKILL.md`, `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`, and `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`).
3. Add an opt-in `--check-list-tests` mode to `plugins/soleur/scripts/queue-ahead-conflicts.sh` (Proposal 02 step 3) that builds one cumulative same-repo (`isCrossRepository == false`) combined tree in a throwaway git repo and runs the caller's trusted `scripts/run-list-tests.sh --tree "$COMBINED_WT"` once, while keeping flagless `queue-ahead-conflicts.sh` (and the Phase 7 poll's `qa_run()` under `lim 120`) 100% read-only.
4. Add review guidance asking whether an in-file marker can replace a central list whenever a PR introduces a new central-list test (`plugins/soleur/agents/engineering/review/architecture-strategist.md`, `plugins/soleur/agents/engineering/review/test-design-reviewer.md`, and `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`; `review/SKILL.md` is untouched).
5. Ship both deps-free registry/runner unit tests (`scripts/run-list-tests.test.sh` in `want_scripts`) and the two required real E2E rows (`apps/web-platform/test/run-list-tests-e2e.test.sh` in `want_webplat` with the `VITEST_SHARD == 1/*` first-shard gate: file naming `/usr/bin/bwrap` -> FAIL; ordinary file -> PASS), plus extended `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` and shard/affected-path registrations.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs:**
  - `#13898` (`gh issue view 13898 --json state,title`): `OPEN` — `"test-all --affected: infra suites that read apps/web-platform/server are not selected by a server-only diff"`. Carve-out holds; `apps/web-platform/infra/` remains excluded and `#13898` stays open.
  - PR `#15145` (`gh pr view 15145 --json state,title,headRefName`): `OPEN` on branch `feat-one-shot-14839-06-list-tests`.
  - Collision pre-check (`bash "${CLAUDE_PLUGIN_ROOT}/scripts/collision-precheck.sh" 13898`): `SOLEUR_COLLISION exit=0 prs=none foreign=none`.
- **26 v1 registry members verified present on disk:** All 22 vitest files under `apps/web-platform/test/` and all 4 shell/bun scripts (`scripts/lint-legal-registers.sh`, `tests/scripts/test-no-tofu-ssh.sh`, `tests/scripts/test-git-data-root-token-census.sh`, `plugins/soleur/test/harness-parity-tree.test.ts`) exist on `HEAD` and have **zero overlap** with `scripts/pre-push-ratchet-lane.sh --print-members` (`LANE_MEMBERS`).
- **Skill byte budgets measured against `plugins/soleur/test/skill-body-budget.json`:**
  - `plugins/soleur/skills/ship/SKILL.md`: `273,846` bytes vs ceiling `273,955` bytes (`109` bytes headroom). Appending ` --check-list-tests` (+19 bytes) at line 2190 leaves **90 bytes headroom** (`>= 50` bytes required by `#12821`).
  - `plugins/soleur/skills/review/SKILL.md`: `475,826` bytes vs ceiling `475,921` bytes (`95` bytes headroom). Untouched by this plan.
  - `plugins/soleur/skills/merge-pr/SKILL.md`: `61,703` bytes (not a key in `skill-body-budget.json`, still kept concise).
- **Symlinked `node_modules` ignore check:** Repo-root `.gitignore:29` carries bare `node_modules` (without trailing slash) specifically so symlinked `node_modules` in worktrees/scratch repos are ignored by `git ls-files --others --exclude-standard` and `git status`.
- **ADR corpus grep:** `git grep -l -i "list-tests\|queue-ahead" knowledge-base/engineering/architecture/decisions/` returned no conflicting or rejecting ADRs.

### Mechanism Minimality — Property List & Cut List (Phase 0.6b)

**Property List:**
1. Every central-list test in the repo (vitest and shell/bun, excluding infra) runs via one `<2 min` command against the checked-out worktree without short-circuiting.
2. The group command executes before `gh pr ready` and after every `git merge origin/main`.
3. Before arming auto-merge, an opt-in combined-tree check detects list-test failures introduced by combining same-repo ahead queue entries with this PR without executing fork code or mutating the caller's checkout.
4. Code review challenges newly introduced central-list tests to prefer in-file markers where viable.
5. Automated tests prove both runner/registry invariants (deps-free) and real end-to-end detection (adding `/usr/bin/bwrap` -> FAIL; adding an ordinary file -> PASS).

**Cut List (mechanisms rejected before implementation):**
- *Third receipt in `ci-head-verdict.sh ready-count --lane`* -> pre-ready enforcement -> already covered by `<!-- ready-repo-guards:start -->` + `G-A3` fence pin in `ready-ratchet-lane-fence.test.sh` (avoids complicating receipt state machine; CTO Fork 3).
- *Adding list-test execution to `sync-pr-behind.sh --step` or Phase 7 poll's `qa_run()`* -> post-merge / queue polling -> `sync-pr-behind.sh --step` is non-interactive sync and Phase 7 poll runs under `lim 120` read-only; pre-arm standalone call sites and explicit merge-main procedures cover the property without risking poll timeouts (CTO Forks 2–3).
- *Editing `plugins/soleur/skills/review/SKILL.md`* -> review prompt -> only 95 B ceiling headroom; placing the prompt in `architecture-strategist.md`, `test-design-reviewer.md`, and `risk-tier-and-fix-rounds.md` reaches the exact review seats at zero `SKILL.md` byte cost (CTO Fork 1).
- *Including `apps/web-platform/infra/` suites in `list-tests-registry.tsv`* -> infra list-test coverage -> tracked separately under open issue `#13898` (explicitly excluded by proposal & CTO Fork 1).

### Value-Proposition Measurement (Phase 0.6c)

Measured baseline on this worktree (quiet host, 2027-01-02):

Command run:
```bash
(cd apps/web-platform && bunx vitest run test/c4-render-argv-fixture.test.ts test/bwrap-test-wrapper.test.ts test/repo-wide-containment.test.ts test/sdk-query-sites.test.ts test/census-git-push-sites.test.ts test/build-allowed-tools-census.test.ts test/dsar-allowlist-completeness.test.ts test/dsar-worm-guc-sites.test.ts test/dsar-export-read-error-sites.test.ts test/egress-chain-teardown-sites.test.ts test/proxy-hello-key-call-sites.test.ts test/sentry-client-address-census.test.ts test/legal-acceptance/rpc-caller-census.test.ts test/legal-acceptance/verify-route-census.test.ts test/kb-sync-held-readers-census.test.ts test/credential-broker/inject-host-census.test.ts test/server/check-workspace-members-write-sites.test.ts test/server/inngest/cron-write-execute-census.test.ts test/approval/runner-census.test.ts test/approval/tools-census.test.ts test/rls-fuzz/rls-fuzz-census.test.ts test/financial-claim-census-guard.test.ts) && bash scripts/lint-legal-registers.sh && bash tests/scripts/test-no-tofu-ssh.sh && bash tests/scripts/test-git-data-root-token-census.sh && bun test plugins/soleur/test/harness-parity-tree.test.ts
```

Measured results:
- Batched vitest (22 files, 391 tests): **7 s** (`Duration 5.97s`, exit 0)
- `bash scripts/lint-legal-registers.sh`: **0 s** (exit 0)
- `bash tests/scripts/test-no-tofu-ssh.sh`: **1 s** (exit 0)
- `bash tests/scripts/test-git-data-root-token-census.sh`: **4 s** (exit 0)
- `bun test plugins/soleur/test/harness-parity-tree.test.ts`: **1 s** (exit 0)
- **Total wall-clock: 13 s** (well under `<90 s` target and `<120 s` hard ceiling; no `>15 s` outlier exists to trim).
- **Saving:** Catching a list-test break locally or pre-arm avoids a `merge_group` CI failure + dequeue cycle (measured 38–75 minutes per `merge_group` run in `merge-queue-dequeue.md`, e.g., PR #14582 / #14839).

### Precedent-Diff & Institutional Learnings (Phase 4.4 / 4.45)

- **Runner precedent (`scripts/ready-repo-scanning-guards.sh`):** Derives `TOP` from `BASH_SOURCE[0]`, validates non-vitest commands against `ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*$'` before executing any row, runs every row with `< /dev/null` without short-circuiting, emits structured per-row and terminal lines, and exits `0` (pass), `1` (red), `2` (unmeasured/malformed/unsafe). `scripts/run-list-tests.sh` extends this exact precedent with TSV registry loading, `--tree <abs-dir>`, git-location env scrubbing (required by `apps/web-platform/test/global-setup-git-tripwire.ts`), `apps/web-platform/node_modules/vitest/package.json` preflight check, and single-invocation vitest batching.
- **First-shard `want_webplat` precedent (`scripts/test-all.sh:8157`):** `apps/web-platform/test/remeasure-sdk-sandbox-network-cache.test.sh` uses `if [[ -z "${VITEST_SHARD:-}" || "${VITEST_SHARD}" == 1/* ]]; then run_suite ... else skip_suite ... "test-webplat-first-shard" ...; fi`. `apps/web-platform/test/run-list-tests-e2e.test.sh` follows this exact pattern.
- **Fixture hygiene & guardrails:** Every new `*.test.sh` must source `plugins/soleur/test/lib/git-fixture-env.sh` (or `test-helpers.sh`), call `assert_fixture_dir` before destructive ops / `mkdir -p` / `git -C`, clean its `mktemp -d` in an `EXIT` trap (`lint-trap-tempfile-ownership.py`), avoid `producer | grep -q` (`grep-q-pipe-guard.test.sh`), include an instrument self-test + anti-vacuity `FLOOR` using `-lt` (`guard-vacuity-floor.test.sh`), and avoid naming `knowledge-base/` on non-comment lines (`test-affected-kb-consumers.test.sh`).
- **Verify-the-negative realism checks (Phase 4.45):**
  - `review/SKILL.md` is never edited -> confirmed (not in `Files to Edit`).
  - Default flagless `queue-ahead-conflicts.sh` remains 100% read-only -> confirmed (combined-tree creation and runner execution are strictly gated behind `[[ "$CHECK_LIST_TESTS" -eq 1 ]]`).
  - Fork PRs never execute code in `--check-list-tests` -> confirmed (`isCrossRepository` must be exact string `"false"` in parsed TSV; `"true"`, `"-"` / null / absent all skip with `list-tests skipped-fork ahead=#<n>`).
  - `apps/web-platform/infra/` is never registered in `list-tests-registry.tsv` -> confirmed and enforced statically by `run-list-tests.sh` (exit 2 on any `apps/web-platform/infra/` path) and tested in `run-list-tests.test.sh`.
  - `scripts/run-list-tests.sh` never leaves inherited `GIT_DIR`/`GIT_WORK_TREE`/`GIT_INDEX_FILE`/`GIT_COMMON_DIR`/`GIT_OBJECT_DIRECTORY`/`GIT_ALTERNATE_OBJECT_DIRECTORIES`/`GIT_NAMESPACE`/`GIT_PREFIX` set when invoking vitest or shell/bun suites -> confirmed (explicit `unset` before dispatch + test row).
  - `merge-queue-dequeue.md` retains all `arm-check-sites.test.sh` anchors (`DEQUEUE_FETCH`, arm-check link, `When it is armed, do not re-arm.`) untouched, and all edited plugin `.md` files use canonical `soleur:<name>` syntax for `harness-parity-tree.test.ts`.

## Open Code-Review Overlap

Checked open issues labelled `code-review` (`gh issue list --label code-review --state open --limit 200`) against every planned file:

- `plugins/soleur/skills/ship/references/ready-run-wait.md`: `#14072` ("chore: workflow-consumer selector and lane ready flow, P3 residuals from the PR #13966 escalated review") — **Acknowledge**: tracks unrelated `workflow-consumers` / lane-ready P3 residuals outside `<!-- ready-repo-guards:start -->`; remains open.
- `scripts/test-all.sh`: `#15088` ("review: test-scripts shard guards miss eight ways a suite can stop running") and `#7942` ("Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate") — **Acknowledge**: unrelated shard-guard / `.mutation.sh` hardening; this PR only adds two explicit `run_suite` registrations; both remain open.
- `scripts/lib/test-affected-paths.sh`: `#14542` ("test-affected: heartbeat .tf files not declared for heartbeat-reprovision-parity") — **Acknowledge**: unrelated infra heartbeat-reprovision declaration; remains open.

## Files to Create

1. `scripts/list-tests-registry.tsv` — Dedicated 4-column TSV registry (`id\tkind\tsuite_path\tcommand`) of the 26 v1 central-list tests (22 `vitest`, 3 `shell`, 1 `bun`).
2. `scripts/run-list-tests.sh` — Single group runner supporting `--print-rows` and `--tree <abs-dir>`, validating registry/argv/invariants, scrubbing git env, batching all `vitest` entries in one `bunx vitest run`, and running non-vitest entries sequentially without short-circuiting.
3. `scripts/run-list-tests.test.sh` — Deps-free unit suite exercising registry schema, uniqueness, `apps/web-platform/infra/` exclusion, `LANE_MEMBERS` non-overlap, file existence, argv allowlist, `--print-rows`, `--tree`, missing `vitest/package.json` exit 2, single batched `bunx vitest run` (stubbed), non-short-circuiting, git env scrub, and anti-vacuity `FLOOR`.
4. `apps/web-platform/test/run-list-tests-e2e.test.sh` — Real E2E suite materializing one throwaway git repo copy of `HEAD` (`git archive HEAD` + symlinked `node_modules`) and executing real `scripts/run-list-tests.sh --tree "$SCRATCH"` for Row 1 (`apps/web-platform/server/__list_test_probe_bwrap.ts` naming `/usr/bin/bwrap` -> exit 1, `c4-render-argv-fixture.test.ts` reports unexpected bwrap site, `LIST_TESTS verdict=RED`) and Row 2 (replacing with `apps/web-platform/server/__list_test_probe_ordinary.ts` -> exit 0, `LIST_TESTS verdict=PASS`), plus instrument self-test and `FLOOR`.

## Files to Edit

1. `plugins/soleur/scripts/queue-ahead-conflicts.sh` — Add `isCrossRepository` to GraphQL query/jq, add opt-in `--check-list-tests` flag (cumulative same-repo combined tree in `chmod 700` throwaway git repo + caller's trusted `scripts/run-list-tests.sh --tree "$COMBINED_WT"` under `timeout -k 5 180`), and emit explicit verdicts (`clean`, `conflict combined`, `list-tests-fail`, `list-tests skipped-fork`, `list-tests-all-forks`, `list-tests-skipped`).
2. `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` — Update stub `gh` for `isCrossRepository` and add full coverage for `--check-list-tests` (clean, list-tests-fail, skipped-fork, all-forks, combined conflict, runner timeout, runner missing/exit 2, default flagless read-only unchanged).
3. `plugins/soleur/skills/ship/references/ready-run-wait.md` — Inside `<!-- ready-repo-guards:start -->`, narrow the vitest line from `test/repo-wide-containment.test.ts test/plugin-root-anchoring.test.ts` to `test/plugin-root-anchoring.test.ts` only, add indented `  bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"`, and keep the `harness-parity-tree.test.ts` line byte-identical (`G-A2`).
4. `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` — Add `G-A3` (pins `scripts/run-list-tests.sh` in `ready-repo-guards` and absence of duplicated `test/repo-wide-containment.test.ts` on the vitest line) + mutation rows `GM20`–`GM22`, and bump `FLOOR` from `235` to `239`.
5. `plugins/soleur/skills/ship/SKILL.md` — Pass `--check-list-tests` at the pre-arm standalone `queue-ahead-conflicts.sh` call (line 2190; +19 bytes -> 273,865 / 273,955 ceiling -> 90 bytes headroom `>= 50` B); leave Phase 7 poll `qa_run()` (line 2346) untouched.
6. `plugins/soleur/skills/merge-pr/SKILL.md` — Add `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` after clean merge in Phase 2 and at end of Phase 3 (§3.4), and pass `--check-list-tests` at the Phase 5.1 standalone `queue-ahead-conflicts.sh` call (line 346); leave Phase 5.2 poll `qa_run()` (line 499) untouched.
7. `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` — Add `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` after `git merge origin/main` in "Recover" step 2 and "Queued and projected to conflict with main" step 3; pass `--check-list-tests` in the standalone command under "Conflict with an entry ahead" and document the `list-tests-fail` / `list-tests-skipped` / `list-tests-all-forks` outcomes.
8. `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` — Wire `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` after every `git merge origin/main` (around line 208), and add concise note reinforcing the central-list vs in-file-marker review check.
9. `plugins/soleur/agents/engineering/review/architecture-strategist.md` — Add Requirement 4 review prompt: when a PR adds a new central-list test, ask whether an in-file marker in each listed file itself could replace the central list.
10. `plugins/soleur/agents/engineering/review/test-design-reviewer.md` — Add Requirement 4 review prompt alongside the existing test-design checks.
11. `scripts/test-all.sh` — Register `scripts/run-list-tests.test.sh` explicitly in `want_scripts` (`run_suite "scripts/run-list-tests" bash scripts/run-list-tests.test.sh`) and `apps/web-platform/test/run-list-tests-e2e.test.sh` explicitly in `want_webplat` behind the `if [[ -z "${VITEST_SHARD:-}" || "${VITEST_SHARD}" == 1/* ]]; then ... else skip_suite ... "test-webplat-first-shard" ...; fi` gate.
12. `scripts/lib/test-affected-paths.sh` — Add `AFFECTED_SCRIPTS_RUN_LIST_TESTS_PATHS` and `AFFECTED_APPS_WEB_PLATFORM_TEST_RUN_LIST_TESTS_E2E_PATHS` (including `scripts/list-tests-registry.tsv`, `scripts/run-list-tests.sh`, and self-inclusion) so `scripts/lint-orphan-test-suites.sh` classifies both suites cleanly.
13. `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` — Add the `scripts/run-list-tests` row via `python3 scripts/regenerate-shard-manifest.py --incremental --write` so `plugins/soleur/test/scripts-shard-totality.test.sh` stays green.

## Implementation Phases

### Phase 1: Registry (`scripts/list-tests-registry.tsv`) and Group Runner (`scripts/run-list-tests.sh`)

1. **Create `scripts/list-tests-registry.tsv`** with exact header `id<TAB>kind<TAB>suite_path<TAB>command` and all 26 v1 members (sorted cleanly by kind/id; `command` is `-` for `vitest` rows since vitest rows are batched, and the exact relative command for `shell`/`bun`/`python` rows):
   - **Vitest (22 rows, `kind=vitest`, `suite_path=apps/web-platform/test/...`, `command=-`):**
     1. `c4-render-argv-fixture` -> `apps/web-platform/test/c4-render-argv-fixture.test.ts`
     2. `bwrap-test-wrapper` -> `apps/web-platform/test/bwrap-test-wrapper.test.ts`
     3. `repo-wide-containment` -> `apps/web-platform/test/repo-wide-containment.test.ts`
     4. `sdk-query-sites` -> `apps/web-platform/test/sdk-query-sites.test.ts`
     5. `census-git-push-sites` -> `apps/web-platform/test/census-git-push-sites.test.ts`
     6. `build-allowed-tools-census` -> `apps/web-platform/test/build-allowed-tools-census.test.ts`
     7. `dsar-allowlist-completeness` -> `apps/web-platform/test/dsar-allowlist-completeness.test.ts`
     8. `dsar-worm-guc-sites` -> `apps/web-platform/test/dsar-worm-guc-sites.test.ts`
     9. `dsar-export-read-error-sites` -> `apps/web-platform/test/dsar-export-read-error-sites.test.ts`
     10. `egress-chain-teardown-sites` -> `apps/web-platform/test/egress-chain-teardown-sites.test.ts`
     11. `proxy-hello-key-call-sites` -> `apps/web-platform/test/proxy-hello-key-call-sites.test.ts`
     12. `sentry-client-address-census` -> `apps/web-platform/test/sentry-client-address-census.test.ts`
     13. `legal-acceptance-rpc-caller-census` -> `apps/web-platform/test/legal-acceptance/rpc-caller-census.test.ts`
     14. `legal-acceptance-verify-route-census` -> `apps/web-platform/test/legal-acceptance/verify-route-census.test.ts`
     15. `kb-sync-held-readers-census` -> `apps/web-platform/test/kb-sync-held-readers-census.test.ts`
     16. `credential-broker-inject-host-census` -> `apps/web-platform/test/credential-broker/inject-host-census.test.ts`
     17. `check-workspace-members-write-sites` -> `apps/web-platform/test/server/check-workspace-members-write-sites.test.ts`
     18. `cron-write-execute-census` -> `apps/web-platform/test/server/inngest/cron-write-execute-census.test.ts`
     19. `approval-runner-census` -> `apps/web-platform/test/approval/runner-census.test.ts`
     20. `approval-tools-census` -> `apps/web-platform/test/approval/tools-census.test.ts`
     21. `rls-fuzz-census` -> `apps/web-platform/test/rls-fuzz/rls-fuzz-census.test.ts`
     22. `financial-claim-census-guard` -> `apps/web-platform/test/financial-claim-census-guard.test.ts`
   - **Shell/Bun (4 rows):**
     23. `lint-legal-registers` | `shell` | `scripts/lint-legal-registers.sh` | `bash scripts/lint-legal-registers.sh`
     24. `no-tofu-ssh` | `shell` | `tests/scripts/test-no-tofu-ssh.sh` | `bash tests/scripts/test-no-tofu-ssh.sh`
     25. `git-data-root-token-census` | `shell` | `tests/scripts/test-git-data-root-token-census.sh` | `bash tests/scripts/test-git-data-root-token-census.sh`
     26. `harness-parity-tree` | `bun` | `plugins/soleur/test/harness-parity-tree.test.ts` | `bun test plugins/soleur/test/harness-parity-tree.test.ts`

2. **Create `scripts/run-list-tests.sh`** (`chmod +x`, `#!/usr/bin/env bash`, `set -uo pipefail`):
   - **CLI flags:**
     - `--print-rows`: validate registry & print each data row (`id\tkind\tsuite_path\tcommand`) without executing suites, exit 0 (or 2 if registry malformed).
     - `--tree <abs-dir>`: override target repository tree `TOP` (must be absolute `/*` and an existing directory; canonicalized via `cd -P "$ARG" && pwd -P`; invalid/missing -> print `LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=<arg> reason=bad-tree` and exit 2). Default `TOP` derives from `BASH_SOURCE[0]` (`SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"`; `SCRIPT_TOP="$(cd "$SCRIPT_DIR/.." && pwd -P)"`; `TOP="$SCRIPT_TOP"`).
     - Unknown arg -> print `LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=${TOP:-unresolved} reason=usage` and exit 2.
   - **Registry source:** Read `$SCRIPT_DIR/list-tests-registry.tsv` (caller's trusted registry next to `run-list-tests.sh`, so a `--tree` pointing at a combined queue tree executes only trusted registry entries).
   - **Pre-execution validation (all rows validated before ANY suite runs; any failure exits 2 with `LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=$TOP reason=<r>`):**
     - Registry file exists and is readable (`reason=registry-missing`).
     - Exact first non-empty line header `id\tkind\tsuite_path\tcommand` (`reason=bad-header`).
     - Ignore blank lines and `#` comment lines after header; require `>= 1` data row (`reason=no-rows`).
     - Every row has exactly 4 tab-separated non-empty fields (`reason=malformed-row`).
     - `id` matches `^[A-Za-z0-9_.-]+$` and is unique (`reason=dup-id`).
     - `kind` is in `{vitest, shell, bun, python}` (`reason=bad-kind`).
     - `suite_path` is repo-relative (no leading `/`, no `..` path component), unique (`reason=dup-suite`), does NOT start with `apps/web-platform/infra/` (`reason=infra-excluded`), and exists at `$TOP/$suite_path` (`reason=missing-suite`).
     - For `kind=vitest`: `suite_path` must start with `apps/web-platform/` (`reason=bad-vitest-path`).
     - For non-vitest (`shell`/`bun`/`python`): `command` must match `ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*$'` (`reason=argv-unsafe`).
     - Cross-check against `$TOP/scripts/pre-push-ratchet-lane.sh` (if present): parse `LANE_MEMBERS` array / `--print-members` argv suite paths and reject if any registry `suite_path` duplicates a `LANE_MEMBERS` entry (`reason=lane-duplicate`). (Keep this check fast and read-only by parsing `LANE_MEMBERS` lines directly from `$TOP/scripts/pre-push-ratchet-lane.sh` so no extra subprocess overhead is incurred.)
     - If `vitest` rows count `> 0`: verify `[ -f "$TOP/apps/web-platform/node_modules/vitest/package.json" ]` (`reason=vitest-missing`, exit 2).
   - **Git env scrub:** Immediately before invoking any suite, `unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_PREFIX`.
   - **Execution (no short-circuiting):**
     - Record `t0=$SECONDS`, `ran=0`, `failed=0`.
     - If `VITEST_FILES` is non-empty: strip `apps/web-platform/` prefix from each `suite_path` and run ONE batched `(cd "$TOP/apps/web-platform" && bunx vitest run "${VITEST_REL[@]}") < /dev/null` (`vrc=$?`). Emit `LIST_TEST id=vitest-batch kind=vitest verdict=PASS|RED rc=$vrc` (or per-entry/batch status — specifically emit `LIST_TEST id=vitest-batch kind=vitest verdict=PASS|RED rc=$vrc` when batched, OR emit one `LIST_TEST id=<id> kind=vitest ...` if parsed; wait: to keep per-row output crisp and truthful without falsely attributing a batch failure to every passing file, emit `LIST_TEST id=vitest-batch kind=vitest verdict=PASS|RED rc=$vrc` for the batched vitest group with `ran=$((ran + ${#VITEST_REL[@]}))` and `failed=$((failed + (vrc != 0 ? 1 : 0)))` — and when `vrc != 0`, `vitest`'s own output already prints the exact failing test file(s) and assertion!).
     - For each non-vitest row (`shell`, `bun`, `python`) sequentially: `read -r -a args <<<"$cmd"`, `(cd "$TOP" && "${args[@]}" < /dev/null)`, capture `rc=$?`, emit `LIST_TEST id=$id kind=$kind verdict=PASS|RED rc=$rc`, increment `ran` (and `failed` when `rc != 0`).
     - Emit terminal line to stdout: `LIST_TESTS verdict=PASS|RED ran=$ran failed=$failed seconds=$((SECONDS - t0)) tree=$TOP`.
     - Exit `0` when `failed == 0`, `1` when `failed > 0`.

### Phase 2: Opt-In Combined-Tree Check in `plugins/soleur/scripts/queue-ahead-conflicts.sh`

1. **CLI & `--help`:**
   - Accept optional `--check-list-tests` alongside `<pr-number>` and optional `--head <sha>` in any order after `<pr-number>` (reject duplicate flags or unknown flags with `whole usage`).
   - Flagless invocations (`CHECK_LIST_TESTS=0`) skip the combined-tree step completely and remain 100% read-only (identical stdout and exit codes to today).
2. **GraphQL & jq update:**
   - Query: `nodes{position estimatedTimeToMerge pullRequest{number headRefOid isCrossRepository}}`.
   - `rows_jq`: add 5th TSV column `(if .pullRequest.isCrossRepository == false then "false" elif .pullRequest.isCrossRepository == true then "true" else "-" end)`.
   - Shape check accepts `false|true|-` for column 5; store `poss+=("$f2")` and `cross+=("$f5")` per ahead entry. Track `entry_blocked[$i]=1` when `classify` prints `blocked`.
3. **Cumulative combined-tree list-test phase (runs ONLY when `CHECK_LIST_TESTS == 1` AND pairwise verdict is `clean`):**
   - Collect indices of ahead entries that are NOT `blocked`.
   - If zero non-blocked ahead entries exist: exit 0 with `queue-ahead: state=clean pr=$PR listed=$listed checked=$checked`.
   - Sort non-blocked ahead entry indices by `position` ascending (numeric `10#`), tie-breaking by PR `number` ascending.
   - Partition into `eligible` (`cross[$i] == "false"`) vs skipped forks (any other value -> print `list-tests skipped-fork ahead=#<n>`).
   - If `eligible` is empty (all non-blocked ahead entries were forks/unknown-repo):
     print `queue-ahead: state=unknown pr=$PR reason=list-tests-all-forks listed=$listed checked=$checked` and exit 2.
   - Build cumulative combined tree in `$ISO`:
     - Start `acc="$base_oid"`.
     - For each eligible ahead `oid` in ascending position order, then finally `$ours`:
       - Run `out="$(iso merge-tree --write-tree --name-only --no-messages "$acc" "$oid")"` (`rc=$?`).
       - `tree="${out%%$'\n'*}"`.
       - If `! is_oid "$tree" || (( rc > 1 ))`: print `list-tests-skipped reason=combined-unreadable` and `queue-ahead: state=unknown pr=$PR reason=list-tests-combined-unreadable listed=$listed checked=$checked`, exit 2.
       - If `(( rc == 1 ))`: extract filenames from `out`, print `conflict combined files=${files:--}` and `queue-ahead: state=conflict pr=$PR listed=$listed checked=$checked`, exit 1.
       - Create synthetic merge commit in `$ISO` so the next `merge-tree` uses exact ancestry: `acc="$(iso commit-tree "$tree" -p "$acc" -p "$oid" -m "combined")"` (on error -> `list-tests-skipped reason=combined-unreadable`, exit 2).
   - Verify caller's trusted runner exists at `CALLER_TOP="$(git rev-parse --show-toplevel)"` -> `RUNNER="$CALLER_TOP/scripts/run-list-tests.sh"`. If absent: print `list-tests-skipped reason=runner-missing` and `queue-ahead: state=unknown pr=$PR reason=list-tests-runner-missing listed=$listed checked=$checked`, exit 2.
   - Materialize throwaway real git repo `COMBINED_WT="$(mktemp -d 2>/dev/null)"`, `chmod 700 "$COMBINED_WT"`, registered in `trap 'rm -rf "$ISO" "${COMBINED_WT:-}"' EXIT`:
     - `env -i PATH="$PATH" LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -C "$COMBINED_WT" init -q --template= --object-format="$(git rev-parse --show-object-format)"`
     - Write both `$ISO/objects` and caller's `git rev-parse --path-format=absolute --git-path objects` to `$COMBINED_WT/.git/objects/info/alternates`.
     - `git -C "$COMBINED_WT" update-ref HEAD "$acc"`
     - `git -C "$COMBINED_WT" read-tree "$tree"`
     - `git -C "$COMBINED_WT" checkout-index -a -f`
     - If `[ -d "$CALLER_TOP/apps/web-platform/node_modules" ] && [ -d "$COMBINED_WT/apps/web-platform" ]`:
       `ln -s "$CALLER_TOP/apps/web-platform/node_modules" "$COMBINED_WT/apps/web-platform/node_modules"`.
   - Run caller's trusted runner ONCE under `timeout -k 5 180` (or `gtimeout -k 5 180`), capturing output to `$ISO/lt.out` (`</dev/null`):
     - `rc == 0`: print `queue-ahead: state=clean pr=$PR listed=$listed checked=$checked`, exit 0.
     - `rc == 1`: join eligible ahead PR numbers as `#n1,#n2...` and print `list-tests-fail ahead=<list>` then `queue-ahead: state=list-tests-fail pr=$PR listed=$listed checked=$checked`, exit 1.
     - `rc == 124 || rc == 137`: print `list-tests-skipped reason=timeout` then `queue-ahead: state=unknown pr=$PR reason=list-tests-timeout listed=$listed checked=$checked`, exit 2.
     - Any other `rc` (including `2`): extract sanitized `reason=` from `$ISO/lt.out` (default `runner-error`), print `list-tests-skipped reason=<r>` then `queue-ahead: state=unknown pr=$PR reason=list-tests-<r> listed=$listed checked=$checked`, exit 2.

### Phase 3: Enforcement Points (Before Ready, After Every Merge of Main, Pre-Arm) and Review Guidance

1. **Before ready (`plugins/soleur/skills/ship/references/ready-run-wait.md`):**
   - Inside `<!-- ready-repo-guards:start -->`:
     - Narrow `(cd apps/web-platform && { [ -f node_modules/vitest/package.json ] || npm ci --ignore-scripts; } && bunx vitest run test/repo-wide-containment.test.ts test/plugin-root-anchoring.test.ts)` to `test/plugin-root-anchoring.test.ts` only.
     - Add indented `  bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"`.
     - Keep `  (cd "$(git rev-parse --show-toplevel)" && { [ ! -f plugins/soleur/test/harness-parity-tree.test.ts ] || bun test plugins/soleur/test/harness-parity-tree.test.ts; })` byte-identical (`G-A2`).
   - Add `G-A3` + `GM20`–`GM22` to `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` and bump `FLOOR` to `239`.
2. **Pre-arm standalone `--check-list-tests` wiring:**
   - `plugins/soleur/skills/ship/SKILL.md` line 2190: append ` --check-list-tests` (+19 B -> 90 B headroom under ceiling; verify with `lint-skill-body-budget.py`). Leave line 2346 Phase 7 poll `qa_run()` flagless.
   - `plugins/soleur/skills/merge-pr/SKILL.md` line 346: append ` --check-list-tests`. Leave line 499 Phase 5.2 poll `qa_run()` flagless.
   - `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` line 40: append ` --check-list-tests`, document `list-tests-fail`, `list-tests skipped-fork`, `list-tests-all-forks`, `list-tests-skipped`, and update the "Not seen" paragraph.
3. **After every merge of main:**
   - `plugins/soleur/skills/merge-pr/SKILL.md`: Phase 2 (after clean `git merge origin/main`, before Phase 4) and Phase 3 (§3.4, after `git commit -m "merge: resolve conflicts with origin/main"`, before Phase 4) add `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"`.
   - `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`: "Recover" step 2 and "Queued and projected to conflict with main" step 3 add `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` after `git merge origin/main` and before pushing.
   - `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`: around line 208 add `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` after every `git merge origin/main`.
4. **Review guidance (Requirement 4):**
   - Add concise bullet to `plugins/soleur/agents/engineering/review/architecture-strategist.md` and `plugins/soleur/agents/engineering/review/test-design-reviewer.md` (and cross-reference in `risk-tier-and-fix-rounds.md`): whenever a PR adds a new central-list test (a test maintaining a central hardcoded list/table of files or sites), ask whether a marker inside each listed file itself could replace the central list. Never edit `review/SKILL.md`.

### Phase 4: Unit Tests, Real E2E Tests, Queue-Ahead Tests, and CI Registration

1. **Create `scripts/run-list-tests.test.sh`** (deps-free, `want_scripts`):
   - Instrument self-test + `assert_fixture_dir` + `git_fixture_env` + `EXIT` trap cleanup + `FLOOR`.
   - Live registry assertions: exact header, `>= 26` rows, unique `id`, unique `suite_path`, every `suite_path` exists, zero `apps/web-platform/infra/` paths, zero overlap with `LANE_MEMBERS`, every non-vitest `command` passes `ARGV_SAFE_RE`, `--print-rows` prints all rows and exits 0.
   - Behavioral & refusal rows (in scratch copies with stubbed `bunx`/`bash` so zero `node_modules` dependency):
     - Bad header -> exit 2 `reason=bad-header`.
     - Duplicate `id` -> exit 2 `reason=dup-id`.
     - Duplicate `suite_path` -> exit 2 `reason=dup-suite`.
     - `apps/web-platform/infra/` row -> exit 2 `reason=infra-excluded`.
     - `LANE_MEMBERS` duplicate row -> exit 2 `reason=lane-duplicate`.
     - Missing suite file -> exit 2 `reason=missing-suite`.
     - Unsafe argv (`;`, `||`, leading `FOO=1`) -> exit 2 `reason=argv-unsafe`, zero suites executed.
     - Bad `--tree` (relative path or nonexistent dir) -> exit 2 `reason=bad-tree`.
     - Missing `apps/web-platform/node_modules/vitest/package.json` -> exit 2 `reason=vitest-missing`.
     - Single batched `bunx vitest run` invocation receiving all vitest files in one argv (verified by stub call-count log == 1 and exact file list).
     - Non-short-circuiting: vitest fails AND first shell fails -> remaining shell/bun rows STILL execute, terminal line reports `verdict=RED`, exit 1.
     - Inherited git-location env vars (`GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_COMMON_DIR`, `GIT_OBJECT_DIRECTORY`, `GIT_ALTERNATE_OBJECT_DIRECTORIES`, `GIT_NAMESPACE`, `GIT_PREFIX`) are scrubbed before any suite runs (stub verifies all unset).
2. **Create `apps/web-platform/test/run-list-tests-e2e.test.sh`** (real E2E, `want_webplat` with `VITEST_SHARD == 1/*` first-shard gate):
   - Instrument self-test + `assert_fixture_dir` + `git_fixture_env` + `EXIT` trap cleanup + `FLOOR`.
   - Materializes ONE throwaway git repo copy of `HEAD` (`git archive HEAD | tar -x -C "$SCRATCH"`, `git -C "$SCRATCH" init -q`, `git -C "$SCRATCH" add -A`, `git -C "$SCRATCH" commit -q -m base`, `ln -s "$REPO_ROOT/apps/web-platform/node_modules" "$SCRATCH/apps/web-platform/node_modules"`).
   - **Row 1 (MUST FAIL):** Add `$SCRATCH/apps/web-platform/server/__list_test_probe_bwrap.ts` containing `export const PROBE = "/usr/bin/bwrap";\n`, run REAL `bash "$REPO_ROOT/scripts/run-list-tests.sh" --tree "$SCRATCH"`: assert exit `1`, output contains `unexpected bwrap site in server/__list_test_probe_bwrap.ts` (from `c4-render-argv-fixture.test.ts`), and terminal line matches `^LIST_TESTS verdict=RED `.
   - **Row 2 (MUST PASS):** Remove `__list_test_probe_bwrap.ts`, add `$SCRATCH/apps/web-platform/server/__list_test_probe_ordinary.ts` containing `export const PROBE_ORDINARY = 42;\n`, run REAL `bash "$REPO_ROOT/scripts/run-list-tests.sh" --tree "$SCRATCH"`: assert exit `0` and terminal line matches `^LIST_TESTS verdict=PASS `.
3. **Extend `plugins/soleur/scripts/queue-ahead-conflicts.test.sh`:**
   - Update stub `gh` and `api()` for `isCrossRepository` (default `false`, optional per-entry override `true`/`null`/`absent`).
   - Add `--check-list-tests` rows: clean combined tree (asserting runner received `--tree` containing BOTH ahead PR's file AND ours' file, plus symlinked `node_modules`), `list-tests-fail` (exit 1, `list-tests-fail ahead=#12` + `state=list-tests-fail`), `skipped-fork` alongside clean same-repo PR (runs on clean same-repo PR only, skips fork), `all-forks` (`state=unknown reason=list-tests-all-forks`, exit 2), `null`/absent `isCrossRepository` treated as fork-skip, cumulative 3-way combined conflict (`conflict combined files=...` + `state=conflict`, exit 1), runner timeout (`list-tests-skipped reason=timeout` + `state=unknown reason=list-tests-timeout`, exit 2), runner missing (`list-tests-skipped reason=runner-missing`, exit 2), runner exit 2 (`list-tests-skipped reason=...`, exit 2), flagless run ignores `isCrossRepository: true` and never calls runner. Update `_min_cases` floor.
4. **CI & affected-path registration:**
   - Register `scripts/run-list-tests.test.sh` in `scripts/test-all.sh` (`want_scripts`) and `apps/web-platform/test/run-list-tests-e2e.test.sh` in `scripts/test-all.sh` (`want_webplat`, `VITEST_SHARD == 1/*`).
   - Classify both in `scripts/lib/test-affected-paths.sh`.
   - Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` for `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
   - Verify `bash scripts/lint-orphan-test-suites.sh`, `bash plugins/soleur/test/scripts-shard-totality.test.sh`, `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh`, `bash plugins/soleur/scripts/queue-ahead-conflicts.test.sh`, `bash scripts/run-list-tests.test.sh`, `bash apps/web-platform/test/run-list-tests-e2e.test.sh`, `bun test plugins/soleur/test/harness-parity-tree.test.ts`, `python3 scripts/lint-skill-body-budget.py --base origin/main`, and `bash plugins/soleur/test/arm-check-sites.test.sh`.

## Domain Review

- **Engineering (CTO):** All 4 architectural/implementation forks (registry format & membership, `--check-list-tests` cumulative tree & fork safety, enforcement sites & fence pinning, split unit/E2E test design & shard placement) were ruled by the CTO agent on 2027-01-02 and persisted in `knowledge-base/project/specs/feat-one-shot-14839-06-list-tests/decision-challenges.md`.
- **Product / UX:** `NONE` — no user-facing UI, API, or customer workflow files are created or modified (all paths are internal scripts, test suites, and Soleur plugin skills/agents).

## User-Brand Impact

- **Target user impact:** Indirect positive reliability improvement — catching central-list test failures before `gh pr ready` and before arming auto-merge prevents avoidable merge-queue dequeues and speeds up landing customer-facing fixes without introducing any customer-visible behavior change.
- **Brand survival threshold:** `none`
- `threshold: none, reason: Internal developer workflow, test registry, and pre-ready/merge-queue verification scripts only; zero production runtime, auth, payment, or customer data paths are touched.`

## Observability

```yaml
liveness_signal:
  what: "scripts/run-list-tests.sh terminal verdict line (`LIST_TESTS verdict=PASS|RED ran=<n> failed=<f> seconds=<s> tree=<top>`) and queue-ahead-conflicts.sh terminal verdict line (`queue-ahead: state=<clean|conflict|list-tests-fail|unknown|no-queue> ...`)"
  where: "stdout of pre-ready ready-repo-guards, post-merge invocations, and pre-arm queue-ahead checks"
error_reporting:
  mechanism: "Structured stdout lines (`LIST_TEST id=<id> kind=<k> verdict=PASS|RED rc=<rc>`, `LIST_TESTS verdict=RED ... reason=<r>`, `list-tests-fail ahead=#...`, `list-tests-skipped reason=<r>`) with deterministic exit codes (0 pass, 1 red/conflict/list-tests-fail, 2 unmeasured/malformed/timeout)"
  severity_routing: "Exit 1 or 2 blocks `gh pr ready` and surfaces actionable failures before arming auto-merge; zero silent fallbacks"
failure_modes:
  - "Malformed TSV, duplicate id/suite_path, infra path, LANE_MEMBERS dupe, unsafe argv, bad --tree, or missing vitest/package.json -> exit 2 with explicit `reason=` before running any suite"
  - "Fork or missing `isCrossRepository` ahead PR under `--check-list-tests` -> skipped (`list-tests skipped-fork ahead=#<n>`); all forks -> `state=unknown reason=list-tests-all-forks` (exit 2)"
  - "Runner timeout (>180s) or missing runner under `--check-list-tests` -> `list-tests-skipped reason=timeout|runner-missing` and `state=unknown` (exit 2)"
logs:
  format: "Line-oriented key=value records on stdout (`LIST_TEST ...`, `LIST_TESTS ...`, `list-tests-fail ...`, `list-tests-skipped ...`, `queue-ahead: ...`); raw suite diagnostics emitted directly by `run-list-tests.sh` and captured inside temp dir by `queue-ahead-conflicts.sh` so stdout contracts remain parseable"
discoverability_test:
  command: "bash scripts/run-list-tests.sh --print-rows"
  expected_output: "c4-render-argv-fixture"
```

## Guard Contract

### Guard 1 — Central-list registry & runner integrity (`scripts/run-list-tests.sh` + `scripts/run-list-tests.test.sh`)

**Property.** `scripts/run-list-tests.sh` executes every registered central-list test against the target tree (batching all `vitest` entries in one `bunx vitest run` and running non-vitest entries sequentially with `< /dev/null` without short-circuiting) only after validating the TSV header, uniqueness, file existence, zero `apps/web-platform/infra/` entries, zero `LANE_MEMBERS` duplicates, argv allowlist on non-vitest commands, git-location env scrubbing, and `vitest/package.json` presence; any invariant breach exits 2 with zero suites executed.

**Assembly.** The full TSV table `scripts/list-tests-registry.tsv` read via `scripts/run-list-tests.sh`'s pre-execution validation loop (before any dispatch arm), cross-checked against `LANE_MEMBERS` in `scripts/pre-push-ratchet-lane.sh`, the target `$TOP` filesystem tree, and the `ARGV_SAFE_RE` allowlist; every dispatch path (`vitest` batch and non-vitest sequential loop) passes through the git-env scrub block.

**Threat model.** Accidental drift (stale/duplicate registry rows, infra suite accidentally added, `LANE_MEMBERS` duplication, missing `node_modules`, inherited hook `GIT_DIR` tripping vitest) plus unsafe shell metacharacter injection in non-vitest command strings. Residual: a new central-list test added to the repo without adding a row to `scripts/list-tests-registry.tsv` is caught at review time by Requirement 4's reviewer prompt rather than by static discovery.

**Mutation matrix**

| # | Mutation | Expected RED row |
|---|---|---|
| 1 | Add a row pointing under `apps/web-platform/infra/` to the registry | `scripts/run-list-tests.test.sh` infra-exclusion row exits 2 (`reason=infra-excluded`) |
| 2 | Inject `; true` or `FOO=1 ` into a non-vitest row's `command` column | `scripts/run-list-tests.test.sh` argv-allowlist row exits 2 (`reason=argv-unsafe`), 0 suites ran |
| 3 | Drop the git-location `unset` block before suite dispatch | `scripts/run-list-tests.test.sh` git-env-scrub row goes RED (stub sees leaked `GIT_DIR`) |
| 4 | Short-circuit the loop (`break`) after the first red suite | `scripts/run-list-tests.test.sh` non-short-circuit row goes RED (later suite never ran) |
| 5 | Invoke `bunx vitest run` once per vitest row instead of one batch | `scripts/run-list-tests.test.sh` single-batch row goes RED (stub call count > 1) |

### Guard 2 — Pre-ready `ready-repo-guards` wiring (`plugins/soleur/test/ready-ratchet-lane-fence.test.sh` `G-A3`)

**Property.** `plugins/soleur/skills/ship/references/ready-run-wait.md`'s `<!-- ready-repo-guards:start -->` block invokes `bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` exactly once on a non-comment line, keeps `harness-parity-tree.test.ts` (`G-A2`), and does not duplicate `test/repo-wide-containment.test.ts` on the vitest line.

**Assembly.** The verbatim marker-delimited `<!-- ready-repo-guards:start -->` .. `<!-- ready-repo-guards:end -->` fence extracted from `plugins/soleur/skills/ship/references/ready-run-wait.md`, comment-stripped, and verified by `G-A1`, `G-A2`, `G-A3`, and `G-W1` in `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`.

**Threat model.** Accidental drift (someone deleting, commenting out, or repointing the `run-list-tests.sh` line at `${CLAUDE_PLUGIN_ROOT}` or a CWD-relative path, or re-adding `repo-wide-containment.test.ts` redundantly). Residual: prose edits outside the fenced block are not gated by `G-A3`.

**Mutation matrix**

| # | Mutation | Expected RED row |
|---|---|---|
| 1 | Delete the `scripts/run-list-tests.sh` line from `ready-repo-guards` | `GM20` -> RED on `G-A3` |
| 2 | Comment out the `scripts/run-list-tests.sh` line (`# bash ...`) | `GM21` -> RED on `G-A3` |
| 3 | Repoint the line to `${CLAUDE_PLUGIN_ROOT}` or CWD-relative `scripts/run-list-tests.sh` | `GM22` -> RED on `G-A3` |

### Guard 3 — Opt-in combined-tree list-test check & fork isolation (`plugins/soleur/scripts/queue-ahead-conflicts.sh` + `queue-ahead-conflicts.test.sh`)

**Property.** `queue-ahead-conflicts.sh --check-list-tests` executes the caller's trusted `scripts/run-list-tests.sh --tree "$COMBINED_WT"` strictly on same-repo ahead PRs (`isCrossRepository == false`) combined with `base` and `ours` in ascending queue position order inside an isolated `chmod 700` throwaway git repo, never mutating the caller's working tree or executing fork code; flagless calls execute zero list-test code and remain 100% read-only.

**Assembly.** The GraphQL `isCrossRepository` field read in `queue-ahead-conflicts.sh`, its 5-column TSV parser, the `CHECK_LIST_TESTS == 1` branch gated on pairwise `verdict=clean`, the `cross == "false"` filter, the cumulative `iso merge-tree` fold, and the `EXIT`-trapped `$COMBINED_WT` worktree invocation.

**Threat model.** Deliberate evasion (a fork PR or null/missing `isCrossRepository` trying to trigger code execution inside `--check-list-tests`) and accidental drift (running list tests when flagless, combining blocked/out-of-order entries, leaking temp dirs, or misreporting timeout/runner-error as `clean`). Residual: a PR whose base repo has compromised same-repo collaborators is trusted under `isCrossRepository == false` by design (same trust boundary as `merge_group`).

**Mutation matrix**

| # | Mutation | Expected RED row |
|---|---|---|
| 1 | Treat `isCrossRepository: true` or `null` as eligible instead of skipping | `queue-ahead-conflicts.test.sh` `skipped-fork` & `all-forks` rows go RED |
| 2 | Map runner exit `2` or `124` (timeout) to `state=clean` instead of `state=unknown` | `queue-ahead-conflicts.test.sh` runner-timeout & runner-exit-2 rows go RED |
| 3 | Run `run-list-tests.sh` when `--check-list-tests` is NOT passed | `queue-ahead-conflicts.test.sh` flagless read-only row goes RED |
| 4 | Omit ahead PR's tree from `$COMBINED_WT` (check `ours` only) | `queue-ahead-conflicts.test.sh` clean & `list-tests-fail` rows verifying combined tree contents go RED |

### Guard 4 — Real end-to-end central-list detection (`apps/web-platform/test/run-list-tests-e2e.test.sh`)

**Property.** Running real `scripts/run-list-tests.sh --tree "$SCRATCH"` against a real git repo copy of `HEAD` fails (exit 1, `c4-render-argv-fixture.test.ts` reports unexpected bwrap site, `LIST_TESTS verdict=RED`) when a new server file names `/usr/bin/bwrap`, and passes (exit 0, `LIST_TESTS verdict=PASS`) when that file is replaced by an ordinary server file.

**Assembly.** The real `scripts/run-list-tests.sh` + real `scripts/list-tests-registry.tsv` + real `bunx vitest run` + real shell/bun suites executed inside a `git archive HEAD` scratch git repo with symlinked `apps/web-platform/node_modules`, registered in `want_webplat` (`VITEST_SHARD == 1/*`).

**Threat model.** Accidental drift (runner breaks `--tree` path resolution, vitest config fails on symlinked `node_modules`, `c4-render-argv-fixture.test.ts` stops scanning `server/`, or a v1 registry member fails on a clean tree). Residual: exercises one representative failing census (`c4-render-argv-fixture.test.ts`) rather than mutating every single one of the 26 censuses.

**Mutation matrix**

| # | Mutation | Expected RED row |
|---|---|---|
| 1 | `run-list-tests.sh` ignores `--tree` and scans caller's `HEAD` instead | E2E Row 1 (`/usr/bin/bwrap` probe in `$SCRATCH`) exits 0 instead of 1 -> RED |
| 2 | Drop `c4-render-argv-fixture` from `scripts/list-tests-registry.tsv` | E2E Row 1 exits 0 (misses bwrap probe) -> RED |
| 3 | Leave `__list_test_probe_bwrap.ts` in place for Row 2 (non-isolated rows) | E2E Row 2 exits 1 instead of 0 -> RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "(1) dedicated TSV registry + single <2 min group command covering both shell/bun and vitest list tests" | Phase 1: `scripts/list-tests-registry.tsv`, `scripts/run-list-tests.sh` | mapped |
| 2 | "(2) run before ready and after every merge of main" | Phase 3: `ready-run-wait.md`, `ready-ratchet-lane-fence.test.sh`, `merge-pr/SKILL.md`, `merge-queue-dequeue.md`, `risk-tier-and-fix-rounds.md` | mapped |
| 3 | "(3) opt-in `--check-list-tests` cumulative same-repo combined-tree check in `plugins/soleur/scripts/queue-ahead-conflicts.sh` (Proposal 02 step 3)" | Phase 2 & 3: `queue-ahead-conflicts.sh`, `queue-ahead-conflicts.test.sh`, `ship/SKILL.md`, `merge-pr/SKILL.md`, `merge-queue-dequeue.md` | mapped |
| 4 | "(4) review guidance asking whether an in-file marker can replace a central list" | Phase 3: `architecture-strategist.md`, `test-design-reviewer.md`, `risk-tier-and-fix-rounds.md` | mapped |
| 5 | "(5) two required E2E rows (file naming `/usr/bin/bwrap` -> FAIL; ordinary file -> PASS) + deps-free registry/runner unit tests" | Phase 4: `scripts/run-list-tests.test.sh`, `apps/web-platform/test/run-list-tests-e2e.test.sh` | mapped |
| 6 | "Exclude `apps/web-platform/infra/` (`#13898` stays open for infra suites)." | Phase 1 & 4: `reason=infra-excluded` invariant in `run-list-tests.sh` + unit test | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/list-tests-registry.tsv` | "(1) dedicated TSV registry + single <2 min group command covering both shell/bun and vitest list tests" | asked |
| `scripts/run-list-tests.sh` | "(1) dedicated TSV registry + single <2 min group command covering both shell/bun and vitest list tests" | asked |
| `scripts/run-list-tests.test.sh` | "deps-free registry/runner unit tests" | asked |
| `apps/web-platform/test/run-list-tests-e2e.test.sh` | "two required E2E rows (file naming `/usr/bin/bwrap` -> FAIL; ordinary file -> PASS)" | asked |
| `plugins/soleur/scripts/queue-ahead-conflicts.sh` | "opt-in `--check-list-tests` cumulative same-repo combined-tree check in `plugins/soleur/scripts/queue-ahead-conflicts.sh`" | asked |
| `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` | "extend `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` for `isCrossRepository` + `--check-list-tests`" | asked |
| `plugins/soleur/skills/ship/references/ready-run-wait.md` | "(2) run before ready and after every merge of main" | asked |
| `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` | "add `G-A3` + mutation rows in `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` (updating `FLOOR`)" | asked |
| `plugins/soleur/skills/ship/SKILL.md` | "Wire `--check-list-tests` at pre-arm standalone call sites (`ship/SKILL.md`, `merge-pr/SKILL.md`, `merge-queue-dequeue.md`)" | asked |
| `plugins/soleur/skills/merge-pr/SKILL.md` | "(2) run before ready and after every merge of main" & pre-arm `--check-list-tests` | asked |
| `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` | "(2) run before ready and after every merge of main" & pre-arm `--check-list-tests` | asked |
| `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` | "(2) run before ready and after every merge of main" & "(4) review guidance" | asked |
| `plugins/soleur/agents/engineering/review/architecture-strategist.md` | "(4) review guidance asking whether an in-file marker can replace a central list" | asked |
| `plugins/soleur/agents/engineering/review/test-design-reviewer.md` | "(4) review guidance asking whether an in-file marker can replace a central list" | asked |
| `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | "update `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `scripts/lib/test-affected-paths.sh` as needed so `lint-orphan-test-suites.sh` and `scripts-shard-totality.test.sh` stay green" | asked |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `apps/web-platform`
- Planned files: 18 (4 created + 14 edited) | Estimated changed lines: ~750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — all 18 files form one cohesive feature (PR 3 / #15145 for approved proposal 14839-06), staying under all three split thresholds.

## Acceptance Criteria

- [ ] **AC-1 (Registry & Runner):** `scripts/list-tests-registry.tsv` exists with exact header `id\tkind\tsuite_path\tcommand` and the 26 v1 members (22 `vitest`, 3 `shell`, 1 `bun`), zero `apps/web-platform/infra/` rows, and zero `LANE_MEMBERS` duplicates. `bash scripts/run-list-tests.sh` runs all 26 members in `<120s` (measured baseline: 13s), batching all 22 vitest files into ONE `bunx vitest run` invocation, scrubbing git-location env vars, running non-vitest suites with `< /dev/null` without short-circuiting, and printing `LIST_TEST ...` + terminal `LIST_TESTS verdict=PASS ran=26 failed=0 seconds=<s> tree=<top>` (exit 0).
- [ ] **AC-2 (Runner Fail-Closed Validation):** `scripts/run-list-tests.sh` supports `--print-rows` and `--tree <abs-dir>`, and exits `2` before running any suite on malformed header/row, duplicate `id`/`suite_path`, `apps/web-platform/infra/` path, `LANE_MEMBERS` duplicate, missing suite file, unsafe non-vitest argv, invalid `--tree`, or missing `apps/web-platform/node_modules/vitest/package.json`.
- [ ] **AC-3 (Before-Ready Enforcement):** `plugins/soleur/skills/ship/references/ready-run-wait.md` `<!-- ready-repo-guards:start -->` invokes `bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"`, narrows the vitest line to `test/plugin-root-anchoring.test.ts` only, keeps `harness-parity-tree.test.ts` byte-identical (`G-A2`), and passes `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh` including new `G-A3` and mutation rows `GM20`–`GM22` (`FLOOR=239`).
- [ ] **AC-4 (Post-Merge Enforcement):** `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` is wired in `plugins/soleur/skills/merge-pr/SKILL.md` (Phase 2 & Phase 3 §3.4), `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` ("Recover" step 2 & "Queued and projected to conflict with main" step 3), and `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (around line 208). `sync-pr-behind.sh --step` is untouched.
- [ ] **AC-5 (Opt-In `--check-list-tests` in `queue-ahead-conflicts.sh`):** Flagless `queue-ahead-conflicts.sh` stays 100% read-only; `--check-list-tests` requires exact `isCrossRepository == false` (skipping forks with `list-tests skipped-fork ahead=#<n>` and returning `state=unknown reason=list-tests-all-forks` rc 2 when all eligible entries are forks), builds one cumulative combined tree (`base + clean same-repo ahead PRs in ascending position order + ours`) inside a `chmod 700` `EXIT`-trapped throwaway git repo with symlinked `apps/web-platform/node_modules`, runs caller's trusted `scripts/run-list-tests.sh --tree "$COMBINED_WT"` once under `timeout -k 5 180`, and returns exact contracted states (`clean` rc 0, `conflict` rc 1, `list-tests-fail` rc 1, `unknown` rc 2). Pre-arm standalone sites (`ship/SKILL.md` line 2190, `merge-pr/SKILL.md` line 346, `merge-queue-dequeue.md` line 40) pass `--check-list-tests`; Phase 7 poll `qa_run()` stays flagless.
- [ ] **AC-6 (Review Guidance & Skill Budget):** `plugins/soleur/agents/engineering/review/architecture-strategist.md` and `plugins/soleur/agents/engineering/review/test-design-reviewer.md` instruct reviewers to ask whether an in-file marker can replace a newly added central-list test. `plugins/soleur/skills/review/SKILL.md` is untouched; `python3 scripts/lint-skill-body-budget.py --base origin/main` passes with `>= 50` bytes headroom on `ship/SKILL.md` (measured 90 B).
- [ ] **AC-7 (Tests & CI Registration):** `bash scripts/run-list-tests.test.sh` (deps-free, in `want_scripts`), `bash apps/web-platform/test/run-list-tests-e2e.test.sh` (real E2E Row 1 `/usr/bin/bwrap` -> FAIL & Row 2 ordinary file -> PASS, in `want_webplat` with `VITEST_SHARD == 1/*`), `bash plugins/soleur/scripts/queue-ahead-conflicts.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `bash plugins/soleur/test/scripts-shard-totality.test.sh`, `bun test plugins/soleur/test/harness-parity-tree.test.ts`, and `bash plugins/soleur/test/arm-check-sites.test.sh` all pass with exit 0.
