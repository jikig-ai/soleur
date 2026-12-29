---
title: "infra: re-enable Cloudflare Load Balancing for app.soleur.ai on the Soleur account"
date: 2026-11-29
slug: infra-re-enable-cloudflare-load-balancing
branch: feat-one-shot-12983-cf-load-balancing
issue: 12983
pr: 13169
type: infra
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
status: planned
---

## Enhancement Summary

**Deepened on:** 2026-11-29. **Reviewers:** architecture-strategist, spec-flow-analyzer, code-simplicity-reviewer,
security-sentinel, test-design-reviewer, CPO (sign-off with conditions), CTO (rulings R1 to R8, recorded in
`decision-challenges.md`). The "run every agent and every skill" fan-out was bounded to these lenses.

Main changes: the merge does release and deploy the app, so the hold names it; the serve prefilter stays broad; the
create grader pins content, not only addresses, and can recover an IP-changed partial apply; the soak test runs on a
fixed clock; the gate-job byte pin becomes a key allowlist; recovery text for a red overlay and a flag revert; four more
records.

## Overview

The owner bought Basic Load Balancing on the Soleur Cloudflare account on 2026-11-29. This plan is one reviewed PR
(#13169, draft) that turns the committed switch `cf_load_balancing_enabled` on and reconciles every gate, test, record
and runbook that pins it off.

The merge creates no Cloudflare object, but it is not inert: it touches `apps/web-platform/**`, so
`web-platform-release.yml` cuts a release and enters the production deploy chain, and `variables.tf` wakes
`registry-host-replace-dispatch.yml`. Neither reads `[skip-web-platform-apply]`. `app.soleur.ai` keeps serving from its proxied A record until a separate,
owner-authorized `cf-lb-overlay.yml` dispatch. The PR also makes that later dispatch able to succeed: today every GA
grader would refuse it, because the plan addresses gained a `[0]` index when the resources became count-gated.

**The merge is held.** See [Merge hold](#merge-hold). `Ref #12983` only, never a closing keyword: the issue closes after
the LB is applied and verified.

Spec lacks valid `lane:` (no spec.md), so `lane: cross-domain` (TR2 fail-closed).

## Merge hold

Nothing merges and no auto-merge is armed until one of these holds (brief, verbatim: "nothing may merge or arm
auto-merge until epic #12931 step 6 is done or session soleur-5b (its owner) posts on #12931 that the timing is fine"):

- **(A)** #12931 Phase 3 step 6 is done, read as the migration runbook reads it: the dispatched `manual-rerun` run is
  green AND the first `scheduled-terraform-drift.yml` run created after it has completed showing exactly list (a)
  (8 to add, 1 to change, 6 to destroy). Cite both run ids on PR #13169.
- **(B)** soleur-5b posts on #12931 that the timing is fine. soleur-5b answered on 2026-11-29 (#12931 comment
  7261294277): "Please hold #13169 until step 6 is green and the freeze has lifted". So (A) is the live condition. A later
  (B) post counts only if it states: the four LB creates it adds to every full-root plan (8/1/6 reads 12/1/6), the
  release and deploy, the registry wake, and that this PR touches three step-6 invariant paths
  (`apps/web-platform/infra`, `tests/scripts/lib`, `.github/workflows/apply-web-platform-infra.yml`), so a merge before the step-6 dispatch restarts the reviewed drift run
  and the owner's review.

Mechanics, all required:

1. PR #13169 stays a **draft**. `gh pr ready`, `gh pr merge` and `--auto` are not run by this pipeline. The ship phase
   stops at "draft, reviewed, green".
2. The PR body's first line is `HOLD (#12931 step 6): do not mark ready, do not merge, do not arm auto-merge.`
3. One branch commit carries `[skip-web-platform-apply]` alone on its line in its **body** (CTO F7, D10): the repository
   squash setting is `COMMIT_MESSAGES`, so the PR body does not reach main. Check the commits, not the PR body:
   `gh pr view 13169 --json commits --jq '.commits[].messageBody' | grep -cx '\[skip-web-platform-apply\]'` prints at least 1.
   The routine apply has nothing to apply for this PR, and an unskipped run would execute other pending items of the root.
   The PR also carries the `parked` label, and the required `secret-guards` check reds while it is there.
4. Just before merge, re-read #12931's newest comments and the merge-freeze paragraph of
   `cloudflare-account-migration.md`; a changed hold wins over this text. Only after this re-read is `parked` removed.
5. Pre-merge, read-only (CTO R7): the registry dispatcher's watermark (head of its last successful run on main) is a
   40-hex ancestor of main; its three render inputs (`cloud-init-registry.yml`, `zot-registry.tf`, `variables.tf`) do not
   differ between that watermark and main; this PR leaves `registry_server_type`, `registry_location` and
   `registry_volume_size` unchanged; no run is queued or active in `terraform-apply-web-platform-host`. After the merge
   the dispatcher run must log `deliver=false`. Read at plan time: `19bd251d05` to `8f894f3e10` no diff.

Early-merge recovery: before any dispatch nothing was created, so a revert PR destroys nothing (CTO D10). It touches the same
root, so one of its commits needs `[skip-web-platform-apply]` alone on a body line too, it starts another release, and the
owner of #12931 is told first.

No `cf-lb-overlay.yml` dispatch happens before the hold lifts either: it applies the same root, and step 6's invariant
is "no apply of this root".

## Research Reconciliation — Brief vs. Codebase

| Brief / issue claim | Reality (measured 2026-11-29) | Plan response |
|---|---|---|
| "deletes the validation and sets the flag true" is the code change | Necessary, not sufficient: the GA graders in `tests/scripts/lib/cf-lb-overlay-gate.sh` match `cloudflare_load_balancer_pool.web_1`, while a counted resource plans as `...web_1[0]`. Every GA arm would refuse. The gate's own refusal text says so | Phase 2 moves every GA address to `[0]` and adds a parity row derived from `cloudflare-lb.tf` |
| "keeps web-2 drained at weight 0 on the fresh create (ga-overlay passes web2_lb_weight=0)" | True for that arm. But `web2_lb_weight` defaults to 1, so any other full-root plan creates the pool with web-2 hot (measured by `terraform test` on a scratch copy with the flag true: default plans `{web-1:1, web-2:1}`, explicit 0 plans `{1,0}`) | CTO F1: default becomes 0 in this PR |
| "lb-staging must not add a third" | Nothing stops it once the flag is true: the three staging arms share only `lb_enabled_gate`. The staging pool has one origin, a third endpoint | CTO F2: `lb_enabled_gate` refuses the staging arms |
| "2 endpoints" for the GA pool | Two origins today, but `cf_lb_gate_ga` accepts a duplicate IP (a third billed endpoint) | CTO F3: exact-2 pin |
| "ga-lb-pool-soak follow-through" pins LB off | Its gate opens when the flag is true, and it would then read the OLD account: repo secrets `CF_API_TOKEN`/`CF_ACCOUNT_ID` are pre-move | CTO F5: account pin and anchor floor |
| Routine apply excludes the LB trio | Holds. Every other apply of this root is targeted too (`key-rotate.sh` builds `-target=` rows; `apply-deploy-pipeline-fix.yml`, bastion and host-replace jobs). `apply-web-platform-infra.yml` names no `cloudflare_load_balancer*` or `web_lb_health` target; `terraform-target-parity.test.ts` `OPERATOR_APPLIED_EXCLUSIONS` pins it. No targeted resource references the pool | AC7 re-checks; no change |
| Does a full plan now show the LB? | Yes. `scheduled-terraform-drift.yml` plans the full root untargeted, detect-only, so after merge it shows 4 creates until the dispatches | Drives the merge hold; stated in the runbook |
| Does the Terraform token hold LB permissions? | By design no: the migration plan's Phase 0 table minted `CF_API_TOKEN` without them ("Add ... only if `cf_load_balancing_enabled` is ever turned on"). Live scopes were not probed | Post-merge owner-authorized widen, then two checks before any dispatch (CTO R6); `--expect-lb-scopes` alone attests Read |
| Old-account LB ids in state? | Not in this root's state as of 2026-11-29 18:03Z: with `count = 0`, an LB entry in state would plan a destroy, and drift run 46292758686 (13/1/11, 14 addresses) lists none. `lb-staging` state was not read: **unverified** | CTO F2 refuses `staging-teardown` too |
| LB objects at Cloudflare on the new account | **Unverified** either way. No LB read was made | Post-merge step 3 lists them with the widened token; any pre-existing monitor, pool or LB is a stop |
| Does web-1's live path change when the LB is created? | Yes, at the dispatch, not at merge: edge to LB to pool `web-1` to the same web-1 IPv4 on :443 with the same zone config rule (`strict`). Same origin, one more component, and a monitor now decides "healthy". `fallback_pool_id` is the same pool (B1), and the A record stays. Traffic per Cloudflare docs: a weight-0 endpoint "should not receive any traffic sent to that pool". What happens when the only healthy endpoint has weight 0 is **not documented** | Post-merge step 5 requires both origins healthy; see User-Brand Impact |
| Purchase shape vs code | Monitor `interval = 60`, `check_regions = ["WEU"]` (one region), `steering_policy = "off"`: match the order shown at checkout | No change |
| Charged amount | Not confirmed. The ledger row says so | Phase 5 |
| Open PRs on `variables.tf` | #13006 edits the Sentry DSN description, #11592 the `cf_api_token` description. Different blocks | Do not touch those two descriptions |

## Research Insights

**Premise Validation.** #12983 open (decision recorded: bought). #12931 open, owned by soleur-5b, step 6 not started.
#12910 open (AC13 waits on LB), #12986 open (serve step held), #13159 open (web-2 LUKS check red, `probe_stale`).
PR #13169 is this branch's own draft, so the collision hit on #12983 is not a duplicate. #13155 (#13149) and #13154
also name #12931; neither touches these files. ADR corpus: ADR-329 decision 4 prescribes "a reviewed PR that deletes its
validation", which is this PR. ADR-068's 2026-11-08 addendum rejected "keep the default at 0" because live was 1; its
stated rule is "the Terraform default follows live", and live will be 0, so F1 applies that rule rather than the rejected
option.

**Property List.**

- P1: the LB, pool, monitor and health policy are part of the committed configuration.
- P2: a GA dispatch can be graded and applied; nothing outside its allow-set can.
- P3: web-2 receives no weight except through `mode=serve`. Residual: a Doppler `WEB2_LB_WEIGHT` or `WEB_HOSTS` override
  in a full-root laptop plan; `-var` beats it in both dispatch feeders. Key names read 2026-11-29: absent.
- P4: no committed path creates a third billed endpoint.
- P5: no unattended path (routine apply, drift) applies an LB address.
- P6: the soak probe never grades another account's pool or a window that opens before that pool was created.
- P7: the records (ADR, runbooks, C4, ledger) say what is true after merge, and say "not applied yet".
- P8: the merge does not break #12931 step 6.

**Cut List.**

- A replacement validation on the flag (lock-on): buys no listed property. No unattended path applies a destroy (CTO F4).
- A Terraform precondition on host count: P4 is covered by the grader, and it would error the whole drift plan when a
  host is added (CTO F3).
- Folding the policy into `ga-overlay`: `ga-pool-update mode=drain` already applies a policy-only plan (CTO F6).
- Retiring the `lb-staging` root: refusal covers P4. Retirement is a follow-up (CTO F2).
- A #12745 pool-health reader subcommand: the runbook read covers the need; #12745 stays open.
- Pinning `filters.new_health` in the grader (#11905): separate, stays open.
- The stale web-2 wording sweep (#12437): stays open. Only text this PR makes false is edited.

**Learnings applied.** Grade `after` values and use `has()`, not `//`, which turns `false` into the default
(`2026-10-30-gate-allow-sets-bound-which-resources-not-what-they-say.md`). Hand-written plan fixtures can certify a
shape Terraform never emits (`2026-11-20-the-plan-gate-fixture-was-a-shape-the-provider-never-emits-and-a-per-shape-guard-lost-to-five-siblings.md`),
which is exactly this PR's unindexed-address defect, hence the parity row. The enabled LB, not the DNS record, decides
which origin serves (`2026-11-10-a-failover-premise-must-be-checked-against-the-serving-topology.md`). `likec4` exits 0
on a broken source: gate on diagnostics (`best-practices/2026-06-18-likec4-exits-0-on-syntax-error-gate-on-diagnostic-not-just-element-count.md`).

**Measured commands.** `bash tests/scripts/test-cf-lb-overlay-gate.sh` 157 assertions green;
`bash apps/web-platform/infra/lb-weight-gate.test.sh` 685 green (both at `cc9315b41c`). A `terraform test` run with
`plan_options { target = [cloudflare_load_balancer.app] }` on Terraform 1.10.5 takes about 16 s; the untargeted runs of
the same file take 15 to 40 s each. Doppler `prd_terraform` key names (names only) hold no `CF_LOAD_BALANCING_ENABLED`
and no `WEB2_LB_WEIGHT`.

**Cloudflare docs read.** [Endpoint steering](https://developers.cloudflare.com/load-balancing/understand-basics/traffic-steering/origin-level-steering/)
(weight 0 is still monitored), [limitations](https://developers.cloudflare.com/load-balancing/reference/limitations/).
How a weight-0 endpoint counts for billing is not documented there; the pool is treated as 2 endpoints.

## User-Brand Impact

**If this lands broken, the user experiences:** at merge, the ordinary release and deploy of an otherwise unchanged app. At the later dispatch, a broken pool or
monitor makes `app.soleur.ai` answer 5xx for every user, or places a chat turn on web-2, where it self-stops
(#12910).

**If this leaks, the user's data is exposed via:** no new exposure. Traffic already terminates at Cloudflare and dials the
same origin over `strict` TLS. The one new reachability is a request placed on web-2. What its
volume holds is unmeasured (it served in November, #13173; the LUKS check is #13159), so a stale tree is possible, and the
failure is more than a stopped turn. `provisionWorkspace` (the auth callback and `/api/workspace`) and `POST /api/repo/setup`
write a workspace on the host that answers, with no host guard, so web-2 can end up holding a sole-copy tree while
`workspace_status` (and, after setup, `repo_status`) reads `ready` for every host. `POST /api/account/delete` and
`DELETE /api/repo/disconnect` delete on the host that answers and read an absent tree as done, so on web-2 they can report success
while web-1 keeps the tree.

- **Brand-survival threshold:** single-user incident

Controls: web-2 weight 0 in the default, the dispatch `-var` and the grader; B1 fallback to the same pool; the retained
A record; the 90-sample continuity check; the reviewer-gated environment; the
abort lever is a disable of the LB (seconds, A record serves); and the `new-sessions-paused` window of the runbook, which
gates chat, repo setup and repo create, but not the auth callback, `/api/workspace`, `/api/vision`, account deletion, repo disconnect, live
sessions or a fail-open flag read (CTO D8). A message refused in the window is not persisted.

Residuals, stated (CPO):

- **Cold or all-unhealthy pool.** Every fresh create starts with unknown health, and B1 then uses the fallback pool, which
  holds both origins. What Cloudflare does with a weight-0 endpoint there, or when it is the only healthy one, is not
  documented. A request could reach web-2.
- **In-pool retries (CTO D1).** Cloudflare's zero-downtime failover retries one request on 521, 522, 523, 525 or 526 to
  another healthy endpoint of the pool without mentioning weight (unverified), so a web-1 release may send requests to web-2.
  The runbook samples one release before the quiet window is lifted. One release is weak evidence; a sustained web-1 outage
  stays a residual, and that page means disable the LB.
- **False green.** The 90 samples and `/health` do not identify the host; web-2 can answer 200. Step 5 therefore includes
  a completed authenticated chat turn shown to have run on web-1.
- **Live streams.** Continuity samples short GETs. Step 4 holds one stream or WebSocket open across the dispatch.

The abort lever is confirmed available, and the owner reachable, before step 4. "No external users" (#12910) is re-read
just before dispatch; if false, the plan returns to the CPO.

## Implementation Phases

Tests first in each phase (`cq-write-failing-tests-before`).

### Phase 1 — the switch and the drained default (`apps/web-platform/infra/`)

1. `tests/web-hosts-eu-pin.tftest.hcl`: replace `run "reject_load_balancing_enabled"` with one positive run
   `lb_planned_with_web2_drained_by_default`, `command = plan`,
   `plan_options { target = [cloudflare_load_balancer.app, cloudflare_notification_policy.web_lb_health] }`, no variables:
   `length(...) == 1` for the four resources, and
   `jsonencode({ for o in cloudflare_load_balancer_pool.web_1[0].origins : o.name => o.weight }) == jsonencode({ "web-1" = 1, "web-2" = 0 })`
   (a direct map comparison fails on type; `length(origins)` is unknown). The weight-1 case is the
   `web-hosts-generic.test.sh` row. **Do not write the token `web2_lb_weight` in this file, in `tests/`, in `scripts/` or
   in `plugins/`:** C.4-F1's feeder census requires exactly its three known files.
2. `lb-weight-gate.test.sh`: `v2_guard` and C.4-V2 pin `default = 0`. Mutants: m1 flips the real default to 1 and hides
   a `default = 0` in a heredoc; m2 matches `0` and inserts a second line `default = 1`; m3 matches `0[[:space:]]*$`,
   writes `default = 1` and a comment `# default = 0` (changing only m3's match digit leaves it GREEN, measured). All
   three must land and go RED. C.4-F7, F8 and F8m2 labels and comments say "default 0" and keep the reason for the
   explicit `-var`.
3. `web-hosts-generic.test.sh`: the default-weights row becomes `{1,0}`; the third-key default row becomes `{1,0,0}` and
   its `-var` row becomes `=1` giving `{1,1,0}`; the two-host row with an explicit `=1` gives `{1,1}`.
4. `variables.tf`: delete the `cf_load_balancing_enabled` validation, `default = true`, rewrite the description and the
   block comment above it (two flags stay locked: `cf_zone_plan_pro`, `cf_zone_dnssec_enabled`); `web2_lb_weight`
   `default = 0` with its comment and description rewritten; fix the `web_hosts` comment that says "default 1 = live".
   Do not touch the `cf_api_token` or Sentry DSN descriptions (#11592, #13006).
5. `cloudflare-lb.tf`: comments only (header B2, the four `Gated off since #12931` comments, the pool comment, the
   rollback comment "web-2 is weight 1" above the monitor, the `NOTE: this description is deliberately stale` block). No
   attribute value changes: the LB `description` text ("web-2 drained at weight 0 ...") is true again.

### Phase 2 — graders (`tests/scripts/`)

1. `test-cf-lb-overlay-gate.sh` first: move every GA fixture to the indexed address; add
   - parity rows: for each of the four GA resources, derive the expected plan address from `cloudflare-lb.tf` (a
     `count =` line gives `[0]`, none gives the bare form) and assert the lib names exactly that form and no other;
   - one row per GA grader with an UNINDEXED fixture and one with `[1]`: both refuse, asserting the refusal **message**;
   - a census: any bare GA address left in the test file must be on an explicit allow-list, so negative-only fixtures
     cannot pass for the wrong reason (measured: an indexed lib with unindexed fixtures reddens only 30 rows). Each new
     refusal row is paired with its one-field-different passing plan;
   - the `cf_lb_gate_ga` rows of Guard 3 and the `cf_lb_gate_arm_allowed` rows of Guard 2. Raise the floor (157).
2. `lib/cf-lb-overlay-gate.sh`:
   - GA address literals become `...[0]`. **Exception:** the serve wrapper's `contains("cloudflare_load_balancer_pool.web_1")`
     prefilter stays bare; only its equality and normaliser become `[0]`. Narrowing it let a `[0]` no-op plus `[1]` no-op
     plan pass `serve` (rc 0) where the bare prefix says ambiguous (rc 1). It is exempt from the parity row, by name.
     `hcloud_server.web["web-N"]` lookups and staging literals stay;
   - `cf_lb_gate_ga` (CTO F3, R1, R2): bind one pool entry that is `["create"]`, plain `["no-op"]`, or plain `["update"]`
     (update only when `app[0]` is `["create"]` in the same plan), where plain means no `deposed`, `importing` or
     `previous_address`. One shared helper grades the after-state in all three cases: exactly 2 origins, one per
     plan-resolved IP, name-to-IP binding, web-1 1 and web-2 0, `enabled` not false, `monitor` not explicit null; the
     monitor entry (create or no-op) matches the `ga-monitor-https` shape literal including `allow_insecure`; the LB
     create has `session_affinity` `none`. Every id (`monitor`, `default_pool_ids`, `fallback_pool_id`) is in
     `after_unknown` or equals the plan-resolved id; a known id while its target is a create refuses; a value absent
     without `after_unknown` refuses. Delete the checks this makes redundant (`bad_origins`, `w1ip_n`, `w2ip_n`);
   - new `cf_lb_gate_arm_allowed <arm>`: `ga-overlay`, `ga-monitor-fix`, `ga-monitor-https`, `ga-pool-update` pass;
     `staging-record`, `staging-overlay`, `staging-teardown` refuse with a reason (2 endpoints bought; the staging state
     may hold old-zone entries; see #12983); anything else, including empty, refuses;
   - `cf_lb_gate_lb_enabled`: the `false` refusal text and comment block are rewritten: this is now a guard against a
     revert, and "never revert the flag while an LB address is in state; re-land it".

### Phase 3 — workflow wiring (`.github/workflows/cf-lb-overlay.yml`)

1. `test-cf-lb-overlay-gate.sh` `lb_wiring_violations` first (CTO F2, R3): `lb_enabled_gate` has exactly 3 steps; step
   3's `run` is a second byte-pinned literal and its `env` is exactly `{ARM: "${{ inputs.arm }}"}`. Key allowlists replace
   the open checks (measured blind to `defaults.run.shell`, workflow `BASH_ENV` and checkout `with.ref`): workflow top
   level is the current 6 keys; workflow `env` is exactly the current 5 names with `INFRA_DIR` pinned; the job has only
   `if`, `runs-on`, `timeout-minutes`, `steps`; steps have only `{uses}`, `{name, run}`, `{name, run, env}`; checkout is
   SHA-pinned. The `needs`/`if`/7-arm pins stay. Mutation rows as in Guard 2.
2. Add the step `Refuse arms the purchase does not cover` calling `cf_lb_gate_arm_allowed "$ARM"`.
3. Comments: the LB GATE header, "THE SEVEN ARMS" (staging arms refused), the three "default is 1" comments
   (`ga_overlay` plan step, `ga_pool_update` header, pin step) and the `ga_monitor_https` rollback comment "web-2 is weight 1".

### Phase 4 — the soak probe (`scripts/followthroughs/`)

1. New `ga-lb-pool-soak-6027.test.sh`, registered explicitly in `scripts/test-all.sh` beside the other
   `scripts/followthroughs/*.test.sh` entries (that directory is not in `SUITE_GLOBS`), plus any duration or shard row
   the registration lint asks for. It runs a copied tree (the script, its sourced lib and preamble, its own
   `variables.tf`) so a flag revert cannot blanket-refuse, with `PATH` shims: `curl` records every call; `date` returns
   `$FAKE_NOW` for exactly `-u +%s` and execs `/usr/bin/date` otherwise. `FAKE_NOW=1795910400+604801`; compliant
   `SOLEUR_FT_EARLIEST=2026-12-06T00:00:00Z`. Every row sets both tokens, changes one field from the compliant row and
   asserts the message. Rows: wrong account rc 2, zero calls; empty account rc 3 (early gate), zero calls; floor minus
   1 s refuses and floor passes, on `SOLEUR_FT_EARLIEST` and `DEPLOY_TS_EPOCH`; a leading-zero `DEPLOY_TS_EPOCH`
   refuses; compliant rc 3 with a recorded URL containing the new account id; a pool `created_on` after the anchor rc 2,
   absent or unparseable rc 3.
2. `ga-lb-pool-soak-6027.sh`: after the LB gate and before the first network call, NOT YET (2) unless `CF_ACCOUNT_ID`
   equals `66d4f93f7397f196544e9fe84c3557c2`, and NOT YET when the derived deploy anchor is earlier than
   2026-11-29T00:00:00Z, and the anchor is refused unless it matches `^(0|[1-9][0-9]{0,9})$`, so a leading zero cannot fall through. After the pool read, project
   `created_on` with the id: later than the anchor is NOT YET (2), absent or unparseable is TRANSIENT (3) (CTO R4; the
   field on the new account is unverified). Header and RETIREMENT comments updated. Keep the early gates' order (under
   `env -i` it still exits TRANSIENT first: `argv-bearer-sweep/01-controls-*` pins that).
3. `scheduled-followthrough-sweeper.yml`: the comment above `CF_API_TOKEN` only; it must not invite copying the widened
   token. The rotated secret is an account token with `Load Balancing: Monitors and Pools: Read` only.

### Phase 5 — records

1. ADRs (`soleur:architecture`, amend; see the ADR section below).
2. Runbooks: `cf-lb-a-record-gaplessness-verify.md` (Expense, Verdict condition 1, "Still unverified" subscription line,
   Part 2 machinery note that staging arms are refused, the drain bullet, the "After the serve" section rewritten as
   "default 0 = drained; serve ends with a PR that sets the default to 1", and a new dated section "Fresh create on the
   Soleur account" holding the post-merge sequence below); `cloudflare-account-migration.md` (the "off-by-default flags"
   paragraph only); `cloudflare-old-login-token-remint.md` section 10; `fresh-host-bootstrap-recovery.md` step 3;
   `web-host-replace.md` (web-2 weight, and no pool exists until applied); `inngest-server.md` (mixed-build residual
   line); the 2026-11-18 post-mortem's #12983 row. Left for #12437 or historical: ADR-033, `origin-tls-strict-flip.md`.
3. `model.c4`: the `cloudflare` description, the `inngest -> api` edge and the `betterstack -> hetzner` edge say
   "enabled in the configuration since #12983; it serves once the `ga-overlay` dispatch has run, the proxied A record
   before that". That wording is true in both states, and all records use it. Then
   `bash scripts/regenerate-c4-model.sh` and commit `model.likec4.json`.
4. `knowledge-base/operations/expenses.md`: the `Cloudflare Load Balancing` row becomes `active`, renewal `2026-12-18`,
   5.00, with: bought 2026-11-29 (subscription read back in the dashboard; account `66d4f93f`), 2 endpoints, 60-second
   checks, 1 region, steering disabled, 500k DNS queries included then $0.50 per 500k with no cap; whether the first 19-day period
   was prorated or taxed is unknown; nothing is applied at merge; the charged
   amount is not read from an invoice. Add
   `<!-- estimate verify_by=2026-12-31 owner=cfo source="Cloudflare invoice for the Soleur account, Load Balancing line" -->`
   and delete the two stale claims (provisioning via the routine apply; billing begins at provision). The `soleur.ai`
   row's "Load Balancing ... not purchased" clause is corrected. Frontmatter `last_updated`.
   `cost-model.md`: no refresh unless the product-COGS subtotal moves more than 10% or a break-even boundary is crossed;
   the work phase computes both and records the numbers in the PR body.

## Post-merge (not part of this run; each act needs its own typed go)

Recorded here so the runbook section can carry it. Nothing below is executed by this pipeline.

Where this list and the runbook section differ, the runbook wins: it adds the #13173 legal hold, the four readback checks, the
quiet window, the release check and the re-dispatch rule.

1. Agent, read-only: hold lifted and both run ids cited; the main-branch `cf-lb-overlay.yml` and `variables.tf` carry the
   merged form.
2. `Operator-authorizes:` widen `CF_API_TOKEN` (new account) with Zone `Load Balancers: Edit` and Account
   `Load Balancing: Monitors and Pools: Edit`, appended, per `cf-token-scope` `references/widen-playbook.md`. Baseline
   first (`--profile default-token`). Two checks, both required before any dispatch (CTO R6): `--profile default-token
   --expect-lb-scopes` exits 0 (attests Read), and the saved token's permission rows, read back inside the widen, both
   show `Edit` on the token id that `tokens/verify` reports for the Doppler value. No write probe. If the readback is not
   available, do not dispatch. The default token is kept over an aliased one (CTO R5); ADR-329 records the exception to
   ADR-130 and the account-level escalation. The scope ledger and ADR-130 note follow the actual widen.
3. Agent, read-only: list monitors, pools and load balancers on the new account and zone. Any existing one is a stop
   on the first run; before a re-dispatch the runbook's rule applies (objects held in state are expected; a tainted or orphaned
   one is a stop and a CTO ruling). Both hosts logged `origin-tls: listening` since their last start (web-2 was replaced 2026-11-29). #13159 is not a
   condition for the drained create; it is one for serving.
4. `Operator-authorizes:`
   `gh workflow run cf-lb-overlay.yml --ref main -f arm=ga-overlay -f confirm=APPLY-GA-LB-OVERLAY -f reason='#12983 create the drained GA LB'`,
   then directly after it goes green
   `gh workflow run cf-lb-overlay.yml --ref main -f arm=ga-pool-update -f mode=drain -f confirm=UPDATE-GA-LB-POOL -f reason='#12983 create the LB health policy'`.
   The LB is not done until the policy exists. `ga-overlay` red **after** its apply step: do not re-dispatch it (it
   refuses on zero creates); either disable the LB (owner's lever) or dispatch drain to create the policy. A drain
   dispatch re-enables a dashboard-disabled LB. Red **before** the LB create landed: re-dispatch `ga-overlay`.
5. Agent: `https://app.soleur.ai/health` 200; the pool reads `{web-1:1, web-2:0}` with 2 origin records, both healthy; a
   completed authenticated chat turn shown on web-1; the next drift run shows no LB address. web-1 or both unhealthy:
   disable the LB, or land a PR changing only `monitor.web` to http/:80 and dispatch `ga-monitor-fix`. web-2 only: keep
   the LB, hold serving, repair or replace web-2, then drain to refresh its IP. Never revert this PR while an LB address
   is in state: every arm, drain included, stops at `lb_enabled_gate`.
6. `Operator-authorizes:` the P5-GH-SECRET rotation (#12983 comment of 2026-11-27). The comment asked for it before
   re-enable; the Phase 4 pin makes the merge safe without it ("satisfied by guard"), and it must land before the soak
   can grade. Then re-anchor #11942 with `earliest=<policy apply + 7d>`.
7. Close #12983. Serving web-2 stays with #12986, #13159 and #12910 AC13, unchanged by this plan. Serving ends with a PR
   setting `web2_lb_weight` default to 1.

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/variables.tf` (two defaults, one validation removed), `cloudflare-lb.tf` (comments). No new
resource type, provider or variable. Four existing resources go from `count = 0` to `count = 1` in configuration.

### Apply path

Dispatch-only: `cf-lb-overlay.yml` `ga-overlay` then `ga-pool-update mode=drain`, both on the
reviewer-gated `web-platform-infra-apply` environment. Expected downtime none (overlay add, A record retained). Blast
radius: ingress for `app.soleur.ai`. Never the routine apply, never a laptop apply.

### Distinctness / drift safeguards

After merge and before step 4 the full-root drift plan shows exactly 4 LB creates (issue #10835); after step 4 it shows
none. With default 0 there is no standing `0 -> 1` pool drift. After a future serve, drift proposes `1 -> 0` until the
default PR lands: it fails safe (drains).

### Vendor-tier reality check

Basic Load Balancing: 2 endpoints, 60 s minimum check interval as bought, 1 region. The committed monitor and pool fit.
A third web host in `var.web_hosts` would add a third origin; `cf_lb_gate_ga` and the existing `ga-pool-update` pins
refuse it, and a purchase change is a money decision.

## Observability

```yaml
liveness_signal:
  what: "full-root drift plan (LB addresses present or absent) and, once applied, Cloudflare web_lb_health mail plus the Better Stack app / app_health monitors"
  cadence: "drift 06:00 and 18:00 UTC; monitors continuous"
  alert_target: "drift issue #10835; ops@jikigai.com; Better Stack on-call"
  configured_in: ".github/workflows/scheduled-terraform-drift.yml, apps/web-platform/infra/cloudflare-lb.tf, apps/web-platform/infra/uptime-alerts.tf"
error_reporting:
  destination: "GitHub Actions ::error:: lines of cf-lb-overlay.yml; sweeper comments on #11942"
  fail_loud: "every gate returns 1 with a named ::error:: and NOTHING planned or applied"
failure_modes:
  - mode: "a grader still matches an unindexed address"
    detection: "tests/scripts/cf-lb-overlay-gate parity rows in CI"
    alert_route: "red required check on the PR"
  - mode: "a staging arm is dispatched (third endpoint)"
    detection: "lb_enabled_gate job fails at cf_lb_gate_arm_allowed"
    alert_route: "red workflow run"
  - mode: "token lacks an LB scope at dispatch"
    detection: "cf-token-scope --expect-lb-scopes exit 3 before dispatch; provider 10000 error in the apply step otherwise"
    alert_route: "red workflow run; re-dispatch is gradeable (partial-apply rows)"
  - mode: "soak grades the old account"
    detection: "NOT YET (2) naming the account mismatch"
    alert_route: "sweeper comment on #11942"
logs:
  where: "GitHub Actions run logs and step summaries"
  retention: "90 days"
discoverability_test:
  command: "curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://app.soleur.ai/health"
  expected_output: "200"
```

## Encryption Posture

```yaml
at_rest: []   # no persistent store is introduced
in_transit:
  - connection: "Cloudflare edge / LB health monitor -> web-1 and web-2 origin :443"
    tls: "https, Host app.soleur.ai, Cloudflare Origin CA certificate (ADR-321); edge rule strict for app.soleur.ai"
    cert_verification: "on (allow_insecure = false; unchanged)"
    does_not_defend: "does not stop a party holding the origin IP and a Cloudflare egress address from reaching :443 (Authenticated Origin Pulls is #12743)"
    disclosed_as: "unchanged: Cloudflare is an existing sub-processor and already the zone owner"
```

## Guard Contract

### Guard 1 — GA grader addresses equal the plan's real addresses

**Property.** Every GA grader matches exactly the resource addresses Terraform emits for `cloudflare-lb.tf`, and nothing else.

**Assembly.** The address literals in `cf_lb_gate_ga`, `cf_lb_gate_ga_monitor_update`, `cf_lb_gate_ga_monitor_https`,
`_cf_lb_gate_ga_pool_update_graded` and the wrapper `cf_lb_gate_ga_pool_update` (prefilter, equality and the jq
normaliser); the chokepoint is the lib file. The outside anchor is the `count =` line of each resource in
`cloudflare-lb.tf`, read by the parity row, not a copy in the test.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | one grader literal back to the unindexed form | RED (parity row and that grader's indexed pass row) |
| 2 | remove `count` from one resource in a sandbox copy of `cloudflare-lb.tf` | RED (parity row) |
| 3 | parity extractor finds zero resources | RED (floor of exactly 4) |
| 4 | a plan with `pool.web_1[0]` compliant plus a `pool.web_1[1]` create, and a separate one where `[1]` is a no-op | RED (second member refused; the no-op one says ambiguous in serve) |
| 5 | wrapper prefilter narrowed to `[0]` | RED (no-op `[1]` serve row) |
| 6 | harness: an indexed fixture, positive or negative-only, reverted to unindexed | RED (bare-address census) |

Must-PASS input that is not the canonical: origins listed web-2 first.

### Guard 2 — only GA arms run

**Property.** A dispatch with a staging arm, or any arm not on the allow-list, stops before any credential, environment or Terraform call.

**Assembly.** The `lb_enabled_gate` job (every arm job `needs` it), its third step, and `cf_lb_gate_arm_allowed`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | L8: third step deleted | RED (step count) |
| 2 | L9: `\|\| true` appended to the call | RED (byte literal) |
| 3 | L10: `env: ARM` set to a constant `ga-overlay` | RED (env map pin) |
| 4 | `if: false`, `shell:` or `working-directory:` on step 3 | RED (step key allowlist) |
| 5a | `defaults.run.shell: 'true {0}'` at workflow level, and at job level | RED (key allowlists) |
| 5b | workflow `env: BASH_ENV` | RED (env names) |
| 5c | checkout `with: ref:` | RED (step key allowlist) |
| 6 | function returns 0 for `staging-teardown` | RED (unit row) |
| 7 | function returns 0 for an empty or unknown arm | RED (unit row) |
| 8 | harness: the arm list in the unit rows is not the workflow's 7 options | RED (derived from the workflow's `options`) |

Must-PASS: each of the four GA arms, including `ga-monitor-fix`.

### Guard 3 — a GA create is the drained two-endpoint shape

**Property.** `ga-overlay` applies only when the plan leaves behind the reviewed shape: one origin per web host IP with web-1 at 1 and web-2 at 0, the reviewed monitor, no session affinity, and an LB wired to that pool only.

**Assembly.** `cf_lb_gate_ga` over the single `cloudflare_load_balancer_pool.web_1[0]` entry, whether `create`, a plain `no-op`, or a plain `update` beside an LB create, through one shared after-state helper; the Terraform default and the `ga_overlay` `-var` are the other two places, pinned by C.4-V2, C.4-F8 and the tftest rows.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | a third origin at a pinned IP | RED |
| 2 | web-2 at weight 1 on create | RED |
| 3 | web-2 at weight 1 in a no-op pool beside an LB create | RED |
| 4 | no pool entry at all | RED |
| 5 | names swapped across the two IPs | RED |
| 6 | no-op or update pool carrying `importing`, `deposed` or `previous_address` | RED |
| 6a | drained pool update without an LB create | RED |
| 6b | hot pool update beside an LB create | RED |
| 6c | LB `session_affinity` cookie; pool `enabled` false; monitor `allow_insecure` true | RED (one row each) |
| 6d | foreign `default_pool_ids` or `fallback_pool_id`; a known id while the pool is a create; an id absent without `after_unknown`. Note: the provider (4.52.7) emits the whole `default_pool_ids` list as unknown when one element is, so the plan cannot show a foreign literal beside the pool id; the configuration references and the exact HCL pin cover it (CTO D2) | RED (one row each) |
| 7 | `web2_lb_weight` default back to 1 | RED (C.4-V2 and the tftest default row) |

Must-PASS: LB-only create beside a drained no-op pool (the partial-apply re-dispatch); LB create beside a drained pool update after a web-2 IP change, including a `1 -> 0` update.

### Guard 4 — the soak cannot grade the wrong account or window

**Property.** The soak makes no network call unless its account id is the Soleur account and its window starts at or after 2026-11-29T00:00:00Z, and grades no window that opens before the pool's `created_on`.

**Assembly.** The two checks in `ga-lb-pool-soak-6027.sh` between the LB gate and the first `curl`; both anchor channels (`SOLEUR_FT_EARLIEST`, `DEPLOY_TS_EPOCH`) flow through the one derived `DEPLOY_TS_EPOCH`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | account check deleted | RED (message and recorded call, under the fixed clock) |
| 2 | account check moved below the first `curl` | RED (order: call recorded) |
| 3 | anchor floor skipped for the override channel | RED |
| 4 | both guards refuse everything | RED (compliant row must reach the network) |
| 5 | harness: the stub `curl` never recorded | RED (the compliant row asserts a URL holding the new account id) |
| 6 | `created_on` comparison deleted, or absent treated as old | RED |
| 7 | harness: the `date` shim removed or bypassed | RED (the row asserts the shim recorded its call; not dependent on today's date) |
| 8 | the no-leading-zero regex `^(0\|[1-9][0-9]{0,9})$` loosened to plain digits | RED (leading-zero row) |

## Architecture Decision (ADR/C4)

### ADR

Amendments only, no new ADR (CTO F8):

- **ADR-329** addendum 2026-11-29 (#12983): decision 4's Load Balancing flag is on by default; its validation is deleted
  by the procedure decision 4 states; two flags stay locked; the P5-GH-SECRET precondition is satisfied by the soak's
  account pin, rotation follows on its own go; the default token is widened rather than aliased, an exception to ADR-130, with the
  account-level escalation stated (CTO R5).
- **ADR-068** addendum 2026-11-29: LB back in configuration, fresh create drained; `web2_lb_weight` default 0 under the
  "default follows live" rule, and why that is not the rejected 2026-11-08 option; the exact-2 endpoint pin; staging arms
  refused; a serve ends with a PR setting the default to 1.
- **ADR-321** addendum line under 2026-11-19: the monitor wording applies again once `ga-overlay` runs; names the two
  historical "default 1" statements (its F3 and canary notes) as superseded, bodies unchanged.
- **ADR-100** dated one-line amendment at the mixed-build residual: the default is 0 and no pool exists until applied.
- **ADR-143** one-line note under its 2026-11-10 addendum: the serve/drain default is 0 again.

ADR status changes: none.

### C4 views

Read all three files. External humans: none added (the owner receives the alert mail, already modeled). External
systems: Cloudflare (`cloudflare`), Better Stack, Hetzner, all modeled. Data stores: none. Access relationships: none
change. Edits are descriptions on one element and two edges (Phase 5.3), plus the regenerated JSON; run
`c4-code-syntax.test.ts`, `c4-render.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The records use wording that is true before and after the dispatch (Phase 5.3). The step-5 verification PR-or-comment on
#12983 is where "applied" is recorded.

## Domain Review

**Domains relevant:** Engineering, Operations, Finance, Product (sign-off only, no UI surface)

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled F1 to F8 and named three missed risks (partial-apply wedge, edge-only verification,
P5-GH-SECRET order). All are folded in; rulings are in `decision-challenges.md`.

### Operations / Finance

**Status:** reviewed inline
**Assessment:** $5.00/month, already bought and owner-approved; row flips to `active` with a dated invoice check because
the charged amount is unconfirmed. Overage is $0.50 per 500k DNS queries. No new vendor or sub-processor. No invented
figures are not allowed: cost-model changes only if its stated thresholds are crossed.

### Product/UX Gate

Not applicable: no file in the lists matches a UI surface. **CPO sign-off (2026-11-29):** given for the PR only, with
conditions; folded into User-Brand Impact, steps 4 and 5. Not sign-off for the dispatches or for serving web-2.

**GDPR.** No regulated-data surface in the diff; trigger (b) (single-user threshold) assessed inline: same controller,
same sub-processor, same origin, no new personal data. No finding.

## Files to Edit

- `apps/web-platform/infra/variables.tf`
- `apps/web-platform/infra/cloudflare-lb.tf`
- `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`
- `apps/web-platform/infra/lb-weight-gate.test.sh`
- `apps/web-platform/infra/web-hosts-generic.test.sh`
- `.github/workflows/cf-lb-overlay.yml`
- `.github/workflows/scheduled-followthrough-sweeper.yml`
- `tests/scripts/lib/cf-lb-overlay-gate.sh`
- `tests/scripts/test-cf-lb-overlay-gate.sh`
- `scripts/followthroughs/ga-lb-pool-soak-6027.sh`
- `scripts/test-all.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`
- `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`
- `knowledge-base/engineering/architecture/decisions/ADR-321-origin-tls-terminates-in-the-app-container-with-a-cloudflare-origin-ca-certificate.md`
- `knowledge-base/engineering/architecture/decisions/ADR-143-active-active-web-ingress-drain-gated-host-lifecycle.md`
- `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`
- `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`
- `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
- `knowledge-base/engineering/operations/runbooks/fresh-host-bootstrap-recovery.md`
- `knowledge-base/engineering/operations/runbooks/web-host-replace.md`
- `knowledge-base/engineering/operations/runbooks/inngest-server.md`
- `knowledge-base/engineering/architecture/decisions/ADR-100-inngest-dedicated-single-host-singleton-control-plane.md`
- `knowledge-base/engineering/operations/post-mortems/soleur-ai-cloudflare-account-move-outage-2026-11-18-postmortem.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated)
- `knowledge-base/operations/expenses.md`

## Files to Create

- `scripts/followthroughs/ga-lb-pool-soak-6027.test.sh`

## Open Code-Review Overlap

None. (200 open `code-review` issues searched for each code path above. Related but not code-review: #11905, #12437,
#12745 acknowledged, not folded in; reasons in the Cut List.)

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "deletes the cf_load_balancing_enabled validation in apps/web-platform/infra/variables.tf and sets the flag true" [brief] | Phase 1 | mapped |
| 2 | "reconciles the gates, tests, ADR and runbook text that pin it off (cf-lb-overlay.yml lb_enabled_gate, tests/scripts/lib/cf-lb-overlay-gate.sh, ga-lb-pool-soak follow-through)" [brief] | Phases 2, 3, 4, 5 | mapped |
| 3 | "confirms the routine apply still excludes the LB trio" [brief] | Reconciliation row, AC7 | mapped |
| 4 | "keeps web-2 drained at weight 0 on the fresh create (ga-overlay passes web2_lb_weight=0)" [brief] | Phases 1, 2 (Guard 3) | mapped |
| 5 | "keeps the purchase at 2 endpoints (lb-staging must not add a third)" [brief] | Phases 2, 3 (Guards 2, 3) | mapped |
| 6 | "updates the Cloudflare Load Balancing row in knowledge-base/operations/expenses.md" [brief] | Phase 5.4 | mapped |
| 7 | "HOLD THE MERGE" [brief] | Merge hold, AC10 | mapped |
| 8 | "No production dispatch, GitHub secret rotation (P5-GH-SECRET on #12983) or weight change in this run" [brief] | Post-merge section, AC11 | mapped |
| 9 | "LB is applied and verified (`/health` through the LB hostname)" [issue #12983] | Post-merge steps 4, 5 | descoped — justification: needs the owner's typed go; the issue stays open |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Flag, validation, tftest | asks 1 | asked |
| `[0]` addresses and parity row | asks 2 | asked |
| `web2_lb_weight` default 0 and its test pins | "keeps web-2 drained at weight 0 on the fresh create" | asked |
| `cf_lb_gate_arm_allowed`, third gate step | asks 5 | asked |
| Exact-2 origins pin | asks 5 | asked |
| No-op pool grading in `cf_lb_gate_ga` | — | inferred — justification: without it a half-applied overlay cannot be re-dispatched, and the missing token scope makes that likely (CTO missed risk 1) |
| Soak account pin, anchor floor, test file, test-all registration | "ga-lb-pool-soak follow-through" | asked |
| R1, R2 create-grader content pins, R3 gate-job key allowlists | — | inferred — justification: first create on live ingress through a function this PR rewrites, and a second step in a gate job measured bypassable (CTO R1 to R3) |
| ADR-100, ADR-143, web-host-replace, inngest-server, fresh-host-bootstrap, remint section 10, post-mortem row, C4 | — | inferred — justification: each states a fact this PR makes false (enforcement contract: ADR/C4 gate) |
| Sweeper comment | asks 2 | asked |
| `[skip-web-platform-apply]`, draft-only mechanics | asks 7 | asked |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `tests`, `scripts`, `knowledge-base`
- Planned files: 27 | Estimated changed lines: about 700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the only seam is the soak pin (Phase 4) as a separate PR. Not taken: the brief says "one
  reviewed PR", and the pin must not land after the flag.

## Acceptance Criteria

### Pre-merge (PR)

1. `variables.tf`: `cf_load_balancing_enabled` has `default = true` and no `validation`; `cf_zone_plan_pro` and
   `cf_zone_dnssec_enabled` keep theirs. `bash -c 'source tests/scripts/lib/cf-lb-overlay-gate.sh; cf_lb_gate_lb_enabled apps/web-platform/infra/variables.tf'` exits 0.
2. `web2_lb_weight` default is 0; `lb-weight-gate.test.sh` and `web-hosts-generic.test.sh` are green and each V2 mutant still lands and reddens.
3. `mise x terraform@1.10.5 -- terraform test` in `apps/web-platform/infra` is green (`PATH` terraform is 1.17.2), with the new LB run and no `reject_load_balancing_enabled`.
4. `test-cf-lb-overlay-gate.sh` is green with a raised floor; its parity rows and bare-address census replace a grep (a bracket-expression grep was measured vacuous); every mutation row of Guards 1 to 3 is red when applied.
5. Each staging arm is refused by `lb_enabled_gate`, proven by unit rows and by the wiring literals; the seven `options` are unchanged.
6. `ga-lb-pool-soak-6027.test.sh` is green on the fixed clock, registered in `scripts/test-all.sh`, proves zero `curl` calls and the right message on each refusal.
7. `git grep -nE 'cloudflare_load_balancer|web_lb_health' .github/workflows` hits only `cf-lb-overlay.yml`; `terraform-target-parity.test.ts` is green and its `OPERATOR_APPLIED_EXCLUSIONS` still lists the four addresses.
8. `git diff origin/main -- apps/web-platform/infra/cloudflare-lb.tf` changes comment lines only.
9. `bash scripts/regenerate-c4-model.sh` leaves no diff after the commit; the C4 tests and `c4-count-parity.test.sh` are green; `bash scripts/expenses-verify-by-check.sh` does not name the Load Balancing row.
10. PR #13169 is a draft with no auto-merge (`gh pr view 13169 --json isDraft,autoMergeRequest`), body first line is the HOLD line, body says `Ref #12983`, `Ref #12931`, and no closing keyword; one branch commit's body carries `[skip-web-platform-apply]` alone on its line (read from the commits, Merge hold mechanic 3; the PR body does not reach main), and the PR has the `parked` label.
11. The R7 registry and concurrency checks (Merge hold, mechanic 5) are recorded on PR #13169 before it leaves draft. No workflow dispatch, secret, Doppler or Cloudflare write was made by the run.
12. The text says the LB state on the new account is unverified and the charged amount unconfirmed wherever either is mentioned.

### Post-merge (each on its own typed go)

13. Post-merge steps 1 to 7 above, results posted on #12983. #12983 closes by hand, only after step 5 passes and the P5-GH-SECRET rotation of step 6 has landed.

## Test Scenarios

- Partial apply: monitor and pool created, LB create refused by the API. Re-dispatch `ga-overlay`: plan is one LB create plus a no-op pool at `{1,0}`: graded pass.
- Full-root plan on a laptop with no `-var`: creates the pool with web-2 at 0.
- A sweeper run between merge and rotation: NOT YET naming the account mismatch, tracker stays open, no red.
- Dispatch `staging-teardown`: gate job red, no environment approval requested.
- `ga-pool-update mode=drain` right after `ga-overlay`: plan is a policy create only; remnant path passes.
- `ga-pool-update mode=serve` is still refused by the soak and LUKS gates (unchanged).

## Risks

| Risk | Mitigation |
|---|---|
| A merge before the step-6 drift run breaks #12931's 8/1/6 check | Merge hold (A)/(B), draft PR, HOLD line |
| `main` moves under the branch (#12931 PRs edit the same runbook) | Edit one paragraph of `cloudflare-account-migration.md`; re-merge main before the hold lifts |
| Token widened with only one of two scopes | `--expect-lb-scopes` hard stop; partial apply is gradeable |
| Health monitor does not trust the Origin CA certificate (unverified) | Step 5 requires both origins healthy. What B1 serves while nothing is healthy is unproven for a weight-0 origin (User-Brand Impact); the A record serves only once the LB is disabled |
| Drift issue #10835 shows 4 creates between merge and dispatch | Stated in the runbook section; dispatch soon after merge |
| `sed` sweep of addresses also rewrites staging or `hcloud_server.web[...]` literals | Parity rows and the staging rows fail |

Sharp edge: a plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
