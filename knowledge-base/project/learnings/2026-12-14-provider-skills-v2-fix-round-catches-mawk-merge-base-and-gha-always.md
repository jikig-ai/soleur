---
title: "Provider skills v2: fix-round catches for mawk fence regexes, GitHub REST merge-base, GHA always() vacuity, and scanner tamper-test contention"
date: 2026-12-14
category: engineering
module: plugins/soleur/scripts/sync-providers.mjs
tags:
  - provider-skills
  - skill-security-scan
  - github-actions
  - awk-portability
  - fix-round
  - testing
issues:
  - 14066
  - 14094
  - 14067
  - 14151
pr: 14183
---

# Learning: Provider skills v2 — fix-round catches for `mawk` regexes, GitHub REST merge-base, GHA `always()` vacuity, and tamper-test contention

## Problem

While shipping PR `#14183` (combining `#14066` scoped sync diff & `modified_count`, `#14094` lockfile v2 rule+line allowlist pinning & CLO `foreign_license_marker` governance, and `#14067` legal CLI egress disclosures), the Round-1 targeted fix-round caught three subtle regressions introduced by the initial review-fix commit (`0e0ae6f9a9`), and local QA surfaced one test-harness concurrency trap:

1. **`mawk`-incompatible `{3,}` interval quantifier in `check-codeexec.sh`:** Replacing a simple fence matcher with `` /^[[:space:]]*(`{3,}|~{3,})/ `` silently failed open under Debian/Ubuntu's default `mawk` (which treats `{3,}` literally unless GNU `gawk` is active), breaking fence tracking in security scanning on `mawk` hosts.
2. **GitHub REST `pulls/{n}.base.sha` is live `main` tip, not the PR merge-base:** The `PROVIDER_FILTER` 3-way merge in `.github/workflows/scheduled-provider-skills-sync.yml` read `pulls/{n}.base.sha` as the common ancestor. Because GitHub's Pulls API updates `.base.sha` to the target branch's live tip, unrelated commits merged onto `main` after the PR opened looked like PR-side changes; additionally, an empty `base_arg` fell open instead of keeping `main`'s entries.
3. **GitHub Actions `always()` + `outputs.x != '0'` vacuous truth on failed steps:** Writing `if: always() && (steps.check.outputs.updated_count != '0' || steps.check.outputs.blocked_count != '0')` caused blocked-issue and artifact-upload steps to fire when `steps.check` crashed, because unset step outputs evaluate to `""` and `"" != '0'` is `true`.
4. **Concurrent `verify --scan` vs. `skill-security-scan.test.ts` in-place tamper mutation:** `skill-security-scan.test.ts` temporarily mutates `plugins/soleur/skills/skill-security-scan/references/rules/code-exec.yaml` in-place to verify rule-pack tamper detection. Running live `sync-providers.mjs verify --scan` in parallel with that suite produced a transient `high_risk_unparsed_findings` failure.

## Root Cause & Solutions

1. **Keep `awk` patterns POSIX/mawk-safe and test under `gawk --traditional`:** Replaced `{3,}` with `` /^[[:space:]]*(```|~~~)/ `` in `plugins/soleur/skills/skill-security-scan/scripts/check-codeexec.sh` and verified against `gawk --traditional`.
2. **Resolve true merge-base via GitHub Compare API and fail closed:** Queried `repos/.../compare/${main_head_sha}...${remote_sha}` for `.merge_base_commit.sha` in `scheduled-provider-skills-sync.yml`, falling back to keeping `main`'s `providers.lock.json` entries when the merge-base cannot be resolved, and pinned both single-side and both-changed (`p-both-changed`) 3-way merge regressions in `plugins/soleur/test/provider-skills.test.ts`.
3. **Gate post-step GitHub Actions expressions on `steps.<id>.outcome == 'success'`:** Replaced `always()` with `"!cancelled() && steps.check.outcome == 'success' && (...)"` on both the blocked-issue and artifact-upload steps, and asserted the exact condition in `provider-skills.test.ts`.
4. **Serialize tamper-mutating scanner tests against live pack verification:** Run `bun test plugins/soleur/test/skill-security-scan.test.ts` and `node plugins/soleur/scripts/sync-providers.mjs verify --scan` sequentially rather than in parallel within the same worktree.

## Session Errors

1. **`decision-challenges.md` wrapped `Class` column values in backticks (`technical-ruling-gate.sh --branch` failed `bad-class`):**
   - **Prevention:** Write bare enum tokens (`technical`, `product`, `operator (legal-risk)`) without backticks in `decision-challenges.md` tables and run `technical-ruling-gate.sh --branch` immediately after writing the file.
2. **Plan snippet in `check-prompt-injection.sh` emitted blank lines for `phase == "pre"` (`print "" > BODY`) instead of preserving pre-frontmatter content:**
   - **Prevention:** Verify `awk` frontmatter-stripping snippets against a file with no frontmatter (line 1 plain text) before finalizing edits.
3. **Concurrent `sync-providers.mjs verify --scan` and `skill-security-scan.test.ts` raced on `code-exec.yaml` in-place tamper test (`high_risk_unparsed_findings`):**
   - **Prevention:** Never run `skill-security-scan.test.ts` in parallel with live `sync-providers.mjs verify --scan` in the same worktree; run scanner tamper tests and live pack verification sequentially (null guardrail: `none` — test-level temp-dir isolation for the tamper test is optional future cleanup).
4. **Generated `plan.md` and `session-state.md` had 31 `markdownlint` errors (MD022/MD031/MD032/MD038):**
   - **Prevention:** Run `npx --no-install markdownlint-cli2 --fix` on newly authored KB markdown files before committing.
5. **Root `bun test` did not match `apps/web-platform/test/*` Vitest suites:**
   - **Prevention:** Run web-platform legal and server tests from `apps/web-platform` via `npx vitest run <path>` rather than root `bun test`.
6. **Review-fix commit `0e0ae6f9a9` introduced three regressions (`mawk` `{3,}` in `check-codeexec.sh`, `pulls/{n}.base.sha` instead of `.merge_base_commit.sha`, and `always()` + `!= '0'` vacuous truth in `scheduled-provider-skills-sync.yml`):**
   - **Prevention:** Always run a targeted fix-round over review-fix commits; test `awk` edits under `gawk --traditional` / `mawk` without `{m,n}` quantifiers; use GitHub's `compare/...` `.merge_base_commit.sha` for 3-way merges; and gate GHA output checks on `!cancelled() && steps.<id>.outcome == 'success'` rather than `always()` (null guardrail: covered for these paths by new regression assertions in `plugins/soleur/test/provider-skills.test.ts`).
7. **Initial Round-1 test execution hit 4 local test errors (binary-search line index on nested `\\` escapes, missing `computeDaysStale`/`stalenessState` imports, `makeTarGz` vs. `buildTarGz`, and HTTP 500 triggering `ghApiJson` retry instead of HTTP 404):**
   - **Prevention:** Use non-transient HTTP 404 stubs for error-path unit tests, inspect existing helper names in the test file before writing new fixtures, and verify exact line-offset mapping against escaped YAML strings.
8. **`python3 scripts/lint-workflow-errexit-capture.py` exited 2 when passed positional file paths:**
   - **Prevention:** Invoke `python3 scripts/lint-workflow-errexit-capture.py` without positional arguments (it accepts `--root` only).
9. **`bash scripts/test-all.sh --affected --print-selection` waited on an advisory lock held by a sibling worktree:**
   - **Prevention:** Check `bash scripts/test-all.sh --capacity` first and use `battery-owed.sh` / `battery-refusal-wait.sh` when another worktree holds the local test battery lock.
