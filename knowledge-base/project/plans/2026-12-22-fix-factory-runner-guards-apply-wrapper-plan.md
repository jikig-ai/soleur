---
title: "fix(factory-runner): guards and apply wrapper hardening before Apply 0"
type: fix
date: 2026-12-22
slug: fix-factory-runner-guards-apply-wrapper
branch: feat-one-shot-14501-runner-guards-apply-wrapper
issue: 14501
refs: [14500, 14460, 14550, 14503, 14504, 14327, 14450]
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# fix(factory-runner): guards and apply wrapper hardening before Apply 0

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

PR 1 of the factory-runner residual batch. It lands the two controls that the CTO ruling on #14500 made conditions of
splitting the Terraform root later instead of now, and it scopes the wrapper's credentials per stage:

1. `runner-apply.sh` refuses unless `apps/factory-orchestrator` is byte-for-byte what `origin/main` holds, and it runs
   the static window before it plans or applies.
2. The static window refuses `core::file(...)` and `core::templatefile(...)`.

It also closes the listed items of #14501, #14460 and #14550. Nothing here runs an apply, and nothing here discharges
the #14503 holds. Every issue is linked with "Ref", because each keeps items for a later PR.

**Not in this PR:** the root split (#14500), CV4-1 (PR 2), the ARC-2 allowlist entries (#14327), client-secret rotation
(#14450), #14440, and the CS2 shadowed arms (closed by ruling: do not delete them).

## Research Insights

**Premise validation (2026-12-22).** #14500, #14501, #14460 and #14550 are open. The branch base equals `origin/main`
`0ecfabfd7a`. No open PR touches these files. Four premises needed correcting:

| Claim | What the code shows | Plan response |
|---|---|---|
| "A regex required-separator mutant survives" (#14501 TD) | The two regexes it was filed against already have killers: dropping the `?` reds PC29 and M17-M20 (`runner-plan-shape.sh`) and R1r56 (`runner-closed-sets.sh`). The same mutant does survive in the two newer F23 regexes: 288/0 with either one mutated. | Two fixture rows for the F23 regexes |
| TD-3: give the projectId row an upper-case tenant | `SEGMENT_ID_RE` is lower-case only, so an upper-case projectId is refused for its shape and the row would pass for the wrong reason. `opKey` is the only field that admits upper case. | Put the upper-case row on `opKey`; drop "(any case)" from the projectId row |
| ARC-3: the addendum lacks the lock-file, `provider =`, module, heredoc and override rules | Addendum 2026-12-21b lists all five under "The round-4 rules stay". | Already met; the new addendum adds `dynamic` and the namespaced spelling |
| Runbook §3.1: the revert leaves `worker.tf` with no `cloudflare_workflow` | `cloudflare_workflow.factory_run` remains, so the type stays in `NONRUNNER_TYPES`. | Correct §3.1 |

**Measurements.**

- CV-P3-1 is real. On Terraform 1.10.5, `show -json` of a plan with `dynamic "rule" { for_each = [var.x] }` lists only
  `name` under `configuration...expressions`. `steady` therefore cannot see a reference inside a dynamic block.
- `core::file(...)`, `core :: file(...)` and `core/**/::/**/file(...)` all evaluate on 1.10.5. Removing `:` from the
  lookbehind of `FILE_FUNC_RE` catches each one and keeps the real tree's four allowlisted calls at four.
- `main.test.sh --guard-only` under `env -i`: 232 rows, 0 failed, no Terraform needed. It took 9.6 s on an idle machine
  and 20 to 29 s on a busy one. `terraform fmt -check -recursive` took 0.23 s.
- `terraform output -raw` and `show -json <plan>` need no variables on 1.10.5 (CI pin) and 1.17.3 (first on PATH here,
  so what the wrapper resolves). Both runs used a local backend. **The s3 backend is untested.**
- The tree-check prototype refused all 11 bad states in a scratch repository: modified, staged, deleted, mode change,
  `rm --cached`, assume-unchanged, skip-worktree, ignored `x.auto.tfvars`, ignored `override.tf`, a symlink and a nested
  repository. It passed a clean tree, a tree with only `infra/.terraform/`, an edit outside the app and an empty directory.
- VF-1 is real: the suite stays 288/0 without `env -i` and the `GITHUB_*` line. The five candidate F23 rows were run
  against five mutants; each mutant failed exactly its own row.
- shellcheck 0.9.0 reports SC2015 at 12 lines, not nine: also `runner-apply.sh` (the minted-token shape check),
  `runner-decommission-offtf.sh` and `runner-observability-probe.sh`.
- `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` pins how many lines of `runner-apply.sh` (8) and
  `runner-closed-sets.sh` (11) name an auto-loaded tfvars file. Both counts move with this PR.

**Property List.**

1. Terraform never plans or applies configuration that is not on `origin/main`.
2. The static window has passed on the tree being planned.
3. A Terraform process holds only the credentials its set and verb need.
4. The static window sees every spelling of a file-reading call, and refuses what the plan binding cannot see.
5. An attended operator command can be run as printed, and a diagnostic never contradicts itself.
6. Each guard has a row that goes red when the guard is reverted.

**Cut List.**

- Dual-mode `runner-closed-sets.sh` (property 2): `main.test.sh --guard-only` already runs it standalone.
- The old `runner.auto.tfvars` comparison (property 1): the whole-tree check covers it, so it is replaced.
- A shellcheck row for the SC2015 lines: it would differ between 0.9 and 0.12; a text row covers the class.

**Learnings applied.** Assert an exact env-name set, not an `env -u` list
(`2026-09-24-i-mirrored-the-applys-token-line-and-not-the-job-around-it.md`). A mutation row proves its mutant landed
(`2026-11-02-mutant-rows-that-never-ran-read-as-caught-cve-scan-2a.md`). State the threat model first
(`2026-12-22-a-guard-with-no-threat-model-grew-an-evasion-list-every-round.md`). Regenerate `model.likec4.json` after a
`.c4` edit (`2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`).

**Skipped research.** Community and functional-overlap discovery and external research: this edits private guards for one
Terraform root, and no registry component or outside source could replace them.

## Design

### Order of gates in `runner-apply.sh`

Rulings D1 to D4 are in `knowledge-base/project/specs/feat-one-shot-14501-runner-guards-apply-wrapper/decision-challenges.md`.

| Step | Plan run | `--apply` run | `--preflight` run |
|---|---|---|---|
| 1. Environment closed, arguments parsed, tmpfs checked | yes | yes | yes |
| 2. `stage_check`: fetch; resolve `origin/main` to one SHA (`MAIN_SHA`); tree check; parse stage and enabled flag; set-to-stage rule; commit ancestry | yes | yes | yes, before the disposable writes |
| 3. Credentials this set needs are present, by name | yes | yes | its own list, plus the AWS keys when it reads the tunnel id |
| 4. Static window: `terraform fmt -check -recursive`, then `main.test.sh --guard-only` | yes | yes | no (it plans nothing) |
| 5. Recorded tree id equals the current one | records it | compares it | no |
| 6. Terraform | plan | show, then mint, re-plan or apply | `output` only |

`plan_into` repeats the tree check (no fetch) immediately before each `terraform plan`, so the minted re-plan runs on
the tree the window judged.

### Tree check

`APP=apps/factory-orchestrator`. Any failed git command refuses. Each refusal names at most 20 paths.

1. `git ls-files -v -- $APP` has only tag `H` (refuses assume-unchanged and skip-worktree entries).
2. `git diff --no-ext-diff --no-textconv --name-only $MAIN_SHA -- $APP` is empty. The message keeps the words
   `differs from origin/main`.
3. `git ls-files --others -- $APP`, **without** exclude rules, lists nothing outside `$APP/infra/.terraform/`.

| Path | Treatment |
|---|---|
| Saved plan, `plan.json`, logs | Outside the repository (`$XDG_RUNTIME_DIR/factory-runner-apply/`), so never seen. `plan.*/tree` holds the app tree id; a missing or different id refuses `--apply` with "re-plan" |
| `infra/.terraform/` | The one allowed untracked path: `terraform init` creates it. `TF_WORKSPACE=default` is exported because it can hold a workspace selection |
| `infra/.terraform.lock.hcl`, `worker/dist/*.js` | Tracked, so they must equal `origin/main` |
| Ignored files Terraform loads (`x.auto.tfvars`, `override.tf`) | Refused by name, even though `.gitignore` hides them |
| Other ignored files (`crash.log`, `tfplan*`, `*.tfstate`, `node_modules`) | Refused by name; delete them. The Worker has no dependencies, so `node_modules` is not expected |

The check covers this app only. A change elsewhere on `main` does not refuse, and a move of `origin/main` inside the app
between plan and apply does: re-plan.

### Credential matrix

One function, `set_creds`, derives this for plan and apply. `unset` and `export` run inside the `factory_tf` subshell,
so the parent keeps the raw names that the mint, quiesce and pause calls need.

| Variable | Exported when | Source |
|---|---|---|
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | every verb | s3 backend |
| `TF_VAR_cf_factory_api_token`, `TF_VAR_doppler_token_tf` | plan, apply | required variables; both providers are used at every stage |
| `TF_VAR_factory_supabase_url`, `TF_VAR_factory_supabase_service_role_key` | plan, apply | required variables, mapped in the inner shell with `${VAR:?}` |
| `TF_VAR_hcloud_token_factory` | plan, apply, and `runner_enabled = true` | `runner_guard` precondition 2; the volume is unstaged |
| `TF_VAR_cf_api_token_dns_edit` | plan, apply, and (stage `host` or `tunnel_up`, or set `rollback-host-to-access`) | precondition 5; the rollback still refreshes and deletes the DNS record that is in state |
| `TF_VAR_runner_doppler_read_token` | the minted re-plan and its apply | mint |

Expected rows, with "base" for the four always-required variables plus the AWS pair:

| Set | Committed stage / enabled | Hetzner | DNS |
|---|---|---|---|
| `none` (Apply 0) | none / false | no | no |
| `access` | access / true | yes | no |
| `host`, `host-replace`, `generation-rotation`, `callback-rotation`, `rollback-tunnel_up-to-host` | host / true | yes | yes |
| `tunnel_up`, and `host-replace` or a rotation at that stage | tunnel_up / true | yes | yes |
| `rollback-host-to-access` | access / true | yes | **yes** (the one exception) |
| `rollback-access-to-none` | none / true | yes | no |
| `steady`, `revert-worker` | whatever is committed | iff enabled | iff host or tunnel_up |

- A needed credential that is absent is refused by name (exit 10) before any Terraform call. One that is not needed is
  not exported at all, so the provider sees null, not an empty string.
- `output` and `show` get the AWS pair only and skip the inner doppler run. An unknown verb is refused.
- Inside the subshell every exported name is unset except `HOME PATH LC_ALL TF_PLUGIN_CACHE_DIR` and the names exported
  for this call. The inner run becomes `doppler run -p soleur -c dev --only-secrets
  NEXT_PUBLIC_SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY --preserve-env=<exported names>`, and the inner shell unsets those two
  raw names before it execs Terraform.
- `runner_stage` must be one of its four values and `runner_enabled` exactly `true` or `false`; otherwise refuse.
- The suite's table is keyed by the set names in `runner-expected-sets.json`. A new set without a row goes red, so the
  later decommission and `token-rotation` sets must state their credentials.

## Item map

Every item in the brief. "Red on revert" names the row that fails when the change is undone. Paths are under
`apps/factory-orchestrator/infra/` unless they start with another root. RS = `scripts/runner-scripts.test.sh`,
CS = `tests/runner-closed-sets.sh`, MT = `main.test.sh`, HT = `apps/factory-runner/host/host.test.sh`.

| Item | Change | File | Red on revert |
|---|---|---|---|
| A1 scoped exports | `set_creds`, verb split, subshell scrub, `--only-secrets` | `scripts/runner-apply.sh` | RS: exact env-name set at the Terraform stub, per set; raw names absent; missing credential refused by name |
| A2a tree check | `tree_check`, recorded tree id | `scripts/runner-apply.sh` | RS: one row per state in the tree-check table; stale and missing tree id |
| A2b static window | `static_window` | `scripts/runner-apply.sh` | RS: order row; failing window or fmt stops before Terraform; one end-to-end row with the real `main.test.sh` |
| CV-P2-1 | drop `:` from the `FILE_FUNC_RE` lookbehind | CS | CS: `core::file`, `core::templatefile` in a non-runner and a runner file |
| CV-P2-2 | dated correction | ADR-352 | grep in Acceptance Criteria (prose) |
| ARC-1 | `revert-worker` set; `SETS`, header, DNS and heartbeat rules like `steady`; unknown set refused in the DNS case | `runner-expected-sets.json`, `scripts/runner-apply.sh`, `scripts/runner-plan-shape.sh` (header), CS, runbook §3.1 | RS: preflight at stages none, host and tunnel_up; CS: `want_sets`, admit row, refuse row |
| ARC-2 runbook | §5 through `runner_apply steady --dispatch-mode` | runbook §5 | grep in Acceptance Criteria (prose) |
| AN2-1, PE2-3, CQ2-2 | revoke branch says "heartbeat not checked (probe rc=N)" for rc other than 0 and 2; rc 78 gets its own cause | `scripts/runner-apply.sh` | RS: revoke branch at rc 0, 2, 3 and 78 |
| AN2-2 | one constant holds the full doppler-wrapped probe command | `scripts/runner-apply.sh` | RS: every line that names the probe holds the full form |
| AN2-3 | refusals name the allowlist constant and say widening it needs review | CS | CS: per allowlist-backed refusal, the mutant's message holds its constant |
| ARC-3 | verified already met; `dynamic` and namespaced calls added to the list | ADR-352 | grep in Acceptance Criteria (prose) |
| ARC-4 | tie `DEEP_ALLOW` values to `local.runner_purge_workflow_name` | RS | RS: the row itself; mutant renames the local |
| PE2-1 | derive every function that assigns `_PENDING_TMP`; refuse a pipe, process substitution, `$( )` or `&` at its call sites, across line continuations | `apps/factory-runner/host/host.test.sh` | HT: fixtures `x \| _atomic_write`, the same split over two lines, `x \| _shred_cloud_init`; must-pass: the committed file and `bootstrap.sh`'s own stdin helper |
| CV-P3-1 | refuse `dynamic` blocks outside `runner-*.tf` | CS | CS: refused in `worker.tf`; must-pass in a runner file |
| CV-P3-2 | strip trailing and block comments in the `REF_ALLOW` drift row (reuse `hb_strip`, moved above its first use) | RS | RS: fixture with a runner name only in a trailing comment |
| CV2-1 | build R1r71's call from `CLOUD_INIT_INPUT_KEYS` | CS | CS: R1r71 asserts the injected text is an allowlist entry of another file |
| CV2-2 | swap one key's value in a `runner-host.tf` render | CS | CS: new row |
| CV2-3 | mark the Sentry edge's technology as planned | `model.c4`, regenerated `model.likec4.json` | existing model-freshness suite |
| CV3-1 | pin the DNS record's `name` and `content` | CS | CS: two mutants |
| CV3-2 | parse major and minor; any major above 1 runs the twin; unparseable version is `bad` | MT | MT: five verdict rows (1.10.5 skip, 1.11.0 run, 2.0.0 run, empty bad, garbage bad) |
| CV3-3 | drop the dead `state_volume_id` key from `runner_cloud_init_inputs` only | `runner-host.tf`, CS | CS: new row, the locals map holds no `state_volume_id`; R1r18 re-aimed at `worker_origin` |
| CV3-4 | reword "outside tests/" | `tests/tf-1.11/runner-render.tftest.hcl`, MT | grep in Acceptance Criteria (comments) |
| TD regex mutant | fixtures without separators for the two F23 regexes | RS | RS: both rows, proven against their mutants |
| SC2015 | split the 12 `A && B \|\| C` lines | six scripts | RS: text row, no `&& ... \|\| <die, usage, continue>` line in a non-test script |
| CS2 | closed by ruling | none | not applicable: nothing changes |
| S-03 | `stat -f -c %T` of `XDG_RUNTIME_DIR` must be `tmpfs` | `scripts/runner-apply.sh` | RS: stub answers `ext2/ext3`, refused before any call; static row pins `/usr/bin/stat` |
| PR-04 | exit 64 reads "usage or a refused environment or input"; exit 1 "refused by a check, or failed". Codes unchanged | six script headers, the rc 64 text in `obs_cannot_answer` | RS: header row over every script that exits 64 |
| TD-3 | upper-case tenant row on `opKey` | `apps/factory-runner/test/dispatch.test.ts` | that row, when `.toLowerCase()` is dropped from the value side |
| TD-4, PR-09, SA-C2 | `DTF_STANDIN` in the shared helper; four callers and the suite read it; decommission sources the helper before it compares | `scripts/lib/runner-http.sh` and four callers | RS: equals the loader's `readonly DTF_STANDIN` line; literal appears in one file only |
| VF-1 | two arm fixtures: an inherited variable, and the `GITHUB_*` values | RS | proven: each fails without its hardening line |
| VF-2 | fixture with an indented `source "${SCRIPT_DIR}/lib/..."` | RS | proven: fails with the finder narrowed |
| VF-3 | `glob:apps/web-platform/infra/*.tf` replaces the single file | `scripts/lib/test-affected-paths.sh` | RS: the array holds the glob |
| VF-4 | comment says some reads are left and fail closed | RS | RS: fixture `${NAME%x}` is refused |
| VF-5 | reword as a post-apply check; the pre-merge control is that the PR deletes nothing else | runbook §7.3 | grep in Acceptance Criteria (prose) |

## Files to Edit

| File | Why |
|---|---|
| `apps/factory-orchestrator/infra/scripts/runner-apply.sh` | A, ARC-1, AN2-1, AN2-2, S-03, PR-04, TD-4, SC2015 |
| `apps/factory-orchestrator/infra/scripts/lib/runner-http.sh` | `DTF_STANDIN` |
| `apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh` | TD-4, SC2015, PR-04 |
| `apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh` | TD-4, SC2015, PR-04 |
| `apps/factory-orchestrator/infra/scripts/runner-decommission-offtf.sh` | TD-4, SC2015, PR-04 |
| `apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh` | SC2015, PR-04 |
| `apps/factory-orchestrator/infra/scripts/runner-access-jwt-probe.sh` | PR-04 header |
| `apps/factory-orchestrator/infra/scripts/runner-plan-shape.sh` | header set list only |
| `apps/factory-orchestrator/infra/runner-expected-sets.json` | `revert-worker` |
| `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` | rows; `RS_MIN_CASES` raised by the rows added |
| `apps/factory-orchestrator/infra/tests/runner-closed-sets.sh` | rules and rows; `RCS_MIN_STATIC` and `RCS_MIN_TOTAL` raised by the rows added |
| `apps/factory-orchestrator/infra/main.test.sh` | CV3-2, CV3-4 |
| `apps/factory-orchestrator/infra/runner-host.tf` | CV3-3 |
| `apps/factory-orchestrator/infra/tests/tf-1.11/runner-render.tftest.hcl` | CV3-4 header |
| `apps/factory-runner/host/host.test.sh` | PE2-1; `MIN_CASES` raised by the rows added |
| `apps/factory-runner/test/dispatch.test.ts` | TD-3 |
| `scripts/lib/test-affected-paths.sh` | VF-3 |
| `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` | the two pinned line counts |
| `knowledge-base/engineering/architecture/diagrams/model.c4` | CV2-3 |
| `knowledge-base/engineering/architecture/diagrams/model.likec4.json` | regenerated by `scripts/regenerate-c4-model.sh` |
| `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md` | new dated addendum |
| `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` | §3.0, §3.1, §5, §7.3 |

## Files to Create

None beyond this plan, `tasks.md` and `decision-challenges.md`.

## Open Code-Review Overlap

Checked 2026-12-22 against the open `code-review` issues.

- #14550: **fold in** VF-1 to VF-5 (this scope). Its five comment items stay for PR 4.
- #14541 (the HCL comment-strip awk is copied across five suites): **acknowledge.** This PR moves `hb_strip` within its
  own file and adds no copy.
- #14542 (heartbeat `.tf` files not declared for another suite): **acknowledge.** Same fix shape as VF-3, different suite.

## Implementation Phases

Write each failing row before its change. All Terraform use is offline: `fmt`, `validate -backend=false`, mocked tests.

**Phase 1: sandbox fixtures (no behaviour change; the suite stays green).** The new gates would otherwise turn existing
rows red for the wrong reason.

- `write_tfvars` takes the enabled flag; `none` for Apply 0 commits `false`.
- `apply_env` carries the full synthetic credential set. Rows that test an absent credential remove it by name.
- Commit a stub `main.test.sh` to the sandbox origin. It logs its environment names and exits with a code read from
  `$T/state`, outside the repository.
- The Terraform stub gains `fmt`, and logs its verb and exported names per call. The doppler stub accepts the new
  argument order and still refuses any other.
- Add a `STAT=/usr/bin/stat` line to the wrapper and rewrite it in the sandbox: CI's temporary directory may not be tmpfs.
- Mutant copies of scripts (`cenmut-*.sh`, `pin_row`'s `@M@`) must not sit untracked under the app. Mutants of
  `runner-apply.sh` run from a second sandbox clone where the mutant is committed and pushed to that clone's own origin.

**Phase 2: the two controls (A2a, A2b, CV-P2-1).** Never moved out of this PR.

**Phase 3: scoped credentials (A1, S-03, TD-4, PR-04).** Preflight requires the AWS keys by name for a set that reads the
tunnel id, and stops hiding that call's stderr.

**Phase 4: `revert-worker` (ARC-1) and the diagnostics (AN2-1, AN2-2, PE2-3, CQ2-2).**

**Phase 5: static window and suite rows** (AN2-3, ARC-4, CV-P3-1, CV-P3-2, CV2-1, CV2-2, CV3-1 to CV3-4, TD, SC2015,
PE2-1, TD-3, VF-1 to VF-4). Then raise the three floors to the measured counts and update the two line-count pins.

**Phase 6: records** (ADR-352, runbook, C4). Runbook changes beyond the listed items, each needed because this PR
changes the behaviour the text describes:

- §3.0: the gates, the matrix, and the preflight (it does run `terraform output`; it now checks the tree first). The
  read-only `factory_tf` helper keeps only the AWS keys.
- §3.1: `terraform init -input=false -lockfile=readonly` before the first plan. No init step is written down today, and a
  `-backend=false` leftover from a test run would stop Apply 0 at plan. `build-worker.ts --check` stays, because the
  wrapper's window skips bundle parity when `bun` is not on its closed PATH.
- §3.1: a partly failed apply is refused on retry (the remaining changes are a subset of the set). Stop there and get a
  ruling; do not bypass the guard.
- §3.0: a base-image digest bump in `apps/web-platform/Dockerfile` without the matching runner default blocks every set.
  The remedy is a reviewed PR. There is no bypass flag, and token revocation does not use this wrapper.

**Size fallback (the ruling's dissent).** If the diff is too large to review, move these P3 rows to a follow-up in this
order: CV2-1, CV2-2, VF-4, CV3-4, SC2015. Never A1, A2 or CV-P2-1.

## Guard Contract

**Threat model: accidental regression**, as in ADR-352. A deliberate, obfuscated edit is Residual R-confinement and a
review matter. An evader can edit these tests too, so evasion shapes are not chased.

### Guard 1 — tree equality

**Property.** No `terraform plan` or `apply` runs on configuration that differs from `origin/main` at the SHA fetched by
that run.

**Assembly.** Everything Terraform reads from the checkout sits under `apps/factory-orchestrator`, so the check
quantifies over that directory as git lists it: index entries and their flags, content against `MAIN_SHA`, and every
untracked path with no exclude rules. There are two chokepoints: `stage_check`, which every invocation passes, and
`plan_into`, which every plan passes. The saved plan is bound by the tree id recorded beside it. The anchor is
`origin/main`, which a local commit cannot move.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Edit a tracked `.tf` file, staged or not | RED |
| 2 | Commit locally without pushing | RED |
| 3 | Add an ignored `x.auto.tfvars` after a permitted `infra/.terraform/` | RED |
| 4 | Restore `--exclude-standard` in the untracked listing | RED (row 3 fails) |
| 5 | Set `skip-worktree` or assume-unchanged on an edited file | RED |
| 6 | Delete the check from `stage_check`, or make a failed `git diff` count as empty | RED |
| 7 | Move `origin/main` inside the app between plan and `--apply` with the checkout updated | RED (recorded id) |
| 8 | Move the check after the disposable preflight writes | RED (request log not empty) |
| 9 | Delete the repeat in `plan_into`; the mint stub edits a file | RED |
| 10 | Must pass: an edit outside the app, an empty directory, `infra/.terraform/` present | PASS |

### Guard 2 — static window before Terraform

**Property.** No plan, mint or apply happens in a run whose static window did not pass.

**Assembly.** One call site in the main flow, before both the plan and the `--apply` branches, that uses exit codes and
nothing else. It runs under `env -i`, so no credential reaches it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the call | RED |
| 2 | Move it after the plan, or after the mint | RED (order in the stub log) |
| 3 | Ignore its exit code | RED |
| 4 | Drop `fmt -check` | RED |
| 5 | Run it with the caller's environment | RED (exact env-name set) |
| 6 | Real `main.test.sh` over a tree with `core::file(` committed | RED, naming the refusal |
| 7 | Must pass: the committed tree | PASS |

### Guard 3 — credential matrix

**Property.** A Terraform process sees exactly the credential names in the matrix for its set, committed stage and verb.

**Assembly.** `factory_tf` is the one function that starts Terraform with credentials, and `set_creds` is the one place
that decides them. The suite compares the names the Terraform stub logs with a table keyed by every set in
`runner-expected-sets.json`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Export the Hetzner token at `none` | RED |
| 2 | Drop the `rollback-host-to-access` exception | RED |
| 3 | Leave one raw name in the environment | RED |
| 4 | Drop `--only-secrets` (the stub then injects a canary name) | RED |
| 5 | Export an empty string for a credential that is not needed | RED |
| 6 | Give `output` or `show` a provider credential | RED |
| 7 | Add a set to the JSON without a table row | RED |
| 8 | Garble `runner_stage` or `runner_enabled` | RED |
| 9 | Must pass: `steady` at each of the four stages | PASS |

### Guard 4 — root window additions

**Property.** No root `*.tf` file calls a file-reading function outside `FILE_CALL_ALLOW` in any spelling Terraform
accepts, and no non-runner file holds a `dynamic` block.

**Assembly.** `scan_root` walks every `*.tf` in the directory and judges canonical, comment-stripped text.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `core::file("x")` in `worker.tf` | RED |
| 2 | `core::templatefile(...)` in a runner file, after its two allowlisted calls | RED |
| 3 | Put `:` back in the lookbehind | RED (rows 1 and 2 fail) |
| 4 | `dynamic "x"` in a non-runner file | RED |
| 5 | Empty root directory | RED (existing totality row) |
| 6 | Must pass: `dynamic` in a runner file; the word "dynamic" in a comment | PASS |

## Risks and Mitigations

- **`show` or `output` may need more than the AWS keys on the s3 backend.** Untested, and it cannot be tested without
  real state. `show` runs before any mint or write, so it fails closed. The D3 dissent names the fix.
- **The brief says the window runs "before every plan".** It runs once per invocation, before both plans of that
  invocation, and the tree check in `plan_into` binds the second plan to the judged tree (D1).
- **The window adds 10 to 30 s to each run.** Accepted for an attended command.
- **`origin/main` is shared by all worktrees.** Resolving it once per run stops another session's fetch from moving it.
- **PR 3 (#14450)** gets what it needs: a literal `client_secret_version` is bound to `main` by Guard 1, and its
  `token-rotation` set must add a row to the credential table.
- **Precedent.** The environment scrub follows the closed-environment prologue already in these scripts. The tree check
  has no precedent in the repository; review it closely.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The staging factory-runner cannot be planned or
  applied until the wrapper is fixed, and it holds synthetic tenants only.
- **If this leaks, the user's data is exposed via:** no customer data is in scope. A regression could hand a Terraform
  process the factory Cloudflare, Doppler or Hetzner token at a stage that does not need it, as every stage does today.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** staging only, synthetic data, and an attended command; the change narrows
  existing credential exposure.

`threshold: none, reason: the touched infra paths serve a staging root with synthetic tenants, and no apply runs from this PR.`

## Observability

```yaml
liveness_signal:
  what: "runner-apply.sh prints one named refusal or success line on stderr per gate"
  cadence: "per attended run"
  alert_target: "the attending agent session"
  configured_in: "apps/factory-orchestrator/infra/scripts/runner-apply.sh"
error_reporting:
  destination: "stderr and exit code of the attended command; there is no unattended run of this root"
  fail_loud: "runner-apply: refused: <cause>, exit 1; a missing credential exits 10"
failure_modes:
  - mode: "checkout differs from origin/main, or holds a stray file"
    detection: "tree_check names the paths and exits 1"
    alert_route: "the attending agent session"
  - mode: "static window or fmt fails"
    detection: "static_window prints the FAIL lines and exits 1"
    alert_route: "the attending agent session"
  - mode: "a credential the set needs is absent"
    detection: "exit 10 with the variable name, before Terraform starts"
    alert_route: "the attending agent session"
  - mode: "the observability probe cannot answer after an apply"
    detection: "probe_cannot_answer rc=N with its cause and a runnable command"
    alert_route: "the attending agent session"
logs:
  where: "plan and apply logs in the 0700 tmpfs directory; removed when the run ends"
  retention: "the run"
discoverability_test:
  command: bash -c 'bash apps/factory-orchestrator/infra/scripts/runner-apply.sh 2>&1; true'
  expected_output: "usage: runner-apply.sh"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-352 with one dated addendum, "Addendum — 2026-12-22 (#14501): guard corrections and the apply wrapper". The
2026-12-21b text stays as written. The addendum records:

- **Properties that rest on the static window alone (CV-P2-2):** runner names reached through a `locals` body, a variable
  `validation` block, an `import` block or a `dynamic` block. `steady` cannot see them, so "defense in depth, not the
  boundary" overstated `steady` for these.
- **CV-P2-1:** "file-reading functions are refused in every root `*.tf`" was false for `core::` spellings until this PR.
- **ARC-3:** the confinement list, adding `dynamic` and namespaced calls to the round-4 rules.
- **The wrapper's gates and the credential matrix.** The exports half of #14500 is done; the split keeps its triggers.
- **`revert-worker`** is a committed set. Its plan-shape allowlist edits stay in the revert PR.

### C4 views

Read all three model files for this change. External actors: none is added. External systems on these paths (Cloudflare,
Doppler, Hetzner, Better Stack, GitHub, Sentry) are already modelled, with the runner and orchestrator containers and
the runner state store. No access relationship changes, because the attended wrapper is not a modelled container. The
one edit is CV2-3: the `factoryOrchestrator -> sentry` edge's `technology` reads as planned. Then run
`scripts/regenerate-c4-model.sh`. `views.c4` and `spec.c4` do not change.

### Sequencing

All of it is true at merge. Nothing is soak-gated.

## Gates that do not apply

- **Infrastructure (IaC):** no resource, host, secret or vendor is added. The `runner-host.tf` edit removes a dead map key.
- **Encryption posture:** no store and no connection is added. Run `scripts/lint-encryption-posture.py` anyway, because its
  ledger cites two edited scripts and the key-chain lint reads `runner-host.tf`.
- **GDPR:** no regulated-data surface, schema or processing activity changes.
- **UI and task design:** no user interface and no autonomous task.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled on four forks on 2026-12-22 (D1 to D4). It also found the preflight's undeclared
Terraform call, the missing init step, the Dockerfile coupling and the sandbox fixture order, all folded in above.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "scope runner-apply.sh's TF_VAR_* exports per stage so a stage holds only the credentials it needs, and also unset the raw credential names terraform would otherwise inherit" | A1, Guard 3 | mapped |
| 2 | "runner-apply.sh refuses unless apps/factory-orchestrator is clean, has no untracked files and equals origin/main, and runs the static window tests/runner-closed-sets.sh before every plan" | A2a, A2b, Guards 1 and 2 | mapped |
| 3 | "#14501, everything except CV4-1 (goes in PR 2) and the ARC-2 allowlist entries" | Item map, rows CV-P2-1 to SC2015 | mapped |
| 4 | "CS2 shadowed arms are closed by ruling: do not delete them" | Item map, CS2 | mapped |
| 5 | "#14460 items S-03 (check tmpfs, not just ownership), PR-04, TD-3, TD-4/PR-09/SA-C2 (one shared stand-in constant)" | Item map, S-03 to TD-4 | mapped |
| 6 | "#14550 VF-1 to VF-5 (raise RS_MIN_CASES by the rows added)" | Item map, VF rows; Phase 5 | mapped |
| 7 | "use "Ref" for #14500, #14501, #14460 and #14550" | AC on the PR body | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Item map rows and their files | asks 1–6 | asked |
| Recorded tree id beside the saved plan | — | inferred — justification: a saved plan carries its own configuration, so ask 2 does not hold at `--apply` without it (D2) |
| Preflight requires the AWS keys and checks the tree first | — | inferred — justification: scoping credentials (ask 1) exposes an undeclared Terraform call whose hidden error reads as a DNS fault |
| Runbook init, partial-apply and digest-coupling notes | — | inferred — justification: the new gates create or expose each stop, and the brief lets only this PR edit the runbook |
| Three extra SC2015 lines | "the SC2015 lines" | asked |
| `pr-plan-inert-tfvars.test.sh` | — | inferred — justification: it pins line counts of two edited files and fails otherwise |

### Split Assessment

- Subsystems touched: 5 — `apps/factory-orchestrator`, `apps/factory-runner`, `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 22 | Estimated changed lines: about 1,000
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the P3 rows in the size fallback form the seam. Declined for now: the CTO ruling on #14500 fixed
  this PR's contents, `apps/web-platform` and `scripts` are one-line registrations, and only this PR may edit ADR-352 and
  the runbook. The fallback applies if the real diff proves too large to review.

## Acceptance Criteria

### Pre-merge

- [ ] AC1: every row of the credential matrix is asserted as an exact name set for `plan` and `apply`, plus one row each
      for `output` and `show`.
- [ ] AC2: every row of Guards 1 to 4 exists as a test, each mutant is shown to have landed, and each must-pass row passes.
- [ ] AC3: every item-map row that names a test was seen failing before its change; the PR body lists them.
- [ ] AC4: `runner-scripts.test.sh`, `main.test.sh` (full, Terraform 1.10.5), `host.test.sh`, `bun test apps/factory-runner/`
      and `pr-plan-inert-tfvars.test.sh` pass.
- [ ] AC5: `RS_MIN_CASES`, `RCS_MIN_STATIC`, `RCS_MIN_TOTAL` and `host.test.sh`'s `MIN_CASES` equal the measured counts.
- [ ] AC6: `mise x shellcheck@0.9.0 -- shellcheck -i SC2015` over the non-test scripts prints nothing.
- [ ] AC7: `git grep -l` for the stand-in literal under `apps/factory-orchestrator` prints only `scripts/lib/runner-http.sh`, and
      `tests/scripts/test-infra-privileged-tier-census.sh` passes.
- [ ] AC8: runbook §5 holds no `factory_tf plan` or `factory_tf apply`, §3.1 no longer tells the revert PR to add the set, and
      §7.3 no longer presents the post-destroy check as a gate.
- [ ] AC9: the ADR-352 addendum dated 2026-12-22 names `locals`, `validation`, `import` and `dynamic`; earlier addenda are unchanged.
- [ ] AC10: `scripts/regenerate-c4-model.sh` leaves no diff; `scripts/lint-encryption-posture.py` and the affected-path census pass.
- [ ] AC11: the PR body uses "Ref" for #14500, #14501, #14460, #14550, #14503 and #14504, and closes none of them.
- [ ] AC12: no Terraform command ran against real state, and no Doppler, Hetzner or Cloudflare call was made.

### Post-merge

None. Apply 0 stays held on #14503.
