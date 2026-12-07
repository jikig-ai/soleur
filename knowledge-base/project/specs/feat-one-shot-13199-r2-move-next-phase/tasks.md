# Tasks: PR-A for #13199 (M1 comments, #13627 loader shell hardening, #13623-A isolated R2-token project)

Plan: `knowledge-base/project/plans/2026-12-07-fix-loader-shell-launch-hardening-r2-token-project-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-13199-r2-move-next-phase/decision-challenges.md`
lane: cross-domain

## Phase 1: Setup

- [ ] 1.1 Rebase on `origin/main`; re-run `git grep -n "r2-account-tokens:" .github/workflows` (exactly 3 hits)
- [ ] 1.2 Re-read every anchor by content (variables.tf ledger, workspaces-luks-header.tf comment, action.yml run steps, harness `run_loader` / `extract_install` / install-row anchors)

## Phase 2: Core Implementation

- [ ] 2.1 Commit 1 `docs(infra): …`: M1 comments only
  - [ ] 2.1.1 `variables.tf` `cf_api_token_r2` comment: loader / opt-in wording
  - [ ] 2.1.2 `cf_api_token_r2_soleur` ledger: PERMISSION, DELIVERY (3 named jobs), REACH (past tense; #13623, #13626); OWNER/EXPIRY, ONE VALUE TWO NAMES, NO DEFAULT untouched
  - [ ] 2.1.3 `workspaces-luks-header.tf` comment above `cloudflare_r2_bucket.workspaces_luks_header`
  - [ ] 2.1.4 Commit-1 gate by subject: exactly 2 files, >=1 comment line each, 0 non-comment lines; `terraform fmt -check`
- [ ] 2.2 Commit 2a `test(infra-credentials): …`: failing tests
  - [ ] 2.2.1 `RULED_SHELL` single definition; bash >= 4.4 guard
  - [ ] 2.2.2 `parse_loader_shell` (every step with `run`, >=2, same value, fail-closed parse, builtin `bash` expansion) + `shell_argv` (+ `LOADER_SHELL_OVERRIDE`)
  - [ ] 2.2.3 `run_loader` / install row through `shell_argv`; `EXTRA_ENV`, `RUNNER_TEMP`, fd3; `run_siteb` unchanged
  - [ ] 2.2.4 `extract_install` accepts only `RULED_SHELL`; stub `STUB_DOWNLOAD_STDERR`; `leaked` / `leaked_outside_mask`
  - [ ] 2.2.5 Rows S.1, S.2 (command-position), S.3, E1-E7, E9 (printenv), H1, H2, H3, F1
  - [ ] 2.2.6 Mutant battery: mutant 1 (pre-fix), mutant 2 (no `-p`), mutant 3 (`-p` only); `LOADER-LEAK:` / `HARNESS-BLIND:` prefixes
  - [ ] 2.2.7 `.github/actions/shell-launch-smoke/action.yml` + `infra-validation.yml` PR-only job (`permissions: {}`, canary + SHELLOPTS + `BASH_FUNC_smoke_fn%%`, pinned Doppler CLI under fresh HOME, sentinel); paths filter; not in aggregators
  - [ ] 2.2.8 Record the RED list in the commit body (S.1, S.3, extract_install, E1, E3-E7, E9, H1, H2, H3, F1, floor row if it trips)
- [ ] 2.3 Commit 2b `fix(infra-credentials): …`
  - [ ] 2.3.1 Both loader `shell:` -> D1 string; #13627 comment block (census-lexer safe)
  - [ ] 2.3.2 Refuse `DOPPLER_CONFIG_DIR` (`doppler_cli_env_refused`); `HOME="$(mktemp -d …)"` + dir check + `export HOME`
  - [ ] 2.3.3 Tier-B download `2>"${RUNNER_TEMP:-/tmp}/infra-privileged-download.err"`
  - [ ] 2.3.4 Body mutants H1 and 2d; raise `MIN_ASSERTIONS` to measured
  - [ ] 2.3.5 Update `tests/scripts/test-cf-account-migration-scope.sh` to the D1 string
  - [ ] 2.3.6 Runbook residual entry for #13627; file the D3 tracking issue (LD_PRELOAD, PATH, env-only inputs, BASH_FUNC in children, later `doppler run` + `~/.doppler`)
- [ ] 2.4 Commit 3 `feat(infra): …` (#13623-A)
  - [ ] 2.4.1 `apps/web-platform/infra/r2-account-tokens-project.tf`: project `soleur-r2-account-tokens` + env (`slug = "prd"`, `name = "Production"`), both `prevent_destroy`, nothing else
  - [ ] 2.4.2 Two `-target=` lines after `deploy_channel_prd` in `apply-web-platform-infra.yml`; re-measure the size gate
  - [ ] 2.4.3 Census: `G7_PROJECTS`, fixture carrier, G7c/G7e messages from `G7_PROJECTS`, new row G7k + mutants; `CENSUS_ROWS` 56, `MUTANT_FLOOR`, `FLOOR` measured
  - [ ] 2.4.4 Parity: pinned row (job-scoped `-target=`, absent from the 4 sets + audit-pending); `TEST_FLOOR` measured
  - [ ] 2.4.5 ADR-241 amendment-log entry (2026-12-07, #13623-A)

## Phase 3: Testing

- [ ] 3.1 Run the infra-credentials suite, census, parity test, `test-cf-account-migration-scope.sh`, every `git grep -l "actions/infra-credentials"` hit and every `infra-validation.yml` parser hit
- [ ] 3.2 Lints: terraform validate/fmt, `lint-doppler-description-length.py`, `lint-encryption-posture.py`, workflow-size gate, actionlint, `lint-workflow-local-action-checkout.py`
- [ ] 3.3 Smoke job green on the PR head SHA with `SHELL_LAUNCH_SMOKE_OK` (AC2b)
- [ ] 3.4 Pre-merge (ship): #13622 rebase + floor re-measure; registry-dispatch watermark precheck; baselines; project-count halt with positive control in the merge step (O0 pending means stop)
- [ ] 3.5 Post-merge: AC10 (2 named creates only), AC11, AC11b (withheld on a non-opted-in leg), AC12, AC12b (`deliver=false`)
