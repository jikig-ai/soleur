# Runbook: Querying Better Stack logs (historical, programmatic)

**TL;DR:** Use [`scripts/betterstack-query.sh`](../../../../../scripts/betterstack-query.sh) under `doppler run -p soleur -c prd_terraform`. It queries the ClickHouse HTTP SQL API. The ingest token is write-only; reading historical logs needs a dedicated ClickHouse *connection* (already provisioned — creds in Doppler).

```bash
# Last 1h of app logs mentioning a cron, excluding host-metric noise:
doppler run -p soleur -c prd_terraform -- \
  scripts/betterstack-query.sh --since 1h --grep cron-roadmap-review --raw-only --limit 50

# Arbitrary SQL (write the literal token $BS_TABLE for the remote() arg):
doppler run -p soleur -c prd_terraform -- \
  scripts/betterstack-query.sh \
  'SELECT count() AS n FROM remote($BS_TABLE) WHERE dt >= now() - INTERVAL 2 HOUR FORMAT JSONEachRow'
```

## Standing alarms over this source (log-content recurrence alarms)

A **log-*content* recurrence alarm** over this Better Stack Logs source is an **in-repo GitHub-Actions
cron poller**, NOT a native Better Stack alert — query via `betterstack-query.sh` → decode/threshold
in a `scripts/` checker → deduped `action-required` GitHub issue → Sentry self-liveness heartbeat.
This is the reusable **"Pattern: Better Stack log-content alarms"** recorded in
[`ADR-096` §Consequences](../../architecture/decisions/ADR-096-migrate-container-registry-ghcr-to-self-hosted-zot.md)
(the `better-uptime` TF provider has no log-alert resource — the sibling `BetterStackHQ/logtail`
provider does, and [ADR-218](../../architecture/decisions/ADR-218-native-better-stack-logs-alerts-are-terraform-managed-via-the-logtail-provider.md)
uses it for the one signal class ADR-096 exempts: a pure stateless per-bucket count with an
email-acceptable surface; the Telemetry v2 SQL-alert route stays rejected for stateful/newest-scoped
signals + the operator-surface reasons documented there).

Live standing alarms over this source:

- **`logtail_exploration_alert.monitor_send_failed`** (#8097 / ADR-218, evaluated every 60 s over
  a 300 s window) — the first Terraform-managed native Better Stack Logs alert, `soleur-monitor-send-failed-prd`. Pages
  (team email; `betteruptime_policy.uptime` on the paid tier) on any PRIORITY-2 row whose message
  starts `SOLEUR_` and contains `_SEND_FAILED` or `_REFUSED` — a web-1 monitor unit's own Resend/
  Sentry send failed. `SOLEUR_*_SEND_SKIPPED` and `SOLEUR_*_HALT` never match by construction.
  Since #8706 it also pages on `SOLEUR_WORKSPACES_LUKS_SEND_FAILED reason=no_dsn|send_failed`, which
  `workspaces-luks-emit.sh` logs at `user.crit` when a LUKS drift event cannot reach Sentry.
  Since #10136 it also pages on `SOLEUR_INNGEST_TLS_REFUSED reason=listener_down|cert_expiring`, which the dedicated
  Inngest host's `soleur-inngest-tls-health` timer logs at `user.crit` (the stunnel :8443 listener is down, or its
  certificate is under 90 days from expiry); the periodic `--grep stage=tls-health` row carries the detail.
  Since #13782 it also pages on `SOLEUR_WEBHOOK_TLS_REFUSED reason=listener_down|tls13_fail|tls12_accepted|cert_mismatch|cert_expiring`,
  which `web-1`'s `soleur-webhook-tls-health.timer` (`SYSLOG_IDENTIFIER=webhook-tls-health`) logs at `user.crit` when the
  `stunnel4` `:9443` terminator is down, fails TLS 1.3 verification, accepts TLS 1.2, serves a mismatched certificate, or
  approaches 90 days before expiry. Read the 5-minute detail rows with the pinned raw SQL in §"Querying
  `SOLEUR_WEBHOOK_TLS_HEALTH`" at the end of this runbook, not a bare `--grep` (quoted text in issues and plans matches
  too). That section also covers field meanings, the `peer_sessions` / `self_sessions` readback and the no-SSH reinstall
  lever.
  Defined in `apps/web-platform/infra/betterstack-logs-alerts.tf`; verified through the real apply
  path by `terraform_data.send_failed_alert_probe` + `scripts/followthroughs/send-failed-alert-probe-8097.sh`;
  self-health via the `logs_alert` arm of `reconcile-live-heartbeats.ts`. Runbook:
  [`monitor-send-failed-alert.md`](./monitor-send-failed-alert.md). Readback (never
  `--grep PRIORITY=2`): the runbook's step-1 SQL with `JSONExtractString(raw,'PRIORITY') = '2'`.
- **`logtail_exploration_alert.webhook_tls_probe_silent`** (#13782 / ADR-346 / ADR-218, evaluated every 300 s over a
  900 s window) — `soleur-webhook-tls-probe-silent-prd`. **What it means:** one or more web hosts in `var.web_hosts`
  shipped no `SOLEUR_WEBHOOK_TLS_HEALTH` row in 15 minutes. The value is ADR-218's inverted missing-host scalar over a
  roster of `length(var.web_hosts)` (the same distinct-count residual as `egress_gw_probe_silent`): `0` healthy, `1` one
  host silent, `length(var.web_hosts)` all silent, so a fully dark window still reads the roster size. The alert has no
  `host_name` pin. While it fires, the silent host's `:9443` terminator is unobserved, and `monitor_send_failed` cannot
  page its refusals either. On `web-1` that is the `deploy.` terminator (`stunnel4` `<web-1 private_ip>:9443`); on any
  other web host it is the peer fan-out terminator that `fan_out_to_peers` dials. The alert does not say a terminator is
  down. **First read:** the pinned raw SQL in §"Querying `SOLEUR_WEBHOOK_TLS_HEALTH`" (never a bare `--grep`) with its
  `host_name` condition dropped and `host_name` added to the selected columns, keeping the `SYSLOG_IDENTIFIER` and
  `startsWith` conditions. The alert no longer filters on `host_name`, so this read names the silent host directly: the
  roster host with no rows in the window is the silent one. Rows from every roster host in the window mean the evaluator
  is wrong, not a host. No rows from any host mean Vector or the source is wrong. Then read the newest
  `SOLEUR_WEBHOOK_TLS_REFUSED` row and, for a silent `web-1`, a `deploy-status` 200 through `deploy.`. **Remediation, no
  SSH:** for a silent `web-1`, bump `reinstall_generation` on `terraform_data.webhook_tls_install` (`server.tf`) in a PR.
  Its Leg 2 apply reinstalls the terminator and the health timer from the repo. The bump restarts `stunnel4` and its merge
  starts a release, so follow §"No-SSH reinstall" (its post-cutover procedure). A silent `web-2` has its own lever: bump
  `reinstall_generation` on `terraform_data.webhook_tls_install_web2` (`server.tf`) in a PR; its Leg 2 apply reinstalls
  web-2's terminator and health timer. If `web-1` itself
  is unhealthy, the web-host replace path does not help: it refuses web-1 (#6964). Recovering web-1 is outside this
  runbook (its tracker is #6964), and the partial revert does not restore `deploy.` either: it routes to `web-1:9000`
  on the same host. A silent emitter does not justify reverting the #13782 cutover; only a
  missing connector IP in `peer_sessions` does (ADR-346 "PR 2 Cutover"). Peer fan-out uses `:9443` since #14081 PR 2a,
  once that merge's post-merge applies (`apply-deploy-pipeline-fix.yml`, `terraform_data.deploy_pipeline_fix_web2`) are
  green with script parity; until then the installed pre-merge `ci-deploy.sh` still dials `http://<peer>:9000`, and an
  accepted `FANOUT:` line ending `via=https:9443` proves the switch. The `0.0.0.0:9000` listener residual closes in PR 2b. Adding a web host to `var.web_hosts` first needs the ADR-346
  "Trust-anchor rotation" (a new IP SAN), and the plan-time cert SAN guard refuses the plan otherwise.
- **`logtail_exploration_alert.webhook_tls_peer_absent`** (#13782 / ADR-346, evaluated every 300 s over a 900 s window,
  1800 s confirmation) — `soleur-webhook-tls-peer-absent-prd`. **What it means:** no watched connector holder (the holders
  in `var.tunnel_connector_holders`, the terminator host excluded) had a `peer_sessions` token with n>=1 in `web-1`'s
  health rows: no process on any watched holder's IP completed a TLS session with data to `web-1:9443` (normally its
  connector). It pages about 55-70 min after the last session (56-66 min derived, plus ingest lag; about 26-36 min if
  Better Stack does not honour `confirmation_period`). Causes: a connector rejected the config push and kept the old
  `:9000` rule (a missing anchor file lands here), a holder's anchor does not verify `web-1`'s certificate (wrong or
  stale CA), or no `deploy.` traffic reached a connector in the
  window. The routine traffic is the in-app watchdog dispatch clock (`watchdog-dispatch-clock.ts`, every 15 min, on both
  web hosts) driving `scheduled-inngest-health.yml`; GitHub's own cron for it is a fallback delivered every 2-7 h, so an
  app outage on both hosts also reads as absent. With two holders, one can be absent from routine traffic alone, so the
  alert reads 1 only when every holder is absent; the per-holder proof is the AC10 holder verdict, which needs a single
  holder. A second holder needs per-holder test traffic or a fresh ruling before a per-holder page is trusted.
  `peer_sessions=err` (a failed journal read) also reads as every holder absent: re-read later, never revert on `err`.
  A holder swap can page too: the alert follows `var.tunnel_connector_holders` at merge, but a connector moves only when
  its host is reborn, so the new holder reads absent until its connector serves. Within about 70 min of a holder-set
  change with no rebirth yet, finish the replace (web-host-replace); never revert.
  **First read:** that `scheduled-inngest-health.yml` ran in the last hour and its log shows a request reached a
  connector (the grep in §"`peer_sessions` and `self_sessions`"); then the trailing 45 minutes of
  `SOLEUR_WEBHOOK_TLS_HEALTH` rows with the pinned SQL there, read with the holder verdict's PASS/REVERT rules.
  **Remediation:** if the watchdog did not run, start it (`gh workflow run scheduled-inngest-health.yml`) and re-read
  after it does; never revert on a window with no traffic. 530 only, or zero connectors (the watchdog log's
  only results are 530s, `gh run view <id> --log | grep -E 'liveness probe path unavailable \(HTTP 530'`, so no connector
  took a request): re-bake the connector
  with `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=web-host-replace -f web_host_key=web-2
  -f confirm=REPLACE-web-2 -f reason='re-bake dead connector'` (reviewer-gated: the owner approves the run), never
  revert. Its F8 guard refuses only while a live connector would be lost, so it runs when none is live. If a
  valid read shows every holder missing, run the partial revert in ADR-346 "Rollback" and reopen #13782. The revert
  pauses this alert (`paused = true`), so a page after a revert means the revert's apply did not land.
- **`logtail_exploration_alert.inngest_luks_wrong_volume`** (#6894 / ADR-142, evaluated every 300 s
  over a 5400 s window) — `soleur-inngest-luks-wrong-volume-prd`. Pages when the dedicated Inngest
  host's hourly `SOLEUR_INNGEST_SERVER_PROBE` row reports `/mnt/data` backed by a by-id alias that
  is **not** the encrypted volume's — i.e. Redis is writing unencrypted again after the cutover
  (an on-host rollback, or a boot that mounted a device other than the additive volume; the
  plaintext volume is destroyed and the template has no arm for it since #9786, so this is the
  tripwire for a regression of that). Nothing else notices: the scheduler is healthy in both.
  **Armed.** It shipped paused, because before the cutover the plaintext alias was the CORRECT
  value and an armed rule would have paged continuously. Since #8296 the variable's declared
  default is `true`, so every apply arms it: the push apply of `b53173a04` did so, and the alert
  read back `paused=false` on 2026-09-21. No `-var` flag and no tfvars entry is involved. The watched alias is built from
  `hcloud_volume.inngest_redis_luks.id`, never a literal. Defined in
  `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift guard
  `apps/web-platform/test/infra/inngest-luks-wrong-volume-alert.test.sh` (mutation rows).
  Runbook: [`inngest-luks-cutover-6894.md`](./inngest-luks-cutover-6894.md). Readback:
  `--grep SOLEUR_INNGEST_SERVER_PROBE` and read `data_mount_devid` on the `host_role=dedicated` row
  whose `SYSLOG_IDENTIFIER` is `inngest-server-probe` (the event log on that host quotes probe lines, #8846).
  Since #11526 the predicate is dual-channel: while Vector is down the probe POSTs the identical
  field row curl-direct to this same source under `.shipper == "cloud-init-phone-home"` +
  `.stage == "inngest-server-probe-vector-down"` with the fields in `.detail` (the
  `inngest-tls-soak-10136.sh` envelope contract), and a second OR leg admits those rows — so a
  Vector outage no longer blinds the alert. Readback for fallback rows selects on the decoded
  envelope's `.shipper`/`.stage` equality, never a `message` substring. A page whose fallback row
  carries an EMPTY `.detail` is the fail-loud schema-drop arm — decode it as a degraded emitter
  (or, on the web host which has no LUKS volume, a degraded emit) rather than a mount regression.
- **`logtail_exploration_alert.inngest_luks_key_probe_fail`** (#9927 item 2, evaluated every 300 s over a
  900 s window) — `soleur-inngest-luks-key-probe-fail-prd`. Pages (email and push; `push = true` in the `.tf` is the source of truth and the apply read-back is the live proof). History, dated: it first shipped as "push once the apply accepts it", with a revert to `push = false` if refused; the apply accepted it (push run 40744937376 planned and created the alert with `push = true`; push run 40782617701 refreshed it and reported "No changes"). Pages on a `verdict=fail_*` row of
  `SOLEUR_INNGEST_LUKS_KEY_PROBE` from the probe's pinned emitters: the key the dedicated Inngest host holds no longer opens the volume's LUKS2
  header, or is absent. `indeterminate` never pages. Auto-resolve: the incident resolves on time alone, about 4500 to 4800 s after the last failing row; no later row is needed, so a silent probe also resolves it, and resolution is therefore not evidence of recovery (only a `verdict=ok` row is). While the probe keeps failing it stays open; a `fail,indeterminate,fail` sequence can resolve and re-page once. The arithmetic is recorded once, in the `AUTO-RESOLVE WINDOW` comment above the alert in the `.tf`. Merged but inert until the owner delivers the signed
  bundle that carries the probe (#11266); the absence (dead-man) alert is a follow-up. Defined in
  `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift guard
  `apps/web-platform/test/infra/inngest-luks-key-probe-alert.test.sh`. Runbook:
  [`inngest-luks-cutover-6894.md`](./inngest-luks-cutover-6894.md) "Key-continuity probe (#9927 item 2)".
  Since #11527 the predicate is pinned to the probe's two real emitters (ADR-218 dual-channel convention):
  leg A the journald row `SYSLOG_IDENTIFIER='inngest-cutover-flip'` with `verdict=fail_` on `message`; leg B the
  phone-home envelope `shipper='cloud-init-phone-home'` + `stage='luks-key-probe'` with `verdict=fail_` on
  `detail` (or an empty `detail`, the fail-loud schema-drop arm). The position-1 marker anchor is shared —
  the phone-home message begins with the marker — so marker-quoting rows under a foreign emitter never count.
  Readback: `--grep SOLEUR_INNGEST_LUKS_KEY_PROBE` (decode with the `betterstack-query.sh` header's `jq`),
  then per row check `.shipper`/`.stage` on the phone-home envelope and decode `.detail` for the field row —
  an empty `.detail` under that identity is itself a counted failure (position('')=0 never satisfies the field
  check, so the `detail=''` disjunct is what carries it), not a healthy skip.
- **`logtail_exploration_alert.inngest_registry_empty`** (#10538, `higher_than 0` over 900 s, checked every 300 s,
  missing data counts as zero, recovery 7200 s): `soleur-inngest-registry-empty-prd`. Pages (email and push) when a
  dedicated Inngest host's hourly `SOLEUR_INNGEST_SERVER_PROBE` row is serving (`server_active=active`, `http_code=200`),
  past the uptime floor (`uptime_s` above 900), and its `registry_fns` is NOT a positive integer (0, `__UNREADABLE__`, or
  the field missing): the server answers but owns no functions, so nothing is planned. Leg B reads the same field row on the
  vector-down phone-home envelope (`shipper='cloud-init-phone-home'`, `stage='inngest-server-probe-vector-down'`) from
  `.detail`. A not-serving row is the probe heartbeat's (`betteruptime_heartbeat.inngest_server_probe`), not this alert's.
  It does NOT see a stale non-zero registry (#12742). Defined in `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift
  guard `apps/web-platform/test/infra/inngest-registry-empty-alert.test.sh`. Runbook:
  [`inngest-server.md`](./inngest-server.md) "Registry-empty alert (#10538)". Readback: `--grep SOLEUR_INNGEST_SERVER_PROBE`,
  decode, keep `host_role=dedicated` rows, read `registry_fns=` / `uptime_s=` / `http_code=` per row.
- **Anthropic spend, three alerts** (#8611 / ADR-243; drift guard
  `apps/web-platform/test/infra/inngest-step-524-alert.test.sh`). All three are aggregates only,
  so the email names the condition, never a row:
  - **`logtail_exploration_alert.inngest_step_524`** (every 300 s over 900 s) —
    `soleur-inngest-step-524-prd`. Pages on any inngest-server journald row whose `message.error`
    contains one of three texts, all meaning "the server lost a step's response":
    `invalid status code: 524` (a step outlived Cloudflare's ~100 s origin timeout — should not
    recur under streaming), `error parsing stream: error reading response body` and
    `Your server reset the connection while we were reading the reply` (a STREAMED step response
    dropped mid-flight; both measured in the #8611 spike). **A web deploy that kills a running step
    also matches**, so check the deploy log for the page's window first. These rows are PRIORITY 6
    and ship only because `vector.toml`'s `inngest_journald` unit match admits them despite its
    PRIORITY 0..4 list (observed; #6551).
    Readback, no SSH, no pipe:
    1. `doppler run -p soleur -c prd_terraform -- bash scripts/probe-inngest-524-count.sh` prints
       `count=<n>` for the last 24 h and `unit_rows=<m>` on stderr. `unit_rows=0` exits 3: the
       inngest-server path is dark, so a quiet count means nothing.
    2. Was a second paid session started? The per-run cost marker's run id is the field **`id`**
       (not `run_id`, which is the filing-deny marker's). Over the page's window:

       ```sql
       SELECT JSONExtractString(raw, 'message', 'id') AS run, count() AS markers
       FROM (SELECT dt, raw FROM remote($BS_TABLE)
             UNION ALL SELECT dt, raw FROM s3Cluster(primary, $BS_TABLE_S3) WHERE _row_type = 1)
       WHERE dt > now() - INTERVAL 1 DAY
         AND raw LIKE '%"SOLEUR_CLAUDE_COST":true%'
         AND JSONExtractString(raw, 'message', 'source') LIKE 'cron:%'
       GROUP BY run HAVING count() > 1 FORMAT JSONEachRow
       ```

       Any row is a duplicate spawn. Then search Sentry for `inngest.run_id:<run>`.
    3. The Sentry ops that say what the single-flight guard did (feature `cron-claude-eval`):
       `claude-eval-singleflight-join` — a retry reached the live child (or its settled result),
       one marker, **the guard worked**; `claude-eval-singleflight-no-runid` — a spawn had no
       well-formed run id, **the guard was bypassed**, investigate.
       (Retired, #8628 / PR #11381: feature `inngest-serve` op `inngest-stream-consumer-cancel`
       used to fire on a step stream's consumer disconnect — its only emitter was
       `stream-detach.ts`, deleted by the inngest@4 upgrade. Drops are now detected server-side
       via the `inngest_step_524` needle above.)
  - **`logtail_exploration_alert.claude_cost_daily_burn`** (hourly, trailing 24 h) —
    `soleur-claude-cost-daily-burn-prd`. Pages when the cron `SOLEUR_CLAUDE_COST` markers' summed
    `cost_usd` exceeds **$25** (`local.claude_cost_daily_burn_usd`; recalibration on #8613). The sum
    is a FLOOR: a marker with a null `cost_usd` (a timeout, a no-result or parse-error exit, the
    HTTP-transport crons compound-promote / weekly-release-digest / the credit probe) sums as $0,
    and a run killed mid-flight emits no marker. Rank the spend with the per-source SQL under
    [Querying Anthropic cost markers](#querying-anthropic-cost-markers-soleur_claude_cost--_daily).
    A single source far above its `--max-budget-usd` cap (`server/inngest/cron-budgets.ts`), or two
    markers per run `id` (the query under the 524 alert above), is the lead.
  - **`logtail_exploration_alert.claude_cost_capture_dark` — RETIRED (#11631).** Its successor is the Better
    Stack heartbeat `soleur-claude-cost-capture-prd` (`betteruptime_heartbeat.claude_cost_capture`, period
    3600 s, grace 7200 s, born paused, armed 2026-10-31 (#11631)). It shares the luks alert's class (a native alert with `query_period` 86400 s) but its marker
    is not strictly once a day: it fires a few times a day (Phase 0 measured n=4 qualifying rows in 24 h), so
    the 33-nights `Current value: 0` finding below is luks-specific (#11048), not measured for cost (#11049).
    The sibling burn alert `claude_cost_daily_burn` (86400 s) may share the hot-window blind spot; that is
    UNMEASURED. The native alert could not be trusted to see its row, so
    `scripts/deadman-heartbeat-feeder.sh claude-cost-capture` (hourly, via
    `scheduled-deadman-heartbeat-feeder.yml`) reads the archive (`remote()` UNION `s3Cluster`) and beats the
    heartbeat only if the trailing 24 h holds a cron cost marker with a non-null `cost_usd` OR a credit-probe
    RED row (`op=anthropic-credit-exhausted` / `anthropic-key-invalid`). No qualifying row means no beat and the
    heartbeat pages: the marker path is broken (the emitter, Vector, or the field moved again), so the burn
    alert above is blind. An out-of-credit day stays quiet: that page is the `anthropic-credit-exhausted`
    Sentry issue alert. **Step 0 on a page:** check the Sentry monitor `scheduled-deadman-heartbeat-feeder`
    and `gh run list -a --workflow scheduled-deadman-heartbeat-feeder.yml` before suspecting the emitter (a
    dark watchdog clock false-pages this heartbeat), then
    `gh run view <id> --log | grep 'deadman-feeder: target=claude-cost-capture'` (verdict dictionary:
    [`workspaces-luks-cutover-6604.md`](./workspaces-luks-cutover-6604.md#host-timer-liveness-alert-8706)).
    On `no_qualifying_row` the next action is the [Querying Anthropic cost
    markers](#querying-anthropic-cost-markers-soleur_claude_cost--_daily) section below: query the raw markers
    to see whether the emitter, Vector or the field moved. This target has no `any_rows` positive control, and
    its predicate keeps the beat if EITHER one cron cost marker OR one credit-probe RED row exists in 24 h, a
    known weak limit: a credit-probe RED row inside the window keeps the beat and can mask a dead marker path.
- **`logtail_exploration_alert.luks_monitor_host_timer_dark` — RETIRED (#11631).** Its successor is the
  Better Stack heartbeat `soleur-luks-monitor-host-timer-prd`
  (`betteruptime_heartbeat.luks_monitor_host_timer`, period 3600 s, grace 7200 s, born paused, armed 2026-10-31 (#11631)). The retired alert read `Current
  value: 0` through 33 nights of passing once-a-day rows (incident 1023423999, #11048). The feeder
  `scripts/deadman-heartbeat-feeder.sh luks-monitor-host-timer` beats it hourly only if the archive holds, in
  the trailing 27 h (97200 s), a `luks-monitor` row reading `OK: /mnt/data is LUKS-backed` with
  `_SYSTEMD_UNIT=luks-monitor.service` and `host_name = 'soleur-web-platform'`, i.e. web-1's own nightly LUKS
  probe passed. It is host-scoped to web-1: web-2 (`soleur-web-2`) ships to the same source. The daily
  `workspaces-luks-verify.yml` rows never carry that unit, so they cannot mask it. A host run that fails an
  assert, or a Vector or Logs-source outage, also withholds the beat. **Step 0 on a page:** check the Sentry
  monitor `scheduled-deadman-heartbeat-feeder` and `gh run list -a --workflow scheduled-deadman-heartbeat-feeder.yml`
  first. The unit it watches is delivered by `terraform_data.luks_monitor_install` (`workspaces-luks.tf`).
  Runbook and no-SSH decode:
  [`workspaces-luks-cutover-6604.md`](./workspaces-luks-cutover-6604.md#host-timer-liveness-alert-8706).
  No NEW native logs alert may use a `query_period` above 900 s (sentinel
  `apps/web-platform/test/infra/logs-alert-query-period-ceiling.test.sh`; the live legacy alerts
  `claude_cost_daily_burn` and `inngest_luks_wrong_volume` predate it and are allowlisted).
  Arming runbook: [Arming the dead-man heartbeats](./workspaces-luks-cutover-6604.md#arming-the-dead-man-heartbeats-11631).
- **`logtail_exploration_alert.workspaces_luks_deadman_fired`** (#9045, `higher_than 0`, missing
  data counts as zero): `soleur-workspaces-luks-deadman-fired-prd`. It pages (team email) on any
  `luks-monitor` row from `host_name = 'soleur-web-platform'` whose message starts with
  `SOLEUR_WORKSPACES_LUKS_DEADMAN` (followed by a space) and contains `op=workspaces-luks-deadman result=fired`. That
  row means the /workspaces LUKS cutover's dead-man timer fired unattended: it stopped the app and
  remounted the retained plaintext volume. Any writes made on the LUKS volume since the fire are
  stranded there. It closes the #6812 blind spot, where a fire wrote rows but paged nobody. Defined
  in `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift guard
  `apps/web-platform/test/infra/workspaces-luks-deadman-fired-alert.test.sh` (mutation rows). It
  auto-resolves after 10 quiet minutes, which does not mean the stranded writes were reconciled.
  Runbook and no-SSH decode:
  [`workspaces-luks-cutover-6604.md`](./workspaces-luks-cutover-6604.md#dead-man-and-abort-triage-9045).
- **`logtail_exploration_alert.bwrap_probe_rollback`** (#9342, `higher_than 0`, missing data counts
  as zero): `soleur-bwrap-probe-rollback-prd`. It emails (team email on the free tier) on any `ci-deploy`
  row whose message starts with `DEPLOY_ROLLBACK: bwrap sandbox non-functional`: the canary's blocking
  bwrap probe failed and the deploy rolled back, so production still runs the previous version. There
  is deliberately NO `host_name` conjunct: web-2 and web-1's pre-2026-09-19 name (`soleur-inngest-prd`)
  carry the same rows, and the luks sibling's host conjunct would exclude them. The steady state is
  zero rows once the PDEATHSIG fix is deployed on every host; read `ms` and `cstate` before treating a match as new. Defined in
  `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift guard
  `apps/web-platform/test/infra/bwrap-probe-rollback-alert.test.sh` (mutation rows). It auto-resolves
  after 10 quiet minutes, which does not mean the cause was found. Runbook and no-SSH decode:
  [`canary-probe-set.md`](./canary-probe-set.md#blocking-bwrap-sandbox-probe--reading-its-self-report-8016-pr-8026).
- **`logtail_exploration_alert.sandbox_network_degraded`** (#12585, `higher_than 0` over 300 s, evaluated every 60 s,
  missing data counts as zero): `soleur-sandbox-network-degraded-prd`. **What it matches:** one app-container row
  (`CONTAINER_NAME = 'soleur-web-platform'`, no `host_name` conjunct) with `message.feature = 'cc-permissions'`,
  `message.op = 'sandbox-network-denied'`, `message.granted` the JSON boolean `true` AND `message.reason IN
  ('not-entitled', 'egress-not-running')`: a sandboxed command in a workspace with web access ON was denied because the
  session's egress forwarder failed to spawn or died. Every other reason is expected volume (`gateway-unverified` is every
  sandboxed request of an entitled session while the arm is deny-all). The row carries only `reason`, `granted`,
  `matchedEntry` (a NO_PROXY list entry) and `subagent`, never the host. **First move (no SSH):** read the count and the
  first timestamp, then the same window's `feature=cc-dispatcher op=web-egress-forwarder-spawn` and `feature=egress-forwarder`
  rows: `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h --grep sandbox-network-denied`.
  Defined in `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift guard
  `apps/web-platform/test/infra/sandbox-network-denied-alert.test.sh` (mutation rows). It auto-resolves after 10 quiet
  minutes, which does not mean the cause was found.
- **`logtail_exploration_alert.agent_sandbox_bash_denial`** (#10445, `higher_than 0` over 300 s, evaluated
  every 60 s, missing data counts as zero): `soleur-agent-sandbox-bash-denial-prd`. **What it matches:** one row
  from the app container (`CONTAINER_NAME = 'soleur-web-platform'`, no `host_name` conjunct: the name is the
  same on web-1 and web-2) with `message.feature = 'agent-sandbox'`, `message.op = 'bash-tool-result'` AND
  `message.sandboxErrorCode IN ('helper_userns_eperm', 'helper_step_eperm')`. That is the live-session mirror of a
  hosted agent's Bash `tool_result` whose line is exactly `apply-seccomp: <step>: Operation not permitted` (or the
  `EPERM` spelling; line-anchored, nothing trailing) for one of the step strings (19 at SDK 0.3.311; re-read on 0.3.321 and, 2026-12-25, on 0.3.354, unchanged) of the SDK's command-side helper
  (exact allowlist read from the vendored binary, `HELPER_STEPS` in `server/sandbox-startup-classifier.ts`).
  `helper_userns_eperm` is the `unshare(CLONE_NEWUSER)` step (the helper could not create its user namespace, so EVERY
  Bash call in that session fails); `helper_step_eperm` is any other step (the #10455 e regression net: while
  `allowAllUnixSockets` is set the helper is skipped, so these lines only appear if that knob regresses). EACCES and
  EINVAL helper failures are NOT matched (a recorded residual). **Coverage:** the legacy agent-runner
  loop has no tool_result observer, so the alert covers the cc-soleur-go path only (a helper EPERM on the legacy runner is neither
  mirrored nor paged, and a variant-induced AF_UNIX EPERM has no signal on either runner). It filters on these two
  codes, not on the whole `op`, so an older `bwrap_eperm` / `proc_mount_eperm` row never pages it. The row carries
  only the matched line (a fixed string for the helper codes) and counts, never the command or the output. **First move (no SSH):** (1) read
  the count and first timestamp with the SQL below; (2) pull `/hooks/deploy-status` (call pattern in
  `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`) and read `sandbox_canary` (green
  throughout the original outage, so a pass does not clear the alert) and the `seccomp_profile_*` fields; (3) if the
  `users` count is more than one, treat it as the shim-filter-versus-SDK-helper collision of
  [the 2026-10-16 PIR](../post-mortems/hosted-agent-bash-apply-seccomp-userns-eperm-postmortem.md): check whether
  `network.allowAllUnixSockets` is still set in `agent-runner-sandbox-config.ts` and whether an SDK bump changed
  the helper-selection condition; do NOT loosen the seccomp filter to unblock (a filter cannot key on the
  caller). A single row from a single user is either a forged line (the limitation below) or a real regression seen by the only active tenant: make a real hosted Bash call and read the result (step 4 of `canary-probe-set.md`) before dismissing it. **Wake path: email plus an inferred Slack post (a post is not a guaranteed page);** see `canary-probe-set.md`, "Slack wake check, dashboard read 2026-11-05". **Accepted limitation:** a tenant (or a
  prompt-injected agent) printing the exact helper line every few minutes can keep ONE incident open and suppress new
  pages for everyone (`recovery_period 600`, `treat_as_zero`, per-user 5-minute debounce). Accepted at current scale;
  mitigation (page on at least 2 distinct users, or verify server-side) is tracked in #10455. It auto-resolves after 10 quiet minutes,
  which does not mean the cause was found. Defined in `apps/web-platform/infra/betterstack-logs-alerts.tf`;
  drift guard `apps/web-platform/test/infra/sandbox-alerts.test.sh` (mutation rows plus a fixture row shaped like
  a production row). Decode and the deploy-time companion:
  [`canary-probe-set.md`](./canary-probe-set.md#sdk-bash-smoke-and-the-helper_userns_eperm-denial-10445).

  ```bash
  # Count, distinct users (userIdHash) and first/last time of helper denials over the last day (hot window plus
  # archive); rows is not users: the mirror is per-user debounced. Add sandboxErrorCode and sandboxStderr to the
  # SELECT to see WHICH helper step failed.
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT count() AS rows, uniqExact(JSONExtractString(raw,'message','userIdHash')) AS users,
            min(dt) AS first, max(dt) AS last
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 1 DAY
       AND JSONExtractString(raw,'CONTAINER_NAME') = 'soleur-web-platform'
       AND JSONExtractString(raw,'message','feature') = 'agent-sandbox'
       AND JSONExtractString(raw,'message','op') = 'bash-tool-result'
       AND JSONExtractString(raw,'message','sandboxErrorCode') IN ('helper_userns_eperm', 'helper_step_eperm')
     FORMAT JSONEachRow"
  ```

  A zero here is only meaningful with a delivery check: before 2026-10-16 no `feature = 'agent-sandbox'` row of
  any op had reached this source from the app container in 12 days. Run this positive control (counts only); a nonzero
  `rows` shows the app-container WARN+ path delivers, so a zero above reads as "no denials" rather than "dead log
  path". If it is also zero, the Vector or journald path is down and the alert is blind:

  ```bash
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT count() AS rows, max(dt) AS last
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 1 HOUR
       AND JSONExtractString(raw,'CONTAINER_NAME') = 'soleur-web-platform'
       AND JSONExtractInt(raw,'message','level') >= 40
     FORMAT JSONEachRow"
  ```

- **`logtail_exploration_alert.faithful_canary_sandbox_broken`** (#10453, `higher_than 0` over 300 s, evaluated every
  60 s, missing data counts as zero): `soleur-faithful-canary-sandbox-broken-prd`. **What it matches:** one `ci-deploy`
  row (`SYSLOG_IDENTIFIER = 'ci-deploy'`, no `host_name` conjunct: web-2 must page too) whose message STARTS with
  `SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed` AND contains `(op=sandbox-canary;`. That is
  the deploy-time SDK Bash smoke (`run_sdk_bash_smoke` in `ci-deploy.sh`) reporting that a real wrapped Bash call through
  the real Agent SDK, the shim and the production sandbox config failed in the canary image: the #10445 shape the faithful
  canary's replay cannot see. The `reason=` needle is mandatory (the inner canary's `bwrap_*` rows and the standing
  outer-wrap rows share the `verdict=sandbox_broken` prefix) and the `;` terminator keeps `op=sandbox-canary-outer-wrap`
  out. A reason that starts with `shim_bypassed` means Bash ran without its isolation: go to
  [Rollback for a bypassed shim](./canary-probe-set.md#rollback-for-a-bypassed-shim) first. `smoke_infra_error` does NOT page by email: three in a row are recorded in journald and Sentry as `SDK_BASH_SMOKE_STALE` and
  flagged on the #10548 tracker by the follow-through (exit 1 at `consecutive_infra_error >= 3`), not emailed; the sweeper does not run
  that script before the directive's `earliest=2026-10-26T00:00:00Z`, so for the first ~7 days a blind probe is visible only in
  journald and Sentry. **Did the build go to production?** The `SDK_BASH_SMOKE` row of that deploy says so: `gate_armed=0`, or
  `would_block=0`, means yes; `gate_armed=1 would_block=1` means the deploy was blocked and the old container still serves. The gate
  covers `shim_bypassed` only and is not armed yet (#10548), so today every failing build IS promoted, and a page here means hosted
  Bash may be failing in production right now (the alert's own incident text: "treat hosted Bash as failing in production until the
  reason is read and cleared"; if only the AF_UNIX variant fails, the consequence applies only once the `agent-sandbox-unix-deny`
  flag is ON). **First move (no SSH):** read `sdk_bash_smoke` from `/hooks/deploy-status` (call
  pattern in `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`; `reason` carries the first sandbox error
  line) and decode it with the table in
  [`canary-probe-set.md`](./canary-probe-set.md#sdk-bash-smoke-and-the-helper_userns_eperm-denial-10445). **Wake path: email plus an inferred Slack post (a post is not a guaranteed page);** see `canary-probe-set.md`, "Slack wake check, dashboard read 2026-11-05". **Positive control (run 2026-10-19, counts only):** the
  predicate's non-reason conjuncts match live rows: 167 `ci-deploy` rows in 14 days start `SANDBOX_CANARY_FAIL:
  verdict=sandbox_broken` with `(op=sandbox-canary-outer-wrap;` (the retired arm), 45 more carry `(op=sandbox-canary;`
  (inner `bwrap_*` reasons), and the full predicate matches 0 of them, which is the discrimination the alert depends on. The
  first real hit is its own positive control; no deliberate failing deploy is run against production. Defined in
  `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift guard
  `apps/web-platform/test/infra/faithful-canary-sandbox-alert.test.sh` (needles read from `ci-deploy.sh`, the predicate
  evaluated against fixture rows, a `-target=` census, mutation rows). It auto-resolves after 10 quiet minutes, which does
  not mean the cause was fixed.

  ```bash
  # Failed smoke rows over the last 30 days (hot window plus archive); expect 0 until a build actually breaks Bash.
  # Swap the reason needle for the OTHER shapes to re-run the positive control: reason=bwrap_ (inner canary) or
  # (op=sandbox-canary-outer-wrap; (retired arm, rows until ~2026-10-19 plus the retention window).
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT count() AS rows, min(dt) AS first, max(dt) AS last
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 30 DAY
       AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'ci-deploy'
       AND startsWith(JSONExtractString(raw,'message'),'SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed')
       AND position(JSONExtractString(raw,'message'),'(op=sandbox-canary;') > 0
     FORMAT JSONEachRow"
  ```

- **`logtail_exploration_alert.ghcr_hostsfile_deny_lost`** (#9391, `higher_than 0`, missing data counts as zero):
  `soleur-ghcr-hostsfile-deny-lost-prd`. It emails (team email on the free tier) when a host's hosts-file GHCR
  deny is no longer in force: a `ci-deploy` row whose whole message is `GHCR_DENY ghcr_blocked=0`, or a
  `SOLEUR_ZOT_DISK` heartbeat head carrying `ghcr_blocked=0`. `unknown` does not page. No `host_name` conjunct
  (registry rows have no `host_name`). It auto-resolves after 30 quiet minutes, which does not mean the deny
  is back. Defined in `apps/web-platform/infra/betterstack-logs-alerts.tf`; drift guard
  `apps/web-platform/test/infra/ghcr-blocked-alert.test.sh`. Decode, silent states and per-host repair:
  [`cron-egress-blocked.md`](./cron-egress-blocked.md#hosts-file-deny-lost-better-stack-alert).
- **`logtail_exploration_alert.egress_gw_deny_spike`** (#9534, `higher_than 20` over 300 s, missing
  data counts as zero): `soleur-egress-gw-deny-spike-prd`. Pages on sustained Squid `TCP_DENIED`
  volume from `CONTAINER_NAME=soleur-egress-gw` — the deny-class signal for sessions attempting
  CONNECT to metadata/RFC1918/ULA destinations. Dark-launch baseline is ~1 row per 5-min probe pair,
  so 20 clears only a real burst. Decode + revocation path:
  [`cron-egress-blocked.md`](./cron-egress-blocked.md#egress-gateway-better-stack-alerts).
- **`logtail_exploration_alert.egress_gw_probe_silent`** (#9534, inverted 2026-11-05 in #12180:
  `higher_than 0` over 900 s, missing data counts as zero): `soleur-egress-gw-probe-silent-prd`. The
  value is the number of roster hosts that did NOT emit an `egress_gw_probe` row
  (`SYSLOG_IDENTIFIER=egress-gw-probe`, one row per 5 min per host) in the last 15+ min, floored at 0
  (healthy 0, one host dark 1, all dark `length(var.web_hosts)`), so a dead timer, dead Vector
  pipeline (a stale birth-frozen vector.toml allowlist is a measured failure mode) or dead host
  journal pages, and one host's beats cannot mask the other's silence. The metric was inverted
  because the old `lower_than` shape paged on a healthy fleet (incident 1047829421), and its earlier
  incident 1031046761 stayed open for 24 days (rows measured arriving 2026-11-02). **The zero-fill mechanism is an INFERENCE** (a step the
  evaluator cannot evaluate is read as 0): the query is proven read-only (healthy 0, one host 1,
  unknown identifier 2), the vendor evaluator is not, and the evaluated value is not exposed by the
  read-only API. A throwaway canary alert, `soleur-egress-gw-probe-silent-canary-prd`, ran the same
  query against an identifier no host emits; it fired (2026-11-06) and was retired by #12189. An
  evaluator error also reads 0 (a quiet failure here; the
  sibling Sentry detectors cover only a fleet-wide dead timer and a failing probe, not one host's Vector
  or journal).
  Defined in `apps/web-platform/infra/betterstack-logs-alerts.tf`. Decode and the canary's retirement
  record:
  [`cron-egress-blocked.md`](./cron-egress-blocked.md#egress-gateway-better-stack-alerts).
  An open incident does not by itself mean a host is silent: read `rows_in_window` from
  `scripts/followthroughs/egress-gw-probe-silent-12180.sh` (the exact `doppler run` form, which
  remaps `BETTERSTACK_API_TOKEN_READONLY` onto the name the probe reads, is in the runbook), or run `betterstack-query.sh`, and check that every roster host (`host_name` `soleur-web-platform` and `soleur-web-2`, the hosts of
  `var.web_hosts`) shows an `egress-gw-probe` row. Rows on both hosts point at the evaluator, not the
  fleet. Resolving a Better Stack incident by hand is a vendor write that needs the owner's explicit
  per-command go-ahead.
- **`logtail_exploration_alert.egress_gw_probe_fail`** (#9534 review, `higher_than 0` over 900 s,
  missing data counts as zero): `soleur-egress-gw-probe-fail-prd`. Pages on any `egress-gw-probe`
  row carrying `result=fail` (allow leg refused, or deny leg BYPASSED — Squid accepted a denied
  destination) or `reason=gw_absent` (the gateway container is missing). Previously Sentry-only
  (`op=egress_gw_probe_fail`), which paged nobody. Decode + per-host repair:
  [`cron-egress-blocked.md`](./cron-egress-blocked.md#egress-gateway-better-stack-alerts).
- **`logtail_exploration_alert.registry_zot_log_credential_shape`** (#10321, `higher_than 0`
  over 900 s, missing data counts as zero): `soleur-registry-zot-log-credential-shape-prd`.
  Pages on ANY `SOLEUR_ZOT_LOG` envelope row carrying a credential shape — an unmasked
  `Authorization` value, a `dp.(pt|st|sa|ct).` Doppler prefix with a ≥16 non-separator run,
  or a bcrypt `$2[aby]$` hash — the standing vehicle for the check the now-dormant
  `zot-log-channel-7440.sh` probe's exit-1 arm performed. One row is an incident; rotate the
  affected credential FIRST, counts-only (never echo the value). Runbook:
  [`registry-zot-credential-shape-10321.md`](./registry-zot-credential-shape-10321.md).

- **`logtail_exploration_alert.web_nic_guard_unpinned_url`** (#9639 F8, `higher_than 0` over 300 s,
  checked every 60 s, missing data counts as zero): `soleur-web-nic-guard-unpinned-url-prd`. Pages
  on ANY `SYSLOG_IDENTIFIER='web-nic-guard'` row whose message contains `unpinned_url` — the
  private-NIC guard's refusal to POST the Better Stack token to an unpinned ingest URL. The
  refusal also withholds the `web_nic_guard` liveness beat, so a page can coincide with that
  beat's lapse on a healthy host. No host conjunct: the guard runs on web-1 and is baked for
  web-2-class hosts. Runbook:
  [`web-nic-guard-unpinned-url-alert.md`](./web-nic-guard-unpinned-url-alert.md).

- **`logtail_exploration_alert.inngest_cutover_flip_silent`** (#11820, inverted 2026-11-17 in #12726:
  `higher_than 0` over 900 s, checked every 300 s, missing data counts as zero, email only):
  `soleur-inngest-cutover-flip-silent-prd`. **ARMED**. The value is 1 when no row with
  `SYSLOG_IDENTIFIER='inngest-cutover-flip'`, `host_name='soleur-inngest-prd'` and an OBJECT-typed
  `message` (`JSONType(raw,'message')='Object'`) arrived in the last 15+ min, and 0 when one did: the
  `egress_gw_probe_silent` missing-host count with a roster of one. Every JSON row the flip script emits
  is object-typed (the throttled `noop-*` heartbeat and the FSM transition rows, including
  `unexpected-exit(...)`); the doppler error lines under the same tag carry a string `message` and do not
  count. So it sees a unit that fails BEFORE the script's first emit (a revoked or invalid flip token) and
  does not see a failure that reaches the script's `emit_state` (those still write JSON rows). It also
  emails during an owner-authorized host replace (expected; it clears at the first row after boot).
  The metric was inverted because the old `lower_than 1` shape read `Current value: 0` on healthy data
  twice: incident 1045365287 (#11869, 2026-11-02) and incident 1051496324 (#12726, open from the
  2026-11-13 re-arm while 2 to 3 object rows arrived in every window). **The zero-fill mechanism is an
  INFERENCE**, as for `egress_gw_probe_silent`. A throwaway canary alert,
  `soleur-inngest-cutover-flip-silent-canary-prd` (#12726), ran the same query against a host no machine
  has. PR 12865 added it and run 44427650696 (push of PR 12704) first applied it: its Terraform apply step
  succeeded 2026-11-19T00:17:32Z-00:17:37Z, and the run went red later, at the deploy-status probe. The
  vendor alert `created_at` is 2026-11-19T00:17:34Z; incident 1054716397 `started_at` 2026-11-19T00:14:59Z
  precedes it (cause unmeasured, consistent with window back-dating). The incident was still open,
  `resolved_at` null, at the one read on 2026-11-30. That the evaluator delivered a non-zero value for this
  predicate shape is an INFERENCE; the discriminating control is the production alert, inverted in the same
  apply, which had opened no incident at the one read on 2026-11-30. One incident does not show
  continued evaluation.
  PR 13218 (tracker #12878) removed it from the config; its apply destroyed the pair on 2026-12-02 and
  incident 1054716397 resolved on its own. The retirement record is in the silence-alert bullet of
  [`inngest-server.md`](./inngest-server.md). No live positive control remains. An evaluator error also reads 0 (a quiet failure here; the residual and its compensating
  controls are in the resource comment).
  An open incident does not by itself mean the unit is silent; read the rows first. Object rows from
  `soleur-inngest-prd` in the last 15 minutes mean a false positive: the response is the poller (#12190),
  never a revert, and resolving the incident is a Better Stack write that needs the owner's explicit
  per-command go-ahead. No object row means the silence is real, so leave the incident open and follow
  the "Flip-token split" runbook, unless an owner-authorized host replace is under way (expected; it
  clears at the first row after boot).
  To read the rows yourself use `scripts/betterstack-query.sh --since 1h --grep inngest-cutover-flip`
  with `--limit 500` (about 160 string rows per hour share the tag, so the default 100 can crowd the object rows out), as in the "Flip-token split" step 3 recipe, and count the rows whose `message` is a JSON object
  (those carry a `reason` key). Runbook: [`inngest-server.md`](./inngest-server.md) section
  "Flip-token split".

- **`logtail_exploration_alert.registry_clientip_not_rfc1918`** (#7530, `higher_than 0` over 900 s,
  checked every 300 s, missing data counts as zero): `soleur-registry-clientip-not-rfc1918-prd`. Emails
  (team email on the free tier) when a registry-plane row shipped to this source carries a FIRST `clientIP`
  that is address-shaped and outside 10/8, 172.16/12 and 192.168/16: a `SOLEUR_ZOT_LOG shipper=zot-log-shipper
  host=soleur-registry` envelope row (trailing space included) or a `SOLEUR_ZOT_DISK` row, each anchored at offset 0 of the stored row.
  It is the enforcement of the CLO's "every observable clientIP is RFC1918" condition (ADR-211): a
  topology change that exposes a public address emails the team here (free tier: email only, no escalation)
  instead of silently turning a log field into personal data. Detection, not prevention: sampled over SHIPPED rows (the shipper rate-caps ordinary rows
  to 17 per tick), up to about 20 minutes late. Defined in `apps/web-platform/infra/betterstack-logs-alerts.tf`;
  drift guard `apps/web-platform/test/infra/registry-clientip-not-rfc1918-alert.test.sh`. Triage, legal
  consequence and the counts-only readback (never paste an address):
  [`registry-clientip-rfc1918-7530.md`](./registry-clientip-rfc1918-7530.md).
- **`scheduled-zot-restart-loop.yml`** (#6291; hourly, dispatched by the web-server watchdog clock since #8495 with a GHA-cron fallback — see `inngest-server.md` "How the external watchdogs are triggered") — the zot registry restart-loop
  recurrence alarm. Reads the `SOLEUR_ZOT_DISK` marker, fires a deduped `[ci/zot-restart-loop]`
  issue on a newest-`boot_id` OOM/crash-loop and a `[ci/zot-telemetry-silent]` issue if the
  reporter goes dark. Checker: `scripts/zot-restart-loop-alarm.sh` (shared parse helper
  `scripts/lib/zot-telemetry-parse.sh`); self-liveness `sentry_cron_monitor.zot_restart_loop_alarm`.
  Dry-run: `doppler run -p soleur -c prd_terraform -- bash scripts/zot-restart-loop-alarm.sh`.
  - **Also reads `SOLEUR_PRIVATE_NIC`** (#6415 / ADR-115) — the registry host's own assertion
    that its private IP (`10.0.1.30`) is configured. Carried as an **independent** verdict
    (`NIC_ALARM_VERDICT`, deliberately NOT in the exit code) and firing three deduped
    `[ci/registry-private-nic]` classes: *host has no private NIC* (terminal),
    *boot race self-healed* (advisory — a successful heal emits `nic_ok=true`, so the terminal
    branch structurally cannot see it), and *guard went dark* (absence).
    Query: `… --grep SOLEUR_PRIVATE_NIC`. Decode: `imds_rc!=0` → H1 (metadata-service blip);
    `imds_rc=0 && imds_nets=0` → H2 (the `hcloud_server_network` additive online-attach race);
    `imds_nets>0 && converged_by!=already` → the attach landed and the guest never configured it.
    **If zot is reported unreachable, rule the private NIC out FIRST** — #6400 was 14 days of
    "zot mysteriously down" that was actually a missing NIC, and a NIC-less host keeps public
    egress so every other signal here stays green.
- **`scheduled-followthrough-sweeper.yml`** — one-shot soak follow-throughs (e.g.
  `scripts/followthroughs/zot-restart-plateau-6288.sh`) recur the same query+decode shape.
- **`logtail_exploration_alert.relay_listener_down`** (#12167 / epic #8211, `higher_than 3` over 300 s, checked every 60 s,
  missing data counts as zero): `soleur-relay-listener-down-prd`. Emails (team email on the free tier) when four or more
  `relay_probe proxy_state=<X>` lines in the window have X other than `listening` (`disabled`, `no_bind`, `no_allowlist`,
  `error`) on either web host. Decode and the host-attributed query: [Session relay probe alerts (#12167)](#session-relay-probe-alerts-12167).
- **`logtail_exploration_alert.relay_probe_silent`** (#12167, `higher_than 0` over 600 s, checked every 300 s, missing data
  counts as zero): `soleur-relay-probe-silent-prd`. The value is the number of roster hosts that did NOT ship a `relay_probe`
  line in 10 minutes (the `egress_gw_probe_silent` shape). Same section for the decode, including what a silent host means.
- **`logtail_exploration_alert.relay_peer_probe_failed`** (#12167, `higher_than 0` over 300 s, checked every 60 s, missing data
  counts as zero): `soleur-relay-peer-probe-failed-prd`. Emails on the FIRST `ci-deploy` row `relay_peer_probe peer=<ip>
  result=<R>` with R in `refused`, `timeout`, `tls`, `denied`. `result=ok` and `skipped=` never match. Deploy-time only. Same
  section for the decode.

## Session relay probe alerts (#12167)

Three Terraform-managed alerts (`apps/web-platform/infra/betterstack-logs-alerts.tf`, drift guard
`apps/web-platform/test/infra/relay-probe-alerts.test.sh`) read the session relay's own evidence off-host, with no SSH. The
`host_name` field separates the hosts: `soleur-web-platform` is web-1, `soleur-web-2` is web-2.

- **The listener line.** `server/proxy-listener-status.ts` logs ONE warn-level pino line per minute per host:
  `relay_probe proxy_state=<listening|disabled|no_bind|no_allowlist|error> addr=<ip|none> port=<n> workspaces_populated=<0|1>`.
  `addr=0.0.0.0` is the expected bound address now. `disabled` is a relay switched off, `no_bind` and `no_allowlist` are a
  missing `SOLEUR_PROXY_BIND` / peer allowlist, `error` is a recorded server that is not listening (the listen failed or the
  server closed). It is an app-container row: `CONTAINER_NAME = 'soleur-web-platform'` and the sentence is in
  `message.msg`, with `message.proxyState` / `message.addr` / `message.port` alongside.
- **The peer line.** `ci-deploy.sh` `relay_peer_probe` journals `relay_peer_probe peer=<10.0.1.x> result=<ok|refused|timeout|tls|denied>`
  (`SYSLOG_IDENTIFIER = 'ci-deploy'`) once per peer after this host's prod swap. `refused` is nothing listening or unreachable,
  `tls` is a failed handshake or certificate pin, or (since #12288, ADR-323) a source the peer's allowlist does not carry: the
  peer resets it before the handshake, so the probe sees a reset before `secureConnect`. `timeout` is no answer in time, `denied`
  is a peer that closed right after the upgrade, which can no longer happen for a missing allowlist entry (the pre-TLS check runs
  first); the receiver-side bounded `createProxyServer.peer-deny` Sentry event is what separates an allowlist deny from a certificate
  fault. `skipped=no_bind|no_roster|no_peers|exec_failed` is "nothing to dial" or "the
  probe could not run" and never pages. The serve-evidence reader (`scripts/lib/web2-relay-rows.sh` `wrr_peer_sql`) reads this row from the hot table
  UNION ALL the S3 archive, because it is written once per deploy and is usually older than the ~40-minute hot window.
- **Reading a page (counts and enum words only, no secrets in these rows).** Per host, last hour, with the delivery control first:

  ```bash
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT JSONExtractString(raw,'host_name') AS host,
            JSONExtractString(raw,'message','msg') AS line, count() AS rows, max(dt) AS last
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 1 HOUR
       AND JSONExtractString(raw,'CONTAINER_NAME') = 'soleur-web-platform'
       AND startsWith(JSONExtractString(raw,'message','msg'), 'relay_probe proxy_state=')
     GROUP BY host, line ORDER BY host, last DESC FORMAT JSONEachRow"
  ```

  The same query with `JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'ci-deploy'` and `startsWith(JSONExtractString(raw,'message'),
  'relay_peer_probe peer=')` over a day reads the peer dials. A host with ~60 rows an hour and only `proxy_state=listening` is healthy.
- **`relay_listener_down` fired.** Read the host and the state. `disabled` / `no_bind` / `no_allowlist` mean the relay was never
  configured on that host: `disabled` is no TLS material (`PROXY_TLS_CERT` / `PROXY_TLS_KEY` absent or unparseable), `no_bind` is no
  `SOLEUR_PROXY_BIND`, `no_allowlist` is no `SOLEUR_PROXY_PEER_ALLOWLIST`; read the host's `ci-deploy` lines for the same deploy
  (`relay_publish degraded=...`), not SSH; `error` means the listener failed or closed after boot. It sums rows across BOTH hosts, so confirm one host carries
  the four rows. It auto-resolves after 10 quiet minutes, which does not mean the relay was fixed.
- **`relay_probe_silent` fired.** The value is the count of silent hosts. Read the query above: no row for a host means its app
  container is down, runs a build older than #12167 (no reporter yet), or its app-container log path is broken (Vector or journald
  on that host). Rows from every host in the window while the alert is open means suspect the evaluator (the
  `egress_gw_probe_silent` open question, #12190), not the fleet; verify with the query before acting.
- **`relay_peer_probe_failed` fired.** Read `peer` and `result`. A `refused` or `timeout` seconds after the peer's own deploy can be
  its container mid-swap: re-read the peer's `relay_probe` line (it must say `listening`) and the next deploy's peer line before
  treating it as a defect. A `tls` is the pinned certificate OR an allowlist that lacks this host's source address (read the peer's
  `createProxyServer.peer-deny` events to tell them apart); a `denied` is a peer that closed right after the upgrade.
- **Verified when this shipped.** The nested `message.msg` row shape of the relay line and the plain-string peer row were
  live-probed 2026-11-07 (rows from both hosts, `CONTAINER_NAME` = `soleur-web-platform`).
- **Not verified when this shipped (REQUIRED post-merge check).** That the evaluator delivers a value for the silence shape
  (`relay_probe_silent`, the `egress_gw_probe_silent` open question #12190) was not measured, and this change ships no canary for
  it. After the merge's apply, read the alert in Better Stack: with both hosts reporting its value must be 0 and it must not be
  open. If it is open while the query above shows rows from every host, the evaluator is the suspect (#12190), not the fleet.

## Signed hello rollout (#12289, #12288, #12290; ADR-323)

The owner's relay listener now admits a peer on the raw TCP stream (before TLS) and only accepts a signed hello. This section is what
a reader needs to verify the rollout and to read a refusal, without SSH.

- **Wire format and check order.** `{type, userId, workspaceId, ts, nonce, mac}`; `mac` = HMAC-SHA256 under `PROXY_HELLO_HMAC_KEY`
  over `"soleur-proxy-hello-v1\n" + userId + "\n" + workspaceId + "\n" + ts + "\n" + nonce`. Order: allowlist (pre-TLS) -> 1 KiB cap ->
  shape -> MAC -> ts within 30 s -> replay (about 61 s) -> AP-2 membership. Every verifier refusal closes with the single reason
  `relay refused` (then the owner terminates the socket); the hello deadline and the pre-hello byte guard drop it without a close frame (1006, which the
  sender maps to 4014), and a protocol error is terminated right after `ws` queues its own close frame (1002/1007/1009). The discriminator is the bounded Sentry event's `reason` enum, never the close text.
- **Rolling deploy.** The container swap is sequential (the ingress host first, then the fan-out to the peer). New sender -> old
  receiver works (the old parser ignores the extra hello keys). Old sender -> new receiver is refused with `reason=shape` for the
  stagger, a few minutes; a user whose lease sits on the lagging host sees close code 4014 and the generic reconnect loop. Live users
  are 0 today; the merge is itself the release trigger, so the release is named only after `agent_sessions_live=0` has been read on
  both hosts (two reporter rows per host at least 90 s apart, newest under 2 minutes old). If it is not 0, the CTO is asked again
  (ruling on #12289). Rolling back to a pre-PR image re-opens unsigned hellos until the roll-forward.
- **Per-stage verification (read-only).** After the first host: `relay_probe proxy_state=listening` for that host (query above) and no
  `createProxyServer.no-hello-key` issue in Sentry. After the second host: both hosts listening. Once a real proxied session exists, a
  `relay_hello_window accepted=<n>` row with `n>0` on the OWNER host is the positive signed-round-trip signal; the serve-gate probe
  (`relay_peer_probe`) sends no hello and cannot show it:

  ```bash
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT JSONExtractString(raw,'host_name') AS host, JSONExtractString(raw,'message','msg') AS line, max(dt) AS last
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 1 HOUR
       AND startsWith(JSONExtractString(raw,'message','msg'), 'relay_hello_window ')
     GROUP BY host, line ORDER BY last DESC FORMAT JSONEachRow"
  ```

- **What a refusal looks like.** Sentry ops `createProxyServer.peer-deny` (reason `peer`, with the peer address),
  `createProxyServer.hello-deny` (reason `hello_timeout|size|shape|mac|skew|replay|full|internal`; `hello_timeout` is an admitted peer that sent nothing for 10 s, `internal` a thrown error with its class in `errName`), `createProxyServer.ap2-deny` (reason `membership`, with the
  authenticated id pair). At most 5 events per reason per 60 s window, then one `-summary` event with `{reason, denied, suppressed}`.
  A sustained `reason=mac` stream after a deploy means the two hosts hold different keys; `reason=skew` means a clock problem (the
  window needs NTP on both hosts); `reason=shape` right after a deploy is the old-sender stagger; `reason=full` means the 4096-entry replay cache
  holds live entries and refuses new ones (it never evicts); entries are only inserted after a valid MAC and timestamp, so it is 4096
  validly signed hellos inside about 61 s, never an attacker without the key. Read it as a reconnect storm or a key holder flooding.
- **Reading the reporter events in Better Stack.** The Sentry-mirrored events also reach the shipped log as pino rows; filter on
  `message.op` (for example `JSONExtractString(raw,'message','op') = 'createProxyServer.hello-deny'`) and read `message.reason` and
  `message.peer` (extras are spread flat into the pino row, there is no `extra` object), a fixed enum; a row for an unauthenticated reason
  never carries a hello-derived byte (the `ap2-deny` row carries the authenticated id pair). The `-summary` and `peer-deny`/`ap2-deny` ops
  need their own `op` value in the filter.
- **Key absent or malformed.** With relay TLS enabled and no usable `PROXY_HELLO_HMAC_KEY` the relay stays down: `relay_probe
  proxy_state=error` (`relay_listener_down` after about 5 minutes), one `createProxyServer.no-hello-key` event on the first host that
  starts, and the app keeps serving 80/443/3000. The release itself is blocked earlier by `verify-required-secrets.sh` in the
  `verify-doppler-secrets` job (presence only; the shape is checked by the app startup guard).
- **Bad port.** A `SOLEUR_PROXY_PORT` that is not 1-5 ASCII digits in 1..65535 stops only the relay (`createProxyServer.bad-port`,
  `proxy_state=error`); the sender never dials with it (`proxyClientToOwner.bad-port`). Production pins the literal 8443.
- **Rotation and leak response (#8211).** Neither is a runnable route until #12538 lands: the route, its rationale and the leak
  requirements are ADR-323 Decision 9 (as amended 2026-11-10). A replace, update, delete or forget of the key pair is blocked by the
  non-ackable `relay_hello_key_changes` HALT on the per-merge apply (see the apply job rationale runbook). Treat a suspected key leak
  as an incident for the owner, and do NOT restore the previous value for a leak: that re-installs the leaked key.
- **Key fingerprint line (#8211).** Each web host's relay listener prints one warn row per listener start (once per boot), right
  after its key check: `relay_hello_key_fp current=<8hex> accept_also=<8hex|none>`. The values are domain-separated HMAC prefixes of
  the keys (never key bytes); equal `current=` values mean the hosts hold the same key. The row proves the key state loaded, not a
  serving relay (read `relay_probe proxy_state=listening` for that), and the canary prints none. Read each host's newest row over
  30 days (the row is written once per boot, so a short window misses a host that has not restarted recently). The query can
  also return a host that left the roster inside the window; ignore that row, and read the result for each roster host:

  ```bash
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT JSONExtractString(raw,'host_name') AS host,
            argMax(JSONExtractString(raw,'message','msg'), dt) AS line, max(dt) AS last
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 30 DAY
       AND JSONExtractString(raw,'CONTAINER_NAME') = 'soleur-web-platform'
       AND startsWith(JSONExtractString(raw,'message','msg'), 'relay_hello_key_fp ')
     GROUP BY host ORDER BY host FORMAT JSONEachRow"
  ```

  For each roster host, the newest row must be newer than that host's deploy time, and the newest rows must all show the same
  `current=` and `accept_also=none`. **The deploy time** is the host's newest `CRON_DRAIN: waited ... before prod stop` row.
  `ci-deploy.sh` journals it on every web-platform swap, right before it stops the old container and starts the new one. A row
  from the new boot is newer than it by a margin of seconds, not by construction: ci-deploy rows are timestamped per shipped
  batch, so separate lines logged up to about 1.2 s apart can carry one identical `dt`, set a few tenths of a second after
  the batch's last line (measured 2026-11-10 over three days of rows, read against each row's `_SOURCE_REALTIME_TIMESTAMP`:
  the `SDK_BASH_SMOKE` and both `CRON_DRAIN` rows of one swap share a microsecond `dt`, and the first `relay_probe` row
  after it came 4 to 5 s later). If the host's newest fingerprint row ties the deploy time, count it as newer: the old
  container logged its fingerprint row once, when it booted at an earlier deploy, so only a restart of the old container in
  the seconds before the swap could put a stale row at the deploy time:

  ```bash
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT JSONExtractString(raw,'host_name') AS host, max(dt) AS deployed
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 30 DAY
       AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'ci-deploy'
       AND startsWith(JSONExtractString(raw,'message'), 'CRON_DRAIN: waited ')
     GROUP BY host ORDER BY host FORMAT JSONEachRow"
  ```

  Do not take the deploy time from the release run or from the time of the read. The deploy-arm run's job logs say when
  ci-deploy finished on a host, which comes after the new container has started, so a healthy host's row would read as older
  than it.

  **Reading rule:** `accept_also!=none` outside a recorded rotation is an alarm, because the slot sits outside Terraform and a
  planted value causes no drift and no HALT. This is a manual read: no automated alert exists until #12538 requirement (e) adds one. The slot's
  other signal is one warn-level `loadProxyHelloKeys.accept-also-active` event per boot. Failure branches:
  - **Two `current=` values differ:** stop and file an issue referencing #8211. Do not roll back: a release that adds this line
    does not change the key value, so the split is pre-existing drift (a sustained `reason=mac` stream is its other symptom).
  - **A host has no row newer than its deploy time (or no row):** a newest row older than the host's deploy is a row from an
    earlier boot, so read it as no row. Read the host's `relay_probe proxy_state=` line (query above), then:
    - `listening` with no fingerprint row: the host runs an image older than this line.
    - `disabled`, `no_bind`, `no_allowlist` or `error`: no fingerprint row is expected, because the line comes after those checks.
      For `error`, look for `createProxyServer.no-hello-key` (the key check refused).
    - No `relay_probe` row at all: the container is down or its log path is broken; see `relay_probe_silent` above.
  - **`accept_also!=none` on any host:** a slot is set outside any rotation. Treat it as the alarm above and escalate on #12538.
    `accept_also` equal to `current` is the same mistake made visible (one `loadProxyHelloKeys.accept-also-equals-current` event),
    and a malformed slot reads `accept_also=none` with one `loadProxyHelloKeys.accept-also-ignored` event.
- **The loader's slot events in Better Stack.** The three `loadProxyHelloKeys.accept-also-*` events are also pino rows (warn for
  `active` and `equals-current`, error for `ignored`). Only the serving container's rows ship (Vector reads
  `CONTAINER_NAME = soleur-web-platform`); the canary's copies reach Sentry only:

  ```bash
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT JSONExtractString(raw,'host_name') AS host, JSONExtractString(raw,'message','op') AS op,
            count() AS rows, max(dt) AS last
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 30 DAY
       AND JSONExtractString(raw,'CONTAINER_NAME') = 'soleur-web-platform'
       AND startsWith(JSONExtractString(raw,'message','op'), 'loadProxyHelloKeys.accept-also-')
     GROUP BY host, op ORDER BY host, last DESC FORMAT JSONEachRow"
  ```

- **Restart and clocks.** The replay cache is per process, so a container restart clears it for up to about 61 s (a hello captured before
  the restart stays skew-valid). A backward clock step can re-admit a purged nonce.

## ⚠️ A "no creds" / TRANSIENT error is NOT "no access" (repeat misdiagnosis)

`betterstack-query.sh` does **not** read Doppler itself — it needs the query creds
**injected** via `doppler run`. Run it in a bare shell and it exits with
`BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} not set`; a follow-through that wraps it
(e.g. `chardevice-wedge-nonrecurrence-5934.sh`) then reports `TRANSIENT: … auth/config/network`.

**Neither means this session lacks Better Stack access.** Both mean the call was not
wrapped in `doppler run`. The fix is always the same — re-run:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh <args>
```

Do NOT conclude "I can't verify from here" and stop. This mistake has now happened
twice (the note below, and #5934); the script's error message itself now spells out
the correct invocation. See hard rule `hr-verify-repo-capability-claim-before-assert`
— a fail-safe/degraded probe output is *inconclusive*, never proof of a capability gap.

## Exit 3 from the 11211 dispatch-recovery probe (not a Better Stack read)

`scripts/followthroughs/dispatch-recovery-sweeper-11211.sh` reads Sentry and the Supabase Management API, never Better Stack; it is listed here because it is the sibling of the Better Stack follow-through probes in `scheduled-followthrough-sweeper.yml`. Its exit 3 (CANNOT ESTABLISH) repeats in every daily sweeper comment and is never a verdict. The comment carries a fixed reason; the credentials are GitHub repository secrets, not Doppler (`SENTRY_ACTIONS_RO_TOKEN` is deliberately not mirrored to Doppler, per the workflow comment; `SUPABASE_ACCESS_TOKEN` is bound the same way). Map of the reason:

| Reason in the comment | Meaning | Action |
| --- | --- | --- |
| `<NAME> unusable` | The secret is unset, empty or has a character outside the token allowlist. | Re-set the repository secret named in the reason. |
| `Sentry read failed (http=401)` or `(http=403)`, or the same for Supabase | The token was rejected: revoked, expired, or without the read scope. | Re-mint the token with read-only scope and update the repository secret. |
| `... (http=000)` | No HTTP answer: DNS or connect failure, or the probe's `--max-time 30` expired. | Usually transient; it repeats daily, so act only if it persists. |
| `... (http=429)` | Rate limited by the vendor. | Transient; the next daily sweep retries. |
| `... (http=5xx)` | Vendor error. | Transient; check the vendor status page if it persists. |
| `... unparseable`, `the query is not a single SELECT` | The response shape changed, or the pinned query was edited. | Read the probe header and its suite; a code fix, not a credential fix. |

## Why this exists (the three-token trap)

Better Stack has **three** distinct credentials and it is easy to reach for the
wrong one (we initially skipped log-querying believing we lacked access — we did
not):

| Credential (Doppler `soleur`) | Scope | Use for |
|---|---|---|
| `BETTERSTACK_LOGS_TOKEN` (`prd`) | **ingest only** (write) | Vector → Better Stack shipping. CANNOT read. |
| `BETTERSTACK_API_TOKEN` (`prd_terraform`) | Telemetry mgmt API | sources, **connections**, metadata. NOT log content. |
| `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}` (`prd_terraform`) | ClickHouse HTTP read | **reading historical logs/metrics via SQL** |

The query creds are a ClickHouse HTTP *connection* — a username/password pair
Basic-auth'd against a regional ClickHouse endpoint, separate from both tokens.

## Connection details (re-provisioned 2026-09-09)

> **A SQL API CONNECTION DOES NOT SEE SOURCES CREATED AFTER IT — and the error looks exactly
> like a missing table. This cost five days (#7855, #7867); read it before diagnosing any
> "the source is not storing" symptom.**
>
> The connection provisioned 2026-06-01 could not see source `2734275`, created 2026-09-03.
> Every read against the newer source returned:
>
> ```
> Code: 701. DB::Exception: Requested cluster 't520508_soleur_git_data_prd_logs' not found. (CLUSTER_DOESNT_EXIST)
> ```
>
> **That message says `cluster`, not `table`.** It means *this connection does not know that
> cluster*. It was read instead as "Better Stack creates a table lazily on the first stored row,
> so nothing has ever been stored" — which is a coherent reading, is wrong, and is
> indistinguishable from the real thing without a second connection to compare against.
>
> Everything downstream of that misreading was self-consistent and false: writes were being
> acknowledged with `202` and **were being stored**; a disposable `platform=vector` test source
> read as empty for the same connection-scope reason; and a rung-2 rehearsal that had actually
> PASSED reported `TRANSIENT` twenty times. The control source kept querying fine throughout —
> because it predated the connection — which made the failure look source-specific.
>
> **(#13157) Before applying the rule below, re-read for ~10 minutes.** A counter-measurement,
> 2026-12-03: an existing connection answered `CLUSTER_DOESNT_EXIST` on a source seconds old and
> read it a few minutes later (§"Connection details"). A failed read right after a mint can be a
> delay, not a connection-scope gap; only a failure that persists calls for a new connection.
>
> **Rule: adding a Better Stack source is not complete until the SQL API connection reads it.** When a
> read of the new table still fails after the ~10-minute re-read above, re-provision the connection: create the new connection FIRST and verify the new table reads, then rotate
> the Doppler values — additively, so working queries never break (`POST /api/v1/connections`
> is non-destructive; deleting the old one first is not).
>
> **Diagnostic that separates the two states in one call:** query the NEW table and a KNOWN-OLD
> table through the same connection. If the old one answers and the new one raises
> `CLUSTER_DOESNT_EXIST`, the connection is stale — not the source. **Unless the new source is minutes old:** then
> the same answer is the read delay above (measured 2026-12-03), so re-read for ~10 minutes before creating a
> connection. A connection created inside that window is an unused team-wide read credential (607388 was one).

- Source: `soleur-inngest-vector-prd` — id **2457081**, team **520508**, table_name `soleur_inngest_vector_prd_3`, `data_region` `eu-central-1a`, **90-day log retention**.
  **(#7772) CORRECTED 2026-09-04 — this line read `region eu-fsn-3, 3-day log retention` and both halves were wrong.** The region is a vendor RENAME, not a move (see the naming note below). The retention was a FREE-TIER value that predates the 2026-08-16 move to a paid plan; measured twice on two endpoint shapes (`GET /api/v2/sources` and `GET /api/v2/sources/<id>`), this source reports `logs_retention=90` and `metrics_retention=90`. The stale figure had propagated into the Art. 30 register and both published legal documents, all corrected in the same change. `logs_retention` is a PER-SOURCE attribute, not a billing field — so read it here rather than inferring it from the account tier, which genuinely cannot be pulled (`/sources/<id>/usage`, `/usage`, `/billing` all 404).
- Source: `soleur-git-data-prd` — id **2734275**, team **520508**, table_name `soleur_git_data_prd`, `data_region` `eu-central-1a`, **90-day log retention**, ingesting host `s2734275.eu-central-1a.betterstackdata.com`. git-data's OWN source since #7772. `remote()` identifier: `t520508_soleur_git_data_prd_logs`.
- Source: `soleur-bastion-logs-prd` (#13157) — team **520508**, `data_region` `eu-central-1a`, **90-day log retention**, one writer (the bastion's kernel marker) plus one historical `SOLEUR_BOOTSTRAP_PROBE` row from the 2026-12-03 run; **(#12867 J-log) a second writer**, the bastion's jump login log (`SOLEUR_BASTION_JUMP v=1 role=bastion` lines, read with `scripts/bastion-jump-log-read.sh`), from the first replace that boots it. Minted out of band by the `mint` stage of the #13157 spec directory's `bootstrap.sh` (owner go); its id and `remote()` identifiers are the `BS_BASTION_*` constants in `scripts/lib/betterstack-sources.sh`, and its ingesting URL is the `bastion_betterstack_ingest_url` local in `apps/web-platform/infra/bastion.tf` (no script reads it elsewhere; the ingest-parity gate binds that host to the lib id), all filled from the mint's `SOLEUR_BKM_PINS` line on 2026-12-03 (source id 2868384). The existing connection reads it, after a short delay (the measurement is in the region-naming note below).
- Source: `soleur-factory-runner-stg` (#14326, ADR-352; **built, not provisioned**) — created at the runner's A1 stage by `apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh`, which prints its id, ingest host and table identifier (never a token) and refuses a source outside `data_region` `eu-central-1a` or without 90-day log retention. It has one writer: the factory runner host's Vector. It ships six journald `SyslogIdentifier` values, rebuilt from an allowlist, so the identifier is the lowercase field `syslog_identifier`. No new query connection is planned: as for the bastion source, the existing connection is expected to read it once the read delay has passed. Its table identifier is the committed `RUNNER_BS_TABLE` constant in `apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh`, landed by the post-A1 alerts PR (CTO F16). Until then that constant is empty, and the probe exits 3. See [Querying the factory runner source](#querying-the-factory-runner-source-soleur-factory-runner-stg-14326).
- **Region naming, so nobody re-derives it:** `eu-fsn-3` and `eu-central-1a` are the SAME cluster — the former is the vendor's earlier name, CNAMEs to the latter, and both resolve to an identical five-address A set (`195.63.225.49/.50/.53/.70/.72`, measured 2026-09-04). Query creds are region-scoped, not source-scoped, so ONE connection reaches BOTH sources. **(#13157) CORRECTED 2026-12-03** — this note said a connection does not read a source created after it, so a new source needs a new connection. That was not observed on 2026-12-03, which is not proof it never happens: the multi-day gap in #7867 may have been the vendor fault it fixed. Measured 2026-12-03 on the bastion mint (source 2868384): a read through the connection Doppler `prd_terraform` holds, seconds after the mint, answered HTTP 500 `CLUSTER_DOESNT_EXIST`; the SAME connection read the bastion table a few minutes later. Every connection then listed (424104, 260227) predates the source; the third, 607388, was an orphan Doppler never received, deleted the same day (below). A new source becomes queryable only after a short delay, and a read in that window looks exactly like a connection that does not cover it.
- Query host: `eu-central-1a-connect.betterstackdata.com` (region-scoped — creds fail against other clusters).
  **(#7898) CORRECTED 2026-09-09 — this line named the stale `eu-fsn-3` connect hostname, with an explicit `:443`.** (The dead string is not reproduced here: a grep for it is an acceptance criterion, and a corrective note that keeps the token alive defeats the check.) Pulled read-only from the config the workflows actually inject (`doppler secrets get BETTERSTACK_QUERY_HOST -p soleur -c prd_terraform --plain`), the live value is `eu-central-1a-connect.betterstackdata.com`, with no explicit `:443`. This is a stale NAME, not a wrong cluster — per the naming note above, `eu-fsn-3` and `eu-central-1a` are the same cluster and the old name still resolves. Both values share the `betterstackdata.com` apex, which is what `scripts/betterstack-query.sh`'s allowlist pins.
  **(#7867) The connection itself was re-provisioned the same day** (id `424104`, `client_type=clickhouse`, `team_ids=[520508]`) so it covers source `2734275`, and `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}` in `soleur/prd_terraform` were rotated to it. The previous connection was left in place rather than deleted, so any consumer still holding the previous credentials keeps working against the sources it could already see.
  **(#13157) No new connection for the bastion source.** The existing connection reads it (above), so `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}` were not rotated and the live connection is unchanged. The `connection` stage was removed from the bootstrap (CTO ruling, 2026-12-03); a future rotation follows §"Re-minting the query connection" (owner-gated), and the rotation tool is tracked in #13504. History: the stage's first run, before it waited out the read delay, created connection **607388** seconds after the mint, failed its probe the same way, and stopped before any rotation (`SOLEUR_BKM_CONNECTION_ORPHAN id=607388`). 607388 was unused and could read every team table; the `connection-orphan-delete` stage deleted it on the owner's go the same day (verify afterwards: connections 424104 and 260227, `connection ok`). That delete stage was removed in review round 3 (CTO ruling on the K1 amendment, 2026-12-03).
- **Hot vs archive.** Rows age out of `remote(<table>)` into the S3 archive quickly — measured 2026-09-09, a row posted seconds earlier is in `remote()` within ~75 s, while rows five days old are readable ONLY via `s3Cluster(primary, <table>_s3)`. Any query over historical data must `UNION ALL` both arms; `git-data-rung2-evidence-capture.sh` already does.
- `remote()` table identifier: **`t<TEAM_ID>_<table_name>_logs`** → `t520508_soleur_inngest_vector_prd_3_logs`. The docs' `t123456_...` placeholder is the **team id**, not the source id. (Suffixes: `_logs`, `_metrics`, `_spans`.)

## Re-minting the query connection (if creds are lost/rotated)

**Status: owner-gated, by hand, and untested.** #13504 tracks the rotation tool. Until it ships, this section is a
list of constraints, not a procedure: it holds no command that writes, and nothing here has been run end to end. If a
rotation is needed and #13504 has not shipped, the preferred path is to ship #13504 first. A hand rotation is for when
the readers are already dead. Each write in it is a production write that needs the owner's approval in that session.

The credential is team-wide. 12 files under `.github` read the three repository secrets
(`git grep -lE 'secrets\.BETTERSTACK_QUERY_(HOST|USERNAME|PASSWORD)' -- .github`). 6 more name the same values and read
them from Doppler through `doppler run`: 5 workflows and the composite action `cf-tunnel-registry-bridge`
(`git grep -lE 'BETTERSTACK_QUERY_' -- .github` lists 18 files in all; both counts measured 2026-12-04).

**When.** Only one of these qualifies:

- `--stage verify` of the #13157 `bootstrap.sh` printed `state=not-covering-persistent`, and printed it again on the
  re-runs its text asks for (after the read delay, ~10 minutes, §"Connection details", and once more later). One failed
  read is not enough: a vendor fault, or a source younger than the read delay, looks the same.
- `--stage verify` printed `state=read-failed` with `read_class=credentials-rejected`.

Nothing else qualifies. `credentials-absent` (the reader got an empty value; the credential still exists at the
vendor) is fixed by an owner-gated restore of the previous set from the Doppler `prd_terraform` config history, and the
repository secrets are not involved. `reader-refusal` (a usage error, the xtrace refusal, the host pin or the
credential-shape refusal) goes to the owner with the reader's own error line from a direct run, because verify discards
the reader's stderr. A new credential fixes neither.

**MUST rules.** They bind whoever composes the commands, and the owner checks them before approving each write:

- **a.** The API token reaches curl only on stdin (`-K -`). No credential value goes on argv, in `--body`, in an echoed variable or in a log.
- **b.** The create response (it holds the password) goes to a 0600 file, and that file is removed on every exit path: success, stop or failure. On any stop, note the new connection's id (never the password) for the owner.
- **c.** Write nothing unless the create returned 201 and host, username and password are all non-empty strings.
- **d.** Before any write, wait out the read delay, then read the bastion, control and git-data tables with the NEW values. The values go into the reader's environment from the file, never onto argv. Write nothing unless all three read. The wait is a floor, not a measurement: the ~10 minutes was measured for a new source on 2026-12-03, never for a new connection.
- **e.** Doppler `prd_terraform` gets all three values in one upload, so it never holds a mixed set.
- **f.** The repository secrets come from the verified Doppler values (one source of truth), and each value is checked non-empty immediately before its set. **A producer that can fail must never be piped into `gh secret set`: an empty stdin stores an empty secret.** The same rule applies to every restore in the rollback.
- **g.** The whole act runs in one sitting. A new shell or a resumed attempt starts again from Doppler, never from variables or files left by an earlier attempt.
- **h.** Delete no connection. Retiring the old one is a separate owner decision.

**Half-done states.** Each is a named risk until #13504 ships:

- Doppler is rotated and the repository secrets are not: the Doppler readers use the new set, the repository-secret
  readers the old one.
- A repository secret is EMPTY: every reader of it exits 3 (`credentials-absent`), and its alert reads stop.
- A new connection exists and nothing uses it: an unused team-wide read credential (607388 was one). Its id goes to
  the owner.

**Proof.** verify's `SOLEUR_BKM_CONNECTION ok` proves the Doppler store only. The repository store is proven only by a
workflow run that reads the secrets. A fresh update time in `gh secret list` is not a read proof.

**Rollback.**

- Trigger: the new set fails a read AFTER a write.
- Remedy: restore the previous set from the Doppler `prd_terraform` config history, then the repository secrets from those values under rule f.
- **Exception:** if the re-mint was for `credentials-rejected`, the previous set is dead. Do not roll back; take it to the owner.

Outside that exception the restored set reads, because the old connection still exists (rule h).

List existing connections: `GET https://logs.betterstack.com/api/v1/connections` (Bearer `BETTERSTACK_API_TOKEN`).

## Query mechanics

- Endpoint: `POST https://$BETTERSTACK_QUERY_HOST?output_format_pretty_row_numbers=0`, Basic auth, body = SQL, `Content-type: plain/text`.
- **(#7898) The destination is PINNED, and so are the table arguments.** `scripts/betterstack-query.sh` extracts the authority from `BETTERSTACK_QUERY_HOST` and refuses anything that is not `*.betterstackdata.com` (exit 2) before it attaches the credential — curl sends Basic auth preemptively on the first request, so an unpinned host hands the ClickHouse read credential to whoever set the variable. (Since #9597 the pair rides curl's stdin as one `user = "USER:PASS"` config line, no longer `-u USER:PASS` on the argument list, which every local user reads from `/proc/<pid>/cmdline`.) `BS_TABLE` / `BS_TABLE_S3` (env or `--table` / `--table-s3`) must match `^[A-Za-z0-9_]+$`, because they interpolate into `remote()` and `s3Cluster()` whose leading arguments are an address and a URL; `--limit` must be numeric.
  - **(#9597) Exit 2 is also a credential-SHAPE refusal, not only the destination pin.** The reader checks the two values before it builds the stdin config line, because a quote, a backslash or a newline changes how curl parses `user = "..."` (a newline starts a second directive). It refuses any control character, a double quote, a backslash, a colon in `BETTERSTACK_QUERY_USERNAME` (the first colon is the user/password separator) and an empty value (empties normally exit 3 first, at the credential guard). Nothing is sent. stderr carries one line that names only the VARIABLE (never a value) and one marker line, `SOLEUR_CREDENTIAL_REFUSED script=betterstack-query reason=control_char` or `reason=token_shape`. `scripts/lib/betterstack-read-classify.sh` files it under `reader-refusal` with the other rc 2/64/78 causes, so read the message to tell them apart. The remedy is to re-mint that credential (or correct its Doppler value); it is not a reader bug and not a reason to file an issue about the reader.
    - **Self-check without SSH and without printing a value:** run the reader itself with the credentials injected, `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 1m --no-archive --limit 1 >/dev/null`. A refusal exits 2 with the marker and the variable name on stderr and sends no request; a usable pair exits 0 (or 22 for a rejected-but-well-formed credential, which is a different fault). In CI or a sweeper run log, search the job output for `SOLEUR_CREDENTIAL_REFUSED script=betterstack-query`; the marker line is value-free, so it is safe in a public log.
  - **Consequence for a re-mint:** a connection minted in a region whose host falls outside that apex would be refused. Every observed value is under it; if the vendor ever changes the apex, the allowlist in `scripts/betterstack-query.sh` is the one place to update.
  - **Consequence for a test:** there is deliberately no host-override seam. A suite that needs to exercise the egress path shims `curl` — `run_sql()` is the sole egress site — and uses a synthetic vendor-shaped host. Worked examples: `tests/scripts/test-betterstack-query-archive.sh` (shell-function shim) and `tests/scripts/test-git-data-rung2-evidence-capture.sh` (shim on `PATH`).
  - **Read the residual plainly:** `*.betterstackdata.com` covers every Better Stack *tenant*, not just ours. The pin narrows the adversary set from anyone to any Better Stack customer; it does not close it (ADR-052).
- **(#8043 Guard 5) `--table` / `--table-s3` are honoured in BOTH modes — never silently dropped.** Until 2026-09-11, mode 1 (raw SQL) ran its query and exited before the mode-2 flag loop, so `betterstack-query.sh "SELECT … remote($BS_TABLE) …" --table t520508_soleur_git_data_prd_logs` silently read the DEFAULT (shared inngest) source with exit 0. Against a git-data host that is a plausible empty result — the false verdict "the boot was dark" — and it nearly produced exactly that on #8043. The script now pre-scans both table flags ahead of mode dispatch (see the `PRE-SCAN` comment block in `scripts/betterstack-query.sh`), so they work on either side of the SQL, `--table` derives the `_s3` name for `$BS_TABLE_S3` in mode 1 just as in mode 2, and an explicit `--table-s3` / `BS_TABLE_S3` env still wins regardless of order.
  - **Exit 64 from a table flag** means a USAGE error, the same code as an unknown flag: a bare trailing `--table` with no value, or a non-`_logs` table (`_metrics`, `_spans`) with no explicit archive at a point that needs one — mode 2 without `--no-archive`, or a raw query that spells `$BS_TABLE_S3`. It is never exit 2 (identifier refusal) or exit 3 (creds not injected); read the message, it names `BS_TABLE`.
  - **The canonical way to read git-data's own source is the environment, not the flag:** `export BS_TABLE=t520508_soleur_git_data_prd_logs` — which is what `scripts/followthroughs/git-data-rung2-evidence-capture.sh` does (its `PIN THE TABLE TO GIT-DATA'S OWN SOURCE` block), so every raw query it issues, and the derived `_s3` sibling, stay on one source by construction. Pinned by the `mode 1:` rows of `tests/scripts/test-betterstack-query-archive.sh`.
- Always end SELECTs with `FORMAT JSONEachRow` for line-delimited JSON.
- **(#8296) Three reads that report a false ABSENCE.** `--grep` is a literal `LIKE '%…%'` — `'a\|b'` matches the six-character string, never an alternation; run one grep per term. A tag read with `--limit` lets heartbeats scroll a rare transition row out of the window (the LUKS FSM `cutover-complete` row was "absent" for 30 min while present) — grep the transition REASON, not the tag. And an FSM row's `message` is a JSON OBJECT, so `.message[0:230]` errors and reads as no rows; test `type` before slicing. A negative read must also be bounded AFTER the action's own timestamp with slack: a window ending at `14:50:16` missed a write at `14:50:16.9`.
- **(#8754) Counting a RARE event (a successful login, a single error class) across a long window: use the event's exact string, one window at a time, and a positive control that proves the window is covered.** `--grep` is a substring `LIKE`, so `Accepted` also matches sshd's `signature algorithm ssh-rsa not in PubkeyAcceptedAlgorithms` REJECTIONS; grep `Accepted publickey` / `session opened for user` instead. A noisy grep (`sshd`) hits `--limit 5000` in every multi-day window, so a count taken from it is a count of the rows returned, not of the rows that exist; the rare string itself returns well under the cap. A zero only means "did not happen" once a common row from the SAME host in the SAME window comes back (for example `Invalid user` with `--limit 50`). If no such row comes back, the window is not covered (the logs were not shipped, or were not retained) and the answer is INCONCLUSIVE, not zero.
- Columns: `dt` (use for WHERE/ORDER), `raw` (the full log line as text/JSON). **What `dt` measures depends on the emitter.** For the Vector-shipped inngest source it is the warehouse's RECEIVE time, not the host's event time — measured 2026-09-24 (#8759): `dt` equals the `ingest_time` column byte-for-byte, sits ~1 s after the row's own journald `timestamp`, and one HTTP batch shares one `dt`. The host's own clock is inside `raw` (`timestamp`, `__REALTIME_TIMESTAMP`). Before treating `dt` as either clock for a new source, measure it: `SELECT dt, ingest_time, raw … LIMIT 5`.
- **(#9784) The `dt` measurement above is per-emitter.** A host that HTTP-POSTs its own top-level `"dt"` (the Inngest backstop wipe host) may have it kept as the row time; measure with `SELECT dt, ingest_time, raw` before treating `dt` as receive time for that source.
- Recent logs: `remote(t520508_..._logs)`. Older than the hot window: `s3Cluster(primary, t520508_..._s3)` with `WHERE _row_type = 1`, `UNION ALL`-combined.
- **(#14844) Compare `dt` only in the WHERE, with one query for each period.** A second comparison in the SELECT (`countIf(dt > …)`) over the hot-plus-archive union silently drops archived rows: it counted 1 marker where a plain query counted 242, with no error. See `knowledge-base/project/learnings/integration-issues/2026-12-28-a-second-comparison-on-dt-silently-drops-the-archived-rows.md`.

## App container pino lines (cron failures) — now queryable (#4773, 2026-06-02)

**Closed (was a coverage gap discovered 2026-06-01).** The Next.js app container's
pino stdout — including `spawnClaudeEval` cron output, `fn: cron-<name>` — now
ships to this source. The container starts with `--log-driver journald`
(cloud-init.yml + ci-deploy.sh, all 3 `docker run` sites), and Vector's
`app_container_journald` source ingests it filtered to pino **WARN+** (level ≥ 40)
via `app_container_warn_filter`, then through the same 3-stage `pii_scrub_*`
redaction as every other source.

Query cron pino lines in Better Stack by `source_kind`:

```sql
SELECT dt, raw FROM remote(t520508_..._logs)
WHERE raw LIKE '%"source_kind":"app_container"%'
  AND raw LIKE '%"fn":"cron-growth-audit"%'
ORDER BY dt DESC LIMIT 50 FORMAT JSONEachRow
```

Two deliberate trade-offs:

- **WARN+ only.** The filter parses the pino `level` field (NOT journald
  `PRIORITY` — Docker's journald driver maps all stdout to PRIORITY 6 regardless
  of pino level, so a PRIORITY filter would drop everything). INFO/DEBUG (the
  request-log firehose) is dropped for quota. A non-zero claude exit logs at
  error level → shipped. The INFO-level `claude --print` **max-turns notice**
  is NOT here — it reaches **Sentry** via the `scheduled-output-missing`
  `extra.stdoutTail` (#4773 PR-A), alongside `extra.stderrTail`/`extra.exitCode`.
- **Container log retention moved to journald.** Switching off `json-file`
  dropped its `max-size 10m/max-file 3` rotation; the container's `docker logs`
  and retention are now governed by journald. The host provisions an explicit
  bound (`journald-soleur.conf`: `Storage=persistent`, `SystemMaxUse=1G`,
  `SystemKeepFree=2G`), so the journal survives reboot and the redirected
  container volume cannot evict the supervisor/system journal that Sources 1/2
  depend on.
- **Rollout on existing hosts (non-load-bearing order).** PR-C is fully active
  only after BOTH (a) an inngest-bootstrap deploy ships the new `vector.toml`,
  AND (b) a web-platform deploy re-creates the `soleur-web-platform` container
  with `--log-driver journald`. Either interleaving degrades gracefully: a
  journald source with no matching lines is benign, and a journald-logging
  container with no matching source just isn't shipped until the config lands.
  No operator action beyond a normal deploy of both components.

## Querying Anthropic cost markers (`SOLEUR_CLAUDE_COST` / `_DAILY`)

The production Claude fleet emits two structured cost-marker families at pino
**WARN** (so the same `app_container_warn_filter` ships them). Both ride the
existing app-container → journald → Vector → Better Stack path — **no
`betterstack-query.sh` change**; the `--grep` form already does `raw LIKE '%…%'`:

```bash
doppler run -p soleur -c prd_terraform -- \
  scripts/betterstack-query.sh --since 48h --grep SOLEUR_CLAUDE_COST --limit 20
```

- **`SOLEUR_CLAUDE_COST`** — per-turn (sessions) + per-run (crons). Emitted from
  the `cost-writer` choke point (`source ∈ {agent-runner, cc-soleur-go,
  leader-loop}`), the `spawnClaudeEval` substrate (`source: "cron:<name>"`,
  `capture_status ∈ {ok, no-result-event, parse-error, timeout}`), and the
  `postAnthropicMessage` HTTP transport (`cron:<name>`, tokens-only). A
  `capture_status != "ok"` row is a *shipped* capture-failure event — NOT
  row-absence — so "capture broke" is distinguishable from "genuinely \$0".
  - **Hosted chat (`agent-runner`, `cc-soleur-go`):** one marker is one turn that
    reached a result, so count markers per `model` to count turns. `model` is the
    model the turn was asked to run on, also after a refusal fallback. The token
    fields cover that turn. **Never sum `cost_usd` for these two sources**: it is
    the running total of the SDK session.
- **`SOLEUR_CLAUDE_COST_DAILY`** — the once-a-day Admin cost-report cron
  (`cron-anthropic-cost-report`), carrying the org-total `cost_usd` + a per-model
  array. A `{status:"key-missing"}` row is the correct **dark** signal while
  `ANTHROPIC_ADMIN_KEY` is unprovisioned (do NOT triage its absence as a
  regression during the mint window).
  - **`days_since_first_dark`** — whole UTC days since the *first observed* dark
    fire (2026-07-10), present on `key-missing` rows only. It is **not** the age
    of the current dark window: it never resets, so after a mint-then-rotate it
    reads the full elapsed span on day one of a benign gap. Read it as "how long
    has this surface been unprovisioned at least once", never as "how long has it
    been broken right now". Nothing branches on it.
  - **Absent-vs-zero trap.** The field is *omitted* on `status:"ok"` rows, and
    `JSONExtractInt(raw,'days_since_first_dark')` returns **0** for a missing key.
    So a healthy `ok` row and a genuine day-0 dark row are indistinguishable by
    that extract alone. Any panel or query MUST filter `status='key-missing'`
    **first**.
  - **Field-isolate before trusting a match.** `--grep` is an unanchored
    `raw LIKE '%…%'` over the Better Stack source that host multiplexes into —
    `2457081` for the web, inngest and registry planes, `2734275` for git-data
    since #7772 — so a `--grep` sweep must name the source it is sweeping rather
    than assume there is only one. GitHub webhook payloads (issue and PR bodies) reach that source —
    so any issue/PR text quoting the marker name will match. A structural check
    is used rather than a `source_kind` filter because it holds regardless of
    which Vector source an echo arrives on. A trustworthy producer row has `component` =
    `claude-cost` (the pino base field from `claude-cost-marker.ts`) as a
    key of the decoded `raw`'s **`.message` object** (measured 2026-09-12: the
    app-container line is stored as `{"message": {…pino fields…}}`, so the
    fields are one level down, never at the top level), not as nested string
    content. Match structurally (decode `raw`, then check `.message.component`)
    rather than by substring;
    `scripts/followthroughs/run-report-exit-first-contact-8076.sh` is the
    worked example (its fixture suite pins the live shape and reds on a
    top-level reader); `anthropic-admin-key-6297.sh` reads `.message` first
    and falls back to the top level.
  - **Expect a permanently-dark surface until an account-tier decision is made.**
    The Admin API is unavailable to individual accounts, and the operator's org is
    one — `platform.claude.com/settings/admin-keys` returns "Page not found".
    Until the org is converted to a team organization, `key-missing` is the
    steady state, not a transient mint window. See ADR-108 §Consequences and
    issue #6297.

### `SOLEUR_CRON_FILING_DENY` — a cron run was denied a filing

Emitted by `apps/web-platform/server/cron-filing-deny-marker.ts` (called from
`_cron-claude-eval-substrate.ts` `finish()`) at pino **WARN** (same
`app_container_warn_filter`, same path as the cost markers, no
`betterstack-query.sh` change) when a cron run's result event carried
filing-shaped `permission_denials` — a `gh issue create` or
`gh api …/issues` create the containment hook refused (ADR-216 addendum, the
run-report population). The substrate reads `permission_denials[]` from the
result event itself; there is no hook-written deny log to look for.

Fields: `fn` (Inngest function id), `run_id` (the Inngest run id — the join
key below), `spawn_started_at` (the claude-eval child's spawn instant; NOT the
handler's memoized `runStartedAt`, which is minutes earlier), `count` (denied
filing commands in the run), `commands` (command HEADS — `gh issue create` or
`gh api <endpoint path>`, query string dropped, capped — never a title, a
body, or a credential), `capture_status` (`ok`, or `field-absent` when the
result event parsed but carried no `permission_denials` array: count 0 then
means "the deny channel went dark", not "no denials").

```bash
doppler run -p soleur -c prd_terraform -- \
  bash scripts/betterstack-query.sh --since 7d --grep SOLEUR_CRON_FILING_DENY \
  | jq -R -r 'fromjson? | .raw | fromjson? | objects | .message | select(type == "object" and .component == "cron-filing-deny") | [.fn, .run_id, .count, .capture_status] | @tsv'
```

Three caveats before reading a zero as clean:

- **Row shape.** The pino payload sits under `.message` of the decoded `raw`
  (measured 2026-09-12: 38/40 live rows), so field-isolate on
  `.message.component`, never on top-level keys — a top-level reader returns
  nothing on every row and looks exactly like "no denials".
- **Capture.** A run killed at `maxTurnDurationMs`, OOM-killed, or whose
  stdout was truncated has NO result event and therefore no deny marker even
  if it was denied. Its `SOLEUR_CLAUDE_COST` row carries
  `capture_status != ok`; treat such a run's deny status as UNKNOWN.
- **Shape, not reason.** `permission_denials[]` carries the command, not the
  deny reason, so a filing-shaped command refused for another cause (a
  metachar, an allowlist miss) is counted too. The marker measures "a filing
  was refused", which is the operator question; it does not attribute the
  refusal to the filing gate specifically.

A deny alone does not say whether the run recovered. Discriminate the two
outcomes by joining the marker's `run_id` to the Sentry tag `inngest.run_id`
(set by `sentry-correlation.ts` on every event in the run):

- **Denied and vanished** — a Sentry `scheduled-output-missing` event exists
  for that `fn` with the same `inngest.run_id`: the cron never filed its
  run-report, the persistence handshake refused the artifacts, and the
  heartbeat reads the run as silence. This is the #8059 shape and the reason
  exit 0 exists. (`cron-legal-audit` is the exception: it is
  `resolveBestEffortEvalOk` and emits no `scheduled-output-missing`; its only
  backstop is the heartbeat's `maxGapDays`, so a deny-then-abandon there reads
  as "denied then complied" until the gap trips.)
- **Denied then complied** — no matching `scheduled-output-missing`: the agent
  retried under an exit (usually exit 1, `meta/machinery`) and the run-report
  landed. Check measurement line 1d for the residue and the sweeper for a
  mis-labelled report.

The marker is the deny-side half of that join; the Sentry event is the
outcome-side half. Neither alone is the answer.

### `cron-containment-new-rule-deny` — a #12757 containment rule refused a cron tool call

Emitted by `_cron-claude-eval-substrate.ts` through `warnSilentFallback` (pino WARN plus a Sentry warning) once per
rule per run, from the result event's `permission_denials[]` re-classified by the hook's `classifyNewRuleDeny`. Fields:
`op` = `cron-containment-new-rule-deny`, `rule` (`git-gh-shape`, `protected-gitconfig`, `protected-xdg-git`,
`protected-trust-root`), `cron`, `count`. No command or path text is ever carried. Skipped for the `no-file-tools`
crons. It is an attribution metric: a `git -C dir status` that was never allowlisted now counts as `git-gh-shape`, so
read the run before calling a non-zero count an over-deny.

Sentry: search `op:cron-containment-new-rule-deny` and group by the `rule` tag (or `cron`). Better Stack (the pino row
carries `rule`/`cron`/`count` as fields; tags are Sentry-only):

```bash
doppler run -p soleur -c prd_terraform -- \
  bash scripts/betterstack-query.sh --since 7d --grep cron-containment-new-rule-deny \
  | jq -R -r 'fromjson? | .raw | fromjson? | objects | .message | select(type == "object" and .op == "cron-containment-new-rule-deny") | [.cron, .rule, .count] | @tsv'
```

A sustained `git-gh-shape` count on `cron-bug-fixer` with no bot-fix PR is the over-deny signature (plan
`## User-Brand Impact`); check for a `bot-fix/attempted` label on the issue and remove it after a revert.

### `SOLEUR_COMPOUND_PROMOTE_OUTCOME` — what the weekly self-improvement run DID

Emitted by `apps/web-platform/server/inngest/functions/cron-compound-promote.ts`
`emitOutcomeMarker()` at pino **WARN** (same `app_container_warn_filter`, same
path as the cost markers) on **every** terminal exit of the promoter — the
census guard `cron-compound-promote-outcome-census.test.ts` fails the build if
a return is added without one. Before #8281 the promoter had been silently dead
since 2026-07-06: every exit returned a `status` string that reached nowhere,
so the only signal was the Sentry heartbeat, which proves LIVENESS, not work
(measured: a completed 516,512-input-token Anthropic call producing nothing,
invisible for ten weeks).

Fields: `status` (closed union: `disabled` | `deduped` | `week-cap-reached` |
`empty-corpus` | `anthropic-truncated` | `no-qualifying-clusters` | `completed`
| `error` — eight values from seven return sites), `cluster_unusable` (only with
`anthropic-truncated`, which covers EVERY unusable clustering answer, not only a cut one;
closed: a stop reason other than `end_turn` such as `max_tokens`, `refusal` or
`schema_enforcement_failed`, `unknown` for a stop we do not know, or `empty` / `malformed` for a
finished answer with no text or no valid cluster list; the Sentry event is op `anthropic-cluster`,
or `anthropic-cluster-shape-invalid` when only the list is missing, and an unfinished answer
carries the tags `stop_reason`, `category` and `model`), `trigger` (`cron` for the
`0 0 * * 0` fire, `manual` for `cron/compound-promote.manual-trigger`; BOTH
dispatch the same handler, so this field is the only thing that distinguishes
them), `run_id` (join key to Sentry `inngest.run_id`), `corpus_count`,
`corpus_input_bytes`, `clusters_proposed`, `clusters_opened`, `refusals[]`
(one enum per refused cluster, capped at 20), `refusals_total` (the uncapped
count — compare it with `refusals | length` before reading a capped list as
complete), `refusal_detail[]` (capped at 20 — see below; #8427 widened it past
`{cluster_hash, reason}`), and on `error` only,
`error_class` + an `error_message` scrubbed by `redactGithubSourcedText`
(token / JWT / email / credential-URL shapes) and capped at 200 bytes. The
row carries `component: "compound-promote"` (emitter:
`server/compound-promote-marker.ts`, PR #8344).

Further fields appear **only on a manual run with `input:"patterns"`** (ADR-300);
the scheduled row's field set is unchanged, so their absence is the normal shape for
`trigger: "cron"`: `input_source` (`patterns`; never emitted on the corpus arm), `patterns_open` (count of open
pattern pages loaded), `ledger_read` (`ok` | `failed`; `failed` rides a `status: "error"`
row), `ledger_suppressed` (clusters dropped because the same recomputed hash was already
proposed, each also a `ledger-suppressed` entry in `refusals[]` / `refusal_detail[]`),
`ledger_prs_scanned` (the raw GitHub search hit count, before title and author filtering)
and `ledger_title_skipped` (bot-authored search items skipped because the title did not
match the anchored promote-cluster title pattern; warn-level, does not fail by itself, but if
every bot PR was retitled the read fails `drift`; a human-retitled PR stops suppressing). The
early terminal rows `disabled`, `deduped` and `week-cap-reached` carry ONLY `input_source` (and the boolean `create_requested`, below). Every one
is a number or a closed enum (`create_requested` is a boolean). The ledger read has a usable ceiling of 999 search hits (10 pages of
100, and a full last page throws `page-cap`). On a failed read the marker has no cause field:
after Inngest retries (`retries:1`) it shows `status=error`, `ledger_read=failed`,
a static `error_message` and an `error_class` that is `StepError` in the SDK's shape (an exhausted `step.run` reaches the handler as `StepError`, and a production bundle may minify class names, so key on `ledger_read=failed`, not on the class name); the seven causes (`http-5xx`,
`rate-limit`, `page-cap`, `incomplete`, `unparseable`, `drift`, `transport`) are the Sentry `cause`
tag on op `ledger-read-failed`. How to read
them: [`compound-promote-runbook.md`](./compound-promote-runbook.md) section "The `input`
option and the patterns-path marker fields".

```bash
doppler run -p soleur -c prd_terraform -- \
  bash scripts/betterstack-query.sh --since 30d --grep SOLEUR_COMPOUND_PROMOTE_OUTCOME --limit 50 \
  | jq -R -r 'fromjson? | . as $r | ($r.raw|fromjson?|objects).message
              | select(type == "object" and .SOLEUR_COMPOUND_PROMOTE_OUTCOME == true and .fn == "cron-compound-promote")
              | [$r.dt, .trigger, .status, (.cluster_unusable//"-"), (.corpus_count//"-"), (.clusters_proposed//"-"),
                 (.clusters_opened//"-"), ((.refusals//[])|join(",")),
                 ((.refusal_detail//[])
                    | map("\(.cluster_hash[0:8]):\(.reason)"
                          + ":len=\(.diff_len//"-")"
                          + ":fenced=\(if .diff_fenced == null then "-" else .diff_fenced end)"
                          + ":hdr=\(if .diff_header_pair == null then "-" else .diff_header_pair end)"
                          + ":hunk=\(if .diff_hunk == null then "-" else .diff_hunk end)")
                    | join(" | "))] | @tsv'
```

The six patterns-path fields are top-level keys of the decoded `.message` object, so they need no
extra decoding. Copy-paste recipe (rows from a manual `input:"patterns"` run only; a row with
`-` in every column on a manual trigger means the option did not reach the handler, or the run was a manual corpus run):

```bash
doppler run -p soleur -c prd_terraform -- \
  bash scripts/betterstack-query.sh --since 30d --grep SOLEUR_COMPOUND_PROMOTE_OUTCOME --limit 50 \
  | jq -R -r 'fromjson? | . as $r | ($r.raw|fromjson?|objects).message
              | select(type == "object" and .SOLEUR_COMPOUND_PROMOTE_OUTCOME == true and .fn == "cron-compound-promote" and .trigger == "manual")
              | [$r.dt, .status, (.input_source//"-"), (.patterns_open//"-"), (.ledger_read//"-"),
                 (.ledger_suppressed//"-"), (.ledger_prs_scanned//"-"), (.ledger_title_skipped//"-"),
                 (.error_class//"-")] | @tsv'
```

The gated new-skill create arm (#10550, dark-launched, ADR-092 create-only amendment) adds closed fields. On a
manual `patterns` row `create_requested` (boolean) records whether the event carried `allow_create === true`, also on
the early `disabled`, `deduped` and `week-cap-reached` rows; the scheduled row and a manual corpus row carry none of
the create fields. When the arm ran the row also carries `create_arm` (`ran`, emitted ONLY then), `kind` (`create`),
`create_outcome` (`no_action` | `refused` | `opened`) and, as the case needs, `create_no_action_reason`
(`no-pattern-qualifies` | `all-owned` | `other`), `create_offered` (an integer count of the candidate patterns the arm would send to the
model; whenever a call was made it is the number offered, on a pre-call refusal it is the candidate count and no call was
spent, on a pre-call `no_action` it is `0`; absent on a `week-cap` or `index-empty` refusal, on `model-invalid/internal` (a step
defect, Sentry op `create-propose-internal`) and on a row whose memoized step output predates the field), `create_refusal_class` (one of `week-cap`, `create-open`,
`index-empty`, `input-size`, `model-invalid`, `shape`, `slug`, `prefer-patch`, `budget`, `scan`, `readme-sync`,
`stub-drift`, `persist`), `create_detail` (a closed token, never model text), the numbers `create_words`,
`create_cap`, `create_total`, `create_top1`, `create_nearest_rank`, the refusal evidence numbers `create_tokens`,
`create_max`, `create_bytes` (input-size), `create_path_index`, `create_file_index`, `create_missing_tools`,
`create_exit` (a gate script's exit code, or the exit status of a failed git call in the persist step), `create_changed_count`, and `create_pr` (the draft PR number). A refused
create adds ONE entry `create-refused` to `refusals[]` (the refusal reason; its class is the field above) and is
mirrored to Sentry as op `create-refused` tagged `class`. The create outcome rides the edit loop's `status`
(`completed` or `no-qualifying-clusters`), and `clusters_opened` counts edit PRs only. How to read each class and each
`create_detail` token: [`compound-promote-runbook.md`](./compound-promote-runbook.md) section "The gated new-skill
create arm". To read a `no_action` row against a `refused`
one, see the subsection "Reading a live-fire row" in that section. Copy-paste recipe. It selects every MANUAL `patterns` row (`create_requested` is `true` OR `false`
there); the rows that asked for a create are those with `.create_requested == true`. Empty output means no manual
`patterns` run in the window; an `allow_create` sent WITHOUT `input:"patterns"` leaves no trace on any row:

```bash
doppler run -p soleur -c prd_terraform -- \
  bash scripts/betterstack-query.sh --since 30d --grep SOLEUR_COMPOUND_PROMOTE_OUTCOME --limit 50 \
  | jq -R -r 'fromjson? | . as $r | ($r.raw|fromjson?|objects).message
              | select(type == "object" and .SOLEUR_COMPOUND_PROMOTE_OUTCOME == true and .fn == "cron-compound-promote" and .trigger == "manual" and .create_requested != null)
              | [$r.dt, .status, (.create_requested|tostring), (.create_arm//"-"), (.create_outcome//"-"),
                 (.create_refusal_class//"-"), (.create_detail//"-"), (.create_no_action_reason//"-"),
                 (.create_words//"-"), (.create_cap//"-"), (.create_total//"-"), (.create_top1//"-"),
                 (.create_nearest_rank//"-"), (.create_tokens//"-"), (.create_path_index//"-"), (.create_file_index//"-"),
                 (.create_missing_tools//"-"), (.create_exit//"-"), (.create_changed_count//"-"), (.create_pr//"-"), (.create_offered//"-")] | @tsv'
```

A row with `create_requested: true` and `-` in the `create_arm` column ended before the arm (read `status`: a saturated
week cap ends `week-cap-reached`; `empty-corpus`, `deduped` and `disabled` are early exits too, and `anthropic-truncated`
means the edit clustering answer was unusable (read `cluster_unusable`), which skips the arm on that path). A `create_requested` of `false` on a row you expected to create means the
`allow_create` event field did not reach the handler as the boolean `true`.

Reading it:

- **Field-isolate, never substring.** GitHub webhook payloads (issue and PR
  bodies) reach this source, and every artifact of #8281 quotes the marker
  name. A `grep -c` over undecoded `raw` counted this PR's own description as
  an emission. The `select` on `.fn` is what makes a row an emission.
- **`completed` with `clusters_opened: 0` is the interesting case**, and
  `refusals[]` is what separates "the corpus had nothing to propose"
  (`no-qualifying-clusters`, or `completed` with empty refusals) from "every
  cluster was refused" — the two states #8281 was filed to distinguish. The
  refusal enums name the gate: `diff-structural-op` / `diff-path-refused` (the
  allowlist), `corpus-shrink-refused` (the post-apply floor),
  `skill-conflict-guard`, `skill-conflict-guard-unverifiable`, `byte-budget-overflow`,
  `not-committed-*`.
  `refusal_detail[].cluster_hash` recurring week over week is a cluster the
  proposer keeps producing and the gates keep refusing.
- **`diff-underivable` is no longer an emitted value (#8427).** It was ONE
  literal covering SIX structurally different conditions, so a refusal said
  derivation had failed and nothing about why. It is now one value per site:

  | reason | what actually happened |
  |---|---|
  | `diff-underivable-read-tree` | `git read-tree HEAD` failed — a broken or empty checkout, not a bad proposal |
  | `diff-underivable-apply` | `git apply --cached` rejected the patch — the model's diff is malformed |
  | `diff-underivable-diff-index` | `git diff-index` failed — a git output-format break |
  | `diff-underivable-empty-pathset` | the patch applied but derived NO paths — a proposal that nets to no change |
  | `diff-underivable-unparsable-record` | a `diff-index` record we could not parse |
  | `diff-empty` | the proposal was empty or whitespace-only |

  **`diff-empty` deliberately does NOT carry the `diff-underivable` prefix.**
  The five `underivable-*` values do, so a SUBSTRING or full-text query on
  `diff-underivable` keeps matching those — but it stops matching the
  empty-proposal rows, which is intended. An EXACT-match alert condition on
  `refusals[]` breaks on all six values, not just `diff-empty`; nothing in this
  repo has one, and a saved query outside it cannot be verified from here. An empty proposal was never a derivation failure; this is a
  reclassification, not a compatibility break to route around.
- **The model no longer authors the diff (#10552), and seven `edit-*` reasons name why a draft was refused BEFORE `checkDiffPaths`.**
  Phase 2 asks the model for an anchor line and the lines to insert; the server splices them into the
  real HEAD text and derives the diff with git. A refusal at that step is one of:

  | reason | what actually happened | probe class |
  |---|---|---|
  | `edit-target-unreadable` | path not in HEAD, not a regular file, no trailing newline, or contains a carriage return | N (no proof) |
  | `edit-target-too-large` | base over 120,000 bytes (about 30k tokens); `review`, `work`, `ship`, `brainstorm` today (#10551) | N |
  | `edit-invalid` | schema, empty, charset, length, credential shape, rule-bullet shape, frontmatter or fence anchor, or an answer that did not end on `end_turn`; the cause is the Sentry `cause` tag (for an unfinished answer, the stop reason, with the tags `stop_reason`, `category` and `model`) | N |
  | `edit-anchor-not-found` | the anchor line does not occur in the file | N |
  | `edit-anchor-ambiguous` | the anchor line occurs more than once | N |
  | `edit-target-duplicate` | a second cluster on a target already drafted this run (both PRs would fork from one base) | N |
  | `edit-derive-failed` | a SERVER defect: the derived diff was not additive, or the derivation itself failed (Sentry op `draft-edit-error`) | F (defect) |

  One more pre-draft refusal is NOT an `edit-*` member (the census pins that prefix to the seven above), so it
  has its own row, like `target-path-refused`:

  | reason | what actually happened | probe class |
  |---|---|---|
  | `quorum-not-met` | the cluster had fewer than `PROMOTION_QUORUM` (5) distinct corpus-resolved source learnings; refused before the target file is read and before the phase-2 model call (the draft step's API-key check and always-loaded read still run first; ADR-092 Amendment 2026-10-20). Sentry tags `reason=quorum-not-met`, `cause=below-quorum`; `extra.source_count` (distinct resolved) and `extra.proposed_count` (the model's raw list length) are bare integers, also present on the mirrored error row (key `cluster_hash`), not on the `hash`-keyed warn line | N |
  | `ledger-suppressed` | patterns arm only: the cluster's recomputed hash is already proposed (open, merged, or closed unmerged within 60 days). Counted in `ledger_suppressed`; `clusters_proposed` stays pre-suppression. The model's clusters are sliced to the week-cap `remaining` (one less on an `allow_create` run) before suppression, so a repeated suppressed cluster can end a week `no-qualifying-clusters` (accepted) | N |
  | `cluster-duplicate` | patterns arm only: a second cluster with the same source set in one run | N |
  | `create-refused` | create arm only (manual `patterns` + `allow_create`): a gate refused the one create; the closed `class` and `detail` are the marker fields `create_refusal_class` and `create_detail`, not part of this enum. Written once per refused create, no `refusal_detail` entry (no `diff_*` shape) | N |

  `diff-path-off-target`, `corpus-shrink-refused` and `agents-core-hr-rule-edit-refused` can no longer fire
  for a correct server derivation (the diff touches only the declared target, removes nothing, and cannot mint
  an `hr-` id), so the follow-through probe grades them as server defects (class F), not as proof.

  `diff-underivable-apply` is retained for the residual case (a derived diff that git then rejects) and is
  also a server defect; `edit-derive-failed` and `diff-underivable-apply` are told apart by the Sentry op
  (`draft-edit-error` vs `diff-path-refused`). The marker field set is unchanged: the cause lives in Sentry,
  not here. **Where the cause is readable (no SSH):** each refused draft emits a Sentry MESSAGE event
  (feature `cron-compound-promote`, op `draft-edit-refused`) tagged `reason` and `cause` with `cluster_hash` in
  `extra`; a derivation fault emits op `draft-edit-error` tagged `cause` (`bad-base`, `git-exit`, `non-additive`,
  `error`). `cluster_hash` sits in the event's `extra`, which Sentry does NOT index: search Sentry by the
  `reason` / `cause` / `op` tags, then read `cluster_hash` off the matching event. Better Stack carries the same
  value in two shapes: the pino `draft-edit-refused` warn line keys it `hash`, and the error row mirrored by
  `reportSilentFallback` keys it `cluster_hash`; the marker's `refusal_detail[].cluster_hash` is the join key
  to either. Example, no SSH (one marker row to its cause):
  `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 8d --grep draft-edit-refused`,
  then decode each row and select the one whose `hash` or `cluster_hash` equals the marker's. The `diff-path-refused`
  site is on the same message path with a `reason` tag. The events are MESSAGE events on purpose: on the Error path
  the pino mirror captures the same Error first and Sentry drops the tagged capture (#8629).
- **Do not write `.diff_fenced // "-"` in a jq projection.** jq's `//` yields
  its right-hand side when the left is `null` **or `false`**, so every `false`
  renders identically to an absent field — and `false` is a meaningful value for
  all three booleans. The recipe above uses an explicit `== null` test. (`//` is
  fine for `diff_len`: `0` is truthy in jq.)
- **The diff-SHAPE fields disambiguate the apply arm.** `git apply` emits
  `No valid patches in input (allow with "--allow-empty")` byte-identically for
  an empty string, a whitespace-only string, a markdown-fenced block, and a
  `---`/`+++` header pair with no `@@` hunk (measured, git 2.55.0), so
  `diff-underivable-apply` alone still cannot name the input. Every
  `refusal_detail[]` entry therefore carries `diff_len`, `diff_fenced`,
  `diff_header_pair` and `diff_hunk` — numbers and booleans only, never the
  diff body. `diff_fenced: true` is the high-value one: it means the proposer
  wrapped its diff in a markdown code fence, which is a PROMPT defect rather
  than a proposal-quality one.
- **`refusals` is derived from the step's RETURN VALUE**, so it is correct on
  a replayed run. An earlier revision pushed into a handler-scope array from
  inside the memoized step and emitted `[]` on every real run.
- **The `select(type == "object")` guard is load-bearing**: rows before
  2026-09-19 (PR #8344 — the marker went through the console-backed Inngest
  ctx logger and rendered as multi-line text) and any diagnostic `ctx.logger`
  line matched by the grep decode to a STRING `.message`, and `.SOLEUR_… ==
  true` on a string is a jq error, not a miss.
- **The marker carries NO free-text field, and that is deliberate (#8427).**
  An earlier revision of that change put git's `detail` string into
  `refusal_detail[]` behind a redact-then-classify-then-cap transform. Review
  falsified the control: the classifier only collapsed tokens containing `/`,
  so a proposal creating a file at the repository ROOT — a name the model picks
  freely, and which `git diff-index` emits unquoted, spaces included — passed
  through byte for byte. Measured against git 2.55.0, a diff creating
  `ALERT <arbitrary prose>.md` produced `detail = "A ALERT <arbitrary prose>.md"`
  in the row. At ~198 characters × 20 entries that is ~3,960 model-chosen
  characters per weekly run into this processor.

  Every repair for that is a denylist over a string the model writes, so the
  field was removed instead. What the row carries is decidable by construction:
  a closed `reason` enum chosen by our code, a sha256 `cluster_hash`, and the
  numeric/boolean `diff_*` shape fields.

  **Where the diagnostic went.** The full, unelided string reaches **Sentry**
  via `reportSilentFallback` (`feature: cron-compound-promote`,
  `op: diff-path-refused`, `extra.detail`), redacted by
  `redactGithubSourcedText` and capped by `safeDetail`. Read it with
  `scripts/sentry-issue.sh`, not from this source.

  Two things worth knowing when you go looking. The per-cluster
  `diff-path-refused` ctx-logger line DOES reach this source (measured
  2026-09-20 by recovering the 05:39Z run's `detail` from it) — it renders as
  multi-line `util.inspect` text, one journald row per line, so it is unpleasant
  to query rather than absent, and it no longer carries `detail`. And
  `reportSilentFallback` writes through the app's main pino instance, which also
  lands here — so "it only goes to Sentry" is false for that copy, which is why
  it is redacted rather than merely capped.
- **A dark channel reads as zero.** Before grading an absence, confirm
  `SOLEUR_CLAUDE_COST` rows exist in the same window — same emitter class,
  same path. The #8281 soak probe (`scripts/followthroughs/compound-promote-outcome-8281.sh`)
  does this and requires `trigger == "cron"`, so a manual fire cannot close it.

The manual trigger is agent-invocable on every harness: Claude Code `Skill
tool soleur:trigger-cron`, Grok `/trigger-cron`, Devin `/soleur:trigger-cron`,
Codex `$soleur:trigger-cron`; the event is derived from `EXPECTED_CRON_FUNCTIONS`
in `cron-manifest.ts`, not a second list.

### `SOLEUR_WATCHDOG_DISPATCH` — the watchdog dispatch clock (#8495, ADR-248)

Emitted by `server/watchdog-dispatch-clock.ts` through `emitWatchdogDispatch`
(`server/cron-liveness-marker.ts`, `component: "cron-liveness"`) at pino **WARN**, once at
boot (`outcome` `armed`/`disarmed`) and once per tick (`dispatched`, `skipped_slot_has_run`,
`failed`, `tick_escaped`). Fields: `host_id`, `workflow`, `slot` (ISO slot start), `outcome`,
and on a failure `op` (`mint`/`dedup-read`/`dispatch`), `reason` (`timeout`/`http`/`throw`),
`status`; a skip carries `run_id` + `run_event` of the run that already covered the slot.
Expect about five tick rows an hour per web host (`host_name` is Vector's, outside the marker).
`tick_escaped` must never appear. The
canary container's rows are not shipped (Vector matches the prod container name exactly).

```bash
doppler run -p soleur -c prd_terraform -- \
  bash scripts/betterstack-query.sh --since 2h --grep SOLEUR_WATCHDOG_DISPATCH \
  | jq -R -r 'fromjson? | .raw | fromjson? | objects | .host_name as $h | .message | select(type == "object" and .SOLEUR_WATCHDOG_DISPATCH == true) | [$h, .host_id, .workflow, .slot, .outcome, (.op // ""), (.reason // "")] | @tsv'
```

### `SOLEUR_RUN_REPORT_SWEEP` — the 12:00Z run-report arm changed state

Emitted by `cron-stale-deferred-scope-outs.ts` `sweepRunReports` through
`emitRunReportSweep` (`server/cron-liveness-marker.ts`, `component:
"cron-liveness"`) at pino **WARN** on any fire that CLOSED at least one
run-report or DEFERRED one past
the 25-per-run cap; a quiet fire (nothing closed, nothing deferred) is silent.
Fields: `total`, `closed`, `skipped`, `deferred`, `closedByLabel` (per
`scheduled-*` label), `skippedByReason` (`failed-report`, `human-triaged`,
`reopened-by-human`, `action-required`, kill-switch label, `too-young`,
`not-run-report-shape`, `not-open`, `triage-read-failed`), `dryRun`. A run
with `deferred > 0` has a backlog the next fire drains; a `closed` count on a
label whose reports are FAILED-bodied is the regression the FAILED guard
exists to stop and the follow-through for #8076 grades it from GitHub.

```bash
doppler run -p soleur -c prd_terraform -- \
  bash scripts/betterstack-query.sh --since 7d --grep SOLEUR_RUN_REPORT_SWEEP \
  | jq -R -r 'fromjson? | .raw | fromjson? | objects | .message | select(type == "object" and .SOLEUR_RUN_REPORT_SWEEP == true) | [.closed, .deferred, (.closedByLabel | tojson)] | @tsv'
```

Rows before 2026-09-19 (PR #8344) decode to a STRING `.message`; the
`type == "object"` guard skips them — same cause as the compound-promote
decode above (measured dark on the 2026-09-14/15 fires).

Ranked SQL. Since #8344 (2026-09-19) pino fields nest under `raw.message`, so every marker field
is read as `JSONExtract*(raw, 'message', '<field>')`. The top-level form `JSONExtract*(raw, '<field>')`
returns 0/empty on every row and reads as "no spend" (#8611, measured: $0 top-level vs $159.81
nested over the same 356 cron markers). `remote(...)` alone is the hot table, which covers only
recent hours; for any longer window, union it with the S3 archive as below.

```sql
-- Per-source spend over a window (per-run marker; cron sources only)
SELECT JSONExtractString(raw, 'message', 'source') AS source,
       count() AS runs,
       round(sum(JSONExtractFloat(raw, 'message', 'cost_usd')), 2) AS cost_usd,
       countIf(JSONExtractBool(raw, 'message', 'is_error')) AS failed_runs,
       countIf(JSONExtractString(raw, 'message', 'subtype') = 'error_max_budget_usd') AS cap_hits
FROM (SELECT dt, raw FROM remote($BS_TABLE)
      UNION ALL SELECT dt, raw FROM s3Cluster(primary, $BS_TABLE_S3) WHERE _row_type = 1)
WHERE dt > now() - INTERVAL 30 DAY
  AND raw LIKE '%"SOLEUR_CLAUDE_COST":true%'
  AND JSONExtractString(raw, 'message', 'component') = 'claude-cost'
  AND JSONExtractString(raw, 'message', 'source') LIKE 'cron:%'
GROUP BY source ORDER BY cost_usd DESC FORMAT JSONEachRow

-- Per-model spend attribution (per-run marker; operator-key cron sources only)
SELECT JSONExtractString(raw, 'message', 'model') AS model,
       count() AS turns,
       round(sum(JSONExtractFloat(raw, 'message', 'cost_usd')), 2) AS cost_usd
FROM (SELECT dt, raw FROM remote($BS_TABLE)
      UNION ALL SELECT dt, raw FROM s3Cluster(primary, $BS_TABLE_S3) WHERE _row_type = 1)
WHERE dt > now() - INTERVAL 30 DAY AND raw LIKE '%"SOLEUR_CLAUDE_COST":true%'
  AND JSONExtractString(raw, 'message', 'component') = 'claude-cost'
  AND JSONExtractString(raw, 'message', 'source') LIKE 'cron:%'
GROUP BY model ORDER BY cost_usd DESC FORMAT JSONEachRow

-- Daily authoritative org total (Admin report)
SELECT dt, JSONExtractString(raw, 'message', 'date') AS day,
       JSONExtractFloat(raw, 'message', 'cost_usd') AS org_cost_usd
FROM (SELECT dt, raw FROM remote($BS_TABLE)
      UNION ALL SELECT dt, raw FROM s3Cluster(primary, $BS_TABLE_S3) WHERE _row_type = 1)
WHERE raw LIKE '%"SOLEUR_CLAUDE_COST_DAILY":true%'
ORDER BY dt DESC LIMIT 30 FORMAT JSONEachRow
```

The `"SOLEUR_CLAUDE_COST":true` key match (with `:true`) keeps the `SOLEUR_CLAUDE_COST_DAILY`
org-total rows out of a per-run sum. Rows before #8344 carry `message` as a string and read 0 here.
Since #8611 the per-run marker also carries `is_error`, `subtype` (e.g. `error_max_budget_usd`)
and `num_turns` for cron claude-eval runs. **Is a cron's cap too tight?** A source whose `cap_hits`
is a large share of its `runs` in the per-source query is being cut off before finishing (wasted
partial sessions); compare its `cost_usd / runs` against its `CLAUDE_BUDGET_USD` entry in
`server/inngest/cron-budgets.ts` and recalibrate on #8613. Without the `component` + `cron:` guards
these queries also sum founder BYOK session spend (`agent-runner`, `cc-soleur-go`, `leader-loop`),
which is not the operator key's.

The markers carry `conversationId`/`runId`, token counts, cost, model, and
`source` — no PII, and the daily marker is field-allowlisted so `api_key_id`/
`workspace_id` never reach Better Stack.

Two further blind spots surfaced by the cron-workspace ENOSPC incident
(#4684/#4689): (a) the `_metrics` table stores **empty** `AggregateFunction`
values — the actual metric numbers live as JSON in the `_logs` `raw` column, so
query `_logs`, not `_metrics`, for metric values. (b) The Vector host-metrics
source reports only **HOST** filesystems (the root volume), **not** the
container's `/tmp` tmpfs. That is why the 256 MB-tmpfs clone ENOSPC was invisible
here while the host root showed ~56 GB free — host metrics are structurally blind
to the per-container tmpfs the crons clone into. Disk-pressure on a cron
workspace surfaces via Sentry (`op=cron-workspace-low-disk` WARN, and the
`scheduled-output-missing` `extra.stderrTail`/`extra.exitCode`), not here.

Region scope of the query connection (#5105 session): the minted ClickHouse
connection only reaches the cluster of the data region it was provisioned
around (ours: eu-fsn-3). `remote(t<TEAM>_<table>_logs)` for a source in a
DIFFERENT region (e.g. the eu-nbg-2 onboarding demo source) fails with
`CLUSTER_DOESNT_EXIST` — use the Telemetry API (`GET /api/v1/sources`) for
metadata on out-of-region sources, or mint a second connection. Also note:
metric events shipped through the generic HTTP sink count against the LOGS
ingestion quota (3 GB/mo free tier), so quota math must include host metrics
(see knowledge-base/project/learnings/2026-06-10-betterstack-quota-diagnosis-host-metrics-dominate-generic-http-sink.md).

Nested-tag extraction (#5110 second-pass session): metric rows store tags as a
nested JSON object — `JSONExtractString(raw, 'tags.mountpoint')` (dotted
single-arg path) silently returns empty strings. Use the multi-key form
`JSONExtractString(raw, 'tags', 'mountpoint')` to descend into the `tags`
object. When a tag extraction unexpectedly groups everything under one empty
key, sample one raw row (`SELECT raw ... LIMIT 1`) before trusting the path.

## Querying the zot CONTAINER log channel (`SOLEUR_ZOT_LOG`) — registry, #7440 / ADR-184

> **⚠️ THIS CHANNEL IS LIVE as of 2026-08-12. Zero rows here is now a FAULT, not a
> not-yet — read this box before following the queries below mid-incident.** The
> `soleur-registry` host is cloud-init-only (ADR-096), so the shipper was **merged inert**
> and stayed inert until the host was next re-provisioned. That happened at
> **2026-08-12T20:54:12Z** via a dedicated `registry-host-replace`
> ([run 31639782781](https://github.com/jikig-ai/soleur/actions/runs/31639782781)) — **not**
> the step-6 replace of the zot-pin ordered path this box previously named, which had
> already fired ~45h before the shipper merged and therefore carried nothing. The first
> PASS was read back out of the warehouse at 2026-08-12T21:03:51Z (37 envelope rows against
> a floor of 7), which is what flipped ADR-184 to `accepted`.
>
> **So if the queries below return zero rows, do not reflexively read it as a not-yet.** Start with
> the enrolled probe — `scripts/followthroughs/zot-log-channel-7440.sh` — and read its `reason=`;
> it discriminates cases a bare query cannot:
>
> - **Your own read is broken** — `credentials_unset`, `query_tool_missing`, `query_failed`. In all
>   three your manual query below ALSO returns zero, for a read-side reason. Check these first:
>   they point at your Doppler credential, not at the registry host.
> - **The channel answered and was empty** — `channel_dark` (zero envelope AND zero control rows:
>   the read path is not answering at all), `delivered_but_silent` (**act now** — the host is
>   provisioned and the shipper is not emitting), `shipper_state_unreadable` / `shipper_post_failing`
>   (the unit runs; its state file or its POSTs are failing), `not_delivered` (**post-delivery this
>   means a REGRESSION**, not a not-yet — see the boot-id bullet below).
> - `credential_shape_in_channel` is the sole `exit 1`, but it is computed from shipped rows, so it
>   **cannot** occur on a zero-row window. It is not a candidate for the case this box is about.
>
> **Zeros that are still legitimate**, and the probe will not save you from either: any window whose
> start predates **2026-08-12T20:54:12Z** (the channel did not exist yet), and any `--no-archive`
> query reaching outside the ~40-minute hot window. Check your `--since` before concluding anything.

**What changed.** Before #7440 the only registry telemetry was the 5-minute
`SOLEUR_ZOT_DISK` heartbeat, which samples **one** `docker logs` line per interval into
its `zot_last_err` field. Every count derived from that channel was therefore a **lower
bound**, not a measurement. Measured over 6h on 2026-08-11: 72 rows mentioned the host,
all 72 were heartbeats, and zero genuine zot log lines had ever reached the warehouse.

### The discriminator: a positive, host-isolated envelope

Every line the shipper POSTs is prefixed:

```text
SOLEUR_ZOT_LOG shipper=zot-log-shipper host=soleur-registry <sanitized zot line>
```

**Match that prefix at offset 0. Do not grep `zotregistry.dev`.** That string returns
53 rows over a 6h window *today, with no shipper in existence* — every one of them the
heartbeat echoing its own `zot_last_err`. It is the canonical false green for this
channel. And `host_name` does not exist on these rows: that field is Vector-populated
and this host runs no Vector, so the in-message `host=` token is the only isolation
available on a source every host ships to.

### Grep encoding-safe, THEN decode, THEN field-isolate

ClickHouse stores `raw` **double-encoded**: real zot JSON `"caller":"zotregistry.dev/…"`
is stored as `\"caller\":\"zotregistry.dev`. A grep containing a quote or a colon-joined
field name becomes a `LIKE` that matches **nothing, ever**. Use the quote-free,
colon-free token:

```bash
# Genuine zot rows in the last 30 min (hot window; --no-archive is correct at this span).
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
  --since 30m --no-archive --limit 400 --grep SOLEUR_ZOT_LOG \
  | jq -R -r 'fromjson? | .raw // empty' \
  | jq -R -r 'fromjson? | .message // empty' \
  | grep -F 'SOLEUR_ZOT_LOG shipper=zot-log-shipper host=soleur-registry '
```

`zotregistry.dev/zot/v2/pkg/api` is the zot-only substring to confirm the content really
came from zot — it carries no quote and no colon, so it survives the double encoding.

### The four evidence classes, and why the gc RATIO is the point

These four are **cap-exempt** in the shipper, so they survive the rate cap during exactly
the flood (crash-loop / pull storm) that accompanies disk growth:

| String | What it answers |
|---|---|
| `executing gc` | the **denominator** — gc started |
| `gc successfully completed` | gc finished |
| `garbage collected blobs` | gc actually reclaimed |
| `PatchBlobUpload` | orphaned `.uploads/` evidence (i/o timeouts). The live error line's message is `unexpected error, removing .uploads/ files` and the handler is named only in `func:`, so the shipper classifies it on the parsed `func` field (suffix `(*RouteHandler).PatchBlobUpload`, admitted through the upload sub-quota, 8 per tick). Hosts replaced before that change (#9373) still rate-cap it (inferred from the 2026-09-28 event: no SOLEUR_ZOT_LOG error row existed for it, so the earlier message-prefix arm did not admit the line). Grade upload failures on the paired `HTTP API` row (5xx on `/blobs/uploads/`), which is exempt. |

`gc` runs hourly (`"gc": true`, `gcDelay`/`gcInterval` 1h). **A stalled gc emits a start
with no completion**, so the start/complete *ratio* is the discriminator — which is why
the channel admits starts at all. If only completions were shipped, "gc never ran", "gc
ran fine" and "the shipper filtered it" would be indistinguishable: the lower-bound
defect reproduced one layer up.

### Is it delivered? (check this before reading any zero as a fault)

```bash
# 1. The one-shot boot marker, fired once from runcmd at provision time.
… --grep SOLEUR_ZOT_LOG_BOOT     # boot_id=, shipper_cron=<present|absent>

# 2. The reporter's INDEPENDENT path — it survives a totally dead shipper egress.
… --grep SOLEUR_ZOT_DISK | … | grep -oE 'log_shipper_post_fail=[^ ]+|log_shipper_last_ok_age_s=-?[0-9]+|log_shipper_dropped_cum=[^ ]+|log_shipper_drop_seq=[^ ]+|boot_id=[0-9a-f-]+'

`log_shipper_post_fail=` takes `unknown` when the shipper's state file is unreadable — that is
**not** zero. The previous `[0-9]+` form could not match it, so a never-run shipper read as "no
POST failures", which is the inverted root cause. `log_shipper_last_ok_age_s=-1` means no row has
ever shipped. Drop reasons on `SOLEUR_ZOT_LOG_DROPPED` rows are `rate_cap`, `exempt_cap`,
`redact_failed`, `sanitized_empty` and `cursor_invalidated`; the last carries `n=unknown` because
the lost span between a rotated-past cursor and the bounded restart is genuinely unbounded.
```

- **No boot marker AND `boot_id` still `bc135d5b-…`** → **since 2026-08-12 this is a FAULT, not a
  wait.** It previously read "not delivered. Expected; wait", which was correct until delivery.
  `bc135d5b-…` is the PRE-shipper boot; the host delivered on 2026-08-12T20:54:12Z is
  `93c52405-5fd2-462d-8051-fa68b8ab327f`. Seeing the old boot now means the host regressed to a
  pre-shipper image — investigate rather than wait. Prefer the `log_shipper_post_fail=` presence
  test in the next bullet as the positive/negative proof; it does not depend on remembering which
  boot is current.
- **`log_shipper_post_fail=` present on a `SOLEUR_ZOT_DISK` row but zero envelope rows** →
  *delivered and dead*. **This is the state that means act, not wait.** The cron tick is
  failing, its journald match is wrong, or `jq` is missing on the host.

  **`boot_id` drift is NOT evidence of delivery on this host** and must not be used as one.
  The private-NIC guard calls `reboot` as a convergence primitive and cloud-init's `runcmd` is
  per-instance, so a plain reboot of the current, un-replaced host drifts `boot_id` while
  delivering nothing — reading that as "delivered" starts the 90-day escalation clock against
  a host that was never replaced. The `log_shipper_post_fail=` key exists only in the reporter
  this change ships, so its presence is positive proof and its absence is positive proof of the
  opposite. There is no systemd unit, no `failed` state and no start-limit to reset: the shipper
  is an `/etc/cron.d` one-shot.
- **`log_shipper_post_fail` climbing** → the unit runs but its POSTs fail; an egress or
  token fault, not a dead unit. That counter deliberately rides the 5-min reporter rather
  than the shipper's own channel, because a counter surfaced on the channel it monitors is
  unobservable exactly when it is non-zero.
- **`SOLEUR_ZOT_LOG_DROPPED n=… reason=rate_cap`** → volume exceeded the 5,000/day cap.
  `n` is scoped to the interval that row closes; `boot_id` + `seq` are what let you detect
  a counter discontinuity across a replace or a crash replay.

### Expected volume

`zot-liveness-heartbeat.timer` fires every **60s** and zot logs every request at info, so
~**1,440 rows/day** arrive by construction before any real pull traffic. A window
returning far fewer is a measurable shortfall, not a judgement call — the probe reports it
as `reason=below_expected_floor`.

## A zot heartbeat paged (`soleur-web-zot-consumer-*`, `soleur-registry-prd`), #7262 / #7270

Two heartbeat families watch the image-pull path. Neither needs SSH to diagnose.

| Heartbeat | Fed by | Period / grace | A missing beat means |
|---|---|---|---|
| `soleur-web-zot-consumer-web-1`, `-web-2` | `web-zot-consumer-probe.sh` on each web host, every 60 s | 180 / 60 | That web host could not get a servable tag list from zot for ANY probed repository (the web image or `jikig-ai/soleur-inngest-bootstrap`; web-2 still probes the web image only until its next replace), or (web-1 only) could not HEAD the bootstrap image's pinned manifest, the `ZIREF` digest (#10004), for about 4 min |
| `soleur-registry-prd` | `zot-liveness-heartbeat.sh` on the registry host, every 60 s | 60 / 30 | zot did not answer on the host's private IP, or the beat itself did not arrive, for 90 s |

**Step 1: was it a planned registry replace?** Every `soleur-registry-prd` incident since the
2026-08-10 LUKS recut has been one (5 of 5 through 2026-09-28). Check this before anything else:

```bash
gh run list -R jikig-ai/soleur -w registry-host-replace-dispatch.yml -L 5
gh run list -R jikig-ai/soleur -w apply-web-platform-infra.yml -L 5
```

A replace run finishing within a few minutes of the incident, plus a new `boot_id` in the query
below, explains it. Those incidents last seconds, and web-1 logs about 4 SUPPRESS rows (one per probed repo per tick), web-2 about 2 until its next replace.
Nothing needs doing.

**Step 2: what the web hosts saw.** Consumer-probe verdicts by hour and host, last 7 days. The
probe logs `SUPPRESS ping: 000 … UNREACHABLE` when the private network to zot is down. Before #7262
the same event read `unexpected code 000000`, and a web host keeps the old probe until it is
replaced (web-1 gets the fix at the merge's apply; web-2 only at its next replace). The query counts
both spellings as `unreachable`.

```bash
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh "$(cat <<'SQL'
SELECT toStartOfHour(dt) AS hour, JSONExtractString(raw, 'host') AS web_host,
  countIf(m LIKE '%SUPPRESS ping: 000 %' OR m LIKE '%unexpected code 000000 %') AS unreachable,
  countIf(m LIKE '%SUPPRESS%' AND m NOT LIKE '%SUPPRESS ping: 000 %' AND m NOT LIKE '%unexpected code 000000 %') AS other_suppress,
  countIf(m LIKE '%HARD FAILURE%') AS auth_broken
FROM (SELECT dt, raw, JSONExtractString(raw, 'message') AS m FROM remote($BS_TABLE)
        WHERE dt >= now() - INTERVAL 7 DAY AND JSONExtractString(raw, 'SYSLOG_IDENTIFIER') = 'web-zot-consumer-probe'
      UNION ALL
      SELECT dt, raw, JSONExtractString(raw, 'message') AS m FROM s3Cluster(primary, $BS_TABLE_S3)
        WHERE _row_type = 1 AND dt >= now() - INTERVAL 7 DAY AND JSONExtractString(raw, 'SYSLOG_IDENTIFIER') = 'web-zot-consumer-probe')
GROUP BY hour, web_host
HAVING unreachable + other_suppress + auth_broken > 0
ORDER BY hour FORMAT TSVWithNames
SQL
)"
```

On a host running the new script (web-1 now, web-2 after its next replace) every fault line ends with
`repo=<path>`, so read WHICH repository faulted from it: query the fault rows (`--grep 'SUPPRESS ping'` and
`--grep 'HARD FAILURE'`) and read the trailing `repo=`. Do NOT grep `repo=<path>` alone: a healthy marker row
contains that substring too. The aggregate above does not split by repo. A healthy
run is silent, so the positive per-repo proof is the marker row, at most once per 30 min per host:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h \
  --grep SOLEUR_ZOT_PROBE_VERDICT --limit 20
```

`repo=<path> code=200 verdict=servable` for both repositories is a healthy host on every host except web-1,
where the bootstrap row must ALSO read `pin_verdict=pinned` (`verdict=` records only the tags/list result, so a
`pin-missing` row still reads `code=200 verdict=servable`). The beat goes absent when ANY repository does not
serve, so a bootstrap-repo fault pages as "web zot consumer down" for the host.

Each marker row ends `pin_verdict=<none|skipped|pinned|pin-missing|auth-broke|unreachable|wedged|unexpected>`.
On web-1 the bootstrap repository should read `pinned`: a HEAD of the digest hosts pull answered 200. `none`
means the element carries no pin (the web image, which has no committed digest, #10044, and every host other
than web-1, whose list is bare); `skipped` means its tag list was not 200, so the pin was not HEADed.
A fault line `SUPPRESS ping: 404 — pinned manifest <repo>@sha256:<digest> is MISSING` ends `ref=<ref> repo=<path>`:
`tags/list` still answers 200 but the pinned digest is gone from zot (evicted by the 5-tag retention, never
mirrored, or garbage-collected), so a fresh host's pull of that pin would fail. Compare `ref=` with the `ZIREF`
line on main (`/usr/bin/grep -a -n 'ZIREF=' apps/web-platform/infra/cloud-init-inngest.yml`): a different
digest means web-1 holds a stale pin (a pin bump whose delivery to web-1 failed), the same digest means the
pin is genuinely gone from zot (eviction, never mirrored, or garbage collection). Any other pin code (403,
5xx, 000) is named in the line and suppresses the ping the same way.

```bash
# the pin fault lines (one per run while it persists), then the push apply that delivers a bump to web-1
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h --grep 'pinned manifest' --limit 10
gh run list -R jikig-ai/soleur -w apply-web-platform-infra.yml -L 5
gh run view <run-id> -R jikig-ai/soleur --log | grep zot_consumer_probe_install
```

A failed provisioner leaves `terraform_data.zot_consumer_probe_install` tainted, so the next apply retries the
delivery: push a fix commit under `apps/web-platform/infra/**` or dispatch the owning workflow
(`gh workflow run apply-web-platform-infra.yml --ref main -f reason='re-deliver the web-1 probe pin'`). Never
`gh run rerun --failed` here: it re-runs the original merge ref, so after a later pin bump it would deliver the
older pin again. The delivery is also not repeated when web-1 itself is rebuilt: cloud-init writes the bare list, so
after a web-1 rebuild the bootstrap row reads `pin_verdict=none` until that resource is delivered again.

`auth_broken` above 0 is a credential fault (the probe exits 3), not an outage. For a web-2 page,
also check `soleur-web-nic-guard-web-2`. When both page together, the whole host was dark, not zot.

**A `soleur-web-nic-guard-<host>` beat that stops is not always a NIC fault.** The web NIC guard also withholds
its beat when it cannot report at all (#9632): `BETTERSTACK_LOGS_TOKEN` or `BETTERSTACK_INGEST_URL` unset, the
ingest URL differing from the pinned literal, or a token outside the token alphabet. Read the guard's own rows,
which share one `SYSLOG_IDENTIFIER`, and tell the two causes apart by the line itself:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30m \
  --grep 'web-nic-guard' --limit 20
```

`unpinned_url`, `bad_token` or `WARN: BETTERSTACK_LOGS_TOKEN/BETTERSTACK_INGEST_URL unset` means the guard refused to
ship (fix the Doppler value or the pin); `SOLEUR_CREDENTIAL_REFUSED script=web-private-nic-guard reason=…
var=WEB_NIC_GUARD_URL` (or a `heartbeat URL refused|unset` WARN) means the beat URL itself was refused or unset,
hourly-limited, so search at least 70 minutes (ADR-280, PR C follow-ups); a `SOLEUR_PRIVATE_NIC ... nic_ok=false` row means the private NIC is
really absent. A malformed token can blind Vector too (it reads the same secret), in which case the absence of
rows is the only off-box signal. The monitor alerts only once the arm step has un-paused it.

**Step 3: why the registry withheld beats.** Since #7270, every 5-minute `SOLEUR_ZOT_DISK` row
carries the liveness feeder's per-boot counters. Read the rows around the incident. The window
below is the last 2 hours; widen it as needed.

```bash
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh "$(cat <<'SQL'
SELECT dt,
  extract(h, 'boot_id=([0-9a-f-]+)') AS boot,
  extract(h, 'liveness_miss_cum=(-?[0-9]+)') AS miss,
  extract(h, 'liveness_ping_fail_cum=(-?[0-9]+)') AS ping_fail,
  extract(h, 'liveness_ok_cum=(-?[0-9]+)') AS ok,
  extract(h, 'liveness_late_ok_cum=(-?[0-9]+)') AS late_ok,
  extract(h, 'liveness_last_miss_code=(-?[0-9a-z]+)') AS last_code,
  extract(h, 'zot_restarts=([0-9]*)') AS zot_restarts
FROM (SELECT dt, splitByString(' zot_last_err=', m)[1] AS h FROM (
        SELECT dt, JSONExtractString(raw, 'message') AS m, JSONExtractString(raw, 'SYSLOG_IDENTIFIER') AS sid FROM remote($BS_TABLE)
          WHERE dt >= now() - INTERVAL 2 HOUR
        UNION ALL
        SELECT dt, JSONExtractString(raw, 'message') AS m, JSONExtractString(raw, 'SYSLOG_IDENTIFIER') AS sid FROM s3Cluster(primary, $BS_TABLE_S3)
          WHERE _row_type = 1 AND dt >= now() - INTERVAL 2 HOUR)
      WHERE startsWith(m, 'SOLEUR_ZOT_DISK ') AND sid = '')
ORDER BY dt FORMAT TSVWithNames
SQL
)"
```

The counters are cumulative per boot and reset on reboot. Compare consecutive rows with the same
`boot`. The feeder runs once a minute, so over a step of N minutes `ok + miss + ping_fail` should
rise by about N (a 5-minute step reads +4 to +6, depending on where the ticks fall), and `late_ok`
should stay flat.

| Between two rows of one boot | Meaning |
|---|---|
| `miss` rose, `last_code` = `000` | zot gave no HTTP answer on the private IP: container down, or the private NIC is absent |
| `miss` rose, `last_code` = `5xx` | zot answered but is wedged |
| `miss` rose, any other `last_code` (for example `404`) | zot answered with something that is not liveness; read the zot container log for that window |
| `ping_fail` rose, `miss` flat | zot was fine and the beat's own curl failed (Better Stack refused it, or egress failed). A false positive for zot |
| `ok + miss + ping_fail` rose by clearly less than the minutes elapsed | the feeder did not run on every tick (timer stalled or stopped). All three flat = stopped |
| `late_ok` rose, `miss` and `ping_fail` flat | a beat left more than 75 s after the previous good one, with nothing failing in between: the timer fired late, or the probe or ping was slow |
| everything nominal through the incident | the beat left on time. The gap was on the Better Stack side |
| a new `boot` | the host was replaced or rebooted. Go back to step 1 |

A recovery beat after a miss or a failed ping is never counted in `late_ok`. The feeder clears its
last-good-beat time on any failure, so `late_ok` points only at the timer, not at the outage.

A value of `-1` means the state file was absent or failed its shape check; it is never a count. The
first row of every boot reads `-1`, because the disk heartbeat runs before the liveness timer's first
tick. `-1` on every later row of a boot means the feeder is not writing its state. Empty
`liveness_*` columns mean the row came from a registry boot older than #7270.

**Decided, not open (#7262, #7270):** there is no rate alarm on SUPPRESS rows, and
`soleur-registry-prd` keeps 60/30. Every SUPPRESS row from 2026-08-13 to 2026-09-28 was a planned
replace, and every one of the 129 `soleur-registry-prd` incidents was a true positive. The issues
carry the numbers.

## Verifying disk-fullness / write-health on a deny-all host WITHOUT SSH (registry, #6122 session)

> **⚠️ Correction (#6240/#6244, 2026-07-08): triangulation does NOT prove a disk is
> *not* full.** Source 1 (Hetzner Volume API) reports the **block-device** size — NOT
> the guest **filesystem** size; these diverge if `resize2fs` failed. Source 3 ("the
> last push succeeded") does **not** prove `<85%` — zot dedups blobs and a partial
> write can still fit, so a push can succeed on a nearly-full fs. In the follow-up
> incident the disk **was** full: the volume was grown to 30 GB but `resize2fs` had
> silently failed (`|| true`), leaving the ext4 fs at ~10 GB. **For a "disk full?"
> question you MUST see the guest `df%`** — ship it as telemetry
> (`betterstack-query.sh --grep SOLEUR_ZOT_DISK` → `pcent`, `fs_size_gb`,
> `block_size_gb`), never infer fullness from the provider API. The triangulation
> below is still valid for *host-down vs cron-not-installed vs full*, but corroborate
> genuine fullness with the shipped `df%` marker. Full write-up:
> [../../../project/learnings/best-practices/2026-07-08-disk-full-reads-as-not-full-when-you-check-block-device-not-filesystem.md](../../../project/learnings/best-practices/2026-07-08-disk-full-reads-as-not-full-when-you-check-block-device-not-filesystem.md).

A disk-gated **missed-heartbeat** (e.g. `soleur-registry-disk-prd`, which pings only
while `/var/lib/zot < 85%`) is **ambiguous** on a deny-all-public host with no SSH: it
means *either* the cron isn't installed yet (benign false positive — common right after a
host `-replace`) *or* the disk genuinely crossed 85%. You cannot `df` the box. Triangulate
from three SSH-free sources instead of eyeballing a dashboard (`hr-no-dashboard-eyeball-pull-data-yourself`):

1. **Hetzner Volume API** — `GET /v1/volumes?name=soleur-registry-store` → block-device size
   (30 GB) + attach status (the "percent full" denominator).
2. **Hetzner server disk metrics** — `GET /v1/servers/{id}/metrics?type=disk` → write activity;
   near-idle = not actively filling.
3. **The last CI release run's zot-mirror step logs** — many `pushed blob: sha256:...` with
   NO `500 no space left on device` = the disk **accepted writes** = not full. The
   success/failure of the **last real write attempt** is the most decisive SSH-free signal.

A never-pinged disk-gated heartbeat (`last_event_at` absent → cron not installed) is **NOT**
proof of disk-full — corroborate with an independent write-success signal (source 3) before
concluding either way. Read liveness from `attributes.status ∈ {paused,pending,up,down}`
(only `up` proves a ping arrived); the heartbeat API has **no `last_event_at` field**. Full
write-up: [2026-07-08-verify-disk-fullness-write-health-on-deny-all-host-without-ssh.md](../../../project/learnings/2026-07-08-verify-disk-fullness-write-health-on-deny-all-host-without-ssh.md).

## Verifying disk-fullness / write-health on a deny-all host WITHOUT SSH

A **disk-gated missed-heartbeat** (e.g. `soleur-registry-disk-prd` — pings only
while `/var/lib/zot < 85%`) is **ambiguous**: cron-not-installed false positive
vs genuine disk-full. On a deny-all-public host with no SSH you cannot `df`.
Do NOT conclude from the heartbeat alone — triangulate three SSH-free sources:

1. **Hetzner Volume API** — `GET /v1/volumes?name=<store>` → block-device size +
   attach status (the "percent full" denominator; rules out a detached volume).
2. **Hetzner server disk metrics** — `GET /v1/servers/{id}/metrics?type=disk` →
   write activity; near-idle = not actively filling.
3. **The last CI release run's zot-mirror step logs** — many `pushed blob:
   sha256:...` with **no** `500 no space left on device` = the disk **accepted
   writes** = not full. The last real write attempt's outcome is the most
   decisive SSH-free signal.

A never-pinged heartbeat (`last_event_at` absent → cron simply not installed) is
**NOT proof of disk-full** — corroborate with the independent write-success
signal (3) before concluding either way. Serves
`hr-no-dashboard-eyeball-pull-data-yourself`.

**Heartbeat liveness = `attributes.status`, not a ping timestamp.** The Better
Stack heartbeat API exposes `attributes.status ∈ {paused,pending,up,down}` and
has **no `last_event_at` field**; only `status == "up"` proves a ping arrived.
Full write-up:
[2026-07-08-verify-disk-fullness-write-health-on-deny-all-host-without-ssh.md](../../../project/learnings/2026-07-08-verify-disk-fullness-write-health-on-deny-all-host-without-ssh.md).

## Querying host CPU / memory / load (`host_metrics`) — right-sizing a host WITHOUT SSH

Vector's `host_metrics` source (`vector.toml [sources.host_metrics]`, collectors
cpu/memory/disk/filesystem/load, 300s scrape) ships each datapoint to this same
Better Stack Logs table. This is how you read a host's real CPU/RAM utilisation
over weeks with no SSH — e.g. to right-size `var.web_hosts` (#6459 web-2 → `cx23`
was decided on 30 days of web-1 memory/load pulled this way).

**GOTCHA that wastes a session (it wasted one — 2026-07-25): metric events ship
in NATIVE Vector shape, NOT the `tag_metrics`-flattened log shape.** So:

- The host is under **`tags.host`** (e.g. `soleur-web-platform`), NOT the top-level
  `host` field that log rows use.
- The metric name is at **top-level `name`** (`memory_available_bytes`,
  `memory_total_bytes`, `load1/load5/load15`, …), NOT `metric.name`.
- The value is **`gauge.value`**, NOT `metric.value`.
- **`source_kind` is unset** on these rows — a filter `source_kind='host_metrics'`
  returns ZERO and looks like "metrics don't ship." They do; you filtered wrong.
  (The repo's `tag_metrics` remap that would add those fields is not reflected in
  shipped data — tracked in #6944 separately; query by `tags.host` + `name` and it just works.
  Measured 2026-10-06 (#9372): with the pinned Vector 0.43.1 the remap is a silent no-op on metric events, so the
  stored row is the bare metric. The web-2 emptiness gate `scripts/web2-rebirth-emptiness.sh` reads exactly this native
  shape — `tags.host`, `namespace`, `tags.mountpoint`, `name`, `gauge.value` — and its suite resolves those paths against
  a real-shape row.) *(2026-10-12 (#9372): `scripts/web2-rebirth-emptiness.sh` is deleted with the rebirth workflow; the native stored-row shape described above is unchanged.)*

Memory utilisation distribution for one host over 30 days (min available =
worst-case peak usage; subtract from total for GB used):

```sql
SELECT count() AS samples,
  round(anyIf(v, n='memory_total_bytes')/1073741824,2)                          AS total_gb,
  round(minIf(v, n='memory_available_bytes')/1073741824,2)                      AS min_avail_gb,
  round(quantile(0.50)(if(n='memory_available_bytes',v,NULL))/1073741824,2)     AS p50_avail_gb,
  round(avgIf(v, n='memory_available_bytes')/1073741824,2)                      AS avg_avail_gb
FROM (
  SELECT JSONExtractString(raw,'name') AS n, JSONExtractFloat(raw,'gauge','value') AS v
  FROM ( SELECT raw FROM remote($BS_TABLE)
           WHERE dt > now() - INTERVAL 30 DAY
             AND JSONExtractString(raw,'tags','host')='soleur-web-platform'
             AND JSONExtractString(raw,'name') IN ('memory_available_bytes','memory_total_bytes')
         UNION ALL
         SELECT raw FROM s3Cluster(primary, $BS_TABLE_S3)
           WHERE _row_type=1 AND dt > now() - INTERVAL 30 DAY
             AND JSONExtractString(raw,'tags','host')='soleur-web-platform'
             AND JSONExtractString(raw,'name') IN ('memory_available_bytes','memory_total_bytes') )
) FORMAT JSONEachRow
```

Swap `load%` for the `name` filter (and `maxIf(v,n='load15')`) to read sustained
CPU pressure. After web-2 is born, re-run with `tags.host='soleur-web-2'` to
confirm it emits metrics and to drive the resize-or-keep-`cx23` decision
(ADR-143 D1). Serves `hr-no-dashboard-eyeball-pull-data-yourself`.

## `op:"untrusted-classify"` (WebFetch injection scan, ADR-287 / #4671)

One WARN line per WebFetch result in sessions with web egress and the `untrusted-content-classify` flag on. The pino payload sits under
`.message` in the stored row (see the extraction note above), with fields `op`, `source`, `score`, `flagged`, `reasonCodes`,
`contentLength`, `truncated`, `unscored`, `unscoredReason`, `scorerMs`, `mode`, `rewriteEmitted`, `workspaceIdHash`, `sessionIdHash`. Never
content, URLs or addresses. `rewriteEmitted` means the hook returned a rewrite, not that the model saw it. `sessionIdHash` is `hashUserId` of
the conversation id (the app's `conversationId`, passed verbatim, no trimming or re-casing), the same keyed hash as `workspaceIdHash`. With the
pepper unset it is the literal `pepper_unset` for every session, so per-session lookup is then impossible (a filter on that literal matches every
session, and a miss is not "no such session"). A pepper rotation changes the hash of every id, so lines emitted before the rotation need the
previous pepper.
To find one session, follow `recover-userid-from-pino-stdout.md` Flow 1 steps 2 and 3 with the conversation id in place of `$UUID`,
including its `prd`-config check (the helper needs the `prd` config for the pepper, in addition to the `prd_terraform` read credentials); its
`jq` filter already matches `.sessionIdHash`. Never put the pepper on a command line. Lines emitted by builds from before this change was
deployed carry the raw `sessionId` key until retention expires.

Soak/liveness read: `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 7d --grep untrusted-classify`
(counts only). Zero lines for 24 h while web-egress sessions exist is an alert, not a quiet window; with the flag off (the default) zero
lines is the expected state. The alerts themselves are tracked on #10195.

## `op:"untrusted-gh-frame"` (gh Bash framing note, ADR-287 addenda 2026-11-08 and 2026-12-28 / #11076, #10194)

One WARN line per `gh` command the framing hook sees through the Bash tool, in sessions with web egress and the `untrusted-content-classify`
flag on. The pino payload sits under `.message` in the stored row, with fields `op`, `source` (always `github`), `outcome`
(`annotated`, `skipped`, `shape` or `error`), `verb` (a closed enum, absent when none was parsed), `stdoutLength`, `stderrLength` (each null
when not measured: always on `skipped`, `shape`, `error` and any line with `failed: true`; `stderrLength` also for a bare-string or block-array response, where
`stdoutLength` is the combined output), `persisted`, `fallback`, `subagent` (the call came from a subagent), `failed` (the command failed), `workspaceIdHash`,
`sessionIdHash`. Never the command, the output, the error text or any path. `annotated` means the
hook returned a note, not that the model saw it; `skipped` is a `gh` command with no read verb; `fallback: true` means the bounded scan decided.
`fallback: true` can also mark a multi-line command that merely mentions `gh` in prose, or any command over 64 KiB; exclude those lines from
the `annotated` denominator. A `shape` line is also logged when the Bash `command` is not a string. A `shape` or `error` line comes with a debounced Sentry event (ops `gh-frame-shape`, `gh-frame-error`) and means the hook did nothing for that call.

Read: `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 7d --grep untrusted-gh-frame` (counts only). With the flag
off (the default) zero lines is the expected state. Zero lines while flag-on sessions run `gh` is NOT an all-clear: in web-egress sessions the
sandbox is denied its gh credentials (see the 2026-11-08 addendum, item 3), so `gh` calls there normally fail at sign-in and log `annotated` with
`failed: true`. For a rate of annotated reads, count `annotated` lines where neither `failed` nor `fallback` is true: expect near zero, and a low
count cannot tell "working" from "inert". Lines from builds before 2026-12-28 have no `failed` or `subagent` field. The alerts are not provisioned; they are
tracked with #10195.

## `op:"flag-unresolved"` (a read of `untrusted-content-classify` failed, ADR-287)

A debounced Sentry event with its ERROR log line, when the whole read took over 2 seconds or threw; that read then counts as off. No such line is
not an all-clear: a Flagsmith error answered within 2 seconds logs op `flagsmith.getIdentityFlags` (feature `feature-flags`) and uses the env mirror, and a failed role
query logs op `role-read` and uses the prd segment. `cause` is an error class name: `UntrustedFlagTimeoutError` is a slow read, which includes an unreachable Flagsmith (look for op
`flagsmith.getIdentityFlags` just after it); anything else is a fault. Read:
`doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 7d --grep untrusted-content`, then keep the rows whose `op` is
exactly `flag-unresolved`: a grep for that word alone also returns `unix-deny-flag-unresolved`, which is a different flag.

## `op:"untrusted-read-frame"` (chat attachment note, ADR-287 addendum 2026-12-27 / #11076)

One WARN line per annotated read of a file in the workspace's `attachments/` folder, and one per `Read` call on which the hook itself failed, under
the same flag and web-egress condition as the `gh` note above. Fields, under `.message` in the stored row: `op`, `source` (always `attachment`),
`outcome` (`annotated` or `error`), `subagent`, `workspaceIdHash`, `sessionIdHash`; never a path or content. `annotated` means the hook returned a
note, not that the model saw it. An `error` line can come from any `Read`, because the hook can fail before it knows the path; it comes with a
Sentry event and an ERROR log line, debounced together, so repeated failures give several WARN lines but one pair (both op
`read-frame-error`, with the error class name and `workspaceIdHash`; find the ERROR line with `--grep read-frame-error`).

Read: the query above with `--grep untrusted-read-frame`; it returns the newest 100 rows unless `--limit` is given. With the flag off (the default)
zero lines is the expected state. With the flag on, zero lines is NOT an all-clear: it cannot tell "no attachment was read" from "the note is not
being added". The alerts are not provisioned; they are tracked with #10195.

## Egress audit rollup markers (#9545, ADR-288)

The egress gateway's decision log is also rolled up in Vector into per-workspace 15-minute buckets and posted to the app (dark until the
`egress-audit-collection` flag is on for the workspace's organisation). One marker reaches Better Stack, through the PII-scrub chain:

- `SOLEUR_EGRESS_AUDIT_THROTTLED workspace_id=<uuid> discarded_total=<n>`: the workspace exceeded
  1,000 gateway events in 15 minutes and Vector discarded the excess from the rollup (the raw gateway log is unaffected). `<n>` is Vector's
  lifetime counter since its last restart. Query it with
  `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep SOLEUR_EGRESS_AUDIT_THROTTLED`.
  Above the cap the rollup's host set is incomplete by design. The marker comes from Vector's per-key counter `events_discarded_total`
  (the component-wide `component_discarded_events_total` has no workspace key). A second, keyless cap of 10,000 events per 15 minutes bounds the
  whole pipeline; discards at that cap raise `SOLEUR_EGRESS_AUDIT_THROTTLED_GLOBAL discarded_total=<n>` (same identifier, no workspace id). For a solo workspace the `workspace_id` equals the owner's user id (migration 053), so
  treat the marker as personal data under the same access rules as the raw gateway log.

Table freshness and retention are checked without SSH by `bash scripts/egress-audit-retention-check.sh` (needs the Supabase prd service-role read).
With `EGRESS_AUDIT_EXPECT_COLLECTION=1` it also needs `EGRESS_AUDIT_CANARY_WORKSPACES` (comma-separated ids of the enabled canary workspaces) and
the Better Stack query credential. It is not scheduled anywhere yet: until it is, it is a manual probe, and scheduling it is a precondition of
enabling collection (ADR-288).

## Querying `SOLEUR_HOST_KERNEL` (periodic host kernel marker, #12007, ADR-322 addendum 2026-11-08)

Each running prod host reports its kernel every 6 hours and once per boot as one plain-text line. The marker feeds the
`soleur:cve-exposure` host-state helper (`observed` / `stale` / `unknown`) and the per-host dead-man heartbeats
`soleur-host-kernel-<role>-prd` (`<role>` is `web-1`, `web-2`, `inngest` or `registry`). It rides the log path each host already
has: journald through Vector for the web hosts and the inngest host, all into the shared Logs source. The registry's direct post
is future state: its emitter ships in a separate owner-approved follow-up PR (#12386, because that merge replaces the registry
host), so until then the registry has no rows and reads `unknown`. Rollout is operator-held (#12386): until a host has been delivered it emits nothing and reads as `unknown`, which is the
expected state and not a fault. How the marker reaches each host class (carrier, precondition, expected drift) is one table, the
delivery matrix in the host-kernel section of `workspaces-luks-cutover-6604.md`; it is not restated here.

**Interim state.** Until the arming change (#12386) no feeder verdict line and no page can exist for these hosts: the four
targets are not in the feeder loop and the four heartbeats are paused. Interim: the only read is the credentialed query below or
the credentialed helper (`host-state.sh`).

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 12h --grep SOLEUR_HOST_KERNEL --limit 20
```

The reader needs the injected query credential and has no unauthenticated substitute (see the "no creds" section above).
`--grep` is an unanchored literal `LIKE`, so one grep per term; issue and PR text that quotes the marker name also matches, which
is why the identity rules below decide whether a row counts. A 12 hour window holds about two rows per host in steady state; widen
to `--since 48h` to see the freshness boundary and `--since 7d` for the helper's own window.

### Decoding a line

`raw` is double-encoded JSON, so decode before reading fields (`jq -r '.raw | fromjson'`).

```text
journald host (web or inngest), decoded object:
  host_name           = <Vector-stamped host name>
  SYSLOG_IDENTIFIER   = host-kernel-marker
  _SYSTEMD_UNIT       = host-kernel-marker.service
  message             = SOLEUR_HOST_KERNEL v=1 role=<web|inngest> kernel=<uname -r> uptime_s=<n|unknown> reboot_required=<0|1|unknown> sec_updates=<n|unknown>

registry row (future state once the follow-up PR delivers it; posted directly, no Vector stamp, so no host_name and an empty SYSLOG_IDENTIFIER):
  message             = SOLEUR_HOST_KERNEL v=1 role=registry kernel=<uname -r> uptime_s=<n|unknown> reboot_required=<0|1|unknown> sec_updates=<n|unknown> host=<registry host id>
```

- `v=1` is the format version. A row with another or a missing version token is ignored, never attributed.
- `kernel=` must match the anchored kernel shape (a release string such as `<major>.<minor>.<patch>-<abi>-<flavour>`); `unreadable` or
  anything else does not qualify, so the host reads `unknown` and the heartbeat is withheld.
- `reboot_required`, `sec_updates` and `uptime_s` are best-effort and print `unknown` when unmeasurable. They are display only and
  never feed `kernel_state`.

**The bastion (#13157)** posts to its OWN source, not the shared one, so the query above never shows it. Read its source by
naming the table (the `BS_BASTION_TABLE` / `BS_BASTION_TABLE_S3` constants of `scripts/lib/betterstack-sources.sh`); the
credential must be a connection that covers that source (see "Connection details"):

```bash
. scripts/lib/betterstack-sources.sh
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --table "$BS_BASTION_TABLE" --table-s3 "$BS_BASTION_TABLE_S3" \
  --since 48h --grep SOLEUR_HOST_KERNEL --limit 20
```

A `CLUSTER_DOESNT_EXIST` answer (the helper's `read_class=source-not-in-connection`) means the connection cannot read
the bastion table now, not that the source is gone. The source is 2026-12-03 and the connection Doppler holds reads it
(§"Connection details"), so on a read today this is a vendor fault or a rotated connection: run the `verify` stage of the
#13157 `bootstrap.sh`, follow the `next=` token it prints (its header lists them), and take `next=owner` to the owner
before creating any connection (§"Re-minting the query connection"). The script is archived; find it with
`git ls-files '*feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh'`.

### Identity rules (which row counts for which host)

- **Journald hosts** (web-1, web-2, inngest): the identity is the Vector-stamped `host_name` plus the exact `SYSLOG_IDENTIFIER`
  `host-kernel-marker` plus `_SYSTEMD_UNIT` equal to `host-kernel-marker.service` (a local process can forge the identifier with
  `logger -t`, not the unit). There is no `_HOSTNAME` requirement, an accepted residual. `role=` is only a cross-check: if it
  disagrees with the `host_name`, the row is dropped and the host stays `unknown`. A journald-path row whose message contains the
  substring `host=` anywhere is rejected outright, in both readers.
- **Registry** (future state; the readers already decode it, no row exists until the follow-up PR delivers the emitter): no Vector
  stamp exists, so the identity is the in-message pair `role=registry` plus `host=<registry host id>`. Both must match; either one
  alone does not qualify.
- Both the helper and the feeder apply the same table, and a test pins the two copies together.
- **Bastion** (#13157, helper only; it has no dead-man feeder target yet, tracked in #13401): the identity is the single-purpose source itself
  plus `role=bastion` with no `host=`. Only a row read from the bastion source whose whole message matches the anchored grammar
  counts; a `role=bastion` row in the shared source fails every rule above and stays unmapped. The helper reads the bastion
  source in isolation, so its failure makes only the bastion `unknown` (`source-unreadable read_class=<token>`). The residual
  is decision 5's: the holder of the bastion's ingest token can post a row that passes.
- The residuals are the ones the ADR-322 addendum of 2026-11-08 (#12007 review) states. Journald path: with the unit pin a local
  process cannot forge a row, so what remains is root on the host. Registry path: the identity is declared inside the message, so
  the holder of the shared Logs ingest token can post a row that passes both checks. Freshness is measured on Better Stack
  ingestion time (`dt`), not on a time the host wrote. A single valid row at most 48 hours old can ground `Affected=no` for the
  kernel question; these residuals are what that costs.
- The newest mapped periodic row of a host decides: if it is unreadable the host reads `stale` (the older valid row's kernel
  and age stay visible), never `observed`.

### Three empty-read states (do not collapse them)

1. **The read itself failed.** A non-zero exit, a `TRANSIENT` classification or a credential refusal is not an answer about the
   host. Fix the invocation (wrap it in `doppler run`) and read again; never report "no rows" from a failed read.
2. **No row for a host at all.** Either the host has not been delivered yet (the expected rollout state, #12386), or its timer or
   unit is dead, or the Vector allowlist drops the tag on that host. Treat it as a dark host only after the rollout for that host is
   recorded as done; that record lives in the comments of the rollout issue (`gh issue view 12386 --comments`). A positive control from the SAME host and window (for example a `host_metrics` or journald row) proves the
   window is covered; without one the answer is inconclusive, not zero.
3. **Rows exist but none qualify.** The newest rows fail the identity rules, carry an unknown version, have an unreadable kernel
   or are older than the window. The helper prints `stale` when a valid periodic row is older than 48 hours, and `unknown` when
   there is no valid row.

### The 36 hour window and how a page is read

The heartbeat for a host is fed hourly by `scripts/deadman-heartbeat-feeder.sh` only while that host's own valid row exists inside
a literal 36 hour window (hot table UNION archive). With period 3600 and grace 7200, the worst case from a host going dark to a
page is about 40 hours, before the skill stops trusting a report at 48 hours. A native log alert cannot be used: its
`query_period` is capped at 900 seconds, which is blind to a 6-hourly row.

A page on `soleur-host-kernel-<role>-prd` means that host has had no qualifying row for about 36 hours. Read it in this order:

1. Check the feeder first: the Sentry monitor `scheduled-deadman-heartbeat-feeder` and the workflow run list. A feeder fault
   (`query_failed` or `beat_failed`) is distinct from the host being dark and is not a host problem.
2. Read the feeder verdict for the target in the run log (`deadman-feeder: target=host-kernel-<role> verdict=...`).
   `no_qualifying_row` names the dark host or source; `qualifying_row_heartbeat_paused` means the heartbeat is still unarmed.
3. Run the query above and apply the three empty-read states to that host. A planned replace of the inngest or registry host goes
   dark for up to the window on purpose, so its heartbeat is paused first (see the arming section of
   `workspaces-luks-cutover-6604.md`).

Remediation of a dark production host (restarting a unit, re-delivering the collector, a host replace) is operator-reserved and
tracked in #12386; this section only reads.

## Querying `SOLEUR_WEBHOOK_TLS_HEALTH` (web-1 and web-2 deploy webhook TLS terminators, #13782, ADR-346)

On `web-1` and `web-2`, `soleur-webhook-tls-health.timer` runs `/usr/local/bin/soleur-webhook-tls` every 5 minutes. It logs one line under
`SYSLOG_IDENTIFIER=webhook-tls-health`, and journald ships it through Vector to this source:

```text
SOLEUR_WEBHOOK_TLS_HEALTH unit=<state> nrestarts=<n> fetch_rc=<rc> bind=<ip:9443|none> listener=<0|1> tls13_ok=<0|1> tls12_refused=<0|1> served_sha256=<hex|none> cert_sha256=<hex|missing|unreadable> notafter_days=<n> peer_sessions=<ip>:<n>[,<ip>:<n>...]|none|err self_sessions=<n>|err
```

Faults also log a `user.crit` `SOLEUR_WEBHOOK_TLS_REFUSED reason=...` line, which pages through `monitor_send_failed` (above).
Read fields as `key=` tokens. New fields are only ever added at the end of the line.

### When `fetch_rc` is 93 or 94 (#14797)

The key (93) or certificate (94) read from Doppler failed when the service last started. Each failed start logs one warning
row under the same tag, on whichever web host failed (`host` and `host_name`: `soleur-web-platform` is web-1, `soleur-web-2` is web-2). It does not page:

```bash
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 7d --grep SOLEUR_WEBHOOK_TLS_FETCH_ --limit 20
```

```text
SOLEUR_WEBHOOK_TLS_FETCH_FAILED item=<WEBHOOK_TLS_KEY|WEBHOOK_TLS_CERT> attempts=<n> rc=<n> reason=<word>
SOLEUR_WEBHOOK_TLS_FETCH_RECOVERED item=<...> attempts=<n> reason=<word>
```

Count only rows whose `SYSLOG_IDENTIFIER` is `webhook-tls-health`. `RECOVERED` means a retry worked: nothing to do if the next health row shows `fetch_rc=0`. `rc` is the exit status of the Doppler CLI or of `timeout`, not `fetch_rc`.
Both reads share 3 retries, so `attempts=1` on the certificate means the key used them. Widen `--since` to reach the last
service start. No row at all most likely means `dns` or `network`: the host could not reach Better Stack either.

**First apply the red-apply rule** ("No-SSH reinstall", before its constraints). It covers every reinstall, bump and PR merge
below, the partial revert included.

Then read `tls13_ok` in that host's health rows:

- `tls13_ok=1`: the link serves on the preserved key and only a new start clears `fetch_rc`. A reboot loses that key, so do
  not leave `auth` or `tls` unfixed. Use the table.
- `tls13_ok=0`: with no valid preserved key the unit retries by itself about every 30 to 90 s. If it lasts three health rows
  (15 minutes), or began with an install, `:9443` is down. On web-1 do constraint 6 (partial revert) first, and use the table
  once `deploy.soleur.ai` serves again. On web-2 never run the partial revert, which moves only web-1's deploy route: use the
  table.

"Reinstall" in the table means: bump `reinstall_generation` on that host's resource (next sections, constraint 1 applies).

| `reason` | Meaning | Next action |
|---|---|---|
| `dns`, `network`, `timeout` | The host could not reach Doppler in time. `rc=137` can also be an out-of-memory kill. | Usually passes. Reinstall once. |
| `tls` | The host refused the Doppler API's certificate (CA store or clock). It is not the `:9443` certificate. | Fix the CA store or clock through a PR to the install steps, then reinstall. |
| `auth` | Doppler refused the host's read token. | Replace `doppler_service_token.webhook_tls_web` (`webhook-tls.tf`) through a PR that changes its `name`. If the plan deletes the old token, and only that, the merge commit needs an `[ack-destroy]` line. The apply reinstalls both hosts, so do not bump, and do not rename again if it goes red. |
| `other` | Not classified. `rc=126` or `rc=127` is a broken or missing CLI. | Check that project `soleur-webhook-tls`, config `prd` and both secret names exist, then reinstall once. |

After any row, confirm `fetch_rc=0` in that host's next health row. If the same reason comes back, stop and fix the cause in
the repo; do not reinstall again.

### `peer_sessions` and `self_sessions` (the TLS-path proof, D12)

A standing `webhook_tls_peer_absent` page is handled in its own entry under
[Standing alarms over this source](#standing-alarms-over-this-source-log-content-recurrence-alarms); this section is the
field reference and the one-off post-merge holder verdict.

These two fields exist only once PR 2a's apply (#14086) has run Leg 2. A row without them means the older script is still
installed (the pinned query below shows the two columns as empty strings). That is a different state from `none`:
confirm `WEBHOOK_TLS_INSTALL_OK` in that apply's log.

- **What counts.** A completed TLS session in the trailing 16 minutes (about three timer periods) of the
  `soleur-webhook-tls.service` journal. Each session is one stunnel connection id that logged both
  `Service [webhook] accepted connection from <peer>` and
  `Connection <closed|reset|reset/closed|closed/reset>: N byte(s) sent to TLS, M byte(s) sent to socket`, with N > 0 and M > 0.
  The accept alone never counts: stunnel logs it before the handshake, so a client that rejects the certificate is accepted
  and then closes at 0 bytes. A stunnel restart inside the window starts a new id space, and ids are never joined across it.
  Consecutive rows overlap, so the same session appears in up to four rows. Never add counts across rows. Judge a peer by
  whether it appears in any row of a span. A connection held open longer than about 11 minutes (for example one reused
  through a long release) may be missed, depending on where the reads fall, and one held longer than 16 minutes never
  has its accept and close in one window, so it is never counted.
- **Presence, not verification.** Bytes in both directions show a completed TLS handshake and an exchange. They do not
  show that the client checked the CA: a connector set to `no_tls_verify` completes sessions too. The `ca_pool` /
  `no_tls_verify = false` setting is asserted on the tunnel config itself (PR 2b), not here.
- **`peer_sessions`.** The count per non-self peer IP, sorted, for example `peer_sessions=10.0.1.11:2,10.0.1.70:1`. It reads
  `none` when no non-self peer completed a session. The script applies no holder filter, so membership in
  `var.tunnel_connector_holders` is checked when you read the field. Peer IPs: web-1 is `10.0.1.10` and web-2 is
  `10.0.1.11` (`variables.tf`, `var.web_hosts["<key>"].private_ip`); the bastion is `10.0.1.70` (`bastion.tf`,
  `bastion_private_ip`).
- **A connector on web-1 cannot be proven here.** Its source address is web-1's bind IP, so its sessions are counted in
  `self_sessions`. While `var.tunnel_connector_holders` contains `web-1`, the holder check is unavailable. Treat that as a
  failed precondition, not as a pass.
- **`self_sessions`.** The count for web-1's own bind IP plus loopback. This is the parser self-check. After its TLS 1.3 and
  TLS 1.2 checks, each run sends one malformed request (`X` and a blank line) over the verified TLS 1.3 path. The webhook answers it with
  HTTP 400 before any handler runs, so no `webhook` log row is written, and the session closes with bytes in both directions.
  On a healthy host it is normally 3 or 4: the three previous runs' probes, plus the current one if its close line
  reached the journal in time. It can read 2 when an earlier run inside the window had `tls13_ok=0` (and so sent no
  exchange), or when a host stall delayed a run's journal read by more than a minute. **`tls13_ok=1` with `self_sessions=0` on two consecutive rows (see below) means one of three things.** The read hit its
  20000-line cap (for example a flood of connections that send nothing), which the row cannot show; or the parser does not
  match this host's stunnel wording, or the webhook behind stunnel (`127.0.0.1:9000`) did not answer. Tell them apart with
  the deploy-status probe, or with the `webhook` identifier query below. If the webhook is up, the parser in
  `soleur-webhook-tls.sh` or the line cap is the cause. Only the routine NOTICE/INFO accept and close lines are left
  unshipped; stunnel's warning and error rows (PRIORITY 3-4) do ship, so count web-1's stunnel error rows in the 16
  minutes before each health row: a burst points at the cap. A flood logged only at NOTICE stays invisible (the level
  the host logs a zero-byte connection at is unmeasured). Never conclude "no peer traffic" from `peer_sessions` while `self_sessions=0`.
- **The baseline anchor.** web-2's 3-leg check (`terraform_data.webhook_tls_ca_web2`) sends a request from `10.0.1.11`
  that counts as a session. It runs after the install when its triggers change, and alone when web-2 is replaced. Read
  the apply's markers with `gh run view <id> --log | grep -E 'WEBHOOK_TLS_(INSTALL_OK|WEB2_VERIFY_OK)' | head -n 4`. The
  anchor is the later marker present (`WEBHOOK_TLS_INSTALL_OK` alone when the web-2 marker is absent), timed by the
  ISO timestamp after the job and step columns of its log line. A web-2-only run (`WEBHOOK_TLS_WEB2_VERIFY_OK` with no
  install marker) also needs 17 minutes before any `peer_sessions` read; if one lands between the anchor and 40 minutes
  after it, redo the baseline from that run's marker. To find such runs, list
  `gh run list --workflow apply-web-platform-infra.yml --created '<anchor date minus 7 days>..<anchor date plus 1 day>' --limit 50 --json databaseId,createdAt,status`
  and run the marker grep on each (a run whose `status` is not `completed` has no log yet: check it again once it
  finishes); judge a run by its marker's log timestamp, never by `createdAt` (applies queue, so a
  run created before the anchor can print its marker after it).
- **Calling the parser or the webhook wrong.** Only on two consecutive rows (no row between them, at most 10 minutes
  apart by `dt`, never the two simultaneous rows a reinstall writes; a wider gap means the host or shipping was down,
  so take the next pair) that both show `tls13_ok=1` and `self_sessions=0`: the later row's
  16-minute window then holds the earlier run's probe with about 10 minutes to spare, unless the read hit its line cap. A
  single such row is not a verdict. Its own probe's close line can reach the journal after the read, and its window holds
  an earlier probe only if a run with `tls13_ok=1` happened in the previous 16 minutes, which is not the case right after
  this script's first install, after `tls13_ok=0` rows, or after the host was down. A stunnel restart alone does not
  empty the window: the journal persists across reboots and sessions on both sides of a restart count (test row 2c).
- **`err` in both fields** means the journal read failed or timed out, or the parser or the peer sort failed. It never means "no sessions". A run
  whose read fails never prints `none` or `0`. (`err` is this field's spelling; the same line's `unit=` and `nrestarts=` use
  `unknown`.)
- **Expected values before the cutover (the PR 2a baseline).** Take the first 3 consecutive rows at least 17 minutes after
  the anchor above, with the fixed-time query below. Each must show `tls13_ok=1`, `self_sessions>=2` and
  `peer_sessions=none`.
- **The post-cutover holder verdict (the post-merge readback, plan AC10).** Run it once after the cutover merge.
  - *Precondition.* The committed `var.tunnel_connector_holders` is exactly one web host, not `web-1` (see the web-1
    note above), and holds no `bastion`. Any other holder set is not a verdict: it needs a fresh ruling first.
  - *Rows.* Let V be the end of the verify step in the merge's `apply-web-platform-infra.yml` run. Read
    `V < dt <= V + 35 minutes` with the fixed-time form of the query below. Skip rows up to 17 minutes after the end of
    any run that replaced `terraform_data.webhook_tls_ca_web2` (its web-2 request counts as a session).
  - *Valid read.* All of these: at least 6 rows; every row has `tls13_ok=1` and a numeric `self_sessions>=1`; and real
    `deploy.` traffic in the window, followed by at least two health rows dated at least 9 minutes after that traffic
    ended (cloudflared holds the connection open for about 90 s, so stunnel logs the close late). Real traffic is the
    verify step's post-pickup requests; a `scheduled-inngest-health.yml` run whose log shows a request reached a connector
    (`gh run view <id> --log | grep -m1 -E 'Inngest healthy on attempt [0-9]/3: functions=[0-9]|attempt [0-9]/3: liveness hook HTTP (50[0-9]|[1-4][0-9]{2}) inngest unreachable|\(HTTP 50[0-9]|attempt [0-9]/3: liveness 200 but|attempt [0-9]/3: /v0/gql functions transiently unreachable but /health=200|web scheduler QUIESCED since ([0-9]|unknown)'`.
    Every alternative needs an expanded value: GitHub prints each step's `run:` script into the log, so a bare phrase from
    that script matches every run, even one that sent no request. A 500-509 counts (a connector took the request and the origin failed); a 000, a 403
    or a Cloudflare 530 alone does not: a 530 means no connector took the request); or a release whose deploy POST to last poll took 9 minutes or less.
  - *PASS.* Every holder IP in `var.tunnel_connector_holders` appears with n > 0 in at least one row. Take the union
    across rows; never add counts.
  - *REVERT.* After a valid read, a holder IP that is missing from every row, or never above 0: run the partial revert in
    ADR-346 "Rollback" and reopen #13782.
  - *Re-read later, never revert.* No `deploy.` traffic in the window (start some with
    `gh workflow run scheduled-inngest-health.yml`); a row with `self_sessions=0` or `err`; or fewer than 6 rows (that is
    the silence path: `webhook_tls_probe_silent` above).

Never read these fields with a bare `--grep peer_sessions` or `--grep SOLEUR_WEBHOOK_TLS_HEALTH`: issue, plan and
Doppler-change text that quotes the field also matches. Use raw SQL pinned to web-1's host name and to the health identifier:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
  "SELECT dt,
          extract(JSONExtractString(raw,'message'), 'nrestarts=([^ ]+)') AS nrestarts,
          extract(JSONExtractString(raw,'message'), 'tls13_ok=([^ ]+)') AS tls13_ok,
          extract(JSONExtractString(raw,'message'), 'peer_sessions=([^ ]+)') AS peer_sessions,
          extract(JSONExtractString(raw,'message'), 'self_sessions=([^ ]+)') AS self_sessions
   FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
         UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
   WHERE dt > now() - INTERVAL 45 MINUTE
     AND JSONExtractString(raw,'host_name') = 'soleur-web-platform'
     AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'webhook-tls-health'
     AND startsWith(JSONExtractString(raw,'message'), 'SOLEUR_WEBHOOK_TLS_HEALTH ')
   ORDER BY dt DESC LIMIT 12
   FORMAT JSONEachRow"
```

No rows at all is the silence path: the emitter, Vector or the host is dark. Treat that as a missing signal, not as a
`peer_sessions` verdict.

For the baseline, read fixed times instead of the trailing window: replace the `WHERE dt > now() - INTERVAL 45 MINUTE`
line with `WHERE dt BETWEEN parseDateTimeBestEffort('<anchor UTC>') + INTERVAL 17 MINUTE AND parseDateTimeBestEffort('<anchor UTC>') + INTERVAL 40 MINUTE`
and `ORDER BY dt DESC` with `ORDER BY dt ASC`. For the post-cutover holder verdict, use
`WHERE dt > parseDateTimeBestEffort('<V UTC>') AND dt <= parseDateTimeBestEffort('<V UTC>') + INTERVAL 35 MINUTE`
instead, with the same `ORDER BY dt ASC`.

To check that the probe's request writes no `webhook` rows, and to see what the webhook did log in a window, run the
query below. `scheduled-inngest-health.yml` calls `deploy.soleur.ai/hooks/inngest-liveness` every 15 minutes, so a
30-minute window normally holds its rows (one or two calls per 15-minute slot, since both web hosts dispatch): they prove
the channel ships, and they are not the probe. Pick a window with no release deploy. Rows at the 15-minute slots are the
liveness calls, including lines that do not name the hook (the `incoming HTTP GET request` and command lines). Compare
the `webhook` rows with the health rows: a `webhook` row less than a minute before each health row, every 5 minutes,
would be the probe (for a fixed window, replace this query's `INTERVAL 30 MINUTE` line with a `BETWEEN` like the one
above). Expect none. Such rows would mean the malformed request is being logged, which is a quota
cost (`vector.toml` treats any new timer-driven shipped row as a fresh quota decision):

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
  "SELECT dt, JSONExtractString(raw,'message') AS message
   FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
         UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
   WHERE dt > now() - INTERVAL 30 MINUTE
     AND JSONExtractString(raw,'host_name') = 'soleur-web-platform'
     AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'webhook'
   ORDER BY dt DESC LIMIT 100
   FORMAT JSONEachRow"
```

### No-SSH reinstall: bump `reinstall_generation` (D16)

`web-host-replace` refuses web-1, and Leg 2 re-runs `terraform_data.webhook_tls_install` only when one of its
`triggers_replace` inputs changes. To reinstall the terminator from CI alone, for example to recover a silent health
emitter, open a one-line PR that increments `reinstall_generation` (a string: `"1"` -> `"2"`) in
`webhook_tls_install.triggers_replace` (`apps/web-platform/infra/server.tf`). The merge's `apply-web-platform-infra.yml`
Leg 2 then replaces the resource. It re-delivers the files, re-runs the Doppler key fetch, restarts stunnel, waits for it to
be ready, does one verified TLS 1.3 handshake from web-1 and runs the health probe twice, concurrently (directly, and
through the timer restart). It does NOT re-run web-2's 3-leg
probe (`terraform_data.webhook_tls_ca_web2` has its own triggers).

**Confirm the reinstall from the run log, not the run colour.** Success is `WEBHOOK_TLS_INSTALL_OK` in
`gh run view <id> --log | grep -m1 -E 'WEBHOOK_TLS_INSTALL_(OK|NOT_READY)'`. `WEBHOOK_TLS_INSTALL_NOT_READY ... exit 1`
turns the run red. A green run carrying neither marker
means Leg 2 never ran (the SSH token gate skipped it, or the commit carried `[skip-web-platform-apply]`), so nothing was
reinstalled. A red run carrying neither marker failed in a step outside the readiness check (for example the package
install, or the post-ready handshake after stunnel already restarted on the new files): read that step's error and the
health rows before bumping again.

**Every bump restarts `soleur-webhook-tls.service` (stunnel on `:9443`), and the bump's merge starts a release.**
These facts are read from `server.tf` (`webhook_tls_install`), `tunnel.tf` and `web-platform-release.yml` (its deploy
and verify steps). The step-by-step procedure for a bump after the cutover follows the constraints listed after the
facts.

- `web-platform-release.yml` triggers on `apps/web-platform/**`, which includes `infra/`. The deploy runs in the
  release's `workflow_run` run, which starts when main CI (`ci.yml`) finishes for the merge commit; the push-triggered run
  only builds. Nothing serializes that deploy with the apply's Leg 2.
- Before the cutover, deploys reach web-1 on `:9000`, so a stunnel restart cannot touch them.
- After the cutover, the deploy POST rides `:9443` and has no retry, so a POST that lands on the restart, or on a failed
  key fetch, goes red. The `deploy-status` poll retries a failed or empty answer, so a brief restart only costs it a retry.
- A POST reset after the host accepted it still completes the swap, and the failed run's log then holds no poll (the
  verify step is skipped). A re-run posts again and swaps the container a second time.

**Red-apply rule.** Before any bump, revert or fix PR here, check that the last infra apply reached the hosts:

```bash
for id in $(gh run list --workflow apply-web-platform-infra.yml --limit 12 --json databaseId --jq '.[].databaseId'); do
  gh run view "$id" --json databaseId,event,conclusion,jobs --jq '[.databaseId, .event, .conclusion,
    ([.jobs[] | select(.name=="apply") | .conclusion] | first // "none"),
    ([.jobs[] | select(.name=="apply") | .steps[] | select(.name | startswith("Terraform apply (SSH")) | .conclusion] | first // "none")] | @tsv'
done
```

Newest first, pass over the rows whose fourth column is `skipped` (another target, or a skip token). The first row left must
end in `success success`. If it does not (failed, cancelled, SSH stage skipped), whatever marker it printed, "Re-running" in
`apply-web-platform-infra-red-run.md` is the only way to apply anything: your PR is then the one fix PR of that section, and
its merge needs the owner's typed go. If no row is left, raise `--limit`.

Constraints for the post-cutover procedure:

1. Merge a bump only when no `web-platform-release.yml` run and no main `ci.yml` run has a status other than `completed`.
2. Find the merge commit's runs with `gh run list --commit <merge-sha> --json workflowName,databaseId,status,event`.
3. Treat the bump as done only after `WEBHOOK_TLS_INSTALL_OK` in the apply log.
4. Before re-running a failed deploy, read the live state with the no-SSH GET in
   `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`. If it reports the new tag with `exit_code` 0,
   do not re-run. Re-run only after `WEBHOOK_TLS_INSTALL_OK`.
5. The bump PR's merge also fires a release, and nothing orders that release's deploy against Leg 2. This procedure
   accepts that race. If the deploy POST lands on the stunnel restart and goes red, constraint 4 is the recovery.
6. web-1 only, never for a web-2 reinstall: a red run with no `WEBHOOK_TLS_INSTALL_OK` marker, while web-1's health rows show
   `tls13_ok=0`, is treated like
   `WEBHOOK_TLS_INSTALL_NOT_READY`: `:9443` is down. Run the partial revert in ADR-346 "Rollback", under the red-apply rule. Never bump again.
   This does not apply when the link still serves (constraint 7).
7. `WEBHOOK_TLS_INSTALL_NOT_READY` is also printed when only the fetch failed (`fetch_rc` in that line is not 0) and
   `:9443` serves on the preserved key. If health rows from after the restart show `listener=1 tls13_ok=1` and
   `served_sha256` equal to `cert_sha256` (read the whole message, the pinned queries select fewer fields), do not revert.
   For `fetch_rc` 93 or 94 follow "When `fetch_rc` is 93 or 94". For any other code, fix the cause in the `fetch_rc` decode of
   `monitor-send-failed-alert.md` first. The red-apply rule holds for the next apply. The failed
   install is tainted, so that apply restarts `:9443` once more. The same holds for `WEBHOOK_TLS_INSTALL_WEB2_NOT_READY` on web-2.

Post-cutover procedure:

1. Check that nothing is in flight (constraint 1):
   `gh run list --workflow web-platform-release.yml --event push --limit 5 --json databaseId,status`,
   `gh run list --workflow web-platform-release.yml --event workflow_run --limit 5 --json databaseId,status`,
   `gh run list --workflow web-platform-release.yml --event workflow_dispatch --limit 5 --json databaseId,status` (each
   merge starts the push and `workflow_run` arms, the `workflow_run` one deploys, and a manual dispatch also deploys) and
   `gh run list --workflow ci.yml --branch main --limit 5 --json databaseId,status`. Every `status` must be `completed`.
2. Open a one-line PR that increments `reinstall_generation` on `webhook_tls_install` in
   `apps/web-platform/infra/server.tf` (a string: `"1"` -> `"2"`). Re-check step 1 just before merging.
3. After the merge, list its runs with the constraint 2 command. Note the `apply-web-platform-infra.yml` run and the
   `web-platform-release.yml` run whose `event` is `workflow_run` (the one that deploys).
4. When the apply run completes, read web-1's marker (for a web-2 reinstall use the grep in "Peer-host staging readback";
   `WEB2_NOT_READY` never leads to the revert):
   `gh run view <apply-id> --log | grep -m1 -E 'WEBHOOK_TLS_INSTALL_(OK|NOT_READY)'`.
   - `WEBHOOK_TLS_INSTALL_OK`: the reinstall is done (constraint 3). Confirm the next health row shows `tls13_ok=1`
     with the pinned query above.
   - `WEBHOOK_TLS_INSTALL_NOT_READY` while fresh health rows show the link serving: do not revert (constraint 7).
   - `WEBHOOK_TLS_INSTALL_NOT_READY` otherwise, or a red run with neither marker and `tls13_ok=0` rows: revert (constraint 6, under the
     red-apply rule).
   - A red run with neither marker and `tls13_ok=1` rows: read the failed step's error, then follow the red-apply rule.
   - A green run with neither marker: Leg 2 did not run, so nothing was reinstalled (see above).
5. If the release's deploy went red, read the live state first (constraint 4). Re-run it only if the GET does not
   report the new tag with `exit_code` 0, and only after `WEBHOOK_TLS_INSTALL_OK`.

Any other change to a `triggers_replace` input restarts stunnel in the same way, with the same release interaction when the
change is under `apps/web-platform/`: an edit to any file in `files_hash` (`webhook-tls.conf.tmpl`, `soleur-webhook-tls.sh`,
its two health units, its service unit), a `token_sha256` rotation, a `ca_sha256` change, or a new `bind_ip` / `server_id`.

### Peer-host staging readback (`soleur-web-2`, `#14081` PR 1)

Since `#14081` PR 1 (`ADR-346` "Peer Fan-out Staging"), `web-2` also runs `soleur-webhook-tls.service` (`10.0.1.11:9443 -> 127.0.0.1:9000`) and `soleur-webhook-tls-health.timer`, with its own no-SSH `reinstall_generation` lever in `terraform_data.webhook_tls_install_web2.triggers_replace` (`apps/web-platform/infra/server.tf`).

- **Confirming PR 1 Leg 2 apply markers (runtime-anchored on `bind=`/`target=`/`rs_rc=`/`rc=` so workflow-echo lines do not match; no `-m1`, captures all OK and failure markers):**

  ```bash
  gh run view <apply-id> --log | grep -E 'WEBHOOK_TLS_(INSTALL_OK|INSTALL_NOT_READY|INSTALL_WEB2_OK|INSTALL_WEB2_NOT_READY|WEB1_VERIFY_WEB2_OK|WEB1_VERIFY_WEB2_(LEGA|LEGB|LEGC)_FAIL|WEB1_VERIFY_WEB2_TLS12_OPEN) (bind|target|rs_rc|rc)=[0-9]+'
  ```

  Expect `WEBHOOK_TLS_INSTALL_OK bind=<web-1>:9443`, `WEBHOOK_TLS_INSTALL_WEB2_OK bind=<web-2>:9443`, and `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK target=<web-2>:9443 legA=403 legB_rc=60`, with zero `NOT_READY`/`FAIL`/`TLS12_OPEN` lines.
- **Confirming `soleur-web-2` 5-minute health rows before PR 2a (self-contained multi-host SQL query, pinned to `SYSLOG_IDENTIFIER` and health marker):**

  ```bash
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
    "SELECT dt,
            JSONExtractString(raw,'host_name') AS host_name,
            extract(JSONExtractString(raw,'message'), 'nrestarts=([^ ]+)') AS nrestarts,
            extract(JSONExtractString(raw,'message'), 'fetch_rc=([^ ]+)') AS fetch_rc,
            extract(JSONExtractString(raw,'message'), 'tls13_ok=([^ ]+)') AS tls13_ok,
            extract(JSONExtractString(raw,'message'), 'tls12_refused=([^ ]+)') AS tls12_refused,
            extract(JSONExtractString(raw,'message'), 'peer_sessions=([^ ]+)') AS peer_sessions,
            extract(JSONExtractString(raw,'message'), 'self_sessions=([^ ]+)') AS self_sessions
     FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
           UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
     WHERE dt > now() - INTERVAL 45 MINUTE
       AND JSONExtractString(raw,'host_name') IN ('soleur-web-platform', 'soleur-web-2')
       AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'webhook-tls-health'
       AND startsWith(JSONExtractString(raw,'message'), 'SOLEUR_WEBHOOK_TLS_HEALTH ')
     ORDER BY dt DESC LIMIT 20
     FORMAT JSONEachRow"
  ```

  Require at least 2 consecutive healthy rows from `soleur-web-2` (`tls13_ok=1`, `tls12_refused=1`, `fetch_rc=0`, `self_sessions>=1`) alongside healthy `soleur-web-platform` rows before cutting over `ci-deploy.sh` / `cat-deploy-state.sh` in PR 2a.
- **No-SSH reinstall on `web-2`:** Increment `reinstall_generation` (`"1"` -> `"2"`) on `terraform_data.webhook_tls_install_web2` in `apps/web-platform/infra/server.tf` (same zero-in-flight constraint as above once PR 2a moves peer fan-out onto `:9443`). Confirm both `WEBHOOK_TLS_INSTALL_WEB2_OK` and `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK` (and zero `WEBHOOK_TLS_INSTALL_WEB2_NOT_READY`) with the marker grep above.

### Peer fan-out lines (`FANOUT: peer ...`, `#14081` PR 2a)

`fan_out_to_peers` in `ci-deploy.sh` runs on the dialing host (web-1) and logs under `SYSLOG_IDENTIFIER=ci-deploy`, shipped through Vector to this source. These lines are **not** in the GitHub run log: a release annotation that says "see FANOUT: lines" means this source. One line per peer per fan-out (a deploy, `quiesce` / `enable`, or `restart vector`):

```text
FANOUT: peer <ip> accepted deploy (HTTP 202) via=https:9443
FANOUT: peer <ip> NOT accepted (HTTP <code> curl_rc=<rc> class=<class>) — deploy-status will surface per-host state
```

These two shapes hold once the #14081 PR 2a merge's post-merge applies are green with script parity. Until then the installed pre-merge `ci-deploy.sh` dials `http://<peer>:9000` and logs `FANOUT: peer <ip> accepted deploy (HTTP <code>)` or `FANOUT: peer <ip> NOT accepted (HTTP <code>) — deploy-status will surface per-host state`, with no `via=`, `curl_rc=` or `class=`.

`<code>` is the 3-digit status, or `000` when no status line arrived. `<rc>` is curl's exit code. A `202` is accepted even when curl then failed. `<class>` is one of:

- `http`: the peer answered with a status other than 202. `HTTP 403` means the peer's `hooks.json` refused the HMAC signature (adnanh webhook's trigger-rule mismatch code): the shared `webhook_deploy_secret` has drifted between web-1 and the peer.
- `tls_error`: no status line and curl rc in `35 51 58 59 60 66 77 83 90 91` (the TLS handshake or certificate verification failed). Either the peer's terminator or certificate is wrong, or web-1's CA file `/etc/soleur/webhook-tls-ca.pem` is stale; read both hosts' `SOLEUR_WEBHOOK_TLS_HEALTH` rows above.
- `unreachable`: no status line and any other curl rc (rc 7 connection refused, rc 28 timeout). rc 7 most often means the peer's stunnel is not listening: its health row reads `listener=0`.

Three early-return arms write no `FANOUT: peer` line and no `class=`, and dial no peer: `FANOUT: webhook TLS CA unavailable (<path>) — cannot forward to peers` (web-1's CA file is missing, unreadable or a symlink; the deploy-status slot reads `ca_missing`), `FANOUT: webhook secret unavailable (<hooks file>) — cannot forward to peers`, and `FANOUT: could not compute the request signature ...`.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
  "SELECT dt, JSONExtractString(raw,'host_name') AS host_name, JSONExtractString(raw,'message') AS message
   FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
         UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
   WHERE dt > now() - INTERVAL 2 HOUR
     AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'ci-deploy'
     AND startsWith(JSONExtractString(raw,'message'), 'FANOUT: ')
   ORDER BY dt DESC LIMIT 50
   FORMAT JSONEachRow"
```

## Querying the factory runner source (`soleur-factory-runner-stg`, #14326)

The ADR-352 factory runner posts to its OWN source, so a query against the shared source never shows it. It is
**built, not provisioned**: the source exists only from the runner's A1 stage
(`knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` §3.2). Read it through the
committed probe, which wraps `scripts/betterstack-query.sh --table <RUNNER_BS_TABLE>`:

```bash
# Event names present in the last window: runner_heartbeat, sweeper_run, cloudflared's "required":true line
doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh
# Exit 0 only when a row matches (runner-apply.sh's boot and heartbeat polls use this form)
doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh \
  --event factory-runner-heartbeat=event=runner_heartbeat --since 15m
```

Probe exits: `0` rows found, `2` no rows, `3` unknown table (the constant is unset until the post-A1 alerts PR, or the
table does not exist), `10` missing credentials, `1` query error.

| `syslog_identifier` | Writer | Lines worth grepping |
|---|---|---|
| `factory-runner` | the runner container (docker journald driver) | JSON lines with `"event":"..."`: `sweeper_run`, `callback_abandoned` (with `opKey` and `reason`), `callback_tls_negotiated`, `log_field_dropped` |
| `cloudflared` | the tunnel connector | the configuration-update line carrying `"required":true` (origin Access enforced) |
| `factory-runner-luks` | the LUKS open unit | unlock and mount outcomes; an error-level line means the store stays unmounted |
| `factory-runner-secrets` | the secret-fetch units | `secrets_latched phase=base\|runner`, `secrets_waiting phase=<p> reason=<r>` |
| `factory-runner-boot` | `bootstrap.sh` | `event=boot` markers |
| `factory-runner-heartbeat` | the heartbeat timer, every 60 s | `event=runner_heartbeat health=<ok\|fail> tunnel=<...> clock_synced=<...>` plus `/health` field values on a failed beat |

Fields on every row are limited to `message`, `timestamp`, `level_priority`, `syslog_identifier`, `systemd_unit`,
`container_name`, `host_name` (`factory-runner-staging`) and `shipper`. The message is credential-scrubbed on the host
before shipment. Runner JSON lines carry `tenantIdHash` and never a raw tenant id. The two log alerts of the post-A1
alerts PR (`callback_abandoned` count >= 1, and fewer than 1 `runner_heartbeat` row in 15 min) are written out in the
cutover runbook §3.2.
