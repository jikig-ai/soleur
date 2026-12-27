# BetterStack uptime + Cloudflare origin-5xx notification — alerting half of
# the 2026-05-18 cert outage post-mortem (PR-β). The fix half landed in PR
# #3974 (initial codification of the ACME-aware HTTPS upgrade) and PR #3986
# (inline of the carve-out into the seo_page_redirects ruleset). Issue #3976
# was the operator runbook for cert recovery. Since ADR-328 Better Stack owns
# ALL marketing-site uptime (soleur.ai); Sentry's one included uptime slot
# watches the production app (apps/web-platform/infra/sentry/uptime-monitors.tf),
# second-sourcing betteruptime_monitor.app / app_health below.
#
# Plan: knowledge-base/project/plans/2026-05-18-feat-soleur-ai-uptime-alerting-plan.md
#
# Why this lives in the main web-platform root (not the sentry root): the
# betterstackhq and cloudflare providers are declared here (main.tf:35-49,
# 21-24). Sentry's own resources live in the sentry/ subroot because that's
# where the jianyuan/sentry provider is declared (sentry/versions.tf:8-11).
# Reuses two existing roots — does NOT create a new one, per
# hr-every-new-terraform-root-must-include-an.

# ── BetterStack: multi-region apex uptime monitor ───────────────────────────
#
# Better Stack owns marketing-site uptime (ADR-328): the apex (soleur_apex), the
# www 301 (soleur_www_redirect), the /changelog/ deep path (soleur_changelog_deep),
# the legal terms page (soleur_legal_terms) and the 3 sampled redirect probes
# (seo_redirect_*). Sentry watches no marketing
# URL; its one included uptime slot watches the production app. Paid-tier
# features are gated on var.betterstack_paid_tier (defaults false → email-only on
# free tier), same as the inngest heartbeat and policy (inngest.tf).
#
# HISTORY (superseded by ADR-328): this section used to read "Why apex only ...
# The 4 Sentry monitors give us per-URL coverage already", with Better Stack here
# for vendor isolation, not URL coverage. ADR-328 removed those 4 Sentry
# monitors (a second Sentry slot bills; the ACME probe was vacuous, #7799), so
# per-URL marketing coverage is now Better Stack's alone.
#
# Free-tier BetterStack object quota is finite and its cap semantics are
# unresolved; headroom matters. Measure it from the
# SOLEUR_HEARTBEAT_RECONCILE_INVENTORY marker (see the quota note below).
#
# AMENDED at #7798 (ADR-204), narrowly and deliberately. "Vendor isolation, not
# URL coverage" still governs everything above; it no longer governs a property
# SENTRY CANNOT EXPRESS AT ALL. Sentry's uptime checker always follows 3xx and
# evaluates every assertion against the FINAL response, so "www must 301 to the
# apex" is not a weaker assertion there — it is an unwritable one. Better Stack's
# `follow_redirects = false` is the only knob in the stack that can express it.
# So betteruptime_monitor.soleur_www_redirect below is here on capability
# grounds, not coverage grounds.
#
# AMENDED AGAIN at #8364 (ADR-204 second amendment): the three
# betteruptime_monitor.seo_redirect_* probes below are here on the SAME
# capability grounds — only `follow_redirects = false` can assert an
# intermediate 301, which Sentry structurally cannot grade. They are SAMPLED
# coverage, not exhaustive: one probe per independent edge-redirect mechanism
# (zone ruleset rule, explicit bulk-list item, generated dated-pair item), so a
# post-apply edge failure on each class pages somebody. Source completeness of
# the full redirect set remains the guards' job, not runtime monitoring's.
#
# Consequence a future reader must not get wrong: redirect-health is a
# SINGLE-VENDOR property, and since ADR-328 so is every marketing-site URL. Only
# the production app (app.soleur.ai) is second-sourced across Sentry and Better
# Stack (Better Stack pages; Sentry detects). For the redirect that was a gain
# (zero working alarms to one); do not infer second-sourcing for soleur.ai from
# the app pattern. ADR-204 and ADR-328 say so explicitly.
# Runbook: knowledge-base/engineering/operations/runbooks/www-redirect-alarm.md
#
# Quota note: the free-tier cap is unresolved; read the
# SOLEUR_HEARTBEAT_RECONCILE_INVENTORY line before adding an object (ADR-222).
# Tracked follow-ups, also linked from ADR-204:
#   #7883 — no runtime assertion of the redirect's TARGET (only its status code);
#           re-evaluate if a Cloudflare-side change ever reaches prod un-applied.
#   #7884 — app.soleur.ai/health adopted as betteruptime_monitor.app_health (ADR-222).
#
# Why check_frequency = 180 (3 min): denser probe trades a tiny BetterStack-bill
# bump (free-tier sub-minute checks are paid; 3-minute is free-tier-allowed per
# BetterStack pricing snapshot 2026-05) for faster mean-time-to-detect during a
# real outage. (This used to justify Sentry's 5 min marketing cadence by the four
# Sentry probes' combined density; those probes are gone since ADR-328, so the
# 180 s here is the marketing site's only cadence.)
#
# follow_redirects = true. NOTE the direction, which this comment had backwards
# until #7749: the APEX is canonical and serves 200; WWW 301s to the apex. Measured
# 2026-09-02 — `curl -o /dev/null -w '%{http_code} %{redirect_url}'` gives
# `200` for https://soleur.ai/ and `301 https://soleur.ai/` for www. The
# www→apex direction is the one seo-bulk-redirects.tf implements and the one
# soleur_www_redirect below asserts. (It had been inverted here since #4577.)
#
# follow_redirects still earns its keep: it means this monitor succeeds only on a
# terminal 200, so it cannot be satisfied by a redirect into a broken target.
#
# verify_ssl = true: this probe terminates TLS at the CLOUDFLARE EDGE, because
# `url` is https://soleur.ai/ and the apex is proxied. So it validates
# Cloudflare's certificate, which Cloudflare auto-renews.
#
# ssl_expiration IS DELIBERATELY OMITTED, and the reason changed at #7749 — the
# justification that used to sit here is stale and was corrected there.
#
# It read: origin-cert expiry would be caught by "Sentry + this monitor's
# regular failure" anyway. That leaned on the daily `cron-gh-pages-cert-state`
# poll, which ADR-194 has since disarmed. But the conclusion still holds, for a
# stronger reason: THERE IS NO LONGER AN EXPIRY TO WARN ABOUT.
#
# The GitHub Pages origin certificate expired 2026-08-16 13:53:34Z and is
# intentionally never renewed (ADR-194 abandons it at the cutover; it cannot
# renew while proxied). The site serves 200 regardless, because the `ssl =
# "full"` rule in seo-config-rules.tf tells Cloudflare not to validate it.
#
# So setting ssl_expiration here would watch the edge certificate — a cert that
# is never at risk — and stay green forever. It would look like coverage of the
# origin cert and provide none, which is worse than omitting it. If you want to
# observe the origin cert, probe a Pages anycast IP with SNI directly:
#
#   echo | openssl s_client -servername soleur.ai -connect 185.199.108.153:443
#
# What these monitors DO detect is the HTTP 526 that appears within one check
# interval if the `ssl = "full"` rule is removed while the origin cert is
# expired. That rule is guarded by infra/ssl-full-mitigation.test.sh.
resource "betteruptime_monitor" "soleur_apex" {
  monitor_type       = "status"
  url                = "https://soleur.ai/"
  pronounceable_name = "soleur dot ai apex"

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 60
  recovery_period     = 60
  follow_redirects    = true

  email = true
  call  = false
  sms   = false
  push  = false

  # Literal name of the only team in the workplace — see inngest.tf:120-129
  # for the case-sensitivity quirk and the rationale for hardcoding vs
  # promoting to a variable.
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# ── Deep-path monitor: https://soleur.ai/changelog/ (ADR-328) ───────────────
#
# MOVED FROM SENTRY at ADR-328 (it was a Sentry uptime monitor on the same URL at a
# 600 s interval). Guards "root 200 but deep pages 404": an Eleventy half-build, or a
# Pages deploy that publishes the index and loses the rest, leaves soleur_apex green
# while every page below the root 404s. Same keys and order as soleur_apex, so the
# 180 s cadence is now denser than the Sentry original.
resource "betteruptime_monitor" "soleur_changelog_deep" {
  monitor_type       = "status"
  url                = "https://soleur.ai/changelog/"
  pronounceable_name = "soleur dot ai changelog deep path"

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 60
  recovery_period     = 60
  follow_redirects    = true

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# ── Legal-page monitor: https://soleur.ai/legal/terms-and-conditions/ (#12844) ─
#
# The signup and accept-terms screens link to /pages/legal/terms-and-conditions.html,
# which 301s here. seo_redirect_bulk_item watches only that 301 (follow_redirects =
# false), so before this block no monitor on either vendor checked that the page a
# user signs actually serves 200: a build that dropped the legal pages while the apex
# and the changelog stayed up went unnoticed. Same keys and order as soleur_apex.
resource "betteruptime_monitor" "soleur_legal_terms" {
  monitor_type       = "status"
  url                = "https://soleur.ai/legal/terms-and-conditions/"
  pronounceable_name = "soleur dot ai legal terms page"

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 60
  recovery_period     = 60
  follow_redirects    = true

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# App dashboard uptime monitor (app.soleur.ai) — the LB-fronted surface users actually hit.
# REPLACES the #5933 per-host absence detector (betteruptime_monitor.web_host): with the
# multi-host cluster fronted by Cloudflare, an external per-host HTTP probe requires each
# host's origin to serve its own web-<n>.soleur.ai Host/SNI — it does not (the probe returned
# CF 521 because the origin only answers the app.soleur.ai Host, both records sharing one
# origin IP). Per-host "is this specific host dead" is better covered by Cloudflare LB origin
# health checks + the per-host resource-monitor.sh/container-restart-monitor.sh emails to
# ops@ — not an external HTTP monitor that would need per-host origin vhosts/certs. So we
# monitor app.soleur.ai directly; a dead host is drained by the LB and the remaining pool
# keeps this green, which is the correct user-facing signal.
#
# follow_redirects = true: app.soleur.ai/ 307s to /login for an unauthenticated probe, so
# the monitor succeeds only if the full chain / -> 307 -> /login -> 200 returns 200 (proves
# the app is actually serving, not just that the CF edge answered).
resource "betteruptime_monitor" "app" {
  monitor_type       = "status"
  url                = "https://app.soleur.ai/"
  pronounceable_name = "soleur app dashboard"

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 60
  recovery_period     = 60
  follow_redirects    = true

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# ── Database-readiness alarm on app.soleur.ai/health (#7884, ADR-222) ──────
#
# /health always answers HTTP 200 (load-balancer and deploy liveness depend on
# that, writeHealthResponse in server/health.ts), so a `status` monitor stays green through a database
# outage — which is exactly what monitor 4226366 did during the 2026-09-15 prd
# Supabase outage. This monitor instead requires the body to carry the
# connected Supabase check; the body flips to "supabase":"error" when that check
# fails or exceeds its 2 s timeout (server/health.ts). A 5xx, a timeout or a
# Cloudflare error page carries no such body either, so app-down also trips it.
#
# Adopted, not created: 4226366 was made by hand on 2026-03-28 and imported by
# #8216, keeping its id and check history. The one-time `import {}` block was
# removed once the post-merge read-back passed (#7884): kept, a vendor-side
# deletion would make Terraform re-attempt the import against a missing object
# and abort the per-merge apply (ADR-222, H-F). Without it, a deleted monitor
# drops out of state on refresh and the next apply recreates it under a NEW id,
# losing 4226366's check history, with no database-readiness alarm until that
# apply runs. Do NOT re-add the import to avoid that: it buys back the abort.
#
# Contract pin: test/server/health-keyword-monitor-contract.test.ts reads this
# block through the reconcile's parser, fails if any `import {}` addressing this
# resource is re-added, serves /health through writeHealthResponse in each
# database state, and fails if the keyword stops occurring exactly when Supabase
# is connected. Runbook:
# knowledge-base/engineering/operations/runbooks/app-database-readiness-alarm.md
resource "betteruptime_monitor" "app_health" {
  monitor_type = "keyword"
  url          = "https://app.soleur.ai/health"
  # Renamed from "app.soleur.ai/health" so the inbox subject names the failure.
  pronounceable_name = "soleur app database readiness"

  # Compact JSON, exactly as writeHealthResponse (server/health.ts) serializes it
  # (no space after the colon). Better Stack matches it case-insensitively.
  # Changing /health serialization changes this paging contract.
  required_keyword = "\"supabase\":\"connected\""

  check_frequency = 180 # free-tier 3 min, matching every sibling
  request_timeout = 10  # sibling convention; /health is bounded by the 2 s REST check
  # 180 (live was 0): one more failing check must follow the first, absorbing a
  # single 2 s-timeout flap or a deploy-window restart. Worst case ~6 min to page.
  confirmation_period = 180
  # At least one cadence, so an intermittently failing database is not closed on
  # every green check.
  recovery_period  = 180
  follow_redirects = true

  # Email + push. `push = true` is a MEASURED flip scoped to THIS monitor only
  # (#9168): whether the current Better Stack plan accepts push may 422 or
  # no-op, measured on this one resource per the #7798 measure-first
  # convention — if the apply refuses it, revert to `push = false`. The sibling
  # monitors stay email-only. The 09-15 and 09-28 Supabase outages each paged
  # an inbox nobody was watching; detection time must not include reading one.
  email = true
  call  = false
  sms   = false
  push  = true

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# ── keyward /health (#13620, ADR-341) ───────────────────────────────────────
# keyward answers {"status":"ok"} or {"status":"degraded"}: degraded when its control object is unreachable or a
# Sentry send failed in the last hour, so this monitor is also the page for "keyward's own Sentry went quiet". It is
# applied with the rest of this root on merge, before the attended act-1 deploy: until then it pages "down", which is
# true. /health reveals one field and nothing else. keyward runs on its dedicated Cloudflare account (#13799) and is
# reached only at its workers.dev ORIGIN; a parity test holds this URL to ORIGIN in apps/keyward/worker/src/config.js.
resource "betteruptime_monitor" "keyward_health" {
  monitor_type       = "keyword"
  url                = "https://keyward.soleur-keyward.workers.dev/health"
  pronounceable_name = "keyward key release health"

  # Compact JSON, exactly as apps/keyward/worker/src/index.js serializes it.
  required_keyword = "\"status\":\"ok\""

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 180
  recovery_period     = 180
  follow_redirects    = false

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# ── The www→apex 301 redirect alarm (#7798, ADR-204) ───────────────────────
#
# This monitor exists because the one that was supposed to hold this role never
# worked. sentry_uptime_monitor.soleur_www asserted `equals 301` on this exact
# URL and failed EVERY check it ever ran: Sentry's uptime checker always follows
# 3xx and evaluates assertions against the final response, so it compared
# `equals 301` against the apex's 200. Measured 2026-09-07 — 10/10 checks
# failing, every row httpStatusCode 301, assertionFailureData naming that
# assertion. #7798 retargeted that Sentry monitor to 2xx reachability, and ADR-328
# removed it (Sentry watches no marketing URL). The redirect-health property lives
# here, on the only vendor that can express it.
#
# ONE alarm watches www. "soleur dot ai www redirect 301" pages when www stops
# 301-ing to the apex, and it ALSO fails on DNS, TLS and 5xx (any response that is
# not the 301 fails `expected_status_codes = [301]`), so www reachability pages
# through it too.
#
# Runbook: knowledge-base/engineering/operations/runbooks/www-redirect-alarm.md
# The redirect itself is declared in seo-bulk-redirects.tf
# (cloudflare_list.www_canonical); PR-time config drift is guarded by
# infra/www-apex-canonicalizer.test.sh, which also pins the four load-bearing
# attributes below.
resource "betteruptime_monitor" "soleur_www_redirect" {
  # `status` means "2xx-only" and cannot express a 301. This type is what makes
  # the status-code list below meaningful. Free-tier acceptance of the type was
  # MEASURED at #7798 Phase 0 (HTTP 201), because the only in-repo precedent for
  # it is paid-tier-count-gated and has therefore never actually run.
  monitor_type       = "expected_status_code"
  url                = "https://www.soleur.ai/"
  pronounceable_name = "soleur dot ai www redirect 301"

  # THE SINGLE TOKEN THAT SEPARATES THIS MONITOR FROM THE BROKEN ONE. With
  # follow_redirects = true the probe resolves to the apex 200 and [301] can
  # never match — precisely the #7798 defect. Better Stack also refuses the
  # combination outright (measured: HTTP 422 "Cannot follow redirects when
  # expecting a 3xx status code"), so this fails at PR time via the guard and
  # again at apply time via the vendor.
  follow_redirects = false

  # Exact list, not a 3xx class: a 302/307/308 is a different canonicalization
  # contract to search engines, and admitting a 2xx would admit the exact state
  # this monitor exists to catch (www serving the site instead of redirecting).
  expected_status_codes = [301]

  # NOT optional, despite looking like a default. The attribute is `computed` in
  # the pinned provider, so omitting it sends nothing and the API default (true)
  # applies — and Better Stack then REFUSES the create: HTTP 422 "Cannot keep
  # cookies when redirecting when expecting a 3xx status code". Measured against
  # the live API at #7798 Phase 0; without this line the resource never applies.
  remember_cookies = false

  check_frequency = 180 # free-tier-allowed 3 min, matching every sibling
  request_timeout = 10

  # 1200, deliberately NOT 900. During a Pages rebuild www transiently serves its
  # own 200, observed at ~15 min — and 900 is exactly that, i.e. zero margin, so a
  # rebuild running slightly long would open a false incident on the very class
  # this setting exists to absorb. 1200 buys ~5 min of margin. The cost is
  # symmetric and is stated rather than buried: the same timer bounds real
  # regression detection. Worst case ADDS the cadence: up to 180 s to observe the
  # first failure, then the 1200 s window = 1380 s, ~23 min. That replaces a bound
  # dns.tf's Camp B ruling assumed was "one monitor interval" and which was in
  # fact never delivering anything, the assertion behind it having never passed.
  confirmation_period = 1200
  recovery_period     = 60

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"

  # Follows the file convention rather than omitting it. Under the free tier the
  # ternary is null and this changes nothing; omitting the attribute instead
  # would silently exclude this monitor from escalation on a future
  # betterstack_paid_tier flip, unlike every sibling.
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# ── Sampled deep-URL 301 probes (#8364, ADR-204 second amendment) ──────────
#
# Three probes, one per INDEPENDENT edge-redirect mechanism, so a post-apply
# edge failure on each class pages somebody — the gap the declaration-time
# guards structurally cannot see (an emptied list, a lost rules{} block, a
# token-scope loss or a dashboard edit all apply clean and drift-green):
#
#   seo_redirect_zone_ruleset  — cloudflare_ruleset.seo_page_redirects
#                                (seo-rulesets.tf; a lost rules{} block)
#   seo_redirect_bulk_item     — an explicit item of
#                                cloudflare_list.legal_redirects
#                                (seo-bulk-redirects.tf; list emptied / item dropped)
#   seo_redirect_blog_pair     — a generated blog_redirect_pairs expansion item
#                                (same list; for_each/local breakage end-to-end)
#
# SAMPLED, not exhaustive — the smallest set that separates the three failure
# mechanisms. Per-URL monitoring of the full redirect set is rejected on
# unresolved free-tier quota (see the quota note in this file's header) and
# because source completeness is already the drift guards' job. Each probe URL
# is a member of the declared redirect source set; the membership is pinned by
# infra/seo-redirect-monitors.test.sh, which also forbids for_each/count/
# lifecycle here (for_each would break the ADR-222 reconcile parser).
#
# Attributes are cloned verbatim from soleur_www_redirect, including
# confirmation_period = 1200 — the Pages-rebuild absorb window applies to these
# URLs for the same reason (a rebuild can transiently serve stale content past
# the 900 s mark).
#
# Runbook: knowledge-base/engineering/operations/runbooks/seo-redirect-alarm.md
resource "betteruptime_monitor" "seo_redirect_zone_ruleset" {
  monitor_type       = "expected_status_code"
  url                = "https://soleur.ai/pages/agents.html"
  pronounceable_name = "soleur pages agents redirect 301"

  # Same load-bearing trio as soleur_www_redirect: grade the PRE-redirect
  # response. follow_redirects = true would grade the target's 200; Better
  # Stack refuses remember_cookies with a 3xx expectation (HTTP 422).
  follow_redirects      = false
  expected_status_codes = [301]
  remember_cookies      = false

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 1200
  recovery_period     = 60

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

resource "betteruptime_monitor" "seo_redirect_bulk_item" {
  monitor_type       = "expected_status_code"
  url                = "https://soleur.ai/pages/legal/privacy-policy.html"
  pronounceable_name = "soleur legal privacy redirect 301"

  follow_redirects      = false
  expected_status_codes = [301]
  remember_cookies      = false

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 1200
  recovery_period     = 60

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

resource "betteruptime_monitor" "seo_redirect_blog_pair" {
  monitor_type       = "expected_status_code"
  url                = "https://soleur.ai/blog/2026-03-16-soleur-vs-anthropic-cowork/"
  pronounceable_name = "soleur blog dated slug redirect 301"

  follow_redirects      = false
  expected_status_codes = [301]
  remember_cookies      = false

  check_frequency     = 180
  request_timeout     = 10
  confirmation_period = 1200
  recovery_period     = 60

  email = true
  call  = false
  sms   = false
  push  = false

  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null

  verify_ssl = true
  paused     = false
}

# Conditional escalation policy — mirrors betteruptime_policy.inngest
# (inngest.tf:140-156). count-gated on the same paid-tier flag so a free-tier
# operator does not see an apply-time error attempting to create a paid feature.
resource "betteruptime_policy" "uptime" {
  count = var.betterstack_paid_tier ? 1 : 0

  name           = "soleur-uptime-policy"
  incident_token = null
  repeat_count   = 3
  repeat_delay   = 60

  steps {
    type        = "escalation"
    wait_before = 0
    urgency_id  = null
    step_members {
      type = "current_on_call"
    }
  }
}

# #6604 — the DAILY /workspaces LUKS at-rest probe heartbeat (DP-10: the steady-state dead-probe
# switch, distinct from the soak's log-line query). luks-monitor.sh pushes it once a day on a
# fully-green escrow+header re-test, so a MISSED push (period 86400 + 1h grace) pages — a dead probe
# fails the heartbeat (P1-4). paused until the operator unpauses at cutover; policy-gated on the
# paid tier like every sibling heartbeat. Mirrors betteruptime_heartbeat.git_data_prd.
resource "betteruptime_heartbeat" "workspaces_luks" {
  name      = "soleur-workspaces-luks-prd"
  period    = 86400
  grace     = 3600
  call      = false
  sms       = false
  email     = true
  push      = false
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Operator unpause via UI MUST NOT be reverted by subsequent applies (mirrors git_data_prd).
    ignore_changes = [paused]
  }
}

# #6604 — luks-monitor.sh reads this URL with the SAME pinned `doppler secrets get … --config
# prd_workspaces_luks` form as the passphrase (so the probe never widens to `doppler run`). Kept
# HERE (beside the heartbeat), NOT in workspaces-luks.tf, whose anti-laundering guard
# (workspaces-luks.test.sh A9/A11) forbids any extra resource / ignore_changes in that pristine
# five-resource security surface. Mirrors doppler_secret.git_data_heartbeat_url_prd; it +
# betteruptime_heartbeat.workspaces_luks are BOTH OPERATOR_APPLIED_EXCLUSIONS, applied together by
# the operator apply. NOT one of the five cutover-gate resources; never rides the gated cutover set.
resource "doppler_secret" "workspaces_luks_heartbeat_url" {
  project    = "soleur"
  config     = "prd_workspaces_luks"
  name       = "WORKSPACES_LUKS_HEARTBEAT_URL"
  value      = betteruptime_heartbeat.workspaces_luks.url
  visibility = "masked"

  lifecycle {
    ignore_changes = [value] # URL is stable per heartbeat resource lifetime.
  }
}

# #8516 — the HOURLY dead-probe switch for the dedicated-host Inngest server probe, sibling of
# logtail_exploration_alert.inngest_luks_wrong_volume (betterstack-logs-alerts.tf): that alert's
# on_missing_data = "treat_as_zero" reads a silent probe pipeline as zero wrong-volume rows, so
# a dead emitter / Vector allowlist regression / sink outage would let the store sit on a
# non-encrypted device unpaged (the plaintext backstop hcloud_volume.inngest_redis this once
# named was destroyed 2026-10-09, #8285). This heartbeat watches the EMISSION
# cadence (inngest-server-probe.timer: OnUnitActiveSec=1h + AccuracySec=1min), not the log rows.
#
# period 3600 = one emission interval; grace 1800 ⇒ the switch pages 5400 s after the last beat —
# ONE skipped hourly emission is already the anomaly, and jitter/ingest latency is absorbed inside
# the grace. (DP-10's shape, scaled from daily to hourly.)
#
# paused = true forever-until-armed, same DP-10/#6210 discipline: Better Stack starts expecting
# pings at creation, so an unfed unpaused heartbeat pages falsely. The FEEDER landed separately
# (the verifier workflow the heartbeat-manifest.ts row evidences, #9703) and the heartbeat was armed
# on 2026-10-12 (read-back and run ids: runbook section "Arming the probe heartbeat (#9703)"). The
# beat must certify a FRESH host_role=dedicated inngest-server-probe row landed in the
# warehouse (covers sink + allowlist failures a host-side push cannot see; #6780).
resource "betteruptime_heartbeat" "inngest_server_probe" {
  name   = "soleur-inngest-server-probe-prd"
  period = 3600
  grace  = 1800
  # #11068 — push armed, parity with the inngest_prd/inngest_consumer sibling heartbeats (inngest.tf); revert to `push = false` if the apply refuses it.
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band on 2026-10-12 after an observed beat (#9703); a later
    # apply MUST NOT revert the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

# #8516 — the heartbeat URL, provisioned beside the object so any feeder shape (a repo-side
# verifier workflow, or a host-side push inside inngest-server-probe.sh once the OCI image
# re-bakes) can read it from the soleur/prd config — the same sink
# doppler_secret.inngest_heartbeat_url_prd uses. Delivered with the heartbeat via the
# apply-web-platform-infra.yml -target allow-list (the #8754 git_data_prd precedent), NOT
# OPERATOR_APPLIED_EXCLUSIONS: the push-apply IS the delivery path this issue prescribes.
resource "doppler_secret" "inngest_server_probe_heartbeat_url" {
  project    = "soleur"
  config     = "prd"
  name       = "INNGEST_SERVER_PROBE_HEARTBEAT_URL"
  value      = betteruptime_heartbeat.inngest_server_probe.url
  visibility = "masked"

  lifecycle {
    ignore_changes = [value] # URL is stable per heartbeat resource lifetime.
  }
}

# #11631 — archive-fed dead-man heartbeats that replace two native logs alerts
# (luks_monitor_host_timer_dark, claude_cost_capture_dark). The luks alert read `Current value: 0` through
# 33 healthy nights (incident 1023423999, #11048): its row arrives once a day and the evaluator did not see
# it. The cost alert shares the class (86400 s window) but its row arrives a few times a day (n=4 in 24 h)
# and its blindness was not measured. Both
# are fed hourly by scheduled-deadman-heartbeat-feeder.yml (scripts/deadman-heartbeat-feeder.sh),
# which reads the Logs archive itself (remote() UNION s3Cluster) over the OLD alert window and beats
# only when a qualifying row exists; with none it withholds the beat so the heartbeat times out and
# pages. It never beats /fail. No host change: the nightly rows are already emitted.
#
# period 3600 = the feeder's hourly cadence. grace 7200 (CTO-ruled 2026-10-30) for BOTH: the
# watchdog clock closes a slot after three failed ticks, so one lost slot leaves the next beat at
# least 7200 s after the last; the page threshold is period + grace = 10800 s, and detection is the
# old window (27 h luks-monitor, 24 h cost-capture) plus about 2-3 h.
#
# paused = true forever-until-armed (like the other born-paused siblings; registry_disk_prd is paused=false): Better Stack
# starts expecting pings at creation, so an unfed unpaused heartbeat pages falsely. Arming is
# owner-gated: after at least two consecutive feeder runs report qualifying_row_heartbeat_paused for
# the target, the owner arms it through the runbook section "Arming the dead-man heartbeats (#11631)"
# (workspaces-luks-cutover-6604.md, anchor #arming-the-dead-man-heartbeats-11631) and a
# record PR drops the heartbeat-manifest.ts `arming_pending` declaration. No doppler_secret: the
# feeder resolves the ping URL through the read-only API by exact name.
resource "betteruptime_heartbeat" "luks_monitor_host_timer" {
  name   = "soleur-luks-monitor-host-timer-prd"
  period = 3600
  grace  = 7200
  # #11068 — push armed, parity with the inngest_server_probe sibling above; revert to `push = false` if the apply refuses it.
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band by the owner after observed beats (#11631); a later apply MUST NOT revert
    # the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

resource "betteruptime_heartbeat" "claude_cost_capture" {
  name   = "soleur-claude-cost-capture-prd"
  period = 3600
  grace  = 7200
  # #11068 — push armed, parity with the inngest_server_probe sibling above; revert to `push = false` if the apply refuses it.
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band by the owner after observed beats (#11631); a later apply MUST NOT revert
    # the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

# #12230 (window ledger c1, ADR-282 ruling D12 + CTO ruling 2026-11-07): the key-continuity
# probe's dead-man. The measured d-probe showed every alert-form window refused
# (2592000/604800/97200 -> 422; 900 -> 201), so this is the heartbeat form the ruling
# chose: fed from the Logs archive by scripts/deadman-heartbeat-feeder.sh
# (target inngest-luks-key-probe, window 93600 s, measured rows only), born paused and
# armed by the owner after two consecutive qualifying_row_heartbeat_paused observations
# — the count-variable form's owner-act arming, which is also c1's recorded re-arm step.
# It is NOT live coverage until the owner unpauses it post-promotion (#11266).
resource "betteruptime_heartbeat" "inngest_luks_key_probe_deadman" {
  name      = "soleur-inngest-luks-key-probe-deadman-prd"
  period    = 3600
  grace     = 7200
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band by the owner after observed qualifying rows; a later apply
    # MUST NOT revert the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

# ── Better Stack alert recipient ops@jikigai.com (vendor-managed) ─────────────
#
# FORGOTTEN, NOT DESTROYED (2026-11-16). ops@jikigai.com is now the org's sole Admin, set
# through the Better Stack web app; the account owner was moved to Billing admin, so only one
# Responder seat is used. ops@ forwards to the Soleur inbox. BetterStackHQ/better-uptime
# manages NON-ADMIN members only, and its Delete calls DELETE /api/v2/team-members?email=… —
# deleting the resource block WITHOUT this removed block would delete the org's only Admin.
# ops@'s Admin membership is drift outside IaC, recorded only by the vendor. No Terraform root
# in this repo may declare a betteruptime_team_member again (FIX B (a) in
# terraform-target-parity.test.ts pins that across every tracked .tf/.tf.json).
# DO NOT `git revert` this change: a revert also deletes that test, and once the forget has
# applied the restored `role = "responder"` resource would plan a CREATE against the Admin's
# email. To manage a member again, start from an `import` block and a fresh review.
#
# Under -target a removed block is planned only when its address is targeted, so keep
# `-target=betteruptime_team_member.ops` in the apply job's saved plan. Once the forget has
# applied, both are inert tombstones (the inngest-host.tf #8754 precedent keeps them).
removed {
  from = betteruptime_team_member.ops

  lifecycle {
    destroy = false
  }
}

# ── Cloudflare zone-level origin-5xx notification policy: NOT shipped ──────
#
# PR #4003 originally declared a `cloudflare_notification_policy` with
# alert_type = "http_alert_origin_error" to catch CF-526-class origin cert
# outages at the edge. Three apply attempts produced three different errors:
#   1. PR #4003 — no filters block → API error 17103 (filters required).
#   2. PR #4015 — filters.zones only → 17103 again (zones alone insufficient).
#   3. PR #4018 — filters.zones + filters.slo → API error 17200: "account is
#      not entitled to create policies for the alert type".
#
# Resolution: none of the http_alert_* types
# (http_alert_origin_error / http_alert_edge_error / advanced_http_alert_error)
# are in the account's available_alerts list. They are Enterprise-tier
# features and the soleur account does not have them. Confirmed via:
#   GET /accounts/{cf_account_id}/alerting/v3/available_alerts
#
# The post-mortem scenario this policy was meant to alert on — 526 origin
# cert validation failures — is already covered by (Better Stack only since
# ADR-328 removed the Sentry marketing monitors):
#   - `betteruptime_monitor.soleur_apex` (3-min multi-region)
#   - `betteruptime_monitor.soleur_www_redirect` (a 526 is not the expected 301)
#   - `betteruptime_monitor.soleur_changelog_deep` (3-min, deep path)
# A 526 either fails the TLS handshake or returns a 5xx — both fire the
# uptime monitors. The CF-native policy was belt-and-suspenders, not load-bearing.
#
# Operator follow-up: if/when the CF plan is upgraded to a tier that includes
# http_alert_origin_error, re-introduce this resource with the v4 syntax
#   filters { zones = [var.cf_zone_id]; slo = ["99.9"] }
# documented in PR #4018 before deletion.

# #12007 - per-host dead-man heartbeats for the periodic SOLEUR_HOST_KERNEL marker (web-1, web-2, inngest, registry).
# ROUTING: arming re-routes these 4 to per-host Sentry cron monitors; decision and must-dos on #12386.
# Each is fed hourly by scripts/deadman-heartbeat-feeder.sh (targets host-kernel-<role>) ONLY while that host's own
# valid marker row exists inside a literal 36 h window (129600 s, hot UNION archive); with none the beat is withheld, so
# the heartbeat times out and pages. Worst case from a dead emitter to a page is about 40 h (36 h + the hourly feeder +
# period 3600 + grace 7200), inside the 48 h bound after which host-state.sh stops calling a kernel `observed`. A native
# logs alert cannot do this: newly created alerts with a query_period above 900 s have been refused with a 422 (the repo
# sentinel logs-alert-query-period-ceiling.test.sh enforces 900 s), so one is blind to rows this sparse (incident 1023423999).
#
# paused = true until the owner arms them (#12386): the emitter is delivered to running hosts only by held steps, and the
# four names are not in the feeder workflow loop yet, so an unpaused heartbeat would page falsely. ignore_changes =
# [paused] so a later apply never reverts the owner's unpause. No doppler_secret: the feeder resolves the ping URL
# through the read-only API by exact name. policy_id is gated on var.betterstack_paid_tier exactly as the luks sibling.
#
# REGISTRY: this PR ships NO registry emitter. The host_kernel_registry heartbeat below stays PAUSED, and the registry emitter is a separate owner-approved
# follow-up PR (#12386): merging a change to cloud-init-registry.yml auto-fires registry-host-replace-dispatch.yml, which REPLACES the production registry host,
# so that PR is the owner's decision, not a side effect of this one. Arming (unpausing) host-kernel-registry before that PR has shipped and the replaced host
# has emitted would page falsely, because no registry row can exist until then.
resource "betteruptime_heartbeat" "host_kernel_web_1" {
  name      = "soleur-host-kernel-web-1-prd"
  period    = 3600
  grace     = 7200
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band by the owner after observed qualifying rows (#12386); a later apply
    # MUST NOT revert the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

resource "betteruptime_heartbeat" "host_kernel_web_2" {
  name      = "soleur-host-kernel-web-2-prd"
  period    = 3600
  grace     = 7200
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band by the owner after observed qualifying rows (#12386); a later apply
    # MUST NOT revert the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

resource "betteruptime_heartbeat" "host_kernel_inngest" {
  name      = "soleur-host-kernel-inngest-prd"
  period    = 3600
  grace     = 7200
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band by the owner after observed qualifying rows (#12386); a later apply
    # MUST NOT revert the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

# PAUSED, and it must stay paused until the registry emitter ships: that emitter is a separate owner-approved follow-up PR (#12386) because its merge triggers
# the registry host replace (registry-host-replace-dispatch.yml). No registry row exists before it, so unpausing this earlier would page falsely.
resource "betteruptime_heartbeat" "host_kernel_registry" {
  name      = "soleur-host-kernel-registry-prd"
  period    = 3600
  grace     = 7200
  call      = false
  sms       = false
  email     = true
  push      = true
  team_wait = 0
  team_name = "Your team"
  policy_id = var.betterstack_paid_tier ? betteruptime_policy.uptime[0].id : null
  paused    = true

  lifecycle {
    # Armed out-of-band by the owner after observed qualifying rows (#12386); a later apply
    # MUST NOT revert the unpause (mirrors every sibling heartbeat).
    ignore_changes = [paused]
  }
}

# #13113 (ADR-327): the dedicated bastion's own liveness beat. bastion-heartbeat.timer on the host pings
# it every 60 s, and sends <url>/fail with a reason when the egress allowlist refresh is stale. Declared
# here and not in bastion.tf, which must hold exactly tests/scripts/lib/bastion-resources.txt.
#
# Created paused by the per-merge apply, before any bastion replace bakes its URL into user_data. It is
# NOT on the per-merge arm list (arm-heartbeats.sh): the feeder reaches the host only through the
# owner-authorized bastion-host-replace, so an arm line would wait, roll back and fail every merge until
# then. Armed 2026-12-02 (heartbeat-manifest.ts, the bastion row).
#
# grace 480 (#12867) covers one 5-minute egress refresh plus the timer's default 60 s slack (360 s), in
# which the vendor's address can leave the allow set; silence pages about 9 minutes (60 + 480 s) after the
# last beat. Boot-verify, not this page, decides a replace; replace run 47296484060 on the #13157 template
# took 187 s from apply start to READY. It was 1200 while the refresh ran every 15 minutes: a template whose
# refresh + 60 s is not below grace needs grace raised first (bastion-host.md, "Rolling the template back").
resource "betteruptime_heartbeat" "bastion" {
  name      = "soleur-bastion-prd"
  period    = 60
  grace     = 480
  call      = false
  sms       = false
  email     = true
  push      = false
  team_wait = 0
  # Literal name of the only team in this Better Stack workplace (case-sensitive provider lookup).
  team_name  = "Your team"
  policy_id  = var.betterstack_paid_tier ? betteruptime_policy.inngest[0].id : null
  paused     = true
  sort_index = 0

  lifecycle {
    # The owner's live unpause MUST NOT be reverted by subsequent applies.
    ignore_changes = [paused]
  }
}
