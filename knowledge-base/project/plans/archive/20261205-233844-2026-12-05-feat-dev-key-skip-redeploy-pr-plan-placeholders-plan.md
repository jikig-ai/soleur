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

## Enhancement Summary

**Deepened on:** 2026-12-05.
**Reviews run:**

- security-sentinel;
- spec-flow-analyzer;
- test-design-reviewer;
- architecture-strategist (also acting as simplicity reviewer);
- an advisor consult;
- a CTO ruling batch, forks F1-F13.

### Key Improvements

1. **The fixture could not have been committed.** `apps/web-platform/infra/.gitignore:5` (`*.tfvars`) ignores it. The plan now
   adds the exact negation `!tests/pr-plan-inert.tfvars`, and the suite checks that the fixture is tracked.
2. **A missing fixture fails loudly.** The plan step's `-var-file` is keyed on the root and fails closed if the file is absent
   (F5); before, a missing file let #13461 come back silently.
3. **No runtime path skips a prd redeploy and ends green.**
   - `kk_no_redeploy` now also checks the key's copies at runtime (F1).
   - Notify ends the run red for a `job_cancelled` with no failed upstream job (F3).
   - Notify never titles an issue with the green token (F2), and writes a specific sentence for a dev green verdict on a
     cancelled apply (F4).
4. **Test design:**
   - lists the 11 existing suite rows this change breaks;
   - kills the reorder mutant with a one-`verdict=`-line assertion;
   - kills a first-element-only membership helper with a 7-key sourced row;
   - adds notify rows (d)-(h), each asserting both the created and the closed logs.
5. **Guard 1 now quantifies over closed sets of the whole tree:**
   - every file naming the fixture;
   - every `-var-file` token;
   - every tracked `*.tfvars`.
   It also covers three apply workflows that never triggered the suite (F8).

### New Considerations Discovered

- Dropped the planned `AFFECTED_*` block for the new suite. Glob suites are selected only through `AFFECTED_INFRA_RUNNER_PATHS`,
  so the block would have had no consumer (F7).
- The trio census drops whole-line comments, so the suite's own stem scan (F9) is what keeps comments clean.
- A Doppler names-only presence check in the PR job was rejected (F6). It is deferred to a neutral tracking issue, filed in the
  work phase, for a check that runs outside pull_request.
- Merging fires the routine push apply of `apps/web-platform/infra`. This PR changes no `.tf` file, and earlier suite-only merges
  #13527 and #13536 had push applies that succeeded.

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

1. Next to `KK_KEYS`, add `KK_NO_REDEPLOY_KEYS=(inngest_manual_trigger_secret_dev inngest_signing_key_dev inngest_event_key_dev)`.
   Give it a comment that cites #11927 and ADR-317 Amendment 2026-12-05 and states the invariant.
   - Add a helper `kk_no_redeploy <key>` (deepen ruling F1). It returns 0 only when all three hold, checked at runtime:
     - the key is listed;
     - the key has at least one `KK_COPIES` row;
     - every one of its `KK_COPIES` rows is project `soleur`, config `dev`.
     Otherwise it returns 1, and the key redeploys. A prd key listed by mistake therefore still gets redeployed: it fails safe.
   - Add a second predicate `kk_no_redeploy_listed <key>` (membership only), used solely by the guard's consistency check in step 3.
   - Do NOT use a `KK_REDEPLOY_*` name: it collides with `KK_REDEPLOY_JOB_S`, `_WAIT_S` and `_POLL_S`.
2. Add `rotate_ok_no_redeploy` to the wholesale `KR_VERDICT_TOKENS` (37 → 38), next to `rotate_ok`. Do not add it to
   `kk_prewrite_token`.
3. `kk_cmd_guard`:
   - Set `run_redeploy` to `true` when the mode is rotate AND `kk_no_redeploy "$key"` fails. Otherwise set it to `false`.
   - When the dispatched key is listed but fails `kk_no_redeploy` (it has a copy outside `soleur/dev`, or no copy), refuse with
     `internal_error`, which is already a pre-write token (F1). Scope this to the dispatched key only. Never scan the whole column.
   - In BOTH plan and rotate mode, when `kk_no_redeploy "$key"` holds, write one `kr_summary` line (F10):
     - rotate mode: "the fleet redeploy is skipped for this key by the committed KK_NO_REDEPLOY_KEYS column (no production
       container reads soleur/dev)";
     - plan mode: "a rotate of this key will skip the fleet redeploy (committed KK_NO_REDEPLOY_KEYS column)".
4. `kk_cmd_apply`, on the rotate success path after every post-state check, when `kk_no_redeploy "$key"` holds:
   - If `KK_ABSENT_ALL` is true, print the 1e recovery line: "recovery path - no production container reads soleur/dev;
     developer shells and dev servers pick up the new value at their next start; no redeploy runs".
   - Finish with `kr_ok rotate_ok_no_redeploy "key=${key}; every copy changed and the copies are equal; no production container
     reads soleur/dev, so no fleet redeploy runs"`.
   For any other key, keep today's "the redeploy leg is next" and "mandatory and urgent" lines unchanged.
5. `kk_degrade`: delete the unreachable `rotated_redeploy_failed:inngest_*_dev` arm.
6. `kr_cmd_notify`:
   - **(a) Close arm.** Directly after the key-agnostic `rotate_ok` arm, which stays as is, add this arm. It closes the key's
     earlier issues and returns 0:
     `if [[ "$ra" == success && "$av" == rotate_ok_no_redeploy && "$rr" == skipped ]] && kk_no_redeploy "$key"; then kk_close_earlier "$key"; return 0; fi`
   - **(b) Apply-failure branch (F2).** The `ra == failure && kr_token_known "$av"` branch gains
     `[[ "$av" != rotate_ok_no_redeploy ]]`, mirroring the redeploy branch's `rv != rotate_ok`. The case then falls to
     `job_cancelled`, so no issue is titled with a green token.
   - **(c) Specific sentence (F4).** When `av == rotate_ok_no_redeploy`, the key passes `kk_no_redeploy`, and `ra` is cancelled or
     failure, `job_cancelled` is still filed, with this sentence: "the apply's own post-state checks passed and the new value
     landed in soleur/dev; no redeploy is needed for this key; read the run, then close this issue". If a cancelled job does not
     export the outputs of its completed steps, this case is never reached, which is harmless.
   - **(d) Red run (F3).** After `kr_file_issue`, when the token is `job_cancelled` and none of `ra`, `rr` or `rcr` is failure or
     cancelled, print `::error::` and return 1, so the run concludes red rather than green-with-an-issue. Covered cases:
     - a prd key with the redeploy skipped (a guard regression);
     - a redeploy that exited 0 without `rotate_ok`;
     - an egress clear that never reached `rotate_ok`.
     `owner_step_pending` is excluded, because it is a confirmed landing.
   - Update the NOTIFY comment (near "on rotate_ok") so it names the new close arm.
7. Comments only:
   - the `scripts/key-rotate.sh` file header (lines 4-6, "then redeploys the web fleet canary-then-prod") and its usage block;
   - the `THE ORDER` and line-1 comments of `.github/workflows/key-rotate.yml`.
   These say the redeploy is skipped for the committed `soleur/dev` keys. The workflow logic does not change.
   **Add no trio-family spelling and no `doppler run`, `doppler secrets download` or `doppler secrets substitute` text to either
   file.** The census row for `key-rotate.sh` is `sink`, and `key-rotate.yml` has no row.
8. Do not add a refusal inside `kk_cmd_redeploy` for dev keys. The job `if:` is the gate, and a dev redeploy is harmless.

### Phase 2 — #11927: suite (`apps/web-platform/infra/key-rotate-workflow.test.sh`), written first (RED before Phase 1 lands)

1. Counts:
   - `TOKENS` gains `rotate_ok_no_redeploy`.
   - B22b `37` → `38`, and its description, which still says "35".
   - C0.1 "37 snake_case tokens" → 38.
   - D6.11 post-write count 23 → 24, plus its description "the other 23 of the 37".
   Re-derive every count from the suite's own definition before editing; do not trust these numbers.
2. **Existing rows this change breaks** (deepen review; the plan's first draft missed them). Update the expected literals. Do not
   change `a_out` to strip the token: the suffix is how a gate bypass that reached green shows up.
   - C3.2 loops over `$ROTATABLE`. Expected verdict: `rotate_ok_no_redeploy` for keys in the column, empty for the others.
   - C3.6b `'0||1'` and C5.2 `'0||2'` expect the new token.
   - Mutation-battery rows D1.2d, D1.3a, D1.3b, D1.4a, D1.4b, D3.8b, D3.8c and D3.8k (mutant column) and D1.5a (real column)
     now expect `applied:rotate_ok_no_redeploy`. The `$KB` rows D1.1x and D1.5b stay `applied`.
   - Sweep every `run_g apply a_env rotate "$DEVK"` row that expects exit 0, and every `verdict_of` row on a dev key.
   - Fix the stale B37b label ("the first dev rehearsal settles it"): it can no longer happen.
3. New literal pin of `KK_NO_REDEPLOY_KEYS` (the exact three names, in order).
4. Invariant rows. Each "every" loop has a per-item floor:
   - every member is in `KK_KEYS`;
   - every member has **at least one** `KK_COPIES` row, and every such row is project `soleur`, config `dev`;
   - a sourced row calls `kk_no_redeploy` over all 7 keys plus `""` and `inngest_manual_trigger_secret_dev_x`. Exactly the 3
     dev keys return 0;
   - a sourced row with a temporary `KK_COPIES` that adds a prd copy to a listed key: `kk_no_redeploy` returns 1 and the guard
     refuses `internal_error` (F1).
5. Guard outputs. Take the key lists from the suite's own literals, not from the script's array, and assert the derived count of 4:
   - add `out_of run_redeploy == false` to the C2.14 loop over the three dev keys;
   - add `== true` to C2.13b (the three prd-class keys) and C2.12b (egress);
   - C2.1: `$DEVK` rotate → `run_redeploy=false`, plus the skip summary line;
   - one plan-mode C2 row: the plan-mode summary line appears and `run_redeploy` is `false` (F10);
   - C2.2 is unchanged.
6. Layer A:
   - Move `ROT` to `inngest_manual_trigger_secret_prd`.
   - Add `ROT_DEV`, with `run_redeploy` copied from the C2.1 guard run rather than typed by hand. Assert approve and apply run;
     redeploy and clear are skipped; notify runs.
   - Add `ROT_DEV` to `matrix.expected`.
   - `ROT_DEV` is a documentation row. Guard 2's harness claim no longer depends on it.
7. Apply rows:
   - A compliant dev rotate ends `rotate_ok_no_redeploy` with exit 0, and `GITHUB_OUTPUT` holds exactly one `verdict=` line.
   - A compliant prd-class rotate emits no green verdict from apply, unchanged.
   - **C5.1 and C5.4 (dev `value_unchanged` scenarios):** assert `grep -c '^verdict=' gh_output` is 1, that this line is the
     refusal, and that the token `rotate_ok_no_redeploy` appears 0 times in the output and in stderr. This kills the reorder
     mutant, which `verdict_of`'s `tail -1` would hide.
   - C4.17: the dev all-absent case prints the new recovery line and NOT "old value survives only in running containers". Add a
     prd-class all-absent twin that keeps the old sentence.
8. Notify rows. Each one asserts BOTH the created log and the closed log; the close row is built like C7.16, with seeded
   `issues.json`.
   - (a) dev key, `ra=success`, `av=rotate_ok_no_redeploy`, `rr=skipped`: closes earlier issues (closed `'11 '`), creates 0,
     rc 0.
   - (b) prd key with the same inputs: files `key-rotate <prd> job_cancelled (run 9001)`, closed log empty, rc 1 (F3).
   - (c) dev key, `rr=failure`, that verdict: files, with the exact title.
   - (d) dev key, `ra=success`, `av=""`, `rr=skipped`: files `job_cancelled`, rc 1.
   - (e) dev key, `ra=cancelled`, `av=rotate_ok_no_redeploy`, `rr=skipped`: files `job_cancelled` with the F4 sentence.
   - (f) dev key, `ra=failure`, `av=rotate_ok_no_redeploy`: files `job_cancelled` with the F4 sentence, never a title holding
     the green token (F2).
   - (g) `inngest_event_key_dev` (the last array member), with `EFF_WRITE_STARTED=""` and seeded issues: closes. This is the
     non-canonical must-pass input.
   - (h) prd key, `rr=success`, a redeploy verdict other than `rotate_ok`: files and returns 1 (F3).
9. The C6 redeploy-verdict rows on `$DEVK` stay as they are, because the redeploy steps do not change.
10. Runbook B22c: the new token appears as a backticked cell in the Refusals and Verdicts tables (Phase 3).

### Phase 3 — #11927: runbook and ADR

`knowledge-base/engineering/operations/runbooks/key-rotation.md`:

- Intro line ("rotates ONE secret per dispatch and then redeploys"): add "except the three `soleur/dev` keys".
- Key table row `inngest_manual_trigger_secret_dev`, and the two "as the dev manual trigger" rows: the rotation ends with the new
  no-redeploy verdict and runs no redeploy. Remove "rehearsal of the route's last leg" (line 82).
- Dispatch order:
  - Step 2: dev keys go first as the shakedown of guard, approve, apply, notify and the `ignore_changes` premise. They no longer
    exercise the redeploy leg.
  - Insert a conditional-override paragraph between steps 2 and 3 (F12; do not renumber). After any change to
    `scripts/key-rotate.sh` or the redeploy job, run step 5 (`inngest_manual_trigger_secret_prd`) before steps 3 and 4. That
    rotate is the redeploy leg's first live run at that head. The PR that adds this paragraph is such a change; cite it by its
    PR number at ship time, never as "this PR".
- Refusals table: add a passing row for `rotate_ok_no_redeploy` right after the `rotate_ok` row. In the new row's cells, refer to
  `rotate_ok` by role, never backticked. Update the "three passing verdicts" sentence.
- Verdicts section:
  - "Every verdict except `rotate_ok` and `plan_ok` fails the job" now also names the new token.
  - The close sentence covers the new token.
  - "On the all-absent recovery path the redeploy leg is mandatory" → "for every key that redeploys".
  - Add one line for the F4 issue: a `job_cancelled` issue for a dev key with the no-redeploy sentence means the new value
    landed; read the run and close it.
  - Add one line for F3: a `job_cancelled` issue with no failed upstream job now also fails the run.
- `rotated_redeploy_failed` row: drop "dev keys: none", which can no longer happen.
- Residuals: replace the #11927 bullet ("it runs anyway because it is the shakedown") with the built state and the new residual:
  "No dev rotation exercises the redeploy leg (#11927); a redeploy regression surfaces first on a prd-class rotate as
  `rotated_redeploy_failed` (new value landed, old containers running). The two queueing unknowns now settle only on prd-class
  redeploy overlaps."

`knowledge-base/engineering/architecture/decisions/ADR-317-...md`:

- Add "Amendment (2026-12-05, Closes #11927). Ruled by CTO agent." It records:
  - the column and its runtime invariant (F1);
  - the token;
  - guard, apply and notify behaviour, including F2-F4;
  - the 1e message;
  - the 1f residual;
  - the trigger evidence: run 47554189774 at 65abb56c22, which contains f060db92d4.
- Add inline "(see Amendment 2026-12-05)" pointers to the F3 bullet and to the 2026-12-01 "F3 and #11927" bullet. Do not rewrite
  either bullet.
- **No Consequences edit:** the dev-shakedown bullet does not say the redeploy runs.
- `related:` keeps 11927.

### Phase 4 — Probe retirement

1. `git rm scripts/followthroughs/health-colo-capture-12846.sh scripts/followthroughs/health-colo-capture-12846.test.sh`.
2. `scripts/test-all.sh`: delete the `run_suite "scripts/health-colo-capture-12846"` line and its 4-line `# #12846 ...` comment.
3. `scripts/lib/test-affected-paths.sh`: delete `AFFECTED_SCRIPTS_HEALTH_COLO_CAPTURE_12846_PATHS` and its 2-line comment. Keep the
   surrounding blank-line rhythm.
4. `knowledge-base/engineering/operations/runbooks/origin-tls-strict-flip.md`, 2026-11-19 addendum, Deadline paragraph:
   - Replace "The follow-through tracker's probe `scripts/followthroughs/health-colo-capture-12846.sh` closes on that line and
     nags daily until it exists (CTO Q10)." with a past-tense record: the follow-through tracker #13003 closed on PASS on
     2026-12-01 and its probe has been retired.
   - The rewritten sentence names the tracker and #12846 but not the probe's file name, or AC-2.1 stays red.
   - Do not delete the sentence silently.
5. Manifests: see Phase 6. They are regenerated, never hand-edited.
6. Re-census: `git grep -n 'health-colo-capture-12846' -- ':!knowledge-base/project/'` returns nothing. Archived plans are not
   touched.

### Phase 5 — #13461: inert `-var-file` for the web-platform PR plan

1. Create `apps/web-platform/infra/tests/pr-plan-inert.tfvars`. It must not be named `terraform.tfvars` or `*.auto.tfvars`, and it
   must not sit in the root. It is `terraform fmt`-clean; `fmt -check -recursive` in the validate job covers it.
   - Its header comment says:
     - the values are inert literals for the pull_request plan job only (#13461) and are never read by an apply;
     - the census-exempt placement was ruled by the CTO agent on 2026-12-05;
     - the `-var-file` outranks `doppler run`'s `TF_VAR_*`;
     - a new no-default variable that soleur/prd_terraform does not hold needs an inert line here (F11).
   - Values (CTO 3(i)):
     - `webhook_deploy_secret = "0000000000prplaceholder00000000000000000000"` (43 characters, matches the shape regex)
     - `webhook_deploy_secret_next = ""` (satisfies `webhook_hmac_distinct_ok` by construction)
     - `cf_access_client_id = "00000000000000000000000000000000.placeholder"`
     - `cf_access_client_secret = "0000000000prplaceholder00000000000000000000"`
2. **`apps/web-platform/infra/.gitignore`**: add exactly `!tests/pr-plan-inert.tfvars` after line 5 (`*.tfvars`).
   - Without it git ignores the fixture (`git check-ignore -v` today reports `.gitignore:5:*.tfvars`). A plain `git add` would
     drop it silently, and CI would never see it.
   - The exception names one exact path, so a rename to `*.auto.tfvars` or `terraform.tfvars` is still ignored.
3. `.github/workflows/infra-validation.yml`, plan job, "Terraform plan" step: append the root-keyed form as the LAST element of
   `VAR_ARGS`, after the `ssh_key_path` conditional and before `set +e` (F5, F13):
   `if [[ "$PWD" == */apps/web-platform/infra ]]; then if [[ ! -f tests/pr-plan-inert.tfvars ]]; then echo "::error::pr-plan-inert fixture missing (#13461)"; exit 1; fi; VAR_ARGS+=(-var-file=tests/pr-plan-inert.tfvars); fi`
   - Add a comment covering #13461, why a file and not environment names, and that it is never used in an apply workflow.
   - Use `$PWD`, never `${{ matrix.directory }}` interpolation.
   - Do not change `--preserve-env=`, and spell no trio-family name, comments included.
   - Add `apply-deploy-pipeline-fix.yml`, `bastion-host-create.yml` and `bastion-host-replace.yml` to `pull_request.paths` (F8).
     All three apply this root, so a PR touching only them must run the suite.
4. Create `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`. It is in the census-exempt class by suffix and glob-registered
   per ADR-252. Rows:
   1. The fixture is tracked (`git ls-files --error-unmatch`), and `git check-ignore` does not match it.
      - A missing fixture is a hard FAIL, never a skip.
      - The `.gitignore` carries the exact negation line.
      - The siblings `tests/x.auto.tfvars` and `terraform.tfvars` are still ignored (`git check-ignore --no-index`).
   2. The fixture assigns exactly the four names, each declared in `variables.tf`. This is the only defence against a name typo,
      because Terraform only warns on an undeclared var-file name.
   3. The webhook value matches the regex extracted from the line that matches `^\s*webhook_hmac_shape_ok\s*=`. Do not match
      file-wide, because the `_next` line carries the same regex.
      - The extraction found exactly one, non-empty regex.
      - A 31-character copy of the value fails. This also catches an empty extraction.
   4. Exactly 3 non-empty values, each containing `placeholder`, and each with Shannon entropy below 3.0 (a gitleaks margin).
   5. The plan step carries the root-keyed form from step 3 (pin the `$PWD` test and the `exit 1`).
      - The step is found by parsing YAML: the plan job, its step named "Terraform plan", its `run`.
      - The plan job's `if:` first line is exactly `github.event_name == 'pull_request' &&`, and the `if:` holds no `||`.
      - The file's raw count of the fixture path equals the count inside that `run:` block.
   6. Closed sets (F8):
      - (a) A whole-tree `git grep -l 'pr-plan-inert\.tfvars'` equals the allowlist: the fixture, this suite,
        `infra-validation.yml`, `apps/web-platform/infra/.gitignore`, and anything under `knowledge-base/`.
      - (b) Every `-var-file` occurrence in tracked files outside `knowledge-base/` is the single plan-step line, this suite or the
        fixture. That also catches a `-var-file` inside a `TF_CLI_ARGS*` value.
      - (c) The tracked `*.tfvars*` files under `apps/web-platform/infra` are exactly `tests/pr-plan-inert.tfvars`.
      - Floor: the tracked-file walk saw exactly `git ls-files | wc -l` files, derived and not typed.
   7. Every stem read from `@stems` in `tests/scripts/trio-baseline.tsv` occurs 0 times in any line of `infra-validation.yml`,
      comments included, matched case-insensitively as a substring (F9).
      - Floor: at least 3 stems were parsed.
      - The census matches aliases in code lines. A comment-only alias mention is a disclosed residual.
   The suite also carries the Guard 1 mutation rows, applied to temporary copies fed to the same check functions, never by editing
   files in place. It holds no literal read shape: use the `dop''pler` split precedent from `key-rotate-workflow.test.sh` B13 if a
   pattern needs the word.
5. No `AFFECTED_*` block for the new suite (F7). Glob suites are selected only through `AFFECTED_INFRA_RUNNER_PATHS` (the single
   runner label), so a dedicated block would have no consumer. CI coverage comes from `infra-validation.yml`'s `pull_request.paths`.
   Disclosed residual: a local `--affected` run of a diff that touches only the workflow does not select the suite.
6. Deferred, as F6 ruled: a names-only check that soleur/prd_terraform holds none of the three variables. It is NOT added to the
   pull_request job: a one-token edit would print values into a public log, and computed names are the census blind spot.
   - The work phase files a tracking issue in neutral words: "add a names-only check, outside pull_request (for example the
     scheduled drift workflow), that the deploy-channel variables stay absent from the Terraform credential config".
   - Milestone: the current infra milestone.
   - Disclosed residual until it lands: after this PR, the PR plan no longer proves the variables are absent from that config.
     Filed as #13587 (2026-12-05).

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
  every earlier merge that edited only an infra suite (for example #13527 at f47b83d2a4 and #13536 at afd5e53cce: no `.tf` change, push apply `success`, verified 2026-12-05). The merge click is the authorization for that
  routine run. This PR runs no dispatch and no apply itself.
- `validate-vector-config.yml` (push/PR) only validates.
- `apply-deploy-pipeline-fix.yml` does not match: none of its listed files change.
- `key-rotate.yml` and `inngest-key-rotate.yml` are `workflow_dispatch`-only, so nothing rotates on merge.
- `infra-validation.yml` re-runs its static gates on push. Its `plan` job is `pull_request`-only (#7299).

PR body first line: "Merging fires the routine push apply of apps/web-platform/infra (no .tf change, no resource change
expected); no rotation, no redeploy."

## Advisor and SpecFlow Reconciliation

- Advisor: notify should take the guard's `run_redeploy` and not re-derive membership. **Superseded by F1.**
  - `kk_no_redeploy` now checks the copies at runtime, so a prd key listed by mistake fails safe at all three call sites.
  - The notify job gets no guard `run_redeploy` output today. `ra=success` with `rr=skipped` does NOT by itself imply
    `run_redeploy != 'true'`. A run cancelled between apply and redeploy also skips redeploy, because the redeploy `if:` carries
    `!cancelled()` while notify runs on `always()`.
  - So the arm's `av == rotate_ok_no_redeploy` and `kk_no_redeploy` conjuncts are load-bearing. Never drop them as redundant.
- Advisor: gate `-var-file` on the event. **Adopted as a pin.** The job is already `pull_request`-only. Suite row 5 pins the
  exact first line of the `if:` and that it holds no `||`. The runtime form is keyed on the root (F5).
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
- `.github/workflows/infra-validation.yml` (plan-step `VAR_ARGS` line; three `pull_request.paths` entries)
- `apps/web-platform/infra/.gitignore` (one exact negation line)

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
  one `run_suite` line and adds one `VAR_ARGS` line and three `pull_request.paths` entries; it neither adds nor registers a mutation battery.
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

Deepen-plan rulings by the CTO agent, 2026-12-05 (forks F1-F13 raised by the security, SpecFlow, test-design and architecture
reviews):

- F1: `kk_no_redeploy` also checks the copies at runtime (listed AND at least one copy AND every copy is `soleur/dev`), so a prd
  key listed by mistake fails safe. The guard refuses `internal_error` only for the dispatched key.
- F2: the apply-failure branch of notify excludes the green token, so that case falls to `job_cancelled`.
- F3: notify returns 1 after filing `job_cancelled` when no upstream job failed or was cancelled. Today such a run is green
  with an issue filed.
- F4: a dev key with the green verdict on a cancelled or failed apply files with a specific "value landed" sentence.
- F5: the root-keyed, fail-closed form replaces the `-f` conditional.
- F6: rejected for this PR (no Doppler call in a pull_request job). The work phase files a neutral tracking issue.
- F7: drop the dedicated `AFFECTED_*` block; it would have no consumer.
- F8: closed sets (a), (b) and (c), the exact `.gitignore` negation, and three apply workflows added to `pull_request.paths`.
- F9: read the stems from `@stems` in `trio-baseline.tsv`, with a floor of 3.
- F10: the column summary line prints in both modes.
- F11: no pin; one sentence in the fixture header.
- F12: a conditional-override paragraph in the dispatch order, with no renumbering.
- F13: the `-var-file` is the last element of `VAR_ARGS`.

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
  because ADR-317's tier comes from value exposure and this diff touches no value path.
- **Mitigations:**
  - At runtime, `kk_no_redeploy` requires every copy of the key to be `soleur/dev`. A prd key listed by mistake is still
    redeployed, and the guard refuses it with `internal_error` (F1).
  - Notify closes issues only when the verdict and the column both agree.
  - A `job_cancelled` with no failed upstream job turns the run red (F3).
  - The suite asserts:
    - every `KK_KEYS` member outside the column gets `run_redeploy=true`;
    - every column member has at least one copy, and all its copies are `soleur/dev`;
    - a prd key carrying the new verdict files `job_cancelled` and returns 1.

## Observability

```yaml
liveness_signal:
  what: the key-rotate verdict line (`key-rotate verdict=<token>`) in each rotation run log and step summary; the infra-validation plan job conclusion on every web-platform infra PR
  cadence: per rotation dispatch; per pull_request touching apps/web-platform/infra
  alert_target: the notify job's action-required issue (key-rotate) on any non-green write; the red required check on the PR (infra-validation)
  configured_in: scripts/key-rotate.sh (kr_ok/kr_refuse, kr_cmd_notify), .github/workflows/key-rotate.yml (notify job), .github/workflows/infra-validation.yml (plan job)
error_reporting:
  destination: GitHub issues labelled action-required (key-rotate notify job); GitHub check runs (infra-validation)
  fail_loud: "::error::key-rotate verdict=<token>" plus a non-zero job for every non-green verdict; a mismatched no-redeploy outcome files job_cancelled and the notify job exits 1 when no upstream job already failed (F3)
failure_modes:
  - mode: a prd-class key wrongly skips the redeploy
    detection: suite invariant rows fail in CI before merge; at runtime kk_no_redeploy rejects a key with a non-dev copy (guard refuses internal_error), and notify files job_cancelled and exits 1 for a skipped redeploy on a key outside the column
    alert_route: action-required issue on the owner's board
  - mode: a dev rotation ends green but notify files a spurious job_cancelled issue
    detection: the new notify rows in key-rotate-workflow.test.sh; at runtime the issue itself
    alert_route: action-required issue
  - mode: the PR plan still lacks a variable or the fixture violates a shape precondition
    detection: the plan (apps/web-platform/infra) job fails with the Terraform error text in its log and PR comment
    alert_route: red check on the PR
  - mode: an apply workflow starts consuming the inert fixture
    detection: pr-plan-inert-tfvars.test.sh row 6 (closed sets) fails in CI; the three other apply workflows of this root are in infra-validation pull_request.paths so the suite runs on a PR touching only them
    alert_route: red check on the PR
  - mode: the fixture is missing or untracked (gitignored) in the PR checkout
    detection: the plan step prints "::error::pr-plan-inert fixture missing (#13461)" and exits 1; suite row 1 fails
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
`infra-validation.yml`, which is pull_request only, and only for the `apps/web-platform/infra` root. The fixture is tracked and
shape-valid for every precondition that reads it. That workflow never spells a deploy-trio stem.

**Assembly.**

- **Chokepoint:** the plan step's `VAR_ARGS` array, the only place that adds the fixture.
- **Closed sets over the whole tracked tree** (`git ls-files`, excluding `knowledge-base/`):
  - every file naming the fixture path;
  - every `-var-file` token;
  - every tracked `*.tfvars*` file under the root.
- **Tracking:** git's ignore rules for the root (the exact `.gitignore` negation).
- **Single sources:**
  - shape: the `webhook_hmac_shape_ok` line of `server.tf`;
  - names: `variables.tf`;
  - stems: `@stems` in `tests/scripts/trio-baseline.tsv`.
- **Trigger set:** `infra-validation.yml` `pull_request.paths` covers every workflow that applies this root.

**Mutation matrix.** Each mutation is applied to a temporary copy and fed to the same check functions.

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `-var-file=tests/pr-plan-inert.tfvars` to `.github/workflows/apply-web-platform-infra.yml` (a SECOND consumer after the compliant first) | RED (row 6a, 6b) |
| 2 | Add `-var-file=tests/*.tfvars` (glob, no fixture name) to `scripts/inngest-key-rotate.sh` | RED (row 6b) |
| 3 | Copy the fixture to `apps/web-platform/infra/tests/pr-plan-inert.auto.tfvars` and track it | RED (row 6c, row 1 sibling-ignored check) |
| 4 | Revert the plan step to the silent `[[ -f ... ]]` form | RED (row 5) |
| 5 | Widen the plan job `if:` to `github.event_name == 'pull_request' \|\| github.event_name == 'push' && ...` | RED (row 5) |
| 6 | Shorten the webhook value to 31 characters | RED (row 3) |
| 7 | Add a `TF_VAR_webhook_deploy_secret` comment line to `infra-validation.yml` | RED (row 7) |
| 8 | Add a fifth assignment to the fixture, or misspell `webhook_deploy_secret_next` | RED (row 2) |
| 9 | Delete the `.gitignore` negation line | RED (row 1) |
| 10 | Make the tracked-file walk return zero files (own-dispatch: a scan that checked nothing) | RED (the floor row asserts the walk saw exactly `git ls-files \| wc -l` files) |

**Harness rows.**

- (a) Point the stem reader at an empty `@stems` line. The floor of 3 parsed stems must fail.
- (b) A non-canonical input that must PASS: a fixture copy whose webhook value is a different 64-character `[A-Za-z0-9]`
  placeholder containing `placeholder`. It passes rows 2-4.

**Anchor.**

- The shape regex is read from `server.tf`, never copied. A weaker regex is a `server.tf` diff, selected through
  `AFFECTED_INFRA_RUNNER_PATHS` (the `apps/web-platform/infra/` entry) and reviewed on its own.
- **Disclosed residuals:**
  - A comment-only alias spelling is not scanned by row 7. The census matches aliases in code lines.
  - A local `--affected` run of a diff that touches only the workflow does not select the suite (F7). CI's `pull_request.paths`
    does.

### Guard 2 — only `soleur/dev`-only keys skip the redeploy, and only they can end green without it

**Property.** The guard skips a key's redeploy, and notify accepts the run as green without one, only when BOTH hold:

- the key is listed in `KK_NO_REDEPLOY_KEYS`;
- at runtime the key has at least one copy, and every copy is `soleur/dev`.

Any other run whose redeploy was skipped or produced no verdict files an issue AND ends red.

**Assembly.** The three call sites that read the column: `kk_cmd_guard` (`run_redeploy`), `kk_cmd_apply` (the no-redeploy
`kr_ok`), `kr_cmd_notify` (the new arm); the data it quantifies over: `KK_KEYS` (every key) and `KK_COPIES` (every copy row of
every member), read by the single runtime predicate `kk_no_redeploy`. The workflow gate is the redeploy job's `if:` on
`run_redeploy`. The run-level outcome is notify's return code after `kr_file_issue`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `inngest_manual_trigger_secret_prd` to `KK_NO_REDEPLOY_KEYS` (a SECOND kind of member after compliant dev ones) | RED in CI (literal pin, copies invariant). At runtime the helper still returns 1, so the key redeploys, and the guard refuses `internal_error` |
| 1b | Drop the runtime copies check from `kk_no_redeploy` (membership only) | RED (the temp-`KK_COPIES` row with a prd copy on a listed key) |
| 2 | Replace `kk_no_redeploy "$key"` in the guard with `true` (every key skips) | RED (every-other-key `run_redeploy=true` loop) |
| 3 | Drop the `kk_no_redeploy "$key"` conjunct from the notify arm | RED (notify row (b): prd key + new verdict must file `job_cancelled`) |
| 4 | Make `kk_no_redeploy` always return 1 (own dispatch: the column read nothing) | RED (C2.1 dev `run_redeploy=false`, apply dev green row) |
| 5 | Emit the no-redeploy `kr_ok` before the post-state checks (reorder) | RED (C5.1 and C5.4: exactly one `verdict=` line, the refusal, and zero occurrences of the green token; `tail -1` alone would hide it) |
| 7 | Replace `kk_no_redeploy` with a check of `${KK_NO_REDEPLOY_KEYS[0]}` only | RED (the 7-key sourced row; the C2.14 loop; notify row (g) on the last member) |
| 8 | Drop the `av == rotate_ok_no_redeploy` or the `ra == success` conjunct from the notify arm | RED (notify rows (d), (e)) |
| 9 | Remove the F3 `return 1` | RED (notify rows (b), (d), (h) assert rc 1) |
| 10 | Remove the F2 exclusion | RED (notify row (f): no issue title holds the green token) |
| 6 | Remove `rotate_ok_no_redeploy` from `KR_VERDICT_TOKENS` | RED (B22, B22b, C0.1; `kr_out` would also drop the output) |

**Harness rows.**

- (a) The D1.5b `$KB` row also kills the apply-site mutant "`kk_no_redeploy` → `true`": a prd-class apply must not print the
  green token.
- (b) A non-canonical input that must PASS: notify row (g), which uses the last array member (`inngest_event_key_dev`) with
  `EFF_WRITE_STARTED=""` and seeded issues.
- (c) Every notify row asserts both the created log and the closed log, so an arm that returns 0 without closing anything fails.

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
| 8 | "Check any resource whose plan depends on these values (the hooks.json render) behaves with placeholders, and check variables.tf validation blocks so the placeholder shapes pass." [brief] | Reconciliation row 3; Phase 5 values; suite row 3 | mapped |
| 9 | "The `plan (apps/web-platform/infra)` job is green on an infra PR with no infra change." [issue #13461 acceptance] | AC-3.2 | mapped |
| 10 | "A test pins that the three variables get placeholders and that the PR plan job never names the real secrets." [issue #13461 acceptance] | Phase 5 step 4 (new suite) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/key-rotate.sh` (column, guard, apply, notify, kk_degrade) | asks 1-2 | asked |
| `.github/workflows/key-rotate.yml` (comments) | ask 3 ("accordingly") | inferred — justification: the header's THE ORDER block states every rotate redeploys; leaving it would make the workflow's own documentation false |
| `key-rotate-workflow.test.sh` | — | inferred — justification: the suite pins the token list, job matrix and guard outputs literally; without the update CI is red, and Guard 2 is enforced there |
| runbook `key-rotation.md`, ADR-317 | ask 3 | asked |
| health-colo probe files, `test-all.sh`, `test-affected-paths.sh` (removal), light manifests, `origin-tls-strict-flip.md` sentence | asks 4-5 | asked |
| `tests/pr-plan-inert.tfvars`, `infra-validation.yml` VAR_ARGS line | asks 6-8 | asked |
| `pr-plan-inert-tfvars.test.sh` + infra manifests | ask 10 | asked |
| `apps/web-platform/infra/.gitignore` negation | ask 6 | inferred — justification: `.gitignore:5` (`*.tfvars`) ignores the fixture; without the negation it is never committed and the fix is a no-op in CI |
| three `pull_request.paths` entries in `infra-validation.yml` | ask 10 | inferred — justification: three workflows that apply this root do not trigger the suite today. A PR that adds a fixture consumer to one of them would skip the pin the issue asks for (F8) |
| notify F2/F3/F4 and runtime copies check F1 in `scripts/key-rotate.sh` | ask 1 | inferred — justification: once a green no-redeploy outcome exists, a prd key that skips the redeploy must still end red and file an issue. Otherwise the change opens a silent fleet-wide 401 path (User-Brand Impact) |

### Split Assessment

- Subsystems touched: 5 — `.github`, `scripts`, `apps/web-platform`, `knowledge-base`, (tests via apps/web-platform/infra)
- Planned files: 18 (13 edited incl. 4 regenerated manifests, 2 created, 2 deleted) | Estimated changed lines: ~ 1,300 (of which ~620 are the two deleted probe files)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — natural seams are the three items; **declined by owner instruction** ("do all three in one PR", 2026-12-05). The items share no file except `scripts/lib/test-affected-paths.sh` and the manifests; the net authored diff excluding deletions is ~680 lines.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

### Item 1 (#11927)

- [ ] AC-1.1 `bash scripts/key-rotate.sh --print-contract` prints 38 tokens including `rotate_ok_no_redeploy` (suite C0.1, B22, B22b).
- [ ] AC-1.2 A compliant rotate guard for each of the three dev keys outputs `run_redeploy=false`, and for each of the other four keys `run_redeploy=true`. The suite takes both key lists from its own literals (count 4 derived). A listed key with a prd copy gets `run_redeploy=true` and a guard refusal `internal_error`.
- [ ] AC-1.3 A compliant dev-key rotate apply ends `verdict=rotate_ok_no_redeploy`, exit 0. In every dev refusal scenario `gh_output` holds exactly one `verdict=` line and the green token appears 0 times (Guard 2 #5). A prd-class rotate apply emits no green verdict.
- [ ] AC-1.4 Layer A: for `ROT_DEV`, `redeploy` and `clear` are skipped and `notify` runs; for prd `ROT`, the matrix is unchanged.
- [ ] AC-1.5 Notify rows (a)-(h) of Phase 2 step 8 are green:
  - the dev close (closed `'11 '`, created 0);
  - a prd key with the token files `job_cancelled` and returns 1;
  - a cancelled or failed apply carrying the token files `job_cancelled` with the F4 sentence, and no title holds the green
    token;
  - each case where no upstream job failed returns 1.
- [ ] AC-1.6 `KK_NO_REDEPLOY_KEYS` is pinned as a literal; every member has at least one copy and only `soleur`/`dev` copies in `KK_COPIES`; plan mode prints the column summary line (F10).
- [ ] AC-1.7 Added lines only:
  - `git diff -U0 origin/main...HEAD -- scripts/key-rotate.sh .github/workflows/key-rotate.yml | grep -E '^\+[^+]' | grep -inE 'webhook_deploy_secret|cf_access_client|doppler (run|secrets (download|substitute))'` prints nothing;
  - `git diff --quiet origin/main...HEAD -- .github/actions/dispatch-web-redeploy/track.sh .github/workflows/inngest-key-rotate.yml scripts/inngest-key-rotate.sh` exits 0.
- [ ] AC-1.8 Runbook and ADR:
  - the new token is a backticked cell in the Refusals and Verdicts tables (B22c green);
  - `grep -c 'rehearsal of the route' key-rotation.md` is 0;
  - `grep -c 'dev keys: none' key-rotation.md` is 0;
  - the dispatch-order override paragraph names `inngest_manual_trigger_secret_prd`;
  - `grep -c 'Amendment (2026-12-05' ADR-317-*.md` is 1;
  - `grep -c 'see Amendment 2026-12-05' ADR-317-*.md` is 2.

### Item 2 (probe retirement)

- [ ] AC-2.1 `git grep -n 'health-colo-capture-12846' -- ':!knowledge-base/project/'` prints nothing.
- [ ] AC-2.2 `git diff --numstat origin/main...HEAD -- scripts/suite-shard-legs.tsv scripts/suite-durations.tsv` shows `0 1` for each, and the infra manifests gain only the new suite's row. `lint-orphan-test-suites` is green in CI.
- [ ] AC-2.3 `origin-tls-strict-flip.md` Deadline paragraph records the tracker's PASS close and the retirement; no archived plan is in the diff (`git diff --name-only origin/main...HEAD | grep -c '/archive/'` is 0).

### Item 3 (#13461)

- [ ] AC-3.1 `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` is green in CI with rows 1-7 plus the Guard 1 mutation and harness rows. `git ls-files --error-unmatch apps/web-platform/infra/tests/pr-plan-inert.tfvars` exits 0.
- [ ] AC-3.2 This PR's `plan (apps/web-platform/infra)` job is green. The PR touches `apps/web-platform/infra/`, so the root is in the plan matrix, and the job log no longer shows "No value for required variable".
  - "Attributable" means update or replace only. The four variables are `sensitive`, so the plan prints `(sensitive value)`, and
    creates carry the placeholder by construction.
  - The `Plan:` line and the address/action list must equal those of the latest `main`-based PR plan run that got past variable
    evaluation. If no such run exists, they must equal a second run of this PR made after a commit that changes only the fixture's
    webhook value (use the harness-(b) value, then revert it).
- [ ] AC-3.3 `git diff -U0 origin/main...HEAD -- .github/workflows/infra-validation.yml | grep -E '^[+-][^+-]' | grep -icE 'webhook_deploy_secret|cf_access_client'` is 0 (the `--preserve-env=` line is neither added nor removed).
- [ ] AC-3.4 The trio census (`tests/scripts/trio-baseline-census`) and the gitleaks check are green in CI; `tests/scripts/trio-baseline.tsv` and ADR-241 have no diff.

### Cross-cutting

- [ ] AC-X.1 PR body: `Closes #11927`, `Closes #13461` in the body; `## Changelog` section; `semver:patch`.
- [ ] AC-X.2 `gh run list --workflow key-rotate.yml --event workflow_dispatch --created '>=2026-12-05' --json databaseId --jq length` and the same query for `apply-web-platform-infra.yml` return no run started by this session. Neither workflow is dispatched in the work phase, and no Doppler write is made.
- [ ] AC-X.3 The F6 tracking issue exists (neutral wording, current infra milestone), and the plan's residual cites its number.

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
- unit: Given notify with (success, `rotate_ok_no_redeploy`, skipped) for a dev key, then earlier issues close. For a prd key, `job_cancelled` is filed and notify returns 1.
- unit: Given a listed key whose `KK_COPIES` has a prd row, then `kk_no_redeploy` returns 1 and the guard refuses `internal_error`.
- unit: Given apply failure or cancel carrying the green token for a dev key, then `job_cancelled` is filed with the "value landed" sentence.
- unit: Given the plan step with the fixture deleted, then `::error::` and exit 1 (suite row 5 pins the form).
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
- `key-rotate-workflow.test.sh` has an 840 s bound, and new rows add wall time.
  - Reuse existing guard runs (C2.12b, C2.13b, C2.14) and stub fixtures.
  - The new mutation-battery expectations change literals only; they add no runs.
- F6 residual: after this PR the PR plan no longer proves the three variables are absent from soleur/prd_terraform. Tracking
  issue #13587; checking runs outside pull_request.
- F3 changes run conclusions. A key-rotate run that files `job_cancelled` with no failed upstream job now ends red, so an
  operator sees a red run where today they see a green one. The runbook line (Phase 3) explains it.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not name the new token backticked inside another verdict row's cell in the runbook (B22e-class control blinding).
- The fixture must never be renamed to `terraform.tfvars` / `*.auto.tfvars` or moved to the root: every plan and apply would load
  it and push the placeholder webhook secret to hosts.
- The trio census drops whole-line `#` comments that contain no `$` (`test-trio-baseline-census.sh` header, lines 41-44).
  "No trio spelling in `infra-validation.yml` comments" is therefore enforced by suite row 7, not by the census.
- `apps/web-platform/infra/.gitignore` ignores `*.tfvars`. Commit the fixture only after the exact negation line is in place,
  and confirm it with `git ls-files`. A plain `git add` drops it silently.
- Never put a Doppler call in the pull_request plan job (F6). A one-token edit of `--only-names` would print the config's values
  into a public log.
