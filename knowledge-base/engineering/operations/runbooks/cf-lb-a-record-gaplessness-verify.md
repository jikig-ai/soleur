---
category: infrastructure
tags: [cloudflare, load-balancer, dns, gaplessness, multi-host, ga, adr-068]
date: 2026-07-03
---

# Cloudflare A-record → Load Balancer gaplessness verification — ADR-068 §(b)

Operator runbook to **verify, before the multi-host GA maintenance window**, that putting a
**Cloudflare Load Balancer** in front of the live web origin is zero-downtime. ADR-068 §(b)
records this gaplessness as an **UNVERIFIED Cloudflare-behavior claim** and prescribes the
remedy verbatim:

> *"verify against CF docs + a staging convert before the GA window."*

This runbook is that verification. **Verdict: GAPLESS-ONLY-IF** — the swap is neither
intrinsically gapless nor intrinsically gapped; the outcome is decided entirely by *how the
Terraform is written*. A naive "delete A record, create LB" replace **has a gap**; an
**overlay-add** (retain the A record, add the LB on top) is **gapless**. The four Verdict
conditions and the concrete sequence are below.

> **Reference schemes used in this runbook** (kept distinct so cross-references are
> unambiguous during a live cutover):
>
> - **Verdict conditions 1–4** — the GO/NO-GO gate (§ Verdict): 1 subscription, 2 overlay,
>   3 fallback pool, 4 firewall.
> - **HARD BLOCKERS B1–B3** — the design requirements (§ HARD BLOCKERS): B1 fallback pool,
>   B2 structural drain, B3 relay-is-safety.
> - **Part 1 rows A–F** — the static-verification table.
>
> Crosswalk for the load-bearing knob: **B1 = Verdict condition 3 = Part 1 row D** (the
> fallback pool). These three labels all name the same requirement.

**No SSH.** All verification is read from the Cloudflare API/dashboard and an operator
`curl` loop from a laptop, per `hr-no-ssh-fallback-in-runbooks`. You never SSH a host to
confirm continuity — you observe the hostname's HTTP answer from outside.

> **Verified via Cloudflare docs + read-only DNS/zone API + repo source (2026-07-03).** Items
> that could **not** be verified are called out explicitly under "Still unverified" — do not
> treat them as cleared.

---

## Live facts (read-only, established 2026-07-03)

| Fact | Value |
|---|---|
| Web hostname | **`app.soleur.ai`** (apex/`www` are GitHub Pages — out of scope) |
| Current record | **A**, content `135.181.45.178` (Hetzner web-1), **proxied=true**, TTL=1 (auto), id `f45920a35b3c184b3a70196cded45889` |
| Public resolution | `104.21.7.210` / `172.67.188.7` (Cloudflare anycast — origin IP hidden), answer TTL 299s |
| `/health` at edge | HTTP **200**, body keys `status, version, build_sha, supabase, sentry, uptime, memory` |
| Zone plan | **Free Website** — Load Balancing is a **separately-billed add-on** (Verdict condition 1) |

---

## The claim under test

Fronting `app.soleur.ai` (currently `cloudflare_record.app` → web-1) with a Cloudflare Load
Balancer (v4 provider — the repo pins `cloudflare ~> 4.0`, **not** v5) **serves
continuously** — no NXDOMAIN, no empty answer, no 5xx window — for real user traffic.

### Why this is dangerous enough to gate

`cloudflare_record.app` is the **sole** origin for live traffic. web-1 is the only host in
rotation; a resolution gap on `app.soleur.ai` is a **full-site outage**, not a degraded one.

### The finding that flips the assumption — coexistence

A Load Balancer and a regular proxied A record **can coexist on the same hostname**.
Cloudflare: *"the LB record takes precedence when it is more or equally specific"* (same
hostname ⇒ LB wins while active), and the plain record *"will be served [when] a load
balancer is disabled."* So the correct cutover is an **in-place overlay ADD**, not a
destructive replace — and the retained A record becomes an automatic fallback for a disabled
LB.

> **⚠️ This corrects ADR-068 §(b) and the `dns.tf` comment.** Both currently frame the A→LB
> change as a **destroy+recreate of the live record** ("no `moved` block / stable import id on
> `cloudflare_record.app`"). That framing describes the **gapped** path. The **gapless** path
> does **not** migrate or destroy the record at all — it *keeps* `cloudflare_record.app` and
> adds a `cloudflare_load_balancer` on the same name, never modelling the two as a Terraform
> replace. The GA cutover PR must:
>
> 1. **retain** `cloudflare_record.app` (do not delete / convert it), and
> 2. rewrite the stale `dns.tf` comment (which still describes the *older* `for_each`
>    round-robin A-record design, itself superseded by the LB).
>
> **Decided (2026-07-03, PR #5968):** the overlay model is adopted — ADR-068 §(b) amended
> (correction b.1). The GA PR retains `cloudflare_record.app` and rewrites the `dns.tf` comment.

---

## Preconditions

- ADR-068 status `adopting`; you have read §(b) and §(c) (the hard invariant).
- Cloudflare access with **read** on the zone and **Load Balancing read** scope (the audit
  token used for the live facts above **lacked** LB scope — see "Still unverified").
- Write scoped to a **staging** hostname only for Part 2. Do **not** hold write on
  `cloudflare_record.app` during this runbook.
- You can run a `curl` loop from a network **outside** Cloudflare (operator laptop), so the
  observed answer is the real edge answer, not a same-host loopback.

---

## Part 1 — Static verification (resolved against CF docs + live zone)

| # | Question | Finding | Status |
|---|---|---|---|
| A | Can a proxied A record and an LB coexist on one hostname? | **Yes** — LB overrides while active; A record is the disabled-LB fallback. Cutover is an overlay ADD, not a replace. | ✅ verified (docs) |
| B | Replace ordering / the gap | Gap exists **only if** modelled destructively (destroy-record-first ⇒ authoritative-NXDOMAIN window, negatively cacheable). **Retain the record + add the LB** ⇒ no destroy, no gap. `create_before_destroy` is irrelevant (nothing is destroyed). | ✅ verified (docs) |
| C | Edge vs client caching | **Favors gapless.** Both current record and LB are **proxied**, so the public answer stays CF anycast; resolvers keep hitting the same edge. Only the edge's *internal* routing flips (proxy→origin ⇒ LB steering), propagating edge-wide in **seconds** (Quicksilver). **No client-side TTL wait.** The 299s TTL would matter only if grey-clouded — it is not. | ✅ verified (docs) |
| D | Cold-LB serve-while-unknown | **Real risk.** A monitored pool is "down" while health is still **unknown** (before the first probe, default interval 60s) ⇒ a bare LB would 5xx in that window. Neutralized **only** by a fallback pool: fallback-pool health is **not evaluated**, so it serves through the unknown window. **⇒ the fallback pool (`fallback_pool_id`) MUST = web-1 pool** (this is **B1** / Verdict condition 3). | ✅ verified (docs) |
| E | `/health` info-disclosure as the monitor target | LOW-MED. `/health` publicly exposes `version` + `build_sha` (CVE/commit matching) and `supabase`/`sentry`. A *reachability* monitor needs only the status code. **Already public today** (the LB does not worsen it), so **not a gaplessness blocker** — track a bodyless `/healthz` / `HEAD /` as hardening (natural to add alongside #5966). | ✅ verified |
| F | Monitor probe path & origin firewall | Health-check **monitors probe the origin IP:port DIRECTLY** (from every CF data center, UA `Cloudflare-Traffic-Manager/1.0`), **not** through the proxy. **VERIFIED (2026-07-03): no firewall change needed.** `apps/web-platform/infra/firewall.tf` already allowlists the **complete published Cloudflare IPv4/IPv6 ranges on ports 80/443** (the same ranges the proxy uses); CF's [Load Balancing FAQ](https://developers.cloudflare.com/load-balancing/troubleshooting/load-balancing-faq/) states monitors come from CF's network and origins must accept CF IP addresses — so LB monitors reach web-1 (and web-2) on 443 as-is. **Guardrail:** if a firewall change is ever needed, add only published CF CIDRs — never `0.0.0.0/0` or a host-wide port open. | ✅ verified (source + docs) |

---

## Part 2 — Staging convert (empirical continuity + de-risk the one assumed step)

> **Machinery (2026-10-30, #11181 F3):** the convert now runs through dedicated
> dispatch arms of `.github/workflows/cf-lb-overlay.yml` against the throwaway
> Terraform root `apps/web-platform/infra/lb-staging/` — `staging-record` →
> `staging-overlay` (runs the continuity loop in-runner and grades it) →
> `staging-teardown`, then `ga-overlay` after a GO verdict. The manual steps below
> remain the design reference for what each arm does; run the arms, not the manual
> path. Each dispatch needs fresh, named operator authorization plus its `confirm`
> typo-guard literal (`CONVERT-LB-STAGING` / `TEARDOWN-LB-STAGING` /
> `APPLY-GA-LB-OVERLAY`).
>
> **Refused since 2026-11-29 (#12983):** the three staging arms stop at `lb_enabled_gate`. The purchase
> is 2 endpoints and the GA pool uses both, and the `lb-staging` state may hold entries of the old zone.
> Part 2 stays as the record of the 2026-10-30 convert; running it again needs a bought endpoint and a
> decision on that root.

Docs say the overlay is gapless, but the **Terraform provider's** exact behavior when a
`cloudflare_load_balancer` is created while a same-name `cloudflare_dns_record` is *retained*
is **assumed, not verified** (see "Still unverified"). Part 2 de-risks precisely that on a
**throwaway hostname**, so a mistake cannot touch `app.soleur.ai`.

1. Create a staging proxied A record (e.g. `lb-staging.soleur.ai`) → web-1's IP, mirroring
   `cloudflare_record.app`. Let it settle.
2. Start a **continuity probe** from the operator laptop (outside Cloudflare) that records
   HTTP status + a millisecond timestamp each tick, so any gap is visible:

   ```bash
   # Assumes GNU coreutils (date +%N for ms). On macOS use `gdate` (brew install coreutils).
   while true; do
     printf '%s ' "$(date +%s%3N)"
     curl -s -o /dev/null -w '%{http_code}\n' --max-time 2 https://lb-staging.soleur.ai/health \
       || echo "CURL_FAIL"
     sleep 0.2
   done | tee /tmp/lb-staging-continuity.log
   ```

3. With the loop running, apply the **overlay-add** on the staging hostname using the **exact**
   v4 resource shapes the GA PR will use (Part 3): **retain** the `lb-staging` A record and
   **add** `cloudflare_load_balancer_monitor` + `_pool` + `cloudflare_load_balancer` (origin =
   web-1 weight 1, `fallback_pool_id` = that pool). Do **not** model the record and LB as a replace.
4. Stop the loop after the apply settles. Inspect `/tmp/lb-staging-continuity.log`:
   - **Zero** non-200 / `CURL_FAIL` ticks → gapless at 200 ms resolution. ✅
   - Any gap → count consecutive failures × 200 ms ≈ the outage window → decides GO / NO-GO.
5. Tear down the staging LB + record; confirm (read-only list) the zone is clean.

> If 200 ms sampling is too coarse to trust "gapless," tighten to `sleep 0.05` or run two
> offset loops. Record the actual sampling resolution with the verdict — do not claim "gapless"
> beyond what you measured.

---

## Part 3 — Monitor & steering design (from the platform-strategist pressure-test)

The GA LB monitor MUST be **reachability-only** and MUST NOT parse the response body.
**Verified (source):** `apps/web-platform/server/index.ts` returns HTTP **200
unconditionally** — Supabase state is body-only (`supabase: "connected"|"error"`), never the
status code. Both hosts share one Supabase, so a body-coupled monitor would mark **both**
origins down on a DB blip and eject the sole live origin → full ingress outage (ADR-068 §(b)).

> **v4 provider key names (the repo pins `cloudflare ~> 4.0`).** The load-balancer keys are
> `default_pool_ids` and `fallback_pool_id`. Cloudflare provider **v5 renamed** these to
> `default_pools` / `fallback_pool` — do NOT use the v5 names here; they fail `terraform
> validate` on v4. Likewise `check_regions` is a **pool** attribute in v4 (not a monitor one).

```hcl
resource "cloudflare_load_balancer_monitor" "web" {
  account_id       = var.cf_account_id
  type             = "https"
  method           = "GET"          # or HEAD against a bodyless /healthz (Part 1 row E hardening)
  path             = "/health"      # liveness today; see C1 / #5966 below
  expected_codes   = "2xx"          # reachability-only — do NOT set expected_body*
  interval         = 60             # T1
  timeout          = 5              # T1
  retries          = 2              # T1
  consecutive_down = 2              # T1 — 2 consecutive fails before "down" (absorbs a flap)
  consecutive_up   = 1              # T1 — recover on first success
}
# * If expected_body is EVER set, match an always-present substring like "status":"ok".
#   Matching "supabase":"connected" reintroduces the DB-coupling ADR-068 §(b) forbids.

resource "cloudflare_load_balancer_pool" "web_1" {
  account_id     = var.cf_account_id
  name           = "web-1-pool"
  monitor        = cloudflare_load_balancer_monitor.web.id
  check_regions  = ["WEU"]          # T1 — v4: check_regions lives on the POOL; pin near Hetzner
  origins {
    name    = "web-1"
    address = hcloud_server.web["web-1"].ipv4_address  # web-1 IPv4 (see Live facts)
    weight  = 1
  }
}

resource "cloudflare_load_balancer" "app" {
  zone_id          = var.cf_zone_id
  name             = "app.soleur.ai"
  default_pool_ids = [cloudflare_load_balancer_pool.web_1.id]  # v4 key. web-2 pool ABSENT pre-GA (B2)
  fallback_pool_id = cloudflare_load_balancer_pool.web_1.id    # v4 key. B1 — CRITICAL
  steering_policy  = "off"                                     # T2 — failover-by-order while one live origin
  proxied          = true
  # session_affinity = "cookie"  # B3 — enable only AT/AFTER GA as defense-in-depth, never as "safety"
}
# NOTE: cloudflare_record.app is RETAINED (overlay), NOT part of this change. Do not replace it.
```

### HARD BLOCKERS (both pressure-tests converged)

- **B1 (= Verdict condition 3 = Part 1 row D) — the fallback pool (`fallback_pool_id`) MUST be
  the web-1 pool. The single most load-bearing knob (both agents, independently).** This is
  ADR-068 §(b) **correction b.2**. There is only one healthy origin and no second pool to fail
  over to. CF does **not** evaluate a fallback pool's health, so any transient probe miss on
  web-1 (GC pause, Supabase-induced event-loop latency spike, one bad probe region) would
  otherwise mark the only pool down and — with no fallback — return **530 / HTTP 1016 to every
  user**, a total outage *caused by the probe layer*, strictly worse than today's bare A record.
  A `fallback_pool_id` of the web-1 pool keeps web-1 serving even while its own monitor reports
  down, and **also closes the cold-LB unknown-health window (Part 1 row D)** — no separate
  serve-while-unknown flag needed. Without B1 the LB is a net availability **regression**.

- **B2 — Drain web-2 structurally (omit its pool from `default_pool_ids`), NOT `weight = 0`.**
  ⚠️ **Refines ADR-068 §(b)** (which prescribes `weight = 0`) — this is **correction b.3**. The
  ADR is right as a *v4-vs-v5 syntax* choice (v4 has no `endpoint_drain_duration`), but
  `weight = 0` is a **soft** signal: a session-affinity cookie overrides it (would pin a user
  onto weight-0 web-2), and weight lives inside `random_steering`/`origin_steering` blocks a
  refactor can silently drop. Keeping the web-2 pool **absent from `default_pool_ids`** (the HCL
  above declares no web-2 pool at all pre-GA; equivalently `enabled = false` once that pool
  exists) makes the "no live weight to web-2" **hard invariant** a *schema fact*. Reserve
  `weight` for post-GA traffic-proportioning.
  **Decided (2026-07-03, PR #5968):** structural drain adopted — ADR-068 §(b) amended.

- **B3 — The owner-side router relay (invariant item 3) is the correctness mechanism; LB
  session-affinity is ONLY defense-in-depth and must not be mistaken for cross-host safety.** CF
  affinity pins a user to an *arbitrary*, non-workspace-aware origin; worse, affinity **failover
  re-pins to another healthy origin**, so on a web-1 blip it would move a user whose `/workspaces`
  is on web-1 onto bare web-2 — a "workspace vanished" event. Until the relay is active AND
  git-data is cut over, the only safe state is B2 (web-2 gets **zero** user traffic). At/after GA,
  use `session_affinity = "cookie"` (never `ip` — CGNAT/mobile/corporate-egress flip hosts),
  `session_affinity_ttl` ≈ a working session (1800–3600 s), as defense-in-depth only.

### C1 / deep-readiness (#5966) — TWO monitor tiers, not one repointed monitor

`/health` is a **liveness lie** for a bare host (returns 200 with empty `/workspaces`, #5966).
Do **not** repoint the *live* monitor at deep-readiness — it checks Supabase / the mount, which
would reintroduce the "DB blip ejects the sole origin" failure. CF's per-pool monitor model
supports the clean split:

1. **Public reachability monitor** (T1) on the **web-1 pool** — DB-decoupled, never ejected.
2. **Deep-readiness (#5966) as the drain/undrain *gate* consulted by tooling** — before web-2's
   pool is ever added, the cutover tooling curls deep-readiness and refuses to undrain if not
   ready. web-2 is gated *into* the pool by readiness, not judged healthy *after* it serves.
3. **Post-cutover:** give the **web-2 pool its own monitor at deep-readiness** (per-pool monitors
   let hosts differ), optionally `monitoring_only` first to observe before it gates routing.

---

## Concrete gapless cutover sequence (for the GA PR)

1. **Confirm the Load Balancing subscription** (Verdict condition 1). It is bought before the apply.
2. **Retain** `cloudflare_record.app` (proxied A → web-1). Do **not** delete it or model it as a
   replace.
3. Create the **monitor** (Part 3; reachability-only, ideally a bodyless path per Part 1 row E).
4. Create the **web-1 pool** (origin = web-1 weight 1; monitor + `check_regions` attached). web-2
   pool drained structurally (B2) — absent from `default_pool_ids` until GA.
5. Create the **load balancer**: `name = app.soleur.ai`, `default_pool_ids = [web-1 pool]`,
   **`fallback_pool_id = web-1 pool`** (B1), `proxied = true`. On create it overlays and overrides
   the A record; the fallback pool covers the unknown-health cold window; the first probe (≤~60s)
   then confirms healthy and normal steering resumes.
6. Confirm `curl -sI https://app.soleur.ai/health` stays 200 throughout.
7. Leave the A record in place as the disabled-LB fallback (or remove it later once proven).

---

## Verdict & decision gate

**GAPLESS-ONLY-IF** all four Verdict conditions hold; otherwise NO-GO on the naive path:

1. **[bought 2026-11-29, #12983] Load Balancing subscription.** Basic, on the Soleur account: 2
   endpoints, 60-second checks, 1 region, steering disabled; read back in the dashboard as active,
   renewing 2026-12-18. It is a purchase of its own: creating a load balancer does not provision it.
   The charged amount is unconfirmed until the invoice (`knowledge-base/operations/expenses.md`).
2. **[BLOCKER — model correctly] Overlay, not replace.** Retain `cloudflare_record.app`; add the
   LB. A destructive replace reintroduces the NXDOMAIN gap.
3. **[BLOCKER — configure] `fallback_pool_id` = web-1 pool** (B1). Without it, the cold-LB
   unknown-health window returns 5xx/530.
4. **[VERIFIED] Hetzner origin firewall.** `firewall.tf` already allowlists the published CF
   IPv4/IPv6 ranges on 80/443; LB monitors probe from CF data centers within those ranges → they
   reach web-1/web-2 on 443 with **no firewall change** (Part 1 row F).

- **GO** once 1–4 are satisfied **and** Part 2's staging convert shows zero gap at the stated
  sampling resolution → the GA PR may perform the overlay-add in the window.
- **NO-GO** if Part 2 shows a measurable window → do not run the swap; redesign / bounded
  maintenance banner, and re-verify.

### Instant-abort lever (during the real GA window)

1. **Seconds — abort button:** dashboard/API **disable the offending pool**, or toggle the LB
   `enabled = false` / set `default_pool_ids` to web-1 only. One API call, propagates in seconds.
   (With the A record retained per the overlay model, a disabled LB **automatically falls back to
   the A record** → web-1 keeps serving.)
2. **Seconds — pre-staged bypass (PROXIED-ONLY):** optionally keep a standby
   `origin-web-1.soleur.ai` record that is **also `proxied = true` (orange-cloud)**, out of the
   LB; the revert repoints `app` back to it. ⚠️ It **MUST** be proxied — a grey-cloud/DNS-only
   origin record would publish the origin IP in authoritative public DNS **and** be dropped by
   the CF-only 443 firewall (insecure *and* non-functional). This lever is largely **redundant**:
   lever #1 (disable LB → falls back to the retained proxied `cloudflare_record.app`) already
   covers abort without exposing the origin. Prefer lever #1.
3. **Do NOT use as the abort:** `terraform destroy` / flipping `cf_load_balancing_enabled` —
   code-speed, risks the DNS record mid-destroy. Terraform is the **cleanup** path *after* the
   incident, never during.

---

## Still unverified (do NOT record as verified)

- **The charged amount of the LB subscription** — bought 2026-11-29 and read back as active, but no
  invoice has been read: whether the first period to 2026-12-18 was prorated or taxed is unknown.
- **Live absence of any existing LB / pool / monitor** at the CF edge — LB endpoints returned
  auth error 10000 (audit token lacked LB read scope). The "greenfield, no LB Terraform" ground
  truth is trusted but not independently confirmed at the edge.
- **Terraform provider behavior** creating `cloudflare_load_balancer` while a same-name
  `cloudflare_dns_record` is retained — coexistence/overlay is confirmed for the dashboard/API
  via docs, but the TF-path equivalence is **assumed**. Part 2 exists to confirm it empirically.

*(Resolved since first draft: the Hetzner firewall / CF prober-range question — Part 1 row F,
Verdict condition 4 — is now VERIFIED against `firewall.tf` + CF docs, no change needed.)*

---

## Expense

Recorded in `knowledge-base/operations/expenses.md` as **Cloudflare Load Balancing** (~$5/mo
base: 2 origins web-1+web-2 + 1 pool + 500k DNS queries; +$5/additional origin, then $0.50 per 500k
queries with no cap), status `active`: bought 2026-11-29 on the Soleur account (#12983). Billing runs
from the purchase, not from the create. A third endpoint is a new purchase, and the gates refuse it.

---

## References

- **Design:** ADR-068 §(b) Amendment (2026-07-03, #5887 blue-green ingress) —
  `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`
- **Plan:** `knowledge-base/project/plans/archive/20261013-041741-2026-07-03-feat-multi-host-blue-green-ingress-prereqs-plan.md`
- **Deep-readiness prerequisite (C1):** #5966
- **Expense ledger:** `knowledge-base/operations/expenses.md` (Cloudflare Load Balancing row)
- **Related cutover runbooks:** `git-data-luks-cutover-5274.md` (§ Multi-host DNS rewire),
  moved-block wedge cutover (PR #5946)
- **Code:** `apps/web-platform/infra/dns.tf` (`cloudflare_record.app`),
  `apps/web-platform/infra/firewall.tf` (80/443 gated to published CF ranges),
  `apps/web-platform/infra/main.tf` (provider pin `cloudflare ~> 4.0`),
  `apps/web-platform/server/index.ts` (`/health` always-200), `server/health.ts`
- **Cloudflare docs:** [LB & DNS records](https://developers.cloudflare.com/load-balancing/load-balancers/dns-records/),
  [health details](https://developers.cloudflare.com/load-balancing/understand-basics/health-details/),
  [Load Balancing FAQ (monitor source IPs)](https://developers.cloudflare.com/load-balancing/troubleshooting/load-balancing-faq/),
  [v4→v5 migration (key renames)](https://developers.cloudflare.com/terraform/schema-changes/), [monitors](https://developers.cloudflare.com/load-balancing/monitors/)

## GA update arms (2026-11-01, #6027 continuation)

Two new purpose-scoped dispatch arms of `cf-lb-overlay.yml` cover UPDATE semantics on the live GA trio — `ga-overlay` creates, and updates the pool only beside the load balancer's own create (a partial apply finished after web-2 came back on a new address).

- `arm=ga-monitor-fix` — confirm `FIX-GA-LB-MONITOR`. Updates `cloudflare_load_balancer_monitor.web` only; grader `cf_lb_gate_ga_monitor_update` pins the after-state to `{type:http, port:80, path:/health, expected_codes:200}` (the https/:443 create shape probed a port nothing listens on and reported every origin permanently down, hidden by the B1 self-fallback). Post-apply asserts every pool origin reports `healthy:true` one monitor interval later. Deployable immediately — needs no flip authorization.
- `arm=ga-pool-update -f mode=drain` — confirm `UPDATE-GA-LB-POOL`. Updates the GA pool + LB + `cloudflare_notification_policy.web_lb_health`; grader `cf_lb_gate_ga_pool_update` confines changes to that set, resolves every origin address from the plan's `hcloud_server.web[*]` no-op entries (never a literal), and pins web-2's after-weight to `0` (the arm passes an explicit `-var=web2_lb_weight=0`, so it holds whatever the default says).
- `arm=ga-pool-update -f mode=serve` — grades web-2 at weight 1 and applies it. The pool counts as graded whether the plan carries it as the 0→1 update or, once web-2 already serves (live {web-1:1, web-2:1}), as a plain no-op: the grader normalises a provably plain no-op pool entry into an update in a private copy beside the plan file and applies the same pins, and it refuses a plan with no pool entry. The job runs `lb-weight-gate-with-marker.sh` (the §(c) gate chain) and the relay evidence step fail-closed BEFORE plan, so a serve dispatch against live {1,1} is a re-proof ending in a no-op apply and the 90-sample continuity check, not a state change. The original 0→1 flip required the window sequence per #6027 (weight flip → drain → `ignore_changes` removal → drained-host reboot).

### Before dispatching `mode=serve`: the evidence the `relay bind probe (serve only)` step reads (#12167)

The step runs after the §(c) gate chain and before the plan, and refuses (exit 1, nothing planned) unless ALL THREE hold, each read from Better Stack by structured fields (never a whole-row text match): (1) web-2's own `relay_probe proxy_state=listening addr=0.0.0.0 port=8443` line, at least 2 rows in the last 180 s (`CONTAINER_NAME = soleur-web-platform`, `host_name = soleur-web-2`); (2) web-1's newest `relay_peer_probe peer=<web-2 ip> result=ok` in the last 24 h (`SYSLOG_IDENTIFIER = ci-deploy`, `host_name = soleur-web-platform`) read over the hot window AND the S3 archive (the row is written once per deploy, so it is usually older than the ~40-minute hot window; a `remote()`-only read reported `RED reason=peer_rows_none` while `result=ok` rows existed hours back, run 42457219868); (3) the reverse: web-2's newest `relay_peer_probe peer=<web-1 ip> result=ok` in the last 24 h (`host_name = soleur-web-2`), read the same way (hot plus archive). Both private addresses come from Terraform state. A refusal names its direction (`dir=w1_to_w2` or `dir=w2_to_w1`).

**Accepted residual (structural):** web-1's probe is journaled at web-1's deploy BEFORE it fans the deploy out to web-2, so it exercises web-2's PREVIOUS container and cannot prove web-2's newest one. There is no SSH at serve time to close that. The fresh evidence is web-2's own 60 s line and the reverse probe written by web-2's own deploy. Practice: dispatch serve right after a release deploy, so all three rows describe the same build.

### Before dispatching mode=serve: the soak floor and the per-instance grader (#12849)

Two serve preconditions run before the plan, and both must pass. The §(c) gate chain enforces each LUKS soak (`git_data`, `workspaces_luks`) for at least 3 days: `SOAK_FLOOR_DAYS` in `lb-weight-gate.sh` is a floor, and a configured `GIT_DATA_LUKS_SOAK_DAYS` or `WORKSPACES_LUKS_SOAK_DAYS` may only lengthen it. The next step, `per-instance soak grader (serve only)`, runs the #6931 grader (`scripts/followthroughs/web2-luks-live-6931.sh`) for web-2 with the boot_id join on (`W2L_REQUIRE_BOOT_JOIN=1`) and refuses on any verdict other than PASS (NOTHING planned, NOTHING applied). A verdict counts only when the grader's exit code and its first line agree.

**A refused serve changes no weight and never drains.** If web-2 is already serving (live weight 1) when a serve refuses, it keeps serving: dispatch the drain if the refusal says web-2 should not serve (`FAIL`, a boot_id mismatch, a replace remedy). The drain is an Operator-authorizes dispatch; every input below is required:

```bash
gh workflow run cf-lb-overlay.yml --ref main -f arm=ga-pool-update -f mode=drain -f confirm=UPDATE-GA-LB-POOL -f reason="<why, e.g. serve refused FAIL run <id>>"
```

 Never restore or keep the weight by a full-root apply while a serve refuses: it takes the `web2_lb_weight` default outside both checks (see "The `web2_lb_weight` default follows live" below). For a below-floor refusal, deleting the Doppler value (#12933) is the only sanctioned route.

**Drain during a running serve.** The job holds the `terraform-apply-web-platform-host` concurrency group (`cancel-in-progress: false`), and GitHub keeps one pending run per group. To drain fast, cancel the in-flight serve first, then dispatch the drain, and dispatch nothing else to the group until the drain has run (a later dispatch replaces the queued one).

**Check before dispatching (read-only, Better Stack reads only).** The grader runs locally with the environment the serve step gives it (`env -i`, a fixed `PATH`, a fresh `HOME`, only the three Better Stack read values), so the caller's `~/.jq`, `PATH` and the rest of `prd_terraform` cannot change or reach it. The launching shell unsets the bash startup variables (as the serve step does, R4) and `--preserve-env` keeps a Doppler `PATH` or `TMPDIR` from overriding yours:

```bash
doppler run --preserve-env -p soleur -c prd_terraform -- env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u PS4 bash -c 'h="$(mktemp -d)"; env -i PATH=/usr/bin:/bin HOME="$h" TMPDIR="${TMPDIR:-/tmp}" BETTERSTACK_QUERY_HOST="$BETTERSTACK_QUERY_HOST" BETTERSTACK_QUERY_USERNAME="$BETTERSTACK_QUERY_USERNAME" BETTERSTACK_QUERY_PASSWORD="$BETTERSTACK_QUERY_PASSWORD" SOLEUR_FT_EARLIEST= W2L_REQUIRE_BOOT_JOIN=1 bash scripts/followthroughs/web2-luks-live-6931.sh; rc=$?; rm -rf "$h"; exit "$rc"'
```

Its first line is the verdict the serve step would see. The gate's clock (`marker_at`) is known before dispatch only from the last evidence line.

Each step reports one kind of line, on stderr and in the step summary (inside a `text` fence under the step's heading):

- `SOLEUR_SOAK_EVIDENCE`, one line per soak kind the gate evaluated: `kind`, `host`, `soak_days` (`invalid` when the knob is not a plain integer from 1 to 999), `source` (`default` or `env`), `floor_days`, `marker_at` (rebuilt from the marker's epoch, or `none` / `unparseable`), `age_s`, `required_s`, `verdict` (`pass` or `fail`, lower case) and `sub_condition` (the refusing id, or `none`).
- `SOLEUR_INSTANCE_SOAK`, one line per serve dispatch that reached the grader step: `host`, `grader`, `rc` (the grader's exit code; `none` = the grader was not run; `interrupted` = a cancel, timeout or abort while it ran) and `verdict` (`PASS`, `FAIL`, `NOT_YET` or `CANNOT_ESTABLISH`, upper case). The next line, `grade_text=<the grader's first line>`, is the reason; it is in the log and in its own fence in the summary.

The exact grammar of each line is `SOAK_EV_RE` / `INSTANCE_EV_RE` in `scripts/lib/serve-soak-evidence.sh` (the one copy), recorded in the ADR-263 addendum of 2026-11-18. The refusing id of record is the `gate_fail sub_condition=<id>` line; the evidence line is a report, not the contract.

To read them: open the run's step summary, or `gh run view <id> --log` and look for the prefixes (the log prefixes each line with the job, step and timestamp). `bash scripts/serve-soak-evidence-last.sh` prints the newest completed `cf-lb-overlay.yml` run that carries them: `run= branch= sha= conclusion=`, then the soak lines, the first `gate_fail` line, the instance line and its `grade_text=` line. It skips runs still in progress or with no readable log (counted on stderr), exits 2 when no readable run carries evidence (the expected state until the first serve on this code), and 3 on a read fault.

**Two clocks.** The gate's soak runs from the marker: its earliest pass is `marker_at` + `required_s`. The grader's soak runs from the newest web-2 readiness row: it needs green probe rows on 3 distinct days after that row, no non-green row since, and the newest probe row on the readiness row's boot_id. Both must pass, so the later of the two sets the earliest serve.

Class: WAIT = retry later, no action; HOLD = an Operator-authorizes hold (an agent dispatches the named workflow after the go); AGENT = an agent can do it now; DEFECT = a code or wiring defect, do not re-dispatch.

| Refusal | Class | What to do |
|---|---|---|
| `*_soak_days_below_floor` | HOLD | Delete the Doppler `prd` value (#12933, Operator-authorizes). Until #12933, every serve refuses this way. |
| `*_soak_not_elapsed` | WAIT | Wait until `marker_at` + `required_s`. |
| `*_soak_days_invalid` | HOLD | The knob is not a plain integer from 1 to 999 (a leading zero, more than 3 digits, or text); the log prints `soak_days=invalid` on purpose. The operator reads the value (`doppler secrets get <KNOB> -p soleur -c prd --plain`, a secret read), then sets a plain integer from 3 to 999 or deletes it (Operator-authorizes). |
| refusing id `gate_not_run_<class>` | AGENT | The wrapper or Doppler failed before the gate ran (`marker_source_fail class=<class>`). Read the replayed stderr in the step log; a transport class (`names_rc_*`) is retried by re-dispatching; `bad_doppler_bin` is a DEFECT. |
| refusing id `none` | DEFECT | Neither a `gate_fail` nor a `marker_source_fail` line was captured; read the replayed stderr and file the defect. |
| `NOT_YET`, `grade_text` says "no GREEN web-2 readiness row" and web-2 is older than 90 days | HOLD | The readiness lookback is 90 days and the row is written once per instance: drain first if web-2 serves, replace the host (`web-host-replace.md`), wait for the 3-day soak (G12; #12938). |
| `NOT_YET`, `grade_text` names `luks_arm=`, a RED readiness reason other than the two below, or "are not one known boot" | HOLD | Waiting cannot repair it (the readiness row is written once per instance; the same instance never writes a second one): drain first if web-2 serves, then replace the host. |
| `NOT_YET`, `grade_text` names `ready_body_unparseable` | AGENT | A Better Stack read fault on the readiness row: retry now. |
| `NOT_YET`, `grade_text` names `ready_judge_error` | DEFECT | The readiness judge failed (a code defect); do not re-dispatch. |
| `NOT_YET`, `grade_text` says "did not answer" or "could not be parsed" | AGENT | A Better Stack read fault: retry now. |
| `NOT_YET` (a soak still running) | WAIT | Retry after 3 distinct green probe days. Still `NOT_YET` 4 days after readiness: telemetry dark; run the readiness-row and daily probe-row (`SYSLOG_IDENTIFIER = luks-monitor`, `host_name = soleur-web-2`) Better Stack queries in `web-host-replace.md` (`scripts/betterstack-query.sh`). |
| `FAIL` | HOLD | The instance's soak is spoiled: drain first if web-2 serves, read the non-green probe rows with the same `web-host-replace.md` queries, then replace the host (the repair). |
| `CANNOT_ESTABLISH` with rc 3 and a `CANNOT ESTABLISH:` grade_text | AGENT | Better Stack credentials or the shared helper are missing: check the step's three `BETTERSTACK_QUERY_*` bindings; the grade_text names the missing one. |
| `CANNOT_ESTABLISH` with `rc=interrupted` | AGENT | The run was cancelled, timed out or aborted while the grader ran: re-dispatch once. |
| `CANNOT_ESTABLISH` with `rc=none`, `::error::` "no scratch HOME could be created" | AGENT | The runner's `RUNNER_TEMP` was not writable: re-dispatch once; a second refusal is a DEFECT. |
| `CANNOT_ESTABLISH` with `rc=none`, any other `::error::` | DEFECT | The grader was not run: the gated host is not web-2 (until #12869). Do not re-dispatch. |
| `CANNOT_ESTABLISH` with an exit code and grade_text that disagree, rc 126, 127 or another code | DEFECT | Do not re-dispatch. |
| Anti-vacuity ("soak evidence ... missing or malformed", "malformed soak evidence line") | DEFECT | Do not re-dispatch. |

### The `web2_lb_weight` default follows live: drained now, 1 after a serve (#12983)

The rule, in one sentence: **the `web2_lb_weight` default is 0 (a fresh pool is drained); a serve ends with a PR that sets it to 1.** Between 2026-11-08 (#12363) and 2026-11-29 it was 1, because live web-2 served; the pool that served went with the account move, and the one created on the Soleur account starts drained (ADR-068 addendum 2026-11-29). What that means in practice:

- The scheduled full-root drift plan (`scheduled-terraform-drift.yml`, untargeted, detect-only, no `-var`) shows 4 load-balancer creates until the dispatches of "Fresh create on the Soleur account" have run, and no load-balancer address after them.
- The per-merge `apply-web-platform-infra.yml` plans hard `-target` lists that name no `cloudflare_load_balancer*` address, and no targeted resource references the pool, so it cannot touch the pool either way.
- `arm=ga-pool-update -f mode=drain` applies web-2 = 0 with an explicit `-var=web2_lb_weight=0`. At default 0 a drain is durable. It also writes the load balancer as committed, so it re-enables one that was disabled in the dashboard.
- `arm=ga-pool-update -f mode=serve` applies weight 1 behind its gate chain. **Finish it with a PR that sets the default to 1** together with the pins that encode 0. Until that PR merges, a full-root plan proposes `1 -> 0`: it fails safe (it drains), so read it as the reminder to land the PR. After it merges, the 2026-11-08 rules apply again: a drain is not durable until the default returns to 0, and any untargeted apply that creates or replaces `hcloud_server.web["web-2"]` or the pool passes `-var=web2_lb_weight=0`.
- `arm=ga-overlay` passes an explicit `-var=web2_lb_weight=0` whatever the default says, and `cf_lb_gate_ga` refuses any other shape. It cannot drain a live pool: it accepts a pool update only beside the load balancer's own create. `arm=ga-monitor-fix` and `arm=ga-monitor-https` plan the monitor only.
- **Pre-step for any local full-root run (outside CI):** read the plan first. It must show no load-balancer create and no web-2 weight change (the only expected pool change is an origin-address update right after a web-2 replace). Anything else is an act that belongs to a dispatch arm: stop.

**ForceNew caveat:** a `cloudflare_load_balancer_monitor.type` change may plan `["delete","create"]` (replace) on some provider versions — every arm's grader fails closed on replace verbs by design, so verify with a `terraform plan` dry-run at window time before dispatching.

## Fresh create on the Soleur account (2026-11-29, #12983)

The load balancer does not exist on the Soleur account until steps 4 and 5 have run. The proxied A record serves
`app.soleur.ai` before that, and whenever the load balancer is disabled. Whether the new account already holds any
load-balancing object is unverified until step 3. Every step marked `Operator-authorizes:` needs the owner's typed go for
that one command.

1. Agent, read-only: the merge hold on PR #13169 is lifted, and `cf-lb-overlay.yml` and `variables.tf` on `main` carry the
   merged form.
2. `Operator-authorizes:` widen `CF_API_TOKEN` (new account) with Zone `Load Balancers: Edit` and Account
   `Load Balancing: Monitors and Pools: Edit`, appended, per the `cf-token-scope` skill's `references/widen-playbook.md`.
   Take the baseline first (`--profile default-token`). Two checks must hold before any dispatch: `--profile default-token
   --expect-lb-scopes` exits 0 (it attests Read), and the saved token's permission rows, read back inside the widen, both show
   `Edit` on the token id that `tokens/verify` reports for the Doppler value. There is no write probe. No readback, no
   dispatch. Then update the scope ledger and ADR-130.
3. Agent, read-only: list monitors, pools and load balancers on the new account and zone. Any existing one is a stop.
   Repeat this before every re-dispatch: a tainted or orphaned object is a stop and a CTO ruling. Both hosts have logged
   `origin-tls: listening` since their last start. The web-2 LUKS check (#13159) is a condition for serving, not for this.
4. `Operator-authorizes:`

```bash
gh workflow run cf-lb-overlay.yml --ref main -f arm=ga-overlay -f confirm=APPLY-GA-LB-OVERLAY -f reason='#12983 create the drained GA LB'
```

5. `Operator-authorizes:`, directly after step 4 is green. The load balancer is not done until its health policy exists:

```bash
gh workflow run cf-lb-overlay.yml --ref main -f arm=ga-pool-update -f mode=drain -f confirm=UPDATE-GA-LB-POOL -f reason='#12983 create the LB health policy'
```

6. Agent: `https://app.soleur.ai/health` is 200; the pool reads `{web-1:1, web-2:0}` with 2 origin records, both healthy; a
   completed authenticated chat turn is shown on web-1; the next drift run shows no load-balancer address. Post the results
   on #12983.
7. `Operator-authorizes:` the P5-GH-SECRET rotation (#12983, comment of 2026-11-27). Then re-anchor #11942 with
   `earliest=<policy apply + 7d>`: the soak refuses a window that opens before the pool existed.

| What you see | Do this |
|---|---|
| `ga-overlay` red before the load balancer create landed | Repeat step 3, then re-dispatch `ga-overlay`. The grader accepts a partial apply, including a web-2 that came back on a new address |
| `ga-overlay` red after its apply step | Do not re-dispatch it: it refuses on zero creates. Disable the load balancer (owner), or dispatch step 5 |
| web-1, or both hosts, unhealthy after the create | Disable the load balancer (owner), or land a PR that changes only `monitor.web` to http/:80 and dispatch `ga-monitor-fix` |
| web-2 only unhealthy | Keep the load balancer and hold serving. Repair or replace web-2, then dispatch step 5 to refresh its address |
| `lb_enabled_gate` refuses because the flag is false | The flag was reverted. Every arm stops, the drain included. Re-land it, never revert it while a load-balancer address is in state |

A drain dispatch re-enables a load balancer that was disabled in the dashboard. Serving web-2 stays with #12986, #13159 and
#12910 AC13.

## Moving the GA monitor to https/:443 (ADR-321 R7, #10479)

The monitor was http/:80 while the origin had no :443 listener (the `ga-monitor-fix` arm). The listener now exists on both hosts, so the
probe moves to https/:443 with `Host: app.soleur.ai` and the certificate **validated** (`allow_insecure = false`). It is applied ONLY by the
dispatch-only `ga-monitor-https` arm of `cf-lb-overlay.yml`; a merge of `cloudflare-lb.tf` applies nothing (the parent apply's `-target`
list excludes the LB trio, and the workflow has no push trigger). Until the owner dispatches it, the code and the live monitor differ and the
scheduled full-root drift plan will report that one monitor update: dispatch promptly after merge.

Preconditions (read-only, before the owner's go):

1. Both hosts logged `origin-tls: listening` after their last start (`scripts/betterstack-query.sh --since 6h --grep 'origin-tls: listening'`, decoded
   per ADR-321; one line each from `soleur-web-platform` and `soleur-web-2`). No `feature:origin_tls` Sentry events.
2. Pool health is green for BOTH origins under the current http/:80 probe (the arm also refuses to plan otherwise).
3. `ORIGIN_TLS_REQUIRED` is not required for this step; the edge hop is unchanged by it, so users see nothing. (When this step was
   written the edge hop was `flexible`; since the ADR-321 item 13 cleanup, #10479, 2026-11-13, the adopted rule is `strict` for
   app.soleur.ai, so the https/443 monitor and the traffic hop now validate the same certificate.)

Dispatch (owner's go, per command):

```bash
gh workflow run cf-lb-overlay.yml --ref main -f arm=ga-monitor-https -f confirm=MOVE-GA-LB-MONITOR-HTTPS -f reason="ADR-321 R7: move LB monitor to https/443 after both hosts bound the origin TLS listener"
```

The reviewer-gated environment (`web-platform-infra-apply`) waits for approval. The arm plans only `cloudflare_load_balancer_monitor.web`, grades
the saved plan against the pinned https shape, applies it, then polls the pool health for ~5 minutes and fails red unless BOTH origins read healthy.

If it ends red (an origin unhealthy or a one-origin read): traffic is unaffected (both origins serve, and an unhealthy origin falls back via B1 to web-1), but the
Cloudflare notification policy `web_lb_health` will mail "Unhealthy". Roll back: revert the PR that changed `cloudflare-lb.tf`, then dispatch
`-f arm=ga-monitor-fix -f confirm=FIX-GA-LB-MONITOR` (http/:80). Do not set `allow_insecure = true` as a reflex: ADR-321 R7 requires the
trust to be shown, and a red result with both listeners proven is the evidence to decide that deliberately.
