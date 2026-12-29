# Tasks: #14331 PR A

Plan: `knowledge-base/project/plans/2026-12-28-security-stateless-pr-plan-tier-b-relays-plan.md`. Rulings: `cto-ruling-2026-12-28.md`, `decision-challenges.md`.
Lane: cross-domain. Export `PU_TIERB=0` for every local run. Never run a relay stage, a host replace or a workflow dispatch.

## Phase 0: preconditions

- [x] 0.1 Merge `origin/main`; re-read the file lists of PRs #14800 and #14706
- [x] 0.2 Check the planned files against every `on.push.paths`; no workflow of the plan's "Not started" list may match

## Phase 1: the stateless comparison

- [x] 1.1 Write `apps/web-platform/infra/pr-stateless-plan.test.sh` (Guards 1 and 2), with a `--projection-only` mode; see it fail
- [x] 1.2 Write `scripts/lib/pr-stateless-plan.jq` and `scripts/pr-stateless-plan.sh`
- [x] 1.3 Extend `pr-plan-inert-tfvars.test.sh` (Guard 3), then `tests/pr-plan-inert.tfvars`
- [x] 1.4 Register the projection mode in `scripts/test-all.sh`; add its `DOUBLE_COVERED_ACK` entry; promote the suite in `scripts/guard-vacuity-floor.test.sh`; affected paths

## Phase 2: the workflow

- [x] 2.1 Extend `infra-validation-detect.test.sh` (Guard 4) and `changed-path-readers.test.sh` (deleted root); see them fail
- [x] 2.2 Edit the `dirs` step, the `plan` job, the header comment and `pull_request.paths`
- [x] 2.3 Update the pins in `infra-credentials.test.sh`, `terraform-target-parity.test.ts` and `r2-p4-fence.test.sh`
- [x] 2.4 Correct `apps/factory-orchestrator/infra/.pr-plan-skip` and the comment in `apps/web-platform/infra/main.tf`
- [x] 2.5 Push, then read the `plan` job and its comment on PR #14866 (AC 1). If the root does not plan cold, stop and ask the CTO agent

## Phase 3: the relays

- [x] 3.1 Tests first: both relay suites, `doppler-no-fallback.test.sh`
- [x] 3.2 Flip-read relay: Tier-B read, `tiera_read_check` removed, message and init remedy
- [x] 3.3 `git mv` the write relay; Tier-B read; `env_check`, `doppler_hygiene`, `init_check`, shape check, hash check before the write
- [x] 3.4 Update every reference to the old path; check that `.env` and `bootstrap-runs.jsonl` are git-ignored at the new one

## Phase 4: keyward

- [x] 4.1 Tests first: `admin-cli.test.js`, `account-census.test.js`
- [x] 4.2 Delete `preflightStateCreds`; local pending check; `pinnedEtag`; HELP
- [x] 4.3 Remove the preflight clause from `recoverySteps`, README line 52 and the `RECOVERY` pattern; the rest of the README

## Phase 5: records

- [x] 5.1 ADR-228, ADR-241, ADR-320, ADR-341: dated entries, no status change
- [x] 5.2 `inngest-server.md` and `infra-credential-tiers-8209.md`, including the stale `op=arm` passages and the relay's `.env` record
- [x] 5.3 `inngest-arm-write-token.tf` comments
- [x] 5.4 `model.c4` (three edges) and the regenerated `model.likec4.json`; `c4-count-parity.test.sh`

## Phase 6: verification

- [x] 6.1 Run the suites of AC 3 to AC 9 in separate parts, then the affected gate (15 suites green on `a1b3ce408e`; the 233 infra suites in CI on `554141c5f7`: 232 pass, 1 red that is red on `main`, #14901)
- [x] 6.2 Check AC 10 and AC 11 on the final diff; merge `origin/main` again
- [x] 6.3 PR body: first line names the production apply; Ref, never Closes
- [ ] 6.4 Read the latest drift run (AC 14). Amended by rulings Y1 and Y4: it may list only changes that the push apply does not plan
- [ ] 6.5 After the merge: AC 15 and AC 16 (four lists: the two of AC 16, the other readers of the old pair, the PR B list)

## PR B list (rulings X1 to X3; also posted on #14331, because this folder is archived with PR A)

Checks, fixed by class, at the latest before PR C merges:

- CQ4-1: refuse every `terraform_remote_state` that is not the known `sentry` one: after a comment on its line, after a module file without a final newline, and in a `.tf.json` file of a module.
- CQ4-2, S8: the census resolves a bare `../` in a module from the root, and reports local modules outside `modules/`, roots with only `.tf.json` files, and links below the top level.
- S9, R4-TDR-3: refuse a byte order mark. Whoever raises `TERRAFORM_VERSION` extends the import strip to modules, because newer versions accept import blocks there.
- R4-TDR-1: a row for a changed `named.test.tf.json`.
- Z2: `-u TF_CLI_ARGS_init` in `TF_INIT_FIX` and `tf_output_value` of both relays, with a row that fails without it.
- PAT-12: row lk.2 of the flip-read suite removes the sandbox path before its scan. Do not loosen the pattern.

Wording:

- V-2: the TS18 header says that the credentials step is pinned by a digest; the digest covers its `run` only, and `continue-on-error` can be added unseen.
- CQ4-3: the header of `scripts/pr-stateless-plan.sh` names PATH and the plugin cache as inputs, and exits 78 and 2.
- UI-7: `inngest-server.md`, `Nothing to change for this stage`: cover a repeated exit 3 too.
- AN-13: the keyward `readPin` recovery needs the live ETag, which this refusal does not print; correct the README sentence.
- AN-14, PAT-11: one line in the flip section of `inngest-server.md` with the rule "stop, keep the token, escalate". No relay edit.
- AN-15, Z1: `import_not_stripped` and `unread_tf_json` name the file and the way out; when the side is `base`, a refusal says that this PR may be the repair and that merging it clears it.
- Y6: `inngest-server.md`, one line beside the replace command: one replace for #14331, #14370 and #13778, after section 4 of the design ruling.
- R3-ARCH-1: `inngest-server.md`, "The source key is what every untargeted plan reads" still names infra-validation.

Skill edits from the learning `2026-12-28-the-guard-banned-names-and-the-green-drift-run-was-not-clean.md` (one bullet each, not in PR A because of ruling X4):

- `plan-sharp-edges.md`: run each acceptance criterion's command once while planning; "the drift run is clean" has not been true since October (#10835).
- `ship`: before the merge, search the PR title, body and branch commits for the destroy marker; read a drift run from its log, not from its conclusion.

Conditions: PR B needs its own reading of the drift run (as the amended AC 14) and a 0/0/0 or bucket-only expectation, because its paths start the push apply.
