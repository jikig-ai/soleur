---
title: "infra: lower the soleur-bastion-prd heartbeat grace from 1200 s to 480 s (epic #9421 step 3, #12867 session A stage 2)"
date: 2026-12-04
slug: infra-bastion-heartbeat-grace-480
branch: feat-one-shot-12867-bastion-heartbeat-grace-480
issue: 12867
closes: none
type: infra
priority: p2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
pr: 13540
lane: cross-domain
---

# infra: lower the soleur-bastion-prd heartbeat grace from 1200 s to 480 s

Ref #12867, Ref #9421. Never `Closes` either: #12867 is the epic step, not this PR.

The spec has no valid `lane:`, so this plan defaults to cross-domain (TR2, fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-04
**Gates run:** 4.6 User-Brand Impact, 4.7 Observability (probe-verb gate rc=0), 4.8 PAT sweep (no hits),
4.10 Encryption Posture, 4.11 Guard Contract (`lint-guard-contract.py` green), and 4.12 Scope Check. All passed.
4.5, 4.55, 4.9 and 4.13 do not fire: there is no SSH provisioner, no downtime-inducing operation, no UI
surface and no new autonomous task.
**Agents used:** `soleur:engineering:review:observability-coverage-reviewer`, a read-only verification
agent (scratch-dir runs), and the plan-phase panel (CTO T1-T7; DHH, Kieran and simplicity).
**Attribution checks:** 85af3093c6 and a33a2654f9 are ancestors of `origin/main`, and #13154 is MERGED
at a33a2654f9. The cited rule ids `hr-observability-layer-citation` and `hr-dispatch-async-must-arm-watch`
are active in AGENTS.md.

### Key improvements

1. Guard 1 row 5, the rollback rule's in-tree check, was tested in a scratch dir. Two facts come out of
   the run:
   - Reaching "interval order" also needs `hb_render_ok`'s own `UNITS` timer pin moved to 15min.
     Otherwise it reds earlier, at "bastion-egress.timer text".
   - With the pin moved, grace 480 reds and grace 1200 passes.
   The plan's row and the Phase 2 step now say how to drive it.
2. Each Observability failure mode now cites a layer: the workflow run log (layer 6) via
   `notify-apply-failure` and the boot-verify verdict. A new mode covers an apply that re-paused or
   replaced the monitor.
3. The `discoverability_test` is now the runbook's real doppler-wrapped status form. It asserts the
   whole line, `paused=false status=up period=60 grace=480`, through `grep -c`, with expected `1`.
   `grace=480` alone would pass on a paused monitor.

### New considerations discovered

- The observability reviewer's live read-only status read printed `paused=false status=up period=60
  grace=1200`, so the plan's premise still holds.
- The mutation anchors were simulated on a scratch copy at 480: `grace     = 480` matches once in the
  file, and `= 480\n` matches once in the block. The only other `480` in `uptime-alerts.tf` is a comment
  at :683.
- No other consumer reads the bastion grace. `heartbeat-manifest.ts` has no grace field, the reconcile
  code has no bastion literal, and `arm-heartbeats.sh` reads grace live.

## Overview

The grace PR of #12867 session A. The bastion's Better Stack heartbeat (`betteruptime_heartbeat.bastion`,
name `soleur-bastion-prd`, period 60 s) keeps a 1200 s grace. That grace was sized for the old
15-minute egress refresh. The stage-1 template (#13157, merged as 85af3093c6 by PR #13376) moved the
refresh to 5 minutes, and its replace is live: run 47296484060 at 85af3093c6, server 178955730, private
IP 10.0.1.70, READY 2026-12-04 09:19:54 UTC. ADR-327's 2026-12-01 "Grace" bullet prescribes the next step:
move grace to 480 s through the per-merge apply and read it back live.

After this PR, silence pages the owner by email about 9 minutes (60 s period + 480 s grace) after the
last beat, not about 21 minutes. The repo's statements of the old figure move with it. The runbook gains
the rollback rule: grace goes back to 1200 s before any template whose refresh + 60 s is not below the
grace goes live.

Preconditions, verified by the parent session on 2026-12-04:

- the stage-1 template merged as 85af3093c6 (PR #13376, merged 07:52:33 UTC);
- replace run 47296484060 on that commit read READY at 09:19:54 UTC;
- `arm-heartbeats.sh --status soleur-bastion-prd` read `paused=false status=up period=60 grace=1200` at
  09:21 UTC.

## Research Reconciliation — Brief vs. Record

| Brief claim | Record | Plan response |
| --- | --- | --- |
| The rollback rule exists "because the 1200 s grace was sized to cover a slow first boot". | The grace was sized for the egress refresh window, never for first boot. The comment at a33a2654f9 (#13154) says "grace 1200 covers one 15-minute refresh window in which the vendor's address can leave the allow set". 85af3093c6 kept that reason with a 5-minute refresh. ADR-327:338-343 files a slow replace boot under "expected page, not paused". Measured first boots are short on both templates: about 3 minutes from apply start to READY on the old template (run 46976006201) and on the new one (run 47296484060). | The rollback rule states the record's reason. A pre-#13157 template refreshes every 15 minutes, so the beat can stay silent for 900 + 60 = 960 s. That is more than 540 s, so 480 s would page on a routine vendor address change. Ruled by CTO (T1). |
| "three files" (uptime-alerts.tf, bastion.test.sh, the runbook) | The repo grep finds four more pins of the figure for this monitor. `plugins/soleur/test/terraform-target-parity.test.ts` pins `grace: "1200"` and has two mutation rows keyed on `= 1200\n`, so it reds on this change. `host-kernel-patch-cadence.md` states 21 minutes twice. `model.c4:1089` (plus the generated `model.likec4.json`) states it once. ADR-327 states it at :215 and :237. | All four are in Files to Edit, as the brief allows ("plus any other repo-wide pins"). The two gate-test JSON fixtures are recordings, not pins, and stay as they are (CTO T2). |
| Expect `status=up` after the apply. | `ignore_changes = [paused]` (uptime-alerts.tf:891-894), so the apply cannot re-pause the monitor. The recorded provider 0.20.17 plan treats grace drift as an in-place `update` (`tests/scripts/test-bastion-host-birth-gate.sh:101-103,127`), which keeps the monitor's id and its URL. The host bakes that URL. | Pre-merge AC: the PR's plan comment shows `betteruptime_heartbeat.bastion` updated in place, not replaced. |

## Research Insights

### Premise Validation

- #12867 OPEN, #9421 OPEN. #13157 CLOSED (by PR #13376, MERGED 2026-12-04T07:52:33Z, merge commit
  85af3093c6). #13113 CLOSED. #13401 (dead-man for the kernel marker) OPEN; this PR does not touch it.
- Run 47296484060: `headSha` 85af3093c6, conclusion success. Its step times: Terraform apply
  (bastion replace) 09:16:47-09:18:49, boot-verify 09:18:49-09:19:54 UTC.
- `apply-web-platform-infra.yml`:
  - push trigger on `apps/web-platform/infra/**` (:17-20). `uptime-alerts.tf` and `bastion.test.sh` both
    match, and neither sits under an excluded sub-root.
  - The `apply` job runs on push (:248-250).
  - The saved plan carries `-target=betteruptime_heartbeat.bastion` (:582).
- The resource's only `ignore_changes` is `[paused]` (uptime-alerts.tf:891-894). `grace` is applied.
- Collision pre-check (`collision-precheck.sh 12867`):
  - #13540 is this branch's own draft.
  - #13536 touches none of the planned files.
  - #13428 (PR B) touches no planned file.
  - #13500 (draft, raw-script user_data) touches `bastion.test.sh` and the end of ADR-327 (:402+). It does
    not touch the grace lines, the interval block or the Grace bullet. A textual conflict is possible;
    there is no semantic overlap. #13500 changes the template but not the refresh figures, so the
    rollback rule does not fire for it.
  - The foreign `test-all.sh` processes belong to other worktrees.
- No ADR rejects the mechanism. ADR-327 2026-12-01 "Grace" prescribes it.

### Property List

- P1. The live monitor pages about 9 minutes after the last beat (period 60 + grace 480).
- P2. A vendor address change inside one egress refresh window does not page (refresh + 60 s < grace,
  360 < 480).
- P3. Every repo statement of this monitor's grace and page time matches the live value.
- P4. A template whose refresh + 60 s is not below the grace cannot go live against 480 s. The tree
  reds the pairing, the gates force apply-before-replace, and the runbook states the rule.
- P5. The change reaches production only through the merge's push-triggered apply. A live read-only
  status read verifies it.

### Cut List

- Pause and re-arm around the change. P5 does not need it: an in-place grace update keeps the arm
  (`ignore_changes = [paused]`).
- A new guard for the rollback order. P4 is already covered by `bastion.test.sh`'s interval-order
  assertion, and by both bastion gates refusing any non-no-op heartbeat change.
- Editing the two gate-test JSON fixtures. They buy no property: they are recordings, no assertion reads
  their grace, and the `update` case is built as `$l + {grace: 300}` (CTO T2).
- A new ADR-327 addendum. P3 is met by dated pointer notes in the existing bullets (CTO T3).
- Flipping the #13157 addendum's "Status: adopting" and the model.c4 kernel-marker TARGET wording. Those
  depend on the kernel-marker delivery read, not on grace (CTO T5). They are out of this PR's scope.

### Replace silence, measured on the population the budget governs

The budget is the silence between the old bastion's last beat and the new bastion's first beat. Both
happen inside the window from Terraform apply start to boot-verify READY. Read with
`gh run view <id> --json jobs`:

| Run | Template | Apply start | READY | Window |
| --- | --- | --- | --- | --- |
| 46196464336 (birth) | pre-#13157 | 2026-11-28 22:25:59 | 22:28:45 | 166 s |
| 46976006201 (D3 replace) | pre-#13157 | 2026-12-02 21:41:58 | 21:45:05 | 187 s |
| 47296484060 (replace) | #13157 | 2026-12-04 09:16:47 | 09:19:54 | 187 s |

On 47296484060, first-boot `runcmd_start` 09:18:42 to `fresh_boot_ready` 09:19:37 UTC is 55 s. The
largest window, 187 s, is well under 540 s, which leaves about 6 minutes of margin. A slower replace
that pages is "expected, not paused, boot-verify is the verdict" (ADR-327:341-342).

### Residual risks (CTO T7)

- A failed DNS lookup keeps the previous allow set (ADR-327, vendor-name bullet). If the vendor's address
  rotates and the next refresh's lookup also fails, the silence runs to about 2 x 360 + 60 = 780 s. That
  is more than 540 s, so it causes one email page that clears itself. 1200 s absorbed this case; 480 s
  does not. The rotation rate is not measured. This is accepted because the page is email only and
  clears itself. It is written into the runbook's triage text.
- The beat timer is pinned `AccuracySec=1s`, `OnUnitActiveSec=60` (`bastion-cloud-init.yml:223-226`), so
  the gaps between beats are about 60 s. Only the refresh timer carries the 60 s default slack, and
  `bastion.test.sh` already models it.

### Files and conventions

- `apps/web-platform/infra/uptime-alerts.tf:864-895`: the resource and its reason comment (:873-875).
- `apps/web-platform/infra/bastion.test.sh:1014-1054`: the interval order (`refresh + SLACK < grace`,
  :1028), its comment arithmetic (:1016), and the grace mutation (:1049-1054).
- `plugins/soleur/test/terraform-target-parity.test.ts`: `BASTION_HB_PINS` (~:11904-11916), and the rows
  `10 grace 86400` and `10 grace 30` (~:12095-12096). They go through `inHb`/`sub`, which require exactly
  one match of the from-text (~:12023-12034).
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`: :94 (replace step), :135 (state line),
  :185 ("pages after 21 minutes"), "Triage of a page" (:187+).
- `knowledge-base/engineering/operations/runbooks/host-kernel-patch-cadence.md:42,104`.
- `knowledge-base/engineering/architecture/diagrams/model.c4:1089`. Regenerate with
  `bash scripts/regenerate-c4-model.sh`, gated by `plugins/soleur/test/c4-model-freshness.test.sh`.
- ADR-327: :215, :237, :338-343.
- How the suites run: `bastion.test.sh` runs under `infra-validation.yml` (`apps/web-platform/infra/*.test.sh`).
  The parity suite runs under bun (`bun test plugins/soleur/test/terraform-target-parity.test.ts`).
  `bastion.test.sh` has a `MIN_CASES` floor (:1524), and one added row only raises the count.
- The PR plan comment comes from `infra-validation.yml`'s pull_request-only `terraform plan -refresh=false`
  job (:1720+). It shows config-vs-state, so state's 1200 against the config's 480 appears there.

### Institutional learnings applied

- `2026-10-11-the-fix-landed-green-and-left-its-own-pin-red.md`: a changed value left its mutation row
  pinned to the old literal. Every from-text (`grace     = 1200` and `= 1200\n`) moves with the value.
- `2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`: a `.c4` edit ships with the
  regenerated `model.likec4.json` in the same commit.
- `2026-10-11-record-the-id-before-the-unpause-and-read-it-back.md`: verify by a live read, not by the
  apply's exit status.
- `2026-11-05-attribute-live-state-to-the-apply-that-realized-it-and-pointers-drift-from-their-record.md`:
  the record states the live figure only as "live once the per-merge apply reads back"; the read-back is
  recorded on #12867.
- `2026-07-20-adding-a-second-copy-of-a-guarded-literal-disarms-the-first.md`: the boundary row uses its
  own mutated copy of uptime-alerts.tf, never a second literal in the real file.

## Proposed Solution

One PR, edits only, no new resources. Every edit traces to P1-P5.

### Files to Edit

1. `apps/web-platform/infra/uptime-alerts.tf`: change `grace     = 1200` to `grace     = 480`, and rewrite
   the reason comment (:873-875) in about four lines. It must state:
   - the window: one 5-minute refresh plus the refresh timer's 60 s default slack is 360 s, below 480;
   - the page: about 9 minutes (60 + 480 s) after the last beat;
   - the brief's two safety facts. First, boot-verify, not the page, decides a replace. Second, the
     stage-1 template's first boot on run 47296484060 (`runcmd_start` 09:18:42 to `fresh_boot_ready`
     09:19:37 UTC) is well inside the window;
   - the history: 1200 while the refresh ran every 15 minutes;
   - a pointer: "a 15-minute-refresh template needs 1200 first: bastion-host.md, Rolling the template
     back".
   Keep the other run IDs and the population table out of the .tf: they live in this plan and the PR
   body, where staleness is harmless (plan review, DHH + simplicity). Drop "#12867 must revisit it when
   the bastion gains a consumer": this PR is that revisit.
2. `apps/web-platform/infra/bastion.test.sh`:
   - the comment at :1014-1016 says `360 < 480`;
   - the grace mutation's from-text at :1049-1053 becomes `grace     = 480` (to-text stays `300`);
   - add one boundary row. It is a second `mutate` of `uptime-alerts.tf` to `grace     = 360`
     (refresh + 60 == grace), through `hbr_src "a grace equal to one refresh plus slack" …`, and must red
     "interval order". The row's comment says why equality is unsafe: after the refresh loads the new
     address, the next beat can still be up to 60 s away, so equality leaves no margin (CTO T4).
3. `plugins/soleur/test/terraform-target-parity.test.ts`:
   - `BASTION_HB_PINS.grace` becomes `"480"`;
   - rows `10 grace 86400` and `10 grace 30` use from-text `"= 480\n"`.
4. `knowledge-base/engineering/operations/runbooks/bastion-host.md`:
   - :94: "If the new host is not beating about 9 minutes (60 s period + 480 s grace) after the destroy,
     the owner gets one email". Add: a replace measured about 3 minutes from apply start to READY.
   - :135: state the birth as a fact. The live host was born from the #13157 template (replace run
     47296484060 at 85af3093c6, server 178955730, READY 2026-12-04 09:19:54 UTC). Make no
     kernel-marker claim, so the wording does not depend on the pre-ready read (CTO T5; plan review).
     Then: "Period 60 s, grace 480 s (1200 s until #12867's grace PR): silence pages the owner by email
     about 9 minutes after the last beat."
   - A new paragraph **Rolling the template back** under "Heartbeat". Before any bastion template whose
     egress refresh + 60 s is not below `grace` goes live (every pre-#13157 template: 15-minute refresh,
     960 s > 540 s), `grace` goes back to 1200 s first:
     - in the same PR as the template revert, or an earlier one;
     - applied by its per-merge apply;
     - read back with the status form (`grace=1200`) before the replace dispatch.
     State why: 480 s would page on a routine vendor address change. Name the two checks: `bastion.test.sh`'s
     interval order reds a tree that pairs that refresh with 480 s, and both bastion gates refuse a replace
     while the live grace differs from the Terraform value ("A plan refused on the heartbeat").
   - :185: "**A replace of an armed bastion pages after about 9 minutes**".
   - "Triage of a page": one sentence. A page that clears within about 15 minutes, with no boot-verify
     fault, is consistent with a vendor address rotation plus a missed refresh (CTO T7a).
5. `knowledge-base/engineering/operations/runbooks/host-kernel-patch-cadence.md:42,104`: "about 21 minutes"
   becomes "about 9 minutes".
6. `knowledge-base/engineering/architecture/diagrams/model.c4:1089`: "silence pages after about 21 minutes"
   becomes "silence pages after about 9 minutes (grace 480 s)". Change nothing else on that edge (CTO T5).
   Then regenerate `model.likec4.json` with `bash scripts/regenerate-c4-model.sh`.
7. `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
   (CTO T3, option c):
   - append to the 2026-12-01 "Grace" bullet: "Moved to 480 s by #13540 (2026-12-04); live once the
     per-merge apply reads back `grace=480`.";
   - at :215 and :237, add the pointer "(now 480 s, about 9 minutes; see the 2026-12-01 "Grace" bullet)"
     and keep the original words;
   - leave :399 as it is (it is true of #13157).

### Files to Create

None. Pipeline artifacts: this plan, `knowledge-base/project/specs/feat-one-shot-12867-bastion-heartbeat-grace-480/{tasks.md,decision-challenges.md}`,
and any session-state or `knowledge-base/INDEX.md` the pipeline writes.

### Not edited (deliberately)

- `tests/scripts/test-bastion-host-birth-gate.sh:105,111` and `test-bastion-host-replace-gate.sh:141,147`
  (`"grace": 1200`). These are dated provider recordings (CTO T2).
- Archived plans and specs (the brief's rule).
- ADR-327 :399, and the #13157 "Status: adopting" flip (CTO T5).

## Implementation Phases

1. **RED.** Edit `uptime-alerts.tf` to 480 only, then run both suites. `bastion.test.sh` reds with
   `harness "the grace mutation did not land"`, and the parity suite reds on `heartbeat grace reads
   ["480"], want 1200`. That proves the pins see the value.
2. **Pins.** Move the from-text literals and the pin, and add the 360 boundary row. Both suites go green,
   and the new row reports "is caught". Re-run Guard 1 row 5 and its must-PASS twin once by hand on the
   final tree. Drive `hb_render_ok <render>` with `BEAT_SH=<scratch beat, MAX_AGE_S=2700>` and
   `HBR_TF=<scratch tf at 480, then 1200>`. The render comes from `render`/`body` over a scratch template
   with `OnUnitActiveSec=15min` (`terraform console` and `templatefile`, no network). Use a scratch copy of
   the function whose `UNITS` timer pin reads 15min. It must be red at 480 and green at 1200. Record both
   results in the PR body.
3. **Comment and prose.** Write the uptime-alerts.tf comment, the runbook edits (:94, :135, rollback
   paragraph, :185, triage sentence), the cadence runbook, model.c4 with its regenerated JSON, and the
   ADR-327 pointers.
4. **Sweeps.** Run the residual greps in the Acceptance Criteria, the C4 tests, and the guard-contract lint
   on this plan.

## Infrastructure (IaC)

### Terraform changes

- `apps/web-platform/infra/uptime-alerts.tf`: an in-place attribute change on the existing
  `betteruptime_heartbeat.bastion` (`grace` 1200 -> 480). No new resource, provider, variable or secret.
  The provider pin is unchanged (better-uptime 0.20.17).

### Apply path

The merge's push-triggered `apply` job in `apply-web-platform-infra.yml` (saved plan, `-target=betteruptime_heartbeat.bastion`).
No dispatch, no host replace, no downtime. The bastion is untouched, and its baked URL is unchanged
because the update is in place. Blast radius: one monitor's alert timing.

### Host fan-out

None. No `terraform_data` SSH provisioner is involved.

### Distinctness / drift safeguards

- `lifecycle.ignore_changes = [paused]` keeps the owner's live unpause. `grace` is deliberately not
  ignored.
- Between the merge and that apply's success, a bastion dispatch plans an in-place heartbeat update and
  is refused by both gates, and nothing is destroyed. This is the runbook's existing "A plan refused on the
  heartbeat" case.
- A monitor replace would issue a new URL and orphan the host's baked one. The pre-merge AC checks that
  the plan shows `update in-place`.

### Vendor-tier reality check

`policy_id` stays tier-gated (`var.betterstack_paid_tier`). Grace is available on the current tier: the
live monitor already carries `grace=1200`.

## Observability

```yaml
liveness_signal:
  what: "Better Stack heartbeat soleur-bastion-prd, fed every 60 s by bastion-heartbeat.timer on the bastion"
  cadence: "60 s period; pages after 60 + 480 s of silence (was 60 + 1200 s)"
  alert_target: "owner email (email = true; policy_id tier-gated)"
  configured_in: "apps/web-platform/infra/uptime-alerts.tf (betteruptime_heartbeat.bastion)"

error_reporting:
  destination: "Better Stack incident on soleur-bastion-prd; per-merge apply failure via the apply workflow's notify-apply-failure job"
  fail_loud: "the status form prints grace=1200 after the merge's apply (not applied), or a non-up status"

failure_modes:
  - mode: "the per-merge apply did not apply the grace (skipped, failed or superseded)"
    detection: "workflow run log (layer 6): the apply job's conclusion in apply-web-platform-infra.yml, routed by its notify-apply-failure job; then the post-merge status read prints grace=1200"
    alert_route: "notify-apply-failure on a failed apply; the agent's post-merge read reports a skipped or superseded one to the owner; remedy is the manual-rerun dispatch on the owner's typed go"
  - mode: "the apply re-paused or replaced the monitor (a new id and URL the host does not ping)"
    detection: "the status read (vendor API, read-only) prints paused=true, a status other than up, or an id other than the pre-merge one"
    alert_route: "the agent's post-merge read reports it to the owner; a replaced monitor is the runbook's Recreating the monitor case"
  - mode: "a replace is slower than about 9 minutes"
    detection: "workflow run log (layer 6): the boot-verify verdict of the bastion-host-replace run, next to the Better Stack incident on soleur-bastion-prd"
    alert_route: "owner email; expected and self-clearing on a green run (ADR-327 2026-12-01 Grace)"
  - mode: "vendor address rotation plus a missed refresh (silence up to about 780 s)"
    detection: "Better Stack incident that clears within about 15 minutes, with the workflow run log (layer 6) of any recent replace showing no boot-verify fault"
    alert_route: "owner email; runbook Triage of a page names the pattern"
  - mode: "a template with a 15-minute refresh goes live against 480 s"
    detection: "bastion.test.sh interval order reds the tree; both bastion gates refuse a replace while live grace differs"
    alert_route: "CI red on the PR; the dispatch's ::error:: line"

logs:
  where: "Better Stack heartbeat incident history; apply-web-platform-infra.yml run logs; bastion boot trail in Sentry"
  retention: "GitHub Actions logs 90 days; Better Stack incident history per plan"

discoverability_test:
  command: 'bash -c "doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- bash -c ''BS_TOKEN=\$BETTERSTACK_API_TOKEN_READONLY exec bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-bastion-prd'' | grep -c ''paused=false status=up period=60 grace=480''"'
  expected_output: "1"
  credentials_required: "BETTERSTACK_API_TOKEN_READONLY (Doppler soleur/prd_terraform, run through the runbook's doppler run status form) - a heartbeat's live grace has no unauthenticated read"
```

Layers (`hr-observability-layer-citation`): the signal is the Better Stack heartbeat (vendor monitor). No
Sentry SDK or log shipper runs on the bastion for the beat, and this PR adds no code path on the host. The
read is the read-only status form, with no SSH.

## Encryption Posture

This PR introduces no store and no connection. The existing bastion rows are unchanged and are restated
from the heartbeat plan.

```yaml
at_rest:
  - store: "bastion.baked_credentials_on_host (existing ledger row, unchanged by this PR)"
    mechanism: "plaintext-exception"
    evidence: "apps/web-platform/infra/bastion-cloud-init.yml write_files /etc/soleur/bastion-heartbeat.env 0600 root; the monitor URL does not change on an in-place grace update"
    defends_against: "nothing at rest; the disk holds no user data"
    does_not_defend: "any root on the host or a state reader obtains the heartbeat URL and can spoof or fail this one monitor's beat"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:no inbound path to the bastion"
in_transit:
  - connection: "bastion -> uptime.betterstack.com (heartbeat), unchanged"
    enforced_at: "apps/web-platform/infra/bastion-heartbeat.sh curl --proto =https --tlsv1.2 over the bastion-egress.sh allowlist"
    tls: "https / TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a holder of the URL spoofing beats; a rooted bastion beating while compromised"
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "unchanged: LUKS would need an unlock secret on the same disk; the value only spoofs one monitor"
  tracking_issue: "#12867"
  reevaluate_when: "the bastion stores anything beyond the OS, its host key, the Sentry DSN, its heartbeat URL, its Logs token and journald"
  expires_on: "2027-02-15"
```

## Guard Contract

### Guard 1 — bastion heartbeat interval order (`bastion.test.sh`)

**Property.** The live grace exceeds one egress refresh plus the refresh timer's 60 s slack
(`refresh + 60 < grace`), so one vendor address change inside a refresh window never pages, and a
template whose refresh does not fit cannot be paired with the grace in one tree.

**Assembly.** One chokepoint: `hb_render_ok`'s Python block. It reads `refresh` from the rendered
`bastion-egress.timer` `OnUnitActiveSec`, `grace` and `period` from the `betteruptime_heartbeat.bastion`
block of `uptime-alerts.tf` (exactly one match each, via `one()`), and `max_age` from
`bastion-heartbeat.sh`, and asserts `interval order` at :1028. `hbr_src` drives the same function with a
mutated tf, beat script or render.

**Mutation matrix:**

| # | Mutation | Expected |
| --- | --- | --- |
| 1 | `grace = 300` in a mutated copy of uptime-alerts.tf (below one refresh) | RED "interval order" |
| 2 | `grace = 360` (refresh + 60 == grace): the new boundary row | RED "interval order" |
| 3 | `<` changed to `<=` at :1028, with row 2 in place (the guard's own comparison) | row 2 reports "is NOT caught" |
| 4 | a second `grace =` line added to the heartbeat block after the compliant first | RED "not exactly one" (design row: `hbr_src` accepts only "interval order", so this runs by hand through `hb_render_ok` directly) |
| 5 | the real pre-#13157 pairing restored: `OnUnitActiveSec=15min` AND `MAX_AGE_S=2700` (as at `85af3093c6^`), plus the function's own `UNITS["bastion-egress.timer"]` pin moved to 15min, as a full template revert would do; grace 480 | RED "interval order" (960 < 480 fails). Paired must-PASS: the same set with grace 1200 passes (1920 <= 2700, 960 < 1200). A refresh-only mutation would be red even at 1200 (2 x 960 > 900) and proves nothing about the rollback rule (plan review, Kieran). Without the `UNITS` move it is red at "bastion-egress.timer text" before the interval check (:905-913; the existing row at :1149 depends on this). Measured 2026-12-04 by scratch run (deepen-plan): 480 gave rc=1 `interval order`, 1200 gave rc=0, and the unmodified function gave rc=1 `bastion-egress.timer text` at both |
| 6 | the from-text of row 1 left at `grace     = 1200` after the value moves (harness row) | harness exit "the grace mutation did not land" |

Must-PASS: the real tree with `grace = 480` passes. Rows 1, 2 and 6 run in the suite. Rows 3, 4 and 5
are design rows and are not run in CI; row 5 and its must-PASS twin are run once by hand in Phase 2,
because they are the in-tree evidence for the runbook's rollback rule. Row 3 is carried by row 2's "is caught" output: a `<=` slip turns
it into "is NOT caught".

Guard 2 is not a contract of this PR. The parity test's `BASTION_HB_PINS` is an existing pin that
only moves its literal (plan review, DHH).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The bastion has no consumer until PR B
  and the dialer PRs, so no user path crosses it. A broken grace means the owner gets a bastion page
  late (unapplied, still 21 minutes) or a spurious one (address rotation plus a missed refresh).
- **If this leaks, the user's data / workflow / money is exposed via:** no new vector. No secret, URL or
  data path changes. The monitor URL is unchanged by an in-place update.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the change moves one internal monitor's alert timing on a host
  that serves no user yet. It is not `aggregate pattern`, because no user-facing surface depends on the
  bastion before the dialer PRs.
- `threshold: none, reason: the touched infra file changes only the alert timing of an internal heartbeat on a host with no user-facing consumer; no user data, credential or request path changes.`

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled T1-T7 on 2026-12-04 (see `decision-challenges.md`):

- record-based rollback rationale, scoped to the refresh property;
- fixtures left;
- ADR pointer notes;
- the 360 boundary row;
- state-line update, leaving the ADR status paragraph to #13554;
- read-only verification with a D1a-style remedy;
- residual rotation-plus-missed-refresh page accepted and documented.

Product, Marketing, Legal, Finance, Operations, Sales and Support: no implications. The change is to
infra alert timing.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
| --- | --- | --- | --- |
| 1 | "Lower the soleur-bastion-prd Better Stack heartbeat grace from 1200 s to 480 s (apps/web-platform/infra/uptime-alerts.tf, the bastion heartbeat resource, currently `grace = 1200` with its reason comment; its pin in apps/web-platform/infra/bastion.test.sh)" | Files to Edit 1, 2 | mapped |
| 2 | "applied through the per-merge infra apply, then read back live with the read-only status form of apps/web-platform/infra/arm-heartbeats.sh --status soleur-bastion-prd (expect grace=480, paused=false, status=up)" | Infrastructure (IaC) Apply path; Post-merge AC | mapped |
| 3 | "Rewrite the bastion-host runbook's 21-minute lines" | Files to Edit 4 | mapped |
| 4 | "plus any other 1200 s / 21-minute statement about this monitor anywhere in the repo" | Files to Edit 3, 5, 6, 7 | mapped |
| 5 | "Rollback rule: a template rollback of the bastion must put grace back to 1200 s first (write this into the runbook's rollback guidance)" | Files to Edit 4 (Rolling the template back), 1 (comment) | mapped (reason corrected per the record, CTO T1) |
| 6 | "The parent session will do the runbook's kernel-marker delivery read before opening the PR; the plan should list it as a pre-ready check, not plan it as work." | Pre-ready AC | mapped |
| 7 | "confirm in .github/workflows/apply-web-platform-infra.yml that a merge touching uptime-alerts.tf is applied by the push-triggered apply, and that the heartbeat's `grace` is not in an ignore_changes list" | Research Insights, Premise Validation | mapped |
| 8 | "PR body uses \"Ref #12867\" (and Ref #9421), never Closes." | Pre-merge AC | mapped |
| 9 | "Check the original rationale for 1200 s ... so the new comment states why 480 s is now safe" | Research Reconciliation; Files to Edit 1 | mapped |
| 10 | "No SSH. No git stash." | Observability (status form only); no step uses either | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
| --- | --- | --- |
| uptime-alerts.tf grace + comment | ask 1, ask 9 | asked |
| bastion.test.sh from-text | ask 1 ("its pin in apps/web-platform/infra/bastion.test.sh") | asked |
| bastion.test.sh 360 boundary row | — | inferred — justification: the margin narrows from 840 s to 120 s, and without the row a `<` to `<=` slip at :1028 passes green (CTO T4) |
| terraform-target-parity.test.ts pin + rows | ask 4 ("any other 1200 s ... statement about this monitor anywhere in the repo") | asked |
| bastion-host.md :94, :185 and rollback paragraph | asks 3, 5 | asked |
| bastion-host.md :135 state sentence | ask 3 (the same line carries "grace 1200 s ... about 21 minutes") | asked |
| bastion-host.md triage sentence | — | inferred — justification: 480 s introduces a new self-clearing page shape (rotation plus missed refresh) that 1200 s absorbed; without the sentence triage reads it as a dead host (CTO T7a) |
| host-kernel-patch-cadence.md :42, :104 | ask 4 | asked |
| model.c4 :1089 + model.likec4.json | ask 4 | asked |
| ADR-327 pointers | ask 4 | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform/infra/`, `plugins/soleur/test/`, `knowledge-base/engineering/`
- Planned files: 8 (plus pipeline artifacts) | Estimated changed lines: about 60, excluding the generated JSON
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [ ] `grep -nE '^\s*grace\s*=\s*480$' apps/web-platform/infra/uptime-alerts.tf` prints one line inside
  `resource "betteruptime_heartbeat" "bastion"`, and `grep -nE 'grace *= *1200' apps/web-platform/infra/uptime-alerts.tf`
  prints nothing.
- [ ] `bash apps/web-platform/infra/bastion.test.sh` passes. It includes the rows "a grace below one
  refresh" and "a grace equal to one refresh plus slack", both "is caught".
- [ ] `bun test plugins/soleur/test/terraform-target-parity.test.ts` passes.
- [ ] Residual sweep, two commands, neither head-truncated. A repo-wide 1200 grep is useless here:
  it hits about 40 unrelated `1200 s` bounds (www-redirect `confirmation_period`, CI wallclock
  bounds), measured 2026-12-04.
  1. `git grep -n -I -E '\b21 minutes\b|21-minute' -- ':!**/archive/**' ':!knowledge-base/project/plans/**' ':!knowledge-base/project/specs/**'`
     prints only ADR-327 :215 and :237 (the original words, each followed by the 480 s pointer) and
     :343 (the Grace bullet's own text). Before this PR it printed 11 lines.
  2. `git grep -n -E '1200' -- apps/web-platform/infra/bastion.test.sh plugins/soleur/test/terraform-target-parity.test.ts knowledge-base/engineering/operations/runbooks/bastion-host.md knowledge-base/engineering/operations/runbooks/host-kernel-patch-cadence.md`,
     plus `awk '/^resource "betteruptime_heartbeat" "bastion"/,/^}/' apps/web-platform/infra/uptime-alerts.tf | grep -n 1200`
     and the 8 comment lines above that block. They print only lines that name 1200 as history or as the
     rollback value ("was 1200", "1200 s until #12867's grace PR", "back to 1200"), plus the parity
     test's unrelated `#12007` hits. There is no `grace = 1200`, `grace: "1200"` or `= 1200\n`.
- [ ] `bash scripts/regenerate-c4-model.sh` leaves no diff after the commit. These pass:
  `bash plugins/soleur/test/c4-model-freshness.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`,
  and `(cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts)`.
  The last two are vitest suites, not bun.
- [ ] `python3 scripts/lint-guard-contract.py <this plan>` passes.
- [ ] The PR's `infra-validation.yml` plan comment for `apps/web-platform/infra` shows
  `betteruptime_heartbeat.bastion will be updated in-place` with `grace = 1200 -> 480`, and no
  replace of that address.
- [ ] The PR body carries `Ref #12867` and `Ref #9421` and no `Closes`/`Fixes`/`Resolves` of either.
- [ ] The diff touches only the 8 files in Files to Edit (`model.likec4.json` included) plus the
  pipeline's own artifacts (this plan, `specs/feat-one-shot-12867-bastion-heartbeat-grace-480/*`, and
  `knowledge-base/INDEX.md` if regenerated).

### Pre-ready checks (parent session; not planned as work)

- [ ] The runbook's kernel-marker delivery read ("Replacing the bastion" step 4) for the 47296484060
  boot: a `bastion` row `fresh`, `kernel_state=observed`, `age_hours=0`, with `uptime_s` no larger than
  the seconds since 09:19:54 UTC. The result is recorded on #12867. It changes no line of this PR,
  because :135 makes no kernel-marker claim.

### Post-merge (operator-gated where marked)

- [ ] Merge only on the owner's typed go naming the exact merge command (decision O1). The merge starts
  the production apply.
- [ ] The push-triggered `apply-web-platform-infra.yml` run for the merge commit is found
  (`gh run list --workflow apply-web-platform-infra.yml --event push --commit <merge sha> --json databaseId,url`)
  and watched to completion (`gh run watch <id>`, armed per `hr-dispatch-async-must-arm-watch`). Its
  `apply` job concludes `success`.
- [ ] Agent, read-only, no go needed (CTO T6), from a clean detached worktree at the merge commit: the
  runbook's status form prints `name=soleur-bastion-prd … paused=false status=up period=60 grace=480`.
- [ ] If it prints `grace=1200` after a green apply, read that apply's log for the heartbeat line. If the
  apply skipped or failed, the remedy is
  `gh workflow run apply-web-platform-infra.yml -f apply_target=manual-rerun -f reason='grace 480 read-back (#12867)'`,
  which needs the owner's typed go naming that exact command (decision O2). Then read again.
- [ ] The read-back line and its UTC time are posted as a comment on #12867.

## Test Scenarios

- unit: given the real tree at grace 480, `hb_render_ok` passes (`360 < 480`, `720 <= 900`).
- unit: given grace 300 or 360 in a mutated tf, `hb_render_ok` fails with "interval order".
- unit: given the pre-#13157 pairing (`OnUnitActiveSec=15min`, `MAX_AGE_S=2700`, and the function's `UNITS` timer pin at 15min) with grace 480,
  `hb_render_ok` fails with "interval order"; with grace 1200 it passes (the rollback rule's in-tree
  check; run once by hand in Phase 2).
- unit: given the parity tree at grace 480, `bastionHeartbeatViolations` returns `[]`; with 86400 or 30
  it names `heartbeat grace reads`.
- integration (post-merge, live, read-only): given the merge's apply is green, the status form prints
  `grace=480 paused=false status=up`.

## Dependencies & Risks

- #13500 (draft) edits `bastion.test.sh` and ADR-327's tail. Expect a textual merge conflict; whichever
  PR lands second rebases. No semantic overlap.
- Residual rotation-plus-missed-refresh page (about 780 s of silence): accepted and documented (CTO T7a).
- Kernel-marker delivery read failing does not block this PR's grace change. It changes only the :135
  wording (CTO T5).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold fails `deepen-plan` Phase 4.6.
- Every from-text literal moves with the value. A `mutate`/`sub` keyed on `1200` fails as a harness
  error, not a guard red. Phase 1 proves the pins see the value before they are moved.
- The residual sweep must not be `head`-truncated, and it must include the parity test, which the
  brief's three-file list missed.
- `model.c4` and `model.likec4.json` go in one commit.

## Plan Review (2026-12-04)

The panel was DHH, Kieran and code-simplicity. The eng panel ran alone: the named panel's devex lens is
`soleur:engineering:cto`, and it had already ruled T1-T7 for this plan. The fixes below are mechanical
and were applied:

- the .tf comment cut to about four lines, keeping the run 47296484060 first-boot figures the brief asked
  for (DHH and simplicity);
- run IDs removed from runbook :94, and the parity-test comment removed (simplicity);
- runbook :135 states the birth only, with no kernel-marker branch (DHH and simplicity, consistent with
  CTO T5);
- the pre-merge "fresh status read" check and the Phase 2 by-hand `<=` check removed (DHH and
  simplicity);
- Guard 2 dropped, because it only moves an existing pin (DHH);
- the residual sweep rewritten to two scoped commands, because the old one matched about 20 unrelated
  `1200 s` bounds and missed ADR-327:237 (Kieran);
- the C4 vitest command corrected (Kieran);
- Guard 1 row 5 corrected to the real pre-#13157 pair, `15min` with `MAX_AGE_S=2700`, with its grace-1200
  must-PASS twin (Kieran);
- row 4 marked as run by hand (Kieran).

Not applied: the DHH and simplicity proposal to drop the ADR-327 :215/:237 pointers. That is a technical
item the CTO already ruled on (T3, option c, which keeps the original words with a pointer), so the
ruling stands and the dissent is recorded in `decision-challenges.md`. Also not applied: compressing the
Encryption Posture and Observability blocks to one line. Those blocks are what deepen-plan Phases 4.7
and 4.10 check.
