---
title: "ADR-031 — Sentry alert and cron monitor configuration as IaC"
status: accepted
date: 2026-05-15
plan: knowledge-base/project/plans/archive/20261013-014038-2026-05-15-feat-sentry-monitors-alerts-adapt-plan.md
spec: knowledge-base/project/specs/archive/20261013-014038-feat-sentry-monitors-alerts-adapt/spec.md
brainstorm: knowledge-base/project/brainstorms/archive/20261013-014038-2026-05-15-sentry-monitors-alerts-adaptation-brainstorm.md
issue: 3814
supersedes: none
related:
  - ADR-026-pii-gate-as-plan-work-phase-skill-with-diff-hook.md
  - ADR-029-rename-at-boundary-userid-pseudonymisation.md
  - ADR-030-multi-tenant-deploy-substrate.md
---

# ADR-031 — Sentry alert and cron monitor configuration as IaC

## Status

Accepted (2026-05-15).

## Context

Sentry split "Alerts" into **Monitors** (detection) and **Alerts** (routing) in
2026. Vendor's "no action required" advisory is rejected because:

1. **Auto-migration risk.** A pre-2026 Metric Alert and its routing rule may
   have decoupled, leaving threshold breaches with no paging path. Brand-survival
   threshold is `single-user incident` per the plan's User-Brand Impact section.
2. **Article 30 inventory drift.** New monitor classes (log-condition,
   custom-metric, span-attribute) push past the existing PA8 §(c) inventory
   unless explicitly enumerated and carved out.
3. **Scheduled-workflow detection gap.** 35 scheduled GitHub Actions workflows
   currently have zero "did this run?" detection. #3236 enumerates 5
   secret-touching workflows whose silent failure breaches the threshold.

The starting point is `apps/web-platform/scripts/configure-sentry-alerts.sh`
(176 lines, idempotent, env-var-driven) — a hand-rolled REST upserter for the
4 auth observability issue-alert rules. The script works but cannot model the
new monitor types and offers no drift detection for the rules it manages.

## Cluster / Host Glossary

Sentry's EU footprint splits along **three orthogonal routing axes** — URL slug
(which dashboard / API subdomain you reach), database cluster (which physical
EU ingest cluster serves DSN POSTs), and token-membership scope (which orgs an
`SENTRY_AUTH_TOKEN` can read or write). Conflating any two — most pointedly,
assuming `<org-slug>.sentry.io/api/0/organizations/<slug>/` returning 401 means
"the slug names an unowned third-party org" rather than "the token's membership
scope does not include this slug" — was the root inference failure that drove
the 2026-03-28 → 2026-05-16 ingest routing confusion documented in PIR
`knowledge-base/engineering/operations/post-mortems/sentry-phantom-ingest-destination-unreachable-postmortem.md`
(see Phase 9 Gate-3b correction; both `jikigai` and `jikigai-eu` orgs were
operator-owned EU-database orgs throughout, per Sentry support replies
2026-05-19, and the duplicate `jikigai` org was canceled vendor-side on
2026-05-21). All future Sentry-touching work in this repo MUST reference this
glossary by name when choosing a host AND verify token-membership scope before
inferring ownership from any HTTP status.

| Host class      | Hostname(s)                                         | Serves                                                                                                                       | Does NOT serve                                                                            |
|-----------------|-----------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------------------------|
| **Ingest**      | `o<id>.ingest.de.sentry.io`, `o<id>.ingest.us.sentry.io` | DSN POSTs (`/api/<project_id>/store/`, `/api/<project_id>/envelope/`); cron-checkin beacons (CSP report-uri POSTs until the release that carries #14616) | Settings UI; REST API; dashboard. Path-only POST sinks — no GET/PUT semantics.            |
| **Dashboard**   | `sentry.io`, `<org-slug>.sentry.io`, `eu.sentry.io` | Web UI: org settings, project settings, alerts, monitors, issue triage. **EU-region dashboard host is `eu.sentry.io`** (NOT `de.sentry.io`). | Ingest POSTs (event upload goes to `*.ingest.*.sentry.io`).                               |
| **API**         | `<org-slug>.sentry.io/api/0/...` (org-scoped), `eu.sentry.io/api/0/...` (region-wide / slug-less only), `us.sentry.io/api/0/...`, `sentry.io/api/0/...` (legacy global) | REST API: `/organizations/{slug}/`, `/projects/{org}/{project}/`, `/releases/`, `/users/me/`. **Org-scoped paths (`/organizations/<slug>/`, `/projects/<slug>/...`) MUST use the org-subdomain `<org-slug>.sentry.io/api/`** — see learning `2026-05-17-sentry-eu-region-host-rewrites-slugs-with-eu-suffix.md`. The `eu.sentry.io/api/` regional host silently rewrites slugs ending in `-eu` to the literal `eu` org via an `activeorg`-cookie hijack (302 → 401 cascade). Use it ONLY for slug-less endpoints (`/users/me/`, `/auth/*`). The bare `sentry.io/api/0/...` host is the legacy global API surface still probe-looped by `apps/web-platform/scripts/sentry-monitors-audit.sh` as a fall-through. | Event ingest (path-disjoint from `/api/<project_id>/store/`).                             |

**Implications for Terraform + audit tooling:**

- **Provider `base_url`** in `apps/web-platform/infra/sentry/main.tf` for EU
  region MUST be `https://<org-slug>.sentry.io/api/` (the org-subdomain) — NOT
  `https://eu.sentry.io/api/`. The regional host's slug-rewrite bug (see API
  row above + learning `2026-05-17-sentry-eu-region-host-rewrites-slugs-with-eu-suffix.md`)
  silently 401s every Terraform read/write for orgs whose slug ends in `-eu`.
  Setting it to `https://de.sentry.io/api/` produces silent 404s (ingest-only
  host has no `/api/0/...` surface). The org-subdomain is the only base_url
  shape that works for slug-scoped operations regardless of org slug.

> **Corrected 2026-09-03 (#7481).** The "`de.sentry.io` is ingest-only / 404s on `/api/`"
> reason stated above is FALSE as written: measured, `de.sentry.io` returns HTTP **200** on
> `/api/0/organizations/jikigai-eu/events/` and on `/projects/`, and
> `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` reads that host in production.
> The RECOMMENDATION is unaffected and still stands — it rests on the `-eu` slug-rewrite
> finding, which this correction does not touch. Only the parenthetical justification was
> wrong. Appended rather than edited in place: this is a dated record.

  **Transition note (2026-05-16, updated 2026-05-17 for the slug-rewrite
  finding, updated 2026-05-21 for the token-scope correction):**
  `apps/web-platform/infra/sentry/main.tf` now uses
  `"https://${var.sentry_org}.sentry.io/api/"` (org-subdomain pattern) under
  `var.sentry_region == "de"`, landed by PR-β #3945 atomic with the tfstate
  drop + serial re-import sequence. The `de.sentry.io` and `eu.sentry.io`
  regional hosts are reserved for slug-less endpoints (`/users/me/`, `/auth/*`)
  per the API row above.

- **Audit script `api_host`** (`apps/web-platform/scripts/sentry-monitors-audit.sh`)
  region-probe loop MUST include `eu.sentry.io` (and prefer it over `sentry.io`
  for EU-resident orgs) — `de.sentry.io` will return 404 for every API call.
- **Operator-minted user tokens** are created via the dashboard host
  (`https://eu.sentry.io/settings/account/api/auth-tokens/`), not the ingest host.
- **DSN cluster substring** in `NEXT_PUBLIC_SENTRY_DSN` (e.g.
  `https://<key>@o<id>.ingest.de.sentry.io/<project_id>`) is the authoritative
  residency signal (per learning `2026-05-15-sentry-dsn-cluster-substring-authoritative-residency.md`)
  — it identifies the **ingest** cluster, which on the EU footprint is `de`-prefixed
  even though the controlling org's API + dashboard live at `eu.sentry.io`. This
  asymmetry is the glossary's reason for existing.

## Decision

<!-- lint-infra-ignore start: the scope list below RECORDS the 2026-05-15 decision (a one-time `terraform import` of 4 pre-existing rules, executed then, never re-run) — it is a historical record, not a prescribed operator step. All Sentry Terraform execution is CI-driven and no-SSH: apply-sentry-infra.yml plans the full root on push-to-main (#6589), and since #6589 there is no human-run path at all. Wrapped so amending this ADR does not trip lint-infra-no-human-steps on pre-existing prose; same rationale as ADR-030:144 (#6407). -->

Adopt Sentry as Infrastructure-as-Code via the `jianyuan/terraform-provider-sentry`
provider, scoped to:

- **Import** the 4 existing `auth-*` issue-alert rules into Terraform state
  using `terraform import` — names match `configure-sentry-alerts.sh`
  byte-for-byte to preserve operator dashboard queries.
- **Create** 8 net-new `sentry_cron_monitor` resources, one per scoped
  scheduled workflow currently on a `schedule:` block, with vendor-hosted
  heartbeat via the existing Sentry trust boundary (closes #3236). The
  plan originally enumerated 9; `scheduled-cf-token-expiry-check` is
  deferred (manual-dispatch only) and gets a 9th resource when its
  schedule re-lands.
- **Defer** migration from `sentry_issue_alert` (deprecated in v0.15-beta) to
  the new unified `sentry_alert` resource until provider GA.
  **Amendment (2026-05-29, #4610):** re-confirmed at v0.15.0-beta2 — `sentry_alert`
  is monitor-bound (`monitor_ids` + `trigger_conditions` both required, no `project`
  attr), so the 4 project-wide auth frequency rules cannot migrate without dropping
  live paging; defer stands until stable v0.15.0. Deprecation warning is documented
  as accepted in `issue-alerts.tf`. Evidence: plan `2026-05-29-refactor-sentry-issue-alert-to-sentry-alert-migration-plan.md`.
  **Amendment (2026-07-17, #6636):** re-confirmed at stable `v0.15.4` — the
  `monitor_ids` blocker persists, so the defer stands. Re-evaluation criterion
  updated from "on first stable" (now satisfied) to "when the `sentry_project_error_monitor`
  / `sentry_project_issue_stream_monitor` data sources are confirmed to let a
  project-wide frequency rule bind + fire faithfully". See Amendment 2026-07-17 (#6636) below.
- **Defer** enabling new monitor classes (log-condition, custom-metric) until
  `apps/web-platform/server/sentry-scrub.ts` is extended to cover their event
  channels — enforced by Phase 6 GDPR-gate + AC9.

<!-- lint-infra-ignore end -->

### Provider source

`jianyuan/sentry` v0.15.4 (bumped from v0.15.0-beta2 under #6636 — see
Amendment 2026-07-17). The competing `getsentry/sentry` is a stale fork (last
push 2024-06-24). Pinned to the exact stable version; the "re-evaluate on first
stable" note is now resolved (0.15.x GA'd). **If the PR sits open for >2 weeks,
re-run Phase 0.1 of the plan** before merge.

### Per-app root

New Terraform root at `apps/web-platform/infra/sentry/`, sibling to the main
`apps/web-platform/infra/` root. Same R2 backend bucket, distinct state key
`web-platform/sentry/terraform.tfstate`. `use_lockfile = false` per R2's lack
of S3 conditional writes — same posture as the main root.

### Authentication / secret-store divergence

Sentry secrets stay in **GitHub repository secrets**, not Doppler:

- `SENTRY_IAC_AUTH_TOKEN` — provider auth, used by `terraform plan|apply` in
  `.github/workflows/apply-sentry-infra.yml`. The env var exposed to the
  terraform provider inside the workflow step is still named `SENTRY_AUTH_TOKEN`
  (the canonical Sentry provider env var); only the GitHub-secret-name has
  changed to make the IaC-specific role explicit and to permit independent
  rotation from the runtime `web-platform-ci` integration.
- `SENTRY_INGEST_DOMAIN`, `SENTRY_PROJECT_ID`, `SENTRY_PUBLIC_KEY` —
  DSN-derived (see plan Phase 0.8), consumed by the per-workflow check-in
  steps. Not read by Terraform.

This diverges from spec TR2 (which assumed Doppler). Rationale: keeping the
Sentry vendor's existing wiring contract uniform with the GitHub-Actions
runtime where the workflows execute reduces moving parts. R2 backend creds
remain in Doppler `prd_terraform` per the existing pattern in
`scheduled-terraform-drift.yml:54-65`.

> **Superseded 2026-09-24 (#6612):** that line citation no longer points at the pattern. It is
> the "Extract backend credentials" step of `scheduled-terraform-drift.yml`.

**Why a dedicated Internal Integration, not the runtime `web-platform-ci`
token, and not an Org Auth Token (revised 2026-05-19):**

- The runtime `web-platform-ci` token covers `org:read`, `project:read`,
  `project:write`, `project:releases`, `org:ci` — wider than read-only but
  narrower than IaC needs. It lacks `alerts:write` for `sentry_issue_alert`
  rules, and reusing it for IaC would couple two distinct lifecycles
  (runtime check-ins + ad-hoc IaC applies) onto a single auth secret,
  defeating independent rotation.
- Sentry **Org Auth Tokens** have been narrowed to a single available scope
  (`org:ci` — source-map upload + release creation + code mappings); they
  no longer carry sufficient permission for project/alert/monitor
  resources. Path (c) in the 2026-05-19 triad re-spawn is empirically
  dead. Falsified at `knowledge-base/legal/audits/2026-05-19-sentry-token-scope-probe-divergence.md`
  Appendix B.
- Therefore the IaC token is provisioned as a **dedicated Internal
  Integration** named `iac-terraform-prd` on `jikigai-eu`, with permission
  set: Project=Admin, Issue & Event=Read, Organization=Read,
  Alerts=Read & Write, CI=checked, everything else No Access. This yields
  `auth.scopes = [alerts:read, alerts:write, event:read, org:read,
  project:admin, project:read, project:write]` — least-privilege for IaC
  while keeping `monitor:*` derivable via the `project:write` umbrella.
- Integration creation logs to the Organization Audit Log
  (`sentry-app.add`), providing §5(2) evidence of who provisioned the IaC
  identity — a property Personal Tokens do not have.

### Local-token source for operator runs

GitHub Actions exposes secret VALUES only inside workflow steps. For local
execution (Phase 2.1 audit, Phase 5 import), the operator can fetch the
same `SENTRY_IAC_AUTH_TOKEN` value from Doppler `soleur/prd` (where it is
mirrored for runtime introspection convenience), or mint a separate
personal token from
`https://jikigai-eu.sentry.io/settings/account/api/auth-tokens/` with
scope `project:read` + `monitor:read` (audit) and `project:write`
(import). Operator-personal tokens are never committed.

### DE region support

The Sentry EU API + dashboard live at `eu.sentry.io`; `de.sentry.io` is an
**ingest-only** host that does not serve API or settings UI (audit/import
calls return 404).

> **Corrected 2026-09-03 (#7481).** The parenthetical is false as written. Measured:
> `de.sentry.io` returns HTTP **200** on `/api/0/organizations/jikigai-eu/events/` and
> `/api/0/organizations/jikigai-eu/projects/`, and
> `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` reads that host in
> production. This entry is the DEFINITIONAL site the other two statements of the claim
> in this ADR point at, so the correction is recorded once, here. What survives
> unchanged is the recommendation: the org-subdomain is required because `eu.sentry.io`
> rewrites `-eu`-suffixed slugs, which this correction does not touch.
 The canonical EU API base_url is therefore
`https://<org-slug>.sentry.io/api/` — set on the Terraform provider config in
`apps/web-platform/infra/sentry/main.tf`, which reads
`base_url = "https://${var.sentry_org}.sentry.io/api/"`.

> **Corrected 2026-09-10 (#7997).** This sentence previously named
> `https://eu.sentry.io/api/`. That contradicted both the `Cluster / Host
> Glossary` MUST above it and the Terraform it claims to describe: the regional
> host rewrites slugs ending in `-eu`, so it is wrong for every slug-scoped
> path, which is the whole reason the glossary requires the org subdomain.
> One credentialed call in this repo is deliberately slug-LESS and therefore
> works against the regional hosts: the `/users/me/` region-discovery probe in
> `apps/web-platform/scripts/sentry-monitors-audit.sh`. It is the only one, and
> it is why that script's candidate set is wider than the org subdomain alone.
See `Cluster / Host Glossary` above for the full host-class split and the
Sentry-residency cascade learning at
`knowledge-base/project/learnings/2026-05-16-brainstorm-premise-cascade-and-playwright-handoff-discipline.md`
for the failure mode this prose corrects.

### Auto-apply on push-to-main (cron + uptime monitors)

`.github/workflows/apply-sentry-infra.yml` fires on push to `main` when
`apps/web-platform/infra/sentry/cron-monitors.tf` changes. It runs
`terraform apply -target=sentry_cron_monitor.* -auto-approve` so the 8
monitors exist within ~2 minutes of merge, closing the window where check-in
curls would 404. Issue-alert resources stay import-only post-merge per AC13.

**Amendment (2026-05-29, #4585):** the auto-apply scope now also includes the
4 `sentry_uptime_monitor.*` resources (`uptime-monitors.tf`), previously
operator-applied. The workflow uses the **saved-plan shape**
(`terraform plan -target=... -out=tfplan` → destroy-guard on
`terraform show -json tfplan` → `terraform apply tfplan`), not the inline
`-apply -target` form described above — the `-target=` allow-list lives in the
plan step only, and apply consumes the saved `tfplan` so plan-targets ==
apply-targets. `sentry_uptime_monitor` exposes zero array-of-blocks (all
attrs scalar; `assertion_json` is a function-built string), so the
destroy-guard's `nested_deletes: 0` posture stays correct without a per-type
jq clause. `sentry_issue_alert.*` remains import-only.

**Amendment (2026-05-30, #4656):** two BYOK Art. 33 hardening notes.
(1) `sentry_issue_alert.byok_art_33_breach` now uses `action_match = "any"` over
three event-lifecycle conditions (`first_seen_event` + `reappeared_event` +
`regression_event`) — the **only** rule in `issue-alerts.tf` using `"any"` (the
6 others use `"all"`); required because the three lifecycle states are
mutually-exclusive, so `"all"` would be unsatisfiable. (2) A read-only
post-apply liveness control (`apps/web-platform/scripts/assert-byok-rules-exist.sh`)
asserts both BYOK rules exist in Sentry by name after every apply, fail-closed.
It is deliberately existence-by-name (not filter-shape): the filters are
TF-owned and re-asserted on each apply, so a post-apply existence check is the
minimal sufficient signal for the apply-time mis-wire failure mode.

**Amendment (2026-06-03, #4849):** a third apply-created issue-alert rule,
`sentry_issue_alert.chat_message_save_failure`, joins the auto-apply `-target`
set. It is the chat write-absence liveness alert — pages on any
interactive-message INSERT failure in `dispatchSoleurGo` via `op IS_IN`
{`tenant-mint.persistUserMessage`, `persistUserMessage.workspaceRead`,
`persist-user-message`} + `feature == cc-dispatcher` (`filter_match = "all"`,
`action_match = "any"` like `byok_art_33_breach`). Same apply-created posture
(`lifecycle.ignore_changes = [environment]` only). Its name is added to
`assert-byok-rules-exist.sh` `EXPECTED_RULES` (the script is now generically
"issue-alert detector liveness"), and a cross-artifact contract test
(`test/sentry-chat-alert-op-contract.test.ts`) pins the op/feature filter values
against the emit site in `cc-dispatcher.ts`. No guard/jq/scope-guard edit: it is
the already-covered `sentry_issue_alert` type. Apply-created issue-alert count is
now 3 (`byok_art_33_breach`, `byok_cap_exceeded`, `chat_message_save_failure`);
the 4 `auth-*` rules remain import-only.

**Amendment (2026-06-17, #5495) — read-only inline-read credential class.** This ADR's
credential taxonomy (`Authentication / secret-store divergence` above) now records a third
class alongside the IaC token and the runtime check-in token: a **read-only Internal
Integration `inline-read-prd`** with the minimal permission set **Issue & Event = Read,
Organization = Read, everything else No Access** → scopes `[event:read, org:read]`. Its token
`SENTRY_ISSUE_RO_TOKEN` lives in **Doppler `soleur/prd`** (not GitHub secrets — unlike the IaC
token — because it is consumed by an inline CLI under `doppler run`, mirroring
`SENTRY_ISSUE_RW_TOKEN`). It backs `scripts/sentry-issue.sh`, a GET-only inline reader for
no-SSH agent debugging (issue-detail + latest-event by id). Rationale: the issue/event
endpoints require `event:read`, which `SENTRY_API_TOKEN`/`SENTRY_AUTH_TOKEN` lack (they 403 on
`/issues/<id>/`); reusing the `event:admin` `SENTRY_ISSUE_RW_TOKEN` for a read path is
over-scoped, so a least-privilege read token is the data-minimisation-aligned posture
(CLO; Art. 30 PA-08 touched). **Mint path:** the Sentry provider exposes no Terraform token
resource, so the token is minted by Soleur automation — Playwright against the `eu.sentry.io`
dashboard (primary; the `POST …/sentry-apps/` API path needs `org:admin`, which no existing
token carries and which public docs do not confirm), not an operator UI step. **Host:** the
org-subdomain `jikigai-eu.sentry.io` per the Cluster/Host Glossary (NOT `de.sentry.io` — but
see the 2026-09-03 correction at the Glossary: the reason is the `-eu` slug rewrite, not that
`de.sentry.io` lacks an API surface). **Scope note:** the inline read CLI is a **read path, not a sixth/seventh
observability layer** — `observability-coverage-reviewer` must not accept it as a
`failure_modes:` layer citation. Runbook
`knowledge-base/engineering/operations/runbooks/sentry-issue-read.md`.

**Amendment (2026-07-13, #6374) — GHA-workflow-heartbeat-slug parity guard extends the
`-target` allowlist invariant.** The existing Inngest-cron parity guard
(`sentry-monitor-iac-parity.test.ts`) was one-way (`server/inngest/functions/` slugs →
`cron-monitors.tf`) and explicitly EXCLUDED GHA-workflow heartbeat slugs. The #6374 P1
outage (a `[ci/inngest-down]` alarm ran ~14h unseen) root-caused to exactly that gap: the
`scheduled-inngest-health.yml` workflow POSTed a Sentry heartbeat to the slug
`scheduled-inngest-health`, but no `sentry_cron_monitor` resource carried that `name`, so
Sentry silently dropped the error check-in and the operator was never paged. The parity test
now ALSO asserts every `.github/workflows/*.yml` `monitor-slug:` has BOTH (a) a matching
`sentry_cron_monitor.name` in `cron-monitors.tf` AND (b) that resource in the
`apply-sentry-infra.yml` `-target=` allowlist — because the auto-apply builds a SAVED plan
against an explicit `-target` set (2026-05-29 amendment above), a monitor absent from that
list is declared-but-never-applied (green CI, dark alarm). Guarding only clause (a) would
pass while the monitor never materialised; both clauses are load-bearing. This makes
"heartbeat into the void" and "applied nowhere" structurally impossible for GHA workflows,
mirroring the Inngest-cron guard.

**Amendment (2026-07-17, #6589) — the apply plans the FULL ROOT; `-target=` scoping is
retired, and with it clause (b) of the 2026-07-13 amendment above.**

**What was wrong.** The auto-apply built a saved plan against an explicit `-target=` set of
~71 addresses. A `-target`-scoped plan restricts Terraform's plan universe to the addresses
named on the command line — and a resource whose block has been DELETED from a `.tf` file is,
by construction, no longer nameable there. So **deletion was a silent no-op**: removing a
block removed the resource from CI's view while leaving it live and billing in Sentry. The
allow-list made the "add" path safe and the "remove" path impossible.

It fired twice. #4929 orphaned `sentry_issue_alert.kb_tenant_mint_silent_fallback`; the
comment documenting that leak then sat in the workflow for two months and nobody re-checked
it. #6034 added a monitor block **and** its allow-list line; #6074 removed **both together**
— the intuitive edit — and orphaned `sentry_cron_monitor.scheduled_ghcr_token_minter`, live
at $0.78/mo carrying a 12-day unresolved incident. Monitor count went **8 → 49 in two months
and never once decreased**, because nothing could make it.

**The decision.** `terraform plan` for `apps/web-platform/infra/sentry/` now runs
unscoped. The plan universe is `state ∪ config`, so removing a block yields a real destroy,
governed by the existing `[ack-destroy]` gate. The per-monitor tax goes with it: adding a
monitor is now a resource block, where it was a block **+** an allow-list line **+** a
parity-test entry **+** a registry count.

**Why retiring clause (b) is safe — state this explicitly, or a future reader will conclude
#6589 broke a P1-derived invariant.** Clause (b) required every GHA `monitor-slug:` to name a
resource present in the `-target=` allow-list. It existed because target-scoping made
*declared ≠ applied*: a monitor could be declared and never applied (green CI, dark alarm —
the #6374 P1, an alarm unseen ~14h). Under a full-root plan, **declared ≡ applied whenever an
apply succeeds** — the allow-list could make a *successful* apply skip a declared resource,
and full-root cannot. Clause (a) — every `monitor-slug:` has a matching
`sentry_cron_monitor.name` — remains load-bearing and is untouched.

> **Superseded 2026-09-24 (#6612):** path 3 below ("No scheduled drift check covers this root")
> no longer holds, and "with no monitor" below is out of date: `scheduled-terraform-drift.yml`
> now has an `apps/web-platform/infra/sentry` leg. See the 2026-09-24 amendment.

**But `declared ≡ applied` is a property of a successful apply, NOT a standing invariant, and
the difference is the whole of what clause (b) gave up.** Clause (b) was checkable at CI time
from the repo alone; its replacement is "the apply ran and converged", which is observable
only in Actions history. Three live paths leave the root divergent:

1. `[skip-sentry-apply]` in a merge commit skips the apply outright; nothing reconciles after.
2. A failed apply run that is never retried — **including a run failed deliberately by the
   destroy gate below**, which is the gate working as designed and still leaves divergence.
3. No scheduled drift check covers this root. `scheduled-terraform-drift.yml`'s matrix is
   `apps/web-platform/infra` + `infra/github`; `apps/web-platform/infra/sentry` is absent.

That gap matters more than usual here, because clause (b) was born from #6374 — *an alarm that
ran ~14h unseen* — so replacing it with an unwatched runtime property re-opens that incident's
own failure class one layer up. **The honest statement is: this amendment trades a static,
CI-checkable invariant for a dynamic one with no monitor, and closing that is tracked as
#6612** (not a one-line matrix add: the drift workflow runs `doppler run --name-transformer
tf-var`, which mangles the raw `SENTRY_AUTH_TOKEN` the `jianyuan/sentry` provider reads
directly → `failed to perform health check`, so the sentry root needs raw-token plumbing the
other two roots do not).

Two things keep "declared ⇒ applied" true, and neither may be undone independently:

1. **The `paths:` filter was widened** to `apps/web-platform/infra/sentry/**` (it listed 3
   named `.tf` files). Under target-scoping the allow-list doubled as the gate for
   declared-but-never-applied; full-root removes that gate, so the path filter is what
   replaces it. A `versions.tf` / `variables.tf` / provider change must not silently skip
   the apply.
2. **The apply job gained an event guard.** The workflow now also triggers on
   `pull_request` and `merge_group`; without the guard, `apply` would be reachable from a PR
   and would apply prod Sentry infra from an unreviewed branch.

**Full-root ALONE would not have fixed the bug — it would have relocated it.** The apply runs
on push-to-main, so an unacknowledged delete would go red *after* merge, with the orphan
surviving: an end state byte-identical to #6074, only louder somewhere nobody watches. The
load-bearing half of #6589 is therefore a **PR-time gate**, `sentry-destroy-required`,
registered as a required status context.

**The gate is ack-AWARE, not merely loud, and that rests on a premise the plan got wrong.**
The plan asserted that `[ack-destroy]` "must sit in the merge commit, authored in GitHub's
squash UI — the author cannot pre-stage it from the branch." That is **false for this repo**:
`squash_merge_commit_message = COMMIT_MESSAGES`, so the squash body is composed from the
branch commit messages — each commit's SUBJECT prefixed `* `, its BODY lines carried verbatim <!-- markdownlint-disable-line MD038 -->
(verified against merged commit `105799dbd`). An `[ack-destroy]` on its own line in a commit
**body** therefore reaches the merge commit line-anchored and satisfies the apply gate; the
same literal used as a commit **subject** becomes `* [ack-destroy]` and does not.

That correction is what makes a *green-able* gate possible, and a green-able gate is the only
acceptable design: a gate that is permanently red on every correct delete PR would train
exactly the ack-blindness this plan refuses to train for `[ack-create]` (see the create-gate
note below). A mechanism cannot be rejected in one phase and adopted in another.

Two premises support the reconstruction, with an honest limit on the first (found at review):

- The PR gate **attempts to verify** `squash_merge_commit_message == COMMIT_MESSAGES` and
  fails closed on a readable-but-wrong value. **But that field is administration-scoped, and
  `administration` is not a grantable `GITHUB_TOKEN` permission** — so under CI the field
  reads empty and the check cannot certify it. Rather than sit permanently red for a
  token-scope reason (the exact anti-pattern this PR exists to avoid), the PR gate WARNS on an
  empty read and defers to the apply gate. **The real enforcement is the post-merge apply
  gate**, which reads the *actual* merge-commit message directly (its own `[ack-destroy]`
  regex, no squash-mode assumption) and fails closed there — so a genuinely-missing ack still
  cannot destroy anything, and a setting that mangled body content would make *every* destroy
  PR fail its apply, self-announcing. The setting check has teeth only under an operator PAT
  (`workflow_dispatch`); it is kept for that path and as documentation, not relied on in CI.
  The earlier claim that the gate "fails closed if the setting is ever not COMMIT_MESSAGES"
  was an overclaim corrected here — green from the PR gate means "best-effort early feedback",
  and the apply gate is what means "the ack reached the merge commit".
- `scripts/sentry-squash-ack-detect.sh` **reconstructs** the squash body before matching,
  rather than grepping the raw commit messages. It is pinned as the 7th
  `[ack-destroy]` regex site by `test-destroy-guard-regex-parity.sh`: drift between a
  predictor and the thing it predicts is invisible to review.

**A create gate was added in the same change (symmetry).** The delete direction was guarded
and the create direction was not — survivable while the universe was a hand-picked list, but
under `state ∪ config` divergence surfaces as an unreviewed CREATE (a monitor deleted in the
Sentry UI outside Terraform, or a failed import) that silently re-bills. It is **diff-matched,
not blanket-acked**: a create explained by a resource block the PR added passes silently, so
the normal add-a-monitor flow is unaffected; only an unexplained create fails. A blanket
`[ack-create]` would fire on every add-a-monitor PR and erode `[ack-destroy]` with it.
Rationale for gating rather than documenting: accepting a *documented* create-hole would
repeat, one line lower, the exact pattern that produced this incident.

**Bot-PR soundness (#6049 ceiling).** `sentry-destroy-required` is content-scoped, so its
presence in `scripts/required-checks.txt` fabricates a green for bot PRs. That is sound only
because `bot-pr-with-synthetic-checks` pins `ALLOWED_PATHS` to
`{weakness-digest.md, rule-metrics.json}` and exits 1 on anything else — so
`apps/web-platform/infra/sentry/**` is physically unreachable by any bot PR and a full-root
plan over a bot diff is vacuously non-destroying. **The residual goes live the instant a
sentry path joins `ALLOWED_PATHS`** — a bot could then delete a monitor block under a
fabricated green, which is #6074 with a robot holding the pen. Same argument shape as
`rule-body-lint` (#6103).

**Type-scope guard, re-sourced.** `test-destroy-guard-sentry-scope-guard.sh` used to read
resource types out of the `-target=` list. Its naive replacement — read the `.tf` files — is
vacuous *in exactly the direction of the bug*: a type present in STATE with no remaining block
is invisible to a `.tf`-only reader, which is precisely the class this change destroys. Had
`kb_tenant_mint_silent_fallback` been the last `sentry_issue_alert`, a `.tf`-only guard would
have omitted that type, passed vacuously, and let an array-of-blocks destroy through
unchecked. The set is now `types(.tf) ∪ types(state)`, assembled across two callers because
the halves are available in different places: the `.tf` half in CI (no credentials needed),
and the state half injected by the workflow from the plan JSON — which *is* `state ∪ config`,
so it is exact rather than a reconstruction. The guard deliberately does **not** run
`terraform state list` itself: the R2 backend needs credentials `test-all.sh` does not have,
and a tolerated failure would rebuild the vacuity.

**Rejected alternatives.**

1. **Keep the hand-maintained allow-list** (status quo). Deletion stays a silent no-op. It
   fired twice (#4929, #6074) and the second time the workflow's own comment documented the
   first.
2. **Derive the `-target=` set from `terraform state list` ∪ declared addresses.** Rejected:
   **identity-equal to passing no `-target` at all** — Terraform's plan universe *is*
   `state ∪ config` — while adding a moving part that can drift from the thing it mirrors.
3. **A CI lint on block-removal-without-ack.** Rejected as the primary fix: it lints a footgun
   instead of removing it. Its *intent* is delivered by the PR-time plan job, which reads the
   real plan rather than reconstructing one from the diff.
4. **Advisory (non-required) PR gate.** Rejected: red-but-mergeable still permits merge →
   post-merge apply failure → the orphan survives. That is the #6074 end state; a gate that
   permits the outcome it exists to prevent is decoration.
5. **`pull_request_target` to obtain secrets on fork PRs.** Rejected as actively dangerous: it
   would run `terraform plan` with the prod Sentry token against untrusted fork-authored
   `.tf`, and a single `data "http"` block exfiltrates the token. Fork PRs are refused by name
   instead.
6. **Managing `squash_merge_commit_message` via a `github_repository` Terraform resource.**
   Rejected: importing the repo resource drags in dozens of unmanaged attributes that a
   partial config would reset toward defaults. The runtime assertion is also better on the
   merits — it fires at the moment the setting becomes load-bearing, not on a drift-cron
   cadence.

**Why only this root has a PR-time gate.** Not because it is the only full-root apply —
`apply-github-infra.yml` is *already* full-root (zero `-target=` lines) and has no PR gate, and
`apply-web-platform-infra.yml` still carries ~163 `-target=` lines, i.e. **this exact
silent-no-op defect class, unfixed, against resources that also bill** (betteruptime monitors,
cloudflare rulesets). The real discriminator is **what an ack-blocked apply leaves behind**:
for `infra/github`, refusing a destroy leaves a *ruleset* standing — failing closed preserves a
protection, which is benign. For sentry, refusing a destroy leaves a *monitor billing $0.78/mo*
— failing closed preserves the exact harm the change exists to remove. That is why sentry needs
the red to arrive **before** merge, where the author can still act on it, and `infra/github`
does not. Scoping #6589 to sentry is deliberate; the `-target=` defect in
`apply-web-platform-infra.yml` is generic to address-scoping and is named here so the next
orphan there is anticipated rather than discovered.

**Consequences accepted, not mitigated.**

- `main.tf:16` sets `use_lockfile = false` (R2 has no S3 conditional writes), so a full-root
  plan widens the *unlocked* write window to the whole state key. The widening is a change in
  **kind, not size**: under `-target=`, a concurrent writer could clobber *updates* to ≤71
  addresses; under full-root it can produce *destroys* across the whole root. "Do not run a
  manual apply while CI is applying" is an **instruction, not a control**. Acceptable given the
  single-writer path-filtered CI path; recorded honestly rather than as mitigated. #6612's drift
  check would not prevent the race but would detect the divergence within a cron period instead
  of never.
- The PR-time plan moves prod-token exposure **earlier** — from post-merge (after CODEOWNERS
  review) to any collaborator branch push touching `infra/sentry/**`. Bots are blocked by
  `ALLOWED_PATHS`; on a solo repo that leaves the founder. A real widening, accepted.

**Amendment (2026-07-17, #6636) — provider bumped `0.15.0-beta2` → `0.15.4` (first stable);
`sentry_alert` migration deferral RE-AFFIRMED.**

**What happened.** On 2026-07-17 (~18:00–20:00Z) Sentry briefly returned `410 "This API no
longer exists"` on the legacy issue-alert **read** endpoint (`GET /projects/{org}/{project}/
rules/{id}/`) that the pinned `sentry_issue_alert` resource used. Because #6589 (same day) had
just switched the apply to a **full-root** plan, every one of the 23 `sentry_issue_alert`
reads refreshed on every PR and on the main apply — so the transient 410 wedged the required
`sentry-destroy-required` gate and `apply-sentry-infra.yml` closed.

**Measurement (Phase 0, the load-bearing gate).** Run against **live** Sentry state
2026-07-17: `terraform plan` on the pinned `0.15.0-beta2` returned a clean full-root no-op
(0/0/0) with **zero 410s** — the retirement was transient and Sentry had restored the legacy
endpoint.

> **Superseded 2026-08-19 (#7590):** the reading "transient, and Sentry had restored the
> endpoint" was wrong, and the measurement above is exactly what a wrong reading looks like.
> Sentry deprecated this API family on **2026-05-14** and serves it under scheduled
> **brownouts** — 410 for a short window on a recurring schedule, 200 the rest of the time. A
> re-probe minutes later therefore returns a clean 0/0/0 whether the endpoint was restored or
> merely outside its next window, and the two are indistinguishable from a single follow-up
> probe. The signal that would have separated them was in the response headers the whole time
> (`x-sentry-deprecation-date`, `x-sentry-replacement-endpoint`); nothing read them. See
> Amendment 2026-08-19 (#7590) below.

So the 410 was NOT reproducible-on-beta2 by the time of the fix; a bump was not
*required* to clear it. But the standing deprecation warning ("migrate to `sentry_alert`")
signals the legacy read path will eventually be retired for real, and the beta pin was itself
flagged "re-evaluate on first stable".

**The decision — Option A (bump), not the migration the issue proposed.** Bump to the stable
line's latest, `0.15.4`. This is the durable fix, not merely a beta-pin cleanup: provider
**v0.15.3** (`jianyuan/terraform-provider-sentry#885`, "fix: Update reads from GET endpoint")
switched `sentry_issue_alert` reads **off** the legacy endpoint, so `0.15.4` no longer depends
on the retired read path. *(**That last clause is RETRACTED — measured false 2026-08-20 under
#7590; see the Correction at the end of this amendment.** `0.15.4` still reads the deprecated
path. The bump stands as stable-over-beta, not as a fix for the 410.)* Measured on `0.15.4`
against live state: `validate` exit 0, full-root
`plan` no-op (0/0/0) across all 23 issue alerts + 49 cron + 4 uptime monitors, zero 410s, no
drift, `fmt` clean. It is a provider-version-only change (`versions.tf` pin + regenerated
`.terraform.lock.hcl` for the CI/dev platform set) — no state surgery, no resource rewrite,
**zero risk of dropping a live paging rule**.

**Why NOT the `sentry_alert` migration the issue led with.** The #4610 blocker persists even
at `0.15.4`: the deprecated-but-functional `sentry_issue_alert` still works, and a faithful
migration of the project-wide auth/frequency rules to `sentry_alert` still requires binding
each rule to a monitor (`monitor_ids`) — a semantic change under the single-user-incident
brand-survival threshold, plus 23× cross-type `state rm`+`import`. The migration stays
**deferred**. The `0.15.x` line does expose `sentry_project_error_monitor` /
`sentry_project_issue_stream_monitor` data sources (surfaced in the `0.15.4` deprecation
warning) that *may* make a faithful binding expressible — so the re-evaluation criterion is
updated: **re-attempt the `sentry_alert` migration when those default-monitor data sources are
confirmed to let a project-wide frequency rule fire faithfully** (not merely "on first stable",
which is now satisfied).

**Recurrence.** ~~If Sentry retires the legacy read endpoint *permanently*, `0.15.4` is already
off it (v0.15.3 #885), so this root does not re-wedge on that account.~~ **RETRACTED 2026-08-20
(#7590) — measured false; see the Amendment below.** A different provider read regression would
surface the same way (full-root plan failure → red required gate) and is governed by the same
#6589 machinery.

**Correction (2026-08-20, #7590) — `0.15.4` is NOT off the legacy read path, and this root DOES
re-wedge.** The claim above, and the "durable fix" rationale in the decision paragraph, both rest
on the v0.15.3 changelog entry (`#885`). That datum was never plan-measured: the 2026-07-17 Phase 0
plan ran outside a brownout window, and its own evidence file flags the durability claim as
"changelog-sourced, not plan-measured". CI has now measured it. With `jianyuan/sentry v0.15.4`
installed, run `32362401543` (2026-08-20T11:09:07Z) took `410 "This API no longer exists"` on
**29 of 29** `sentry_issue_alert` reads and failed `terraform plan`; run `32362320701` **one minute
earlier** (11:08:09Z), same branch and same pin, passed. The alternation repeats on 2026-08-19
(17:43 pass / 18:26 fail; 21:21 pass / 21:30 fail) — the brownout signature, now visible in CI
history rather than inferred.

Consequences: the `0.15.4` pin is still preferable to `0.15.0-beta2` (stable over beta, and it
resolves the "re-evaluate at first stable" note), but it is **not** a fix for the 410 and #6636 did
not durably close this. The sentry Terraform root remains wedged by every brownout window, which
also means the required `sentry-destroy-required` gate and `apply-sentry-infra.yml` fail on the
vendor's schedule — the "detector blocks its own cure" deadlock this ADR describes elsewhere, now
load-bearing rather than hypothetical. The real fix is a provider that reads the replacement
endpoint (`organizations/{org}/workflows/`); the `sentry_alert`/`monitor_ids` blocker in the
paragraph above is unchanged and still forbids the migration the issue originally proposed. Tracked
in #7650.

**Amendment (2026-08-19, #7590) — the alert-rule API family is deprecated with brownouts,
not removed; the audit is migrated per-endpoint and the orphan predicate is rebound.**

> **Superseded 2026-09-21 (#8451):** "not removed" no longer holds. From 2026-09-18 every plan
> took `410 {"detail":"This API no longer exists."}` on all three retry attempts, on every run —
> a persistent 410, which is removal, where the brownout was intermittent. The body text is
> identical in both states, so persistence across runs is what discriminates. See Amendment
> 2026-09-21 (#8451) below. The rest of this amendment is dated history and stays as written.

**What happened.** `Sentry Audit Gate` alternated green and red across consecutive runs on a
byte-identical script. The alternation was read as flakiness for months. It is a deprecation
**brownout**: Sentry deprecated the alert-rule API on 2026-05-14 and returns 410 for a short
window on a recurring schedule. Two consequences follow that a "transient vendor blip" reading
does not predict — the failure never self-heals, and re-probing after a red reliably "clears"
it, which is why the 2026-07-17 amendment above reached the wrong conclusion.

**Endpoint mapping, taken from Sentry's own response headers.** Every deprecated 410 carries
`x-sentry-replacement-endpoint`. The mapping is **per-endpoint**, and this is the load-bearing
detail: the two endpoints this audit used have DIFFERENT successors, so repointing both at
`workflows/` would have silently mis-mapped metric alerts onto issue-alert routing.

| Deprecated (410 + headers) | Replacement (200, no deprecation headers) |
|---|---|
| `projects/{org}/{proj}/rules/` | `organizations/{org}/workflows/` |
| `organizations/{org}/alert-rules/` | `organizations/{org}/detectors/` |
| `organizations/{org}/combined-rules/` | (410; not called by this root) |

Both replacements are **org-scoped**, so the audit's `SENTRY_PROJECT` fetch branch dissolved.
`SENTRY_PROJECT` still scopes Gates 2 and 3.

**The orphan predicate was already broken, independently of the deprecation.** Classes A and B
keyed on a `monitor.slug` binding inside rule `.conditions[]`/`.filters[]`. Measured against
the live org: that key matches **0 rows**, and **0 of 55** monitor slugs appear anywhere in the
rules payload. It did not fail to survive the migration — it never matched, so Class A had
flagged every monitor in the org since it shipped. The classes are rebound onto the routing
graph that actually exists:

```text
monitor  <--(slug)--  cron detector  --(workflowIds)-->  workflow
```

Class A is now a **count plus a machine-checked invariant**, `class_a_count ==
cron_detector_count`, asserted in the suite rather than stated here. A literal baseline (55
today) would go stale the moment monitor 56 lands and could not distinguish ordinary growth
from a real routing attachment from an extraction failure; the invariant distinguishes all
three. Deliberately **not** recorded in this ADR: the literal count.

**`curl_retry` never inspected HTTP status.** It retried only when the transport itself failed,
so the 500 and 504 recorded in the 2026-07-17 amendment were never retried at all. It now
classifies: 429/5xx retried, 410/404/401/403 never — retrying a 410 would mask a permanent
sunset as a flake, which is the precise ambiguity that cost this investigation a full session.

**Retry is idempotency-aware.** Gate 3 is a non-idempotent `POST /releases/` whose `probe_ver`
is computed once, outside the wrapper, and whose check is `!= 201`. Sentry returns **208** when
the release already exists, so status-retrying a 5xx whose write landed server-side would yield
a deterministic 208 and a false "token lacks project:releases scope" diagnosis. Write probes
are excluded from status retry. This failure mode could not occur before only because the
wrapper never retried on status at all.

**Capture is `-D` only; `-w`/`-o` are forbidden inside the wrapper.** `curl_retry`'s stdout is
polymorphic — Gates 2/3 pass their own `-o /dev/null -w '%{http_code}'` and read stdout as the
STATUS, while Gate 1 and every fetch read it as the BODY. A wrapper `-w` after `"$@"` wins
(duplicate `-w` is last-wins) and turns a healthy body into `[...]200`, firing the new
diagnostic against a working endpoint.

**The deprecation tripwire, and why its escalation is CALLER-SCOPED.** Any response carrying
`x-sentry-deprecation-date` now warns — **including a 200**, which is the state these endpoints
were in for three months while nothing read the header.

Escalation to a non-zero exit is **opt-in per caller** (`SENTRY_DEPRECATION_FAIL=1`) and **off by
default**; only the advisory `sentry-audit-gate.yml` sets it. That asymmetry is the load-bearing
decision, not the window:

The tripwire runs inside `curl_retry`, which Gates 1–3 also call, so its reach is NOT limited to
the endpoints this migration moved. A deprecation header on `/organizations/{org}/` — which the
audit must read to prove org controllability, and cannot migrate away from — reaches it too. And
`apply-sentry-infra.yml` runs this script BEFORE `terraform plan`, so escalating there would be a
vendor-scheduled freeze on Sentry infra deploys, possibly including the deploy that ships the
migration: the same "detector blocks its own cure" deadlock the Class D state half exists to
avoid. `SENTRY_DEPRECATION_FAIL_WINDOW_DAYS` (default 30) governs WHEN escalation arms for a
caller that opted in; it is not an escape hatch for one that did not, and it is set in no
workflow.

So on the apply and release callers, a deprecation inside the window emits a `::warning::`
annotation and exits 0. That is a weaker channel than failing, and it is a deliberate trade —
a warning on a green job is what failed in 2026-07, but freezing deploys on a vendor's calendar
is worse. The audit report names the affected endpoints, but do not read it as a durable record
on both callers: only `reusable-release.yml` publishes it, and only on exit 0 — see §Recurrence,
which measures both claims this paragraph used to make. #7619 removes the need for the trade by
splitting the fail-closed gating half from the advisory reporting half.

**Pagination follows the cursor, and never the Link target as given.** `detectors/` grows 1:1
with cron monitors, so a loud-fail-on-truncation arm would — by ordinary monitor growth — red
this audit *before* the `terraform plan` step in `apply-sentry-infra.yml`, the only path that
deploys the fix: the detector blocking its own cure, the same deadlock the Class D state half
exists to avoid. Only the `cursor` parameter is extracted and the URL rebuilt from the
validated `api_host`. Two independent reasons, and the second is why the obvious hardening is
wrong: an `@`-bearing target makes curl treat the prefix as userinfo and send the token
off-box; and Sentry's Link targets point at `sentry.io` even when the request went to the org
subdomain, so a host-equality check would refuse **every** real pagination and silently
truncate the audit.

**The id manifest is retired.** Its first-time-import consumer is complete (29
`sentry_issue_alert` resources, clean full-root plan) and its README runbook was stale by 25
resources. Rule ids and workflow ids are disjoint identifier spaces, so repointing the manifest
would have preserved its name and shape while changing its meaning — worse than deleting it.

**Required-check status: unchanged, and the false claim corrected.** `sentry-audit-gate.yml`
asserted in two places that it was a required check. It is absent from
`scripts/required-checks.txt`, the canonical required-status-checks JSON, and
`ruleset-ci-required.tf`. The claim was corrected rather than made true: this job calls the
live Sentry API, and its own history holds three vendor-caused reds in three months, so
requiring it would hand merge control to a vendor's uptime. The structural fix — splitting the
fail-closed gating half from the advisory reporting half behind `AUDIT_MODE=gates` — is
tracked separately.

**Recurrence — scoped, and narrower than the first draft of this paragraph claimed.** Any future
deprecation of `workflows/`, `detectors/` or `monitors/` self-reports on the first 200 carrying the
header — as a `::warning::` annotation, as a non-zero exit on callers that opted into escalation
(`SENTRY_DEPRECATION_FAIL=1`; the advisory gate does, the apply path deliberately does not), and in
the report's own `## Endpoint deprecation` section.

Three corrections to what this paragraph said when first written, all measured:

- **Severity.** It claimed an `::error::` annotation. `grep -c '::error::'
  apps/web-platform/scripts/sentry-monitors-audit.sh` returns **0**. The tripwire emits
  `::warning::`, and the escalation path writes a plain `ERROR:` to stderr, which is not a GitHub
  annotation at all. An ADR promising a severity the code does not emit is how an operator
  concludes the channel is broken when it is merely quieter than advertised.
- **Reach.** It claimed "every caller". The tripwire lives inside `sentry-monitors-audit.sh`'s own
  `curl_retry`, so it covers exactly the callers that route through that script —
  `sentry-audit-gate.yml`, `reusable-release.yml`, and `apply-sentry-infra.yml`'s audit step. It
  does **not** cover scripts that call Sentry with their own `curl` — a set far larger than this
  paragraph first named, spanning `scripts/sentry-issue.sh`, most of `scripts/followthroughs/`, and
  `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`. The set that matters *here* is the
  narrower one: tracked shell that still issues a live request against the **deprecated alert-rule
  family**. Its predicate is a request URL under `projects/{org}/{proj}/rules/` or
  `organizations/{org}/alert-rules/` — not a *mention* of one, which is why a bare `rules/` grep
  over-collects two scripts that name the path only in a comment. Regenerate the set with:

  ```sh
  git grep -lE 'api/0/(projects/[^ "]*/rules/|organizations/[^ "]*/alert-rules/)' -- '*.sh'
  ```

  As of #7590 that returns exactly two: `audit-sentry-extra-text-references.sh` and
  `configure-sentry-alerts.sh`. `assert-byok-rules-exist.sh` left the set in that same PR when it
  migrated to `workflows/`; `sentry-monitors-audit.sh` never belonged to it (its `rules/` hits are
  the replacement-mapping comment). Those two still read and WRITE the deprecated
  `projects/{org}/{proj}/rules/` path; their migration is blocked on
  an unresolved write shape (the `workflows/` payload has no `conditions`/`filters`/`actions` keys —
  it carries `triggers` and `actionFilters[]` instead) and is tracked separately. Neither has an
  automated caller, so no brownout can abort a workflow through them.
- **Durability.** It called the report section "the only durable channel of the three". That fails
  in two independent ways. `grep -ln 'AUDIT_OUT_DIR\|upload-artifact\|gh release upload'` over the three
  callers returns `reusable-release.yml` alone — the other two leave the report in `RUNNER_TEMP`,
  where it dies with the runner, so the section is not durable on two of the three. And on the one
  caller that does publish it — as a **release asset**, not a CI artifact — the `script_rc -ne 0`
  branch `exit 0`s *before* `gh release upload`, so a non-zero exit and the durable record are
  mutually exclusive: the report is written exactly when the script had nothing to escalate, and is
  absent exactly when it did. The measured statement, which supersedes the claim: durable on
  `reusable-release.yml` only, as a release asset, and only on exit 0. The annotation — ephemeral,
  but emitted on every caller — is the channel that actually survives an escalation.

Within that scope it no longer surfaces months later as an intermittent red.

**Amendment (2026-09-04, #7650 Phase 2) — 27 of the 29 alert rules move to `sentry_alert`;
`forget` enters the destroy gate's vocabulary; the AP-001 deviation shrinks 4 → 1.**

> **Superseded 2026-09-21 (#8451):** the reading that the `event_unique_user_frequency_count`
> rules are a hard blocker for `sentry_alert` held for a straight migration and no longer
> governs. The write hazard (a provider write re-sends the trigger with `comparison: true`) is
> confined to Create/Update, so the two rules are adopted with `legacy_trigger_conditions` and
> `ignore_changes = all`. See Amendment 2026-09-21 (#8451) below.

**The deferral in the amendment above executed, for 27 of 29.** The 2026-08-19 amendment
recorded the alert-rule API family as deprecated-with-brownouts and named the `sentry_alert`
migration as the fix. That migration has now happened for every rule the pinned provider can
express: 27 rules are declared as `sentry_alert` and read through
`organizations/{org}/workflows/`, which carries no deprecation headers and no brownout.

**Exactly two stay behind, and the reason is a provider schema fact, not a preference.**
`auth-per-user-loop` and `sandbox-startup-failure` trigger on
`event_unique_user_frequency_count`. At the pinned `0.15.7`, `trigger_conditions` offers
`first_seen_event` / `reappeared_event` / `regression_event` / `issue_resolved_trigger` /
`event_frequency_count` and **does not offer** `event_unique_user_frequency_count`, while
`action_filters[].conditions` does. That asymmetry — upstream
jianyuan/terraform-provider-sentry issue 950, confirmed from the schema at the pinned tag
rather than from a changelog — is the whole of the residue. **A clean plan is therefore NOT
evidence that the deprecation lifted:** those two still refresh through the deprecated
endpoint, and a clean plan may only mean the run fell outside a brownout window. The brownout
retry in `apply-sentry-infra.yml` stays for exactly that reason.

**The ownership model changed, and the AP-001 deviation shrank from four rules to one.**
Before: four `auth-*` rules were import-only placeholders declaring their v2 attributes empty
under a wide `ignore_changes = [conditions_v2, filters_v2, actions_v2, environment,
frequency]`, with `configure-sentry-alerts.sh` as their real writer. After: three of them
(`auth-signout-burst`, `auth-exchange-code-burst`, `auth-callback-no-code-burst`) are adopted
as `sentry_alert` with their real definitions and `ignore_changes = [environment]` only, so
Terraform genuinely owns them. **`auth-per-user-loop` alone** keeps the old posture, and
`configure-sentry-alerts.sh` is therefore **not deleted** — it remains the only executable
definition of a rule whose trigger the provider cannot express. A file-level grep for
`ignore_changes` cannot tell these two sets apart; resolve it per RESOURCE BLOCK.

> **Superseded 2026-09-23 (#4781):** since #8451 `auth-per-user-loop` is a Terraform-frozen
> `sentry_alert` pinned by `scripts/sentry-alert-live-fidelity.sh`; `configure-sentry-alerts.sh`
> is no longer its definition or a repair path (its `rules/` endpoint returns 410). Repair is a
> PUT from the committed capture.

**The script was the drift source, not the record of it.** Measured 2026-09-04: live Sentry
and the committed `.tf` both carried `frequency` 60 / 61 / 62 for the three burst rules, while
`configure-sentry-alerts.sh` wrote 60 for all three. The direction of that drift is the
opposite of what the migration brief assumed, and the 27 blocks were generated from a
committed capture of live rather than from either the script or the existing `.tf`.

**`forget` is now a destroy-gate term, and `destroy_count` has three.** The adoption lands as
27 `removed { lifecycle { destroy = false } }` blocks paired with 27 `import {}` blocks, which
plan as `actions:["forget"]`. Nothing in the counter chain saw that: it is not a `delete`, and
`sentry_cron_monitor` and `sentry_uptime_monitor` expose zero array-of-blocks by design, so
their nested arithmetic is 0 too. A plan dropping every cron monitor out of state therefore
scored `destroy_count = 0` and the gate printed `PASS (plan destroys nothing)`.
`destroy-guard-filter-sentry.jq` now emits `resource_forgets`, and
`scripts/sentry-destroy-counts.sh` **sums it** — a counter that reports without feeding the
sum is a report, not a gate. It stays a SEPARATE key from `resource_deletes` so the merge can
say "27 forgets, zero actual deletes" and have that be checkable rather than asserted.

**`required_version` is `>= 1.9`, deliberately.** On an older CLI a `removed` block plans a
DESTROY of 27 live paging rules rather than a forget. Do not lower it.

**The provider hardcodes `any-short` on `trigger_conditions`, and that is a standing
constraint.** It is semantics-preserving *here* and only here: 14 of the in-scope rules report
live `logicType: "all"`, and every one of them has exactly ONE trigger condition, so the
logic type is unobservable. Zero rules have both multiple trigger conditions and a
non-`any-short` type. The generator FAILS CLOSED on that condition, so the day a rule acquires
a second trigger condition under `all`, it refuses to emit rather than silently changing when
a rule fires.

**Adoption mechanism — the repo now has two, and this is the rule between them.** This used
config-block adoption (`import{}` + `removed{}` landed on the branch and applied in ONE merge)
rather than the pre-merge `terraform import` surgery the earlier roots used.

> **Use config-block adoption whenever the root AUTO-APPLIES from the default branch.** Use
> imperative `terraform import` only where nothing applies from `main` between the import and
> the merge that declares the blocks.

The discriminator is the WINDOW, not the address. An earlier draft of this rule said "use
config-block adoption whenever the address does not yet exist on `main`", reasoning that
`terraform import` requires an existing config block so the surgery "could never have run
against `main`". That premise is true and does not support the conclusion: `terraform import`
runs from a working DIRECTORY, not from `main`, and the pre-merge-surgery pattern is precisely
to check out the feature branch — which does declare the blocks — and import against shared
remote state. Whether the address exists on `main` never enters into whether the command can
run, so that rule would mis-adjudicate in both directions.

The real disqualifier here is stronger. **This root auto-applies on every push to `main`**
(`apply-sentry-infra.yml`, `on.push.paths: apps/web-platform/infra/sentry/**`). Imperative
import opens a window in which state holds 27 `sentry_alert` addresses that `main`'s config
does not declare — and any merge to `main` during that window plans a **destroy of all 27 live
paging rules**, gated only by whether that unrelated merge happens to carry `[ack-destroy]`.
Config-block adoption closes the window by construction: config and state change in the same
apply.

The corollary was the cost. Config-block adoption LEFT `import{}` and `removed{}` blocks in
the tree after it succeeded, so the root was not reproducible from zero until they were
removed, and removing one whose address was never imported would have converted it into a
planned CREATE colliding with the live rule. That is why the removal was hard-gated as #7826
rather than tidied up in the same PR.

> **[2026-09-06 — #7826]** The 27 pairs have been removed: no block in `issue-alerts.tf`
> pins a live instance id any more, so the adoption blocks no longer stand between this root
> and a from-zero rebuild. Stated narrowly on purpose — `sentry_issue_alert.auth_per_user_loop`
> still carries `conditions_v2 = []` / `filters_v2 = []` with a placeholder `actions_v2`, so a
> from-zero apply would create THAT rule inert. That is a separate, pre-existing
> non-reproducibility in the same file and #7826 does not discharge it. The gate was
> discharged by measurement on `main`, not by elapsed time — 27 `sentry_alert` addresses in
> state forming an exact 1:1 with the 27 resource labels, the surviving `sentry_issue_alert`
> set disjoint from all 27 `removed{}` from-labels (the limb that rules out a silently-failed
> forget, whose block-deletion would have planned a DESTROY rather than a CREATE), and
> `scripts/sentry-alert-live-fidelity.sh` PASSing field-for-field against the committed
> capture. The adopted address→live-id mapping now lives only in Terraform state and that
> capture.

**Ongoing detection is now a deliverable, not a follow-up.**
`scripts/sentry-alert-live-fidelity.sh` diffs all 27 against the committed capture on a daily
Inngest-dispatched schedule and as a post-apply step. It covers what a clean plan cannot: a
rule that exists, plans clean, and matches nothing.

> **[2026-09-11 — #8050]** The probe's reference is no longer the live capture. #7989 added a
> rule the 2026-09-09 capture could not contain (a rule cannot be live-captured before it is
> applied), so the post-apply probe reported a Terraform-managed rule as UNMANAGED and `main`
> went red after a complete apply — the second time (#7772 → #7985 was the first). The apply
> job now projects its reference from the plan it applies
> (`tests/scripts/lib/sentry-alert-projection.jq`, `--arg side tf`); the daily job reads
> `apps/web-platform/infra/sentry/alert-reference.json`, a committed copy held equal to the
> plan by `scripts/sentry-alert-reference-gate.sh` in `plan_pr`. Two normalisations bridge
> provider and API shapes: lifecycle triggers (`{}` → `comparison: true`), and trigger
> `logicType` — which the provider hard-codes to `any-short` on every write
> (`resource_alert_impl.go` 803/835 at v0.15.7) while imported single-trigger rules read `all`
> — projected to a constant for single-trigger rules on both sides. Measured against 28 live
> rules: 0 mismatches. Rejected: re-capturing from live (re-creates the structural gap on every
> addition), and having the daily job pull Terraform state (puts the R2 credentials for the
> shared state bucket into a cron job) — the daily job keeps the write-capable IaC token, used
> read-only and destination-pinned (#7997), instead. The decision above is unchanged: Terraform
> is the source of truth; only the probe's reference provenance changed. The captures stay as
> the Phase 2/3.4 adoption record.

**Amendment (2026-09-11, #7946 / #7993) — the followthroughs' read-only Actions credential
class `actions-read-prd`; DC-3 decided on a measurement.** *(Header note: this file shares its
ordinal with `ADR-031-cc-dispatcher-extraction-cc-workflow-end-messages.md`; the collision is
tracked at #6493 / #6960 and is not renumbered here.)*

**What changed.** The `Authentication / secret-store divergence` taxonomy gains a **fourth class**
beside the IaC token, the runtime check-in token and the 2026-06-17 inline-read token: an
org-level **Internal Integration `actions-read-prd`** (slug `actions-read-prd-fc548f`) whose
token is the repository secret **`SENTRY_ACTIONS_RO_TOKEN`**, consumed by every Sentry reader
under `scripts/followthroughs/` (forwarded by `scheduled-followthrough-sweeper.yml`) and by
`apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` (bound by both host-provisioning
jobs in `apply-web-platform-infra.yml`). Permission set: **Issue & Event = Read, Organization =
Read, Project = Read**; `.auth.scopes` read back **exactly `[event:read, org:read, project:read]`**
(the one executable copy is `EXPECTED_SCOPES` in `scripts/rotate-sentry-actions-ro-token.sh`).
Minted through the dashboard — the API path needs `org:admin` / `org:integrations`, which no
org-level Soleur credential carries — with no human gate once the session was authenticated;
**no token was auto-issued on creation** (contrary to the vendor doc), one was created with
*New Token*. Hosts per the `## Cluster / Host Glossary` above: the org API host
`jikigai-eu.sentry.io`, the control silo `sentry.io`, and the region host `de.sentry.io` as
returned by `.links.regionUrl` (serving `/api/0/` reads, as the Glossary's 2026-09-03 (#7481)
correction already records). Everything operational — the
capture→normalise→verify→store→shred chain, the probe table, the failure modes — lives once in
the script and its runbook `knowledge-base/engineering/operations/runbooks/sentry-actions-ro-token-rotation.md`.
Counting note: classes are counted by consumer; the org also carries `postmerge-issue-rw`
(`SENTRY_ISSUE_RW_TOKEN`), referenced in the 2026-06-17 amendment and never enrolled as a
numbered class — five internal integrations exist on the org today.

**Why the name, not only the store, is the defect.** The CI path was never personal: the
sweeper bound `secrets.SENTRY_IAC_AUTH_TOKEN` under the env name `SENTRY_AUTH_TOKEN`. But that
is the canonical vendor env-var name, and Doppler `soleur/prd_terraform` exports a **personal,
human-account-scoped** token (sixteen scopes including `org:admin`) under exactly it — so a
workstation run under `doppler run -c prd_terraform` bound the personal token silently (#7797
class). A name a personal credential can satisfy is what gets retired; `SENTRY_ACTIONS_RO_TOKEN`
is unsatisfiable by any Doppler config, and a workstation run without it exits 2 TRANSIENT
(fail-closed). Workstation path: the sweeper's own `workflow_dispatch` with `dry_run=true`
(runbook §Workstation dry run).

**Store rule, stated as it actually holds.** Each consumer takes the secret from the store its
runtime reads — a GitHub Actions consumer a repository secret, a `doppler run` consumer a
Doppler secret — and a value is **not copied between stores by default**, because two stores
double the rotation surface. The standing exceptions are named, not implied: the IaC token is
mirrored into Doppler `soleur/prd` for operator runs (§Local-token source above); the
`BETTERSTACK_*` credentials are mirrored for the same reason (sweeper `env:` comments);
`X_API_SECRET` lives only in Doppler today with no repository secret or binding; and the
personal `SENTRY_AUTH_TOKEN` value in `prd_terraform` is the exception being **removed** (#8090).
`SENTRY_ACTIONS_RO_TOKEN` follows the default: repository secret only. This diverges from AP-008
(`principles-register.md`) in the way `Authentication / secret-store divergence` already
justifies. **Cost, measured:** a repository secret is reachable from any workflow a write
collaborator runs on a same-repo branch (two collaborators); the two live `pull_request_target`
workflows neither check out the PR head nor bind a Sentry secret, so fork reachability is nil.
What `event:read` exposes on this project was measured rather than assumed: 20 recent
`web-platform` events (2026-09-11) each carry a `user` object whose `email` and `ip_address`
are **null** on every one, consistent with the privacy policy's pseudonymised-`userIdHash`
posture (§5.10); what IS exposed is titles, messages, stack context and tags (`url`,
`transaction`, `server_name`, …). Not cosmetic, so the integration is scoped to the narrowest
set (Internal Integrations are org-wide; there is no project set to narrow), and the strictly
narrower **Actions environment secret** was considered and not taken — recorded as DC-5 on the
branch's `decision-challenges.md`.

**Surface distinction.** #7946's premise that "the org-token surface is empty" conflated
*Organization Auth Tokens* (`/settings/auth-tokens/`, empty) with *Internal Integrations*
(`/settings/developer-settings/`), of which the org carries five. This ADR's classes are the latter.

**DC-3 (#7993) — decided by a reading.** "Mint a dedicated integration" (store and
rotation-domain independence) versus "reuse `inline-read-prd` and copy `SENTRY_ISSUE_RO_TOKEN`
into GitHub secrets" (an identical scope set widens the rotation surface for nothing). The reuse
arm existed only under "every followthrough endpoint returns 200 under `[event:read, org:read]`".
Measured 2026-09-11 (`specs/archive/20260911-192621-feat-one-shot-7946-sentry-org-token-retire/phase-0-scope-probe.md`):
the cron **check-in endpoint returns 403** under that set with a known-granted control at 200 —
Sentry's `MonitorEndpoint` requires `project:read|write|admin` or `alerts:*`, never `event:read`.
Three followthroughs call it, and the boot-trail's project-events endpoint needs `project:read`
too, so `project:read` is the delta and reuse would have meant **widening a shared credential**
consumed by the no-SSH inline reader. Keeping `secrets.SENTRY_IAC_AUTH_TOKEN` under the new name
fails the stated ask (`project:admin`, `project:write`, `alerts:write` on a GET-only class) and
couples the followthroughs to the apply lifecycle. **Rule restated: narrow by ADDING a dedicated
integration, never by mutating a shared one.** What would have flipped it: all four endpoints at
200 under the two-scope set. It did not happen.

**Rotation.** No calendar cadence, as for every Internal Integration token here: on incident or
scope change. The one honest handoff is the browser session (login + 2FA when it has expired);
everything after it is agent-driven. A login-free rung (`POST /api/0/sentry-apps/{slug}/api-tokens/`)
needs `org:write`, wider than the token it would rotate — recorded, not minted.

**Known gaps and enforcement.** A dashboard-side permission edit surfaces as 403 at the next
sweep; a deleted integration or token as daily 401 — the discriminator and the next action are
the runbook's failure table. A missing or empty binding is loud: the sweeper posts on the tracker
and reds the run (#7946 Guard 3). Rule 2 of `scripts/lint-followthrough-varq-ban.sh` bans the
retired name anywhere under `scripts/followthroughs/` (any file at any depth, comments included);
Rule C of `scripts/lint-shell-trace-credential-refusal.py` reports a refusal predicate emptied by
a rename; the personal value's revocation in Doppler `prd_terraform` is #8090.

**Amendment (2026-09-21, #8451) — the legacy alert-rule API is removed; the last two rules are
adopted as frozen `sentry_alert`; the brownout retry is deleted.** *Status: adopting until #7985.*

**What happened.** Every `terraform plan` of this root since 2026-09-18 failed its refresh of
`sentry_issue_alert.auth_per_user_loop` and `sentry_issue_alert.sandbox_startup_failure` with
`Unable to read, got status 410: {"detail":"This API no longer exists."}`, on all three retry
attempts, on every run (#8282, run 35333341158). `plan_pr` is a required check, so every
Sentry-infra PR and `main` were red.

**Decision.**

- The two rules are adopted at `sentry_alert` addresses with `removed { lifecycle { destroy =
  false } }` + `import {}` (workflow ids 566671 and 669246). Nothing is destroyed or recreated.
  A cross-type `moved {}` is not available: provider v0.15.7 implements no `MoveState`.
- The pinned provider cannot model `event_unique_user_frequency_count` (upstream issue 950, fixed
  on main as `0deba79`, unreleased). The trigger is carried by type in
  `legacy_trigger_conditions`, and each block carries `lifecycle { ignore_changes = all }`.
  Terraform owns the rules' **existence** (address and destroy gate), not their content.
- The write hazard is enforced, not assumed (AP-021):
  - `ignore_changes = all` removes Update structurally;
  - `scripts/sentry-issue-alert-create-tripwire.sh` refuses Create, Update and replace of any
    `sentry_alert` whose after-state carries a legacy trigger type in the projection's
    `excluded` set, at `plan_pr` and before apply;
  - `scripts/sentry-alert-live-fidelity.sh` pins every Terraform-FROZEN rule's enabled
    state, detector, trigger comparison and email action against the committed capture,
    post-apply and daily; the op-contract suite pins the frozen `.tf` literals to the same
    capture. Every OTHER excluded-type live workflow must be a registered Sentry default,
    matched by id AND name (a copy borrowing a default's name, or a name live twice, is a
    finding); a registered default's content is deliberately not pinned, because Sentry edits
    its own defaults.
- **#8267 amendment (2026-09-22): Sentry-created defaults are registered, not captured.** Sentry
  created "Send a notification when pull requests are ready" (workflow 1143693, `createdBy: null`)
  on 2026-09-17, after the 2026-09-09 capture, with a `seer_activity_trigger` the pinned provider
  cannot express (v0.15.7 reads it into `legacy_trigger_conditions` and writes `comparison: true`;
  upstream `main` adds no support). It is not adopted into Terraform: AP-001 is deliberately not
  applied to vendor-owned defaults. To register such a default, add its trigger type to
  `def excluded` in `tests/scripts/lib/sentry-alert-projection.jq` and its `{id, name}` to
  `apps/web-platform/infra/sentry/vendor-default-workflows.json`; the dated capture is never
  appended to. Note for #7985: when the frozen rules convert to native triggers, the vendor-default
  types (`new_high_priority_issue`, `existing_high_priority_issue`, `seer_activity_trigger`) must
  stay in `excluded`, or both defaults become UNMANAGED.
- The TF-side fidelity projection excludes a rule whose trigger type is in `excluded` in either
  representation (native or legacy), mirroring the live side, so `alert-reference.json` stays at
  30 keys.
- **The adoption lands on a wedged root, so two gates are re-scoped (CTO ruling).** Main carried
  changes merged while no plan could complete (at authoring time two blocks added since the last
  applied commit `d8b5fa1fd`, plus drifted updates), and they ride in the adoption plan.
  `scripts/sentry-adoption-plan-assert.sh` therefore asserts inertness at the ADOPTED rows (every
  import row no-op, every forget a `sentry_issue_alert`) plus no delete or replace anywhere, and
  lists the other creates/updates as backlog rather than refusing them (creates stay diff-matched by the create gate; legacy-trigger writes stay refused by the tripwire). It also checks each import's read-back name against the capture, since an import under `ignore_changes = all` always plans no-op. The apply job is `main`-only. The create
  gate's diff window, at both sites, starts at the last APPLIED commit
  (`scripts/sentry-last-applied-sha.sh`: the newest of the latest 50 completed push/dispatch runs on `main` whose `Terraform apply` STEP succeeded — not the job, which post-apply probes can red after the apply landed) instead of the
  PR diff or `HEAD~1`, so a block merged during a wedge is still explained by a reviewed diff.
- The brownout retry ladder at both plan sites is deleted: with zero `sentry_issue_alert`
  resources it had no target. A plan failure carrying a 410 is reported on its only attempt,
  naming the failing addresses, and says what persistence across runs would mean rather than
  asserting a cause the job did not measure.

**Exit.** #7985 carries the atomic exit checklist (provider bump, native conversion with a
0-change plan, projection and reference to 32 keys, retiring the freeze, the live pin's excluded
pass, and the `removed{}`/`import{}` pairs). Its follow-through probe passes only once the
freeze is gone, not when a release ships. Rejected alternatives are recorded in
`knowledge-base/project/plans/archive/20260921-114348-2026-09-21-fix-sentry-alert-410-removed-api-migration-plan.md`
§"Alternative Approaches Considered".

**Amendment (2026-09-24, #6612) — the root gains a scheduled drift check; "declared ≡ applied"
now has a monitor.**

- **What changed.** `scheduled-terraform-drift.yml` gains an `apps/web-platform/infra/sentry`
  leg. It runs a full-root `terraform plan -detailed-exitcode` (no `-target=`) twice daily,
  dispatched by Inngest, and an exit code of 2 files the `infra-drift` issue.
- **What it closes.** Path 3 of the #6589 amendment's three divergence paths. Paths 1
  (`[skip-sentry-apply]`) and 2 (a failed or unretried apply, destroy-gated runs included) are
  now **detected within one cron period (≤ 12 h)**, not prevented. The drift issue routes each
  kind of drift to a fix the apply's gates accept: a dispatch cannot re-create a UI-deleted
  object (create gate) and can never carry `[ack-destroy]`.
- **The `use_lockfile = false` consequence.** The aftermath of a concurrent unlocked writer is
  now detected within one cron period instead of never. The race itself is still not prevented.
- **Authentication.** The leg binds the `SENTRY_IAC_AUTH_TOKEN` repository secret as the raw
  `SENTRY_AUTH_TOKEN`, as the apply does, and runs no `doppler run`. The store rule above is
  unchanged. The tf-var transformer is refused, and so is a plain `doppler run -c prd_terraform`,
  which would bind the personal token (#7797, #8090). terraform runs under an `env -i`
  allowlist (PATH, HOME, the R2 key pair, the token): the job's `infra-credentials` step exports
  a Hetzner token today and, after ADR-241's Tier-B cutover, the whole privileged project as
  plain names and `TF_VAR_*` through `$GITHUB_ENV`, and none of that reaches the provider.
- **Routing.** A vendor read failure is exit 1: it goes to the `[ERROR]` email and never to an
  issue, and it is not retried. The job's Sentry check-in is NOT a channel for it: all three
  legs post to the one `scheduled-terraform-drift` slug with `recovery_threshold = 1`, and the
  main-root leg's plan runs for minutes where the sentry root plans in about 10 s (measured in
  apply run 35952634716), so a sibling leg's later `ok` overwrites the sentry leg's `error`. Sentry's vendor noise therefore lands in the ops
  inbox beside the drift signal ADR-241 R1 names this workflow as the detective control for.
  **Exit criterion:** give the leg its own monitor slug (or its own job) when either (a)
  vendor-caused plan failures on it exceed 3 in any 30 days, counted from the
  `Terraform plan failed in web-platform/sentry` job annotations (query in the sentry README
  §Drift detection), or (b) #8630 routes cron-monitor failures to an alert workflow, since a
  shared slug would then page and auto-resolve within minutes.
- **Blind spots.** The leg sees managed objects only; unmanaged Sentry objects stay with the
  fidelity probe's UNMANAGED arm. Attributes under `ignore_changes` are invisible to it
  (`[environment]` on the `sentry_alert` blocks, `all` on the two frozen rules), so field
  fidelity for those stays with `scheduled-sentry-alert-drift.yml`.
- **Tiering.** The token remains a repository secret: Tier-A reach with Tier-B scope, outside
  ADR-241. The `infra-privileged` environment gates the apply job, not the secret, and moving it
  into an environment would break `plan_pr`, which runs without one. Tracked by #8681.
- **Why Inngest dispatches a workflow here:** ADR-033
  (`ADR-033-inngest-cron-functions-invoke-claude-code-via-child-process-spawn.md`), the
  2026-06-02 scope note under Option C.

**Amendment (2026-09-24, #8630) — cron detectors route to one email workflow.**

- **Verdict.** The pinned `jianyuan/sentry` 0.15.7 can express the link: `sentry_alert.monitor_ids`
  is the workflow's `detectorIds`, and `sentry_cron_monitor.id` is the detector id. The evidence
  (schema, provider source at the tag, the vendor's own example, and the getsentry paths for
  hop 2 and the throttle) is M1-M12 in
  `knowledge-base/project/plans/archive/20261013-051752-2026-09-24-feat-route-cron-monitor-failures-to-email-alert-plan.md`.
  Hop 2 was also confirmed on a live event (the #8630 measurement comment).
- **Design.** One `sentry_alert.cron_monitor_failure`, in its own file `cron-monitor-alerts.tf`,
  binds every declared cron monitor inline. It fires on `first_seen_event`, `reappeared_event`
  and `regression_event`, with `frequency_minutes = 1441` (the throttle is per workflow, action
  and issue group, so at most one email per monitor environment per ~day; 1441 rather than 1440
  to keep this root's unique-frequency convention, since `anthropic_credit_exhausted` holds 1440
  with the same email action; the POST-time dedup that convention guards against is unmeasured on
  the workflows endpoint), and emails
  `issue_owners` with fallthrough `ActiveMembers`. There is deliberately no
  `event_frequency_count` re-page, so a persistent failure emails once, at its start. The
  4 uptime detectors stay bound to no workflow; this amendment claims no route for them.
- **The two-PR rule.** A monitor's detector id does not exist until its first apply. The
  projection now refuses a `monitor_ids` element that is unknown at plan time, because the
  post-apply fidelity probe would otherwise compare a live id against a `null` reference and turn
  `main` red after a complete apply (the #8050 contract). A new monitor is declared in one PR with
  an entry in `local.cron_monitor_alert_unrouted`, and routed in the next. A routing-parity guard
  fails any declared monitor in neither list. The procedure is in the root README.
- **Mute is not expressible.** The provider has no mute attribute, and Sentry auto-mutes a monitor
  environment after a long open incident and never unmutes it. A muted environment creates no
  issue, so a routed monitor can still page nobody. The audit's Class A now counts muted
  environments and annotates every apply run; unmuting is a tracked operator write (#8704), not
  a Terraform change.
- **Supersedes the Class A invariant stated above** (`class_a_count == cron_detector_count`, in the
  routing-graph passage). That equality described the pre-#8630 org, in which no cron detector
  routed. The healthy state is now `class_a_count == 0`; a non-zero count lists each unrouted slug
  (a pending two-PR route or live drift) and emits a `::warning::` on the apply run.
  - **Amended 2026-10-08.** The healthy state is `class_a_count == 0` over *undeclared* unrouted
    detectors. A detector whose monitor is a key of `local.cron_monitor_alert_unrouted` in the same
    Terraform root is declared pending: listed in the report, not counted, not warned. A stale key
    is inert. Rejected: warning for declared-pending too (permanent noise on a route that is
    pending on purpose, which trains the reader to skip the line that also carries real drift).
    The check proves consistency with the declared record, not integrity of the record.
- **The monitor-binding gate becomes address-aware.** `scripts/sentry-monitor-binding-gate.sh`
  still requires every other `sentry_alert` to bind exactly the issue-stream detector. The
  cron-bound address set is a literal in the gate: `sentry_alert.cron_monitor_failure` must bind a
  non-empty set of the plan's own `sentry_cron_monitor` ids, never the issue-stream detector and
  never `null`.
- **Exit criterion (b) of the #6612 amendment fires here, and is met by removal.** The sentry leg
  of `scheduled-terraform-drift.yml` no longer posts to the shared `scheduled-terraform-drift`
  slug (`if: always() && matrix.directory != 'apps/web-platform/infra/sentry'`), so its failure
  cannot page and then auto-resolve on a sibling's `ok`. This is a coverage reduction for that
  leg on the monitor channel: its failures reach the per-leg `[ERROR]` email, and a Sentry API
  read failure also reaches `scheduled-sentry-alert-drift.yml`, which has its own slug. The other
  two legs keep the shared slug; one leg's `error` followed by another's `ok` still resolves the
  issue, but the email has already been sent. Rejected: a separate seat-billed
  `scheduled-terraform-drift-sentry` monitor, and accepting the shared-slug behaviour.
- **Rejected alternative.** Binding the issue-stream detector with an `issue_category = cron`
  filter. It needs no per-monitor list, but it depends on a Sentry-side, automator-modifiable
  option this repo cannot pin, it leaves Class A reporting every cron detector unrouted, and it
  needs a new condition kind in the projection.
- **Revisit when** pending route PRs pile up: a live-to-live `detectorIds` check in the fidelity
  probe would retire the two-PR rule.

**Amendment (2026-10-29, #6590 / feat-observability-vendor-eval) — monitor-per-cron is replaced
by monitored-where-silence-is-undetectable.** The original monitor-per-cron policy (accepted
2026-05-15, closing the "35 scheduled workflows with zero did-it-run detection" gap) overshot:
67 monitors at $0.78/seat ≈ $51/mo PAYG on a ~$84 bill, for a product with ~1 active user.
The #6591 telemetry pass (this amendment's evidence base, `monitor-prune-inventory.md`) shows
most seats guard crons whose silence is already visible — artifact-producing content/machinery
crons, muted monitors, and surfaces covered by downstream Better Stack journald pagers.

- **New policy.** A `sentry_cron_monitor` is declared only where the cron's *silence* is
  undetectable elsewhere AND dangerous: substrate/watchdog/wake-path monitors, product-function
  host crons, and security lines. A cron that fails loudly throws to Sentry errors for free; a
  cron whose missed run is visible in artifacts (reports, digests, filed issues) or covered by a
  downstream pager does not earn a seat. New-cron monitors are opt-in per risk, not automatic.
- **Executed scope.** 67 → 24 routed monitors after the PR-A unbind (declared count stays 67 until the PR-B destroy); the 43 pruned labels are inventoried with
  per-row surviving-signal citations in
  `knowledge-base/project/specs/feat-observability-vendor-eval/monitor-prune-inventory.md`.
  Removal follows the two-PR rule: PR-A unbinds via `cron_monitor_alert_unrouted` (this PR);
  PR-B destroys the resources with the README-listed removal edits.
- **Hard constraints honoured.** `scheduled_github_app_drift_guard` retained (Art. 33 latency
  primitive, register-cited); muted `scheduled_anthropic_credit_probe` retained because its
  checkin stream feeds `sentry_alert.anthropic_credit_exhausted`.
- **Re-evaluation.** Re-widen coverage when real multi-user traffic exists or the monitor count
  re-accretes past ~60 (#6590's own revisit criterion), and prune again on any future
  `single-user incident` cost regression.

**Amendment (2026-11-13, IaC token rotation tool) — the rotation path and its store set.**

- The IaC token is rotated by `scripts/rotate-sentry-actions-ro-token.sh --profile iac`, whose
  `iac` `EXPECTED_SCOPES` is the executable copy of §"Why a dedicated Internal Integration"'s
  scope set; `scripts/rotate-sentry-actions-ro-token.test.sh` pins the two against each other.
  Runbook: `knowledge-base/engineering/operations/runbooks/sentry-actions-ro-token-rotation.md`
  §IaC token rotation.
- **Store set, named.** The GitHub repository secret, Doppler `soleur/prd` (the operator-run
  mirror named in the 2026-09-11 amendment) and Doppler `soleur/prd_terraform` (read as
  `SENTRY_IAC_AUTH_TOKEN` by the local Sentry-root workflow, `apps/web-platform/infra/sentry/README.md`).
  A Doppler branch config either inherits the root's value or holds its own copy, so the tool
  writes `prd_terraform` explicitly and classifies every other `prd_*` config that lists the key
  by read-back digest; removal of the own-copy carriers is #12740.
- **Permission form.** The `.auth.scopes` set above carries no `org:ci`, although the form above
  lists `CI=checked`. If a rebuilt integration's token reads back with `org:ci` (or any other
  extra), the tool's exact-equality gate refuses it before any store: uncheck the extra in-page
  and re-read the scopes on the same token.

**Amendment (2026-12-30, #14995) — a seat for a state.** The 2026-10-29 policy gives a seat to a
cron whose silence is undetectable and dangerous. A cron that has such a seat may take a second one
for a *state* it reports, only when all three hold:

- the state has its own response deadline;
- a standing red of the cron's other monitor would hide it, because a monitor that stays red emails once;
- no alert route other than that monitor's own reports it. GitHub's failed-run notice does not count:
  it goes to one account, depends on that account's settings, and does not tell a finding from any
  other red.

First case: `scheduled-egress-injector-findings`, for critical findings with a fix and open advisories
in the egress injector. It reads `ok` only for a measured clean result, so an unmeasured day is red too.

## Consequences

### Positive

- **Deterministic state.** The 4 issue-alert rules' configuration is now
  expressible in code; drift is detectable via `terraform plan` and routable
  through the existing `scheduled-terraform-drift.yml` matrix (follow-up).
  > **Superseded 2026-09-24 (#6612):** no longer a follow-up; the matrix has a sentry leg.
- **Vendor-hosted heartbeat.** Closes #3236 without standing up a separate
  cron-pinger service or changing CI infrastructure.
- **Import-not-recreate posture.** Imports preserve operator-keyed names
  byte-for-byte; Phase 0.5 grep verifies post-merge invariance.

### Negative

- **Beta-provider risk.** v0.15.0-beta2 may yank or change `*_v2` attribute
  shapes. Mitigated by exact-version pin + `lifecycle.ignore_changes` on
  `[conditions_v2, filters_v2, actions_v2, environment, frequency]` for the
  4 imported rules. Re-evaluate at first stable v0.15.0. *(Resolved — see
  Amendment 2026-07-17, #6636: pin is now the stable v0.15.4; the exact-pin +
  `lifecycle.ignore_changes` mitigation carries forward unchanged.)*
- **Dual secret-store posture.** Operators must remember Sentry secrets are
  in GH Actions, not Doppler. Mitigated by README.md cheatsheet at the root.
- **Scope leakage risk.** Future "while we're here" PRs may try to migrate to
  `sentry_alert` (the new unified resource) prematurely. NG9 of the plan
  explicitly forbids this until provider GA. *(GA is now reached (v0.15.4); the
  migration deferral stands on the `monitor_ids` blocker, NOT on GA status — see
  Amendment 2026-07-17, #6636 for the updated re-evaluation criterion.)*

## Escape hatches

If any of the following triggers fire, revert Phase 5 of #3814:

- **DE region smoke test fails.** Phase 0.1.5 does not return a non-empty
  `data.sentry_organization.this.internal_id` against the scratch project.
- **terraform plan shows non-trivial drift on >1 of 4 imported rules.**
  v2-attribute drift is expected and handled by `ignore_changes`; novel
  drift (e.g., the provider rejecting our `name` field) is not.
- **3+ retries fail on `terraform import`** — the provider's import handler
  is incompatible with our rule shape.

Escape-hatch action: leave `configure-sentry-alerts.sh` as source of truth,
mark this ADR `status: rejected`, revert the `apps/web-platform/infra/sentry/`
directory and `.github/workflows/apply-sentry-infra.yml`, and re-evaluate
on next provider release.

## Validation gate

This ADR is validated by:

- **AC7:** `terraform fmt -check` clean; `terraform init -backend=false &&
  terraform validate` passes.
- **AC13:** First `terraform import` of all 4 rules followed by `terraform plan`
  is no-op (modulo lifecycle-ignored v2 drift).
- **AC14/AC15:** API-GET (per `hr-no-dashboard-eyeball-pull-data-yourself`)
  confirms the 8 cron monitors exist and the first scheduled run of each
  workflow produces a recognized check-in.
- **AC16:** One full `reusable-release.yml` cycle ships under Terraform
  management with the audit artifact uploaded.

## DHH dissent (kept for re-evaluation)

DHH-style review at plan time argued for cutting Phase 5 entirely: leave the
working 176-line script alone for 4 unchanging rules; wait for a second
Sentry change before paying IaC ceremony. The decision rejected this for the
current PR because (a) #3815 multi-tenant DPA work assumes the IaC foundation,
(b) the 8-workflow Crons scope closes #3236 independently (a 9th workflow
joins when `scheduled-cf-token-expiry-check` re-schedules). **Re-evaluate
trigger:** if the escape-hatch criteria above fire, the dissent becomes the
operative reframe.

See plan §"Open Questions" OQ4 for the full dissent text and re-evaluation
criteria.

## Addendum — 2026-12-05 (#13559)

The provider-schema statement in the Decision section ("`trigger_conditions` offers ...
`event_frequency_count`") stays true of provider `0.15.7`, but it no longer describes what
Sentry accepts. Since getsentry/sentry PR #129225 (2026-11-19) every workflow create and update
rejects a trigger outside Sentry's WORKFLOW_TRIGGER group with HTTP 400, and
`event_frequency_count` is an action-filter condition. Rules stored before that change keep
firing. New or edited rules use only the four lifecycle triggers, or an empty group to page on
every event; tripwire Guard 5 enforces it. Recipes and the legacy-rule migration:
`apps/web-platform/infra/sentry/README.md` "Trigger conditions Sentry accepts (#13559)";
tracking #13563.
