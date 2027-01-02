# Sentry IaC root

Manages Sentry-hosted infrastructure for `app.soleur.ai`:

- **79 `sentry_alert` rules** (79 alert rules total) — #7650 Phase 2, #7985 Phase 3.4, #8451, #8505, #8630, #8719, #8572, #6428, #9176, #8609, #6129, #9299, #6931, #9823, #8211, #10455, #10548, #9545, #4672, #10914, #12011, #10479, #13366, #13620, #11637, #13891, #13980, #13890, #13946, #9250, #14596, #14379, #14378, #12868, #12668, #15006. 77 are
  fully Terraform-owned (76 of the 78 `sentry_alert` blocks in `issue-alerts.tf`, the other two being the frozen pair below, plus `cron-monitor-failure` in
  `cron-monitor-alerts.tf`): `ignore_changes = [environment]` only, real
  `trigger_conditions` and `action_filters`, read through the non-deprecated
  `organizations/{org}/workflows/` endpoint. A new rule takes an UNUSED `frequency_minutes`
  (this root's convention against a POST-time dedup keyed on action shape +
  frequency; unmeasured on the workflows endpoint — `grep -h frequency_minutes *.tf`). Re-check it after every merge of `origin/main`: a sibling can take the value you picked (#10892 lost 38 to #10898 and shipped 39).

  **TWO are FROZEN (#8451).** `auth-per-user-loop` and `sandbox-startup-failure`
  trigger on `event_unique_user_frequency_count`, which the pinned provider's
  `trigger_conditions` does not offer (upstream
  jianyuan/terraform-provider-sentry issue 950, fixed on main but unreleased). They
  were `sentry_issue_alert` until Sentry removed the legacy alert-rule API (a
  persistent 410 on every plan since 2026-09-18). They are now adopted as
  `sentry_alert` with the trigger carried by type in `legacy_trigger_conditions`
  and `lifecycle { ignore_changes = all }`: any provider write would re-send the
  trigger with `comparison: true` and destroy the threshold, so
  `scripts/sentry-issue-alert-create-tripwire.sh` refuses create/update/replace and
  `scripts/sentry-alert-live-fidelity.sh` pins their live content against the
  committed capture. **Editing these two blocks is inert** — Terraform owns their
  existence only, until #7985's native conversion (2026-12-05, #13559: Sentry now refuses that native trigger on any write, so the pair's exit is the action-filter shape (#13563)). No resource reads the legacy
  endpoint, and `apply-sentry-infra.yml`'s brownout retry was deleted in #8451.

  `configure-sentry-alerts.sh` is NOT deleted, but it is not a repair path: its `rules/`
  endpoint returns 410 and it owns none of the rules; `auth-per-user-loop` is
  repaired by a PUT from the committed capture (#4781). Older rules that terraform
  owns from real `conditions_v2`/`filters_v2`/`actions_v2` include the
  BYOK-delegations rules (`byok-art-33-breach`, `byok-cap-exceeded`, #4364).
  `byok-art-33-breach` uses `action_match = "any"` over three event-lifecycle
  conditions (`first_seen_event` + `reappeared_event` + `regression_event`) so a
  recurring cross-tenant breach re-pages and re-starts the Art. 33 72h clock
  (#4656 item 1 — the only rule here using `"any"`). After every apply,
  `apply-sentry-infra.yml` runs a read-only `assert-byok-rules-exist.sh` liveness
  check asserting both BYOK rules still exist by name (#4656 item 5).
- **33 cron monitors** — vendor-hosted heartbeat for the scheduled GitHub
  Actions workflows that touch secrets (closes #3236). Auto-applied on
  push-to-main via `.github/workflows/apply-sentry-infra.yml`. A monitor for
  `scheduled-cf-token-expiry-check` is deferred until that workflow's
  `schedule:` block is re-enabled (currently manual-dispatch only).
  **Routing (#8630):** every declared monitor is either bound to the one
  `sentry_alert.cron_monitor_failure` workflow in `cron-monitor-alerts.tf` or listed
  with a reason in `local.cron_monitor_alert_unrouted`. The workflow
  emails `issue_owners` → `ActiveMembers` at most once a day per monitor. A
  **muted** monitor environment creates no issue, so it sends nothing even though
  it is routed; mute cannot be set through the provider.
- **1 uptime monitor** (the production app, declared new; the auto-detected 1422253 is deleted through the API; ADR-328) —
  `sentry_uptime_monitor.app` in `uptime-monitors.tf` watches
  `https://app.soleur.ai`, auto-applied on the same push-to-main path. Sentry
  includes one uptime slot and bills each further monitor; marketing-site uptime
  (soleur.ai) is Better Stack's (`../uptime-alerts.tf`).

## Trigger conditions Sentry accepts (#13559)

Since getsentry/sentry PR #129225 (2026-11-19), every workflow create and update rejects a trigger outside Sentry's
WORKFLOW_TRIGGER group with HTTP 400. `event_frequency_count` is an action-filter condition, not a trigger: the
`dsar-workspace-source-unavailable` create failed on `main` with exactly that 400.

- **The rule.** Each element of `trigger_conditions` carries exactly one of `first_seen_event`, `reappeared_event`,
  `regression_event` and `issue_resolved_trigger` (the WORKFLOW_TRIGGER group as provider 0.15.7 models it). Guard 5
  in `scripts/sentry-issue-alert-create-tripwire.sh` refuses any other key, a typeless element, and a value unknown at
  plan time, on every create, update and replace in both `sentry-destroy-required` and `apply`.
- **Page on every event:** `trigger_conditions = []`. An empty trigger group always fires, so every event the action
  filters match can page, throttled by `frequency_minutes` per (rule, issue group). Observed live: the workflows
  `keyward-refusal-or-watch` and `keyward-release` have zero trigger conditions and last fired 2026-12-10 (read 2026-12-14
  from the Sentry workflows API). In the engine, `Workflow.evaluate_trigger_conditions` returns triggered for a group with no
  conditions, and Sentry's own `test_create__validate_triggers_empty` accepts the empty group. It meets the first-event property in
  `knowledge-base/project/learnings/2026-09-24-the-alarm-my-plan-relied-on-could-not-page-and-my-census-read-one-spelling.md`.
  With no trigger narrowing it, the action filters are the rule's only scope, so a rule with empty filters pages on
  everything (`knowledge-base/project/learnings/bug-fixes/2026-06-02-sentry-auth-alert-rules-drifted-to-empty-filters-not-a-red-herring.md`):
  pin the filter in an op-contract test. Example: `dsar_workspace_source_unavailable` (declared in #13561; live once
  `apply-sentry-infra.yml` has applied it on merge).
- **Page past a threshold:** `trigger_conditions = []` plus `event_frequency_count { interval, value }` in
  `action_filters[].conditions`. **Not usable yet:** the projection maps only `tagged_event` in `condition_kinds`
  (`tests/scripts/lib/sentry-alert-projection.jq`), so this shape reds the reference gate until both projection sides
  and a shape-parity row map it (#13563).
- **Lifecycle triggers plus an action-filter frequency does NOT re-page.** Action filters run only after a trigger
  fires, so an open issue swallows every later event.
- **The 36 legacy rules (37 as of 2026-12-04; #13890 migrated `git-data-boot-fatal`).** They still carry `event_frequency_count` in `trigger_conditions` and still
  fire: Sentry validates on write, not on evaluation. Read back 2026-12-05 (read-only GET of `/workflows/`):
  `git-data-boot-warning` and `web-host-github-app-key-boot`, both frequency-only, last fired 2026-11-29, after #129225.
  The 13 art17-shape rules also carry the three lifecycle triggers under `any-short`, so they page on those regardless.
- **Guard 5 refused your edit to a legacy rule.** Any write re-sends the stored triggers and would be a 400.
  - **You edited the block, or something shared with it:** revert the change to that rule's block, or migrate it in the
    same PR (below).
  - **Its block is untouched (the plan update comes from Sentry, or the rule was deleted there):** do not re-send the old
    shape; Sentry's editor passes the same validator, so a live save already dropped the frequency trigger. Migrate the
    block (below).

  Migration, by shape:
  1. art17 (three lifecycle triggers + `event_frequency_count {1h, 0}`, 13 rules) and frequency-only `{i, 0}` (17 rules) ->
     `trigger_conditions = []`: same paging.
     Frequency-only `{i, v>0}` (6 rules: the `auth_*_burst` trio, `haiku_no_text_block_rate`,
     `legal_acceptance_failure_burst`, `web_private_nic_boot_gate`) -> the native threshold shape is blocked on the
     projection (#13563). If one must be written before then, use `[]` and accept that it pages from the first event
     (throttled by `frequency_minutes`) instead of past its threshold: over-paging is recoverable, a rule Guard 5 keeps
     unwritable is not. Note the trade-off on #13563, and put a comment on the block that points to #13563 so its
     threshold is restored there. The frozen pair -> the action-filter shape (#13563): the #7985 native trigger is refused too.
  2. Regenerate that rule's `alert-reference.json` entry (`REGEN_CMD` in `scripts/sentry-alert-reference-gate.sh`, or
     edit `triggerConditions`/`triggerLogicType` and let the PR-time gate prove them).
  3. Update any op-contract test pinning the shape
     (`grep -l event_frequency_count apps/web-platform/test/sentry-*op-contract*.test.ts`).
  4. Acknowledge the shrink with `[ack-destroy]`, after checking what it covers. Migrating an existing rule shrinks its
     `trigger_conditions` list, and `tests/scripts/lib/destroy-guard-filter-sentry.jq` counts every removed element as a
     nested delete, so `sentry-destroy-required` stays red without the ack. Creating a rule with `[]`
     removes nothing and needs no ack. The ack reaches only the destroy gates, never Guard 5.
     - **It is one repo-wide token.** Every apply-* destroy gate the merge triggers reads the same line: the Sentry
       destroy gate and `apply-web-platform-infra.yml`'s. It acknowledges ALL
       destructive changes in each of those plans, not just your trigger list. The gate output lists only
       resource-level deletes and forgets, never nested removals, so a dropped action or filter hides inside the count.
     - **Before you add it, check both plans** with the gates' own counters. Build the Sentry plan JSON per "Drift
       detection" below (`/var/tmp/sentry-plan.json`), then:

       ```bash
       jq -c -f "$(git rev-parse --show-toplevel)/tests/scripts/lib/destroy-guard-filter-sentry.jq" /var/tmp/sentry-plan.json
       ```

       `nested_deletes` must equal the number of trigger elements your migrated rules drop. Any excess is another
       removal (an action, a filter condition, a whole filter, or a legacy trigger, on any rule), and the ack would
       release it too: find it in the plan before you ack. `apply-web-platform-infra.yml` also runs on the merge of
       every Sentry PR (`sentry/` is under its push paths), so from `apps/web-platform/infra`, after `terraform show -json tfplan > tfplan.json`:

       ```bash
       jq -c -f "$(git rev-parse --show-toplevel)/tests/scripts/lib/destroy-guard-filter-web-platform.jq" tfplan.json
       ```

       `reboot_updates` must be 0: never ack a reboot-forcing update (the workflow's own error says so, because the
       ack would reboot a production host unattended; use the operator maintenance-window apply). `resource_deletes`
       and `nested_deletes` must each be 0 or a change you intend, since the ack releases them too.
     - **The exact form.** A line holding only `[ack-destroy]`, in a commit BODY on the branch (not the subject), for
       example `git commit --allow-empty -m "<subject>" -m "[ack-destroy]"`.

  Guard 5 is never bypassed.
- **Manual workflow writes.** The drift issue's PUT/POST remedies (`scheduled-sentry-alert-drift.yml`) and the
  live-fidelity script's re-create recipes are not guarded. For a legacy rule, a PUT or POST that re-sends
  `event_frequency_count` as a trigger now gets the same 400: send the migrated shape.
- **The check loop.** Guard 5 needs a full-root plan, so the `sentry-destroy-required` job is the loop; it does not upload the plan
  JSON. To check locally, build one per "Drift detection" below (`terraform show -json`, using the Local invocation creds below) and
  run `bash scripts/sentry-issue-alert-create-tripwire.sh <plan.json>`.
- **Provider bump.** Re-derive the provider's native trigger keys, then move `GUARD5_ALLOW` in the tripwire, the
  suite's set-identity and provider-version pin (G5-11 in `tests/scripts/test-sentry-alert-adoption-guards.sh`), the
  `every_event` RED row (G5-6) and `def lifecycle` in the projection together. Once a release models `every_event`,
  switch `dsar_workspace_source_unavailable` to it (#13563 records both switch conditions).

## Diagnostic rule: `agent-auth-failure` (temporary, #10455 / #10548)

`sentry_alert.agent_auth_failure` (`issue-alerts.tf`, `frequency_minutes = 40`) routes the event that
`server/agent-auth-failure.ts` records when the Claude CLI's auth-failure reply (`Not logged in · Please run /login`) is seen
on either runner; the Sentry issue and the pino line come from that emit, not from this rule. Once this change is applied
(merge, then `apply-sentry-infra.yml`) the rule's one action is an `issue_owners` email with the `NoOne` fallthrough (the
provider rejects a rule with no action), which resolves to no recipient while the project has no Sentry ownership rule
(last measured 2026-09-06; a retry with the read-only token on 2026-10-29 got 403, so it has not been re-measured).
That covers this rule only. Sentry's vendor-default workflow "Send a notification for high priority issues" (id 566201, not
managed by Terraform; captured 2026-09-09 as an `issue_owners` email with the `ActiveMembers` fallthrough, triggered by a new
high-priority issue or by an existing one that Sentry re-marks as high priority) can still email active members, and the
agent-auth issue (WEB-PLATFORM-C8) was `level=error`, priority `high` when read on 2026-10-29. The emit is
`reportSilentFallback(null, { feature: "agent-auth", op: "cli-auth-failure", ... })`; the literal `null` first argument keeps
it off the pino-mirror path (#8629). It carries ten closed-enum tags and nothing else (no key material, env value, message
body, user or workspace id, path). Read the events with the commands below; no scheduled check reads them.

**Decode the event.** This README is the one copy of the decode table; `issue-alerts.tf` points here. Terms first:

- `runner`: `legacy` (`server/agent-runner.ts`) or `cc-soleur-go` (`server/cc-dispatcher.ts`).
- `credential_scheme`: `api_key` (the leased credential is an Anthropic API key, env `ANTHROPIC_API_KEY`) or `oauth_token`
  (a Claude subscription token, env `CLAUDE_CODE_OAUTH_TOKEN`).
- `auth_env_present`: whether that scheme's variable was a non-empty string in the options handed to the SDK. `unknown`
  means the options were unreadable at the time (the field says nothing).
- `auth_mode`: the persisted engine binding of the conversation, `managed` or `api-key`; `unbound` = no engine-run row
  (an old or unbound conversation); `unknown` = the lookup failed, timed out (1.5 s) or returned a value outside the list.
- `cli_key_source`: the `apiKeySource` the CLI itself reports in its `system`/`init` message, taken from a closed list
  (the SDK's `ApiKeySource`; a parity check in `test/agent-auth-failure-matcher.test.ts` keeps it equal).
- `seccomp_artifact`: `base` or `unixdeny` (the AF_UNIX-deny profile); `outer_wrap`: a spawn hook wraps the CLI process;
  `sandbox`: the SDK sandbox is `on` or `off`; `has_egress`: the session was built with network egress (a build-time
  flag, not a reachability result).

| Tags | Reading |
|---|---|
| `auth_env_present=false` | The built agent env had no usable credential variable: look at the lease value or scheme, not the CLI. |
| `credential_scheme=api_key`, `auth_env_present=true` and `cli_key_source=none` | The key variable was in the options but the CLI process reports no credential source: a spawn or env hand-off problem (read `outer_wrap`, `sandbox`, `seccomp_artifact` next). |
| `credential_scheme=api_key`, `auth_env_present=true` and `cli_key_source` is `ANTHROPIC_API_KEY` | The CLI saw the key and the API refused it: invalid or revoked key, or an account state. UNVERIFIED locally: only `none` has a captured fixture. |
| `credential_scheme=oauth_token` | the SDK documents `cli_key_source=none` as "no API key in use, e.g. claude.ai OAuth login", so it does NOT mean "no credential" here: read `match_kind` instead (`oauth_token_revoked`, `session_expired`, or `not_logged_in`). |
| `cli_key_source` is `/login managed key` | The CLI is using a key created by its own `/login` flow rather than the injected variable: unexpected for this server, record it. |
| `cli_key_source=unknown` | The `init` message was not seen or carried a value outside the closed list: no conclusion from this field. |
| `cli_key_source` of `user`, `project`, `org`, `temporary` or `oauth` | The SDK documents these as legacy members that current CLIs never emit: an unexpected value, record it. |
| `cli_key_source` is `apiKeyHelper` | A configured helper command supplied the credential. The agent options set `settingSources: []` and nothing in this repo configures a helper, so this is unexpected too. |
| `auth_mode=unbound` / `unknown` | No engine-run row for the conversation / the lookup failed or timed out: no conclusion from this field. |
| `seccomp_artifact`, `sandbox`, `has_egress` | Posture dimensions for comparing runs where the failure appears and where it does not (for example the `agent-sandbox-unix-deny` flag OFF vs ON). |
| `match_kind` | `not_logged_in` (the CLI saw no credential); `invalid_api_key`, `oauth_token_revoked`, `session_expired` (a credential was presented and refused or lapsed); `structured` (the SDK's own `authentication_failed` code with no recognised text). |

**When you read an event (responder steps).**

1. Open the event in Sentry (or run the read command below) and read the ten tags with the table above. Do not look for a message body, user or path: none is sent.
2. Record a new tag tuple as a comment on #10455 (the lifecycle clock below runs from the first event, 2026-10-27T09:01Z).
3. **Resolve the issue after recording the tuple; never archive or ignore it.** Every event shares one Sentry issue, and a
   benign one (a single tenant's own revoked key: `invalid_api_key` or `oauth_token_revoked`) groups with the real outage
   signal, so an archived issue would also hide the next real event.
4. The event is deduplicated, so its absence is not proof of health: at most one event per user and tuple per 5 minutes, at most
   10 per 5 minutes process-wide (a handful of accounts with a revoked key can fill that cap, because one account can hold
   several tuples), and the pdf chapter router and the scheduled Inngest agents are not observed. A cap-suppressed event
   leaves no trace.
5. Hand the cause to #11086; do not extend this diagnostic with new tags without a new plan.

**Read the events** (read-only; the token never appears in argv, and the `field=` projections are needed for Discover to honour
`query`; `scripts/sentry-issue.sh` is the hardened reader for issues and host events, this is the shape for these tags):

```bash
doppler run -p soleur -c prd -- bash -c 'curl --disable --noproxy "*" --proto "=https" -m 30 -fsS --config - -G \
  "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/" \
  --data-urlencode "query=feature:agent-auth op:cli-auth-failure" --data-urlencode "statsPeriod=24h" \
  -d dataset=errors -d per_page=100 -d field=timestamp -d field=runner -d field=credential_scheme \
  -d field=auth_env_present -d field=auth_mode -d field=cli_key_source -d field=seccomp_artifact \
  -d field=has_egress -d field=sandbox -d field=outer_wrap -d field=match_kind \
  < <(printf "header = \"Authorization: Bearer %s\"\n" "$SENTRY_ISSUE_RO_TOKEN")' | jq '.data'
```

**Second sink** (if Sentry capture is the broken part): the same call writes a pino error line, a JSON object carrying the
same ten keys plus `feature` and `op`, shipped to Better Stack. The line is double-encoded, so decode it before filtering:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h --grep cli-auth-failure \
  | jq -r '.raw | fromjson | select(.feature == "agent-auth")'
```

A fault inside the diagnostic itself is visible as one constant `logger.warn` line per probe, per tap or per process
(`auth-failure probe:` observer error or construction failure, `auth-failure tap:` observer error or "not installed" (the
diagnostic is blind for that Query, for example after an SDK change), `auth-failure matcher:` unreadable message); these are
breadcrumbs and never Sentry events, so search Better Stack for them by text. An empty read is therefore not proof of health
until none of these lines is present.

**Lifecycle.** This is a temporary diagnostic, and its clock runs from the first real event, 2026-10-27T09:01Z (its tag tuple
was recorded on #10455 on 2026-10-29). Step 1 (#11085) takes effect when this change is applied on merge: the rule's push is
dropped by changing its single action's fallthrough to `NoOne`, and the Sentry issue and the pino line are kept. Step 2 removes
the rule, its `alert-reference.json` entry, these README lines, both guard tests, the wiring pins, the widened source-pin regex
and the other items of the removal checklist in the header of `server/agent-auth-mode.ts`, when the root-cause fix merges or on
2026-11-26 (30 days after the first event), whichever comes first. #11085 is reviewed on 2026-11-30 at the latest, whether or
not step 2 has happened.

## Origin TLS paging: `origin-tls-event` (#10479, ADR-321)

`sentry_alert.origin_tls_event` (`issue-alerts.tf`, `frequency_minutes = 47`) emails the issue owners (`ActiveMembers` fallthrough) on
ANY event tagged `feature=origin_tls`, which `server/origin-tls.ts` is the only emitter of (`op=listen` incl. `phase=runtime` /
`reason=unexpected-close`, `op=load`, `op=create`, `op=cert_expiry`, which fires only at a container start within 90 days of expiry). Its only filter is the feature tag, so a future op is paged by
default; `test/sentry-origin-tls-alert-op-contract.test.ts` derives the literal from the emitter. The rule is DECLARED in the change
that added it and takes effect only once `apply-sentry-infra.yml` has applied it on merge. A dead `:443` that raises no event (docker-proxy
or iptables failure) is not covered: the Better Stack monitors remain the detectors for that. Resolve the Sentry issue after the cause is fixed,
never archive it (an archived issue fires no trigger).

ADR: [ADR-031 — Sentry alert and cron monitor configuration as IaC](../../../../knowledge-base/engineering/architecture/decisions/ADR-031-sentry-as-iac.md)

Plan: [feat-sentry-monitors-alerts-adapt-plan.md](../../../../knowledge-base/project/plans/2026-05-15-feat-sentry-monitors-alerts-adapt-plan.md)

## Authentication

Unlike the main `apps/web-platform/infra/` root (which uses Doppler `prd_terraform`
for HCloud/Cloudflare/Resend tokens), Sentry secrets live in **GitHub repository
secrets**:

- `SENTRY_AUTH_TOKEN` — auth-token for the provider (project:write scope for apply,
  project:read for plan-only).
- `SENTRY_INGEST_DOMAIN`, `SENTRY_PROJECT_ID`, `SENTRY_PUBLIC_KEY` — DSN-derived,
  consumed by the workflow check-in steps. Not read by Terraform.
- `SENTRY_ACTIONS_RO_TOKEN` — the org-level read-only Internal Integration
  `actions-read-prd` (`[event:read, org:read, project:read]`, ADR-031 amendment
  2026-09-11). Read by `scripts/followthroughs/*.sh` via the sweeper and by the
  fresh-host boot-trail step; not read by Terraform. Repository secret only, never
  mirrored into Doppler. Rotation:
  `knowledge-base/engineering/operations/runbooks/sentry-actions-ro-token-rotation.md`.

R2 backend credentials follow the `#14331` Tier-A / Tier-B split on the
`soleur-terraform-state-pr-readable` bucket (see ADR-031 §secret-store-divergence
and ADR-320):

- **CI apply and scheduled drift:** Tier-B
  `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY` from Doppler
  `soleur-infra-privileged/prd` (Object Read & Write on `soleur-terraform-state`
  and `soleur-terraform-state-pr-readable`). `apply-sentry-infra.yml::apply`
  refuses to fall back to the read-only Tier-A pair.
- **PR destroy check (`sentry-destroy-required`) and local read-only plans:**
  Tier-A read-only pair from Doppler `soleur/prd_terraform` (`AWS_ACCESS_KEY_ID`
  / `AWS_SECRET_ACCESS_KEY`, Object Read only on
  `soleur-terraform-state-pr-readable`, swapped in `#14331` step O2).
(The drift leg reads the Sentry token from the same repository secret as the apply.)

**ADR-320 / `G9b` closed allowlist (`tests/scripts/test-infra-privileged-tier-census.sh`):**
Because this root's state is PR-readable (`soleur-terraform-state-pr-readable`), CI
enforces a closed allowlist of `resource` (`sentry_alert`, `sentry_cron_monitor`,
`sentry_project`, `sentry_uptime_monitor`, plus strictly one non-multiplied
`sentry_key.bastion_identity` per CTO F12 until `2027-03-13`), `data`
(`sentry_project`, `sentry_project_issue_stream_monitor`), `variable`
(`sentry_org`, `sentry_project`, `sentry_region`), and `output`
(`bastion_identity_dsn`) blocks, and refuses `module`, `ephemeral`, `check`,
`provisioner`, `.tf.json`, `.tofu*`, `*override*`, auto-loaded var files,
subdirectories, symlinks, BOM, `/* */` block comments, `<<` heredocs, `\u`/`\U`
escapes, and multi-line block headers. Verify edits locally with
`bash tests/scripts/test-infra-privileged-tier-census.sh`.

## Local invocation

```bash
cd apps/web-platform/infra/sentry

# Read-only local plan / alert-reference.json regen only (never apply locally —
# use_lockfile = false). Uses least-privilege Tier-A read-only R2 credentials
# from soleur/prd_terraform (post-#14331 step O2: Object Read only on
# soleur-terraform-state-pr-readable) — no Tier-B prod-write creds or personal
# token mint needed.
# Export each individually — `doppler secrets get` on the installed CLI does NOT
# support the `--no-quote`/`--format env` combo.
export SENTRY_AUTH_TOKEN="$(doppler secrets get SENTRY_IAC_AUTH_TOKEN --plain -p soleur -c prd_terraform)"
export AWS_ACCESS_KEY_ID="$(doppler secrets get AWS_ACCESS_KEY_ID --plain -p soleur -c prd_terraform)"
export AWS_SECRET_ACCESS_KEY="$(doppler secrets get AWS_SECRET_ACCESS_KEY --plain -p soleur -c prd_terraform)"

terraform init -input=false
terraform plan
```

## First-time import — COMPLETE, runbook retired (#7590)

First-time adoption of the issue-alert rules is done. Since #7650 Phase 2 this root
declared **29 `sentry_alert` + 2 `sentry_issue_alert`** resources (it was 29
`sentry_issue_alert`). Since #8451 the last two are adopted as frozen
`sentry_alert` blocks (see the top of this file), so every rule is a `sentry_alert`.

`git-data-boot-warning` WAS a third `sentry_issue_alert` — it landed after the
Phase 2 adoption capture was taken and so was never in that migration's scope.
Phase 3.4 (#7985) migrated it, which took this paragraph to 28 + 2. It now
says 29 + 2 because #7989 ADDED a rule (`ops_email_delivery_failure`) rather than
migrating one — the only entry here whose +1 is a new rule, not a type change.
(That was the count before #8451; #8442 then added `art17_erasure_incomplete`,
and #8451 adopted the last two as frozen `sentry_alert`, so the root declares 32
and 0. #8505 then added `anthropic_credit_exhausted`, a new rule, taking it to 33; #8630 added
`cron_monitor_failure` in `cron-monitor-alerts.tf`, taking the root to 34; and #8719 added
`spawn_agent_dead_letter`, taking it to 35; #6428 added `image_freshness_mismatch`, taking it to 36; #8572 added `git_data_host_key_pin_fault`, taking it to 37; #9176 added `inngest_provision_failure`, taking it to 38; #8609 added `web_host_github_app_key_boot` and `ci_deploy_github_app_key`, taking it to 40; #6129 added `image_verify_failed`, taking it to 41; #9299 added `inngest_provision_degraded`, taking it to 42. The current count
is at the top of this file, pinned by T25.)
Historical note, kept because this count has been wrong twice: this paragraph
said **2** until 2026-09-06 (#7826) while line 5 of this same file

The 27 were adopted by CONFIG-BLOCK adoption, not by a `terraform import`
command: 27 `import { to = sentry_alert.<n> }` blocks paired with 27
`removed { from = sentry_issue_alert.<n>  lifecycle { destroy = false } }`
blocks, landed on the branch and applied in ONE merge. That shape is not a
stylistic choice — `terraform import` REQUIRES an existing config block, and
`main` had zero `sentry_alert` blocks, so a pre-merge import could never have
run against `main`. `required_version` is `>= 1.9` for the same class of
reason: on an older CLI a `removed` block plans a DESTROY of the live rule
rather than a forget. **Do not lower it.**

Those `import{}`/`removed{}` blocks were REMOVED by #7826 (2026-09-06), once
the hard precondition held on `main`: `terraform state list` showing 27
`sentry_alert.` addresses in an exact 1:1 with the 27 resource labels, the three
surviving `sentry_issue_alert` addresses disjoint from all 27 `removed{}`
from-labels, and `scripts/sentry-alert-live-fidelity.sh` PASSing field-for-field.
Until then, removing an `import{}` whose address was never imported would have
turned it into a planned CREATE colliding with the live rule — and removing a
`removed{}` whose forget never committed would have planned a DESTROY of one.

The step-by-step import runbook that stood here was retired for two reasons,
both of which made it actively misleading rather than merely obsolete:

1. It was stale by 25 resources — it described importing "the 4 issue-alert
   rules" created by the legacy `configure-sentry-alerts.sh`.
2. It extracted rule ids from an `<!-- ids: ... -->` manifest that the audit
   script no longer emits. Sentry DEPRECATED the project-scoped rules API the
   manifest was built from, and its replacement (`organizations/{org}/workflows/`)
   uses a DISJOINT identifier space — so a manifest repointed at the new
   endpoint would have kept its name and shape while silently changing
   meaning.

If a future rule ever does need adopting, read its id from the Sentry API or
from the Terraform provider directly, not from an audit report:

```bash
doppler run --project soleur --config prd --command '
  curl -s -H "Authorization: Bearer $SENTRY_IAC_AUTH_TOKEN" \
    "https://${SENTRY_API_HOST}/api/0/organizations/${SENTRY_ORG}/workflows/" \
  | jq -r ".[] | \"\(.id)\t\(.name)\""'
```

Note `SENTRY_IAC_AUTH_TOKEN`, not `SENTRY_AUTH_TOKEN`: Doppler `prd` holds
both, they are different credentials, and CI feeds the former into an env var
named after the latter.

## Cron monitors — adoption COMPLETE (#7590)

This section previously read "the 8 `sentry_cron_monitor` resources do not
exist in Sentry yet" and described the first apply creating them. True at
authoring, actively misleading now: the root declares **33** of them (67 → 24 after the #6590 silence-doctrine prune — feat-observability-vendor-eval PR-B destroyed the 43 low-catch-value monitors; their emitters still void-post by design, registered in `apps/web-platform/test/server/inngest/pruned-monitor-slugs.ts`), all live
once `apply-sentry-infra.yml` runs,
and the audit's Class D machinery exists precisely *because* live monitors can
outrun the `.tf` that declares them — a monitor Terraform never declared is
spend no apply can reclaim.

Re-derive rather than trusting the number:

```bash
grep -c '^resource "sentry_cron_monitor"' apps/web-platform/infra/sentry/*.tf
```

- Adding a monitor is a five-ledger update, not one edit — the tf resource,
  the heartbeat (`monitor-slug:` or `SENTRY_MONITOR_SLUG`), the
  `NON_INNGEST_MONITORS`/`SENTRY_MONITOR_SLUG` registration in
  `function-registry-count.test.ts`, the count prose here and in
  `sentry-monitors-audit.sh`, and the `github -> sentry` edge counts in
  `knowledge-base/engineering/architecture/diagrams/model.c4` (parity-gated by
  `plugins/soleur/test/c4-count-parity.test.sh`). Miss a ledger and a
  different gate goes red post-merge (#8586).

### Adding or removing a cron monitor — the two-PR rule (#8630)

A monitor's detector id does not exist until its first apply, and the
projection floor in `tests/scripts/lib/sentry-alert-projection.jq` refuses to
route an id that is not known at plan time (a same-PR route would turn `main`
red after a complete apply). So routing a new monitor takes two PRs:

1. **PR 1** declares the `sentry_cron_monitor` and adds
   `<label> = "route after first apply (#N)"` to `local.cron_monitor_alert_unrouted`
   in `cron-monitor-alerts.tf`, where `#N` is the monitor's tracking issue.
2. **PR 2**, after PR 1's apply, moves the label into
   `sentry_alert.cron_monitor_failure.monitor_ids` and regenerates
   `alert-reference.json` from the `sentry-alert-reference-expected-<run>` CI
   artifact (the `detectorIds` change).

- **Removing a monitor** also takes two PRs, the add rule in reverse: PR A moves
  its label from `monitor_ids` to `cron_monitor_alert_unrouted` (and regenerates
  `alert-reference.json`); PR B deletes the `sentry_cron_monitor` and its unrouted
  entry. Do not do both in one apply: Terraform orders an update that depends on a
  destroyed resource AFTER the destroy, so the monitor would be deleted while the
  workflow still binds it — and whether Sentry accepts that is unmeasured. PR B also
  owes three edits a bare delete misses: remove any `NON_INNGEST_MONITORS` exemption in
  `function-registry-count.test.ts` (its `(c3)` guard reds on a stale entry), put
  `[ack-destroy]` alone on a line in a commit BODY (never a subject, never the PR body
  alone), and move the count citations that T25 and `c4-count-parity` read (this
  README, the audit-script comment, `model.c4` and `model.likec4.json`).
- **A monitor deleted outside Terraform** is recreated by the next plan with an
  id that does not exist yet, and the projection floor then refuses every Sentry
  plan. Recover by moving its label to `cron_monitor_alert_unrouted`, letting the
  apply recreate it, and routing it again in the next PR.
- **An apply run stuck in `waiting` is a runner or concurrency stall, not an approval**: `infra-privileged` has no
  reviewers, so a run with zero steps for many minutes is not waiting on a person. Do not read the environment's
  deployments list as proof it applied (its `log_url` may belong to another workflow); read the live Sentry object. For
  a non-destroy change, cancelling the stuck run lets the next main push run apply full-root main. A destroy needs the
  ack-carrying run, so recover by `gh run rerun` of that run after checking nothing newer landed under `infra/sentry`
  (never `workflow_dispatch`, which carries no commit message and so no ack).

The routing-parity guard
(`apps/web-platform/test/server/inngest/sentry-cron-monitor-routing-parity.test.ts`)
fails any PR that leaves a declared monitor in neither list. Until PR 2 lands,
the audit's Class A lists the pending monitor in its dated report (the
`class_a_pending_labels` partition — report-visible but `::warning::`-silent)
on each `apply-sentry-infra.yml` run. That audit runs BEFORE
the apply, so on the run that merges a routing change it still reports the
pre-apply state.

Read the live route (read-only; confirms the binding and when it last fired):

```bash
doppler run --project soleur --config prd --command '
  curl -s -H "Authorization: Bearer $SENTRY_IAC_AUTH_TOKEN" \
    "https://${SENTRY_API_HOST}/api/0/organizations/${SENTRY_ORG}/workflows/" \
  | jq ".[] | select(.name==\"cron-monitor-failure\") | {id, enabled, lastTriggered, detectors: (.detectorIds | length)}"'
```

`lastTriggered` is the only evidence the route fires; nothing reads it on a
schedule (decision DC-5 in the #8630 spec).

### Founder legal-acceptance paging (#12011)

Two rules in `issue-alerts.tf` email the web card's failure signals (`feature=legal-acceptance`):
`legal-acceptance-failure-burst` (matches `decide_rejected` and `reauth_failed`, 3 events in one hour, `frequency_minutes = 45`,
PROVISIONAL until the flag has run for 14 days) and `legal-acceptance-row-without-event` (`op=row_without_event`, re-pages on
every event, `frequency_minutes = 46`). Neither matches the feature alone, so the per-row `op=accepted` liveness event never
emails, and the `page_read_failed` op (a founder page could not read its rows) is a non-paged op that neither rule matches.
The `row_without_event` rule is inert until the PR-D verify endpoint emits `row_without_event`: nothing emits it today. Both bind the project issue stream (detector already exists), so the rules and their `alert-reference.json` entries land
in one PR; they are not live until `apply-sentry-infra.yml` has applied them. The op set is held equal to the server source by
`test/sentry-legal-acceptance-alert-op-contract.test.ts`.

### Approval decision not confirmed (#14596)

`approval-decide-failed` emails when the browser got no confirmation of an Owner's Approve, Deny or Revoke, or the server failed
to record it. Two filter groups, empty trigger group, `frequency_minutes = 57`:

- `feature=approval-queue` AND `op` in `approval-decide-client-failed,approval-decide-failed`. The first op comes from the browser
  and carries one closed reason in its message; it is silent until the browser SDK starts in the production build (#14616). The
  second comes from the server.
- `feature=approval-queue` AND `op=approval-decide-refused` AND `refusal=privilege`: the database refused the call itself, for
  example after a lost grant. `refusal=rpc_refused` is left out: one user can cause it with made-up ids. Each value of
  `refusal` is its own Sentry issue.

Resolve an issue of this rule after triage, never archive it: an archived issue fires no trigger.

An answer can come too late, so do not say that nothing was recorded from the email alone. The server writes one line per answer of
the database; choose a window that starts before the email:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep SOLEUR_APPROVAL_DECIDED
```

An event from the server has an `approval_id` tag, but its click has no line: the line is written only after the database
answered. A line with the same `approval_id` belongs to another click. Only one written after the event, with the `decision`
the Owner wanted, shows that a later try was recorded. The browser's report has no id: look for a line near its time.
`outcome` says what a click did: `decided`, `revoked` and `unchanged` mean that this decision stands; any other outcome
recorded nothing for this click. No line does not prove that nothing was recorded: the database's answer can be lost before the line is
written. The request's own page shows its current state. The ops and tags are held equal to the source by
`test/sentry-approval-decide-failed-alert-op-contract.test.ts`.

### Repo-setup and repo-create indeterminate outcomes (#14379)

Two rules in `issue-alerts.tf` email org `ActiveMembers` when a GitHub or membership fault prevents deciding repository
authorization on `/connect-repo`, Start Fresh, or Settings Reconnect (all emitted via `INDETERMINATE_REPORT` in
`server/repo-connect-responses.ts`):

- `repo-setup-caller-write-indeterminate` (`frequency_minutes = 58`, `trigger_conditions = []`): `feature` in
  `repo-setup,repo-install,repo-detect` AND `op=caller-write-indeterminate`.
- `repo-create-caller-create-indeterminate` (`frequency_minutes = 59`, `trigger_conditions = []`): `feature=repo-create`
  AND `op=caller-create-indeterminate`.

Measured 2026-12-25 (7 days post-#14353 deploy): 0 events over 14d in Sentry Discover and 0 rows over 168h in Better
Stack. Both use `trigger_conditions = []` per Guard 5 (`#13559`; see `#13563` for action-filter count thresholds) and
are pinned against `INDETERMINATE_REPORT` by `test/sentry-repo-indeterminate-alert-op-contract.test.ts`.

### Periodic repo-binding re-verification (#14378)

`repo-binding-recheck` (`frequency_minutes = 64`, `trigger_conditions = []`, `feature=repo-binding-recheck`) emails org
`ActiveMembers` when `server/inngest/functions/cron-repo-binding-recheck.ts` emits a counts-only drift or probe-failure
signal (`recheck-failed`, `bindings-failed`, `bindings-indeterminate`), mirroring `workspace-sync-health` (#4882).
Pinned against `RECHECK_SENTRY_FEATURE` by `test/sentry-repo-indeterminate-alert-op-contract.test.ts`.
`sentry_cron_monitor.cron_repo_binding_recheck` is declared routed in `sentry_alert.cron_monitor_failure.monitor_ids`
(removed from `local.cron_monitor_alert_unrouted`, Ref `#13980`) — emailing `issue_owners` falling through to
`ActiveMembers` at most once per ~24 h per monitor (`frequency_minutes = 1441`) — and takes effect once
`apply-sentry-infra.yml` applies on merge.

### The web conversation's GitHub token (#12668)

The shell of a web conversation holds a GitHub token with read permissions only, for the connected repository only. Two rules
in `issue-alerts.tf` email org `ActiveMembers` when that token goes wrong (both with `trigger_conditions = []`):

- `installation-token-scope-mismatch` (`frequency_minutes = 66`): `feature=github-app` AND
  `op=installation-token-scope-mismatch`. GitHub answered a read-only request with a level above read or with no levels,
  answered a write request for one repository (the web pull request tool or the merge tool, #14893) with a level that was not asked for or with no levels object,
  or named another repository. Extra permission names at read are accepted and raise no event. Nobody got it, and the server asked GitHub to revoke it. Tag `cause`: `permissions_missing`, `level_not_read`,
  `level_not_asked` or `repository_mismatch`. No such event is expected.
- `mint-gh-token-refused` (`frequency_minutes = 1443`): `feature=cc-dispatcher` AND `op=mint-gh-token` AND `status=422`. GitHub
  refused the token, so the conversation's shell has no GitHub access. Either the installation has not accepted one
  of the read permissions, or the repository was renamed or removed from the installation. The approved push tool can still work
  when GitHub confirms the installation.

**Triage: count installation ids, not emails.** The throttle is per Sentry issue, and one issue holds the events of all
installations, so one email can stand for many customers, and one customer can cause an email every day. Open the issue and list the different values of `installationId` in the events' `extra`. One installation:
look at its repository and its accepted permissions, and ask that Owner to accept them. Several installations
with `status=422`: suspect our permission list (`CC_SANDBOX_TOKEN_PERMISSIONS` in `server/cc-dispatcher.ts`) or the App's
settings before any customer. Several with a scope mismatch: suspect a change in GitHub's answer, and read `permissionLevels`
in `extra`, then look for `op=revoke-installation-token` in the same minutes: that event says the revoke failed, so the token
stays valid at GitHub for up to an hour. A 422 together with `op=cc-push-installation-check` and `cause=not_found` means a renamed
or removed repository; without that event the check may not have run, because it needs the approval queue.
Resolve the issue after triage, never archive it: an archived issue fires no trigger.

A third event has no rule on purpose. `op=bash-github-refused` (warning, tag `code`) says that GitHub refused a push or a `gh`
write from the shell. That is the token doing its job, and shell output can be forged, so it is read on demand:
`scripts/followthroughs/readonly-shell-token-12668.sh` prints the last 24 hours of all three. The two rules are held equal to
the source by `test/sentry-installation-token-alert-op-contract.test.ts`.

### Git-data erasure re-drive paging (#10914)

Two rules in `issue-alerts.tf` email the cron's Art. 17 signals: `git-data-erasure-redrive-escalation`
(`feature=cron-git-data-erasure-redrive` AND `escalation` in `20d,28d`, `frequency_minutes = 360`) and
`git-data-erasure-redrive-no-progress` (`reason=no_erasure_progress`, `frequency_minutes = 720`). Both bind the project
issue stream, whose detector already exists, so the rules and their `alert-reference.json` entries land in ONE PR. What
they cannot cover is a dead OR FAILING cron (a dead cron emits no event; a heartbeat `?status=error` and the stage-failure ERROR
events match neither rule): that is the cron monitor's job, and its detector id does not exist
until `sentry_cron_monitor.scheduled_git_data_erasure_redrive` has been applied, so routing it is the second PR of the rule
above; that second PR (#10914) has moved `scheduled_git_data_erasure_redrive` from `cron_monitor_alert_unrouted` into
`sentry_alert.cron_monitor_failure.monitor_ids` and regenerated `alert-reference.json` from the `sentry-destroy-required` artifact, after
30 consecutive `ok` check-ins. The rules are not live until `apply-sentry-infra.yml` has applied them;
the issue closes on `scripts/sentry-alert-live-fidelity.sh` PASS against the live org plus a forced test event.
`sentry-alert-live-fidelity.sh` compares rule config only and fires nothing; the owner-gated no-SSH procedure that proves
delivery (one synthetic event, the rule's `lastTriggered`, a named human confirming the email) is in the git-data runbook
(`knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md`, "Proving delivery with a forced event").

### Git-data store unavailable paging (#13891)

`git-data-unavailable` in `issue-alerts.tf` emails on `op` in `git-data-unavailable,git-data-store-tip-rescued`
with an empty trigger group (`trigger_conditions = []`; Sentry refuses `event_frequency_count` as a trigger, #13559)
and `frequency_minutes = 180`. Every matching event is eligible and the first one pages at once, but the rule sends
at most one email per Sentry issue per 3 h. Events from other users inside that window do not page, so on every page read
the tag values (`scripts/sentry-issue.sh --tag-values <issue> user_id_hash`) to find everyone hit. The emitter is
`server/git-data-availability.ts`. It pages on a classified unavailability: one message-path event when a
host-only marker stays after a failure (the overlay fetch failed, so the user's session started without their latest
saved project history, or the session-end save did not complete), pin faults excepted. The `overlay-pending` marker
written before each overlay fetch is not paged by itself. Three `git-data-unavailable` triggers (all `reason=other`)
fire while the store is up, because the tree is still stale for that user: a fresh clone found more than 256 rescue
heads in the store and fetched none (companion warn `git-data rescue heads over cap`, op
`git-data-rescue-heads-over-cap`, with the page's `user_id_hash`); the fresh clone's rescue-heads fetch failed
(`feature:git-data-client op:git-data-rescue-heads-fetch`); a session-end save found more than 256 store-only heads
and fetched none (`feature:worktree_lease op:git_data_store_heads_over_cap`). Two more fire with the store up: a
push backlog (a save with more than 1024 differing refs sent the first 1024; `feature:worktree_lease
op:git_data_push_backlog`) and a membership check that could not answer (`feature:git-data-authz`, `op:fetch-deny` at a
session start and `op:write-deny` at a session end, `extra.reason=indeterminate`). Do not send those testers the outage message. Three more reasons are about one existing copy that a session start
could not bring up to the saved work (#15006), and are no outage either: `copy_behind` (tag `cause`: `local_change`,
`filter_config` or `undo_unknown`), `copy_diverged` and `copy_update_failed`. What to do is in
`unsaved-copies-at-a-redeploy.md`, "A session start that could not load the saved work". It also pages on store-tip rescues (`git-data-store-tip-rescued`, at most once per 3 h like every op): at the session-end pre-push check
(`phase=session_end`), and when a fresh clone kept a non-descendant store tip on a rescue branch
(`phase=session_start`). The message is static per op; `phase`, `user_id_hash` and (on `git-data-unavailable`
only) `reason` and `cause` are tags. Each op is one Sentry issue, except that each `copy_*` reason, and each cause of
`copy_behind`, has a fingerprint and an issue of its own; the rescue carries its `count` in `extra`. Find the testers
with `scripts/sentry-issue.sh --tag-values <issue> user_id_hash` and
`apps/web-platform/scripts/hash-user-id.ts --sentry-tag <uuid>`, message them with
`knowledge-base/support/templates/git-data-unavailable-tester-message.md`, and hold redeploys per the git-data runbook.
`test/sentry-git-data-unavailable-alert-op-contract.test.ts` holds the rule to the emitter's exported ops.

### New files that the auto-commit leaves out (#15006)

`kb-sync-other-repository-left-out` (`frequency_minutes = 181`, `trigger_conditions = []`): `feature=session-sync` AND
`op=kb-sync.other-repository-left-out`. New files in a user's `knowledge-base/` are not saved, because a folder there is another
git repository. The first event pages at once; then one email per 3 h while events go on. All users share one Sentry issue, so on
every page list all of them, as the runbook `unsaved-copies-at-a-redeploy.md` says. The rule stays until the notice in the chat
(#15115) is live. Its detector exists already, so the rule and its `alert-reference.json` entry land in ONE PR.
`test/sentry-kb-sync-other-repository-left-out-alert-op-contract.test.ts` holds it to the emit in `server/session-sync.ts`.

## Audit

The audit answers "is the alert routing healthy?", and nothing in this
directory pointed at it:

```bash
# 1. Is the audit script itself sound? Hermetic — no credentials, no network.
bash apps/web-platform/scripts/sentry-monitors-audit.test.sh

# 2. Did the last CI run of the gate pass? No credentials needed.
gh run list --workflow="Sentry Audit Gate" --limit 5 --json conclusion,createdAt

# 3. What does the live org look like now? Needs prd credentials.
#    NOTE SENTRY_IAC_AUTH_TOKEN, not SENTRY_AUTH_TOKEN — Doppler holds a
#    DIFFERENT secret under that second name, and CI feeds the former into an
#    env var named after the latter (#7590 lost a session to this).
doppler run --project soleur --config prd --command '
  SENTRY_AUTH_TOKEN="$SENTRY_IAC_AUTH_TOKEN" \
  AUDIT_OUT_DIR=/tmp/sentry-audit \
    bash apps/web-platform/scripts/sentry-monitors-audit.sh'
```

(1) proves the script is not broken; only (2) and (3) say anything about the
org. Class D has teeth only when Terraform state is injected, which
`apply-sentry-infra.yml` does and a local run does not — so a local run reports
Class D candidates as *unresolved*, never as clean.

## Drift detection

Two different things drift here (alert-rule fields, and the root's state against its
config), and each has its own detector.

**Alert-rule fidelity** — `scripts/sentry-alert-live-fidelity.sh`: one
read-only GET against the non-deprecated workflows endpoint, diffed
field-by-field against a reference **projected from the Terraform plan** by
`tests/scripts/lib/sentry-alert-projection.jq` (#8050). It detects deletion,
`enabled:false`, name drift, changed `comparison.{value,interval}`, changed
`tagged_event`, a multi-trigger `logicType` flip, a `monitor_ids` unbind, and
a live in-scope rule the root does not declare — for every `sentry_alert`, not
the 4 that `assert-byok-rules-exist.sh` covers. This exists because a migrated
rule can go dark weeks later: still present, still planning clean, matching
nothing. It runs at two sites with two references:

- **Post-apply**, in `apply-sentry-infra.yml`: the plan step projects the plan
  it is about to apply into `${RUNNER_TEMP}/sentry-alert-reference.json` and
  the probe reads that. A divergence right after the apply is therefore live
  state Terraform does not own, or evidence the apply did not do what it
  reported — true by construction. **Do not "fix" the apply job to read the
  committed file below**: that coupling is what redded `main` after a complete
  apply (run 34491157462) — a rule cannot be captured before it is applied.
- **Daily**, in `scheduled-sentry-alert-drift.yml` (Inngest-dispatched per
  ADR-033): the probe reads the committed `alert-reference.json` in this
  directory, which exists ONLY because the daily job has no Terraform access.
  `scripts/sentry-alert-reference-gate.sh` in `sentry-destroy-required` holds it equal to the
  plan at PR time, so it cannot merge stale under the strict up-to-date policy
  (an admin bypass-merge is the one path to a stale copy; it surfaces as one
  daily drift issue naming the regeneration below, never as a red apply).
  **Without Doppler `soleur/prd_terraform` access**, the PR round-trip IS the
  regeneration route: push the `.tf` change, let `sentry-destroy-required` red, then
  `gh run download <run-id> -n sentry-alert-reference-expected-<run-id>` (7-day
  retention; `gh run rerun <run-id> --failed` regenerates it) and `cp` the file
  over `alert-reference.json` — byte-exact, no credentials.

**Adding or editing a rule = a resource block + a regenerated
`alert-reference.json`.** From this directory, after the Local invocation
triplet above:

```bash
terraform plan -input=false -out=/var/tmp/sentry.tfplan
terraform show -json /var/tmp/sentry.tfplan > /var/tmp/sentry-plan.json
jq -S --arg side tf -f ../../../../tests/scripts/lib/sentry-alert-projection.jq \
  /var/tmp/sentry-plan.json > alert-reference.json
```

If you forget, the gate reds the PR with the leaf-level diff; the workflow
sweeps the expected file for secret-shaped bytes and then prints it into the
step summary and uploads it as the artifact
`sentry-alert-reference-expected-<run-id>`. Two normalisations live in the
module and nowhere else: lifecycle triggers (`{}` in the provider,
`comparison: true` live) and trigger `logicType`, which the provider hard-codes
to `any-short` on every write while imported single-trigger rules still read
`all` — single-trigger rules project a constant on both sides. The Phase 2 and
Phase 3.4 captures under `knowledge-base/project/specs/fix-7650-sentry-alert-migration/`
are history (the adoption record and `sentry-adoption-plan-assert.sh`'s
self-skipping bijection input), not the probe's reference.

**The whole root, state against config** — the `apps/web-platform/infra/sentry`
leg of `scheduled-terraform-drift.yml` (#6612, ADR-031's 2026-09-24 amendment).
Twice daily it runs a full-root `terraform plan -detailed-exitcode` (no
`-target=`), so every resource type is compared, cron and uptime monitors
included. It authenticates exactly as the apply does: the `SENTRY_IAC_AUTH_TOKEN`
repository secret bound as the raw `SENTRY_AUTH_TOKEN`, with no `doppler run`,
and terraform sees only an `env -i` allowlist. Exit 2 files an `infra-drift`
issue; exit 1 (a vendor read failure, a missing token) sends the `[ERROR]` email
and files no issue. The issue's step 2 routes the fix by what the plan shows,
because a manual dispatch of the apply passes the same gates as a merge: a
dispatch reconciles in-place updates only; an object deleted in Sentry's web UI
(`+` with no recent merge) needs a PR, since the create gate refuses it; a
destroy needs a re-run of the failed push apply or a PR carrying
`[ack-destroy]`, since a dispatch never carries the ack. Never apply locally
(`use_lockfile = false`). The leg cannot see attributes under `ignore_changes`,
so field fidelity for those stays with the probe above.

ADR-031's exit criterion for this leg counts its plan failures over 30 days
from the job annotations (a job id is its check-run id):

```bash
gh run list -w scheduled-terraform-drift.yml -L 100 --created ">=$(date -u -d '30 days ago' +%F)" \
  --json databaseId --jq '.[].databaseId' \
| while read -r run; do
    gh api "repos/jikig-ai/soleur/actions/runs/$run/jobs" \
      --jq '.jobs[] | select(.name == "drift-check (apps/web-platform/infra/sentry)") | .id'
  done \
| while read -r job; do
    gh api "repos/jikig-ai/soleur/check-runs/$job/annotations" \
      --jq '[.[] | select(.message | test("Terraform plan failed in web-platform/sentry"))] | length'
  done | paste -sd+ - | bc
```
