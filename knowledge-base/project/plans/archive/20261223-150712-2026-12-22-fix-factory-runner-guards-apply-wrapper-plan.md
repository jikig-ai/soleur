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

## Enhancement Summary

**Deepened:** 2026-12-22. **Agents:** flow analysis, simplicity, architecture, security, test design, and CTO (twice).

1. `apply` gets the AWS state keys only (ruling D5). It adds a check that the saved plan holds the current credentials.
2. The tree is checked again right before the host is touched and right before `apply`, because the Cloudflare provider
   reads the Worker bundle from disk at apply time.
3. `errored.tfstate` is never "delete it": it can be the only record of what a failed apply created.
4. The runbook keeps a full-credential form for the pre-A1 rollback, gains the missing `init` step, and says what to do
   after a partly failed apply.
5. The test design is smaller: behaviour rows stay in the suite, and code mutants run once and are listed in the PR body.

**Declined:** building the scrub list from `env -0`. Only names that are not valid shell identifiers escape the current
listing. No credential of this root has such a name, and the wrapper's opening block has the same limit.

## Overview

PR 1 of the factory-runner residual batch. It lands the two controls that the CTO ruling on #14500 made conditions of
splitting the Terraform root later instead of now, and it scopes the wrapper's credentials per stage:

1. `runner-apply.sh` refuses unless `apps/factory-orchestrator` is byte-for-byte what `origin/main` holds, and it runs
   the static window before it plans or applies.
2. The static window refuses `core::file(...)` and `core::templatefile(...)` through its call rule.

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
| CV-P3-1: `dynamic` in a non-runner file is admitted | `main.test.sh` already refuses every nested block except `lifecycle` there. A scratch copy with `dynamic` in `worker.tf` failed the window on that rule. `steady` still cannot see it. | Pin the existing refusal with a row; add no second rule |
| VF-4: a read can slip through | The scanner already refuses `${NAME%x}`; only the comment is wrong. | Comment fix, plus a row that pins the refusal |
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
- A saved plan applies with no variable set, on both versions. With a different value, 1.10.5 stops and prints both
  values; 1.17.3 warns and ignores it. `show -json` lists every variable, with an unset optional one as `null`.
- `core::file(...)` inside a `locals` block already fails the window, on the locals allowlist rather than the call rule.
  Its test rows must therefore put the call in a resource argument.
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
- A standing row for the SC2015 lines: the acceptance check runs shellcheck 0.9.0 once.
- A second sandbox clone for wrapper mutants: `infra/.terraform/` is the one untracked path the tree check allows.
- Standing code mutants for Guards 1 to 4: each is killed by a behaviour row, so one recorded run is enough.
- A copy of the credential matrix in the runbook and the ADR: they would drift; both point to `set_creds`.

**Learnings applied.** Assert an exact env-name set, not an `env -u` list
(`2026-09-24-i-mirrored-the-applys-token-line-and-not-the-job-around-it.md`). A mutation row proves its mutant landed
(`2026-11-02-mutant-rows-that-never-ran-read-as-caught-cve-scan-2a.md`). State the threat model first
(`2026-12-22-a-guard-with-no-threat-model-grew-an-evasion-list-every-round.md`). Regenerate `model.likec4.json` after a
`.c4` edit (`2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`).

**Skipped research.** Community and functional-overlap discovery and external research: this edits private guards for one
Terraform root, and no registry component or outside source could replace them.

## Design

### Order of gates in `runner-apply.sh`

Rulings D1 to D7 are in `knowledge-base/project/specs/archive/20261223-150712-feat-one-shot-14501-runner-guards-apply-wrapper/decision-challenges.md`.

**Every invocation:** close the environment; parse arguments; check tmpfs; then `stage_check`: fetch, resolve
`origin/main` to one SHA (`MAIN_SHA`), check the tree, parse the stage and enabled flag, apply the set-to-stage rule,
and check commit ancestry. For `--preflight` this now comes before the disposable writes, and a set that reads the tunnel
id also requires the AWS keys by name and shows that call's error.

**Plan run:**

1. Require by name the credentials this set needs.
2. Static window: `terraform fmt -check -recursive`, then `main.test.sh --guard-only`. Both run under `env -i` with
   only PATH, HOME, LC_ALL and TF_PLUGIN_CACHE_DIR, and the verdict is the exit code.
3. `plan_into`: tree check, `terraform plan`, tree check again, `show`. Then Guard 1.
4. Keep the plan in `plan.<app tree id>.XXXXXX/`. On any failure, delete that directory.

**`--apply` run:**

1. Require the same credentials, plus the ones the parent shell needs later (next table).
2. Static window.
3. The plan's directory must carry the current app tree id; otherwise "re-plan".
4. `show`, Guard 1, then the mint and `plan_into` when the set creates the server; the `UNMINTED` sentinel check.
5. Credential check on the `plan.json` about to be applied (D5): each Cloudflare, Doppler, Hetzner, DNS and read-token
   value equals what `set_creds` exports now, or is null when the set does not need it. The two Supabase values are
   non-empty. Compare in shell memory; only the variable name reaches `jq`'s arguments. On a mismatch print
   `refused: the saved plan does not hold the current value of <TF_VAR name>; nothing applied, re-plan`.
6. Tree check, then pause and quiesce, then tree check, then `apply`.

| Parent-shell credential | Required at step 1 of `--apply` for |
|---|---|
| `BETTERSTACK_API_TOKEN` | `host-replace`, `generation-rotation`, `callback-rotation`, `rollback-host-to-access` |
| `BETTERSTACK_QUERY_HOST`, `_USERNAME`, `_PASSWORD` | server-creating sets (the boot poll reads them after the host exists) |

### Tree check

`APP=apps/factory-orchestrator`. Any failed git command refuses. Each refusal names at most 20 paths. The local
comparisons run with `GIT_CONFIG_GLOBAL=/dev/null` and `core.fsmonitor=false`; the fetch keeps the caller's Git config.

1. `git ls-files -v -- $APP` has only tag `H` (refuses assume-unchanged and skip-worktree entries).
2. `git diff --no-ext-diff --no-textconv --name-only $MAIN_SHA -- $APP` is empty. The message keeps the words
   `differs from origin/main`.
3. `git ls-files --others -- $APP`, **without** exclude rules, lists nothing outside `$APP/infra/.terraform/`.

The app tree id is `git rev-parse $MAIN_SHA:$APP`, never the one of `HEAD`. Ruling D6: refuse unless it is 40 lowercase
hex characters, before any `mktemp`. `--apply` matches the whole path (`$WORK_ROOT/plan.<current id>.` + six
alphanumerics + `/plan.tfplan`) instead of a glob, refuses symlinks, and says "re-plan" before `show`. One helper creates
the directory for both the reviewed plan and the minted re-plan. Suite rows: old id, old format, empty id, renamed to a
non-id.

| Path | Treatment |
|---|---|
| Saved plan, `plan.json`, logs | Outside the repository (`$XDG_RUNTIME_DIR/factory-runner-apply/`), so the check does not see them |
| `infra/.terraform/` | The one allowed untracked path: `terraform init` creates it. `TF_WORKSPACE=default` is exported because it can hold a workspace selection |
| `infra/errored.tfstate` | Its own refusal: `infra/errored.tfstate holds state Terraform could not upload; do not delete it; push it with terraform state push, then remove it`. The same line is printed when an apply fails and the file exists |
| `infra/.terraform.lock.hcl`, `worker/dist/*.js` | Tracked, so they must equal `origin/main` |
| Ignored files Terraform loads (`x.auto.tfvars`, `override.tf`) | Refused by name, even though `.gitignore` hides them |
| Other ignored files (`crash.log`, `tfplan*`, other `*.tfstate`, `node_modules`) | Refused by name. The message says to move them out of the checkout, not to delete them |

The check covers this app only. A change elsewhere on `main` does not refuse. A move of `origin/main` inside the app
between plan and apply does: re-plan.

The recovery-file text comes from Terraform's own message. A local-backend attempt did not reproduce the file.

### Credential matrix

One function, `set_creds`, decides the variables for **`plan`**. `apply`, `show` and `output` get the AWS pair only and
make no inner doppler run (D3, D5). An unknown verb is refused. `unset` and `export` run inside the `factory_tf`
subshell, so the parent keeps the raw names that the mint, quiesce and pause calls need.

| Variable | Exported to `plan` when | Source |
|---|---|---|
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | always (and to every other verb) | s3 backend |
| `TF_VAR_cf_factory_api_token`, `TF_VAR_doppler_token_tf` | always | required variables; both providers are used at every stage |
| `TF_VAR_factory_supabase_url`, `TF_VAR_factory_supabase_service_role_key` | always | required variables, mapped in the inner shell with `${VAR:?}` |
| `TF_VAR_hcloud_token_factory` | `runner_enabled = true` | `runner_guard` precondition 2; the volume is unstaged |
| `TF_VAR_cf_api_token_dns_edit` | stage `host` or `tunnel_up`, or set `rollback-host-to-access` | precondition 5; the rollback still refreshes and deletes the DNS record that is in state |
| `TF_VAR_runner_doppler_read_token` | the minted re-plan | mint |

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
  not exported, so the provider sees null, not an empty string.
- Inside the subshell every exported name is unset except `HOME PATH LC_ALL TF_PLUGIN_CACHE_DIR` and the names exported
  for this call.
- The inner run becomes `doppler run --no-fallback -p soleur -c dev --only-secrets
  NEXT_PUBLIC_SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY --preserve-env=<exported names>`. The inner shell unsets those two
  raw names before it execs Terraform. `--no-fallback` matters because `doppler run` otherwise writes an encrypted copy
  of the config to disk (the reason `apps/web-platform/infra/doppler-no-fallback.test.sh` exists). The two outer runs in
  the script header and the runbook get it too. `--only-secrets` also keeps a `TF_VAR_*` name planted in `soleur/dev`
  out of Terraform.
- `runner_stage` must be one of its four values and `runner_enabled` exactly `true` or `false`; otherwise refuse.
- The suite's table is keyed by the set names in `runner-expected-sets.json`. A new set without a row goes red, so the
  later decommission and `token-rotation` sets must state their credentials.

## Item map

Every item in the brief. "Red on revert" names the row that fails when the change is undone. Paths are under
`apps/factory-orchestrator/infra/` unless they start with another root. "Pins" marks a test-only row: it passes at
once and is proven against a landed mutant instead. RS = `scripts/runner-scripts.test.sh`,
CS = `tests/runner-closed-sets.sh`, MT = `main.test.sh`, HT = `apps/factory-runner/host/host.test.sh`.

| Item | Change | File | Red on revert |
|---|---|---|---|
| A1 scoped exports | `set_creds`, verb split, subshell scrub, `--only-secrets`, `--no-fallback`, credential check before `apply` | `scripts/runner-apply.sh` | RS: matrix loop over `set_creds`; exact env-name set at the Terraform stub for four full runs; missing credential refused by name |
| A2a tree check | `tree_check` in `stage_check`, `plan_into` and before `apply`; tree id in the plan directory name | `scripts/runner-apply.sh` | RS: one row per state in the tree-check table; an edit between plan and `--apply`; an edit during quiesce; an old tree id |
| A2b static window | `static_window` | `scripts/runner-apply.sh` | RS: order row; failing window or fmt stops before Terraform; exact env-name set for both; `main.test.sh` accepts `--guard-only` |
| CV-P2-1 | drop `:` from the `FILE_FUNC_RE` lookbehind | CS | CS: `core::file` and `core::templatefile` in a **resource argument**, matched on the call rule's own message |
| CV-P2-2 | dated correction | ADR-352 | grep in Acceptance Criteria (prose) |
| ARC-1 | `revert-worker` set; `SETS`, header, DNS and heartbeat rules like `steady`; unknown set refused in the DNS case | `runner-expected-sets.json`, `scripts/runner-apply.sh`, `scripts/runner-plan-shape.sh` (header), CS, runbook §3.1 | RS: preflight at stages none, host and tunnel_up; CS: `want_sets`, admit row, refuse row |
| ARC-2 runbook | §5 through `runner_apply steady --dispatch-mode` | runbook §5 | grep in Acceptance Criteria (prose) |
| AN2-1, PE2-3, CQ2-2 | revoke branch says "heartbeat not checked (probe rc=N)" for rc other than 0 and 2; rc 78 gets its own cause; `pending revoke` stays in the text; a count above 1 with no slug (A3) also prints a pending revoke | `scripts/runner-apply.sh` | RS: `token_count_and_revoke` extracted with its constants under `set -u`, stub probe at rc 0, 2, 3 and 78 |
| AN2-2 | one full-form constant each for the probe, mint and apply commands, used on every line that prints one | `scripts/runner-apply.sh` | RS: every printed command holds its full form; `bp_run` extracts the constants too |
| AN2-3 | refusals name the allowlist constant and say widening it needs review | CS | CS: per allowlist-backed refusal, the mutant's message holds its constant |
| ARC-3 | verified already met; `dynamic` and namespaced calls added to the list | ADR-352 | grep in Acceptance Criteria (prose) |
| ARC-4 | tie `DEEP_ALLOW` values to `local.runner_purge_workflow_name` | RS | Pins: mutant renames the local |
| PE2-1 | every call line of `_atomic_write` and `_shred_cloud_init` matches one of the allowed whole-line shapes, and the line before does not end in `\|` or `\\`; exactly those two functions assign `_PENDING_TMP` | `apps/factory-runner/host/host.test.sh` | HT: fixtures `x \| _atomic_write`, the same split over two lines, `x \| _shred_cloud_init` |
| CV-P3-1 | already refused by the window; pin it | MT | Pins: `dynamic` in `worker.tf` refused by the nested-block rule |
| CV-P3-2 | strip trailing and block comments in the `REF_ALLOW` drift row (reuse `hb_strip`, moved above its first use) | RS | RS: fixture with a runner name only in a trailing comment |
| CV2-1 | build R1r71's call from `CLOUD_INIT_INPUT_KEYS` | CS | CS: R1r71 asserts the injected text is an allowlist entry of another file |
| CV2-2 | swap one key's value in a `runner-host.tf` render (multi-line anchor: each key line occurs twice) | CS | Pins: new row |
| CV2-3 | mark the Sentry edge's technology as planned | `model.c4`, regenerated `model.likec4.json` | grep in Acceptance Criteria; the freshness suite covers only the generated file |
| CV3-1 | pin the DNS record's `name` and `content` | CS | CS: two mutants |
| CV3-2 | parse major and minor; any major above 1 runs the twin; unparseable version is `bad` | MT | MT: five verdict rows (1.10.5 skip, 1.11.0 run, 2.0.0 run, empty bad, garbage bad) |
| CV3-3 | drop the dead `state_volume_id` key from `runner_cloud_init_inputs` only | `runner-host.tf`, CS | CS: new row, the locals map holds no `state_volume_id`; R1r18 re-aimed at `worker_origin` |
| CV3-4 | reword "outside tests/" | `tests/tf-1.11/runner-render.tftest.hcl`, MT | grep in Acceptance Criteria (comments) |
| TD regex mutant | fixtures without separators for the two F23 regexes | RS | RS: both rows, proven against their mutants |
| SC2015 | brace the 12 `A && B \|\| C` lines: `{ A && B; } \|\| C` | five scripts | shellcheck 0.9.0 in Acceptance Criteria |
| CS2 | closed by ruling | none | not applicable: nothing changes |
| S-03 | `stat -f -c %T` of `XDG_RUNTIME_DIR` must be `tmpfs` | `scripts/runner-apply.sh` | RS: stub answers `ext2/ext3`, refused before any call; static row pins `/usr/bin/stat` |
| PR-04 | exit 64 reads "usage or a refused environment or input"; exit 1 "refused by a check, or failed". Codes unchanged | six script headers, the rc 64 text in `obs_cannot_answer` | RS: header row over every script that exits 64 |
| TD-3 | upper-case tenant row on `opKey` | `apps/factory-runner/test/dispatch.test.ts` | Pins: fails when `.toLowerCase()` is dropped from the value side |
| TD-4, PR-09, SA-C2 | `DTF_STANDIN` in the shared helper; four callers and the suite read it; the mint **and** the decommission script source the helper before they compare | `scripts/lib/runner-http.sh` and four callers | RS census: each reader of `DOPPLER_TOKEN_TF` compares with `$DTF_STANDIN`, and the literal is in the helper only |
| VF-1 | two arm fixtures: an inherited variable, and the `GITHUB_*` values | RS | proven: each fails without its hardening line |
| VF-2 | fixture with an indented `source "${SCRIPT_DIR}/lib/..."` | RS | proven: fails with the finder narrowed |
| VF-3 | `glob:apps/web-platform/infra/*.tf` replaces the single file | `scripts/lib/test-affected-paths.sh` | RS: the array holds the glob |
| VF-4 | comment says some reads are left and fail closed | RS | Pins: fixture `${NAME%x}` is refused |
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
| `apps/factory-orchestrator/infra/main.test.sh` | CV3-2, CV3-4, CV-P3-1 row |
| `apps/factory-orchestrator/infra/main.tf` | comment only: the DNS provider is also used by `rollback-host-to-access` below stage `host` |
| `apps/factory-orchestrator/README.md` | credential provenance section describes the old inner run |
| `apps/factory-orchestrator/infra/runner-host.tf` | CV3-3 |
| `apps/factory-orchestrator/infra/tests/tf-1.11/runner-render.tftest.hcl` | CV3-4 header |
| `apps/factory-runner/host/host.test.sh` | PE2-1; `MIN_CASES` raised by the rows added |
| `apps/factory-runner/test/dispatch.test.ts` | TD-3 |
| `scripts/lib/test-affected-paths.sh` | VF-3 |
| `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` | the two pinned line counts |
| `knowledge-base/engineering/architecture/diagrams/model.c4` | CV2-3 |
| `knowledge-base/engineering/architecture/diagrams/model.likec4.json` | regenerated by `scripts/regenerate-c4-model.sh` |
| `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md` | new dated addendum |
| `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` | §3.0, §3.1, §3.3, §3.4, §5, §7.3 |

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

**Phase 0: one measurement (D5's condition).** Point one real provider at a loopback server, with its token from a
sensitive variable. Plan, unset the variable, apply, and confirm the server received the planned token. Do it on 1.10.5
and 1.17.3 and record it in the PR body. If it fails, `apply` keeps `plan`'s credentials, and the credential check stays.

**Phase 1: sandbox fixtures (no behaviour change; the suite stays green).** The new gates would otherwise turn existing
rows red for the wrong reason, or keep them green for the wrong reason.

- `write_tfvars` takes the enabled flag; `none` for Apply 0 commits `false`.
- `apply_env` carries the full synthetic credential set. Rows that test an absent credential remove it by name.
- Commit the real `infra/.gitignore` to the sandbox origin, and assert `git check-ignore` on the ignored-file fixtures.
- Commit a stub `main.test.sh` to the sandbox origin. It refuses any argument except `--guard-only`, logs its
  environment names to the ordered log the other stubs use, and exits with a code read from `$T/state`.
- The Terraform stub gains `fmt`, and logs its verb and exported names per call. Its `show` fixtures gain `variables`.
- The doppler stub refuses a call without `--no-fallback`, exports only the names `--only-secrets` lists, and injects a
  canary name when that flag is missing.
- A `git` shim that can fail one named subcommand.
- Add a `STAT=/usr/bin/stat` line to the wrapper and rewrite it in the sandbox: CI's temporary directory may not be tmpfs.
- Wrapper mutants (`pin_row`'s `@M@`) go in the sandbox's `infra/.terraform/`, with `lib/` beside them. `INFRA_DIR` still
  resolves to `infra`. The `cenmut-*` mint mutants never reach the tree check and stay as they are.
- `bp_run` extracts the new command constants and runs under `set -u`.
- Existing rows that check only exit 1 (`host` at stage `access`; `--apply` outside tmpfs) match their own message.

**Phase 2: the two controls (A2a, A2b, CV-P2-1).** Never moved out of this PR.

**Phase 3: scoped credentials (A1, D5's credential check, S-03, TD-4, PR-04).** Also widen the apply-failure grep to
`^(Error|Apply)|^  with `, which adds resource addresses only, and make that message say
"do not retry or roll back; see runbook section 3.0".

**Phase 4: `revert-worker` (ARC-1) and the diagnostics (AN2-1, AN2-2, PE2-3, CQ2-2).**

**Phase 5: static window and suite rows** (AN2-3, ARC-4, CV-P3-1, CV-P3-2, CV2-1, CV2-2, CV3-1 to CV3-4, TD, SC2015,
PE2-1, TD-3, VF-1 to VF-4). Then raise the four floors to the measured counts and update the two line-count pins.

**Phase 6: records** (ADR-352, runbook, C4). Runbook changes beyond the listed items, each needed because this PR
changes the behaviour the text describes or exposes the stop:

- §3.0: the gates, and a pointer to `set_creds` for who gets which credential. The read-only `factory_tf` helper keeps
  only the AWS keys and admits `init`, `output`, `state list` and `show`. All `doppler run` calls gain `--no-fallback`.
- §3.0: once per fresh checkout, `factory_tf init -input=false -lockfile=readonly`. No init step is written down today, a
  bare `terraform init` has no backend credentials, and it can rewrite the lock file, which the tree check refuses.
- §3.0: after a partly failed apply, do not retry and do not run a rollback set. Both are refused, because Guard 1
  requires the exact set. Stop and get a ruling. §3.3 and §3.4 limit their rollback text to a stage that applied fully.
- §3.0: the `errored.tfstate` recovery, with its `factory_tf state push` command (precedent:
  `apps/keyward/bin/keyward-admin.ts`). It is the helper's one write, for this case only, and needs the same named
  authorization as an apply.
- §3.0: a base-image digest bump in `apps/web-platform/Dockerfile` without the matching runner default blocks every set.
  The remedy is a reviewed PR. There is no bypass flag, and token revocation does not use this wrapper.
- §3.1: the pre-A1 rollback gets its own full-credential function, used in that arm only, because the revert removes
  `runner-apply.sh`. It says that later PRs touching the reverted files, this one included, are reverted first.
- §3.1: `build-worker.ts --check` stays, because the wrapper's window skips bundle parity when `bun` is not on its PATH.
- §3.4: `tunnel_up` prints a pending revoke; it does not revoke.
- §5: the corrected command needs #14327's `factory_dispatch_mode` variable and allowlist entries merged first.

**Size fallback (the ruling's dissent).** If the diff is too large to review, move these P3 rows to a follow-up in this
order: CV2-1, CV2-2, VF-4, CV3-4, SC2015. That is only about 40 lines, so it is a small lever; the test design above is
already the reduced one. Never move A1, A2 or CV-P2-1.

## Guard Contract

**Threat model: accidental regression**, as in ADR-352. A deliberate, obfuscated edit is Residual R-confinement and a
review matter. An evader can edit these tests too, so evasion shapes are not chased.

In each matrix, a **state** row stays in the suite. A **code** row is an edit to the guard itself: it is run once during
the work phase, shown to have landed (`cmp`), killed by the named state row, and listed in the PR body (D7).

### Guard 1 — tree equality

**Property.** No `terraform plan` or `apply` started by the wrapper runs on configuration that differs from
`origin/main` at the SHA fetched by that run. The pre-A1 rollback in runbook §3.1 is outside it: the revert removes the
wrapper.

**Assembly.** Everything Terraform reads from the checkout sits under `apps/factory-orchestrator`, so the check
quantifies over that directory as git lists it: index entries and their flags, content against `MAIN_SHA`, and every
untracked path with no exclude rules. The check runs where the tree can matter: in `stage_check`, which every invocation
passes; on both sides of `terraform plan` in `plan_into`, which every plan passes; and before the host change and
`apply`, because the Cloudflare provider reads `content_file` from disk at apply. The tree id in the plan's directory
name binds the saved plan. The anchor is `origin/main`, which a local commit cannot move.

**Mutation matrix:**

| # | Mutation | Kind | Expected |
|---|---|---|---|
| 1 | Edit a tracked `.tf` file, staged or not | state | RED |
| 2 | Commit locally without pushing | state | RED |
| 3 | Add an ignored `x.auto.tfvars` after a permitted `infra/.terraform/` | state | RED |
| 4 | Set `skip-worktree` or assume-unchanged on an edited file | state | RED |
| 5 | Plan `access` clean, then edit a tracked file and run `--apply` | state | RED, no apply request |
| 6 | The quiesce stub edits `worker/dist/index.js` | state | RED, no apply request |
| 7 | The mint stub edits a file | state | RED before the re-plan |
| 8 | A `git diff` that fails | state | RED |
| 9 | `origin/main` moves inside the app between plan and `--apply`, checkout updated | state | RED (tree id) |
| 10 | `--preflight` on an edited tree | state | RED, request log empty |
| 11 | `infra/errored.tfstate` present | state | RED with the push line, no "delete" advice |
| 12 | Restore `--exclude-standard`; drop any one check site; move the preflight check after the writes | code | RED (rows 3, 5, 6, 7, 10, 14, 15) |
| 13 | Must pass: an edit outside the app, an empty directory, `infra/.terraform/` present | state | PASS |
| 14 | The Terraform stub edits a file during `plan` (D7) | state | RED, plan directory deleted |
| 15 | The Terraform stub edits a file during the `--apply` `show` (D7) | state | RED, no pause request |

Each state row asserts its own refusal message, not only the exit code (D7).

### Guard 2 — static window before Terraform

**Property.** No plan, mint or apply happens in a run whose static window did not pass.

**Assembly.** One call site in the main flow, before both the plan and the `--apply` branches, that uses exit codes and
nothing else. It runs under `env -i`, so no credential is in its environment.

**Mutation matrix:**

| # | Mutation | Kind | Expected |
|---|---|---|---|
| 1 | The window exits 1 | state | RED, no Terraform plan and no mint |
| 2 | `fmt -check` exits 3 | state | RED, no Terraform plan |
| 3 | Order in the stub log: fmt, window, then plan or mint | state | RED when reordered |
| 4 | Exact env-name set for `fmt` and the window | state | RED when the caller's environment leaks |
| 5 | Delete the call, move it after the plan, ignore its exit code, drop `fmt` | code | RED (rows 1 to 3) |
| 6 | Must pass: both exit 0 | state | PASS |

The real `main.test.sh` needs the whole app plus `apps/web-platform/Dockerfile`, so it does not run in the sandbox. A
text row checks that it accepts `--guard-only`, and AC2 runs the real command twice before merge.

### Guard 3 — credential matrix

**Property.** A Terraform process sees exactly the credential names the matrix gives its verb, set and committed stage.
An `apply` starts only from a plan that holds the current values.

**Assembly.** Inside the wrapper, `factory_tf` is the one function that starts Terraform with credentials, and
`set_creds` is the one place that decides them. The suite loops over every set in `runner-expected-sets.json` against
`set_creds`, and compares the names the Terraform stub logs in four full runs: the `none` plan, the `rollback-host-to-access`
plan, the minted `host` apply (reviewed `show`, re-plan, minted `show`, `apply`) and preflight's `output`.

**Mutation matrix:**

| # | Mutation | Kind | Expected |
|---|---|---|---|
| 1 | A set in the JSON without a table row | state | RED |
| 2 | A needed credential is absent, per credential | state | RED by name, before Terraform |
| 3 | A garbled `runner_stage` or `runner_enabled` | state | RED |
| 4 | The plan holds an old Hetzner token and the set deletes the host | state | RED by name; no pause, shutdown or apply |
| 5 | The plan lacks a needed value, or holds one the set does not need | state | RED by name |
| 6 | The minted re-plan holds another read token | state | RED, new slug revoked |
| 7 | An `ephemeral` variable or a `*_wo` argument in this root (D5 depends on there being none) | state | RED in the static window |
| 8 | Export Hetzner at `none`; drop the rollback exception; leave a raw name; drop `--only-secrets`; export an empty string; give `apply`, `show` or `output` a `TF_VAR_*`; move the credential check after the pause | code | RED (table, name sets, canary, row 4) |
| 9 | Must pass: `none` with neither Hetzner nor DNS token set; `access` with no DNS token | state | PASS |
| 10 | Control: the doppler stub emits its canary when `--only-secrets` is missing (D7) | state | canary seen |

### Guard 4 — root window additions

**Property.** No root `*.tf` file calls a file-reading function outside `FILE_CALL_ALLOW` in any spelling Terraform
accepts, and no non-runner file holds a `dynamic` block.

**Assembly.** `scan_root` walks every `*.tf` in the directory and judges canonical, comment-stripped text. The
nested-block rule of `main.test.sh` walks every non-runner resource, and both run in the one `--guard-only` window.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `core::file("x")` in a resource argument in `worker.tf` | RED on the call rule's message |
| 2 | `core::templatefile(...)` in a runner file, after its two allowlisted calls | RED |
| 3 | Code, run once: put `:` back in the lookbehind | RED (rows 1 and 2 fail) |
| 4 | `dynamic "x"` in a non-runner file | RED |
| 5 | Empty root directory | RED (existing totality row) |
| 6 | Must pass: `dynamic` in a runner file; the word "dynamic" in a comment | PASS |

## Risks and Mitigations

- **`show`, `output` or `apply` may need more than the AWS keys on the s3 backend.** Untested, and it cannot be tested
  without real state; Apply 0 is the first real use. `show` runs before any mint or write, so it fails closed. For
  `apply`, Phase 0 tests the provider half. The D3 and D5 dissents name the fix: give that verb the plan's credentials.
- **The security gain on `apply` is small,** because the plan file it reads holds the same values in the 0700 tmpfs
  directory. The larger gain is that a Doppler outage can no longer stop an apply after the host is off.
- **The brief says the window runs "before every plan".** It runs once per invocation, before both plans of that
  invocation, and the tree checks in `plan_into` bind the second plan to the judged tree (D1).
- **The window adds 10 to 30 s to each run.** Accepted for an attended command.
- **Residual gap:** an edit in the moments between the last check and Terraform reading the file is not caught.
- **`origin/main` is shared by all worktrees.** Resolving it once per run stops another session's fetch from moving it.
- **PR 3 (#14450)** gets what it needs: a literal `client_secret_version` is bound to `main` by Guard 1, and its
  `token-rotation` set must add a row to the credential table.
- **Precedent.** The environment scrub follows the closed-environment prologue already in these scripts. The tree check
  and the credential check have no precedent in the repository; review them closely.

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
  - mode: "the saved plan holds an outdated credential"
    detection: "refused by variable name before the pause and quiesce"
    alert_route: "the attending agent session"
  - mode: "a failed apply could not upload its state"
    detection: "the errored.tfstate line, at the failure and on every later run"
    alert_route: "the attending agent session"
  - mode: "the observability probe cannot answer after an apply"
    detection: "probe_cannot_answer rc=N with its cause and a runnable command"
    alert_route: "the attending agent session"
logs:
  where: "plan and apply logs in the 0700 tmpfs directory"
  retention: "a reviewed plan stays until it is applied or the runtime directory is cleared; a failed run removes its own"
discoverability_test:
  command: python3 -c "print(__import__('subprocess').run(['bash','apps/factory-orchestrator/infra/scripts/runner-apply.sh'],capture_output=True,text=True).stderr)"
  expected_output: "--preflight"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-352 with one dated addendum, "Addendum — 2026-12-22 (#14501): guard corrections and the apply wrapper". The
2026-12-21b text stays as written. The addendum records:

- **Properties that rest on the static window alone (CV-P2-2):** runner names reached through a `locals` body, a variable
  `validation` block, an `import` block or a `dynamic` block. `steady` cannot see them, so "defense in depth, not the
  boundary" overstated `steady` for these. `dynamic` was already refused by the window's nested-block rule.
- **CV-P2-1:** "file-reading functions are refused in every root `*.tf`" was false for `core::` spellings until this PR.
- **ARC-3:** the confinement list, naming `dynamic` and namespaced calls beside the round-4 rules.
- **The wrapper's gates and the credential rule** (a pointer to `set_creds`, plus the one rollback exception). The exports half of #14500 is done; the split keeps its triggers.
- **`revert-worker`** is a committed set. Its plan-shape allowlist edits stay in the revert PR.

### C4 views

Read all three model files for this change. External actors: none is added. External systems on these paths (Cloudflare,
Doppler, Hetzner, Better Stack, GitHub, Sentry) are already modelled, with the runner and orchestrator containers and
the runner state store. No access relationship changes, because the attended wrapper is not a modelled container. The
one edit is CV2-3: the `factoryOrchestrator -> sentry` edge's `technology` reads as planned. Then run
`scripts/regenerate-c4-model.sh`. `views.c4` and `spec.c4` do not change.

### Sequencing

All of it is true at merge. Nothing is soak-gated.

## Encryption Posture

This plan adds no persistent store and no cross-component connection, so it has no `at_rest` or `in_transit` entry to
declare. The gate fires on the `runner-host.tf` edit, which removes an unread key from a locals map and leaves the
LUKS volume, its key chain and every connection as they are. `scripts/lint-encryption-posture.py` still runs (AC10),
because its ledger cites two edited scripts and the key-chain lint reads `runner-host.tf`.

## Gates that do not apply

- **Infrastructure (IaC):** no resource, host, secret or vendor is added. The `runner-host.tf` edit removes a dead map key.
- **GDPR:** no regulated-data surface, schema or processing activity changes.
- **UI and task design:** no user interface and no autonomous task.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled on five forks on 2026-12-22 (D1 to D5). It also found the preflight's undeclared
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
| Tree id in the plan directory name; tree check before `apply` | — | inferred — justification: a saved plan carries its own configuration and the provider reads bundles at apply, so ask 2 does not hold at `--apply` without them (D2) |
| Credential check before the host change; ban on ephemeral and write-only values | — | inferred — justification: both are conditions of giving `apply` no variables, which is how ask 1 is met for that verb (D5) |
| Parent-shell credentials required up front | — | inferred — justification: ask 1 makes a missing credential a named refusal, and these two are otherwise found only after a mint or a new host |
| `errored.tfstate` handling | — | inferred — justification: the clean-tree refusal of ask 2 would otherwise tell the reader to remove the only record of a failed apply |
| Preflight requires the AWS keys and checks the tree first | — | inferred — justification: scoping credentials (ask 1) exposes an undeclared Terraform call whose hidden error reads as a DNS fault |
| Runbook init, partial-apply, digest-coupling and pre-A1 rollback text; README and `main.tf` comment | — | inferred — justification: the new gates create or expose each stop, and the brief lets only this PR edit the runbook |
| Three extra SC2015 lines | "the SC2015 lines" | asked |
| `pr-plan-inert-tfvars.test.sh` | — | inferred — justification: it pins line counts of two edited files and fails otherwise |

### Split Assessment

- Subsystems touched: 5 — `apps/factory-orchestrator`, `apps/factory-runner`, `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 24 | Estimated changed lines: about 1,000
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the P3 rows in the size fallback form the seam. Declined for now: the CTO ruling on #14500 fixed
  this PR's contents, `apps/web-platform` and `scripts` are one-line registrations, and only this PR may edit ADR-352 and
  the runbook. The fallback applies if the real diff proves too large to review.

## Acceptance Criteria

### Pre-merge

- [x] AC1: every set in `runner-expected-sets.json` has a matrix row checked against `set_creds`. The four full runs of
      Guard 3 assert exact name sets, including the minted `show`, `apply` and `output`.
- [x] AC2: every **state** row of Guards 1 to 4 is a test, and every **code** row was run once and is listed in the PR body
      with the row that killed it. The real `main.test.sh --guard-only` was run under the wrapper's `env -i` twice: green on
      the final tree, red with `core::file(` in a resource argument.
- [x] AC3: every item-map row that names a test failed before its change or, where marked "Pins", failed against a landed
      mutant. The PR body lists them, and records Phase 0's result on both Terraform versions.
- [x] AC4: `runner-scripts.test.sh`, `main.test.sh` (full, Terraform 1.10.5), `host.test.sh`, `bun test apps/factory-runner/`
      and `pr-plan-inert-tfvars.test.sh` pass.
- [x] AC5: `RS_MIN_CASES`, `RCS_MIN_STATIC`, `RCS_MIN_TOTAL` and `host.test.sh`'s `MIN_CASES` equal the measured counts.
- [x] AC6: `mise x shellcheck@0.9.0 -- shellcheck -i SC2015` over the non-test scripts prints nothing.
- [x] AC7: `git grep -l` for the stand-in literal under `apps/factory-orchestrator` prints only `scripts/lib/runner-http.sh`, and
      `tests/scripts/test-infra-privileged-tier-census.sh` passes.
- [x] AC8: runbook §5 holds no `factory_tf plan` or `factory_tf apply`; the §7 blocks marked not runnable keep theirs. §3.1
      no longer tells the revert PR to add the set, and §7.3 no longer presents the post-destroy check as a gate. No file
      under `infra/` still says the render twin lives outside `tests/` (CV3-4).
- [x] AC9: the ADR-352 addendum dated 2026-12-22 names `locals`, `validation`, `import`, `dynamic` and `core::`; earlier addenda are unchanged.
- [x] AC10: the `factoryOrchestrator -> sentry` edge in `model.c4` reads as planned; `scripts/regenerate-c4-model.sh`
      leaves no diff; `scripts/lint-encryption-posture.py` and the affected-path census pass.
- [x] AC11: the PR body uses "Ref" for #14500, #14501, #14460 and #14550 and closes none of them. #14503 and #14504 are not mentioned.
- [x] AC12: no Terraform command ran against real state, and no Doppler, Hetzner or Cloudflare call was made; Phase 0
      used a loopback server and a synthetic token.

### Post-merge

None. Apply 0 stays held on #14503.
