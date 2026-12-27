---
title: jump-flip-preflight _jump_up_read kex= token parity and zero-credential plan discoverability_test
date: 2026-12-12
category: integration-issues
module: scripts/jump-flip-preflight.sh, scripts/jump-flip-preflight.test.sh
tags: [ssh, kex, preflight, log-parser, bastion, testing, discoverability]
pr: 14028
related: [14023, 12867, 9421, 13763, 13965]
---

# Learning: `jump-flip-preflight` `_jump_up_read` `kex=` token parity and zero-credential plan `discoverability_test`

## Problem

While J-b1 (`#13763`) was in flight, `#13965` added `kex=${JUMP_DIAL_KEX:-unknown}` between `holder=${HOLDER}` and `jump_up_stderr=` in `.github/actions/cf-tunnel-ssh-bridge/action.yml`. `scripts/jump-flip-preflight.sh` `_jump_up_read()` required `holder=[a-z0-9-]+ jump_up_stderr=` to be immediately adjacent, causing live post-merge push-apply run `48905918176` (`ee465b718d`) and downstream J-b2 `--act post-flip` / `--act post-flip-after` checks to report `bad` (`ok holders: none`).

## Solution

1. **Shared producer-strict `kex_opt` in `_jump_up_read()` (`scripts/jump-flip-preflight.sh`):**
   - Pinned `local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'` (matching `scripts/lib/jump-dial.sh` `jump_dial_check()`) and interpolated it identically in both the holder-extraction and timestamp-extraction `grep -aoE` calls strictly before `jump_up_stderr=`.
   - Hardened holder extraction to `sed -nE "s|.* holder=([a-z0-9-]+) ${kex_opt}jump_up_stderr=\$|\1|p"` so unmatched lines fail closed and `/` cannot collide with the delimiter.
   - Left failure diagnostic `seen` unchanged to stay inside `emit()`'s 240-char evidence cap (CTO ruling T2).
2. **Fixture and mutation coverage (`scripts/jump-flip-preflight.test.sh`):**
   - Updated base fixtures (`base_jb1_dispatch`, `base_post_flip`, and U3 `bridge-run` fallback) to live post-`#13965` `kex=` format.
   - Added 45 assertions covering legacy pre-`#13965` lines without `kex=`, bare KEX and `kex=unknown`, multi-attempt retry, same-holder mixed-format dedup, CRLF job logs, `_jump_up_read()` `JU_T`-only drift rows, wrong/mixed-holder evidence, raw ANSI ESC / non-ASCII / pre-stderr CR / boundary rejections, and `jump_up_stderr=` forgery fences; tightened `MIN_CASES` to exact zero-slack `438`.

## Session Errors

1. **Bare line-number citation in new test comment (`CQ-01` P2):** Commit `c6b58aabc3` wrote `+ :621 drift` in `scripts/jump-flip-preflight.test.sh` when `:621` had already shifted to `:625` in the same commit, violating `cq-cite-content-anchor-not-line-number`.
   **Prevention:** Cite `<file> › <symbol>()` (here `_jump_up_read() JU_T drift`) in all new code and test comments; never copy line numbers from plan prose into code comments.
2. **Unnecessary `credentials_required:` waiver in plan `discoverability_test` (`FR-1` P1):** The plan declared `credentials_required:` for a live `gh`/Better Stack invocation, which tripped `BASELINE_DECLARED_PROBES` (`115` vs `116`) in `plugins/soleur/test/preflight-discoverability-test.test.ts` (`CI/test-bun`) because the test recursively walks `knowledge-base/project/plans/` including `archive/`.
   **Prevention:** For scripts with a deterministic zero-credential unit suite (`bash scripts/jump-flip-preflight.test.sh`), use that suite as `discoverability_test.command` with no `credentials_required:` field, and run `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` before opening review whenever a plan carries an `## Observability` block.
3. **`bash -n` syntax check failed on `shopt -s extglob` script:** Running plain `bash -n scripts/jump-flip-preflight.sh` errored on `@(green-test|run-success)` because `extglob` is enabled at runtime inside the script.
   **Prevention:** Run `bash -O extglob -n` when syntax-checking scripts that enable `shopt -s extglob`.
4. **Four-second parallel-session race on `#14023` (`PR #14028` vs `PR #14029`):** Two sessions passed pre-start collision checks within 4 seconds before either created a draft PR or worktree lease.
   **Prevention:** Always run the post-planning collision re-probe and route any simultaneous duplicate PR through `soleur:engineering:cto` (`overlap vehicle` ruling in `decision-challenges.md`) plus prompt push of planning commits so remote state reflects the designated vehicle.
5. **Initial `MIN_CASES` slack (`422` vs actual `432`):** Computing `MIN_CASES` as `old_floor + added_assertions` inherited 10 rows of pre-existing slack from `main` (`383` vs `393`), surfaced immediately by the TDD RED assertion count (`31 of 432 failed`).
   **Prevention:** Always set `MIN_CASES` to the exact measured assertion count from the GREEN run (zero slack) and verify with `scripts/guard-vacuity-floor.test.sh`.

## Prevention

- Keep producer and consumer log grammars anchored on `scripts/lib/jump-dial.sh` `jump_dial_check()` and verify `_jump_up_read()`'s `hs` and `JU_T` regexes share one local variable (`kex_opt`) whenever `.github/actions/cf-tunnel-ssh-bridge/action.yml` changes.
- Verify `preflight-discoverability-test.test.ts` locally whenever adding a plan with `## Observability` before pushing to review.
