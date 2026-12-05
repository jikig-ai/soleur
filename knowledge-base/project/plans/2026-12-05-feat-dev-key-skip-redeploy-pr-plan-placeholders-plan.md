---
title: "feat(infra): dev-key rotations skip the production redeploy (rotate_ok_no_redeploy); retire the 12846 capture probe; inert deploy-trio inputs for the web-platform PR plan"
type: feat
date: 2026-12-05
slug: feat-dev-key-skip-redeploy-pr-plan-placeholders
branch: feat-one-shot-11927-13461-dev-key-skip-redeploy-plan-placeholders
issue: 11927
closes: [11927, 13461]
priority: p2
domain: engineering
brand_survival_threshold: aggregate pattern
---

# Dev-key rotations skip the production redeploy; retire the 12846 capture probe; inert deploy-trio inputs for the web-platform PR plan

## Overview

One pull request, three independent changes (owner instruction 2026-12-05: "do all three in one PR"). PR body carries
`Closes #11927` and `Closes #13461` (body, not title).

1. **#11927.** `key-rotate.yml` stops redeploying the production web fleet after a rotation of one of the three `soleur/dev`
   keys (`inngest_manual_trigger_secret_dev`, `inngest_signing_key_dev`, `inngest_event_key_dev`). No production container
   reads `soleur/dev`, so the canary-then-prod redeploy gives them no pickup and costs a full release's drain. The design was
   pre-ruled on 2026-12-01 (ADR-317 amendment: a new verdict `rotate_ok_no_redeploy` from a committed per-key column, never a
   dispatch input); the trigger it named is met (run 47554189774, `rotate_ok`, head 65abb56c22, which contains the #13239 fix
   f060db92d4). The remaining sub-forks were ruled by the CTO agent on 2026-12-05 (see `## Decision Record`).
2. **Probe retirement.** `scripts/followthroughs/health-colo-capture-12846.sh` and its suite are deleted with every
   registration its own `# RETIREMENT.` header block lists. Its tracker #13003 closed on PASS on 2026-12-01 (sweeper comment)
   and carries no `follow-through` label.
3. **#13461.** The `plan (apps/web-platform/infra)` job of `infra-validation.yml` fails on every PR with three "No value for
   required variable" errors (measured again 2026-12-05: run 47553048639, job 145777804696, `variables.tf` lines 618/636/692).
   The fix gives that job inert values through a committed `-var-file` fixture in the census-exempt test class rather than
   `TF_VAR_*` lines in the workflow, because the workflow form would add three new `tier-a` keys to the #9294 deploy-trio
   census and turn a required check red (see Research Reconciliation).

## Research Reconciliation — Spec vs. Codebase

| Brief / issue claim | Reality (verified 2026-12-05) | Plan response |
|---|---|---|
| #13461: add the three `TF_VAR_*` placeholders in the Tier-A step next to `TF_VAR_cf_api_token_r2` and to the `--preserve-env=` list | `tests/scripts/test-trio-baseline-census.sh` (#9294 G1) ratchets every (file, name) spelling of the trio family, `TF_VAR_` forms included. `infra-validation.yml` has no rows; it holds a `doppler run` read shape in a job with no literal Tier-B environment, so the new keys would be `tier-a`, admitted only via an `@allow` that already exists at the merge-base (a prior baseline/ADR-241-only PR). The baseline's terminal state is zero `tier-a` rows. | CTO ruling 3B: commit `apps/web-platform/infra/tests/pr-plan-inert.tfvars` (exempt class: `tests` directory segment, no read shape) and pass it with `-var-file` from the plan step's existing `VAR_ARGS`. `-var-file` outranks `TF_VAR_*` from `doppler run`, so no `--preserve-env` change. The workflow diff spells no trio name. |
| #13461 cites `variables.tf` lines 581/587/643 | Now 618/636/692 (same three variables) | Cite by variable name, not line |
| #13461: "the `hooks.json` render into host `user_data` will show a diff on every PR plan" | `hcloud_server.web` has `ignore_changes = [user_data, ssh_keys, image, placement_group_id]` (`server.tf`, resource `hcloud_server.web`); the `deploy_pipeline_fix`, `deploy_pipeline_fix_web2` and `infra_config_handler_bootstrap` triggers hash only `local.hooks_json_keyless` / `local.hooks_json_keyless_empty` (sentinel-keyed renders); the real values reach only provisioner `environment {}` and `remote-exec` inline, which a plan does not diff | No plan-noise note; the PR's own plan run is the evidence (AC-3.2) |
| Brief: "Its tracker closed on PASS on 2026-12-01" | #12846 itself closed 2026-11-25; the follow-through tracker is **#13003**, closed by the sweeper PASS comment 2026-12-01T08:02:09Z, no `follow-through` label | Retirement proceeds; the directive/label item of the RETIREMENT block needs no action |
| CTO 3(ii): "enrol [the new suite] in `scripts/test-all.sh`" | Suites under `apps/web-platform/infra/*.test.sh` are registered by filesystem glob (ADR-252, `apps/web-platform/infra/run-registered-suites.sh` header: "presence IS registration") and sharded by `apps/web-platform/infra/suite-shard-legs.tsv` (`--group infra`) | Follow the repo's registration fact: no `run_suite` line for the new suite; regenerate the **infra** manifest with `--group infra --incremental --write` and the **light** manifest with `--group light --incremental --write` (two invocations; the CTO's "one invocation" assumed a single group) |
| ADR-317 F3: "a dev rotation that skips the redeploy would not exercise the route's last leg" | True, and stays true | Disclosed as a new residual (CTO 1f); the first prd-class rotate after any change to `scripts/key-rotate.sh` or the redeploy job is the leg's first live run at that head |

## Research Insights

**Premise Validation (Phase 0.6).** #11927 OPEN, trigger comment 2026-12-05 confirms run 47554189774 (`rotate_ok`, post-state
`dev: present-changed`, redeploy canary-then-prod green) after plan rehearsal 47553604014 (`plan_ok`,
`rotate_would_refuse=none`); the CTO confirmed f060db92d4 is an ancestor of 65abb56c22. #13461 OPEN; the failure reproduces on
the 2026-12-05 run with exactly the three variables. Follow-through tracker #13003 CLOSED (PASS). Collision pre-check:
`collision-precheck.sh 11927` and `13461` report this PR (#13586) and PR #13540, which only cites #13461 as a blocker of its own
plan AC (it edits `uptime-alerts.tf` and bastion files, not `infra-validation.yml`); the foreign `test-all.sh` processes belong
to other worktrees and are not touched. ADR corpus: the dev-key skip mechanism is the one ADR-317's 2026-12-01 amendment
pre-ruled (not a rejected alternative); the `TF_VAR_` workflow mechanism of #13461 collides with ADR-241's Guard 1a census
(see Reconciliation).

**Property List (Phase 0.6b).**

- P1: a rotation of a `soleur/dev`-only key ends green without dispatching the production fleet redeploy.
- P2: a rotation of any other key still redeploys, and cannot end green without `track.sh` confirming the redeploy.
- P3: a green dev rotation closes the key's earlier open `key-rotate` issues; a mismatched outcome still files an issue.
- P4: the retired probe and every registration of it are gone; no guard or manifest references a missing file.
- P5: the web-platform PR plan job supplies a value for every required variable without reading the real deploy-channel
  credentials, and its plan shows no change caused by those values.
- P6: the inert values can never reach an apply path.

**Cut List (Phase 0.6b).**

- A `skip_redeploy` dispatch input → P1 → cut: ruled never (ADR-317 2026-12-01); the committed column covers P1.
- `--preserve-env=` additions (issue's step 2) → P5 → cut: `-var-file` precedence over `TF_VAR_*` already makes the values win;
  no environment name needed.
- A job-summary "known plan noise" note (issue's fallback) → P5 → cut: no diff exists (Reconciliation row 3).
- Edits to `track.sh`, `inngest-key-rotate.yml`, `scripts/inngest-key-rotate.sh` → none needed (CTO 1g); the redeploy job's
  `if:` already gates on `run_redeploy`.
- Per-key pruning of the guard ladder for dev keys → cut (CTO 1d): the apply is still a Terraform write on the unlocked R2
  backend shared with production.

**Value proposition (Phase 0.6c).** The saving claimed for item 1 is one canary-then-prod redeploy per dev rotation (a
roughly 12 s SIGTERM drain of interactive sessions on both hosts, per #11927, plus the redeploy job's up-to-120-minute budget,
`key-rotate.yml` redeploy `timeout-minutes: 120`). It is not the sole justification: the redeploy delivers no pickup for these
keys (the runbook key table and `kk_consequence` both say no production container reads `soleur/dev`).

**Relevant files (content anchors).**

- `scripts/key-rotate.sh`: `KK_KEYS`, `KK_COPIES`, `KR_VERDICT_TOKENS` (wholesale override, 37 tokens), `kk_cmd_guard`
  (`kr_out run_redeploy`), `kk_cmd_apply` (last lines: "the redeploy leg is next", `KK_ABSENT_ALL` sentence), `kk_degrade`
  (`rotated_redeploy_failed:inngest_*_dev` arm), `kr_cmd_notify` (`rotate_ok` close arm, `wrote` derivation), `kr_out`
  (verdict allowlist through `kr_token_known`), `kr_ok`.
- `.github/workflows/key-rotate.yml`: redeploy job `if:` already requires `needs.guard.outputs.run_redeploy == 'true'`; apply
  job exports `verdict`; notify `if:` runs on `always()` for rotate and receives `EFF_APPLY_VERDICT`, `EFF_RESULT_REDEPLOY`.
- `apps/web-platform/infra/key-rotate-workflow.test.sh`: layer-A evaluator (fixtures `PLAN`, `ROT`, `EGR`; `ROT` uses the dev
  key with `run_redeploy: "true"`), `TOKENS` literal, B22/B22b/B22c (runbook token tables), C0.1 (token count), C2.1/C2.2
  (guard outputs), C4.17 (all-absent sentence), C6.x (redeploy verdict rows on `$DEVK`), C7.16 (notify close), D6.11
  (post-write token count 23).
- `.github/workflows/infra-validation.yml`: plan job → "Terraform plan" step, `VAR_ARGS` array with the `ssh_key_path`
  conditional precedent; `doppler run --preserve-env=...` line (unchanged).
- `apps/web-platform/infra/server.tf`: `local.webhook_hmac_shape_ok` regex `^[A-Za-z0-9._~+/=-]{32,128}$`,
  `webhook_hmac_distinct_ok`, preconditions on `terraform_data.deploy_pipeline_fix` and `hcloud_server.web`.
- `apps/web-platform/infra/variables.tf`: `webhook_deploy_secret`, `webhook_deploy_secret_next` (default `""`),
  `cf_access_client_id`, `cf_access_client_secret` (no defaults, no validation blocks).
- `tests/scripts/test-trio-baseline-census.sh` + `tests/scripts/trio-baseline.tsv`: `@exempt __tests__,fixtures,test,tests;.test.*,.spec.*,.tftest.hcl`; `scripts/key-rotate.sh` has three `sink` rows.
- `scripts/followthroughs/health-colo-capture-12846.sh` `# RETIREMENT.` block; `scripts/test-all.sh` run_suite
  `scripts/health-colo-capture-12846` (+4 comment lines); `scripts/lib/test-affected-paths.sh`
  `AFFECTED_SCRIPTS_HEALTH_COLO_CAPTURE_12846_PATHS` (+2 comment lines); `scripts/suite-shard-legs.tsv` and
  `scripts/suite-durations.tsv` row `scripts/health-colo-capture-12846`; `origin-tls-strict-flip.md` 2026-11-19 addendum
  "Deadline" paragraph.

**External docs (Context7, Terraform).** `TF_VAR_*` environment variables are checked last; `-var`/`-var-file` override them.
Only `terraform.tfvars`, `terraform.tfvars.json` and `*.auto.tfvars(.json)` load automatically, in the root and in a test
directory (`terraform test`), so a plain `tests/pr-plan-inert.tfvars` is read only when named by `-var-file`.

**Institutional learnings applied.**

- `knowledge-base/project/learnings/2026-11-05-an-implicit-success-in-a-job-level-if-stopped-the-apply-jobs-and-the-evaluators-agreed.md` — a skipped need makes an implicit-`success()` job skip; the notify job's `always()` is what keeps it running when redeploy is skipped. Evaluate it in layer A, do not assume.
- `knowledge-base/project/learnings/2026-11-05-an-allow-skipped-needs-allowance-leaked-an-approval-failure-into-three-downstream-write-jobs.md` — a `result == 'skipped'` allowance encodes which path caused the skip; the new notify arm binds the skip to the key column and the apply verdict, not to `skipped` alone.
- `knowledge-base/project/learnings/2026-11-05-a-verdict-named-inside-a-sibling-rows-cell-blinded-the-moved-out-token-control.md` — do not name `rotate_ok_no_redeploy` (backticked) inside another verdict row's cell; refer to it by role.
- `knowledge-base/project/learnings/2026-10-29-a-runbook-failure-table-written-from-the-plan-contradicted-the-script-it-documents.md` — the script's token list is the authority; sweep runbook + ADR together.
- `knowledge-base/project/learnings/2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md` — any added text (fixtures, mutants) is input to the whole-tree census guards; no literal `doppler run` / trio read shape in the new suite.
- `knowledge-base/project/learnings/2026-09-19-a-generated-artifact-in-my-diff-made-every-landing-on-main-a-conflict.md` — regenerate the shard manifests last, after the final sync with `main`.
- `knowledge-base/project/learnings/2026-11-30-my-closed-guards-pinned-counts-and-one-sample-per-axis.md` and `knowledge-base/project/learnings/2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md` — the orphan-suite lint fires on suite add/remove; let CI run it before ready.

**Conventions.** No local test batteries: CI is the gate (session limit). Never read or print a secret, never open a
`doppler.json`, no workflow dispatch or production apply. The shared checkout's gitleaks pre-commit hook is not bypassed.

## Implementation Phases

### Phase 1 — #11927: the committed no-redeploy column (`scripts/key-rotate.sh`)

1. Next to `KK_KEYS`, add `KK_NO_REDEPLOY_KEYS=(inngest_manual_trigger_secret_dev inngest_signing_key_dev inngest_event_key_dev)`
   with a comment citing #11927 / ADR-317 Amendment 2026-12-05 and the invariant ("every member's copies are `soleur/dev` only;
   any key not listed redeploys"), and a helper `kk_no_redeploy() { local k; for k in "${KK_NO_REDEPLOY_KEYS[@]}"; do [[ "$1" == "$k" ]] && return 0; done; return 1; }`.
   Do NOT use a `KK_REDEPLOY_*` name (collides with `KK_REDEPLOY_JOB_S` / `_WAIT_S` / `_POLL_S`).
2. Add `rotate_ok_no_redeploy` to the wholesale `KR_VERDICT_TOKENS` (37 → 38), placed next to `rotate_ok`. Not in
   `kk_prewrite_token`.
3. `kk_cmd_guard`: replace the `run_redeploy` line with: rotate AND NOT `kk_no_redeploy "$key"` → `true`, else `false`; when a
   rotate key is in the column, `kr_summary` one line: "the fleet redeploy is skipped for this key by the committed
   KK_NO_REDEPLOY_KEYS column (no production container reads soleur/dev)".
4. `kk_cmd_apply` (rotate success path, after every post-state check): if `kk_no_redeploy "$key"`, print the 1e recovery line when
   `KK_ABSENT_ALL` is true ("recovery path - no production container reads soleur/dev; developer shells and dev servers pick up
   the new value at their next start; no redeploy runs") and finish with
   `kr_ok rotate_ok_no_redeploy "key=${key}; every copy changed and the copies are equal; no production container reads soleur/dev, so no fleet redeploy runs"`.
   Otherwise keep today's "the redeploy leg is next" and "mandatory and urgent" lines unchanged.
5. `kk_degrade`: delete the unreachable `rotated_redeploy_failed:inngest_*_dev` arm.
6. `kr_cmd_notify`: directly after the key-agnostic `rotate_ok` arm (which stays as is), add
   `if [[ "$ra" == success && "$av" == rotate_ok_no_redeploy && "$rr" == skipped ]] && kk_no_redeploy "$key"; then kk_close_earlier "$key"; return 0; fi`.
   Everything else falls through (a prd key carrying this verdict, or `rr != skipped`, files as today).
7. Header comments only: the usage block of `scripts/key-rotate.sh` and the `THE ORDER` / line-1 comments of
   `.github/workflows/key-rotate.yml` say the redeploy is skipped for the committed `soleur/dev` keys. No logic change in the
   workflow. **No trio-family spelling and no `doppler run|secrets download|substitute` text in either file** (census: their
   rows are `sink` / none).
8. Do not add a refusal inside `kk_cmd_redeploy` for dev keys (the job `if:` is the gate; a dev redeploy is harmless).

### Phase 2 — #11927: suite (`apps/web-platform/infra/key-rotate-workflow.test.sh`), written first (RED before Phase 1 lands)

1. `TOKENS` literal gains `rotate_ok_no_redeploy`; B22b `37` → `38`; C0.1 "37 snake_case tokens" → 38; D6.11 post-write count
   23 → 24 (re-derive from the suite's own definition before editing; do not trust the number).
2. New literal pin of `KK_NO_REDEPLOY_KEYS` (exact three names, in order).
3. New invariant rows: every member is in `KK_KEYS`; every `KK_COPIES` row of every member has project `soleur` and config `dev`;
   every `KK_KEYS` member outside the array gets `run_redeploy=true` from a compliant rotate guard (loop over all four).
4. Layer A: move `ROT` to `inngest_manual_trigger_secret_prd`; add `ROT_DEV` (`key` dev, `run_redeploy: "false"`) and a scenario
   asserting `redeploy` skipped, `clear` skipped, `notify` runs; update `matrix.expected`.
5. C2.1: `$DEVK` rotate → `run_redeploy=false`; add a prd-class twin asserting `true`. C2.2 unchanged.
6. Apply rows: a compliant dev rotate ends `rotate_ok_no_redeploy` exit 0 with `verdict=rotate_ok_no_redeploy` in
   `GITHUB_OUTPUT`; a compliant prd-class rotate prints no green verdict from apply (unchanged). C4.17: the dev all-absent arm
   prints the new recovery line and NOT "old value survives only in running containers"; add a prd-class all-absent twin keeping
   the old sentence.
7. Notify rows: (a) dev key, `apply=success`, `av=rotate_ok_no_redeploy`, `redeploy=skipped` → earlier issues closed, nothing
   created; (b) prd key with the same verdict → files `job_cancelled`; (c) dev key, `rr=failure` with that verdict → files.
8. The C6 redeploy-verdict rows on `$DEVK` stay as they are (the redeploy steps are unchanged).
9. Runbook B22c: the new token appears as a backticked cell in the Refusals/Verdicts tables (Phase 3).

### Phase 3 — #11927: runbook and ADR

`knowledge-base/engineering/operations/runbooks/key-rotation.md`:

- Intro line ("rotates ONE secret per dispatch and then redeploys"): add "except the three `soleur/dev` keys".
- Key table row `inngest_manual_trigger_secret_dev` (and the two "as the dev manual trigger" rows): the rotation ends with the
  new no-redeploy verdict and runs no redeploy.
- Dispatch order step 2: dev keys first as the shakedown of guard, approve, apply, notify and the `ignore_changes` premise; they
  no longer exercise the redeploy leg. New step: the first prd-class rotate after any change to `scripts/key-rotate.sh` or the
  redeploy job is the leg's first live run at that head; make it `inngest_manual_trigger_secret_prd`. This PR is such a change.
- Refusals table: a passing row for `rotate_ok_no_redeploy` right after the `rotate_ok` row (refer to `rotate_ok` by role in the
  new row's cells, never backticked). Update the "three passing verdicts" sentence.
- Verdicts section: "Every verdict except `rotate_ok` and `plan_ok` fails the job" → include the new token; the close sentence
  covers it; "On the all-absent recovery path the redeploy leg is mandatory" → "for every key that redeploys".
- `rotated_redeploy_failed` row: drop "dev keys: none" (unreachable).
- Residuals: replace the #11927 bullet ("it runs anyway because it is the shakedown") with the built state and the new residual:
  "No dev rotation exercises the redeploy leg (#11927); a redeploy regression surfaces first on a prd-class rotate as
  `rotated_redeploy_failed` (new value landed, old containers running). The two queueing unknowns now settle only on prd-class
  redeploy overlaps."

`knowledge-base/engineering/architecture/decisions/ADR-317-...md`: add "Amendment (2026-12-05, Closes #11927). Ruled by CTO
agent." recording the column and its invariant, the token, guard/apply/notify behaviour, the 1e message, the 1f residual and the
trigger evidence (run 47554189774 at 65abb56c22, which contains f060db92d4). Add inline "(see Amendment 2026-12-05)" pointers to
the F3 bullet and to the 2026-12-01 "F3 and #11927" bullet; do not rewrite them. Update the Consequences bullet on the dev
shakedown if it states the redeploy runs. `related:` keeps 11927.

### Phase 4 — Probe retirement

1. `git rm scripts/followthroughs/health-colo-capture-12846.sh scripts/followthroughs/health-colo-capture-12846.test.sh`.
2. `scripts/test-all.sh`: delete the `run_suite "scripts/health-colo-capture-12846"` line and its 4-line `# #12846 ...` comment.
3. `scripts/lib/test-affected-paths.sh`: delete `AFFECTED_SCRIPTS_HEALTH_COLO_CAPTURE_12846_PATHS` and its 2-line comment (keep
   the surrounding blank-line rhythm).
4. `knowledge-base/engineering/operations/runbooks/origin-tls-strict-flip.md` (2026-11-19 addendum, Deadline paragraph):
   replace "The follow-through tracker's probe `scripts/followthroughs/health-colo-capture-12846.sh` closes on that line and nags
   daily until it exists (CTO Q10)." with a past-tense record: the follow-through tracker #13003 closed on PASS on 2026-12-01 and
   its probe has been retired. The rewritten sentence names the tracker and #12846 but not the probe file name (else AC-2.1 stays red). Do not delete the sentence silently.
5. Manifests: see Phase 6 (regenerated, never hand-edited).
6. Re-census: `git grep -n 'health-colo-capture-12846' -- ':!knowledge-base/project/'` returns nothing. Archived plans are not
   touched.

### Phase 5 — #13461: inert `-var-file` for the web-platform PR plan

1. Create `apps/web-platform/infra/tests/pr-plan-inert.tfvars` (not `terraform.tfvars`, not `*.auto.tfvars`, not in the root),
   `terraform fmt`-clean, with a header comment: inert literals for the pull_request plan job only (#13461), never read by an
   apply, the census-exempt placement ruled by the CTO agent 2026-12-05, `-var-file` outranks `doppler run`'s `TF_VAR_*`.
   Values (CTO 3(i)):
   - `webhook_deploy_secret = "0000000000prplaceholder00000000000000000000"` (43 chars, matches the shape regex)
   - `webhook_deploy_secret_next = ""` (pins `webhook_hmac_distinct_ok` by construction)
   - `cf_access_client_id = "00000000000000000000000000000000.placeholder"`
   - `cf_access_client_secret = "0000000000prplaceholder00000000000000000000"`
2. `.github/workflows/infra-validation.yml`, plan job, "Terraform plan" step: after the `ssh_key_path` conditional, add
   `if [[ -f tests/pr-plan-inert.tfvars ]]; then VAR_ARGS+=(-var-file=tests/pr-plan-inert.tfvars); fi` with a comment
   (#13461; why a file and not environment names; never in an apply workflow). Do not change `--preserve-env=` and do not spell
   any trio-family name in the diff, comments included.
3. Create `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` (exempt class by suffix; glob-registered per ADR-252). Rows:
   1. the fixture assigns exactly the four names, each declared in `variables.tf`;
   2. the webhook value matches the regex extracted from `server.tf`'s `webhook_hmac_shape_ok` line (single source), with a
      negative row (a 31-character copy fails) and a row that the extraction found exactly one regex;
   3. every non-empty value contains `placeholder`;
   4. the plan step carries the conditional `-var-file=tests/pr-plan-inert.tfvars`, inside the `plan` job, and that job's `if:`
      still starts with `github.event_name == 'pull_request'` (the job comment cites #7299: PR-only by design). The
      `[[ -f ... ]]` test runs in each matrix root's working directory, so only `apps/web-platform/infra` loads it;
   5. no file under `.github/` other than `infra-validation.yml` names `pr-plan-inert`, and within `infra-validation.yml` only the
      `plan` job does (an apply consuming the file would push the placeholder secret to hosts);
   6. `infra-validation.yml` contains zero case-insensitive trio-family tokens;
   plus the Guard 1 mutation and harness rows below. No literal read shape in the suite (`dop''pler` split precedent from
   `key-rotate-workflow.test.sh` B13 if a pattern needs the word).
4. `scripts/lib/test-affected-paths.sh`: add an `AFFECTED_APPS_WEB_PLATFORM_INFRA_PR_PLAN_INERT_TFVARS_PATHS` block (inputs:
   `.github/workflows/infra-validation.yml`, `apps/web-platform/infra/tests/pr-plan-inert.tfvars`,
   `apps/web-platform/infra/variables.tf`, `apps/web-platform/infra/server.tf`, the suite, `scripts/lib/test-affected-paths.sh`),
   following the naming of the existing `AFFECTED_APPS_WEB_PLATFORM_INFRA_*` blocks. Check with the orphan-suite lint's expected
   variable name in CI.

### Phase 6 — Manifests (last, after the final sync with `main`)

- `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` (drops `scripts/health-colo-capture-12846`
  from `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`).
- `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (places the new suite in
  `apps/web-platform/infra/suite-shard-legs.tsv` / `suite-durations.tsv`).
- Verify the diffs touch only those rows.

## Merge Effect on Production

Merging alone does this (derived from every workflow whose `on.push.paths` matches the changed files, 2026-12-05):

- `apply-web-platform-infra.yml` fires on push to `main`. Its filter `apps/web-platform/infra/**` matches the edited
  `key-rotate-workflow.test.sh`, the new fixture and suite, and the regenerated infra manifests. It runs its fixed `-target=`
  allowlist apply with the real values. This PR changes no `.tf` file. The fixture is never loaded by that apply: it is not
  `terraform.tfvars` / `*.auto.tfvars`, and no apply names it (Guard 1). So the expected result is no resource change, the same as
  every earlier merge that edited only an infra suite (for example #13006, #12353). The merge click is the authorization for that
  routine run. This PR runs no dispatch and no apply itself.
- `validate-vector-config.yml` (push/PR) only validates.
- `apply-deploy-pipeline-fix.yml` does not match: none of its listed files change.
- `key-rotate.yml` and `inngest-key-rotate.yml` are `workflow_dispatch`-only, so nothing rotates on merge.
- `infra-validation.yml` re-runs its static gates on push. Its `plan` job is `pull_request`-only (#7299).

PR body first line: "Merging fires the routine push apply of apps/web-platform/infra (no .tf change, no resource change
expected); no rotation, no redeploy."

## Advisor and SpecFlow Reconciliation

- Advisor: notify should take the guard's `run_redeploy` and not re-derive membership. **Not adopted.** The notify job gets no
  guard `run_redeploy` today (it gets `EFF_RESULT_REDEPLOY`). In the redeploy `if:`, `ra=success` with `rr=skipped` already
  implies `run_redeploy != 'true'`. Adding an env would be a logic change to `key-rotate.yml`, which CTO 1b/1g keep at
  comments only. All three readers share one helper over one array. The suite invariant (every member's copies are
  `soleur/dev`) plus notify row (b) are the cross-check.
- Advisor: gate `-var-file` on the event. **Adopted as a pin:** the job is already `pull_request`-only. Suite row 4 now
  asserts that the job's `if:` keeps that conjunct, so no runtime duplicate is needed.
- Advisor: optionally split P5 into its own PR. **Declined** under the owner's one-PR instruction. Revert granularity is
  per-file, and the items share no logic file.

## Files to Edit

- `scripts/key-rotate.sh`
- `.github/workflows/key-rotate.yml` (comments only)
- `apps/web-platform/infra/key-rotate-workflow.test.sh`
- `knowledge-base/engineering/operations/runbooks/key-rotation.md`
- `knowledge-base/engineering/architecture/decisions/ADR-317-key-rotation-second-dispatch-only-route-sourcing-the-inngest-route.md`
- `scripts/test-all.sh`
- `scripts/lib/test-affected-paths.sh`
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` (regenerated)
- `apps/web-platform/infra/suite-shard-legs.tsv`, `apps/web-platform/infra/suite-durations.tsv` (regenerated)
- `knowledge-base/engineering/operations/runbooks/origin-tls-strict-flip.md`
- `.github/workflows/infra-validation.yml`

## Files to Create

- `apps/web-platform/infra/tests/pr-plan-inert.tfvars`
- `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`

## Files to Delete

- `scripts/followthroughs/health-colo-capture-12846.sh`
- `scripts/followthroughs/health-colo-capture-12846.test.sh`

## Open Code-Review Overlap

Checked the 100 open `code-review` issues against every planned path (body contains the path), 2026-12-05. Four hits on three issues, all
**Acknowledge** (different concern, no rework risk from this diff):

- #7942 (`*.mutation.sh` batteries run in no gate) names `scripts/test-all.sh` and `infra-validation.yml`: this PR only removes
  one `run_suite` line and adds one `VAR_ARGS` line; it neither adds nor registers a mutation battery.
- #8881 (#8854 shard rebalance review record) names `suite-shard-legs.tsv`: this PR's incremental regen touches only the removed
  and added rows, no rebalance.
- #8735 (infra-validation notify-main-failure misses cancelled jobs) names `infra-validation.yml`: a different job
  (notify-main-failure); the plan job edit does not change it.

## Decision Record

Rulings by the CTO agent, 2026-12-05 (full text persisted in
`knowledge-base/project/specs/feat-one-shot-11927-13461-dev-key-skip-redeploy-plan-placeholders/decision-challenges.md`):

- 1a: committed `KK_NO_REDEPLOY_KEYS` array + `kk_no_redeploy`; unlisted keys redeploy; suite pins the literal and the
  `soleur/dev`-only invariant.
- 1b: guard emits `run_redeploy=false` for listed keys under rotate; apply emits `rotate_ok_no_redeploy` (exit 0) after every
  post-state check; workflow logic unchanged.
- 1c: one key-bound notify arm (`ra=success`, `av=rotate_ok_no_redeploy`, `rr=skipped`, key in the column) closes earlier issues.
- 1d: guard ladder unchanged for dev keys.
- 1e: dev all-absent recovery line replaced; `kk_degrade` dev arm deleted.
- 1f: accept; new disclosed residual; runbook dispatch-order step for the first prd-class rotate after a route change.
- 1g: `track.sh`, `inngest-key-rotate.yml`, `scripts/inngest-key-rotate.sh`, the sha256 pin and the trio census rows untouched.
- 1h: new dated ADR-317 amendment; no C4 change.
- 3: mechanism 3B (exempt-class `-var-file` fixture); values per 3(i); dedicated pin suite per 3(ii); no plan-comment note.
- Item 2: retirement confirmed; runbook sentence rewritten in the past tense.
- Brand-survival threshold: `aggregate pattern`.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-317 with "Amendment (2026-12-05, Closes #11927)" (extension of the F3 decision the 2026-12-01 amendment pre-ruled).
No new ADR. ADR-241 is deliberately NOT edited (touching it fires the trio census T3 event and its lanes require
baseline/ADR-only diffs); the 3B placement is recorded in the fixture header and the decision record.

### C4 views

No C4 impact. Checked against `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`: the key-rotate
workflow's existing description (model.c4, the key-rotate jobs hold no whole-project credential) stays true; no external actor
(the operator/reviewer roles are unchanged), no external system (Doppler, GitHub Actions, the deploy webhook are existing), no
container or data store, and no access relationship changes; one use of the existing redeploy edge is removed for three keys.
The PR plan fixture is CI input, not a modelled element. No counted cardinality in model.c4 edge prose changes; the
`plugins/soleur/test/c4-count-parity.test.sh` run in CI is the confirmation.

### Sequencing

None: the amendment describes the shipped state.

## User-Brand Impact

- **If this lands broken, the user experiences:** a production rotation (`github_webhook_secret`,
  `inngest_manual_trigger_secret_prd`, `kb_drift_ingest_signing_key`) that skips the fleet redeploy and closes its issues as green,
  leaving every host on the old value: GitHub webhook deliveries and internal routes answer 401 for every user until a redeploy.
  For the PR-plan fixture: a red or noisy PR plan (operator-facing only).
- **If this leaks, the user's workflow is exposed via:** nothing new: the diff reads, prints and moves no secret value (the
  `scripts/key-rotate.sh` census rows stay `sink`); the fixture holds low-entropy placeholder literals.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Ruled by CTO agent, 2026-12-05: `scripts/key-rotate.sh` is the one route for every
  prd-class key, so a regression in the guard expression or the notify arm is a fleet-wide pattern; not `single-user incident`
  because ADR-317's tier comes from value exposure and this diff touches no value path. Mitigation: the suite asserts every
  `KK_KEYS` member outside the column gets `run_redeploy=true`, every column member has only `soleur/dev` copies, and a prd key
  carrying the new verdict files `job_cancelled` instead of closing issues.

## Observability

```yaml
liveness_signal:
  what: the key-rotate verdict line (`key-rotate verdict=<token>`) in each rotation run log and step summary; the infra-validation plan job conclusion on every web-platform infra PR
  cadence: per rotation dispatch; per pull_request touching apps/web-platform/infra
  alert_target: the notify job's action-required issue (key-rotate) on any non-green write; the red required check on the PR (infra-validation)
  configured_in: scripts/key-rotate.sh (kr_ok/kr_refuse, kr_cmd_notify), .github/workflows/key-rotate.yml (notify job), .github/workflows/infra-validation.yml (plan job)
error_reporting:
  destination: GitHub issues labelled action-required (key-rotate notify job); GitHub check runs (infra-validation)
  fail_loud: "::error::key-rotate verdict=<token>" plus a non-zero job for every non-green verdict; a mismatched no-redeploy outcome files job_cancelled
failure_modes:
  - mode: a prd-class key wrongly skips the redeploy
    detection: suite invariant rows (every key outside the column gets run_redeploy=true) fail in CI before merge; at runtime the notify arm refuses to treat the new verdict as green for a key outside the column and files job_cancelled
    alert_route: action-required issue on the owner's board
  - mode: a dev rotation ends green but notify files a spurious job_cancelled issue
    detection: the new notify rows in key-rotate-workflow.test.sh; at runtime the issue itself
    alert_route: action-required issue
  - mode: the PR plan still lacks a variable or the fixture violates a shape precondition
    detection: the plan (apps/web-platform/infra) job fails with the Terraform error text in its log and PR comment
    alert_route: red check on the PR
  - mode: an apply workflow starts consuming the inert fixture
    detection: pr-plan-inert-tfvars.test.sh row 5 fails in CI
    alert_route: red check on the PR
logs:
  where: GitHub Actions run logs for key-rotate.yml and infra-validation.yml
  retention: GitHub Actions log retention (90 days); the runbook and ADR-317 carry the durable record of run ids
discoverability_test:
  command: bash scripts/key-rotate.sh --print-contract
  expected_output: rotate_ok_no_redeploy
```

## Guard Contract

### Guard 1 — the inert PR-plan fixture is consumed only by the pull_request plan job

**Property.** The values in `apps/web-platform/infra/tests/pr-plan-inert.tfvars` reach Terraform only through the `plan` job of
`infra-validation.yml` (pull_request only), are shape-valid for every precondition that reads them, and that workflow never
spells a deploy-trio name.

**Assembly.** Every reference to the fixture path under `.github/` (workflows, composite actions, scripts) and every
`-var-file` argument any workflow passes; the chokepoint is the plan step's `VAR_ARGS` array. The shape source is the single
`webhook_hmac_shape_ok` regex in `server.tf`; the name source is `variables.tf`. The trio-name scan quantifies over every line of
`infra-validation.yml` (comments included).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Copy the `-var-file=tests/pr-plan-inert.tfvars` line into `.github/workflows/apply-web-platform-infra.yml` (a SECOND consumer after the compliant first) | RED (row 5) |
| 2 | Move the conditional from the `plan` job into another job of `infra-validation.yml` | RED (row 4/5) |
| 3 | Shorten the webhook value to 31 characters | RED (row 2) |
| 4 | Add a `TF_VAR_webhook_deploy_secret` comment line to `infra-validation.yml` | RED (row 6) |
| 5 | Add a fifth assignment (`doppler_token = "x"`) to the fixture | RED (row 1) |
| 6 | Make the suite's `.github/` file walk return zero files (own-dispatch: a scan that checked nothing) | RED (a floor row asserts the walk saw at least `infra-validation.yml` and N>1 workflows) |

**Harness rows.** (a) A suite edit that turns row 5's grep into a no-op (e.g. searching a non-existent directory) must fail the
floor row; (b) a must-PASS input that is not the canonical: a fixture copy whose webhook value is a different 64-character
`[A-Za-z0-9]` placeholder containing `placeholder` passes rows 1-3.

**Anchor.** The shape regex is read from `server.tf`, not copied; a weakening of that regex is a `server.tf` diff reviewed on its
own and selected by the affected-paths block.

### Guard 2 — only `soleur/dev`-only keys skip the redeploy, and only they can end green without it

**Property.** A key is skipped by the guard and accepted as green by notify without a redeploy if and only if it is listed in
`KK_NO_REDEPLOY_KEYS`, and every listed key's Doppler copies are `soleur/dev` only.

**Assembly.** The three call sites that read the column: `kk_cmd_guard` (`run_redeploy`), `kk_cmd_apply` (the no-redeploy
`kr_ok`), `kr_cmd_notify` (the new arm); the data it quantifies over: `KK_KEYS` (every key) and `KK_COPIES` (every copy row of
every member). The workflow gate is the redeploy job's `if:` on `run_redeploy`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `inngest_manual_trigger_secret_prd` to `KK_NO_REDEPLOY_KEYS` (a SECOND kind of member after compliant dev ones) | RED (copies invariant + literal pin) |
| 2 | Replace `kk_no_redeploy "$key"` in the guard with `true` (every key skips) | RED (every-other-key `run_redeploy=true` loop) |
| 3 | Drop the `kk_no_redeploy "$key"` conjunct from the notify arm | RED (notify row (b): prd key + new verdict must file `job_cancelled`) |
| 4 | Make `kk_no_redeploy` always return 1 (own dispatch: the column read nothing) | RED (C2.1 dev `run_redeploy=false`, apply dev green row) |
| 5 | Emit the no-redeploy `kr_ok` before the post-state checks (reorder) | RED (a `value_unchanged` / `copies_differ` dev scenario must still end with that refusal, not green) |
| 6 | Remove `rotate_ok_no_redeploy` from `KR_VERDICT_TOKENS` | RED (B22, B22b, C0.1; `kr_out` would also drop the output) |

**Harness rows.** (a) A layer-A evaluator edit that treats `skipped` needs as success must fail an existing control (the suite's
A20 matrix), and the new `ROT_DEV` scenario must be part of `matrix.expected`; (b) must-PASS non-canonical input: a dev rotate
whose apply ends `rotate_ok_no_redeploy` with `KK_ABSENT_ALL=true` (the recovery path) passes the notify close row.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "key-rotate.yml: let the three soleur/dev keys (inngest_manual_trigger_secret_dev, inngest_signing_key_dev, inngest_event_key_dev) skip the production canary-then-prod redeploy" [brief] | Phases 1-2 | mapped |
| 2 | "The design (verdict name such as rotate_ok_no_redeploy, input vs. automatic per-key skip, notify/track.sh/runbook/ADR-317 changes) is a technical fork: spawn soleur:engineering:cto for a binding ruling" [brief] | Decision Record; decision-challenges.md | mapped |
| 3 | "Update knowledge-base/engineering/operations/runbooks/key-rotation.md and ADR-317 accordingly." [brief] | Phase 3 | mapped |
| 4 | "Retire the follow-through probe scripts/followthroughs/health-colo-capture-12846.sh and its .test.sh." [brief] | Phase 4 | mapped |
| 5 | "Follow the probe header's RETIREMENT block and re-census with `git grep -n 'health-colo-capture-12846'` outside knowledge-base/ (test-all.sh run_suite lines, suite-shard-legs.tsv / suite-durations.tsv regenerated not hand-edited, any parity arms). Do not touch archived plans." [brief] | Phases 4, 6 | mapped |
| 6 | "give the PR plan job well-formed inert placeholders for the three variables in the Tier-A placeholder block next to TF_VAR_cf_api_token_r2 ... and add them to the doppler run --preserve-env= list" [brief / issue #13461] | Phase 5 (inert values via `-var-file` fixture) | mapped — mechanism changed by CTO ruling 3B: the literal form reddens the #9294 trio census; the outcome asked for (inert, well-formed values, real ones never read) is delivered |
| 7 | "Never read the real values in a pull_request job." [brief / issue] | Phase 5 (`-var-file` outranks env; Guard 1) | mapped |
| 8 | "Check any resource whose plan depends on these values (the hooks.json render) behaves with placeholders, and check variables.tf validation blocks so the placeholder shapes pass." [brief] | Reconciliation row 3; Phase 5 values; suite row 2 | mapped |
| 9 | "The `plan (apps/web-platform/infra)` job is green on an infra PR with no infra change." [issue #13461 acceptance] | AC-3.2 | mapped |
| 10 | "A test pins that the three variables get placeholders and that the PR plan job never names the real secrets." [issue #13461 acceptance] | Phase 5 step 3 (new suite) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/key-rotate.sh` (column, guard, apply, notify, kk_degrade) | asks 1-2 | asked |
| `.github/workflows/key-rotate.yml` (comments) | ask 3 ("accordingly") | inferred — justification: the header's THE ORDER block states every rotate redeploys; leaving it would make the workflow's own documentation false |
| `key-rotate-workflow.test.sh` | — | inferred — justification: the suite pins the token list, job matrix and guard outputs literally; without the update CI is red, and Guard 2 is enforced there |
| runbook `key-rotation.md`, ADR-317 | ask 3 | asked |
| health-colo probe files, `test-all.sh`, `test-affected-paths.sh` (removal), light manifests, `origin-tls-strict-flip.md` sentence | asks 4-5 | asked |
| `tests/pr-plan-inert.tfvars`, `infra-validation.yml` VAR_ARGS line | asks 6-8 | asked |
| `pr-plan-inert-tfvars.test.sh` + its affected-paths block + infra manifests | ask 10 | asked |

### Split Assessment

- Subsystems touched: 5 — `.github`, `scripts`, `apps/web-platform`, `knowledge-base`, (tests via apps/web-platform/infra)
- Planned files: 19 (incl. 4 regenerated manifests, 2 deletions) | Estimated changed lines: ~ 1,100 (of which ~620 are the two deleted probe files)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — natural seams are the three items; **declined by owner instruction** ("do all three in one PR", 2026-12-05). The items share no file except `scripts/lib/test-affected-paths.sh` and the manifests; the net authored diff excluding deletions is ~480 lines.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

### Item 1 (#11927)

- [ ] AC-1.1 `bash scripts/key-rotate.sh --print-contract` prints 38 tokens including `rotate_ok_no_redeploy` (suite C0.1, B22, B22b).
- [ ] AC-1.2 A compliant rotate guard for each of the three dev keys outputs `run_redeploy=false`; for each of the other four keys `run_redeploy=true` (suite rows, Guard 2 #2/#4).
- [ ] AC-1.3 A compliant dev-key rotate apply ends `verdict=rotate_ok_no_redeploy`, exit 0, only after the post-state checks (Guard 2 #5); a prd-class rotate apply emits no green verdict.
- [ ] AC-1.4 Layer A: for `ROT_DEV`, `redeploy` and `clear` are skipped and `notify` runs; for prd `ROT`, the matrix is unchanged.
- [ ] AC-1.5 Notify: dev + new verdict + redeploy skipped closes earlier issues and files none; a prd key with the new verdict files `job_cancelled`; `rr=failure` files.
- [ ] AC-1.6 `KK_NO_REDEPLOY_KEYS` is pinned as a literal; every member has only `soleur`/`dev` copies in `KK_COPIES`.
- [ ] AC-1.7 `git diff origin/main...HEAD -- scripts/key-rotate.sh .github/workflows/key-rotate.yml | grep -inE 'webhook_deploy_secret|cf_access_client|doppler (run|secrets (download|substitute))'` prints nothing; `track.sh`, `inngest-key-rotate.yml`, `scripts/inngest-key-rotate.sh` have no diff.
- [ ] AC-1.8 Runbook: the new token is a backticked cell in the Refusals/Verdicts tables (B22c green); Dispatch order, key table, Verdicts prose and Residuals updated per Phase 3; ADR-317 has the 2026-12-05 amendment and the two inline pointers.

### Item 2 (probe retirement)

- [ ] AC-2.1 `git grep -n 'health-colo-capture-12846' -- ':!knowledge-base/project/'` prints nothing.
- [ ] AC-2.2 `scripts/suite-shard-legs.tsv` / `scripts/suite-durations.tsv` changed only by the regenerator (row removal), and `lint-orphan-test-suites` is green in CI.
- [ ] AC-2.3 `origin-tls-strict-flip.md` Deadline paragraph records the tracker's PASS close and the retirement; no archived plan is in the diff (`git diff --name-only origin/main...HEAD | grep -c '/archive/'` is 0).

### Item 3 (#13461)

- [ ] AC-3.1 `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` is green in CI with all six rows plus the Guard 1 mutation/harness rows.
- [ ] AC-3.2 This PR's `plan (apps/web-platform/infra)` job is green (this PR touches `apps/web-platform/infra/`, so the root is in the plan matrix), and its plan output shows no create/update/replace attributable to the three variables.
- [ ] AC-3.3 `git diff origin/main...HEAD -- .github/workflows/infra-validation.yml | grep -icE 'webhook_deploy_secret|cf_access_client'` is 0 and the `--preserve-env=` line is unchanged.
- [ ] AC-3.4 The trio census (`tests/scripts/trio-baseline-census`) and the gitleaks check are green in CI; `tests/scripts/trio-baseline.tsv` and ADR-241 have no diff.

### Cross-cutting

- [ ] AC-X.1 PR body: `Closes #11927`, `Closes #13461` in the body; `## Changelog` section; `semver:patch`.
- [ ] AC-X.2 No workflow dispatch, production apply, Doppler write or secret read happened in the work phase.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled every fork (Decision Record). Key engineering points: the change is confined to one dispatch-only
route's per-key branching and one CI job's inputs; no new infrastructure, vendor, secret or persistent store; the deploy-trio
census stays at its current row set; risk is concentrated in the guard expression and the notify arm, covered by Guard 2.

Product, marketing, legal, operations, finance, sales and support: no implications (internal CI/operator tooling; no
user-facing surface, no data processing change, no cost change). No UI surface in Files to Create/Edit, so the Product/UX gate
does not fire.

## Test Scenarios

- unit: Given a compliant dev-key rotate guard, when it runs, then `run_redeploy=false` and the skip line is in the summary.
- unit: Given each prd-class key, when the guard runs, then `run_redeploy=true`.
- unit: Given a dev-key rotate apply whose post-state is all `present-changed` and equal, then `rotate_ok_no_redeploy`, exit 0.
- unit: Given a dev-key rotate apply with `value_unchanged`, then that refusal, not the green token.
- unit: Given notify with (success, `rotate_ok_no_redeploy`, skipped) for a dev key, then earlier issues close; for a prd key, `job_cancelled` is filed.
- integration (layer A evaluator): Given `ROT_DEV`, then redeploy/clear skipped, notify runs.
- unit: Given the fixture, then four names, shape-valid webhook value, `placeholder` in every non-empty value; given a mutated workflow that consumes the fixture outside the plan job, then RED.
- integration (CI): Given this PR, the web-platform plan job is green.
- regression (#13461): the plan job no longer errors "No value for required variable".

## Dependencies & Risks

- The first prd-class rotate after merge is the first live run of the edited redeploy path (disclosed residual; recommended key
  `inngest_manual_trigger_secret_prd`). Not dispatched by this PR.
- CI pins gitleaks 8.24.2; only 8.30.1 was run against the candidate values (no leaks). The pre-commit hook and CI are the check.
- Tier-a census rows expire 2026-12-15; this PR touches none of their files and not ADR-241, so T3 does not fire.
- Generated manifests conflict on every main landing: regenerate last.
- A long `key-rotate-workflow.test.sh` (840 s bound): adding rows raises wall time; keep new rows on the existing stub fixtures.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not name the new token backticked inside another verdict row's cell in the runbook (B22e-class control blinding).
- The fixture must never be renamed to `terraform.tfvars` / `*.auto.tfvars` or moved to the root: every plan and apply would load
  it and push the placeholder webhook secret to hosts.
- `infra-validation.yml` comments are scanned by the trio census: no trio-family spelling, even in prose.
