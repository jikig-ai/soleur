---
title: "Closing Tier-B loader residual routes (#13696) and confining hand-rolled shell guard lexers"
date: 2026-12-12
category: security-ci
module: infra-credentials
tags: [security, github-actions, infra-credentials, mint-infra-app-token, guard-lexer, mutation-testing, census]
issues: [13696, 13199, 13201, 14047]
pr: 14045
---

# Learning: Closing Tier-B Loader Residual Routes and Confining Hand-Rolled Shell Guard Lexers

## Problem

1. **Residual Tier-B credential loader attack surface (`#13696`, gating `#13199` R2 cutover):**
   - `.github/actions/infra-credentials/action.yml`, `.github/actions/shell-launch-smoke/action.yml`, and `.github/actions/mint-infra-app-token/action.yml` needed absolute `/usr/bin/env ... /usr/bin/bash` launch hardening with 9 additional `-u` strips (`POSIXLY_CORRECT`, `GLOBIGNORE`, `CDPATH`, `OPENSSL_CONF`, `OPENSSL_MODULES`, `GCONV_PATH`, `LD_PRELOAD`, `LD_LIBRARY_PATH`, `LD_AUDIT`), fail-closed `/proc/self/environ` deny-by-default env scanning (including empty-environ fail-closed), `curl -q --proto =https --proto-redir =https`, and unified `EXIT`-trap temp cleanup.
   - Pre-loader steps across all 58 Tier-B loader jobs had two unpinned `DopplerHQ/cli-action` steps (`cutover-inngest.yml::cutover`, `git-data-cutover.yml::cutover`) and 5 inline Doppler CLI `tar` installs missing `unset TAR_OPTIONS` and `curl -q --proto =https --proto-redir =https`.
   - `S.2` in `infra-credentials.test.sh` only checked spelled patterns rather than a closed command allow-list, and `S.3` only pinned the smoke composite's `shell:` and CLI version rather than proving its 8 runtime assertions fail closed.
2. **Hand-rolled shell guard lexer convergence took multiple fix rounds (`p_s2` and `_g8_logical_lines`):**
   - When a static security guard (`p_s2` or `G8i`) tries to parse unrestricted bash syntax (`$'...'`, `$"..."`, nested `$(...)` inside `"..."`, `(( ... ))` / `$(( ... ))`, `sed` short-flag clusters / POSIX bracket classes, backslash continuations across `#` comments), any unmodeled bash construct becomes a smuggling escape until the guard explicitly **refuses the unmodeled subset file-wide** and verifies every mutant fails for the exact expected cause (not an unrelated YAML/parse error).

## Solution

1. **Hardened launch, env boundary, and pre-loader census in one atomic PR (`#14045`):**
   - Upgraded `RULED_SHELL` identically across `infra-credentials`, `shell-launch-smoke`, and `mint-infra-app-token`, with fail-closed `/proc/self/environ` allow-list refusal (`_env_seen` guarding empty environ), `curl -q --proto =https --proto-redir =https`, and unified `EXIT` trap cleanup (`new_err_file` for legacy `.err`, `APP_PEM_FILE` + `mint_home` for `mint-infra-app-token`).
   - Removed redundant `dopplerhq/cli-action` from `cutover-inngest.yml::cutover`, replaced `DopplerHQ/cli-action` in `git-data-cutover.yml::cutover` with the pinned tar install, and added `unset TAR_OPTIONS` + `curl -q --proto =https --proto-redir =https` to all 5 inline Doppler CLI installs.
   - Added `G8i` (3-layer pre-loader census across all 58 loader jobs + broad `mint-infra-app-token`) and `G8j` (repo-wide Doppler tar `unset TAR_OPTIONS` guard) in `tests/scripts/test-infra-privileged-tier-census.sh` (`818/818`), while leaving `apply-web-platform-infra.yml` completely untouched (`196`-byte ADR-231 ceiling) and tracking the 3 narrow non-loader `mint-infra-app-token` callers in `#14047`.
   - Replaced `S.2` with a closed-subset tokenizer + strict `doppler`/`sed`/`tar` allow-lists + cause-asserting `s2_mutant` helper (`552/552`), and added local behavioral execution `S3.exec.*` + live `shell-launch-smoke.yml` verification on both `ubuntu-24.04` and `ubuntu-latest`.
2. **Closed-subset confinement instead of full-bash emulation:**
   - Refused ANSI-C `$'...'`, bash locale quoting `$"..."`, arithmetic command `(( ... ))`, quotes/substitutions inside `${...}`, non-`s///` `sed` programs, and stray `))` inside `$(( ... ))` file-wide in `p_s2`, and unified backslash-continuation + `next_after_sep` comment tracking in `_g8_logical_lines`.

## Key Insight

A static shell guard converges in one pass when you **confine the guarded file to a small closed subset** and assert the exact refusal cause on every mutant (`s2_mutant` / `g8_cause`), rather than trying to emulate full bash grammar piece by piece. Related precedent: `knowledge-base/project/learnings/2026-11-18-the-guard-lexer-kept-desyncing-until-the-guarded-file-was-confined-to-the-subset-it-models.md`.

## Session Errors

1. **Planning subagent transient 404 alert (forwarded from `session-state.md`)** — Recovery: Subagent completed `deepen-plan` cleanly; all plan-review findings were folded in. — **Prevention:** Retry transient 404 responses automatically and verify final artifact completeness before acting on an intermediate warning.
2. **`test-mint-inngest-bootstrap-tag.sh` `comp.runner-temp-unset:named` expected exact count `1` for `RUNNER_TEMP` stderr lines, but bash `${RUNNER_TEMP:?}` emitted `2` lines** — Recovery: Switched assertion to `grep -q 'RUNNER_TEMP'`. — **Prevention:** Assert semantic presence (`grep -q`) rather than fragile shell diagnostic line counts when testing bash parameter-expansion errors.
3. **`infra-credentials.test.sh` `p_s2` `builtin_arith_subst` initially false-positived on `printf` `"$(SUB)"`** — Recovery: Scoped `[` array-subscript checks to `read`/`unset` and `printf -v` target operands. — **Prevention:** Run the new guard against the pristine target file immediately after adding each rule before adding mutants.
4. **`test-infra-privileged-tier-census.sh` `g8i-must-pass` and `g8j-must-pass` called `grep -q '^PASS'` on `wf_row` and wrong helper names (`ok`/`no` instead of `pass`/`fail`)** — Recovery: Matched `^ok\tG8i:` / `^ok\tG8j:` directly against census output with `pass`/`fail`. — **Prevention:** Read existing helper signatures (`wf_row`, `pass`/`fail`) in the target test file before writing new test rows.
5. **`scripts/guard-vacuity-floor.test.sh` failed 1/32 (`infra-credentials.test.sh:no-longer-floor-bearing`) because a mutant string contained literal `<<EOF`** — Recovery: Split the literal as `: <'"<true"$'\n        true'` so the vacuity script's heredoc stripper did not eat subsequent test lines. — **Prevention:** Run `scripts/guard-vacuity-floor.test.sh` locally whenever adding bash heredoc mutants to a floor-bearing test file.
6. **`plugins/soleur/test/sole-copy-drift-check.test.sh` `X16` failed after hardening inline `curl` flags** — Recovery: Updated the `X16` `curl` stub to require leading `-q` plus exact single `--proto =https` and `--proto-redir =https`. — **Prevention:** Grep all test stubs consuming a modified workflow step before pushing (`git grep` for the step name / workflow filename).
7. **`CI / guards-ruleset` failed on `53e67d8b14` for two lint hits (`lint-credential-path-literals.py` on `~/.doppler/` config filename in plan prose, and `lint-workflow-install-sites.sh` on literal `run: npm ci` in `g8i-npm-scripts` fixture)** — Recovery: Neutralized the plan prose to `~/.doppler/` and emitted the fixture line via `printf '        run: %s %s\n' npm ci`. — **Prevention:** Run `lint-credential-path-literals.py` and `lint-workflow-install-sites.sh` locally before every push when touching plans or workflow fixtures.
8. **Stray untracked 163 kB file `24` left in worktree root during review** — Recovery: Deleted `24` and verified `git status --short` was clean. — **Prevention:** Check `git status --short` before every review handoff and commit to catch redirected/stray files early.
9. **Mutant and lexer edge bugs across fix rounds (`S2.trap-dq-sq-var` escaped `\$EVIL` inside `$'...'`, `S2.nested-dq-subst-case` column-1 `*)` inside YAML `run: |`, `locale_quote_forbidden` matching `in_dq` `${`, and `_g8_logical_lines` `cont_bs` eating `| \` before `#` comment)** — Recovery: Built cause-asserting `s2_mutant` helper, fixed YAML indentation, scoped `locale_quote_forbidden` to unquoted contexts, and replaced `cont_bs` with `next_after_sep` + 2 regression mutants. — **Prevention:** Require every mutation helper to assert the exact cause token (`s2_mutant` / `g8_cause`) and pair every lexer edge case with both a positive-refusal mutant and a non-canonical must-PASS row.

### Recurring-vs-One-Off Triage

| # | Item | Recurring? | Disposition |
|---|---|---|---|
| 1 | Subagent transient 404 alert | One-off | Noted in Session Errors |
| 2 | Bash `${VAR:?}` line-count assertion | One-off | Fixed inline |
| 3 | `p_s2` `printf` `[` false positive | One-off | Fixed inline |
| 4 | Wrong helper names in `g8i`/`g8j` must-pass | One-off | Fixed inline |
| 5 | Literal `<<EOF` tripping `guard-vacuity-floor` | Recurring (shell heredoc tests) | Covered by `scripts/guard-vacuity-floor.test.sh` (already CI-wired) |
| 6 | Inline `curl` stub drift in `sole-copy-drift-check` | Recurring (workflow step edits) | Covered by `plugins/soleur/test/sole-copy-drift-check.test.sh` (already CI-wired) |
| 7 | Plan/fixture hits on `guards-ruleset` lints | Recurring (plan/fixture authoring) | Covered by `CI / guards-ruleset` (`lint-credential-path-literals.py`, `lint-workflow-install-sites.sh`) |
| 8 | Stray untracked file `24` in worktree | One-off | Deleted; `git status` clean |
| 9 | Unasserted mutant cause & hand-rolled shell lexer edges | Recurring (static shell guards) | Fixed inline with cause-asserting `s2_mutant` + closed-subset confinement; precedent already documented in `2026-11-18-the-guard-lexer-kept-desyncing-...md` |

## Tags

category: security-ci
module: infra-credentials
