---
title: "ADR-218: Native Better Stack Logs alerts are Terraform-managed via the logtail provider, for stateless per-bucket signals"
status: Accepted
date: 2026-09-13
supersedes: []
amends:
  - ADR-096
tags: [better-stack, logs, alerting, terraform, observability, paging]
---

# ADR-218: Native Better Stack Logs alerts are Terraform-managed via the logtail provider, for stateless per-bucket signals

## Status

Accepted — 2026-09-13. Implements #8097 (a follow-up filed from #8073, parent #7898 §2). The issue
stays open until `scripts/followthroughs/send-failed-alert-probe-8097.sh` returns `verdict=pass`
after the merge-triggered apply; the PR body carries `Ref #8097`, not `Closes`.

## Context

#8073 made the four web-1 monitor units (`disk-monitor`, `resource-monitor`,
`container-restart-monitor`, `cron-egress-alarm`) emit a PRIORITY-2 journald row —
`SOLEUR_<UNIT>_SEND_FAILED …` or `SOLEUR_<UNIT>_REFUSED …`, via each unit's `emit_refusal()` →
`logger -p user.crit` — whenever their own Resend email or Sentry event could not be delivered.
Vector Source 2 (`[sources.system_journald]`, PRIORITY 0–2) ships those rows to Better Stack Logs
source 2457081. They were queryable and nothing paged on them: a broken send path left the on-call
unpaged while the customer met the underlying disk / memory / container-restart / cron-egress
outage first.

Three facts shaped the mechanism:

1. **The detector must not live on the vendor being detected.** The failure class *is* the
   Sentry/Resend send path. ADR-096's default for log-content alarms — a GitHub-Actions cron poller
   surfacing an `action-required` issue with a Sentry self-liveness heartbeat — cannot page, and
   reports its own health through Sentry. Better Stack is the exit that survives a Sentry-side
   outage (`model.c4` `betterstack -> founder`).
2. **ADR-096 already carved this class out.** Its §Consequences pattern paragraph rejects the
   native Telemetry SQL-alert route for *stateful, newest-scoped* signals and names the exception:
   "a pure stateless per-bucket count with an email-acceptable surface." `count(rows matching) > 0`
   per bucket is exactly that.
3. **The provider premise was stale.** ADR-096 and `runbooks/betterstack-log-query.md` recorded
   that "the `better-uptime` TF provider has no log-alert resource." True for
   `BetterStackHQ/better-uptime` (still true at 0.22.0). But Better Stack ships a **second**
   provider, `BetterStackHQ/logtail` (v11.2.0 on 2026-09-04), whose `logtail_exploration` +
   `logtail_exploration_alert` resources are the native per-bucket alert as a first-class
   Terraform object — verified against the provider repository's `docs/resources/` and its
   `internal/provider/*.go`, not against ADR prose (`hr-verify-repo-capability-claim-before-assert`).

Two more premises were measured false at plan time and are recorded so they are not re-derived:
"the existing on-call policy" does not exist live (`GET /api/v2/policies` is empty; every
`betteruptime_policy` is `count = var.betterstack_paid_tier ? 1 : 0`, default false; every live
monitor has `policy_id: null, email: true`); and the warehouse held **zero** PRIORITY 0–2 rows
from `host = soleur-web-platform` in 14 days, which is consistent with both "nothing critical
happened" and "web-1's live Vector lacks Source 2". The second reading was refuted without SSH via
the deploy-status webhook (live `vector.toml` sha == the rendered committed config, and web-1 ships
Source-3 rows that postdate the file's mtime, so the running config carries Source 2 by
transitivity); the first reading stands unrefuted. The last unmeasured link — journald records
`logger -p user.crit` as `PRIORITY=2` on web-1 and Source 2 ships it — is what the synthetic probe
below proves.

## Decision

1. **A native Better Stack Logs alert, managed as Terraform, is the mechanism for a pure
   per-bucket count with an email-acceptable surface.** The ADR-096 poller pattern stays the
   default for stateful / newest-scoped signals and for signals whose surface must be a
   digest-visible GitHub issue. Both are legitimate; the signal class picks.
2. **The `BetterStackHQ/logtail` provider is added to the web-platform root** (`main.tf`,
   `~> 11.2`; v11.0.0 replaced chart-level variables with per-alert `variable_value`, so nothing
   below it is usable) and **shares `var.betterstack_api_token`** with `betteruptime` — one global
   token serves both the Uptime and Telemetry APIs (read authority on `/api/v2/alerts`,
   `/api/v2/explorations` and `/v1/sources` was GET-probed 200 with that credential; write
   authority is documented and proven at first apply). No new variable.
3. **The first alert, `soleur-monitor-send-failed-prd`** (`apps/web-platform/infra/betterstack-logs-alerts.tf`):
   - Predicate: `PRIORITY = '2'` AND `startsWith(message, 'SOLEUR_')` AND
     `multiSearchAny(message, ['_SEND_FAILED', '_REFUSED'])` — literal needles, no `LIKE`, so the
     deliberate `SOLEUR_*_SEND_SKIPPED` class ("never pages on configuration") is excluded by
     construction. `PRIORITY = '2'` is load-bearing: it is what keeps the non-crit `_REFUSED`
     markers elsewhere in the fleet (`inngest-cutover-flip.sh` at `user.notice`,
     `resend-inbound-bootstrap.sh` with no `logger` at all) out of the rule without pinning unit
     tags. The exploration's source is a **literal** `2457081` (see Consequences on
     `logtail_source`).
   - Paging semantics: `higher_than 0`, `check_period 60`, `query_period 300` (≥ the timers'
     5-minute cadence, so a persisting failure holds one incident instead of flapping),
     `recovery_period 600`, `on_missing_data = treat_as_zero` — a count query with no rows returns
     no bucket, and that must read as healthy (0), never as "unknown", or an open incident could
     never observe recovery. `paused = false` is written as intent.
   - **Routing contract:** the same surface every sibling monitor and heartbeat uses — team email
     on the free tier (`escalation_target { team_name = "Your team" }`), escalating to
     `betteruptime_policy.uptime` when `var.betterstack_paid_tier` is true — the same ternary
     shape as `uptime-alerts.tf`'s `policy_id`. Provider v11.2.0's `escalation_target` fields are
     plain `Optional` with no `ExactlyOneOf`; nulls are skipped on write and not mirrored on read.
     `incident_cause` carries a full GitHub URL to the runbook (the one field most likely rendered
     in the email; a repo path is not clickable).
   - Omitted on purpose: `aggregation_interval`, `series_names*`, `source_variable` (all
     `Optional+Computed`; `aggregation_interval` is the one the API snaps to a bucket size, a
     perpetual diff).
4. **Verification traverses the real apply path, and closure is the readback's verdict.**
   `terraform_data.send_failed_alert_probe` (`server.tf`, same SSH connection block as
   `disk_monitor_install`) runs one `logger -p user.crit -t disk-monitor
   'SOLEUR_DISK_MONITOR_SEND_FAILED … synthetic=1 probe_rev=<rev>'` on web-1 through
   `apply-web-platform-infra.yml`'s SSH-provisioned step — the channel that delivers the monitor
   scripts themselves. The row reuses the real marker so it inherits the real routing (that *is*
   the test); the `synthetic=1 probe_rev=` suffix keeps it decodable. Its **only trigger is
   `local.monitor_send_failed_probe_rev`**, a digits-only literal (`lifecycle.precondition`): the
   SSH apply runs on every push to `main` that touches this root (`on.push.paths`), so a per-run
   nonce would page ops on every infra merge, and a predicate hash would page on a cosmetic heredoc
   re-flow. *Changed the SQL? Bump the rev.* A bump performs zero Better Stack API writes. The one
   re-fire without a bump: a failed provisioner taints the resource and the next apply re-runs it
   at the same rev. The exploration hands the API a **single-line** `sql_query`
   (`replace(trimspace(local…), "/\\s+/", " ")`) because the provider mirrors the string back with
   no diff suppression; whether the API normalises whitespace was NOT measured (AC9 stays a
   post-merge reading of the drift plan), so the flat form is the conservative choice.
   `scripts/followthroughs/send-failed-alert-probe-8097.sh` (daily via
   `scheduled-followthrough-sweeper.yml`) then reads back, in order — alert present and
   unpaused → **web-1-scoped** positive control over the same 14-day hot ∪ archive window
   (source 2457081 is shared with the inngest host; an unscoped control reads LIVE while web-1's
   Vector is dead, ADR-197) → the row keyed on `synthetic=1 probe_rev=<rev>` → an incident
   matched on `name` or `cause` anchored on the row's own `dt` − 600 s — on the sweeper's
   0 / 3 / 5 exit contract (never 1: to the sweeper 1 reopens a human-closed issue).
5. **Alert self-health is one arm in an existing poller, not a new step.**
   `reconcile-live-heartbeats.ts` (twice daily from `scheduled-terraform-drift.yml`) gains a
   `logs_alert` arm: for every declared `logtail_exploration_alert` (discovered from the `.tf`,
   never listed), `GET telemetry.betterstack.com/api/v2/alerts` through the same injected fetch
   with a **second exact host pin** (never a suffix match), and a paused or absent alert prints
   `SOLEUR_HEARTBEAT_RECONCILE_MISMATCH … live=logs_alert reason=logs-alert-paused|logs-alert-absent`
   followed by the routing tokens `resource=` and `route=` (#7884, ADR-117 amendment of
   2026-09-15) and, last, `detail="<paused_reason>"`, with rc = 2, carried by the existing deduped
   `heartbeat-reconcile-mismatch` issue. The untargeted drift plan is deliberately **not** the
   detector: the per-merge targeted apply re-arms `paused = false` silently, so a vendor pause
   shows in the plan only between infra merges.
6. **Deliberate exclusion: `SOLEUR_<UNIT>_HALT`.** All four units also emit a PRIORITY-2
   `SOLEUR_<UNIT>_HALT reason=xtrace-credential-bound issue=7797` from their top-of-file guard. A
   halted monitor leaves its condition unwatched — the same customer-meets-the-outage-first
   consequence #8097 names — but the issue's stated scope is `_SEND_FAILED` / `_REFUSED`, and the
   plan kept it. Recorded as User-Challenge UC-1 in
   `knowledge-base/project/specs/feat-one-shot-8097-betterstack-send-failed-alert/decision-challenges.md`;
   opting in is one more needle plus a rev bump.
7. **Opt-in policy for future classes.** A same-severity `SOLEUR_*` PRIORITY-2 class joins *this*
   alert by adding a needle (+ a guard row + a runbook decode row). A class needing different
   routing or severity gets its own `logtail_exploration_alert`, via the seven-step checklist [Amendment 2026-10-19: the body said "five-step"; the `.tf` header has listed seven steps since the fourth alert] in
   `betterstack-logs-alerts.tf`'s header. This keeps the free-tier alert count at one until a
   second routing is actually needed.

Reconciling ADR-096's rejection (2) — "the operator surface must be a digest-visible GitHub
issue, not an ops@ email": here email **is** the surface, because independence from GitHub, Sentry
and Resend is the point of the signal; a firing is deliberately not digest-visible, and the
reconcile arm covers only the alert's own health, not its firings.

## Consequences

- **Drift guard + battery.** `apps/web-platform/test/infra/betterstack-send-failed-alert.test.sh`
  pins the predicate's three anchors and its needle **set**, discovers every `emit_refusal()`
  definer under `infra/` (a census of every crit-level `logger`/`systemd-cat` line across the
  non-test `infra/*.sh` and `cloud-init*.yml`, each classified as emit_refusal-routed, allowlisted
  non-paging, or unclassified — the last two red) and holds each to `logger -p user.crit` — or to a named non-crit
  allowlist with a reason (`resend-inbound-bootstrap.sh` defines `emit_refusal()` without
  `logger`; it runs in CI, so the plan's "four definers" was one short) — asserts every
  `SKIPPED` / `_HALT` literal matches no needle, pins the source id to `vector.toml`'s sink and
  the probe line's severity. Its mutation battery (every row attributed by FAIL string, incl. the
  floor's RED/GREEN pair; the row count is pinned inside the battery, not here) is registered in
  `infra-validation.yml`; an unrun battery is a claim.
- **`-target` allow-lists.** Two main-plan targets (`logtail_exploration.*`,
  `logtail_exploration_alert.*`) and one SSH-apply target (`terraform_data.send_failed_alert_probe`)
  in `apply-web-platform-infra.yml`; the #5566 guard (`terraform-target-parity.test.ts`) reds on
  any declared resource missing from them. `web-host-provisioner-parity.test.sh`'s zero-slack
  floor moves 16 → 17.
- **Lockfile.** `.terraform.lock.hcl` gains the `betterstackhq/logtail` block only (2 `h1:`
  platforms, matching the `better-uptime` sibling); `scheduled-terraform-drift.yml`'s init gains
  `-lockfile=readonly` like the apply workflow, so no provider can resolve outside the lockfile.
- **Deletion is not a `.tf` removal.** The per-merge apply is target-scoped, so removing the
  resources is a silent no-op live until the `[ack-destroy]` procedure runs (learning
  2026-07-17). The runbook says so.
- **`logtail_source` is not adopted (#8124).** The provider's `logtail_source` `token` attribute
  is `Computed` but not `Sensitive` (v11.2.0 `resource_source.go`), so a data-source read would
  land the ingest token unflagged in `terraform show -json` (the ARM step) and in the drift cron's
  plan text (pasted into a public issue). The source id is a literal pinned to the sink URI by the
  guard. ADR-198's premise — "no other Better Stack provider exists in the Terraform registry" —
  is therefore stale; it is **not** amended here (amending an ADR about a resource this decision
  does not adopt is text for its own sake), and #8124 owns the decision.
  *Updated 2026-12-02 (PR #13338): #8124 declined `logtail_source` for ingest tokens; see the
  ADR-198 addendum of 2026-12-02.*
- **Host-key pinning on the SSH bridge stays a recorded exception (#8125).** The probe reuses the
  pre-existing `cf-tunnel-ssh-bridge` connection verbatim (TOFU, non-persistent `known_hosts`);
  identity rests on Cloudflare Access gating the tunnel. Unchanged by this decision.
- **Quota.** The probe adds one PRIORITY-2 row per rev bump. The alert consumes no log quota. The
  free-tier Telemetry alert-count cap is undocumented; one pre-existing paused onboarding alert
  stays unmanaged (same class as the unmanaged monitor in #7884). A plan-limit error fails the
  apply loudly through the "Email ops on a non-green apply run" step; recovery is deleting the
  paused onboarding alert (Telemetry API, `DELETE /api/v2/alerts/<id>`) or the paid tier — the
  `.tf` needs no change, the next infra merge re-applies.
- **Runbook.** `knowledge-base/engineering/operations/runbooks/monitor-send-failed-alert.md`;
  `betterstack-log-query.md` §"Standing alarms over this source" gains the native-alert row and
  corrects the provider-gap parenthetical. `model.c4`'s `betterstack` element gains one clause.

## Alternatives Considered

| Alternative | Why not |
|---|---|
| ADR-096 poller → `action-required` issue + Sentry heartbeat | Cannot page; self-liveness through the vendor whose failure this alert must survive; ADR-096 itself exempts this signal class. |
| REST-created alert via `POST /api/v2/explorations/{id}/alerts` + a runbook (the issue's fallback) | A first-class TF resource exists; a REST object has state outside Terraform (bootstrap, drift and deletion by hand). |
| CI direct-ingest POST as the verification row (ADR-172 shape) | Bypasses web-1's Vector — the one unmeasured link. Pages just the same and proves less; cut, also from the runbook. |
| `'_HALT'` as a third needle | Outside the operator's stated scope; UC-1 records the challenge, a one-token change if adopted. |
| `SYSLOG_IDENTIFIER IN (four tags)` in the predicate | The issue asks for a convention-based rule; `PRIORITY = '2'` already excludes every non-unit `_REFUSED` marker and the guard catches a future `user.crit` emitter outside the documented set. |
| A separate PR for the probe | The alert is created by the main apply minutes before the SSH apply fires the probe in the same run; `query_period = 300` covers the ordering, and a rev bump re-fires without redesign. |
| `data "logtail_source"` for the source id | Unflagged ingest token in plan/show JSON — see Consequences and #8124. |
| A predicate hash as the probe trigger | Two keys where one does the job; a whitespace re-flow would page. The literal rev is the honest contract. |
| `critical_alert = true` | No sibling sets it; no quiet hours on the free tier. Named in the runbook as the paid-tier knob. |

## References

- #8097 (this decision), #8073 (the emitters), #7898 §2 (parent), #8124 (`logtail_source`:
  declined 2026-12-02; re-trigger #13341), #8125 (host-key pinning deferral), #6616 (web-1 `host_name` stale render), #7884
  (unmanaged monitor precedent), #6291 (ADR-096 poller precedent), #5566 (coverage guard), #7539
  (SSH green-skip channel).
- ADR-096 (amended: the provider-gap sentence), ADR-172 §2 (readback rule), ADR-197 (a zero is
  not absence), ADR-198 (premise amended 2026-12-02 by its #8124 addendum), ADR-130 (credential coverage probe).
- Provider: `github.com/BetterStackHQ/terraform-provider-logtail` v11.2.0 —
  `docs/resources/exploration.md`, `exploration_alert.md`; `internal/provider/alert_shared.go`,
  `resource_source.go`. Vendor: `betterstack.com/docs/logs/api/getting-started/` (global tokens
  accepted on the Telemetry API).
- Plan: `knowledge-base/project/plans/archive/20260913-190954-2026-09-12-feat-betterstack-send-failed-alert-rule-plan.md`.

## Amendment — 2026-09-18 (#6894): the second Logs alert

This ADR's Decision 3 and its Quota consequence both rest on there being exactly one
Terraform-managed `logtail_exploration_alert` ("keeps the free-tier alert count at one until a
second routing is actually needed"). #6894 adds the second —
`logtail_exploration_alert.inngest_luks_wrong_volume` — and it is the case that clause anticipated
rather than an exception to it: a different signal class (a probe row's resolved device alias), a
different routing rationale (the store silently returning to the plaintext volume, which no uptime
or Sentry signal can see), and its own runbook. It followed this ADR's recipe (five steps when written; seven in the `.tf` header today, see the 2026-10-19 amendment), including
the live probe with a positive control before the SQL was written.

Two things it does differently, both deliberate and both worth reading before a third is added:

- **It ships PAUSED**, via `paused = !var.inngest_luks_cutover_complete`. Before the cutover the
  condition it watches is the CORRECT state, so an armed rule would page continuously between merge
  and the cutover — and a rule that pages when nothing is wrong is one that gets muted before it
  matters. It is the only alert in this file whose paused state is variable-driven.
- **That required a reconciler change**, because `reconcileLogsAlerts` treated any live-paused
  declared alert as drift. It now reads the declared `paused` and treats a non-literal-`false`
  declaration as intent (`plugins/soleur/lib/heartbeat-live-reconcile.ts`). Without it the drift
  cron would have raised a `logs-alert-paused` mismatch twice daily for the whole window — a
  standing false page introduced by an alert that exists to prevent a silent failure.

The free-tier count is now two. A third still needs the same argument this one made: name the
signal class, show no existing alert covers it, and probe the predicate live before writing it.

## Amendment — 2026-09-20 (#8296): the reconciler resolves a var-driven `paused`

The 2026-09-18 amendment above recorded that `reconcileLogsAlerts` "treats a non-literal-`false`
declaration as intent". That sentence is no longer true and is superseded here rather than
edited (dated records are append-only). Since #8296:

- `parseLogsAlertBlocks` takes the same `InfraVariables` map the heartbeat and monitor arms have
  taken since #7884, and `resolvePausedIntent` resolves a declared `paused` of the shape
  `var.<name>` / `!var.<name>` against that variable's DECLARED DEFAULT. A declaration that
  resolves to `paused = false` is armed, and a live pause on it is reported as `logs-alert-paused`
  — Decision 5's original invariant, restored for this alert.
- A declaration that does NOT resolve (unknown variable, non-boolean default, any other
  expression shape) stays exempt and quiet. This is a deliberate polarity choice, documented on
  the `pausedResolvesFalse` field: the monitor arm THROWS for a non-literal `paused`; this arm
  does not, because a false page on an alert the operator paused on purpose is how a real page
  gets muted later.
- Resolution reads SOURCE defaults only. A Doppler `TF_VAR_*` override is invisible to it, so an
  override that pauses an alert whose default arms it is reported as drift — intended; it is the
  only detector a forgotten override has. The drift workflow's triage text names the check.

The 2026-09-18 clause "It ships PAUSED" is falsified by PR-2 of #8296 (the ledger flip), which
carries its own amendment; this one is scoped to the reconciler sentence, which PR-1 falsifies.

## Amendment — 2026-09-21 (#8296): "It ships PAUSED" is falsified at the arm

Appended, not edited. The 2026-09-18 amendment's clause "It ships PAUSED" (via
`paused = !var.inngest_luks_cutover_complete`) was true until the cutover. It no longer is.
PR-1 of #8296 flipped the variable's declared default to `true`, and the push apply of
`b53173a04` (run 35605929787) armed the alert. The live alert `soleur-inngest-luks-wrong-volume-prd`
(id `2988582970`) read back `paused=false`, `paused_reason=null`, at 2026-09-21T14:18:56Z.
It had read `paused=true` before that apply.

The `paused` attribute is still an expression, not a literal, so the reconciler behaviour recorded
in the 2026-09-20 amendment applies: a live pause on this alert is now reported as drift. This is
the amendment the 2026-09-20 one pointed forward to. That forward pointer named the wrong PR: it said
PR-2 of #8296 falsifies "It ships PAUSED", but PR-1 and its push apply did; PR-2 only records it.

One known gap is open: `on_missing_data = "treat_as_zero"` reads a probe pipeline that has gone
silent as healthy, so this alert cannot page on a dead producer. The paging fix is tracked in #8516.

## Amendment — 2026-09-23 (#8611, ADR-243): three more Logs alerts

Appended, not edited. #8611 adds three `logtail_exploration_alert` resources to
`betterstack-logs-alerts.tf`, which takes the Terraform-managed Logs alert count from **3 to 6**
(#6894 made two; #8408's `registry_store_not_luks` made three, without an amendment here). The
free-tier alert-count cap recorded above as undocumented is still undocumented. If an apply is
refused on count, that refusal is the measurement, and it lands here.

The 2026-09-18 amendment asked the next alert to name its signal class and show that no existing
alert covers it:

- **`inngest_step_524`**: this one IS the stateless per-bucket class the Decision describes. It
  counts inngest-server rows per 15 min whose `message.error` carries a lost-step-response text
  (the 524 and the two spike-measured stream-drop texts). No existing alert reads inngest-server's
  step-transport errors.
- **`claude_cost_daily_burn`**: this one is **not** per-bucket. It is a **whole-window sum**:
  one row per evaluation, summing `cost_usd` over a trailing 24 h (`query_period` 86400) and
  filtered on the `dt` column. With a `{{time}}` bucket, a trailing day would split across two
  calendar buckets. No existing alert reads spend.
- **`claude_cost_capture_dark`**: this one is **not** per-bucket either. It is an **absence
  alarm**: `lower_than 1` over `treat_as_zero`, so silence fires. It is the first Logs alert in
  this file built to page on a dead producer, the gap the 2026-09-21 amendment leaves open for the
  LUKS alert (#8516). It watches only the cost-marker path.

So the Decision's framing of native Logs alerts as "stateless per-bucket signals" now covers
four of the six. The two exceptions are recorded in ADR-243 §3, and their shapes are pinned by
`apps/web-platform/test/infra/inngest-step-524-alert.test.sh`.

## Amendment — 2026-09-27 (#8706): the seventh Logs alert

Appended, not edited. #8706 adds `logtail_exploration_alert.luks_monitor_host_timer_dark`
(`soleur-luks-monitor-host-timer-dark-prd`) to `betterstack-logs-alerts.tf`. That takes the
Terraform-managed Logs alert count from 6 to **7**. The 2026-09-18 amendment asks the next alert to
name its signal class, show that no existing alert covers it, and probe the predicate live:

- **Signal class: an absence alarm**, like `claude_cost_capture_dark`. `lower_than 1` over
  `treat_as_zero`, so silence fires. It counts web-1's host-unit rows reading
  `OK: /mnt/data is LUKS-backed` over a trailing 27 h.
- **Why no existing alert covers it.** `betteruptime_heartbeat.workspaces_luks` has two pushers:
  the host timer and the daily `workspaces-luks-verify.yml` job. One live pusher keeps a shared
  beat `up`, which is how the host timer stayed uninstalled for about nine weeks. This alert keys on
  `_SYSTEMD_UNIT=luks-monitor.service`, which the verify job's rows never carry.
- **Live probe (2026-09-27, 7-day window, hot and archive union).** As written: `0` (the dark state
  it must page on). Control A, the unit swapped for `inngest-heartbeat.service`: `39228`. Control
  B, the unit conjunct dropped: `9` (the verify job's rows, which the unit conjunct excludes).
- **`query_period = 97200` (27 h)** is the first value outside {300, 900, 5400, 86400} in this file.
  It covers a legitimate 24 h 30 min gap between two timer runs plus margin. Better Stack's docs list
  no bounds, so it was measured: a throwaway PAUSED alert was created on the live API with it, read
  back `query_period:97200 confirmation_period:0` (not clamped), and deleted.
- **Host-scoped to web-1.** The predicate carries
  `JSONExtractString(raw, 'host_name') = 'soleur-web-platform'`. web-2 (`soleur-web-2`) ships to the
  same source (measured 2026-09-27), and the unit is web-1-only by design (ADR-119 §(d)).

The Decision's "stateless per-bucket signals" framing now covers four of the seven. The runbook is
[`workspaces-luks-cutover-6604.md`](../../operations/runbooks/workspaces-luks-cutover-6604.md#host-timer-liveness-alert-8706).

## Amendment — 2026-10-01 (#9342): the ninth Logs alert

`soleur-bwrap-probe-rollback-prd` (`logtail_exploration_alert.bwrap_probe_rollback`) alerts on the blocking
bwrap probe's `DEPLOY_ROLLBACK: bwrap sandbox non-functional` row, emitted by `ci-deploy.sh` under
`SYSLOG_IDENTIFIER=ci-deploy`.

- **Signal class.** A stateless per-bucket count, the same class as `monitor_send_failed`; no existing alert
  covers it. Live-probed 2026-10-01 over 14 days: 19 matching rows, and 0 for the needle with a suffix added.
- **Count.** Nine Logs alerts now apply (#8408 was the third, #9045 the eighth). The free-tier cap is still
  unmeasured, and the main-plan apply is where a refusal on count would surface.
- **Deliberate divergence from the dead-man sibling.** No `host_name` conjunct: web-2 and web-1's
  pre-2026-09-19 name (`soleur-inngest-prd`) carry the same rows, and a host conjunct would silence them.
- **Enforcement.** Both `-target=` lines are enforced only by the alert's own drift guard
  (`apps/web-platform/test/infra/bwrap-probe-rollback-alert.test.sh`); `terraform-target-parity.test.ts`
  checks `terraform_data` only.

## Amendment — 2026-10-04 (#9391): the tenth Logs alert

`soleur-ghcr-hostsfile-deny-lost-prd` (`logtail_exploration_alert.ghcr_hostsfile_deny_lost`) alerts when a
host reports that its hosts-file GHCR deny is no longer in force: value `0` of `ghcr_blocked` from either of two
emitters, a web host's `ci-deploy` row `GHCR_DENY ghcr_blocked=<value>` (`SYSLOG_IDENTIFIER=ci-deploy`, whole
message) or the registry host's `SOLEUR_ZOT_DISK` heartbeat head. It is PR-2 of the Zot / ADR-096 wrap-up. The
deny is an accident guard on name resolution (ADR-096), not an egress control, and deploy pulls are zot-only
since #8036, so a loss is not a deploy or user outage.

- **Signal class.** A stateless per-bucket count, the same class as `monitor_send_failed`; no existing alert
  covers it (the Sentry op `ghcr_deny_lost` watches the firewall carve from inside the app container, a
  different property, which is why this alert is named `…hostsfile…`). `unknown` (ghcr.io does not resolve)
  is deliberately not matched: a blind probe is silent here, and silence is not health.
- **Live probe (2026-10-04, 14-day window, hot table UNION archive, counts only).** The fields shipped on
  2026-09-28 (registry heartbeat, #9147) and 2026-09-30 (web `GHCR_DENY`, #9169), so the window holds about six
  and four days of emissions. As written: one web row (web-1, 2026-09-30) and no registry row. Positive
  controls with the needle changed to value `1`: 97 web rows (web-1 49, web-2 48) and 1,669 registry rows, so
  both arms are live SQL and web-2 reports. A loose variant with no identifier scoping and no equality returns
  14, so the scoping excludes 13 rows that merely quote the marker (inngest GitHub-webhook payload logs,
  identifier `doppler`). Registry rows carry no `host_name` key (288 of 288 sampled rows), so the host is the
  in-message `host=` token.
- **Count.** Ten Logs alerts now apply (#9342 was the ninth). The free-tier cap is still unmeasured. A refusal
  on count fails the whole push apply, not only this alert. Either lift the cap (the Quota bullet's route: the next infra merge
  re-applies) or drop the two resources: a refused apply can leave the exploration created
  without its alert, and removing it from the `-target`-scoped apply needs the `[ack-destroy]` procedure.
- **Paging.** `higher_than 0` with the `registry_store_not_luks` windows (check 300, query 900, recovery
  1800): the registry heartbeat is every five minutes, so one 900-second bucket holds up to three rows; the
  web arm is sampled once per validated `ci-deploy.sh` invocation, so any one row alerts. Resolution after quiet
  minutes is not a fix; the incident text says so.
- **Deliberate divergence from the dead-man sibling.** No `host_name` conjunct: web-1, web-2 and the registry
  host all carry these rows.
- **Residuals.** (1) The web arm is a sample, not a monitor: an idle host, or one whose `ci-deploy.sh`
  predates #9169, is silent. (2) Both arms are self-reports from the host being monitored, so a host-root
  compromise that re-points ghcr.io can report `1`; this is a drift alarm, not a tamper-evident control.
  (3) Arm R is fail-quiet when the `zot_last_err=` field is absent or the row's JSON does not parse (a `"` or backslash in a volume-borne `resize_ok`/`block_size_gb` has no `=`, so it passes `cut` and breaks the body), where `registry_store_not_luks` is
  fail-loud on the same row. A volume-borne `resize_ok`/`block_size_gb` cannot forge the head: the host reads
  them with `cut -d= -f2`, so the value cannot contain the `=` that both the `ghcr_blocked=` and `zot_last_err=` markers
  carry.
- **Merge consequence.** When `apply-web-platform-infra.yml` is enabled, merging a change under
  `apps/web-platform/infra/` triggers the push apply, which creates this alert and carries any backlog since
  the last apply; when it is disabled, no apply runs and the alert stays absent. That enablement is
  operator-owned state, recorded with a date in `cron-egress-blocked.md` ("Known residual: web-1 until the
  apply workflow runs"), not here.
- **Enforcement.** Both `-target=` lines are enforced only by the alert's own drift guard
  (`apps/web-platform/test/infra/ghcr-blocked-alert.test.sh`, run by `infra-validation.yml`);
  `terraform-target-parity.test.ts` checks `terraform_data` only. Runbook and per-host repair route:
  `knowledge-base/engineering/operations/runbooks/cron-egress-blocked.md#hosts-file-deny-lost-better-stack-alert`.
- **Merge consequence, update 2026-10-04.** The enabled-versus-disabled wording in the Merge
  consequence bullet above describes the pre-apply state, including its "the alert stays absent"
  half, which no longer holds. `apply-web-platform-infra.yml` was enabled once, dispatched as
  `manual-rerun` on main `9e6412fb3` (run 37209725107, success), and set back to
  `disabled_manually`; that run created `soleur-ghcr-hostsfile-deny-lost-prd` and its exploration
  (7 added, 0 changed, 0 destroyed non-SSH) together with the backlog since the previous apply.
  The drift reconciler's `logs_alert` arm read declared 10 against live 11 on 2026-10-04 with no
  `logs-alert-absent` or `logs-alert-paused` row (the extra live alert is the hand-made, paused
  "Output utilization high"). The apply was not refused on count, so the free-tier cap, still
  unmeasured in the Count bullet above, is at least 11. While the workflow is paused again, a
  later merge under `apps/web-platform/infra/` triggers no apply, as that bullet says for the
  disabled state.

## Amendment — 2026-10-12 (#9534 review): the twelfth/thirteenth Logs alerts land; host-attributed silence

#9534's egress-gateway pair (`egress_gw_deny_spike`, `egress_gw_probe_silent`) brought the count to
**12**; review found two defects this change closes, and the new `egress_gw_probe_fail` is the
thirteenth.

- **The host-mask defect.** `egress_gw_probe_silent` counted ROWS per bucket. Both web hosts
  multiplex into source 2457081, so one emitting host's ~3 rows/15 min kept the aggregate above the
  `lower_than 1` threshold while the other host shipped nothing — and web-2 was in fact shipping
  nothing: its `/etc/vector/vector.toml` was frozen at a pre-`egress-gw-probe` revision (the
  `journald_persistent` re-delivery provisioner dials web-1 only; closed by the
  `journald_persistent_web2` twin in the same follow-up). The predicate is now a whole-window scalar
  counting `DISTINCT JSONExtractString(raw, 'host_name')` against `lower_than
  length(var.web_hosts)`. This restates the standing rule for absence alerts on multiplexed
  sources: count emitting HOSTS (or scope the conjunct to one), never rows.
- **`egress_gw_probe_fail` pages what Sentry-only could not.** The probe's `result=fail` rows (allow
  leg refused / deny bypassed) posted only a Sentry event (`op=egress_gw_probe_fail`), which pages
  nobody. The alert predicates on the shipped row: `result=fail` OR `reason=gw_absent` (the
  gateway-missing skip class — a probe that cannot run is an incident, not silence; other skip
  reasons stay non-paging because the silent alert already owns "pipeline alive?"). `higher_than 0`
  over 900 s — a real failure recurs every probe cycle, and a single `deny_bypassed` row is already
  security-critical.
- **Live probe (2026-10-12, source 2457081).** As written, fail needle: rows exist in the window
  (web-1's recovery-era `allow_rc=28` stream, 451 tagged rows/3 d total, 1 distinct host —
  soleur-web-platform — because web-2's rows were being dropped at its stale Vector allowlist).
  Silent predicate as written: `count(DISTINCT host_name)` over 15 min returned 1 < 2 while web-2's
  delivery was still missing — a TRUE positive for the deployed-at-merge defect, resolved by the
  twin's apply.
- **Enforcement.** All six egress resources sit in `apply-web-platform-infra.yml`'s MAIN plan
  `-target=` set; the drift guard `apps/web-platform/test/infra/egress-gw-alert.test.sh` pins every
  conjunct, the host-distinct scalar shape, the paging semantics, the emitter needles in
  `cron-egress-resolve.sh`, and the runbook anchor — and carries the mutation rows proving it can
  red.

## Amendment 2026-10-15 — credential-shape signal class + the dormant-probe rule (#10321)

- The managed-alert census gains `logtail_exploration_alert.registry_zot_log_credential_shape`
  (`soleur-registry-zot-log-credential-shape-prd`), the 14th managed Logs alert on the merge-SHA
  main (re-derive if #10320 lands first — 15th then). Signal class: **credential-shape content
  match over producer-anchored envelope rows** — three disjuncts ported from
  `scripts/followthroughs/zot-log-channel-7440.sh`'s exit-1 arm (unmasked `Authorization` value,
  `dp.(pt|st|sa|ct).` prefix with a >=16 non-separator run, bcrypt `$2[aby]$`). `value = 0` +
  `higher_than`: one row is an incident; unlike the delivery-grader probe there is no
  newest-boot scoping.
- **The rule this codifies:** a check meant to outlive its tracker is a standing alert, not a
  follow-through probe. A probe's enrollment dies with its tracker's `CLOSED_LOOKBACK_DAYS=14`
  lookback — #7455 closed 2026-08-13 and the probe's regression arm silently went dark
  ~2026-08-27 while its header (and ADR-184's) still claimed enrollment. Convention clause in
  `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`.

## Amendment — 2026-10-14 (#7530): the fifteenth Logs alert, a producer-anchored per-bucket count

Appended, not edited. `registry_clientip_not_rfc1918` (`soleur-registry-clientip-not-rfc1918-prd`)
brings the Terraform-managed Logs alert count from 14 to **15** (the 2026-10-15 #10321 amendment above
counted 14, with this PR landing second). The 2026-09-18 amendment asks each new alert to name its signal class and show that no
existing alert covers it.

- **Signal class: a stateless per-bucket count over producer-anchored rows, graded on one field.**
  It counts shipped `SOLEUR_ZOT_LOG` envelope rows (host-scoped) and `SOLEUR_ZOT_DISK` rows, each
  anchored at offset 0 of the stored row, whose FIRST `clientIP` is address-shaped and outside
  RFC1918. No sibling covers it: `registry_store_not_luks` grades two fields of one heartbeat head,
  `monitor_send_failed` greps a marker class, and the absence alerts count silence. Here the
  predicate is a value test on a producer-controlled field, and the producer's field order is part of
  the contract.
- **Why an alert and not a follow-through probe.** The CLO's condition (every observable `clientIP`
  is RFC1918) must hold continuously. A probe's tracker closes on PASS and drops out of the sweeper's
  14-day lookback (`CLOSED_LOOKBACK_DAYS`), so the dormant `zot-log-channel-7440.sh` regression arm
  has not run since about 2026-08-27 (tracked as #10321). An alert has no tracker to close.
- **Parameters.** `higher_than 0`, `check_period 300`, `query_period 900`, `confirmation_period 0`,
  `recovery_period 1800`, `on_missing_data treat_as_zero` (silence is the heartbeats' job), declared
  `paused = false` because the 7-day population is all-private. Detection, not prevention: up to about
  20 minutes late, sampled over shipped rows only (the shipper rate-caps ordinary rows). The channel is
  the sibling's: email on the free tier, no escalation policy. **Delivery state: the alert exists only
  after the merge's push apply creates it, and it is not treated as an enforced invariant until the #7530
  follow-through probe has graded the new boot's window.** **[Amendment 2026-10-16: In force, graded 2026-10-15 (#7530): PR #10320 merged 2026-10-15T17:57Z, its push apply created the alert (2 added, 0 changed, 0 destroyed), and the #7530 follow-through probe passed over the running registry boot (46f08985, which postdates the host template's last delivery, PR #10322): 1152 clientIP-bearing shipper rows over 660 minutes, 0 outside RFC1918, the private-flagged control 1152, 16 of 16 classification literals correct (counts only). The measured population is the `SOLEUR_ZOT_LOG` shipper arm only; the disk-heartbeat arm is not graded. Detection, not prevention: monitored and alerted by email. The Better Stack Vendor DPA remains PENDING (#7529).]**
- **Consumed contract.** The grade depends on zot writing `clientIP` before `method`, `path` and
  `headers` and on the field name; `treat_as_zero` reads a renamed field as healthy forever, so the
  drift guard (`apps/web-platform/test/infra/registry-clientip-not-rfc1918-alert.test.sh`) pins the
  zot image digest the order was verified against and reds on a `zot_image_amd64` bump until the live
  population check is re-run (ADR-184 records the producer side of this contract).
- **Vendor-tier reality.** The free-tier alert-count cap remains unmeasured; a refusal at this count
  is the measurement and would land here.
- **Enforcement and runbook.** Both `-target=` lines sit in `apply-web-platform-infra.yml`'s MAIN plan
  set; the guard carries mutation and must-pass rows run on copies. Runbook:
  `knowledge-base/engineering/operations/runbooks/registry-clientip-rfc1918-7530.md` (the alert is the
  observable signature of the public-ingress re-evaluation trigger; the legal steps live there).

## Amendment — 2026-10-16 (#10445): the sixteenth Logs alert (nested `message.*` keys)

Appended, not edited. `agent_sandbox_bash_denial` (`soleur-agent-sandbox-bash-denial-prd`) brings the Terraform-managed
Logs alert count from 15 to **16** once the post-merge apply has run (re-derive if another alert lands first).

- **Signal class: a stateless per-bucket count over app-container pino rows.** It counts rows from
  `CONTAINER_NAME = 'soleur-web-platform'` whose `op` is `bash-tool-result` and whose `sandboxErrorCode` is
  `helper_userns_eperm`, written by the cc-dispatcher `onToolResult` mirror. No sibling covers it: the existing alerts
  read journald marker text or producer envelopes, and none reads user-visible Bash failures. It reads **nested `message.*` keys**
  (`JSONExtractString(raw, 'message', 'op')`), as `claude_cost_daily_burn` and `inngest_step_524` already do.
- **Parameters.** `higher_than 0`, `check_period 60`, `query_period 300`, `confirmation_period 0`,
  `recovery_period 600`, `on_missing_data treat_as_zero`, email only (the `bwrap_probe_rollback` values). Auto-resolution
  after 10 quiet minutes does not mean the cause was fixed.
- **Limits.** `treat_as_zero` reads a dead log path as healthy, the mirror covers the cc-soleur-go path only (the legacy
  agent-runner loop has no tool_result observer), and the classifier matches only the exact helper line. A forged row
  can keep one incident open and suppress new pages; accepted at current scale, mitigation tracked in #10455.
  Runbook: `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`.

## Amendment — 2026-10-19 (#10453): the seventeenth Logs alert; the recipe is seven steps

Appended, not edited, except two bracketed notes in the body above that fix a stale count (the body said "five-step" while the
`betterstack-logs-alerts.tf` header, the recipe's single source of truth, lists SEVEN: predicate, exploration, alert, two
`-target=` lines, runbook row, the exact exploration-count bump in `betterstack-send-failed-alert-mutation.test.sh`, and the
`infra-validation.yml` step plus the runbook path filters).

`faithful_canary_sandbox_broken` (`soleur-faithful-canary-sandbox-broken-prd`) brings the Terraform-managed Logs alert count from 16
to **17** once the post-merge apply has run. Count read live on 2026-10-19 through the Telemetry API (read-only token, names and
counts only): 17 alerts exist today (the 16 Terraform-managed ones plus the hand-made paused "Output utilization high"), so the
free-tier cap is at least 17 and is still not documented by the vendor; this alert makes 18 live. The pre-decided fallback if the apply
is refused on count is to drop the alert and fold the smoke row into `agent_sandbox_bash_denial`'s incident text, relying on the Sentry
event for the deploy signal; the refusal would fail the whole push apply, so it would surface on the merge that carries it.

- **Signal class: a stateless per-bucket count over producer-anchored journald rows**, the `bwrap_probe_rollback` class. No sibling
  covers it: that alert watches the blocking bwrap probe's rollback row, and the faithful canary pages Sentry only. It pages on the
  deploy-time SDK Bash smoke's `sdk_bash_smoke_failed` verdict, the check that closes the #10445 blind spot (a green faithful canary
  over a total Bash outage) on the deploy that carries the break.
- **Shape (CTO ruling 2026-10-19).** Three ANDed conjuncts: `SYSLOG_IDENTIFIER = 'ci-deploy'`,
  `startsWith(message, 'SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed')` and
  `position(message, '(op=sandbox-canary;') > 0`. The `reason=` needle is mandatory (the inner canary's `bwrap_*` rows and the retired
  outer-wrap rows share the `verdict=sandbox_broken` prefix); the `;` terminator keeps `op=sandbox-canary-outer-wrap` out. No
  `host_name` conjunct (web-2 must page). `smoke_infra_error` does not page by email (three in a row are recorded in journald and
  Sentry and flagged on the #10548 tracker by the follow-through, not emailed). The alert's `incident_cause` says the deploy was NOT
  rolled back and the build WAS promoted to production in the same run, so hosted Bash must be treated as failing in production until
  the reason is read and cleared; the count text above (16 to 17 managed, 18 live) is unchanged by that wording.
- **Live probe (2026-10-19, 30 days, hot UNION archive, counts only).** 167 `ci-deploy` rows start with `SANDBOX_CANARY_FAIL:
  verdict=sandbox_broken` and carry `(op=sandbox-canary-outer-wrap;` (14 days; the retired arm), 45 carry `(op=sandbox-canary;` (the
  inner canary's other reasons), and the full predicate matches 0 of them: the discrimination holds on real rows. The alert has no
  row of its own yet; its first hit is its own positive control, and no failing deploy is run against production.
- **Parameters.** `bwrap_probe_rollback`'s: `higher_than 0`, `check_period 60`, `query_period 300`, `confirmation_period 0`,
  `recovery_period 600`, `on_missing_data treat_as_zero`, email only. One row per failed deploy, so it cannot flap.
- **Enforcement.** Both `-target=` lines sit in `apply-web-platform-infra.yml`'s MAIN plan; the drift guard
  `apps/web-platform/test/infra/faithful-canary-sandbox-alert.test.sh` reads the three needles FROM `ci-deploy.sh`, evaluates the
  predicate against fixture rows in the real `raw` shape, censuses every logtail alert's `-target=` lines, and carries mutation rows.
- **Wake path.** Email on the free tier; the Slack wake of ADR-260 is not verified for Logs alerts (recorded in the runbook).
  Runbook: `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md` and `canary-probe-set.md`.

## Amendment — 2026-10-29 (#11526): the dual-channel predicate convention

Not a new alert — a new predicate shape on an existing one, and the convention it establishes for
the alert family. `logtail_exploration_alert.inngest_luks_wrong_volume` now counts rows on BOTH
delivery channels the dedicated Inngest host's probe can take: leg A is the journald path
(`SYSLOG_IDENTIFIER='inngest-server-probe'` + the position-1 marker, unchanged conjuncts), leg B
is the curl-direct phone-home fallback that fires only while Vector is down — identified by
envelope-field equality (`shipper='cloud-init-phone-home'` + `stage='inngest-server-probe-vector-down'`)
with the probe fields read out of `detail`, never `marker` or `message` (the fallback envelope's
`marker` is always `SOLEUR_INNGEST_BOOT_STAGE` and its `message` is marker-prefixed).

**The convention:** an alert that consumes a dual-channel emitter's rows must enumerate EVERY
channel the emitter can take — journald AND the curl-direct phone-home — and must pin row
identity on the markerless channel's envelope fields (`shipper`+`stage` equality, the
`inngest-tls-soak-10136.sh` contract), because the channel exists precisely when journald-only
signals are dark and `on_missing_data = "treat_as_zero"` would read the empty set as health.
CTO ruling T1 (ACCEPT, `decision-challenges.md` for branch
`feat-one-shot-11526-vector-down-fallback`) recorded the dissent correction that ships in the
`.tf` comment: the jq-failure fallback payload carries no `shipper`, so it is silently uncounted
— leg B's fail-loud property holds only for rows carrying the `shipper`+`stage` identity with
`detail` absent. The self-attested `dt` edge is recorded as residual.

This is the pattern #11527 applies to `inngest_luks_key_probe_fail` (a sibling dual-channel
emitter — its marker already names a curl-direct phone-home copy) and #11528 pins in the guard
family. Both are deliberately out of scope here.

Two recorded refinements (post-panel, 2026-10-29):

- **Marker override is the enumerated alternative.** Where a fallback caller already passes its
  marker as the phone-home arg-3 override (as `inngest-cutover-flip.sh` does for
  `SOLEUR_INNGEST_LUKS_KEY_PROBE`, so the fallback `message` itself begins with the marker), the
  position-1 anchor reads BOTH channels with no second OR leg — emitter-side override, not
  envelope-field identity, is the mechanism there. Envelope-field legs are the convention for a
  fallback that cannot or must not override `marker` (this probe re-purposing
  `SOLEUR_INNGEST_BOOT_STAGE`, ~15 call sites, was rejected at plan).
- **No per-run dedup.** The two channels are mutually exclusive per ROW (no envelope carries both
  `SYSLOG_IDENTIFIER` and `shipper`), but one probe RUN during `activating`/flap can land a row in
  each — Vector's journald cursor ships the journald copy late on recovery. `value` can read 2 for
  one wrong-volume event; harmless under `operator = "higher_than", value = 0`, but a future
  sibling alert with a `>1` threshold inherits the inflation — record the threshold assumption
  when copying this convention.

- **Enforcement.** `apps/web-platform/test/infra/inngest-luks-wrong-volume-alert.test.sh` derives
  the stage needle from the emit site in `inngest-bootstrap.sh` (a coordinated rename that misses
  the `.tf` goes red), carries per-leg presence rows (`message`-anchored on leg A,
  `detail`-anchored on leg B — a shared substring is permitted duplication, never ambiguity) and
  mutation rows for each leg-B conjunct plus deletion of the whole `OR (…)` arm.
- **Verification.** Pre-merge live-probe controls A–E per the #8874 precedent — population,
  fallback census by `stage`, quiet control with the live alias, positive control with a wrong
  alias, and synthetic-raw leg-B evaluations — recorded in the `.tf` LIVE-PROBED comment.
- **Apply path.** Unchanged: merge-triggered `apply-web-platform-infra.yml` updates the stored
  exploration SQL in place (`Ref #11526`, never `Closes` — the merge-triggered apply is part of
  the remediation; the issue closes after the apply lands).

## Amendment — 2026-10-30 (#11631): once-a-day absence alarms leave the native logs alerts

A dated amendment. The text above is unchanged; where it conflicts with this section, this section wins.

**Finding.** `luks_monitor_host_timer_dark` (`soleur-luks-monitor-host-timer-dark-prd`, `query_period`
97200) and `claude_cost_capture_dark` (`soleur-claude-cost-capture-dark-prd`, `query_period` 86400) wait
for a row that arrives once a day (luks) or a few times a day (cost: Phase 0 measured n=4 qualifying rows in
24 h). The live luks incident (1023423999, #11048) read `Current value: 0` through 33 nights of passing rows, so
the luks alert could not see its own row. That 33-nights fact is luks-only; the cost alert (incident
1020832712, #11049) shares the class (a native alert with `query_period` 86400) but its blindness was not
measured. The reading that Better Stack evaluates a native logs alert over the hot window only is INFERRED, not
proven; the design below does not depend on it. The sibling `claude_cost_daily_burn` (86400 s) may share the
same blind spot; that is UNMEASURED and out of scope here.

**Decision.** A once-a-day absence alarm is not a native logs alert above the 900 s ceiling. Such
dead-mans are Better Stack heartbeats (`betteruptime_heartbeat`) fed by a scheduled GitHub workflow that
reads the Logs archive itself (`remote()` UNION `s3Cluster`) and beats only when a qualifying row exists
inside the old alert's window. With no qualifying row it withholds the beat, so the heartbeat times out and
pages; it never beats `/fail`.

- **Both alerts are retired.** Their `logtail_exploration` and `logtail_exploration_alert` resources
  are deleted. Successors: `betteruptime_heartbeat.luks_monitor_host_timer`
  (`soleur-luks-monitor-host-timer-prd`, period 3600, grace 7200, window 97200 s) and
  `betteruptime_heartbeat.claude_cost_capture` (`soleur-claude-cost-capture-prd`, period 3600, grace 7200,
  window 86400 s), both born `paused = true` behind `ignore_changes = [paused]`. Feeder:
  `scripts/deadman-heartbeat-feeder.sh`, run hourly by `scheduled-deadman-heartbeat-feeder.yml` (ADR-248
  amendment of the same date). The historical ADR-117 and ADR-119 mentions of the retired alert stay as
  written; read them as naming the predecessor of these heartbeats.
- **Count.** The Terraform-managed native logs alerts go from 19 to **17** (`CENSUS_FLOOR_ALERTS` and
  `CENSUS_FLOOR_EXPLORATIONS` follow).
- **Ceiling sentinel.** `apps/web-platform/test/infra/logs-alert-query-period-ceiling.test.sh` fails if any
  `logtail_exploration_alert` is created with `query_period` above 900, and allowlists only the two live
  legacy alerts that predate it (`claude_cost_daily_burn`, `inngest_luks_wrong_volume`).
- **Superseded by name.** The 2026-09-27 (#8706) claim that `query_period = 97200` was "measured, not
  clamped" stays true of what the API stored, but it is no longer evidence that the alert evaluated over
  that window, and the alert is gone. The 2026-09-23 (#8611) `claude_cost_capture_dark` absence-alarm
  paragraph is superseded: the cost-marker dead-man is now `betteruptime_heartbeat.claude_cost_capture`.
- **Preserved.** The 2026-10-12 standing rule (absence alerts on multiplexed sources count emitting hosts,
  never rows) still holds: the luks predicate keeps `host_name = 'soleur-web-platform'`, now inside the
  feeder.

**Alternatives considered, both rejected.** A host-side ping needs a `user_data` change, which is a host
replace, and the shared `workspaces_luks` heartbeat cannot tell the host timer from the verify workflow's
second pusher. An hourly host row with a logs alert of 900 s or less is also a host change, and
cost-capture has no hourly cadence.

**Consequences.**

- **Until armed there is NO paging dead-man for luks or cost.** The merge-triggered apply destroys the old
  alerts and creates the heartbeats paused; a paused heartbeat pages nothing. The window is closed only by the
  owner's arm (runbook `workspaces-luks-cutover-6604.md#arming-the-dead-man-heartbeats-11631`), which is why the
  feeder reports `qualifying_row_heartbeat_paused` (UNARMED) every hour in the meantime.
- **Detection latency is measured from the last qualifying row: window W plus 2 to 3 h** (page threshold =
  period 3600 + grace 7200 = 10800 s after the last beat). The last beat falls in the final hour of the window that opens on the last qualifying row
  (`(t0 + W - 1 h, t0 + W]`), so the page arrives `W + 2 h` to `W + 3 h` after that row: luks (W = 97200 s,
  27 h) about 29 to 30 h; cost (W = 86400 s, 24 h) about 26 to 27 h. Fine for a nightly dead-man.
- **Archive ingestion lag is MEASURED, not unmeasured: 66 minutes** (Phase 0.2, `phase0-measurements.md`: archive
  newest 3957 s to 3968 s old, with no gap between the archive and the hot arm). The lever that absorbs it is
  the WINDOW SLACK, not the grace: the luks window (27 h) exceeds the legitimate gap between nightly rows
  (24.5 h) by 2.5 h, which is more than the lag. The grace (7200 s) governs only the dispatch cadence
  (beat-to-beat spacing), so widening it would slow detection without adding lag tolerance. The cost window's
  slack was not measured per gap (n=4 in 24 h is a mean gap near 6 h, which the 24 h window covers several
  times over).
- **Zero-withhold is the permitted direction (ADR-197).** ADR-197 says a zero from a log surface is not evidence
  of absence. The feeder never reads a zero as healthy: `n = 0` withholds the beat (a fail-loud page), so a
  truncated or lagging answer produces a false page, never a false "healthy". The coverage and instrumentation
  assertions ADR-197 asks for are carried for luks as counts-only diagnostics (`any_rows`, `fail_rows`) on the
  withhold line. Known limits: the cost target has NO `any_rows` positive control, and its predicate keeps the
  beat when EITHER one cron cost marker OR one credit-probe RED row exists in 24 h, so a RED row can mask a dead
  marker path. Both are accepted and recorded, not fixed here.
- **Feeder-substrate false page, bounded.** The feeder runs on a GitHub Actions runner started by the watchdog
  dispatch clock (ADR-248 amendment). One lost slot gives about 9718 s between beats against the 10800 s
  threshold (Phase 0.4: 3680 + 3600 + 2438), so it does not page a healthy host. TWO lost slots (a GitHub or
  GitHub App token outage that also defeats the `schedule:` fallback) give about 13300 s (3680 + 2 x 3600 +
  2438 = 13318) and WILL false-page both heartbeats. Runbook step 0 is to check the feeder before the host.
- The heartbeats are armed by the owner, not by CI. Runbooks:
  `workspaces-luks-cutover-6604.md#host-timer-liveness-alert-8706` and `betterstack-log-query.md`.

## Amendment — 2026-11-05 (#10455): a Slack post is observed on one Logs-alert incident

Appended, not edited. The text above is unchanged; where it conflicts with this section, this section wins. The "Wake path" bullet of the
2026-10-19 (#10453) amendment ("the Slack wake of ADR-260 is not verified for Logs alerts") has its Slack clause superseded by the 2026-11-05 dashboard read,
recorded in `canary-probe-set.md` under "Slack wake check, dashboard read 2026-11-05": a Slack post is observed on one Logs-alert incident
and inferred for the others. A factual correction; no decision changes.

## Amendment — 2026-11-05 (#12180): absence alerts on a multiplexed source report a missing-host count; the egress silence alert carries a positive-control canary

A dated amendment, appended, not edited. The text above is unchanged; where it conflicts with this section, this section wins. Scope: sub-900 s host-roster absence alerts on a multiplexed source (today only `egress_gw_probe_silent`). [Amendment 2026-11-17 (#12726): `inngest_cutover_flip_silent` now carries this shape too; see the amendment titled "the flip-silence alert reports a missing count".] The once-a-day dead-mans of the 2026-10-30 amendment are untouched.

**Preserved.** The 2026-10-12 standing rule: count emitting HOSTS (`count(DISTINCT host_name)`), never rows, over a whole-window scalar with no `GROUP BY`.

**Superseded.** Only that amendment's comparator: `lower_than length(var.web_hosts)` over the emitting-host count. The alert now reports the number of roster hosts that did NOT emit, `greatest(toInt64(length(var.web_hosts)) - toInt64(count(DISTINCT host_name)), 0)`, and pages on `higher_than 0`. `on_missing_data = "treat_as_zero"` stays per the CTO ruling. It is NOT what detects a fully dark window (the aggregate without `GROUP BY` always returns one row, the roster size); it is the source of the false-silence residual below, and the CTO rejected dropping it because an empty evaluator result would then carry no value at all.

**Evidence.** Incident 1047829421 on `soleur-egress-gw-probe-silent-prd` opened at 2026-11-05T17:15:00Z while both hosts shipped probe rows (read-only query: 2 distinct hosts in the window). Incident 1031046761 from the same alert stayed open for 24 days: it began as a true positive (web-2 dark, the 2026-10-12 amendment), rows were measured arriving on 2026-11-02, and nothing resolved it until we did at 2026-11-05T17:31:42Z with the owner's approval in the session (no GitHub comment records that, unlike #11869's). The paused `inngest_cutover_flip_silent` sibling showed the same stuck-at-0 (#11869), and the 2026-11-02 rule that no `lower_than` incident had resolved while its alert was live (#11887) still holds: this change has not yet shown that an incident of this alert can recover on its own. The per-merge apply that ran at 2026-11-05T17:15:38Z changed nothing, so an apply-triggered re-create is not the cause.

**INFERRED, not measured.** The mechanism is that the evaluator reads a step it cannot evaluate as 0 and compares 0 to the threshold: a false page under `lower_than 2`, a healthy reading under `higher_than 0`. Neither the incident object nor the alert object carries the evaluated value (attribute keys checked read-only on 2026-11-06; the alert's `value` is the threshold, and no key beyond it is value-shaped), so the mechanism cannot be read directly (the same limit as the hot-window rule of the 2026-10-30 amendment). Two alternatives are NOT excluded and the canary cannot separate them: partial visibility of one host's rows in the evaluator's window (the hot window is about 40 minutes per `betterstack-log-query.md`; the archive lag was measured at about 66 minutes) reads 1 under either operator, and a vendor that never auto-resolves incidents is not fixed by inverting the metric. The QUERY is proven read-only on the final text: 0 on healthy data, 1 with one host excluded, 2 for an identifier no host emits. The EVALUATOR is not.

**Inversion of an earlier posture.** ADR-197 says a zero from a log surface is not evidence of absence, and the 2026-10-30 amendment's feeder never reads a zero as healthy. This alert reads a zero as healthy. The accepted failure direction moves from false page to false silence: with `treat_as_zero` kept, an evaluator error or timeout also reads 0 and is now quiet. Compensating controls are narrower than host death: the canary below; the Sentry cron check-in (`cron-egress-resolve`, no host dimension), which covers only a fleet-wide dead resolver timer; `op=egress_gw_probe_fail`, which needs a probe that ran and returned `result=fail`; and the deferred heartbeat poller (#12190). A Vector, allowlist or journal break on ONE host has no independent detector until the poller exists. [Amendment 2026-11-06 (#12189): superseded by the amendment "the egress silence canary pair is retired; end state", for the canary named here.]

**Canary and decision rule.** A throwaway alert pair, `egress_gw_probe_silent_canary`, runs the production query against `egress-gw-probe-canary-absent` (derived with `replace()` from the production local, so there is one producer), reads the roster size, and must open an incident that never recovers. It proves non-zero delivery on an empty count for this query shape; it shares the production shape, so it cannot tell a silent fleet from an empty window and does not prove general evaluator health. Decision table (full text in `cron-egress-blocked.md`): canary fired and 1047829421 resolved by the alert (not by an actor; ASSUMED to read as `resolved_by` null, never observed) and stayed clear for 4 hours means delete the canary (tracker #12189); `canary=absent` with the canary alert live, unpaused and older than 20 minutes means the evaluator reads 0 for this shape, so keep the production alert armed and build the poller; `canary=absent` with the alert not live means the canary was deleted or never created (a hotfix, not an evaluator finding); an incident that stays open with rows on both hosts now means the poller, never a revert (a revert restores the shape that misfired). Any Better Stack write (a pause, a manual resolve, deleting the canary) needs the owner's per-command go-ahead. [Amendment 2026-11-06 (#12189): superseded by the amendment "the egress silence canary pair is retired; end state", which records the end state after the canary was retired.]

**Alert count.** 19 Logs alerts were live when read on 2026-11-05 (names and counts only; 18 managed here plus one hand-made). With the canary, 20 once applied; 19 after the canary is deleted. The free-tier cap is undocumented and the apply is refused if it is lower; the pre-decided response is a hotfix PR that removes the canary and proceeds to the poller. [Amendment 2026-11-06 (#12189): superseded by the amendment "the egress silence canary pair is retired; end state", which records the end state after the canary was retired.]

**Alternatives considered.**

- A feeder-fed heartbeat poller (the 2026-10-30 pattern) as the first move: rejected as the first move, kept as the fallback (#12190), because the canary answers the cheaper question first.
- Dropping `treat_as_zero`: rejected, a fully dark window must remain detectable.
- A time-bucketed rewrite of the query: rejected, it trades the stuck incident for false pages on windows with a single missing bucket.

**Enforcement.** `apps/web-platform/test/infra/egress-gw-alert.test.sh` pins the production canon whole, the canary derivation line, the canary's paging semantics, the production alert's name, windows and channels, a block-for-block equality of canary and production alerts (apart from name, exploration and cause) and of the two explorations (apart from name and SQL local), the production exploration's remaining attributes, the probe's name literals, the four `-target` lines and an exact count of four `egress_gw_probe_silent*` resources; `scripts/followthroughs/egress-gw-probe-silent-12180.sh` reads the incident and alert APIs and prints the verdict line: whoever merges runs it once at apply completion + 25 minutes, and once tracker #12189 is enrolled the daily sweeper is the backstop, so an evaluator-blind finding waits up to a day without that run. Residual, accepted: the metric compares a distinct-host COUNT to the roster size, so an extra or renamed emitter could mask a dead host. [Amendment 2026-11-06 (#12189): superseded by the amendment "the egress silence canary pair is retired; end state", which records the end state after the canary was retired.]

## Amendment 2026-11-06 (#12189, Ref #12180): the soak probe is floored at the apply and no longer gates on who resolved the anchor

A dated amendment, appended, not edited. The text above is unchanged; where it conflicts with this section, this section wins. Scope: the verdict logic of `scripts/followthroughs/egress-gw-probe-silent-12180.sh` and the facts it rests on. No alert, no Terraform resource and no sweeper behaviour changes.

**OBSERVED 2026-11-06 (read-only incident API; ids, names and timestamps only).** `resolved_by` is null on production-alert incident 1048111600 (the OLD alert shape; started 07:45Z, `resolved_at` 12:10Z, before the apply at 12:14Z to 12:17Z; that the null means the alert recovered it is inferred, not measured), and is "API" on incident 1047829421 (resolved through the API at 07:47:00.612Z, not by the alert). This supersedes the wording in the 2026-11-05 amendment that a null `resolved_by` on an auto-resolve was ASSUMED and never observed. It also supersedes that amendment's sentence that this change "has not yet shown that an incident of this alert can recover on its own", in one respect only: an incident of this alert did resolve while the alert was live, once, on the old shape. It does not show that the inverted shape recovers.

**Still NOT measured.** That the null is the evaluator's own recovery rather than another vendor path (so "auto-resolved" for 1048111600 is a reading of the null, not a vendor statement); that incidents of the inverted shape auto-resolve; whether the canary incident survives the deletion of its alert; why the canary incident started 64 s before its alert's `created_at`; and what bumps an alert's `updated_at` (inferred vendor churn about every five minutes, seen at 14:10Z, 14:15Z and 14:19Z, not a change marker, and never read by the probe).

**Decision.** The probe's first version failed in two ways that made exit 0 unreachable: it counted incident 1048111600 (old shape, before the apply) as a recurrence forever, and its pass path required the anchor to have been resolved by the alert, which it was not. The probe now (a) floors the recurrence check at a pinned apply time, `APPLY_FLOOR_EPOCH` = 2026-11-06T12:16:03Z (the canary alert's `created_at`, apply run 42216140017), counting a production incident other than the anchor as a recurrence when it started at or after that floor minus 300 s; (b) replaces its three age gates with one soak clock, `quiet_since` = the later of the floor and the latest resolve of any listed production incident, and passes only 4 h after it; (c) makes the anchor's resolve actor informational (printed as `anchor_resolved_by`, gating nothing); (d) treats an exact-name production incident that started before the floor and is still open as a block (exit 2 until 15300 s past `quiet_since`, then exit 5); and (e) makes the rows read verdict-bearing on the pass path: unreadable is exit 3, a roster host with no rows is exit 5. The verdict line keeps its first ten fields and appends `quiet_age_s` and `pre_floor_open_prod_incident`. Exit 1 stays unused.

**Cost of the pin, stated.** The floor is a stored value. A reshape of the production alert's evaluated query, `on_missing_data` or `query_period` that keeps `higher_than 0` is invisible to the live shape check, so a follow-up commit measured from that apply run must re-pin `APPLY_FLOOR_EPOCH` by hand. The pin may be later than the true change by up to about 1.6 minutes (the apply ran 12:14:26Z to 12:17:27Z and the canary incident started 64 s before its alert was created), which the 300 s slack covers, and earlier than it by up to about 83 s (an old-shape incident opening between about 383 s before the change, the slack plus that gap, and the change itself would read as a recurrence: a false exit 5, cleared by a hand close or a re-pin). A live canary incident or canary alert created earlier than the floor minus slack is exit 3 (the pin sits later than the canary by more than the slack: move the pin back, or delete and re-create the canary); that verdict is raised after the production-alert and recurrence findings so it never masks those two (it does precede the open-incident, soak and canary branches), and a forward re-pin made while the canary still exists trips it at every sweep, so that re-pin also needs the canary re-created. After a reshape of the production alert the re-pin is a follow-up commit measured from that apply run, because the reshape PR cannot know the apply time. A code-level detector that hashes the production alert block beside the pin is not built here; if the owner wants the pin enforced, it is a follow-up test.

**Exit 0 and the canary.** With the canary declared or live, a held soak returns exit 5 asking for the deletion (owner's go-ahead and the standalone `[ack-destroy]` line). The sweep after the deletion returns 0 only if the vendor keeps listing the canary incident, which is unverified. If the vendor drops the canary incident with its alert, the probe returns a distinct exit 5 (retired canary, close by hand citing the last sweep comment that read `canary=fired`) and never a pass. [Amendment 2026-11-06 (#12189): superseded by the amendment "the egress silence canary pair is retired; end state", which records the end state after the canary was retired.]

**Blind spot.** The incident walk stops at the page that carries the anchor, so a production incident older than the anchor's page is invisible to it (older ones on the anchor's own page of 50 are read). The vendor status filter that would close the gap is unverified, so the walk is unchanged.

**Accepted residuals (CTO ruling 2026-11-06, review round).** (1) A manual resolve of a still-open exact-name production incident that started before the floor moves `quiet_since` to the resolve time, so the probe passes 4 h later instead of blocking; the resolver is presumed owner-class (unverified), and a still-misfiring alert shows up again inside the 4 h window, as a new incident (a recurrence) or as the old one reopened (an open pre-floor incident), and either way blocks the pass. The null-versus-actor distinction is not trusted enough to gate on while `resolved_by` null is observed on one incident and the vendor's other resolve paths are unmeasured; if it is later measured null on several auto-resolved incidents of the new shape, project only a boolean (as the anchor read does), never the raw actor. (2) A recurrence is permanent by design: one production incident at or after the floor minus slack returns exit 5 at every sweep, resolved or not, until a human closes the tracker by hand or re-pins. (3) The rows evidence is a Vector-stamped `host_name` label: anyone holding the shared ingest token can claim a roster host name, and the probe cannot distinguish that from a real emitter. (4) The probe's roster default restates the host names behind `var.web_hosts` (the alert itself only compares a count); a probe-suite row derives the canonical names from `variables.tf` and fails when the default drifts, in the manner of the #6608 allowlist parity. **Superseded:** the 2026-11-05 decision rule's condition that the anchor was "resolved by the alert (not by an actor)" before the canary is deleted; the amendment above replaces it with the soak from the pinned floor.

## Amendment 2026-11-06 (#12189, Ref #12180): the egress silence canary pair is retired; end state

A dated amendment, appended, not edited. The text above is unchanged apart from the bracketed pointers on the sentences this section supersedes; where it conflicts with this section, this section wins. Scope: the throwaway `egress_gw_probe_silent_canary` alert and exploration, and the guards and documents that described them. The production alert, the fail alert, the deny-spike alert and the soak probe's code are unchanged.

**Why now.** The canary did its job. It opened its incident (mirror issue #12242) and was read as `canary=fired` on 2026-11-06 (tracker #12189, comment of 12:33Z). A read-only run of the soak probe at 2026-11-06T21:59Z, recorded on tracker #12189, returned `verdict=action_required` with `canary=fired`, `newer_prod_incident=0`, `prod_alert=ok`, rows on both roster hosts and `quiet_age_s=35020` (past the 4 h soak): every verification held and the only open ask was the pair's removal. The evaluator therefore delivers a non-zero value for the inverted query shape on an empty count, and the heartbeat poller (#12190) stays unbuilt. That is evidence about this query shape, not about general evaluator health, as the 2026-11-05 amendment already limited it.

**End state.** `betterstack-logs-alerts.tf` no longer declares the canary alert, its exploration or the derived SQL local. The Terraform-managed Logs alert count goes from 19 to 18; the live count goes from 20 to 19 (the 2026-11-05 live read of 19 included one hand-made alert). The per-merge apply destroys exactly the two canary resources: the two bare `-target` lines stay in `apply-web-platform-infra.yml` for this one apply (a bare target on an address with no configuration is what plans the delete), the census `INTENDED_DESTROYS` carries both addresses so the structure suite accepts the bare targets, and the merge commit carries a standalone `[ack-destroy]` line. Removing the two targets and the two census entries is the follow-up #12270, after the apply; the soak probe's transport extraction onto `scripts/lib/bearer-curl.sh` (retirement site 8) is deferred to #12271 so a refactor of the live verdict path does not ship in the same change as an irreversible destroy.

**Superseded pins.** Of the 2026-11-05 amendment's Enforcement list, these no longer exist: the canary derivation line, the canary's paging semantics, the block-for-block equality of the canary and production alerts and of the two explorations, the emitter scan for the canary identifier, the probe's `CANARY_NAME` / `CANARY_RESOURCE` equalities, the two canary `-target` pins, and the exact count of four `egress_gw_probe_silent*` resources. The exact count is now two (the production pair), which is what keeps a second pair from returning under any label. The census floors, the ceiling suite's exact block count and the send-failed mutation anchor all move 19 to 18, each re-derived from a run. The window in which the two bare targets are honoured is held by the census (a base-declared deletion counts only while its root still targets it bare) and by the structure suite's apply-parity check, which reads `INTENDED_DESTROYS`.

**Decision table retired.** The 2026-11-05 amendment's canary decision table no longer applies once the pair is gone. What remains is the soak probe's own verdict logic, unchanged, and the production alert's rule: an incident that stays open with rows on both hosts means the poller (#12190), never a revert.

**Unverified after the deletion.** Two facts depend on vendor behavior that nothing in this repository measures; both are written once in the runbook section `Egress gateway (Better Stack alerts)` of `cron-egress-blocked.md` and not restated here. (A) Whether the vendor keeps listing the canary incident after its alert is deleted: if it does, the probe can reach exit 0; if not, it returns the distinct retired exit 5 and the tracker is closed by hand. (B) Whether mirror issue #12242 closes by itself, which happens only when the incident leaves the vendor's open list. Neither is closed by hand from a session, and any Better Stack write needs the owner's per-command go-ahead.

## Amendment 2026-11-07 (#12167, epic #8211): three session-relay probe Logs alerts

A dated amendment, appended, not edited. The text above is unchanged. #12167 adds `relay_listener_down`, `relay_probe_silent` and `relay_peer_probe_failed` to `betterstack-logs-alerts.tf`, which takes the Terraform-managed Logs alert count to 21 in the tree (the `egress_gw_probe_silent_canary` pair was retired by #12189). The free-tier cap is still undocumented; a refusal on count at the merge apply would be the measurement.

- **Signal classes.** `relay_listener_down` is a per-bucket count graded on one field of an app-container pino line (`relay_probe proxy_state=<X>`, X other than `listening`), with a sustained-window threshold (`higher_than 3` over 300 s: four or more of about five per-minute rows). `relay_probe_silent` is a host-attributed silence alarm, `egress_gw_probe_silent`'s missing-host scalar (roster size minus DISTINCT `host_name`, `higher_than 0`, 600 s). `relay_peer_probe_failed` is the `bwrap_probe_rollback` class over a deploy-time `ci-deploy` journal line (`relay_peer_probe peer=<ip> result=<refused|timeout|tls|denied>`), first occurrence pages, `result=ok` and `skipped=` excluded by construction.
- **Why no sibling covers them.** The relay's bind was unprovable off-host (the info-level bind line does not reach Better Stack and web-2 has no SSH ingress); the line is the only evidence.
- **Row shape is measured.** The relay line is an app-container pino row (`CONTAINER_NAME = 'soleur-web-platform'`, sentence in `message.msg`), the shape the sandbox alerts read, and the peer row is a plain-string `message`. Both were live-probed read-only on 2026-11-07, after the release deploy, with rows from both hosts (the PR as first opened did not touch live state; the review did the probe).
- **Residuals.** The listener count sums across hosts, so two hosts with two transient rows each also page. The silence shape rides `egress_gw_probe_silent`'s open evaluator question (#12190) and has no canary pair. The peer alert can page on a rolling deploy while the peer's container is mid-swap (the runbook says to re-read the row after the peer's own deploy).
- **Enforcement.** `apps/web-platform/test/infra/relay-probe-alerts.test.sh` reads the needles from the two emitters, compares each flattened predicate whole, pins the windows, channels and all six `-target=` lines, and carries its mutation rows; `betterstack-alert-structure.test.sh`, `logs-alert-query-period-ceiling.test.sh` and the exploration count in `betterstack-send-failed-alert-mutation.test.sh` moved with the count. Runbook: `betterstack-log-query.md`, "Session relay probe alerts (#12167)".

[Amendment 2026-11-07 (#12270): the statements that the two bare targets and census entries stay until #12270, and its "Unverified after the deletion" paragraph, in the amendment titled "the egress silence canary pair is retired; end state", are superseded by the amendment titled "the kept canary targets and census entries are removed; the window is closed"]

[Amendment 2026-11-07 (#12270): the "Exit 0 and the canary" paragraph and the "Still NOT measured" paragraph (about the canary incident surviving the deletion of its alert) in the amendment titled "the soak probe is floored at the apply and no longer gates on who resolved the anchor" are superseded by the same amendment]

## Amendment 2026-11-07 (#12270, Ref #12189): the kept canary targets and census entries are removed; the window is closed

A dated amendment, appended, not edited. The text above is unchanged apart from the bracketed pointer on the sentences this section supersedes; where it conflicts with this section, this section wins. Scope: the two bare `-target` lines and the two census `INTENDED_DESTROYS` entries that the 2026-11-06 amendment titled "the egress silence canary pair is retired; end state" kept for one apply.

**What happened.** Apply run 42369320061 destroyed the canary alert and its exploration (`2 destroyed`). #12270 then removed, in one change, the two `-target` lines from `apply-web-platform-infra.yml` and the two entries from `INTENDED_DESTROYS` in `tests/scripts/test-infra-privileged-tier-census.sh`. Removing either alone is not a supported state: leaving the entries behind reds the probe's derived referrer set, and leaving the targets without their entries reds the structure suite's stray-target check.

**No destroy, no ack.** With the destroys applied, the removal is expected to plan no destroy, and no commit of this change carries `[ack-destroy]`. The destroy guard still fails closed on any destroy, so a surprise would halt the apply and not run it. The post-merge apply is the check; the #11785 precedent is cited in the runbook.

**What did not move.** This change moves no alert, exploration or census count (the Terraform-managed Logs alert count is whatever it is at the merge base: 18 when this change was branched, 21 after #12167 added three), and the structure floors, the ceiling suite's block count, the send-failed anchor and the egress suite's counts are unchanged, each re-run and compared. The probe's code and `APPLY_FLOOR_EPOCH` are untouched (its STATUS comment line is the only edit). The probe test's derived referrer set went from seven files to five (the apply workflow and the census left it) and `MIN_ASSERTIONS` from 429 to 427, derived from the printed total after the set was final. The structure suite's apply-parity check now reads an empty tolerance list, which is its legitimate end state (as after #11672), and it still turns red on any bare `-target=logtail_*` line that names no declared resource.

**Observed, not assumed.** Both unverified facts of the 2026-11-06 amendment titled "the egress silence canary pair is retired; end state" resolved, and the runbook section `Egress gateway (Better Stack alerts)` of `cron-egress-blocked.md` owns the observations (the read recorded on tracker #12189, and the mirror issue closing itself), so they are not restated here. Remaining open items, by number only: #12271 (the probe's transport extraction) and tracker #12189, which closes through the follow-through sweeper.

## Amendment 2026-11-13 (#10538): the twenty-second Logs alert, a serving host with an empty registry

A dated amendment, appended, not edited. The text above is unchanged. #10538 (remedy (c): the dedicated Inngest host's `--sdk-url` becomes the public serve URL, ADR-100 Decision 1 as amended) adds `inngest_registry_empty` (`soleur-inngest-registry-empty-prd`) to `betterstack-logs-alerts.tf`, which takes the Terraform-managed Logs alert count from 21 to **22** in the tree (re-derive if another alert lands first). The free-tier cap is still undocumented; a refusal on count at the merge apply would be the measurement, and the alert is then fixed in a forward PR after the rest of the apply's state is read.

- **Signal class.** A per-bucket count over the existing hourly `SOLEUR_INNGEST_SERVER_PROBE` row (`threshold`, `higher_than 0`, check 300 s, query 900 s, recovery 7200 s, `treat_as_zero`, email and push). It fires on a `host_role=dedicated` row that is serving (`server_active=active`, `http_code=200`), past an uptime floor (`uptime_s` above 900), and whose `registry_fns` is NOT a positive integer. The positive-integer test is negated over the field, so a missing or renamed field fires. One probe pages, not three: three hourly rows need about 3 h of lookback and new alerts stay at or under 900 s (CTO ruling 2026-11-13).
- **Dual channel.** Both legs of the ADR-218 dual-channel convention: leg A the journald row pinned to the probe's own emitter (`SYSLOG_IDENTIFIER = 'inngest-server-probe'`, marker at message position 1), leg B the vector-down phone-home envelope (`shipper`, `stage`) with the field tests on `detail`. Unlike `inngest_luks_wrong_volume` it has no `detail = ''` disjunct (a fieldless or not-serving row belongs to the probe heartbeat) and no volume reference (ADR-282: no second merge-apply path to the sole-copy LUKS volume).
- **Novel construct.** `toUInt64OrZero(extract(...))` had no precedent in this file; the live counts recorded in the resource comment (2026-11-13: predicate 0, positive control 14, population 16 over 24 h) are the parse proof.
- **Residual.** It does not see a stale non-zero registry (the registry persists in Postgres across a replace); the follow-up #12742 adds a sync-evidence probe field before the owner's `inngest-host-replace`.
- **Enforcement.** `apps/web-platform/test/infra/inngest-registry-empty-alert.test.sh` (canonical SQL equality from needles derived from the probe's emit line, the no-volume-reference row, parameters, both `-target=` lines, mutation rows); the census floors of `betterstack-alert-structure.test.sh`, the block count of `logs-alert-query-period-ceiling.test.sh`, the exploration count in `betterstack-send-failed-alert-mutation.test.sh` and the push-probe `TARGETS` of `plugins/soleur/scripts/inngest-alerts-push-probe.ts` (six to seven) moved with it. Runbook: `inngest-server.md`, "Registry-empty alert (#10538)"; standing-alarm row in `betterstack-log-query.md`.

## Amendment 2026-11-17 (#12726): the flip-silence alert reports a missing count

A dated amendment, appended, not edited. The text above is unchanged apart from one bracketed status pointer on the scope sentence of the 2026-11-05 (#12180) amendment. Scope: `inngest_cutover_flip_silent` and its throwaway canary pair. The 2026-11-05 scope, sub-900 s host-roster absence alerts on a multiplexed source, already covers this alert: its roster is one pinned host on the prd Vector source.

- **Evidence (read only, 2026-11-17).** Incident 1051496324 on `soleur-inngest-cutover-flip-silent-prd` (mirror #12726) was born at the first evaluation after the re-arm applied at 2026-11-13T00:01:47Z (run 43333522781), back-dated to 2026-11-12T23:45:00Z, and read `Current value: 0` under `lower_than 1` for five days. Over the same period the source held 11 to 12 object rows from `soleur-inngest-prd` in every hour, the largest gap between consecutive object rows since 2026-11-12 17:10Z was 370 s against a 900 s window, and the alert's own SQL replayed on four 900 s windows returned 3, 2, 2 and 3. It is at least the fourth `lower_than` silence-alert incident in this account opened on healthy data (`luks_monitor_host_timer_dark`'s 1023423999 under #11048, which read `Current value: 0` through 33 nights of passing rows, the 2026-10-30 amendment; 1045365287 on this same alert under #11869; egress 1047829421 under #12180; and this one); `claude_cost_capture_dark`'s 1020832712 (#11049) shares the class but was not measured. Egress 1031046761 stayed open 24 days (began 2026-10-12 as a true positive; rows measured arriving 2026-11-02; resolved 2026-11-05) (#12180). The mechanism stays INFERRED, as the 2026-11-05 amendment records: neither the incident nor the alert object carries an evaluated value.
- **The rule, applied.** The value is the host-count canon with a roster of one, `greatest(toInt64(1) - toInt64(count(DISTINCT host_name)), 0)`, over the object-typed rows from the production host, with no `GROUP BY` (a fully dark window reads 1). The alert pages on `higher_than 0` and keeps `treat_as_zero`. The value expression is the `egress_gw_probe_silent_sql` form with the roster constant 1, the only inverted form whose canary fired; `relay_probe_silent` uses another form with no canary of its own.
- **Convention.** Each absence alert's own guard pins its `operator = "higher_than"`, `value = 0` and `on_missing_data = "treat_as_zero"`. There is no family-wide pin: the structure suite's header contract keeps attribute value pins in per-alert guards, and the evidence covers silence alerts only.
- **Residual.** The false-silence direction of the 2026-11-05 amendment applies: an evaluator error or timeout reads 0 and is quiet. Compensating controls: the canary while it lives; the LUKS key-probe deadman (about 26 h) [Note 2026-12-01: up to about 29 h after the last row] for a flip unit that fails before its first emit and for a silent key probe, but not for a Vector-only outage (its feeder also counts the phone-home leg, which bypasses Vector) and unverified for the boot-time flip-file write abort; the server-probe heartbeat for a dark host; and the heartbeat poller (#12190) as the fallback. After the canary's retirement the evaluator-error residual has no positive control. Partial visibility or lag of rows in the evaluator's window is still not excluded; under this shape it would show as a new incident on healthy data.
- **Canary.** `inngest_cutover_flip_silent_canary` runs the production query with only the host pin swapped, by one `replace()` of the production local, to a host no machine has, so it is expected to read 1 and to stay open (a prediction until the apply +25 min tracker read measures it). Its shape differs from the proven egress canon in three ways at once (the tag `IN`, the host pin, `JSONType`), so an absent canary cannot say which one the evaluator fails on. Decision rule: a canary that has no incident while its alert is live, unpaused and older than 20 minutes means the egress rule: keep the production alert armed in the inverted shape, build the poller (#12190) next, and name the LUKS deadman as the interim control. Never a revert, never a guessed predicate. Planned retirement (CTO F2 amended 2026-11-18, tracker #12878): the canary-removal PR opens at the first of (i) the first tracker read at or after apply +4 h showing the canary incident exists (it fired), (ii) the +25 min read showing the canary absent while its alert has been live and unpaused for more than 20 minutes (the decision rule above), (iii) apply +24 h, whatever the read shows. No production incident since the apply floor, 1051496324 resolved, the production alert unpaused at `higher_than 0` and object rows present gate closing #12726 and #12878, not the removal; a canary incident that recovered is a finding for #12190 that blocks closing #12726, not the retirement. That PR keeps the two canary `-target` lines for its own destroying apply, as the egress retirement did (#12268, then #12306), and adds no amendment. [Status 2026-11-30 (PR 13218, tracker #12878): PR 12865 added it and run 44427650696 (push of PR 12704) first applied it: its Terraform apply step succeeded 2026-11-19T00:17:32Z-00:17:37Z, and the run went red later, at the deploy-status probe. The vendor alert `created_at` is 2026-11-19T00:17:34Z; incident 1054716397 `started_at` 2026-11-19T00:14:59Z precedes it (cause unmeasured, consistent with window back-dating). The incident was still open, `resolved_at` null, at the one read on 2026-11-30. That the evaluator delivered a non-zero value for this predicate is an inference; the discriminating control is the production alert, inverted in the same apply, which had opened no incident at the one read on 2026-11-30. One incident does not show continued evaluation. PR 13218 removed the pair from the config, keeping its two `-target` lines until the cleanup PR. The retirement record is the silence-alert bullet of `inngest-server.md`.]
- **Recurrence.** An open incident with rows arriving means the poller (#12190), never a revert. Whether the in-place update clears 1051496324 is unverified vendor behaviour; a resolve is a Better Stack write that needs the owner's per-command go-ahead.
- **Alert count.** 23 Terraform-managed Logs alerts with the canary pair (22 at the merge base), 22 again after its retirement. The free-tier cap is still undocumented; a refusal at the merge apply is answered by a hotfix PR that removes the canary. [Status 2026-11-30 (PR 13218): the canary is out of the config; re-derived, the tree holds 23 managed alerts (22 here plus `sandbox_network_degraded`, the 2026-11-18 amendment below).]
- **Enforcement.** `apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh` pins the canon whole and its value expression, roster literal and no-`GROUP BY` separately, the pinned triple on both alerts, the whole `replace()` line with its search text read from `inngest-bootstrap.sh`, the host appearing once in the predicate, the consumer counts of both locals, the canary host appearing nowhere else under `apps/web-platform/infra/`, the byte-0 CANARY warning, the name literals, the canary-to-production block equality, an exact count of four `inngest_cutover_flip_silent*` resources and the four `-target` lines, with a mutation row per pin. The census floors of `betterstack-alert-structure.test.sh`, the block count of `logs-alert-query-period-ceiling.test.sh` and the exploration count in `betterstack-send-failed-alert-mutation.test.sh` moved with the canary, each re-derived from a run; the host-mask mutation row of `egress-gw-alert.test.sh` is now scoped to the egress local, because the flip local carries the `egress_gw_probe_silent_sql` form with the roster constant 1 and so the same inner host count. The flip guard restricts the alerts file to an HCL subset the shared lexer (`tests/scripts/lib/hcl-effective-text.sh`) models exactly (rows S1-S5: no `/*`; one-line interpolations with no quote, comment or heredoc opener; canonical heredoc openers only, none in a flip block; canonical resource headers; non-ASCII only on comments and one-line strings), so its effective view is Terraform's; each pinned key must also hold exactly once in the raw text, the raw and the depth-cut blocks must span the same lines, each flip SQL local must be defined once, in the alerts file only, and the predicate must be plain ASCII (review rounds 1-3). The lexer's `${ }` depth gap stays open for its other consumers (#12917). Runbooks: `inngest-server.md` ("Silence alert (#11820)") and the standing-alarm bullet in `betterstack-log-query.md`. [Status 2026-12-01 (PR 13218): the canary-only pins named here (the pinned triple on the canary, the `replace()` line, the canary host scan, the byte-0 CANARY warning, the block equality and the canary `-target` lines) left the suite with the pair; the production pins remain in the suite.]

## Amendment 2026-11-18 (#12585): the twenty-fourth Logs alert, granted-but-degraded sandboxed egress

A dated amendment, appended, not edited. #12585 adds `sandbox_network_degraded` (`soleur-sandbox-network-degraded-prd`) to `betterstack-logs-alerts.tf`, which takes the Terraform-managed Logs alert count to **24** in the tree with the #12726 canary pair present (23 after its retirement; re-derived at the merge with main, where #12726 landed first; the ceiling suite's `EXPECT_BLOCKS` and the send-failed exploration anchor move with it). [Status 2026-11-30 (PR 13218): the canary pair is out of the config, which takes the managed count from 24 to **23**, re-derived from a run; the live count follows at that PR's destroying apply.] The free-tier cap is still undocumented; a refusal on count at the merge apply would be the measurement, and the alert is then fixed in a forward PR.
