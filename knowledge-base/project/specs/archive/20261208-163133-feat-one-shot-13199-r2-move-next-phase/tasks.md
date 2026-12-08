# Tasks: PR-A for #13199 (M1 comments, #13627 loader shell hardening, #13623-A isolated R2-token project)

Plan: `knowledge-base/project/plans/2026-12-07-fix-loader-shell-launch-hardening-r2-token-project-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-13199-r2-move-next-phase/decision-challenges.md`
lane: cross-domain

## Phase 1: Setup

- [x] 1.1 Rebase on `origin/main`; re-run `git grep -n "r2-account-tokens:" .github/workflows` (exactly 3 hits)
- [x] 1.2 Re-read every anchor by content (variables.tf ledger, workspaces-luks-header.tf comment, action.yml run steps, harness `run_loader` / `extract_install` / install-row anchors)

## Phase 2: Core Implementation

- [x] 2.1 Commit 1 `docs(infra): …`: M1 comments only
  - [x] 2.1.1 `variables.tf` `cf_api_token_r2` comment: loader / opt-in wording
  - [x] 2.1.2 `cf_api_token_r2_soleur` ledger: PERMISSION, DELIVERY (3 named jobs), REACH (past tense; #13623, #13626); OWNER/EXPIRY, ONE VALUE TWO NAMES, NO DEFAULT untouched
  - [x] 2.1.3 `workspaces-luks-header.tf` comment above `cloudflare_r2_bucket.workspaces_luks_header`
  - [x] 2.1.4 Commit-1 gate by subject: exactly 2 files, >=1 comment line each, 0 non-comment lines; `terraform fmt -check`
- [x] 2.2 Commit 2a `test(infra-credentials): …`: failing tests
  - [x] 2.2.1 `RULED_SHELL` single definition; bash >= 4.4 guard
  - [x] 2.2.2 `parse_loader_shell` (every step with `run`, >=2, same value, fail-closed parse, builtin `bash` expansion) + `shell_argv` (+ `LOADER_SHELL_OVERRIDE`)
  - [x] 2.2.3 `run_loader` / install row through `shell_argv`; `EXTRA_ENV`, `RUNNER_TEMP`, fd3; `run_siteb` unchanged
  - [x] 2.2.4 `extract_install` accepts only `RULED_SHELL`, failing as a named row (no `exit 2`; E/H/F rows run before it); stub `STUB_DOWNLOAD_STDERR`; `leaked` / `leaked_outside_mask`
  - [x] 2.2.5 Rows S.1, S.2 (command-position), S.3, E1-E7, E9 (printenv + `E9_CONTROL`), H1, H2, H2b (proxy/CA names, joined constants), H3 (read-only RUNNER_TEMP), H3b (unset), I1 (`unset TAR_OPTIONS` before `tar`), F1; liveness asserts (rc=0, `source=tier_b`, per-fixture mask line) on every succeeding row
  - [x] 2.2.6 Mutant battery: mutant 1 (pre-fix), mutant 2 (no `-p`), mutant 3 (`-p` only), mutant 5 per name with measured `MUTANT5_RED` literals; `EXPECTED_RED_2A` diffed by the suite; `LOADER-LEAK:` / `HARNESS-BLIND:` prefixes
  - [x] 2.2.7 `.github/actions/shell-launch-smoke/action.yml` + its own PR-only workflow `shell-launch-smoke.yml` (moved from `infra-validation.yml` by the CTO placement ruling) (`permissions: {}`, `persist-credentials: false`; plants canary + SHELLOPTS + `BASH_FUNC_smoke_fn%%` + Doppler CLI config file under `~/.doppler/` + `~/.jq`; plain-bash positive control; pinned CLI under fresh HOME checks api-host default and jq `keys`; sentinel via `printf 'SHELL_LAUNCH_%s_OK\n' SMOKE`)
  - [x] 2.2.8 RED list = `EXPECTED_RED_2A` (S.1, S.3, extract_install, E1, E3-E7, E9, H1, H2, H2b, H3, I1, F1); floor row GREEN; copy into the commit body
- [x] 2.3 Commit 2b `fix(infra-credentials): …`
  - [x] 2.3.1 Both loader `shell:` -> D1 string; #13627 comment block (census-lexer safe)
  - [x] 2.3.2 Refuse `DOPPLER_CONFIG_DIR` + proxy/CA names (D11b S1) via `doppler_cli_env_refused`; `HOME="$(mktemp -d …)" || { verdict=loader_home_unavailable; exit 1; }` then `export HOME`; `unset TAR_OPTIONS` before `tar xzf` (D11b S2)
  - [x] 2.3.3 Tier-B download `2>"${RUNNER_TEMP:-/tmp}/infra-privileged-download.err"`
  - [x] 2.3.4 Body mutants H1, 2d, 2e (per S1 name), 2f (`TAR_OPTIONS`), 2g (bare HOME assignment); raise `MIN_ASSERTIONS` to measured
  - [x] 2.3.5 Update `tests/scripts/test-cf-account-migration-scope.sh` to the D1 string
  - [x] 2.3.6 Runbook residual entry for #13627; file the D3 tracking issue (LD_PRELOAD, PATH + `/usr/bin/env`, env-only inputs, BASH_FUNC in children, later `doppler run` + `~/.doppler`, deny-by-default DOPPLER_*, curl `-q`/`--proto`, `.err` cleanup, bare mktemp; trigger: every pre-loader step runs only allow-listed pinned code)
- [x] 2.4 Commit 3 `feat(infra): …` (#13623-A)
  - [x] 2.4.1 `apps/web-platform/infra/r2-account-tokens-project.tf`: project `soleur-r2-account-tokens` + env (`slug = "prd"`, `name = "Production"`), both `prevent_destroy`, nothing else
  - [x] 2.4.2 Two `-target=` lines after `deploy_channel_prd` in `apply-web-platform-infra.yml`; re-measure the size gate
  - [x] 2.4.3 Census: `G7_PROJECTS`, fixture carrier, G7c/G7e messages from `G7_PROJECTS`, new row G7k + mutants; `CENSUS_ROWS` 56, `MUTANT_FLOOR`, `FLOOR` measured
  - [x] 2.4.4 Parity: pinned row (job-scoped `-target=`, absent from the 4 sets + audit-pending); `TEST_FLOOR` measured
  - [x] 2.4.5 ADR-241 amendment-log entry (2026-12-07, #13623-A)

## Phase 3: Testing

- [ ] 3.1 Run the infra-credentials suite, census, parity test, `test-cf-account-migration-scope.sh`, every `git grep -l "actions/infra-credentials"` hit and every `infra-validation.yml` parser hit
- [ ] 3.2 Lints: terraform validate/fmt, `lint-doppler-description-length.py`, `lint-encryption-posture.py`, workflow-size gate, actionlint, `lint-workflow-local-action-checkout.py`
- [ ] 3.3 Smoke job green on the PR head SHA: positive control passed and `gh run view <id> --log | grep -c SHELL_LAUNCH_SMOKE_OK` = 1 (AC2b)
- [ ] 3.4 Pre-merge (ship): #13622 rebase + floor re-measure; registry-dispatch watermark precheck; baselines; project-count halt with positive control in the merge step (O0 pending means stop); if O0 deleted `example-project`, drop it from the archived P5 bootstrap `# P5-PROJECT-FLOOR` line and re-run `test-cf-old-login-token-remint-bootstrap.sh`
- [ ] 3.5 Post-merge: AC10 (2 named creates only), AC11, AC11b (withheld on a non-opted-in leg), AC12, AC12b (`deliver=false`)
- [ ] 3.6 Post-merge: AC13 (first Inngest watchdog run green with the loader notice; red = revert 2a/2b) and AC14 (no migration PR merges before the first green post-merge release)
- [x] 3.7 Pre-merge: AC15 (#13696 is in #13199's blocked-by list; done 2026-12-08)
