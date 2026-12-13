# Tasks: security(infra-credentials): close the loader residual routes (#13696)

**Plan:** `knowledge-base/project/plans/2026-12-12-security-close-loader-residual-routes-plan.md`
**Decisions:** `knowledge-base/project/specs/feat-one-shot-13696-loader-residual-routes/decision-challenges.md`
**Branch:** `feat-one-shot-13696-loader-residual-routes`
**Lane:** `cross-domain` (defaulted; no prior `spec.md`)

## Phase 1: Loader, Smoke & `mint-infra-app-token` Hardening (RED -> GREEN)

- [x] 1.1 Write/update RED tests in `.github/actions/infra-credentials/infra-credentials.test.sh` (AC1, AC2, AC3, AC7)
  - [x] 1.1.1 Update `RULED_SHELL` (L133), `E9_NAMES` (all 3 sites at L1383–1400 with empty `LD_PRELOAD=`/`LD_AUDIT=`/`LD_LIBRARY_PATH=` parent values), `M3_SHELL` (L1822), `M5.<var>` (L1848: 7-row `E1..E9` matrix for original 6 shell-startup vars, `p_e9`-only for the 9 newly added `-u` vars), `G1.5.<var>` (L1944, all 15 vars), and `G1.7` anchor (L1955)
  - [x] 1.1.2 Update `D1–D5` `curl` stub (L2056–2070, L2095–2096) to log raw unmodified `"$@"` FIRST (`DL_ARGV_WANT` asserts leading `-q --proto =https --proto-redir =https`) and then rewrite `=https` to `=http` after `--proto`/`--proto-redir` for the local `127.0.0.1` HTTP server
  - [x] 1.1.3 Add `H2c`/`H2d` deny-by-default `/proc/self/environ` refusal rows (`DOPPLER_DEBUG`, `DOPPLER_NO_CHECK_VERSION`, lowercase `doppler_api_host`, lowercase `doppler_token_tf`, non-identifier `DOPPLER-API-HOST`, `LD_DEBUG`, `GODEBUG`, `SSLKEYLOGFILE`, `HOSTALIASES`, `CURL_CA_BUNDLE`, `OPENSSL_ENGINES`), `DOPPLER_TOKEN_TF` must-PASS row, and update `G2.2d`/`G2.2e.*` mutants (L1910–1913) to target the new `/proc/self/environ` `case` clauses
  - [x] 1.1.4 Add `H5b` Arm 1 (legacy) fd-2 target (`${RUNNER_TEMP}/legacy-hcloud-err.XXXXXX`), post-`EXIT` cleanup check, and `body_mutant` reverting `new_err_file` to bare `mktemp`
  - [x] 1.1.5 Replace `S.2` with quote/continuation/`[[ ]]`/`case`/`<(...)`/`>(...)`/`trap`-aware closed command allow-list (handling `2>&1`, nested quotes/parens in `"$(...)"`, `VAR=val` prefixes, `ARR=(...)` vs `( cmd )`, whole-body multi-line lexing, indented `<fn>() {`, `$(...)` inside `[[ ... ]]`/`(( ... ))`; strict `doppler` `args[:2]`, `sed` `e`/`w`/`-f`/`--file`/`-i` + clustered short-flag ban, `tar` `--*` & `-I` ban) and wrapper mutant battery (`doppler run -- bash`, `timeout 1 bash`, `nohup sh`, `command bash`, `awk 'BEGIN{system("sh")}'`, `sed 's/a/b/e'`, `sed -f /tmp/x`, `: < <(sh -c true)`, `trap 'sh' EXIT`, `tar --to-command=sh`, `eval`, `exec`, `"$CMD"`)
  - [x] 1.1.6 Extend `S.3` with `S3.exec.*` local behavioral execution (`cp`-based `curl` stub + `#!<real-bash> -p` `doppler` stub + 100% real `jq` — DO NOT stub `jq` per `PJ_TRIPLES=454` — + planted `$HOME/.jq` + Check-4-neutralized negative control + `LOADER_SHELL_OVERRIDE` `xtrace`/`smoke_fn` negative controls + 8 per-check deletion mutants mutating `HOME="$(mktemp -d ...)"` for Check 4 + comment-only mutant)
  - [x] 1.1.7 Update `S.4` (L1629–1650) to glob `*.yml` + `*.yaml`, require `.github/actions/mint-infra-app-token/**` in `shell-launch-smoke.yml` `paths:` (with `S4.paths-mint` mutant), and derive runner labels from `mint-infra-app-token` callers too
- [x] 1.2 Write/update RED tests in `tests/scripts/test-cf-account-migration-scope.sh` (AC1)
  - [x] 1.2.1 Derive `RULED_SHELL` from the real `$ACTION` (`sys.argv[4]`, NEVER mutated `sys.argv[2]`) at L456 and update `drive_row` sed patterns (L610–612) to `/usr/bin/env -u .*`
- [x] 1.3 Write/update RED tests in `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` (AC1, AC4)
  - [x] 1.3.1 Rename stub env vars `DOPPLER_LOG`/`DOPPLER_EXPECT_PROJECT` -> `MINT_DOPPLER_LOG`/`MINT_EXPECT_PROJECT` (L1654–1727) and switch `CBIN/doppler` (L1666) and `CBIN/curl` (L1679) to `#!<bash> -p`
  - [x] 1.3.2 Update `comp.shape:exact` (L1835, passing `$REPO_ROOT/.github/actions/infra-credentials/action.yml` to `shape.py` at BOTH L1841 and L1853) to assert `st.get("shell") == loader_shell` and update `run_comp` (L1701) to execute hermetically via `env -i` under the parsed `shell:` argv with a per-run `RUNNER_TEMP` subdir
  - [x] 1.3.3 Add behavioral tests and mutants: `BASH_ENV`/`SHELLOPTS=xtrace`/`BASH_FUNC_jq%%` inert, `DOPPLER_TOKEN_TF=<standin>` must-PASS, `DOPPLER_API_HOST`/`DOPPLER_DEBUG`/`doppler_token`/`HTTPS_PROXY`/`LD_DEBUG`/`GODEBUG`/`SSLKEYLOGFILE`/`HOSTALIASES`/`CURL_CA_BUNDLE` refused (`verdict=doppler_cli_env_refused`, 0 Doppler calls), planted `$HOME/.jq` isolated BEFORE L93 `jq`, `APP_PEM_FILE`-first `EXIT` trap cleanup of `mint_home`, and unset `RUNNER_TEMP` fail-closed
- [x] 1.4 Implement Phase 1 action & workflow edits (AC1, AC2, AC3, AC4)
  - [x] 1.4.1 Edit `.github/actions/infra-credentials/action.yml`: upgrade both `shell:` lines to `RULED_SHELL`, add `curl -q --proto =https --proto-redir =https` (L201), replace L261–276 with NUL-delimited `/proc/self/environ` deny-by-default refusal (preserving `L1` first 3 code lines, exact-case `DOPPLER_TOKEN_TF_OPT_IN`/`DOPPLER_TOKEN_TF` allow-list, full ADR-280 D6 TLS/DNS/debug + `LD_*` block, `if [[ -n "$set_names" ]]` refusal, and length-capped sanitized key names), parameterize `new_err_file` `<project/config>` and reuse it on Arm 1 (L687, updating L688/L724 to `"$ERR_FILE"`, removing redundant L730 `rm -f`, and preserving L294 `EXIT` trap literal), update header comment
  - [x] 1.4.2 Edit `.github/actions/shell-launch-smoke/action.yml`: upgrade `shell:` to byte-identical `RULED_SHELL` and add `curl -q --proto =https --proto-redir =https` (L44)
  - [x] 1.4.3 Edit `.github/workflows/shell-launch-smoke.yml`: add `.github/actions/mint-infra-app-token/**` to `on.pull_request.paths` (workflow is `pull_request`-only per `S4.on`)
  - [x] 1.4.4 Edit `.github/actions/mint-infra-app-token/action.yml`: upgrade `shell:` (L70) to byte-identical `RULED_SHELL`, hoist `umask 077`, add `unset TMOUT LANGUAGE; export LC_ALL=C`, `/proc/self/environ` deny-by-default refusal (exact-case `DOPPLER_TOKEN`/`DOPPLER_SOURCE`/`DOPPLER_TOKEN_TF` using `continue ;;` — NEVER `: ;;` per `G7f` — plus full ADR-280 D6 TLS/DNS/debug + `LD_*`), fresh `HOME` under `${RUNNER_TEMP:?}` BEFORE L83/L93 `jq`, `${RUNNER_TEMP:?}` on `APP_PEM_FILE`, and unified `EXIT` trap (`APP_PEM_FILE` first, both `|| true`; drop old duplicate L126 trap)
- [x] 1.5 Raise `MIN_ASSERTIONS` to exact measured counts in `infra-credentials.test.sh` and `test-mint-inngest-bootstrap-tag.sh`, and verify Phase 1 suites GREEN
  - [x] 1.5.1 Run `bash .github/actions/infra-credentials/infra-credentials.test.sh` (allow 2400s timeout)
  - [x] 1.5.2 Run `bash tests/scripts/test-cf-account-migration-scope.sh`
  - [x] 1.5.3 Run `bash .github/scripts/test/test-mint-inngest-bootstrap-tag.sh` and `bash .github/scripts/test/test-bump-inngest-bootstrap-pin.sh`
  - [x] 1.5.4 Run `bash tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh`

## Phase 2: Workflow Cleanup & Inline Doppler Tar `unset TAR_OPTIONS` (RED -> GREEN)

- [x] 2.1 Remove redundant `dopplerhq/cli-action@014df23b...` step (`cutover` `[1]`, L146–147) in `.github/workflows/cutover-inngest.yml` and update inline comment (AC5)
- [x] 2.2 Update `.github/workflows/git-data-cutover.yml` (AC5)
  - [x] 2.2.1 Replace `DopplerHQ/cli-action@5351693e...` in `cutover` (`id: doppler`, L203–205) with pinned Doppler CLI 3.75.3 inline tar install renamed to `Install Doppler CLI (pinned)` (preserving `id: doppler`, `curl -q --proto =https --proto-redir =https`, sha256 check, `unset TAR_OPTIONS`), and update `apps/web-platform/infra/git-data-cutover-access.test.sh:2223-2224` (`AC9 pins`: `len(remote) == 4 -> 3`)
  - [x] 2.2.2 Add `unset TAR_OPTIONS` immediately before `tar xzf` in `wipe` (L988), preserving `--connect-timeout 20 --max-time 120`
- [x] 2.3 Add `unset TAR_OPTIONS` immediately before `tar xzf` in all 4 lockstep `doppler_cli` steps (lines 2648, 3276, 4062, 4625) of `.github/workflows/scheduled-terraform-drift.yml` — adding NO `shell:` key and preserving `--connect-timeout 20 --max-time 120` (AC5)
- [x] 2.4 Verify Phase 2 workflow suites GREEN
  - [x] 2.4.1 Run `bash apps/web-platform/infra/cutover-inngest-workflow.test.sh`
  - [x] 2.4.2 Run `bash apps/web-platform/infra/git-data-cutover-access.test.sh` and `bash apps/web-platform/infra/git-data-wipe-access.test.sh`
  - [x] 2.4.3 Run `bash plugins/soleur/test/sole-copy-drift-check.test.sh`, `bash plugins/soleur/test/deploy-channel-absent-check.test.sh`, and `bash plugins/soleur/test/token-drift-workflow-causes.test.sh`

## Phase 3: Census Guards `G8i` (S5) and `G8j` (Tar `TAR_OPTIONS`) + Mutants

- [x] 3.1 Extend `tests/scripts/test-infra-privileged-tier-census.sh` with `_G8StrLoader` duplicate-key rejection, `G8i`, and `G8j` (AC6)
  - [x] 3.1.1 Add duplicate-key-checking `construct_mapping` override on `_G8StrLoader` recording into `parse_err`
  - [x] 3.1.2 Implement `G8i` (S5 3-layer pre-loader allow-list across the exact 27 reviewed steps / 13 jobs listed in the plan extending through broad `mint-infra-app-token` in `apply-github-infra.yml::apply`, static audit of `.github/actions/cf-tunnel-ssh-bridge/action.yml`, `{None, "bash"}` `step.shell` ban, `idx <= last_protected_idx` ADR-280/`NODE_OPTIONS`/`GITHUB_*`/interpreter/git/ssh-aligned env steering ban with per-step `DOPPLER_*` exception map including `("apply-github-infra.yml", "apply", "Verify required secrets present"): {"DOPPLER_TOKEN_CHECK"}` and non-dict fail-closed, `CHECK_GIT=1` exact-set staleness check, `set(g8i_checked_jobs) == set(g1j_loader_jobs)` and `> 0`, `# MAINTAINING G8i:` header + self-guiding diagnostics)
  - [x] 3.1.3 Implement `G8j` (CI-scoped command-position `unset TAR_OPTIONS` immediately before `tar` across Doppler tar extract sites with `TAR_SITES_FLOOR = 8 if CHECK_GIT else 1`, plus compliant Doppler install step in `$FIX/tree/.github/actions/infra-credentials/action.yml`)
  - [x] 3.1.4 Add labeled-cause (`g8_cause`) mutants for every `G8i` and `G8j` clause (per Guard Contract Guards 1 & 2) using single-quoted heredocs + `assert_fixture_dir`, and update `CENSUS_ROWS` (`61 -> 63`), `MUTANT_FLOOR`, and `FLOOR` to exact measured values
- [x] 3.2 Verify `bash tests/scripts/test-infra-privileged-tier-census.sh` GREEN

## Phase 4: ADR-241, Runbook, Follow-Up Issue & Full Verification

- [x] 4.1 Append `2026-12-12 (#13696)` amendment-log entry to `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` preserving all prior dated entries byte-identically (AC8)
- [x] 4.2 Update `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (L972–987) with upgraded `RULED_SHELL`, `G8i`/`G8j`, `mint-infra-app-token` parity, closed residual status, and preserved `soleur:incident` / `breach-register.md` cross-reference (AC8)
- [x] 4.3 File non-gating follow-up GitHub issue (`--milestone "Post-MVP / Later"`) for replacing `DopplerHQ/cli-action` in the 3 narrow non-loader `mint-infra-app-token` callers (`build-inngest-bootstrap-image.yml`, `mint-inngest-bootstrap-tag.yml`, `weakness-miner.yml`) per CTO R4 dissent (AC8)
- [x] 4.4 Verify `apply-web-platform-infra.yml` untouched (`git diff --quiet origin/main...HEAD -- .github/workflows/apply-web-platform-infra.yml`), run meta-guards & affected test battery, and verify live PR smoke (AC8, NFRs)
  - [x] 4.4.1 Run `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `bun test plugins/soleur/test/workflow-file-size.test.ts`, and `bash plugins/soleur/test/c4-count-parity.test.sh`
  - [ ] 4.4.2 Run `scripts/test-all.sh --affected` (with `setsid -w ... </dev/null` for `lint-shell-trace-credential-refusal.test.sh` and `env -u LINES` for `token-sweep-preflight.sh` if triggered)
  - [x] 4.4.3 Run the `## Observability` `discoverability_test.command` and confirm `.github/actions/infra-credentials/action.yml:2`
  - [ ] 4.4.4 Confirm `.github/workflows/shell-launch-smoke.yml` passes GREEN on BOTH `ubuntu-24.04` and `ubuntu-latest` on the PR head SHA before merge
