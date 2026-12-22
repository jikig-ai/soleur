---
title: "feat(infra): paused Better Stack heartbeat for the factory runner (F23, #14504 part 1)"
date: 2026-12-22
slug: feat-factory-runner-stg-heartbeat
branch: feat-one-shot-14504-factory-runner-heartbeat
issue: 14504
closes: none
pr_body_ref: "Ref #14504"
type: feat
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# feat(infra): paused Better Stack heartbeat for the factory runner (F23, #14504 part 1)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-22
**Sections enhanced:** 5 (Phase 1, Phase 2, Research Insights, Guard 1, Distinctness / drift safeguards)
**Research agents used:** soleur:engineering:infra:terraform-architect; general-purpose verify-the-negative
and stale-symbol sweep (standard tier); general-purpose shell-guard implementation pass (scratch-copy
measurements). Halt gates 4.6, 4.7, 4.8, 4.10, 4.11 and 4.12 pass; 4.5, 4.55, 4.9 and 4.13 do not fire.

### Key Improvements

1. The resource block was validated against a scratch root pinned to provider 0.20.17 (side-by-side with
   `git_data_host_prd`: every attribute and type matches), and `ignore_changes = [paused]` was confirmed
   to keep an API arm across later plans.
2. The decommission note now carries the measured removal sequence: a bare `-target` on a removed
   address plans the destroy; without it Terraform plans "No changes" and strands the heartbeat; the
   destroy guard needs `[ack-destroy]`, so the removal PR ships alone.
3. Guard 1 has a copy-ready, measured shell sketch (suite idiom, no vacuous GREEN, verdict strings),
   `RS_MIN_CASES` 262 → 264, and the script-side mutation rows were measured RED on scratch copies (the
   preflight literal is pinned at ~417/~423, not ~426).

### New Considerations Discovered

- A heartbeat deleted outside Terraform is re-created paused with a new ping URL; the Doppler copy goes
  stale and the arm is lost. Recovery is re-running the A1 URL copy, then `--arm-one`.
- `REARM_FORM`'s `name=` success-line literal is unpinned (residual, recorded in Guard 1).
- `test-all.sh --print-selection` took 765 s locally under load; give it room in Phase 4 step 8.
- Measured: an edit to only the new `.tf` selects neither the `plugins/soleur` group (both parity
  suites) nor `runner-scripts.test.sh`, so both registrations are required, not conditional.

## Overview

Part 1 of #14504. Declare the factory runner's Better Stack heartbeat as a Terraform resource in the
web-platform root, born paused, and classify it in the heartbeat manifest in the same diff, so the
heartbeat exists in Better Stack before stage A1 of the ADR-352 runner apply. Part 2 (the two logs
alerts, F15/F16) is out of scope and keeps the issue open: the PR body says `Ref #14504`, never
`Closes`.

What lands:

1. `resource "betteruptime_heartbeat" "factory_runner_stg"` in a new file
   `apps/web-platform/infra/factory-runner-heartbeat.tf`: name `soleur-factory-runner-stg`, period 60,
   grace 180, `paused = true`, `lifecycle { ignore_changes = [paused] }`, attribute set copied from
   `betteruptime_heartbeat.git_data_host_prd` (`git-data.tf`, the "born paused, not per-merge armed"
   sibling of `git_data_prd`).
2. `-target=betteruptime_heartbeat.factory_runner_stg` in the bridge-less plan step of
   `.github/workflows/apply-web-platform-infra.yml`. Without it the resource is never created (the
   #8754 class) and `terraform-target-parity.test.ts` reds.
3. A `factory_runner_stg` row in `plugins/soleur/lib/heartbeat-manifest.ts` (ADR-117):
   `arming: "external-probe"`, `paused: true`,
   `feeder: { kind: "none", url_secret: null, tracking_issue: 14504 }` (the existing `host_kernel_*`
   shape: feeder code exists, delivery is a held step, the issue owns the flip), and an
   `exempt_reason` naming the foreign-root route. No `arming_pending`.
4. Two light checks in `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`: the `.tf`
   heartbeat name equals the factory-orchestrator scripts' literal and the block is born paused with
   `ignore_changes = [paused]`; and the heartbeat is never on the per-merge arm list.
5. `scripts/lib/test-affected-paths.sh` registrations for the files `runner-scripts.test.sh` now
   reads, and for the new `.tf` if the parity suites are not already selected by it.
6. One line in runbook §3.4 naming the A3 flip PR, and an unticked checklist item in #14504's body
   that owns it.

It is NOT on the per-merge arm list (`arm-heartbeats.sh --arm`). It is armed only by the attended
`arm-heartbeats.sh --arm-one soleur-factory-runner-stg --id <id>` after A3 verification (runbook
§3.4). Nothing here provisions, arms, applies or reads a secret. The #14503 owner holds stand.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality | Plan response |
|---|---|---|
| "the same shape as `git_data_prd`" | `git_data_prd` is on the per-merge arm list (`arm-heartbeats.sh` line 947) and has a Terraform `doppler_secret`. This heartbeat must have neither. The born-paused, owner-armed sibling is `git_data_host_prd` (`git-data.tf`, ~line 657). | Copy the attribute set and `lifecycle` (identical in both); do not copy the per-merge arm line or a `doppler_secret`. |
| "armed with `--arm-one ... --id <id>` (runbook §3.3)" | The arming block is in runbook §3.4 (A3, the `--arm-one` command at ~line 679); §3.3 is A2. `runner-apply.sh`'s `REARM_FORM` (line 315) omits `--id`, which `--arm-one` accepts as optional. | No change to either command; cite §3.4. `--arm-one`'s ceiling check passes: 60 + 180 - 40 = 200 >= 150. |
| "Add its row to heartbeat-manifest.ts" (implies a fed `timer` row) | A `timer` row fails `evidenceShapeOk` today. `bootstrap.sh` line 183 only enables the timer for later boots; the first-boot start is the `ExecStart=` line of `apps/factory-runner/host/factory-runner-start.service` (line 15), queued by `bootstrap.sh` line 188, and a `.service` file is outside every evidence arm. `dedicated-host-boot` fails the replace-route check (no `apply_target` for a foreign-root host). | CTO R1: `external-probe`. CTO R2 (final): `feeder: none` + `tracking_issue: 14504`; the A3 flip PR picks the evidence line against the measured host. |
| "verify existing tests that pin heartbeat resources (e.g. a parity test)" | Two parity suites apply: `heartbeat-reprovision-parity.test.ts` (manifest = discovered set, paused parity, exempt_reason, `none`-row inverse probes) and `terraform-target-parity.test.ts` (every managed resource has a `-target`). `c4-count-parity.test.sh` counts Sentry heartbeat workflows, not Better Stack heartbeats. | Both parity suites are satisfied unedited, by the `.tf`, the `-target` line and the row they anchor on. |

## Research Insights

**Premise Validation (Phase 0.6).**

- #14504 OPEN (`gh issue view`), body matches the brief. #14503 OPEN (owner holds, A1-A3).
- Collision pre-check: the only open PR naming #14504 is #14530, this branch's own draft. Foreign
  `test-all.sh` processes belong to `.worktrees/postmerge-14495` (unrelated).
- Cited consumers hold on this branch: `create-betterstack-source.sh` line 55 `NAME='soleur-factory-runner-stg'`,
  line 75 "Heartbeat: find only (F23)", lines 76-82 require exactly one heartbeat of that name;
  `runner-apply.sh` lines 274-283 preflight requires it from A1 on, lines 311-331 pause it before a
  host remove/replace and print `REARM_FORM`, line 459 the failed-apply re-arm message.
- `betteruptime_heartbeat.factory_runner_stg` does not exist anywhere yet (`git grep`). ADR-352
  lines 845-851 record the decision (60 s period, 180 s grace, Terraform-owned in
  `apps/web-platform/infra`, created paused, separate PR before A1). The runbook table row
  (~line 264) says it lands via "that root's own apply path".
- Mechanism vs ADR corpus: ADR-103 (boot-armed heartbeats need a replace path), ADR-117 (executable
  arming manifest), ADR-222 (read the live inventory before adding an object). None rejects this
  mechanism; the row uses ADR-117's existing `none` + `tracking_issue` idiom, so no amendment.

**Property List (Phase 0.6b).**

- P1. A heartbeat named exactly `soleur-factory-runner-stg` exists in Better Stack before A1, so the
  `runner-apply.sh` preflight and `create-betterstack-source.sh` find exactly one.
- P2. It pages nobody until the runner host is verified at A3 (born paused, never unpaused by any
  apply or by the per-merge arm step).
- P3. A later apply never reverts the A3 arm (`ignore_changes = [paused]`).
- P4. The repo's heartbeat guards stay green and honest about it (manifest row, `-target` line).
- P5. The name cannot drift between the two roots without a PR-time failure.

**Cut List (Phase 0.6b, extended at plan review).**

- Terraform `doppler_secret` for the URL → P1 → already covered by `create-betterstack-source.sh`,
  which writes `BETTERSTACK_HEARTBEAT_URL` into `soleur-factory-runner/stg` at A1 (and the
  web-platform root does not own that Doppler project). Cut.
- Per-merge `arm_one` line → P2 is the opposite → cut; arming is the attended `--arm-one`.
- New `Arming` value / widened `replace_target` → R1 rejected for one case (no protection that
  `runner-scripts.test.sh` does not already give the runner's replace route).
- Fed `timer` row + `arming_pending` + a third evidence arm in the parity suite + an ADR-117
  amendment (the advisor-consult property "a forgotten re-arm is flagged", not carried into P1-P5) → cut at plan review (CTO R2
  final): the only candidate evidence line on `bootstrap.sh` is not the line that starts the feeder
  on first boot (H1), the host boots a `runner_commit_sha` copy that is still unset (H2), and before
  A3 `arming_pending` suppresses `fed-but-paused` anyway. The A3 flip PR owns that property.
- Period/grace literal pins and an `ARM_ONE_DEADLINE` bound check → AC1 and `arm-heartbeats.sh`'s
  own fail-closed refusal (lines 820-821) already cover them → cut. One-block check → `terraform
  validate` rejects a duplicate address → cut.

**Live inventory (ADR-222).** Latest successful `scheduled-terraform-drift.yml` run 50986151003:
`SOLEUR_HEARTBEAT_RECONCILE_INVENTORY monitors=10 heartbeats=22 total=32`. This PR makes it 23
heartbeats. The free-tier cap semantics are unresolved (ADR-222); a refused create fails the
per-merge apply loudly (the plan step's own `::error::`), never silently.

**Files and lines that matter.**

- `apps/web-platform/infra/git-data.tf` ~650-677: `git_data_host_prd`, the attribute template.
- `.github/workflows/apply-web-platform-infra.yml` 394-712: bridge-less plan step and its `-target`
  list (`git_data_host_prd` at 613, `bastion` at 616); comment at 401-409 says append new resources here.
- `plugins/soleur/test/terraform-target-parity.test.ts` ~2268: every managed resource needs a
  `-target`, an `OPERATOR_APPLIED_EXCLUSIONS` row or an `AUDIT_PENDING_UNCOVERED` row ("Do NOT grow").
  ~9913 pins the per-merge `arm_one` deadline array `[200, 440, 200, 440, 200, 300, 300, 30]`.
- `plugins/soleur/test/heartbeat-reprovision-parity.test.ts`: discovered == manifest (533-547),
  paused parity, exempt_reason for non-boot rows (516-523), inverse probes for `none` rows
  (`checkFeeders` inverse probes for `none` rows: a templatefile-bake probe always, a Doppler-deref probe only when `url_secret` is non-null, so only the bake probe runs here).
- `plugins/soleur/lib/heartbeat-manifest.ts` 458-469: `host_kernel_web_1`, the `none` +
  `external-probe` + `tracking_issue` precedent.
- `plugins/soleur/lib/heartbeat-live-reconcile.ts` 1037-1048: `absent-live` for any kind;
  `fed-but-paused` only for timer/cron rows.
- `apps/web-platform/infra/arm-heartbeats.sh` 935-1010: the hard-coded per-merge arm list; 200 and
  820-821: the `--arm-one` 150 s deadline and its `period + grace - 40` ceiling refusal.
- `apps/factory-runner/host/heartbeat.sh` line 76 (parses `BETTERSTACK_HEARTBEAT_URL=`), ~line 79
  (URL must match `^https://uptime\.betterstack\.com/api/v1/heartbeat/[A-Za-z0-9]{8,128}$`), line 86
  (`curl --proto '=https' --tlsv1.3`).
- `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`: `check` helper line 28; heartbeat
  fixtures keyed on `soleur-factory-runner-stg` (~404/~412-420 preflight pass cases, ~426 preflight
  FAIL, ~443 `REARM_FORM`, ~525-533); case floor `RS_MIN_CASES=262` near the end ("Raise with every added row").
- Baseline durations measured on this branch before any edit (2026-12-22, local, three review agents
  running in parallel): `terraform-target-parity.test.ts` 155 s, 625 pass / 2 fail, both failures
  bun's 5000 ms per-test timeout (B10, M15d) under load on an unchanged tree;
  `heartbeat-reprovision-parity.test.ts` 10 s, 49 pass; `heartbeat-live-reconcile.test.ts` 1 s,
  151 pass. `runner-scripts.test.sh` 1.7 s (`scripts/suite-durations.tsv`).

**Institutional learnings applied.**

- `2026-06-02-verify-terraform-target-set-not-header-prose.md`, `2026-06-17-terraform-target-parity-test-guards-only-terraform-data-subset.md`:
  a resource missing from `-target` is never applied and Terraform exits 0; verify the list itself.
- `2026-11-17-a-split-pr-cannot-ship-a-boot-armed-heartbeat-before-its-replace-route.md`: a
  `dedicated-host-boot` row needs its replace route in the same PR, no paused exception (why R1).
- `2026-07-16-the-fix-for-an-inert-monitor-shipped-a-probe-that-could-never-fire.md` (#6537) and
  ADR-117 "Ordering is mandatory": build the feeder, verify the beat, then arm.
- `2026-09-07-my-instruments-reported-green-while-measuring-nothing.md` §2: run
  `c4-count-parity.test.sh` before concluding no C4 impact.
- `2026-11-29-the-fixtures-agreed-with-a-ruling-the-provider-source-disproves.md`: validate with
  Terraform 1.10.5 (CI pin), not a newer local binary; use a private `TF_DATA_DIR` for an
  `init -backend=false` (`2026-06-30-merge-queue-iac-provider-schema-probe-and-positional-rule-readers.md`).

**Stack skills.** `soleur:typescript-node` (repo has `tsconfig.json`; the manifest row is TypeScript).
Functional-overlap check: no community artifact provisions a `betteruptime_heartbeat`; nothing installed.

**Conventions.** Read before edit; absolute paths in the worktree; Terraform validated without
credentials or state only.

## Files to Create

- `apps/web-platform/infra/factory-runner-heartbeat.tf`

## Files to Edit

- `.github/workflows/apply-web-platform-infra.yml` (one `-target` line, after `doppler_secret.git_data_host_heartbeat_url_prd`)
- `plugins/soleur/lib/heartbeat-manifest.ts` (one `MANIFEST` row)
- `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` (two checks; `RS_MIN_CASES`
  raised by the measured number of added rows)
- `scripts/lib/test-affected-paths.sh` (`apps/web-platform/infra/factory-runner-heartbeat.tf` and
  `apps/web-platform/infra/arm-heartbeats.sh` into
  `AFFECTED_APPS_FACTORY_ORCHESTRATOR_INFRA_SCRIPTS_RUNNER_SCRIPTS_TEST_SH_PATHS`, each with a one-line
  `# runner-scripts.test.sh reads it` comment; and `apps/web-platform/infra/factory-runner-heartbeat.tf`
  into `AFFECTED_PLUGINS_SOLEUR_PATHS` with a `# heartbeat-reprovision-parity / terraform-target-parity
  discover it over infra/*.tf` comment — measured during deepen: with `--paths` set to only this file,
  both the `plugins/soleur` group and `runner-scripts.test.sh` print `AFFECTED_SELECTED ... 0`)
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` +1, with the
  established PLACEMENT / TRUTH / NO SUBSTITUTE comment for this plan: its own `credentials_required`
  declaration moves the repo-global ratchet; re-measure against the merge base before bumping, the
  number is often renumbered at rebase)
- `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` (§3.4: one
  sentence after the `--arm-one` block naming the A3 flip PR and its evidence)

## Implementation Phases

### Phase 1 — Guards first (RED)

1. In `runner-scripts.test.sh`, before the case-count floor, add (repo root =
   `"$(cd "$INFRA_DIR/../../.." && pwd)"`):
   - `heartbeat: tf name equals the scripts' literal` — from
     `apps/web-platform/infra/factory-runner-heartbeat.tf`, comment-stripped, take the brace-bounded
     body of `resource "betteruptime_heartbeat" "factory_runner_stg" {`; extract a quoted literal
     `name = "..."` (a non-literal value or an empty extraction is RED, never "equal empty strings");
     assert it equals `NAME=` in `create-betterstack-source.sh`; assert the body carries
     `paused = true` and `ignore_changes = [paused]`.
   - `heartbeat: never on the per-merge arm list` — on the comment-stripped
     `apps/web-platform/infra/arm-heartbeats.sh`, no line matches `factory_runner_stg` or
     `soleur-factory-runner-stg`; the file must exist and be non-empty (no vacuous GREEN).
   - Raise `RS_MIN_CASES` by exactly the number of rows added (run the suite before and after,
     record both counts).

   **Deepen insight (measured on scratch copies, 2026-12-22).** The suite runs `set -uo pipefail`
   (no `-e`, line 17); `check` `eval`s its second argument, so read values as `\"\$v\"` inside it,
   never baked in as `'$v'` (an `arm_one` line contains `'`). Baseline `Summary: 262 passed` (measured); with the
   two rows below, 264, so `RS_MIN_CASES` goes 262 → 264. Reuse the quote-aware `strip_comments` and
   brace-depth `hcl_block` of `apps/web-platform/infra/seo-redirect-monitors.test.sh` (~80-117),
   double-quote only, header pinned to this one resource, exit 3 unless exactly one header matches.
   Each check computes a verdict string (`ok` or the first reason) so a RED row names its cause:

   ```bash
   RS_ROOT="$(cd "$INFRA_DIR/../../.." && pwd)"
   HB_TF="$RS_ROOT/apps/web-platform/infra/factory-runner-heartbeat.tf"
   HB_ARM="$RS_ROOT/apps/web-platform/infra/arm-heartbeats.sh"
   hb_count() { local n; n="$(grep -cE -- "$1" <<<"$2" || :)"; [[ "$n" =~ ^[0-9]+$ ]] && printf '%s' "$n" || printf '%s' -1; }
   hb_script_name() {  # NAME='x' or NAME="x", exactly one line, [a-z0-9-] only
     local n; n="$(grep -c '^NAME=' "$1" 2>/dev/null || :)"
     [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -eq 1 ] || return 0
     sed -nE "s/^NAME=(['\"])([a-z0-9][a-z0-9-]*)\\1[[:space:]]*\$/\\2/p" "$1"
   }
   # hb_tf_verdict: [ -s file ] || tf-missing-or-empty; block via hb_block or not-exactly-one-resource-block;
   #   name attribute exactly once; plain "[a-z0-9-]" literal (local.x / "${...}" -> name-not-a-plain-literal);
   #   equals hb_script_name; paused = true exactly once; ignore_changes = [paused] exactly once; else ok.
   # hb_arm_verdict: [ -s file ] || arm-script-missing-or-empty; positive control: >= 1 arm_one line seen
   #   (a scan blind to the list would pass anything); no non-comment line matches factory[-_.]?runner[-_.]?stg.
   hb_v="$(hb_tf_verdict "$HB_TF" "$SCRIPT_DIR/create-betterstack-source.sh")"
   check "heartbeat: tf name equals create-betterstack-source.sh NAME=, born paused, paused ignored [$hb_v]" "[ \"\$hb_v\" = ok ]"
   hb_a="$(hb_arm_verdict "$HB_ARM")"
   check "heartbeat: soleur-factory-runner-stg is never on the per-merge arm list [$hb_a]" "[ \"\$hb_a\" = ok ]"
   ```

   The Guard 1 / Guard 2 mutation rows are driven once by hand and recorded, not added as permanent
   suite rows (CTO Guard 1 ruling: one new check). With the `.tf` absent the name row reads
   `tf-missing-or-empty` (RED) and the arm row `ok`; with the Phase 2 HCL both are `ok`.
2. Run `bash apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`: the name row is RED (file
   absent), the arm-list row GREEN.
3. Drive Guard 1 mutations 2, 3 and 4 (script-side literals) once against the existing fixtures. Each
   was measured RED on scratch copies during deepen (row 2: 17 existing rows; row 3: ~417 and ~423;
   row 4: ~443), so no extra literal is expected; re-confirm once and record in mutation-results.md. If one stays GREEN, add
   exactly that literal to the new name check and record why.

### Phase 2 — The resource (GREEN)

4. Create `apps/web-platform/infra/factory-runner-heartbeat.tf`. Header comment: ADR-352 F23; the
   feeder is `factory-runner-heartbeat.timer` on the factory-runner host owned by
   `apps/factory-orchestrator/infra`; the URL reaches Doppler `soleur-factory-runner/stg` only via
   `create-betterstack-source.sh` at A1, so no `doppler_secret` here; born paused, NOT on the
   per-merge arm list, armed only by `arm-heartbeats.sh --arm-one` after A3 per runbook §3.4;
   `runner-apply.sh` pauses it before any host remove/replace; removal (runbook §7.3 step 4): in a PR
   carrying no other destructive change, delete the resource block, its manifest row and the
   runner-scripts name check, and KEEP the `-target` line — a bare target on an address with no
   configuration plans its destroy (precedent: `doppler_secret.zot_heartbeat_url_prd`,
   `terraform-target-parity.test.ts` ~7578), while without it Terraform plans "No changes" and leaves
   the heartbeat in state; the destroy guard counts it in `resource_deletes`, so the merge commit
   needs a line containing exactly `[ack-destroy]` (which acks every delete in that plan, hence the
   isolated PR); drop the `-target` only after that apply logs
   `betteruptime_heartbeat.factory_runner_stg: Destruction complete`. Then the resource:

   ```hcl
   resource "betteruptime_heartbeat" "factory_runner_stg" {
     name       = "soleur-factory-runner-stg"
     period     = 60
     grace      = 180
     call       = false
     sms        = false
     email      = true
     push       = false
     team_wait  = 0
     # Literal name of the only team in this Better Stack workplace (case-sensitive provider lookup).
     team_name  = "Your team"
     policy_id  = var.betterstack_paid_tier ? betteruptime_policy.inngest[0].id : null
     paused     = true
     sort_index = 0

     lifecycle {
       ignore_changes = [paused]
     }
   }
   ```

   `policy_id` is byte-identical to `git_data_host_prd` (`git-data.tf`) and `bastion`
   (`uptime-alerts.tf` ~921); `null` on the free tier (CTO, advisor point 3). The block above is the
   intended content; run `terraform fmt` on the real file, since the `team_name` comment splits the
   alignment group exactly as in `git-data.tf`.

   **Deepen insight (terraform-architect, 2026-12-22).** Validated against a scratch root pinned to
   provider 0.20.17: every attribute exists with the sibling's type (`policy_id` is a string, so no
   `tonumber()`, which only the logs-alert policies need); unset optional+computed attributes
   (`critical_alert`, `heartbeat_group_id`, `maintenance_*`) produce no recurring diff; after an
   API arm, `ignore_changes = [paused]` keeps the refreshed `false` in every later plan, including
   one that updates another attribute.

5. Add `-target=betteruptime_heartbeat.factory_runner_stg \` to the bridge-less plan step, directly
   after `-target=doppler_secret.git_data_host_heartbeat_url_prd \` (keep the backslash continuation).

### Phase 3 — Manifest row (ADR-117)

6. Append to `MANIFEST` (after the last row, keeping the two-space-indented row-open and row-close brace layout that
   `inngest-server-probe-heartbeat.test.sh`'s row splitter needs):

   ```ts
   {
     name: "factory_runner_stg",
     // #14504 / ADR-352 F23: beat from factory-runner-heartbeat.timer on the factory-runner host
     // (apps/factory-runner/host, root apps/factory-orchestrator/infra). Born paused; armed only by
     // `arm-heartbeats.sh --arm-one` after A3. `none` until the A3 flip PR makes it a fed row with
     // evidence chosen against the measured host (first candidate: the factory-runner-start.service
     // ExecStart line).
     arming: "external-probe",
     paused: true,
     feeder: { kind: "none", url_secret: null, tracking_issue: 14504 },
     exempt_reason: "<CTO R1 wording, below>",
   },
   ```

   `exempt_reason` gist (CTO R1): on-host probe feeder (`factory-runner-heartbeat.timer` runs
   `heartbeat.sh`, which pings only when the runner `/health` is ok and cloudflared `/ready` answers
   200) on the dedicated factory-runner host, which belongs to a DIFFERENT Terraform root
   (`apps/factory-orchestrator/infra`); its only delivery and reprovision path is the attended
   `runner-apply.sh` (sets `host` and `host-replace`, committed expected sets), which pauses this
   heartbeat before any host remove or replace and prints the re-arm form. It is not an
   `apply-web-platform-infra.yml` apply_target, so ADR-103's `replace_target` cannot express it;
   `runner-scripts.test.sh` guards that route. In substance a dedicated host boot in another root,
   classified `external-probe` because the manifest models only this root's replace routes. It must
   not contain "Not dedicated-host-boot".

   `url_secret: null` is accurate at merge: the Doppler secret is written at A1 by
   `create-betterstack-source.sh`, and `heartbeat.sh` reads the key `BETTERSTACK_HEARTBEAT_URL=` from
   the on-host secrets file (line 76) without ever expanding `$BETTERSTACK_HEARTBEAT_URL`, so the
   `url_secret` deref probe (`heartbeat-manifest.ts:103`) would never match the real feeder.

### Phase 4 — Verification (credential-free, no state)

7. With the CI-pinned binary `TF=~/.local/share/mise/installs/terraform/1.10.5/terraform` (equivalently
   `mise x terraform@1.10.5 -- terraform`), a private `TF_DATA_DIR=$(mktemp -d)` and a scratch
   `TF_PLUGIN_CACHE_DIR`: `$TF -chdir=apps/web-platform/infra init -backend=false -input=false`, then
   `$TF -chdir=apps/web-platform/infra validate` and
   `$TF fmt -check apps/web-platform/infra/factory-runner-heartbeat.tf`. No `plan`, no `apply`, no
   state, no credentials (the provider download uses the network).
8. After the registry edits, `bash scripts/test-all.sh --print-selection --paths=apps/web-platform/infra/factory-runner-heartbeat.tf`
   must print `AFFECTED_SELECTED ... 1` for the `plugins/soleur` group and for
   `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` (both measured `0` before the
   edit, 2026-12-22); repeat with `--paths=apps/web-platform/infra/arm-heartbeats.sh` for
   `runner-scripts.test.sh`. The pre-pass took 765 s locally under load; run it without a short
   timeout.
9. `bash scripts/test-all.sh --affected` once (it selects the parity suites, `heartbeat-live-reconcile`,
   `runner-scripts.test.sh` and `preflight-discoverability-test`; record its wall time; the heavy
   member `terraform-target-parity.test.ts` measured 155 s locally on the unchanged tree). Outside
   test-all: `python3 scripts/lint-encryption-posture.py`,
   `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash scripts/pre-push-ratchet-lane.sh`, and
   `mise x shellcheck@0.9.0 -- shellcheck apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`.
   If B10 or M15d time out again, re-run that suite alone on an idle machine before treating it as a
   regression.
10. Then CI's required `test` check on the pushed head.

### Phase 5 — Runbook line and ship notes

11. Runbook §3.4, after the `--arm-one` code block and before the expense-ledger sentence, one
    sentence: then open the A3 flip PR for #14504, which changes the `factory_runner_stg` row of
    `plugins/soleur/lib/heartbeat-manifest.ts` from `feeder: none` to a fed row, citing the
    `arm-one-result ... outcome=armed` line, a `--status` read showing `paused=false`, and a
    `runner-observability-probe.sh` read with `runner_heartbeat` rows >= 2 since the arm.
12. PR body: `Ref #14504` (never `Closes`), `## Changelog`, a first-lines statement of the merge
    effects (one paused heartbeat created by the per-merge apply; a routine `web-platform-release.yml`
    run on the path match), and a statement that nothing was applied, armed or provisioned by this PR.
13. At ship time, add an unticked checklist item to #14504's issue BODY (CTO F2 (a)): "- [ ] A3 flip
    PR: change the `factory_runner_stg` row from `feeder: none` to a fed row, with evidence chosen
    against the measured host (first candidate: the `factory-runner-start.service` `ExecStart=`
    line), after a measured `--arm-one` (evidence per runbook §3.4); part 2 uses `Ref #14504`, not
    `Closes`; #14504 closes only with this PR. Until then the reconcile cannot see a paused
    `factory_runner_stg`."

## Infrastructure (IaC)

### Terraform changes

- Root: `apps/web-platform/infra` (existing, R2 backend). New file `factory-runner-heartbeat.tf`, one
  resource. Provider `BetterStackHQ/better-uptime ~> 0.20` (lock 0.20.17), unchanged. No new
  variables, no sensitive inputs (the heartbeat URL is an attribute in state, never an input).

### Apply path

- A new paused vendor object, created by the per-merge `apply-web-platform-infra.yml` run on merge
  (the `-target` line). No host, no downtime, no replace. Blast radius: one paused Better Stack
  heartbeat, plus whatever a routine `web-platform-release.yml` run does on this merge (its push
  filter matches `apps/web-platform/**` and `plugins/soleur/**`; `reusable-release.yml`'s inner
  `check_changed` gate decides whether an image is built and deployed). The PR body says so in its
  first lines. This PR runs no apply; the merge-time workflows are the repo's automated path.

### Host fan-out

- Not applicable: no `terraform_data` SSH provisioner is added.

### Distinctness / drift safeguards

- `lifecycle { ignore_changes = [paused] }`: the attended A3 arm (and `runner-apply.sh`'s pauses) are
  never reverted by a later apply; source `paused = true` is a lower bound only (ADR-117).
  `ignore_changes` covers updates only: if the heartbeat is deleted outside Terraform, the next
  per-merge apply re-creates it paused with a NEW ping URL, so the arm is lost and the URL copied into
  `soleur-factory-runner/stg` at A1 goes stale. Recovery: re-run the A1 URL copy
  (`create-betterstack-source.sh`), then `--arm-one`. Before the A3 flip the reconcile is silent on it
  (`none` row); the A3 `--arm-one` measurement (no beat lands) is the detector.
- Not on the per-merge arm list (guarded by the new runner-scripts check and, for column-0
  single-quoted spellings, by the deadline-array pin in `terraform-target-parity.test.ts`).
- The ping URL (a capability secret) lands in `terraform.tfstate` on the encrypted R2 backend, as for
  every existing heartbeat; it is copied to Doppler by the A1 script, never through Terraform.
- Stage scope: `stg` only (`soleur-factory-runner/stg`); no prd runner exists.

### Vendor-tier reality check

- `policy_id` is gated on `var.betterstack_paid_tier` (default false → `null`, email-only), like
  every sibling. Live inventory 22 heartbeats before this PR (ADR-222 marker above); the cap is
  unresolved; a refusal surfaces as a failed per-merge apply.

## Observability

```yaml
liveness_signal:
  what: Better Stack heartbeat soleur-factory-runner-stg (betteruptime_heartbeat.factory_runner_stg), pinged every 60 s by factory-runner-heartbeat.timer only while the runner /health is ok and cloudflared /ready answers 200
  cadence: 60 s period, 180 s grace (pages about 4 minutes after the last good beat once armed)
  alert_target: Better Stack email to the workspace team "Your team" (policy only on the paid tier)
  configured_in: apps/web-platform/infra/factory-runner-heartbeat.tf
error_reporting:
  destination: Better Stack (absence alert); the per-merge apply run log for a create failure; the twice-daily heartbeat-live-reconcile job (scheduled-terraform-drift.yml) for absent-live
  fail_loud: "apply-web-platform-infra.yml plan/apply step ::error:: on a refused create; reconcile reason=absent-live for a declared-but-missing monitor; runner-apply.sh 'preflight FAIL: heartbeat soleur-factory-runner-stg not found'"
failure_modes:
  - mode: the -target line is missing, so the heartbeat is never created
    detection: terraform-target-parity.test.ts uncovered-resource assertion at PR time; reconcile absent-live after merge; runner-apply.sh preflight FAIL from A1 on
    alert_route: PR CI red; heartbeat-reconcile-mismatch issue; the attended A1 session stops
  - mode: name drift between the .tf and the factory-orchestrator scripts
    detection: runner-scripts.test.sh "heartbeat: tf name equals the scripts' literal" at PR time
    alert_route: PR CI red (required test check)
  - mode: the heartbeat is added to the per-merge arm list and unpaused before the host exists
    detection: runner-scripts.test.sh "never on the per-merge arm list"; terraform-target-parity.test.ts deadline-array pin
    alert_route: PR CI red
  - mode: after the A3 arm, a runner-apply.sh pause is never re-armed, or A3 never arms it
    detection: runner-apply.sh prints the re-arm form on every pause and on a failed apply; the reconcile cannot see it while the row is feeder none (accepted gap, CTO R2 dissent); the A3 flip PR makes the row fed, after which the twice-daily reconcile raises fed-but-paused
    alert_route: attended session output; the unticked #14504 body checklist item; heartbeat-reconcile-mismatch issue after the flip
logs:
  where: GitHub Actions logs of apply-web-platform-infra.yml and scheduled-terraform-drift.yml; Better Stack heartbeat incident history; the runner's own beat log lines go to the Better Stack source soleur-factory-runner-stg
  retention: GitHub Actions log retention (90 days default); Better Stack plan retention
discoverability_test:
  command: bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-factory-runner-stg
  expected_output: "name=soleur-factory-runner-stg"
  credentials_required: "Better Stack API read scope (BS_TOKEN from BETTERSTACK_API_TOKEN_READONLY, soleur/prd_terraform) — whether the monitor exists and is paused lives only in Better Stack's API; no unauthenticated endpoint exposes a heartbeat's state"
```

## Encryption Posture

```yaml
at_rest:
  - store: betteruptime_heartbeat.factory_runner_stg ping URL (a capability secret) in terraform.tfstate
    mechanism: provider-managed:Cloudflare R2 server-side encryption (the web-platform root's existing R2 backend and its existing ADR-140 ledger row)
    evidence: apps/web-platform/infra/main.tf `backend "s3"` block (R2) and the existing ledger entry `r2.terraform_state_backend` in scripts/encryption-posture-ledger.json; no new store is introduced, the URL joins the existing state object exactly as the 22 sibling heartbeat URLs do
    defends_against: a raw read of the R2 bucket's disks
    does_not_defend: anyone holding the R2 state credentials or a Doppler read token for soleur-factory-runner/stg can read the URL and forge beats
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:no new store; the existing backend row is verified by its own ledger entry
in_transit:
  - connection: factory-runner host (heartbeat.sh) -> uptime.betterstack.com heartbeat endpoint (existing ADR-352 connection; this PR only creates the endpoint)
    enforced_at: apps/factory-runner/host/heartbeat.sh curl --proto '=https' --tlsv1.3 and the URL regex ^https://uptime\.betterstack\.com/
    tls: HTTPS, TLS 1.3 minimum
    cert_verification: on
    does_not_defend: a leaked ping URL lets a third party send false beats (masking a dead runner)
    disclosed_as: not-publicly-claimed
```

## Guard Contract

### Guard 1 — the Terraform heartbeat carries the scripts' name and is born paused

**Property.** The heartbeat Terraform creates carries the exact name the factory-orchestrator scripts
look up, and is born paused with `paused` ignored by later applies.

**Assembly.** The lookups resolve the monitor by exact name at four literals: `name =` inside the
`betteruptime_heartbeat.factory_runner_stg` block, `NAME=` in `create-betterstack-source.sh`, the
`select(.attributes.name == "...")` literal in `runner-apply.sh`'s preflight, and the
`--arm-one <name>` argument inside `runner-apply.sh`'s `REARM_FORM`. The three script-side literals
are already pinned by the existing fixtures keyed on `soleur-factory-runner-stg` (~404/~412-420,
~443, ~525-533); the new check ties the one unpinned literal, the `.tf` name, to `NAME=`. `runner-decommission-offtf.sh:51` `NAME=` names the log source and
its heartbeat pause delegates to `create-betterstack-source.sh --pause`, so it is not a fifth lookup.
Residuals: the runbook §3.4 copy of the `--status` / `--arm-one` commands is documentation, not
pinned; the `name=soleur-factory-runner-stg` inside `REARM_FORM`'s success line is unpinned (row
~443 matches only `arm-one-result .*outcome=armed`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change the `.tf` `name` to `soleur-factory-runner-stg2` | RED (new check) |
| 2 | Change `create-betterstack-source.sh` `NAME=` to a different value | RED (new check; measured: 17 existing rows) |
| 3 | Change only the `runner-apply.sh` preflight `select(... == "...")` literal | RED (measured: existing rows ~417 and ~423; the ~426 FAIL-message row stays GREEN) |
| 4 | Change only the `--arm-one` name inside `REARM_FORM` | RED (measured: existing row ~443 only) |
| 5 | Delete the resource block, or replace the literal with `name = local.x` (own dispatch) | RED, never "equal empty strings" |
| 6 | Drop `ignore_changes = [paused]`, or set `paused = false` | RED |

Harness row: a must-PASS input reorders the block's attributes (name last) and adds a header comment
that names another heartbeat.

**Anchor.** The live lookup itself: `runner-apply.sh`'s preflight fails closed at A1 when no
heartbeat carries the name.

### Guard 2 — never on the per-merge arm list

**Property.** No per-merge arm call can unpause this heartbeat.

**Assembly.** The per-merge arm set is the `arm_one` call lines in the `--arm` branch of
`apps/web-platform/infra/arm-heartbeats.sh` (the only per-merge unpause path; the workflow step calls
that script). The guard scans the whole comment-stripped file, a superset of that branch.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `arm_one 'betteruptime_heartbeat.factory_runner_stg' 'factory-runner-stg' 200 \|\| rc=1` | RED |
| 2 | Add a line arming by the live name `soleur-factory-runner-stg` | RED |
| 3 | Add a compliant comment line naming the heartbeat, then a second real `arm_one` line for it | RED (the comment alone stays GREEN) |
| 4 | Point the guard at a missing or empty file (own dispatch) | RED, never vacuous GREEN |

**Anchor.** The `armOneDeadlines` pin in `terraform-target-parity.test.ts` (~9913) is a second
detector, but only for column-0, single-quoted `arm_one '…' '…' N` spellings; an indented or
double-quoted call bypasses it, which is why this guard scans every non-comment line.

## Architecture Decision (ADR/C4)

### ADR

- No ADR edit (CTO R5 final). The row uses ADR-117's existing `none` + `tracking_issue` idiom (the
  `host_kernel_*` precedent), and ADR-352 lines 845-851 already record the heartbeat, its owner root
  and its timing. No ADR-103 amendment.

### C4 views

- No C4 edit. Checked all three model files: the external system `betterstack` exists; the container
  `platform.infra.factoryRunner` exists; the edge `platform.infra.factoryRunner -> betterstack`
  (`model.c4` line 574) already describes the heartbeat ping to `soleur-factory-runner-stg`. No new
  external human actor, external system, container or access relationship. `c4-count-parity.test.sh`
  counts Sentry heartbeat workflows and is run in Phase 4 to back this conclusion.

## Open Code-Review Overlap

- #13854 (Pin every graded apply line and workflow-level keys for host-creating jobs in other
  workflows) names `terraform-target-parity`. Acknowledge: this plan does not edit that suite and
  adds no host-creating job; the concern is separate.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; the runner serves only
  synthetic `tenant-staging-*` tenants before #14327. A missing heartbeat stops the attended A1
  session at its preflight; a heartbeat armed too early would page the owner falsely.
- **If this leaks, the user's workflow is exposed via:** the ping URL, which lets a third party send
  false beats for the staging runner (masking an outage); no user data passes through it.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** a paused staging monitor for a host that is not
  provisioned and serves synthetic tenants only cannot reach a user.

`threshold: none, reason: the touched infra and workflow paths create one paused staging heartbeat with no user data and no production host behind it.`

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings R1-R5 and the plan-review re-ruling (R2 final: `feeder: none`; R5 final:
no ADR edit; Guard 1 trimmed; F2 option (a)), recorded in
`knowledge-base/project/specs/feat-one-shot-14504-factory-runner-heartbeat/decision-challenges.md`.
Operations (expense ledger) is not touched: the three runner expense rows flip at A3, not here, and a
Better Stack heartbeat adds no line item on the current tier. Legal: Article 30 PA-42 already names
the dedicated heartbeat under the existing Better Stack recipient. No product/UI surface.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Add `betteruptime_heartbeat.factory_runner_stg` in `apps/web-platform/infra`. Create it paused, with `lifecycle { ignore_changes = [paused] }`, the same shape as `git_data_prd`." [brief] | Files to Create `factory-runner-heartbeat.tf`; Phase 2 step 4 | mapped |
| 2 | "Add its row to `plugins/soleur/lib/heartbeat-manifest.ts` in the same diff (ADR-117)." [brief] | Phase 3 step 6 | mapped |
| 3 | "Make sure the runbook flow lines up" [brief] | Research Reconciliation rows 1-2; Guard 1; Guard 2; Phase 5 step 11 | mapped |
| 4 | "Align the new resource's `name` and any tests to what those consumers expect" [brief] | Guard 1 (`runner-scripts.test.sh`) | mapped |
| 5 | "verify existing tests that pin heartbeat-manifest / betterstack heartbeat resources (e.g. a parity test between the .tf resources and heartbeat-manifest.ts) so the new row passes them" [brief] | Phase 2 step 5 (`-target`); Phase 4 steps 8-9 | mapped |
| 6 | "the PR body uses \"Ref #14504\", not Closes" [brief] | Phase 5 step 12 | mapped |
| 7 | "Leave part 2 (the logs alerts F15/F16) for after A1" [brief] | — | descoped — justification: the brief assigns part 2 to a later PR that needs the A1-created source |
| 8 | "Validate offline only (terraform init -backend=false / validate)." [brief] | Phase 4 step 7 | mapped |
| 9 | "Do not edit a heavy test suite just to re-anchor it. Change the thing it anchors on instead" [brief] | Neither parity suite is edited (AC4) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `factory-runner-heartbeat.tf` | asks 1 | asked |
| `heartbeat-manifest.ts` row | asks 2 | asked |
| `-target` line in `apply-web-platform-infra.yml` | asks 5 | asked |
| `runner-scripts.test.sh` two checks | asks 3-4 | asked |
| runbook §3.4 line | asks 3 | asked |
| `scripts/lib/test-affected-paths.sh` rows | — | inferred — justification: `runner-scripts.test.sh` now reads two files outside its registered extent; unregistered, an edit to them would not select the suite locally |
| `preflight-discoverability-test.test.ts` baseline +1 | — | inferred — justification: the diff touches `apps/*/infra/`, so a `discoverability_test` is mandatory, and the honest one needs credentials; the repo-global ratchet counts it |
| #14504 body checklist item | — | inferred — justification: the `none` row's flip needs an owner part 2 cannot close out from under it (CTO F2 (a)) |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `plugins/soleur`, `apps/factory-orchestrator`, `scripts` (+ `knowledge-base` runbook)
- Planned files: 7 | Estimated changed lines: ~90
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — over the root-count threshold only. The roots are parity-coupled: the
  resource, its `-target` line and its manifest row must land together or CI reds on each half; the
  registry rows must land with the reads they register; the baseline bump must land with the plan
  that moves it. No seam yields a green half.

## Acceptance Criteria

- [ ] AC1: `apps/web-platform/infra/factory-runner-heartbeat.tf` declares exactly one
  `betteruptime_heartbeat "factory_runner_stg"` with `name = "soleur-factory-runner-stg"`, `period = 60`,
  `grace = 180`, `paused = true` and `lifecycle { ignore_changes = [paused] }`, and no other resource,
  `output` or `doppler_secret`.
- [ ] AC2: the bridge-less plan step of `.github/workflows/apply-web-platform-infra.yml` carries
  exactly one `-target=betteruptime_heartbeat.factory_runner_stg \` line (grep count `1`), and no
  dispatch job targets it.
- [ ] AC3: `MANIFEST` has one `factory_runner_stg` row: `arming: "external-probe"`, `paused: true`,
  `feeder` deep-equal to `{ kind: "none", url_secret: null, tracking_issue: 14504 }`, no
  `arming_pending`, and an `exempt_reason` naming `apps/factory-orchestrator/infra` and
  `runner-apply.sh` and not containing "Not dedicated-host-boot".
- [ ] AC4: `heartbeat-reprovision-parity.test.ts`, `terraform-target-parity.test.ts` and
  `heartbeat-live-reconcile.test.ts` pass, and `git diff --name-only origin/main...HEAD` lists
  neither parity suite.
- [ ] AC5: `runner-scripts.test.sh` passes with the two new checks, `RS_MIN_CASES` raised by the
  measured number of added rows, and every Guard 1 and Guard 2 mutation row driven RED once (results
  recorded in `knowledge-base/project/specs/feat-one-shot-14504-factory-runner-heartbeat/mutation-results.md`,
  which ship folds into the PR body; ship rewrites the body, so a record written there directly is lost).
- [ ] AC6: `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/arm-heartbeats.sh apps/factory-runner/` exits 0.
- [ ] AC7: Terraform 1.10.5 `init -backend=false` + `validate` succeed for `apps/web-platform/infra`;
  `fmt -check` clean on the new file. No plan or apply was run.
- [ ] AC8: `test-all.sh --print-selection` shows both parity suites and `runner-scripts.test.sh`
  selected; `c4-count-parity.test.sh`, `lint-encryption-posture.py`, `pre-push-ratchet-lane.sh` and
  shellcheck 0.9.0 on the edited shell test pass.
- [ ] AC9: `preflight-discoverability-test.test.ts` G1 passes with the bumped baseline and its dated
  comment naming this plan.
- [ ] AC10: runbook §3.4 names the A3 flip PR and its three evidence reads, after the `--arm-one` block.
- [ ] AC11: PR body has `Ref #14504` and no closing keyword for #14504; #14504's body carries the
  unticked A3 flip checklist item.

## Test Scenarios

- Parity green: the new resource is discovered by `heartbeat-reprovision-parity.test.ts` and matched
  by the manifest row; `checkFeeders` finds no templatefile bake and (`url_secret` null) no deref probe.
- Target coverage: removing the `-target` line reds `terraform-target-parity.test.ts`'s uncovered list.
- Reconcile: a live paused `soleur-factory-runner-stg` with the `none` row raises nothing; a missing
  one raises `absent-live` (existing logic).
- Guard 1 and Guard 2 mutation matrices above, each row driven once and reverted.
- `--arm-one` ceiling: 60 + 180 - 40 = 200 >= 150, so the runbook command is not refused.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not add an `arm_one` line, `arming_pending` or a `doppler_secret` (Cut List). Do not edit
  anything under `apps/factory-runner/`.
- Do not edit `heartbeat-reprovision-parity.test.ts` or `terraform-target-parity.test.ts`; if either
  reds, change the `.tf`, the `-target` line or the manifest row they anchor on.
- The A3 flip PR owns the evidence choice, against the measured host. `bootstrap.sh` line 183 alone
  is the wrong evidence: it enables the timer for later boots only; the first-boot start is the
  `factory-runner-start.service` `ExecStart=` line.
- `-target` lines are backslash-continued; a missing `\` silently truncates the target list.
- Validate with Terraform 1.10.5, not the 1.17 binary also installed.
