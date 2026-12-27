---
title: Inngest as a dedicated single-host singleton control plane
status: accepted
date: 2026-07-07
amends: ADR-030
supersedes: none
issue: 6178
related: [5450, 6185, 6122]
related_adrs: [ADR-030, ADR-059, ADR-068, ADR-080, ADR-088, ADR-096]
brand_survival_threshold: single-user incident
---

# ADR-100: Inngest as a dedicated single-host singleton control plane

> **Status `accepted`** (flipped `adopting → accepted` 2026-11-07). The Phase-4 soak (7 days,
> per-`(function_id, startedAt-bucket)` exactly-once) was the condition set for the flip (plan
> Phase 4.3). The soak read clean on 2026-09-25 and 2026-09-26, qualified by unmeasured
> new-registry functions; its horizon then passed (2026-10-06) before the flip verbs ran, so the
> day-7 slice is no longer takeable. ~7.5 weeks of measured production on the dedicated host,
> including a live sanctioned host replace, corroborates acceptance — with one disclosed residual:
> the last takeable reading (2026-10-03) carried 2 unexplained multi-run groups whose attribution
> lapsed undischarged. See the [2026-11-07 addendum](#addendum--2026-11-07-6178--flip-to-accepted).
> Amends **ADR-030** (Inngest as durable trigger layer); does not supersede it.

## Context

ADR-030 deploys the self-hosted OSS Inngest server (`inngest start`, pinned server
`inngest/inngest:v1.19.4`) **co-located** on the web Hetzner host, bound `0.0.0.0:8288`
and reached by the app via the Docker host-gateway `host.docker.internal:8288`
(`inngest-bootstrap.sh:339`, `cloud-init.yml`). Isolation today is by **firewall**, not
loopback binding.

The active-active-N web goal (web-1 + web-2 both serving, more later) is **structurally
blocked** by this topology. OSS Inngest v1.x is single-writer (multi-server HA is an
unreleased roadmap item), and two inngest servers on the *same* prd Inngest Postgres both
fire every cron's schedule regardless of local `--sdk-url` — the shared Postgres tables drive
scheduling, not local registration. So N co-located servers ⇒ guaranteed N-times double-fire.
Today this is masked only by web-2 being pinned at Cloudflare LB weight 0 (`server.tf`). A
dedicated singleton is the prerequisite that lets web-2 be pooled (#6178; supersedes the
#5450 same-host cutover framing).

Brand-survival threshold: `single-user incident`. If this lands broken, scheduled agent runs
/ crons fire **zero** times (a cutover gap or the singleton down) or **N** times (two servers
on prod Postgres) — silently dropped or duplicated autonomous work, no error surfaced. CPO
sign-off carried from the brainstorm; `user-impact-reviewer` invoked at review.

**Phase-0 empirical spikes (2026-07-07, against the exact `inngest/inngest:v1.19.4` pin with
external Redis + Postgres — full evidence:
`knowledge-base/project/specs/feat-inngest-dedicated-host/phase0-empirical-spike.md`) resolved
the three load-bearing unknowns this ADR fixes:**

1. **Fan-out routing is ROUTE-ONCE.** Two `--sdk-url`s with the same app id collapse into ONE
   app (SDK keys apps by `appName = new Inngest({id})`, `InngestCommHandler.js:1271-1300`);
   the serve URL is a last-writer-wins property, not part of identity. Across 4 clean sends
   only one instance ever executed — invoke-all was never observed. `--sdk-url` is repeatable.
   But the winning URL *flaps* as the server re-polls each sdk-url → which replica serves a run
   is non-deterministic, and the flap window can transiently perturb ingest.
2. **Cron runs ARE enumerable in v1.19.4** via the top-level `runs(filter: RunsFilterV2!)`
   connection (no prior run ids needed) — see Decision. `scheduled_tick` does not exist;
   `cronSchedule`/`eventName` are `null` on run nodes. `startedAt` is present and reliable.
3. **A Redis `FLUSHALL` before the Postgres flip is MANDATORY** (empirically proven): with
   Redis retained across a Postgres swap, (a) in-flight `step.sleep`/queued jobs enqueued
   against DB-A execute against the fresh DB-B, (b) the cron schedule (lives in Redis
   `{queue}:queue:sorted:cron`) keeps firing against DB-B, (c) account-scoped idempotency keys
   from DB-A persist and mis-dedup DB-B runs. The plan's "SQLite-only fallback" assumption was
   wrong — `inngest start` exposes both `--redis-uri` and `--postgres-uri`, so the exact prod
   topology is locally testable, and it was.

## Considered Options

- **Option A — Dedicated single-host private-net singleton (CHOSEN).** One `hcloud_server.inngest`
  at `10.0.1.40` (modeled 1:1 on `zot-registry.tf`/`git-data.tf`), removed from web cloud-init so
  exactly-one-instance is enforced by topology; web backends reach it over the `10.0.1.0/24`
  subnet. Pros: structural impossibility of double-fire post-rollout; failure-domain isolation
  from web; all-web-hosts cold-boot decoupling; clean HA path (#6185). Cons: reduces durable-trigger
  availability from potentially-2 (co-located on web-1+web-2) to definitely-1 (SPOF, accepted); one
  new host + volume cost; a cloud-init edit force-replaces the singleton (maintenance-window gated).
- **Option B — Single-host role-guard** (keep co-located; elect one host as scheduler via a lock/flag).
  Rejected: a correlated web-1 failure takes the scheduler with it; the guard is a runtime
  invariant that can regress, vs. topology which cannot. Operator explicitly chose structural
  impossibility over a role-guard.
- **Option C — In-place on every host** (status quo extended to active-active). Rejected: guaranteed
  N-times double-fire on shared prod Postgres (the core problem).
- **Option D — HA failover pair.** Deferred to #6185 — single-writer OSS makes a hot pair non-trivial;
  the dedicated singleton is the prerequisite and buys exactly-once now.
- **Option E — Managed Inngest Cloud.** Declined: EU data-residency (state must stay in the EU
  Supabase project + host-local Redis; no new sub-processor).

**Flip-mechanism alternatives (Decision 6a, added 2026-07-08 Ref #6178 — all rejected):**

- **Force-replace-with-gated-cloud-init-`FLUSHALL`.** Rejected: recreates the host mid-window (cold
  OCI pull + cosign + bootstrap = minutes, plus 226/NAMESPACE re-pull risk), widening the bounded
  outage residual and adding failure surface at the worst moment. The pre-installed Doppler-armed
  oneshot flips **in place** instead.
- **A dedicated-host webhook reached via web-host fan-out.** Rejected: a new inbound control plane on
  the deny-all-public singleton enlarges its attack surface (SEC-H2). The Doppler-flag **poll** keeps
  the host inbound-closed.
<!-- lint-infra-ignore start -->
- **A two-value `armed`/`done` flag** (instead of the 8-state FSM). Rejected: with only `armed`/`done`
  there is no `rollback` value the on-host oneshot can act on, so the **no-SSH rollback is unreachable**
  (P0-1) — the operator would have no no-SSH way to stop the dedicated scheduler. The FSM adds the
  `rollback`/`rolled-back`/`flipping`/`flushed`/`aborted` states that make rollback, mid-flip-reboot
  safety (the split `flipping` PRE-flush / `flushed` POST-flush checkpoints), and the DBSIZE-abort all
  expressible.
<!-- lint-infra-ignore end -->
- **Disabling the poll timer after the forward flip** (the pre-review plan's "disable after flip").
  Rejected for the same reason: a disabled timer can never observe a later `INNGEST_CUTOVER_FLIP=rollback`
  write, again making the **no-SSH rollback unreachable** (P0-1). The reconciled rule is: the timer
  ships enabled and stays enabled forever; the FSM flag is the sole gate; no step ever disables the
  timer (the terminal-state no-ops make the steady 30s poll safe).

**`--sdk-url` transport alternatives (#10538, added 2026-11-13; CTO and CLO rulings 2026-11-13 — remedy (c) chosen):**

- **A private VIP behind `--sdk-url`** (Decision 1's original N>1 plan). Superseded: it would keep the
  poll on plain HTTP over the private network (the leg-2 accepted-risk row), add an LB the Cloudflare
  LB already provides, and register a URL that differs from the `serveOrigin` the app reports.
- **(a) A web-side TLS listener for the poll.** Rejected: it needs an IP SAN on a private certificate
  and custom-CA trust in the pinned Inngest Go CLI, which is unverified (the v1.45.1 HTTP client
  verifies against the system roots; read from the pinned source during planning, 2026-11-13).
- **(b) Poll removal** (registration by the app's own `PUT` alone). Rejected: it drops
  the server's cron self-heal after a standalone restart and breaks the #7228 verify window, which
  relies on the periodic sync.

## Decision

**Extract Inngest to one dedicated private-net Hetzner host (`hcloud_server.inngest`,
`10.0.1.40`, `cax11` ARM64) on a distinct non-prod Postgres backend until cutover; remove it
from web cloud-init.** The following sub-decisions are fixed by this ADR:

1. **Fan-out mechanism — single stable `--sdk-url`, VIP at N>1.** (The VIP is superseded: see the amendment of 2026-11-13
   below and the 2026-12-27 note in the 2026-11-10 addendum.) At cutover only web-1 serves
   (web-2 at LB weight 0), so the dedicated host runs a **single** `--sdk-url` to the active web
   backend's private interface (the degenerate, no-flap case of the route-once mechanism). When
   web-2 is pooled (Phase 4.2, separate work), migrate to a single stable `--sdk-url` at a
   **private VIP/LB** in front of the replicas — NOT a list of replica URLs — because the
   spike showed the last-writer-wins URL flaps under multi-url. Route-once means multi-url is
   *safe from duplicate execution* (an acceptable fallback), but the VIP is the deterministic
   primary for N>1. This defers the LB cost to when N>1 is actually reached.

   **Note (2026-09-28, #7230):** `--sdk-url` is the registration poll (#8611), not the step
   path. Where steps run is governed by the registered `serveHost` (`https://app.soleur.ai`)
   plus `cloudflare_record.app`, and by the execution placement classes in the ADR-033
   amendment of 2026-09-28 (#7230). A VIP behind `--sdk-url` alone would not change where
   steps run; placement-aware execution is #9137.

   **Amendment (2026-11-13, #10538 remedy (c); CTO and CLO rulings 2026-11-13):** the single stable
   `--sdk-url` is the **public serve URL** `https://app.soleur.ai/api/inngest`, not a private address.
   It supersedes the private VIP plan for N>1: the Cloudflare LB in front of both replicas is the
   steering layer, and the poll URL equals the registered `serveOrigin` + `servePath`
   (`app/api/inngest/route.ts`), so no second app identity is registered and the poll takes the same
   path as the step calls (public-CA TLS to the edge, `strict` to the origin, ADR-321).
   `--poll-interval` stays 60 s. The value is declared in `inngest-host.tf` (pinned by Guard 4 of
   `exec-placement-forward.test.ts`); `hcloud_server.inngest` is not a push-apply target, so the live
   host changes only at the owner's gated `inngest-host-replace`, which follows the measured #10479
   cleanup apply (CLO condition). The `10.0.1.10` pin in `exec-placement.ts` now binds to the
   ADR-119 workspaces-LUKS volume holder only. Detection of a serving host with an empty registry:
   `logtail_exploration_alert.inngest_registry_empty` (ADR-218 amendment 2026-11-13). The rejected
   alternatives are under "Considered Options" (#10538 alternatives).
   **Residual (the N>1 state is already live).** web-2 serves at LB weight 1 (`variables.tf`
   `web2_lb_weight` default 1, persisted 2026-11-08, #12414), so once the public URL is live each
   60 s sync may land on either host. During a rolling deploy with mixed builds, consecutive syncs
   can alternate between two function/cron sets; the window is bounded by the deploy and has the
   same last-writer shape as the app's own boot `PUT`. Accepted; no mitigation in this change.
   > **Amended 2026-11-29 (#12983):** the default is 0 and the A record serves until `ga-overlay` runs, so syncs land on web-1.
   > After it they do while web-2 is drained, except on the paths Cloudflare does not document for a weight-0 origin (ADR-068
   > addendum of this date). This residual returns in full with the serve.
2. **Hooks stay web-host-resident.** The dedicated host has no app (`rearm` posts to the local
   app's `/api/internal/schedule-reminder`) and no public ingress (the GH runner reaches only
   `deploy.soleur.ai`). Capture/rearm/inventory hooks run on the web host and reach the inngest
   host over the private net; the `op=capture` subpath on the web host stays writable through
   Phase-3 decommission.
3. **Signature verification is the SOLE `/api/inngest` boundary; `:8288/:8289` scoped by
   host-local nftables (SEC-H1/H2).** Hetzner firewalls filter only the *public* interface —
   intra-subnet traffic is open by network membership (`git-data.tf, resource "hcloud_firewall" "git_data" — no rule blocks`,
   `firewall-9000-deny.test.sh:6-8`), so a `hcloud_firewall.web` inbound rule for `10.0.1.40`
   would be a **no-op** and is not claimed. The effective app boundary is fail-closed HMAC
   signature verification (`client.ts:43-50`, `route.ts:87`). The inngest control API
   (`:8288/v0/gql`, which the spike confirmed is **unauthenticated** in `start` mode) and Connect
   (`:8289`) are scoped by **host-local nftables on the inngest host's private interface**,
   allowing only the web-host private IPs (`10.0.1.10`/`.11`) and dropping peers (`.20` git-data,
   `.30` registry); ⚠ CORRECTED (2026-09-30, #7463 review): `:8289` binds wildcard on
   every tested version (v1.19.4 and v1.45.1), not "loopback if Connect is unused" —
   and the input chain is `policy accept` with targeted drops, so `:50052`/`:50053`
   are reachable intra-subnet; the web-IP scoping above covers only 8288/8289.
   Delivered as a cloud-init
   `write_files` script + a systemd oneshot re-run every boot (a reboot clears nftables), mirroring
   `cron-egress-nftables.sh`.
4. **Fresh signing/event keys (SEC-H3).** `INNGEST_SIGNING_KEY`/`INNGEST_EVENT_KEY` are freshly
   minted for the new boundary, NOT reused from the co-located host. Blast radius documented below.

   > **Amendment (2026-07-24, Ref #6178 cutover-502 — CORRECTS this decision).** Decision 4 was
   > **wrong** to treat `INNGEST_EVENT_KEY` / `INNGEST_SIGNING_KEY` as isolation-sensitive and mint
   > them **separately** per host. They are a **SHARED app↔host CHANNEL auth token**: the app
   > (`inngest.send()` / the `serve()` handler) and the dedicated host authenticate the SAME channel
   > with them, so they **MUST be common** across `soleur/prd` (the app) and `soleur-inngest/prd`
   > (the host). The #6178 host-cutover minted fresh host keys per this decision but **never
   > reconciled** them into `soleur/prd`; after the 2.4 app-repoint (`INNGEST_BASE_URL` →
   > `http://10.0.1.40:8288`) every app-originated send to the host was rejected against the stale
   > event key → the app route returned **HTTP 502** (`op=rearm` failed). The live fix copied the
   > host's event+signing key values into `soleur/prd` (out-of-band, which the `ignore_changes=[value]`
   > lifecycle on those `doppler_secret`s explicitly supports) and redeployed the web app.
   >
   > The isolation that actually matters — and **stays separate per host** — is **`INNGEST_POSTGRES_URI`
   > - `SUPABASE_SERVICE_ROLE`** (Decision 5, the `soleur-inngest` project boundary): those grant
   > data-plane access and must never be shared. The channel keys are auth for a shared message
   > channel and confer no such access, so sharing them across the two projects widens nothing.
   > **Durability (prevents recurrence):** `op=arm` now carries a **G3.5 channel-key parity HARD GATE**
   > (cutover-inngest.yml) that sha256-compares the app vs host `INNGEST_EVENT_KEY`/`INNGEST_SIGNING_KEY`
   > (value-silent, AC-NOBODY) and **refuses to arm the flip** if they diverge, with the reconcile +
   > redeploy remediation. Because `soleur/prd`'s keys carry `ignore_changes=[value]`, reconcile is via
   > the Doppler copy (or `terraform apply -replace=random_id.inngest_{event,signing}_key_dedicated`
   > - copy) + a web redeploy — **not** a naive `terraform apply`. See runbook §2.4.
5. **Secrets on a SEPARATE Doppler project `soleur-inngest`, not a `prd` branch config.** A branch
   config under `prd` resolves the environment's ROOT config as its base and would inherit all
   ~116 `soleur/prd` secrets incl. `SUPABASE_SERVICE_ROLE_KEY`
   (`2026-07-07-doppler-branch-config-does-not-isolate-secrets.md`, #6122). Mirror the
   `soleur-registry` project pattern + the fail-closed boot self-check (cardinality + identity
   under the shipped scoped token).
6. **Dark→live is a Postgres flip GATED behind a Redis `FLUSHALL` + `DBSIZE==0` assertion**
   immediately before the flip (DI-C1, proven mandatory above). The dark host runs on a distinct
   non-prod Postgres firing zero prod crons at boot; the SQLite fail-safe is dropped (unreachable
   on a Redis-healthy host).
6a. **The Redis `FLUSHALL` + `DBSIZE==0` gate and the prod-Postgres flip restart execute ON the
   dedicated host via a Doppler-flag-armed, OCI-baked oneshot (`inngest-cutover-flip`) driven by a
   finite state machine — NOT a web-host webhook, and NOT a two-value flag** (added 2026-07-08,
   Ref #6178, folds a post-plan flow review). The dedicated host runs **no** `adnanh/webhook` /
   `hooks.json` / `ci-deploy.sh` and its Redis is loopback-bound (`bind 127.0.0.1`), so the web-host
   webhook (`deploy.soleur.ai/hooks/*`) cannot `FLUSHALL` it or `systemctl restart` inngest there;
   `INNGEST_POSTGRES_URI` is read only at `ExecStart`, so the flip needs an on-host process restart.
   The only no-SSH primitives on the deny-all-public singleton are cloud-init `runcmd` (fires on
   force-replace) and systemd units — so the gate is authored as an OCI-baked oneshot polled by a
   systemd `.timer` against a Doppler flag. The mechanism is fixed as:
   - **`INNGEST_CUTOVER_FLIP` is an 8-state FSM** on `soleur-inngest/prd` (`ignore_changes[value]`),
     not a two-value armed/done flag:
     `armed` → `flipping` → `flushed` → `done` (forward), `rollback` → `rolled-back` (reverse),
     terminal `aborted` (DBSIZE-gate trip **or** an unhandled failure — see the ERR trap below),
     and `unset`/other (no-op). `done`, `rolled-back`, `aborted`, and `unset` are idempotent no-ops.
   - **Forward-path ordering is `stop → FLUSHALL → assert DBSIZE==0 → flushed → start`** (the dark
     server is **stopped first** so it cannot write between the flush and the DBSIZE check). The
     transient is **split into two checkpoints** so a crash can neither skip the flush nor re-flush a
     prod queue (the #5450 re-flush trap, hardened):
     - `flipping` is written `armed → flipping` **before** Redis is touched. A resume from `flipping`
       **re-runs the WHOLE `stop → FLUSHALL → assert`** — this is SAFE because the server is still
       stopped/dark (nothing on prod yet), and it **closes the skip-flush window** where a crash
       between `set flipping` and the flush would otherwise resume straight into `start` against an
       un-flushed dark Redis (stale-cron double-fire).
     - `flushed` is written **after** the `DBSIZE==0` assert passes and **before** `start`. A resume
       from `flushed` **only** ensures `started → done` and **NEVER** re-`FLUSHALL`s — reaching
       `flushed` proves the flush succeeded and the queue is now on prod Postgres.
     A non-zero `DBSIZE` aborts loud: no start, and the flag → terminal `aborted`
     (`exit_code:1`; the poll halts — never re-attempts, never reads as success — only `done` does).
   - **An ERR trap makes every unhandled failure loud** (`set -Eeuo pipefail`): a failure of a flag
     write / `stop` / `start` emits an `unexpected-exit` marker **and** drives the flag to terminal
     `aborted`, so the next 30s poll halts on the no-op instead of resuming into a no-flush false
     `done` (the #5934 class — e.g. a `stop_server` failure after `flag → flipping` must not later
     read as success).
   - **The poll timer ships ENABLED and is NEVER disabled for the host's whole life.** The FSM flag
     is the **sole** gate. Keeping the timer enabled after the forward flip is what makes a later
     operator `INNGEST_CUTOVER_FLIP=rollback` Doppler write observable on the next 30s poll — i.e.
     it is what makes the **no-SSH rollback reachable** (P0-1). The `done`/`rolled-back`/`aborted`/
     `unset` no-ops make a benign 30s poll on the dark/live host safe.
   - **An `inngest-server.service` `ExecStartPre` arm-atomicity guard** (`inngest-server-flip-guard.sh`,
     P1-5) refuses to start (exit non-zero, blocking start) when `INNGEST_POSTGRES_URI` resolves to
     **prod** and the flag ∉ `{armed, flipping, flushed, done}` — closing the race where the prod URI is
     written before the gated flip and any non-arm restart (crash / `OnBootSec` / operator) would
     otherwise bring up a **second prod scheduler** against the still-dirty dark Redis.
     **`flushed` is in the allowlist (amended 2026-07-17, Ref #6553):** the forward path sets the flag
     to `flushed` **before** it invokes `start_server` (`:163,:172` above; `inngest-cutover-flip.sh:188→189`),
     and the `flushed`-RESUME arm (`inngest-cutover-flip.sh:240`) also calls `start_server` while the
     flag is `flushed`. Because `DBSIZE==0` is asserted **before** `flushed` is ever written
     (`inngest-cutover-flip.sh:178`), a start at `flushed` cannot double-fire against a dirty dark Redis
     — so the guard MUST allow it. Omitting `flushed` (the pre-#6553 allowlist) made the guard block the
     FSM's **own** controlled start, not merely an unplanned restart. This is a correction of an
     ADR-vs-code inconsistency: the omitted state is the very state the FSM starts the server at.
   - **Guard/FSM lockstep — class invariant (added 2026-07-17, Ref #6553):** the guard allowlist MUST
     be a **superset** of the set of FSM states in which the cutover-flip oneshot invokes `start_server`.
     Adding a new FSM state that precedes a `start_server` call without adding it to the guard allowlist
     re-introduces the self-block above. This is enforced mechanically by a source-derived drift guard in
     `inngest-server-flip-guard.test.sh` (derives both sets from source and FAILS on divergence), not just
     by the point-in-time string assertions.
   - **Flip-state is read no-SSH via Better Stack** (P0-2): the oneshot emits its verify-state as a
     `logger -t inngest-cutover-flip` JSON line, carried off-box by the already-shipped on-host
     Vector → Better Stack Logs journald shipper (source `soleur-inngest-vector-prd`, #6197). The
     operator confirms `exit_code:0` by pulling that log line, **never** by reading a state file on
     the deny-all-public host (`cat-inngest-cutover-state.sh` is an on-host debug aid only, not the
     gate).
   - **`done` is PROBE-DERIVED, not asserted (corrected 2026-08-12, Ref #7228).** As originally
     written, this decision's completion gate was `exit_code:0` on a run whose final act was
     `start_server` — that is `systemctl start`, which succeeds when systemd **accepted the unit**,
     not when inngest **bound :8288**. So `done` and its `exit_code:0` asserted a live host
     condition neither had measured. That is not a hypothetical: the 2026-07-30 host recorded
     `done`, never bound, and the flag still read `done` twelve days later (#7228).
     `inngest-cutover-flip.sh` now reaches `done` only through `verify_or_abort`, which requires a
     **bounded-window `/health` 200 AND a non-empty `v0/gql` registry** — both, because a 200 over
     an empty registry is a scheduler that serves and owns nothing. Any failure drives the flag to
     terminal `aborted` with a `verify-*` reason. The `exit_code:0` gate above is unchanged in
     form and is now worth what it claims, because the run can no longer exit 0 without the probe
     having passed.
   - **A `done` must be OWNED by the host acting on it (added 2026-08-12, Ref #7228).** The flag
     lives in Doppler, which **outlives the host**, so `done` says a flip completed without saying
     on which machine — and a replaced host boots into a predecessor's `done`, which the
     `ExecStartPre` allowlist above reads as ALLOW. That reaches the second-prod-scheduler state
     P1-5 exists to prevent *through* the guard rather than around it.
     The record is an **existence-only marker on the root disk** (`/var/lib/inngest-cutover/done-owner`),
     written by the flip FSM at the moment a verified flip completes and tested by the guard.
     The question is not *which* instance earned the `done` but the strictly weaker *did the machine
     currently booting earn it* — a yes/no — and root-disk persistence **is** that predicate: the
     marker survives a reboot (same machine) and cannot survive a replace or re-image (fresh disk).
     `/mnt/data` is the only mount on this host, so `/var/lib` has exactly host lifetime. This is the
     same durable-vs-ephemeral axis Decision 6's flush latch reasons about one tier up, inverted:
     that latch lives on `/mnt/data` **because** it must survive a replace; this marker lives on the
     root disk **because** it must not.
     **A Doppler key was rejected at review, on a defect not a preference.** A new
     `INNGEST_CUTOVER_DONE_INSTANCE` secret in `soleur-inngest/prd` is admitted by nothing: the boot
     isolation self-check in `cloud-init-inngest.yml` is an **exact-set** match that FATALs when the
     project holds any name outside its allowlist, so from the first stamped flip onward **every
     re-provision of this host would refuse to bootstrap** — no Vector, no inngest-server, no flip
     timer — precisely when an operator is recovering it. That is the #6178 recurrence this ADR
     already records for `CUTOVER_FLIP`. Admitting the key would also have worked, and would have
     made the guard's correctness depend on remembering an allowlist in a different file; the marker
     has no such coupling, and additionally drops an IMDS round-trip from a boot-critical path.
     Nothing here touches the flag **value**, so the guard's exact `case` match and the lockstep
     test's `flag_set`-literal derivation are both preserved — the original constraint.
     Scoped to `done` alone: the transient states belong to a flip in progress on this host and
     carry no marker yet, so gating them would deadlock the cutover.
   - **`aborted` means no scheduler is running here (added 2026-08-12, Ref #7228).** The
     probe-derived `done` above runs *after* `start_server`, so its refusal path is the first abort
     in this FSM that can be reached with a server already up — and `inngest-server.service` is
     `Type=simple` with `Restart=on-failure`. Returning without stopping it would leave a **live prod
     scheduler** (on the empty-registry arm it has already adopted prod Postgres, and per this ADR's
     own Context scheduling is driven by the shared Postgres tables regardless of local registration)
     while the flag records a terminal failure the guard will never let anyone restart from. So
     `verify_or_abort` stops the server before driving the flag terminal, preserving the invariant
     every other abort already had: `dbsize-nonzero` never starts, `rollback` stops, and this one
     stops too.
   - **Post-flush re-entry on a replaced host is `flushed`, not `arm` (added 2026-08-12, Ref #7228).**
     A replaced host blocked by the owner-marker check cannot recover via `op=arm`: the FSM's `armed`
     arm consults the monotonic flush latch on `/mnt/data`, which **survives the replace by design**,
     and correctly refuses the re-arm into terminal `aborted` — re-flushing there would wipe the live
     prod queue (#5450). The reachable re-entry is `INNGEST_CUTOVER_FLIP=flushed`: it starts the
     server, verifies it serves, records the owner marker and completes to `done` **without**
     re-running `FLUSHALL`. The guard's refusal message names this path, because a guard that
     recommends a remedy the system refuses is worse than one that stays silent.
   - **Class rule, extracted from both corrections above (added 2026-08-12, Ref #7228 — this is the
     generalisation, and it is why no separate ADR ordinal was minted for it):**
     *a terminal state that asserts a live host condition must be re-derived from a probe, and must
     not outlive the thing it asserts.* Both defects are instances: `done` asserted a bind it never
     measured, and then survived in Doppler across a host that never performed it. Applying the
     rule means (a) deriving the state from a measurement at the moment it is written, and (b)
     scoping it to the identity of the thing measured, so it cannot be inherited.
7. **Exactly-once soak invariant (DI-C2, demonstrably writable — AC13 satisfied).** The soak probe
   enumerates cron runs against v1.19.4 with:

   ```graphql
   query Enum($filter: RunsFilterV2!, $order: [RunsV2OrderBy!]!) {
     runs(first: 100, filter: $filter, orderBy: $order) {
       totalCount pageInfo { hasNextPage endCursor }
       edges { node { id functionID status queuedAt startedAt endedAt } }
     }
   }
   ```

   filter `{ from, until, timeField: STARTED_AT, functionIDs:[<cron UUID>] }`. Exactly-once ⇔ every
   occupied `(functionID, floor(startedAt / cron_period))` bucket has exactly one run. (Alternate:
   `eventsV2(includeInternalEvents:true)` surfaces `inngest/scheduled.timer` internal events with
   nested runs; the top-level `runs` query is cleaner.) `scheduled_tick` is removed everywhere.

### Amendment (2026-07-12, Ref #6178) — no-SSH web-host scheduler quiesce/re-enable

The Phase-2 cutover's web-host scheduler **quiesce** (forward) and **re-enable** (rollback) are
performed **no-SSH** via the existing deploy webhook + pinned sudoers verbs — operators have no
SSH access (`hr-no-ssh-fallback-in-runbooks`). This mirrors the `INNGEST_RESTART` (#4538) no-SSH
restart precedent and the private-net deploy fan-out (ADR-068, #5274):

- **`op=quiesce-web`** → ci-deploy.sh's `quiesce inngest _ _` handler runs the pinned
  `INNGEST_QUIESCE` sudoers verbs (`systemctl stop` + `systemctl disable inngest-server.service`),
  fanned out per-host over the private net. It verifies not-serving **AND** unit-inactive **AND**
  not-enabled (the `disable` removes the `[Install]` symlink so a mid-window reboot cannot re-arm
  the old scheduler → the double-fire this prevents), then the workflow POLLS `/hooks/deploy-status`
  for the synchronous `quiesced` verdict (the unit's `TimeoutStopSec=180` makes an immediate probe
  race the async stop).
- **`op=rollback`** → ci-deploy.sh's `enable inngest _ _` handler runs the pinned `INNGEST_ENABLE`
  verb (`systemctl enable`) + the pre-existing `INNGEST_START` (#5450) verb (`systemctl start`) +
  a serving-and-enabled verify, in ONE flock-held handler, then polls deploy-status for `enabled`.

**Rejected alternative — fold re-enable into the shared `restart` handler.** Tempting (op=rollback's
existing `restart` would then re-enable "for free"), but **unsafe post-cutover**: the web hosts'
inngest is intentionally disabled (10.0.1.40 is the sole scheduler), so a routine
`restart-inngest-server.yml` restart (LB-routed to a web host) with a re-enable folded in would
RE-ENABLE the deliberately-disabled web scheduler → a second live scheduler on prod Postgres →
double-fire. `restart` MUST stay pure; only the deliberate `op=rollback` re-enables, via a distinct
`enable` verb. (Note also arch P2-4: even a PURE `restart` is unsafe on a web host post-cutover — it
STARTS the disabled unit for a transient double-fire, because the `ExecStartPre` flip-guard blocks
only the dedicated host. The web verbs to use post-cutover are `op=quiesce-web`/`op=rollback`, never
`restart`.)

**Security blast-radius expansion (security review P2).** The single shared webhook deploy secret
now authorizes a scheduler-**disable** (and, via `enable`, a fleet-wide **re-arm**), not just
deploy/restart — inside the existing "deploy secret == prod-write" boundary, but the secret-rotation
cadence should reflect the wider authority. The peer fan-out path
(`http://<ip>:9000/hooks/deploy-peer`) is HMAC + L3-firewall only (no CF-Access), so confirm the
web→web:9000 firewall source-restricts to peer hosts (already proven live by the deploy fan-out;
`firewall-9000-deny`). No new ADR ordinal — this is an extension of ADR-100's decision, not a new
architecture. No C4 impact (the `deploy-webhook → ci-deploy → inngest-server` control edge already
exists; `quiesce`/`enable` are additional verbs on the SAME edge, not a new relationship).

> **Superseded 2026-12-18 (#14081 PR 2a):** the peer fan-out transport above is no longer
> `http://<ip>:9000/hooks/deploy-peer`. `fan_out_to_peers` (`ci-deploy.sh`), which carries
> `quiesce`/`enable` too, now POSTs to `https://<ip>:9443/hooks/deploy-peer` over TLS 1.3 to each
> peer's stunnel terminator, verifying against the pinned CA file `/etc/soleur/webhook-tls-ca.pem`,
> with the same HMAC. See ADR-346 §Peer Fan-out Client Cutover. So `quiesce`/`enable` now also depend
> on each peer's terminator and on web-1's CA file. `webhook.service` stays bound to `0.0.0.0:9000`
> until #14081 PR 2b narrows it to `127.0.0.1`.

### Amendment (2026-07-12, Ref #6369) — Decision 6b: no-SSH `op=arm` arm-flip + reverse write

The Phase-2 cutover's **arm-flip** (the three writes to `soleur-inngest/prd`:
`INNGEST_POSTGRES_URI`, `INNGEST_HEARTBEAT_URL`, then `INNGEST_CUTOVER_FLIP=armed` last — the last
was the operator SEAM at `cutover-inngest.yml`) is now performed **no-SSH** by
`cutover-inngest.yml op=arm`, and the reverse `INNGEST_CUTOVER_FLIP=rollback` write is folded into
the existing `op=rollback` verb. This removes the last operator secret-write seam from the cutover.

- **Trust / ack (reconciles `hr-menu-option-ack-not-prod-write-auth`).** `op=arm`/`op=rollback` are
  prod-writes behind an **explicit dispatch** (same trust model as `op=quiesce-web`/`op=rollback`)
  **plus** a GitHub **Environment** (`inngest-cutover`) required-reviewer protection rule. The
  dispatch + the reviewer approval IS the explicit per-command go-ahead the hard rule requires; the
  rule kept the flip out of `op=execute`'s *auto-run* spine, not out of a separately-dispatched,
  human-approved verb. There is **no interactive pre-write value confirmation, by design** —
  AC-NOBODY forbids echoing the values.
- **Provisioning (reconciles `hr-all-infrastructure-provisioning`).** The write **token** is
  TF-provisioned (`doppler_service_token.inngest_arm_write`, read/write on the isolated
  `soleur-inngest/prd`, published as the repo secret `DOPPLER_TOKEN_INNGEST_ARM`). The human-ack
  gate is the `inngest-cutover` GitHub **Environment** (required-reviewer) declared on the op=arm /
  op=rollback **job** — the run waits for approval before any step executes. (The token is a repo
  secret rather than an environment secret because the TF GitHub App lacks permission to write
  environment secrets — a first-apply 403; the reviewer gate on the job preserves the ack either
  way. Fixed forward in #6369-followup.) This is the **first CI-consumed read/write token into the
  isolated `soleur-inngest` project** — the other token there is the host-boot token
  (`doppler_service_token.inngest`), which is also read/write as of #6178 (the flip FSM writes
  `INNGEST_CUTOVER_FLIP` under it) but is HOST-consumed, not CI-consumed; CI can now WRITE
  `soleur-inngest/prd` too. The token is a **standing read
  handle to the armed prod DSN** once op=arm runs, so it is revoked post-cutover.
- **Source-of-truth: read-through, no seed (CTO decision at /work).** The two source *values*
  remain out-of-band (they are not TF `doppler_secret` resources — dark-window heartbeat masking +
  a DB password TF never minted, `inngest-host.tf:137-166`). op=arm reads them **read-through from
  `soleur/prd_terraform`** via the workflow's existing read-only `DOPPLER_TOKEN` (the same
  config-scoped read `op=backup` uses for `HCLOUD_TOKEN`). The prod `INNGEST_POSTGRES_URI` already
  lives in `prd_terraform` (SHA-identical to canonical `prd`, `:5432` session pooler, distinct from
  the dark value), so there is **no operator secret-seed step and no stale-copy rotation-drift
  trap**. Reading the live canonical source at arm-time makes freshness *structural*; the G3
  positive prod-URI assertion (prod ≠ dark, `:5432` not `:6543`, prod host) + the G1 pre-write
  FSM-state guard remain the defense against writing a wrong/dark value. **Rejected:** (A) seed a
  narrow `INNGEST_POSTGRES_URI_PROD` config — removes no existing exposure (the value is already
  CI-readable) while adding a forbidden human pre-window seed + a drift trap that could arm a dead
  DSN and stall every user's crons; (B) a workflow step copying `prd_terraform`→narrow — machinery
  to relocate an already-readable value, inheriting (A)'s drift risk.

**Post-cutover revoke.**
<!-- lint-infra-ignore start -->
After `op=verify` confirms exactly-once (AC17), the write token is rotated + revoked
(`terraform apply -replace=doppler_service_token.inngest_arm_write` + `doppler configs tokens
revoke` the orphaned key) so no standing prod-DSN read handle survives (runbook § Rollback / Op
order 3b).
<!-- lint-infra-ignore end -->

**No C4 change (enumeration).** op=arm is a new *instance* of an already-modeled relationship, not a
new one: `doppler` (system), `betterstack` (system), `github`, `inngest`/`inngestPostgres`/
`inngestRedis` (containers/stores) are all in `model.c4`; the CI/TF→Doppler secret-**write**
relationship already exists at the C4 altitude (TF applies writes to Doppler via
`doppler_service_token.write`; the precedent write edge is `inngest -> doppler "Writes GHCR_READ_TOKEN"`,
`model.c4:404` — a Doppler-write edge, distinct from the `doppler -> inngest "Injects secrets"`
injection edge). op=arm writing `soleur-inngest/prd` is another edge of the same write relationship
type, not a new relationship — so no `model.c4`/`views.c4` edit. No new ADR ordinal
— this is an extension of ADR-100's Decision 6, mirroring the Ref #6178 amendment above.

## Consequences

**Easier:** active-active web becomes structurally safe (web-2 poolable at 4.2); inngest failure
domain isolated from the web app; all-web-hosts cold-boot no longer depends on inngest bootstrap;
a clean HA path (#6185).

**Harder / accepted:** durable-trigger availability drops from potentially-2 to definitely-1 (SPOF
— the single box down = zero crons fire until recovery; Postgres-durable state means delayed, not
lost; redundancy deferred #6185). Every future `cloud-init-inngest.yml` change force-replaces the
sole scheduler (no `ignore_changes[user_data]`) → a cron-outage window.
<!-- lint-infra-ignore start -->
**This force-replace runs
via the operator's serialized full `terraform apply` (R2 concurrency group `terraform-apply-web-
platform-host`), in a maintenance window — NOT the `apply_target=inngest-host` dispatch job, whose
additive-only destroy-guard (0 resource_deletes) aborts on the `{delete,create}` a replace emits
(the dispatch is initial-provision only). A scoped guarded `-replace` mode for the dispatch is a
tracked follow-up if force-replaces become frequent.**
<!-- lint-infra-ignore end -->
The AOF volume is a separate resource that
survives the replace. The Phase-2 cutover carries a bounded, operator-signed-off residual window
(quiesce-all → register).

**Regression back-ref (#6396):** defaulting `web_colocate_inngest = false` (#6178) silently dropped
the co-located web-host Vector journald/host_metrics shipper — a fresh web host installed Vector
ONLY inside the `%{ if web_colocate_inngest }` block, so post-cutover web hosts shipped **no** logs
to Better Stack. #6396 re-adds the shipper independently (ungated, baked into
`soleur-host-bootstrap.sh`, fail-open) + a terminal serving-block no-SSH cause breadcrumb + `host_id`
on `pull_failure_event`. See ADR-082 Item 5 (this is the decision that caused the regression #6396
closes).

**Create-time-render caveat (#6616):** the per-host `host_name` #6396 introduces is a
*construction-time render*, not a runtime-guaranteed 1:1 discriminator. A host that predates the
render and cannot re-run cloud-init (web-1, under `lifecycle{ignore_changes=[user_data]}`) keeps its
stale co-located-era `host_name=soleur-inngest-prd` until its next immutable recreate — so it collides
with the dedicated node on Better Stack source 2457081. Treat `host_name=soleur-inngest-prd` as suspect
until every emitting host is post-#6396-born; the live invariant is enforced by the #6616 read-only
follow-through (auto-closes on the web-1 recreate), not by the render alone. (The dedicated node's
telemetry `host` is `soleur-inngest` = its `hcloud_server.inngest` name, inngest-host.tf:202, and thus
its OS hostname — NOT `soleur-inngest-server-prd`, which is a `betteruptime_heartbeat` monitor name,
inngest.tf:291, and never appears in telemetry.)

**Blast radius (SEC-H3, documented not eliminated):** the signing key authorizes the entire ~60-
function registry, several running in the web-app process with full prd env (GHCR token minter,
agent-spawn, bug-fixer, TF-drift). Inngest-host compromise ≈ indirect arbitrary-app-code execution
with `SUPABASE_SERVICE_ROLE` — the separate Doppler project blocks *direct* secret read, not this.
Mitigations: fresh keys for the new boundary, nftables scoping of the control API, and a
per-invocation guard on the most dangerous functions (follow-up).

## Cost Impacts

One new Hetzner `cax11` (ARM64) host + one `hcloud_volume.inngest_redis` (default 10 GB, AOF).
No new SaaS/vendor: reuses the existing free-tier `betteruptime_heartbeat.inngest_prd`;
`betteruptime_policy` stays gated on `var.betterstack_paid_tier`. Prices reflect training data —
verify at Hetzner before apply. Record the recurring host+volume line in
`knowledge-base/operations/expenses.md` at ship (`wg-record-recurring-vendor-expense-before-ready`).

## NFR Impacts

Improves the "exactly-once scheduling under active-active web" property from **structurally
impossible** to **enforced-by-topology** (the load-bearing goal). Regresses durable-trigger
**availability** from potentially-2 to definitely-1 (SPOF) — a stated, accepted single-user-incident
tradeoff, restored to HA at #6185. No change to data-residency (state stays in the EU Supabase
project + host-local Redis).

## Principle Alignment

- **AP (Terraform-only infra):** Aligned — the host/volume/network/firewall land in the existing
  web-platform Terraform root (no new attestation), cloud-init-only apply (no `remote-exec`).
- **AP (Doppler secrets):** Aligned + hardened — a dedicated `soleur-inngest` project replaces the
  non-isolating branch-config pattern (#6122 precedent).
- **AP (no-SSH runbooks):** Aligned — remediation is via `apply_target=inngest-host` dispatch +
  the private-net inventory hook; no `ssh` in any new runbook (AC9).
- **AP (fail-loud observability):** Aligned at the LIVE (post-cutover) state — heartbeat pushed
  FROM the inngest host, missed heartbeat → Better Stack + P1; the soak probe fail-closed via
  Follow-Through Enrollment. **Phase-1 caveat — RESOLVED (#6197):** the Vector journal→**Better
  Stack Logs** shipper (NOT Sentry — Vector pivoted Sentry→Better Stack in #4273/#5526; the earlier
  "Sentry" prose here was stale) is now WIRED on this cax11/ARM64 host: the Vector install is
  arch-parameterized (`VECTOR_CLI_ARCH` + an `aarch64-unknown-linux-musl` triple map, mirroring the
  Inngest-CLI arm64 pattern), an arm64 Vector SHA is pinned in `vector.tf`, and `BETTERSTACK_LOGS_TOKEN`
  is provisioned into the isolated `soleur-inngest/prd` project via a `doppler_secret` (Approach B —
  a sensitive no-default `var.betterstack_logs_token` from `prd_terraform`, so only the one 24-char
  token enters shared tfstate, NOT the full `soleur/prd` map). The boot isolation self-check
  (`cloud-init-inngest.yml`) now admits `BETTERSTACK_LOGS_TOKEN` as a TOP-LEVEL allowlist member
  (dark-boot secret count 4→5, live 5→6; live is now 7 — see below); its admission criterion is "names this host's runtime
  consumes" (not `INNGEST_`-prefixed). During the dark window the host still does not push the prod
  heartbeat (out-of-band `INNGEST_HEARTBEAT_URL` set only at cutover, to avoid dual-pusher masking of
  the still-serving co-located scheduler — review #6180), so a DARK, inert host that boot-bricks or
  errors is surfaced at the Phase-2 pre-flight registry-empty check + the in-surface bootstrap-stderr
  lines (deploy-status endpoint), not by continuous monitoring. The shipper is wired ahead of the
  Phase-2 cutover (when this becomes the live scheduler) — the alignment claim above holds from cutover.
- **Amendment (#6178, 2026-07-23) — the allowlist must admit the CONTROL-PLANE names too, and the
  boot-brick is NOT loud.** `op=arm` writes `INNGEST_CUTOVER_FLIP` into this same isolated project,
  so the live count is **7**, not 6 (`INNGEST_CONFIG_DIGEST` makes 8 once `inngest-config-digest.tf`
  applies). The regex omitted `CUTOVER_FLIP`, so from the moment the cutover was armed every
  re-provision FATALed the exact-set check — no Vector, no inngest-server, no flip timer. The flip
  could therefore never run, and because Vector is installed BY the bootstrap the check gates, the
  failure shipped nothing off-box: it was silent for hours until the `SOLEUR_INNGEST_BOOT_STAGE`
  phone-home (#6702, curl-direct and Vector-independent) named `isolation-check-FAILED`.
  Two consequences worth recording against the #6197 reasoning above: (a) "a loud boot-brick beats a
  silent observability blind spot" does not hold as stated — here the boot-brick *was* the blind spot,
  because the shipper is downstream of the gate; (b) an exact-set allowlist makes the *safe* operation
  (adding a legitimate secret) fail closed, and that is precisely what the control plane does at
  runtime. Follow-ups filed: alarm on `SOLEUR_INNGEST_BOOT_STAGE`; derive the allowlist from the
  declared writers instead of hand-maintaining it; consider moving FSM/control state out of the
  secret project entirely.
- **Apply-path constraint (recorded #6197):** the additive-only `apply_target=inngest-host` dispatch
  CANNOT force-replace the host (its destroy-guard aborts on any delete), so a cloud-init/bootstrap
  change that force-replaces `hcloud_server.inngest` rides a NEW scoped `apply_target=inngest-host-replace`
  dispatch (mirroring `web-2-recreate`; a sourced gate permits exactly the server + its 2 id-referencing
  dependents and PRESERVES the durable Redis AOF volume `hcloud_volume.inngest_redis`). A net-new host
  (sub-case where the host is not yet in tfstate) instead rides the additive `inngest-host` create.

## Diagram

C4 container view edited in-place (`model.c4`): the `inngest` container technology →
`"Dedicated Hetzner host, private-net 10.0.1.40:8288/:8289"` (loopback string removed, AC5);
`api -> inngest` → `"HTTP private-net :8288"`; `hetzner -> inngest` and `doppler -> inngest`
annotated for the dedicated host + the `soleur-inngest` Doppler project. No new container/deployment
node (the model does not distinguish deployment nodes). Run `c4-code-syntax.test.ts` +
`c4-render.test.ts`.

**No C4 change from the Decision 6a amendment (Ref #6178).** The cutover-flip oneshot is an
**internal control mechanism on the already-modeled `inngest` node** — it adds no new
actor/external-system/data-store and no new access edge (it reuses the modeled
`inngestPostgres`/`inngestRedis` and the unchanged `api → inngest` relationship). Verified against
all three `.c4` files; the amendment touches no `.c4` prose.

## Addendum (2026-07-08) — dual-arch provisioning; provisioned amd64/cpx22

At Phase-2 provision time, Hetzner `cax11` (arm64/Ampere) was **out of stock across all EU
datacenters** (nbg1/hel1/fsn1) — as were the cheap Intel `cx*` types — so the initial
`apply_target=inngest-host` dispatch failed with `resource_unavailable`. The cheapest
in-stock 4 GB amd64 type was `cpx22` (~€19.49/mo vs cax11's ~€5.99/mo).

Resolution: the host was made **dual-arch**, mirroring the zot-registry pattern —
`local.inngest_arch = startswith(var.inngest_server_type, "cax") ? "arm64" : "amd64"` selects
the arch-matched inngest-CLI / Vector / Doppler-CLI download checksums. `var.inngest_server_type`
default flipped `cax11` → `cpx22`, so it currently provisions **amd64 (cpx22)**. Arch is **not
load-bearing** for this singleton scheduler (see Decision), so the earlier sections' `cax11`/ARM64
references describe the original intent, not the deployed reality. The host reverts to cax11
(cheaper) when Ampere restocks, via a host replace (`inngest-host-replace-gate`). See #6178.

## Addendum (2026-07-09) — git-data is the third host to adopt the scoped `-replace` dispatch (#6242)

`inngest-host-replace` (this ADR) was the **second** application of the scoped-`-replace`
non-SSH reprovision-dispatch mechanism (ADR-096's `registry-host-replace` was the first). #6242
adds **`git-data-host-replace`** as the **third**: a `workflow_dispatch` job running a scoped,
destroy-guarded `terraform apply -replace='hcloud_server.git_data'` (server + private NIC + BOTH
data volume attachments + firewall attachment; both `hcloud_volume.git_data*` and the LUKS
passphrase preserved by OMISSION). It closes git-data's standing zero-non-SSH-reprovision-capability
gap on the fleet's most irreplaceable data store.

This is a **re-application** of the established mechanism, not a novel decision — so it carries no
new ordinal of its own. The genuinely-new cross-cutting rule extracted from the #6238 recurrence
(a boot-armed non-paused heartbeat MUST have a mechanically-guarded reprovision path) is recorded
separately in **ADR-103**, whose `heartbeat-reprovision-parity` CI guard enforces it.

## Addendum (2026-07-15) — the dark backend is **soleur-dev**, and that co-tenancy is transient

**The fact, recorded here because it previously lived ONLY in a Terraform comment**
(`apps/web-platform/infra/inngest.tf:234-235`) and in a Doppler secret's value — neither of which
is a place an architecture reader looks:

> Until the cutover flips it, the dedicated Inngest host's **dark** Postgres backend is the
> **soleur-dev** Supabase project (`mlwiodleouzwniehynfz`), reached through its session pooler as
> username `postgres.mlwiodleouzwniehynfz`. `INNGEST_POSTGRES_URI` in Doppler `soleur-inngest/prd`
> resolves there. It is **not** "a distinct DB on soleur-inngest-prd".

**Why this matters beyond bookkeeping.** soleur-dev is the **app's dev project**. Pointing the dark
backend at it made that project **co-tenanted**: goose ran 2026-07-10 and created 14 Inngest tables
in the same `public` schema as the web-platform app's 52 dev tables. Two consequences followed, both
now closed:

1. **A live anon-write exposure.** Supabase default privileges auto-granted `anon`/`authenticated`
   full DML on the new tables, and soleur-dev's anon key **ships to browsers**. An anonymous caller
   held INSERT/UPDATE/DELETE/**TRUNCATE** on this host's scheduler state (advisor 2026-07-12; a
   `GET /rest/v1/apps` returned 310 bytes of real rows). Remediated by the table-scoped
   `0002_dev_inngest_tables_lockdown.sql` — see **ADR-030 I8** (by filename:
   `ADR-030-inngest-as-durable-trigger-layer.md`; the `ADR-030` ID is ambiguous, two files claim it).
2. **The existing prd lockdown became unsafe to point anywhere else.** `0001`'s Inngest-sentinel
   preflight infers *"goose tables exist ⟹ Inngest-only project"* — which the dark backend
   **falsified**, since soleur-dev satisfies it while hosting an entire app. Enforcement on a
   co-tenanted project MUST be table-scoped; see I8.

**Transient — with an atomic retirement.** This co-tenancy ends when `cutover-inngest.yml`'s
`op=arm` writes the prod DSN. The 14 tables then become orphans on the dev project and are dropped
in a tracked follow-up, which must retire `0002` + `apply-inngest-rls-dev.yml` **in the same change
as (or before) the drop** — otherwise `0002`'s positive sentinel RAISEs forever. The quieter failure
is worse: if the cutover lands and the drop does not, the sentinel still passes, the gate reports
`violations=0`, and the workflow stays **green forever defending a co-tenancy that no longer
exists**. Green cruft never annunciates. (Contrary to an earlier belief, soleur-dev is **not** a
rollback target: `op=arm` overwrites `INNGEST_POSTGRES_URI`, and the `rollback` arm writes only
`INNGEST_CUTOVER_FLIP` — no code path restores the dark DSN. The reason not to drop early is simply
that the dark host is **live** against soleur-dev until the flip.)

## Addendum — 2026-08-12 (#7228) — the cutover did not hold, and the soak never started

Appended rather than folded into the body above: everything before this section describes the
system this ADR **decided to build**, and it remains the accurate record of that decision. This
section records what the system **actually did**, which is a different claim, and one that any
reader of the sections above needs before acting on them.

**Measured, not inferred.** The dedicated host (`soleur-inngest`, 10.0.1.40, created
2026-07-30T15:13:06Z) boots and runs but has never bound `:8288`. It has shipped **zero** rows to
Better Stack; the web host's dispatches to it fail `connect ECONNREFUSED` at roughly 600 rows/hour
(re-measured 2026-08-11 12:15). `INNGEST_CUTOVER_FLIP` rests at **`rollback`** — not
`rolled-back`: run 31486949232 wrote the brake and then failed to confirm the terminal state
within 600s, because the confirmation is performed by the on-host FSM and shipped by the on-host
shipper, and the host ships nothing. It fail-closed correctly and withheld the second half.

**Consequences for the sections above, stated explicitly:**

1. **The Phase-4 soak never started.** Any statement in this ADR written in the present tense
   about a running dedicated scheduler describes an intention, not an observation.
2. **The co-located web-host Inngest is still the live scheduler.** It holds the entire function
   registry and is actively firing crons, which is why the 53 registered crons were **unaffected**
   by this incident (execution is pinned to web-1, #7230) while every *app-originated* event
   dispatch failed. The blast radius was fleet-wide for dispatch, not inbound-email only.
3. **Decision 6a's completion gate was not sufficient**, and is corrected in place above rather
   than here — the corrections belong with the decision they modify.
4. **The root cause of the bind failure is UNKNOWN and is deliberately not guessed at.** The
   deciding datum was an eight-marker `SOLEUR_INNGEST_BOOT_STAGE` boot trace whose sink retention
   is ~3 days against a 12-day-old boot: it is irrecoverable by construction, so no query can
   return it. Recording a plausible cause here would be the failure mode this project has
   already paid for once (`2026-07-16-refuting-a-hypothesis-by-reasoning-while-its-discriminator-is-invisible.md`).
   Resolution is a **diagnostic boot** — a guard-permitted start against a non-prod backend, so
   `is_prod=false` takes the guard's ALLOW arm and the host can attempt a bind and emit a
   discriminating `net-health` row with no path to a second prod scheduler. Tracked as **#7462**.

**What #7228's PR changed, and what it deliberately did not.** It ships detection that does not
depend on the broken host (a consumer-side probe on the web host, so it works the day it merges,
with no host replace), makes the host diagnosable when it is next replaced, and makes the
re-cutover safe. It does **not** restore the host: that is #7462, and #7228 / #6617 / #7308 are
therefore cited as `Ref` rather than closed by it. The twelve days of failed dispatches are
**accepted as lost** by operator decision (2026-08-11) — a decision, not an omission; no replay,
backfill or dead-letter path is in scope. An interim `INNGEST_BASE_URL` repoint was also declined,
deliberately: the dedicated host is to be fixed properly rather than returned to the co-located
operating point.

## Addendum — 2026-08-20 (#7462) — `op=arm` is idempotent, and the prod DSN in the dark slot is the steady state

Appended rather than folded into the 2026-07-15 addendum above: that addendum remains the accurate
record of what was decided and of the co-tenancy as it stood. This section records a consequence it
predicted in parentheses and treated as a footnote, which turned out to be load-bearing.

**What that addendum got right, and what followed from it.** It states: *"soleur-dev is not a
rollback target: `op=arm` overwrites `INNGEST_POSTGRES_URI`, and the `rollback` arm writes only
`INNGEST_CUTOVER_FLIP` — no code path restores the dark DSN."* Both halves are correct. The
consequence is that after the FIRST successful arm the dark slot holds the prod DSN permanently.

An `op=arm` succeeded on **2026-07-23T15:46Z** (Doppler config log for `soleur-inngest/prd`: three
writes inside one second by `user=inngest-cutover-arm` — the DSN, the heartbeat URL, and the flag).
Measured 2026-08-20, value-silently: `soleur-inngest/prd` and `soleur/prd_terraform`
`INNGEST_POSTGRES_URI` are byte-identical (sha256 prefix `7968f3d658c2`), both carrying the prod
project ref and neither carrying soleur-dev's.

**What broke.** G3 refused whenever the value it was about to write already equalled the value in
place. That condition became permanently true on 2026-07-23, so every subsequent arm was refused
regardless of readiness — the cutover could not be re-armed after a rollback, which is precisely
what rollback exists to allow. It blocked the 2026-08-20 attempt, at the cost of a ~7m38s web
scheduler gap and one missed timer tick.

**The decision.** `op=arm` is now **idempotent**. When the target value is already in place, G3
returns `skip-already-current` and the arm PROCEEDS. The DSN write is **not** skipped — an
earlier revision of this change branched the write on that outcome and the branch was removed
before merge: inverting its polarity skipped the write on the FIRST-arm transition, booting the
host onto the dark backend while reporting success, with the whole suite green. All three prod
writes are unconditional, which is strictly stronger — the arm ESTABLISHES the invariant rather
than observing it. Do not reintroduce the branch. The
heartbeat write and the `armed` write still run — skipping those would convert a successful arm into
a silent no-op.

**Why relaxing that guard costs no safety.** The hazard G3's own error text named ("would flip onto
the DARK backend") is held entirely by the positive prod-project pin evaluated immediately before it:
the dark backend is a *distinct Supabase project* and cannot carry the prod ref, so a value that
passes the pin routes to the prod project. "Prod by construction" was too strong as originally
written and is corrected here: the first two forms of the pin were defeated — a bare `*<ref>*`
substring accepted the ref in a password or query parameter, and pinning the pooler USERNAME
accepted `postgres.<prod-ref>` in front of ANY host, including `db.<dev-ref>.supabase.co`. The
shipped pin anchors the AUTHORITY (scheme + user + Supabase host suffix + port), requires exactly
one `@`, and rejects `,` and `host=`; twelve bypasses are permanent must-REFUSE fixtures. The equality test contributed nothing to that. The FLUSHALL
hazard is held by the monotonic latch in `inngest-cutover-flip.sh` (#7228 P0-5) — recorded **at the
flush** rather than at completion, fatal if unrecordable, and fronted by a durability gate that
refuses to flush when the latch cannot be durably written. Re-arming over an in-flight or completed
flip is held by G1. None of those changed.

The residual concentration is deliberate and worth stating: the prod project-ref pin is now the sole
guard against arming onto a non-prod Postgres. That is why the decision was extracted into a pure
`g3_decide` function with a mutation-tested suite — deleting the pin reddens the build.

**Two corrections to the record.**

1. **The diagnostic-boot premise is false — and it is stated INSIDE this ADR, not only in #7462's
   runbook.** The 2026-08-12 addendum above says verbatim: *"Resolution is a diagnostic boot — a
   guard-permitted start against a non-prod backend, so `is_prod=false` takes the guard's ALLOW arm."*
   Read that clause as SUPERSEDED. Only its first half is wrong: the backend is prod, and has been
   since 2026-07-23. The diagnostic boot itself still works, by a different mechanism than that
   sentence describes — `inngest-server-flip-guard.sh` derives `is_prod=false` from the unit file's
   SQLite-only sentinel, never from the DSN's value — so #7462's resolution path is intact. A reader
   of the correction alone would wrongly conclude it is dead. Anything reasoning from "the dark host
   points at soleur-dev" is reasoning about the system as it was before that date.
1a. **`op=arm` never read `INNGEST_DIAGNOSTIC_BOOT` until this change.** `inngest-bootstrap.sh` states
   the precondition in prose — *"This is NOT a cutover state: clear INNGEST_DIAGNOSTIC_BOOT before
   arming"* — and nothing enforced it; measured 2026-08-20, the flag was live at `1` and the arm
   contained zero references to it. Arming in that state would have run the FSM to `done`, quiescing
   the web scheduler and cutting over to a host whose ExecStart is SQLite-only with `--sdk-url` on a
   closed loopback port, i.e. serving no registry, while reporting success. G3.6 now refuses before
   any write.
2. **The prod DSN resting in the dark slot is the documented post-first-arm steady state, not drift
   to be corrected.** Restoring the soleur-dev DSN would re-create the co-tenancy this ADR wants
   retired and would be undone by the next arm anyway.

**Unchanged.** The soleur-dev co-tenancy defences (`0002_dev_inngest_tables_lockdown.sql`,
`apply-inngest-rls-dev.yml`) remain live and correct: the cutover has not held, so the retirement
sequencing described in the 2026-07-15 addendum still applies — but NOT unmodified, and the
difference is recorded rather than substituted silently. That addendum names its trigger as
"`op=arm` writes the prod DSN", and by that wording the trigger FIRED on 2026-07-23 and the
retirement was due. The condition that actually governs is the stricter one the follow-through
already uses (`scripts/followthroughs/inngest-rls-drop-6488.sh`): the flip reached `done` AND the
DSN is not the dev ref AND the soak elapsed. Read the 2026-07-15 trigger as superseded by that.
Its closing parenthetical — "the dark host is live against soleur-dev until the flip" — is also
dead: the host has never bound `:8288`. The conclusion (do not drop early) survives on the
different ground that the 14 tables still physically exist on soleur-dev. The forward/reverse
asymmetry for `INNGEST_POSTGRES_URI` is now deliberate rather than an omission — idempotence makes an
inverse unnecessary, which is why one was not added.

### `cloud-init-inngest.yml`'s AC-DARK criterion is stale, and is recorded here rather than corrected there

The dedicated host's cloud-init carries an acceptance criterion in its header:

> DARK-ON-PROVISION (AC-DARK): INNGEST_POSTGRES_URI (out-of-band in the soleur-inngest
> prd config) points at a distinct NON-PROD Postgres at provision → zero prod crons.

The first clause has been false since 2026-07-23T15:46Z, for the reason this addendum gives
throughout: `op=arm` overwrote that value with the prod DSN and `op=rollback` has no inverse. A
host provisioned today reads the prod DSN out of `soleur-inngest/prd`, so `inngest-bootstrap.sh`
renders the DURABLE-backend ExecStart and the host is not dark by that mechanism at all.

**The criterion's CONCLUSION still holds, by a different mechanism, and the substitution is the
part worth recording.** Darkness now comes from `inngest-server-flip-guard.sh`, not from the DSN:
it derives `is_prod` from the presence of `--postgres-max-open-conns` in the installed unit, and
refuses any prod-URI start whose `INNGEST_CUTOVER_FLIP` is outside `{armed,flipping,flushed,done}`
(its own header states this as "refuses EVERY prod-URI start on the dedicated host"). The live
flag is `rolled-back`, which is outside that set, so a freshly provisioned host would render a
prod-backed ExecStart and then be refused at start. "Zero prod crons at provision" survives;
"because the DSN is non-prod" does not. Anyone re-deriving AC-DARK from the DSN — a verification
script, a runbook step, a future ADR — is reading a mechanism that no longer carries the property.

**Why the file is not edited.** `inngest-host.tf` renders it through
`user_data = base64gzip(templatefile("${path.module}/cloud-init-inngest.yml", …))` on
`hcloud_server.inngest`. `user_data` is ForceNew, and that resource deliberately carries **no**
`lifecycle.ignore_changes = [user_data]` — the file says so twice, once at the resource ("Deliberately
NO lifecycle.ignore_changes=[user_data] … this host is the SOLE scheduler, so every cloud-init edit
force-replaces it → a cron-outage window — gate all cloud-init edits to the maintenance-window
`apply_target=inngest-host` dispatch") and once where `ssh_keys` IS ignored ("Deliberately NOT
widened to user_data"). Terraform diffs the rendered bytes, so a **comment-only** edit is
indistinguishable from a functional one: it arms a force-replace of the fleet's sole scheduler.

That is not a merge-time hazard — none of `inngest-host.tf`'s resources sit in the per-PR CI
`-target=` list — but it is a real one on the next `apply_target=inngest-host` dispatch, the drift
detector, or any untargeted apply, i.e. on a path an operator may take for an unrelated reason and
would not expect to be carrying a stale-comment fix. Correcting a comment is not worth arming that.

**Disposition.** No issue is filed: the four deferral criteria have no slot for "correct, cheap, and
unsafe to deliver until an unrelated window opens", which is the signal it belongs in the record
rather than the backlog. The correction rides the next `inngest-host-replace` / maintenance-window
edit to that file — whoever opens it should fold in the AC-DARK rewrite, and this section is what
tells them to. Until then this ADR is the governing statement, and the header comment is to be read
as superseded on its first clause.

### ADR-105's `default_pool_size = 30` arithmetic is NOT falsified — measured, not assumed

The review that produced this addendum flagged `inngest.tf`'s claim that post-flip "the dedicated
host (10.0.1.40) uses its OWN dark pooler (soleur-dev), so prod-pooler inngest load goes to ~0",
and asked whether re-deriving ADR-105's connection budget was a separate finding riding on the
doc sweep. It is not, and the check is worth recording so it is not re-opened.

ADR-105 never rested on that sentence. Its Precondition section names the durable resolution as
"complete #6178 … collapses to **one** prod-pool writer permanently" — one, not zero — and its
arithmetic is a single writer at `P × 5 ≤ 20` against `pool_size` 30, valid for any `P ≤ 4`. The
post-flip operating point produced by the prod DSN resting in the dark slot is *exactly* that: the
cutover stops both co-located inngests, leaving the dedicated host as the sole writer, and that
host honours the cap (`inngest-bootstrap.sh` writes `--postgres-max-open-conns` into the
durable-backend ExecStart — the same flag `inngest-server-flip-guard.sh` and `inngest-inventory.sh`
use as their durability sentinel, so its presence there is independently pinned).

So the falsified claim is `inngest.tf`'s alone, and it was already inconsistent with the ADR it
anchors *before* the 2026-07-23 write made it stale — "~0" contradicts "one writer" in either
world. Correcting the comment RECONCILES the two documents; it does not obsolete either, and no
budget re-derivation follows. Recorded as a negative result rather than dropped silently: a future
reader hitting the same sentence should be able to find that the question was asked and settled,
rather than re-run the arithmetic.

## Addendum — 2026-08-25 (#7674) — code delivery to this host is replace-only, and "host dark" is not "query finds nothing"

Three records, all from measurement rather than reasoning. None amends a Decision; they name
standing properties that were being rediscovered incident by incident.

### 1. Code delivery to the dedicated host is REPLACE-ONLY (a standing constraint)

Every on-host asset — `inngest-server-probe.sh`, `cat-inngest-cutover-state.sh`, `vector.toml`,
`inngest-cutover-flip.sh`, the flip guard — is baked into the OCI bootstrap image and pulled by a
**digest literal pinned inside `apps/web-platform/infra/cloud-init-inngest.yml`**. That literal
lives in `user_data`, which is ForceNew on `hcloud_server.inngest` with **no `ignore_changes`**.

`deploy-inngest-image.yml` does **not** reach this host: it POSTs to the *web* host's
`deploy.soleur.ai/hooks/deploy`, and `ci-deploy.sh`'s inngest arm says so in two places.

**Therefore there is no no-SSH code-delivery path to 10.0.1.40 that does not force-replace the
fleet's sole scheduler** — and, because the trigger is the rendered bytes of `user_data`, that
includes a **comment-only edit** to the cloud-init file.

The consequence is architectural, not procedural: any capability that requires *new code on the
host* cannot ship incrementally. It is replace-coupled, and a PR that proposes one must either
carry a replace window or defer. Repo-side deliverables (gates, readers, workflow arms) are the
only ones that land independently. This was rediscovered during #7674 while scoping a webhook that
turned out to be undeliverable for exactly this reason (see 3).

### 2. "The host is dark" and "the query finds nothing" are DIFFERENT failures, and were conflated

The 2026-07 G6 confirm timeout was attributed to "the host ships nothing". That attribution does
**not** generalise, and treating it as general is what let a fail-open stand for a month.

Measured 2026-08-25: the host ships **~2,040 rows/day** (`inngest-cutover-flip`, ~1.4/min sustained
— 170 rows in a 2h window, verified arriving), while G3.7's query — over that same live channel — returns **0 rows at 7d, 30d
and 365d**. Both statements are true simultaneously. A reader that cannot separate them reports
`clear` (full coverage) on a question it has no evidence for, which is precisely what G3.7 did.

The general form: **absence of matching rows is a statement about the QUERY, never about the host,
unless the host's liveness has been independently established.** Any future no-SSH gate that
refuses-or-proceeds on a row count needs a second signal answering "is this host audible at all?",
or it is fail-open by construction. An empty result and a dead channel are indistinguishable at the
call site, and the empty result is the reassuring one.

### 3. G3.7's two-signal design, and the webhook alternative RE-REJECTED

G3.7 now derives two independent signals — `L` (latch evidence) and `H` (this host's liveness
inside a 15-minute window) — and carries a fourth outcome, `silent`, for `(L=0, H=0)`. `silent` is
kept distinct from `unreadable` because the remediations are disjoint: `unreadable` points at
`BETTERSTACK_QUERY_*` credentials, `silent` points at the host having gone dark. A non-decimal `H`
therefore routes to `unreadable` and never to `silent`.

`clear` remains a **WEAK** verdict and is documented as such at the gate: Better Stack retention
against a 365d window is UNMEASURED (a `--limit`-bound query cannot measure a retention floor when
the channel saturates the window), so `clear` means "the host is reporting and no flush evidence is
visible", not "no flush has happened". The on-host monotonic latch remains the authority; this gate
can only ever ADD a refusal.

**The webhook alternative was raised again and rejected again.** #7674's brief proposed exposing
`cat-inngest-cutover-state.sh` behind a webhook id to read the `/mnt/data` latch on demand. That is
the alternative this ADR already rejected by name — *"a dedicated-host webhook reached via web-host
fan-out … a new inbound control plane on the deny-all-public singleton enlarges its attack surface
(SEC-H2)"* — and Decision 6a's "no `adnanh/webhook` / `hooks.json`" stands unamended. It is also
undeliverable under (1) above without a host replace. The operator was given both the substitution
and the build-it-anyway option on 2026-08-25 and chose the substitution: the intent is met over the
transport this ADR already adopted (on-host Vector → Better Stack journald), at the cost of losing
an on-demand read of the latch record's verbatim contents.

### What remains open

There is still **no `apply_target` that recuts `/mnt/data`**. A host replace re-attaches the same
volume (measured: volume `106261946`, created 2026-07-07, attached to a host created 2026-08-20,
latch intact), and `op=verify-wiped-volume` wipes `/var/lib/inngest`. So a standing flush latch has
no in-repo remediation today. The `inngest-volume-recut` design — five guard layers including a
"host is dark" pre-flight refusal absent from the `workspaces-luks-recut` template it is modelled
on, behind the existing `inngest-cutover` required-reviewer environment — is complete and tracked
for the PR that opens the cutover window. It is deliberately not built inert: its guards can only
be graded against synthesized fixtures until a real dispatch exists.

## Addendum — 2026-09-03 (#7761) — a Doppler config is an untrusted NAME-space, not only an untrusted value-space

This amends the trust model this ADR records, rather than minting a new ordinal: the change is a
divergence from a boundary already stated here, and it is continuous with the 2026-08-25 (#7674)
addendum's replace-only delivery constraint, which this change obeys rather than restates.

### 1. What was wrong

This ADR and `model.c4`'s `doppler -> inngest` edge both presented the dedicated `soleur-inngest`
project isolation as the safety property for the dedicated host's credential. Isolation is real and
worth having, but it bounds **which secrets exist** — it says nothing about **what a writer to that
project can cause the host to do**.

`inngest-cutover-flip.service` ran as root with a bare `doppler run --config prd`, which injects the
*whole* config into the process environment. `inngest-cutover-flip.sh` reads its fixture seams
straight from that environment, and several of those seams are **executed**
(`CUTOVER_REDIS_CLI_CMD`, `CUTOVER_SYSTEMCTL_CMD`, `CUTOVER_FLAG_SET_CMD`, `CUTOVER_LOGGER_CMD`,
`CUTOVER_CURL_CMD`). Each is a legal Doppler secret name. So **write access to the
`soleur-inngest/prd` config was arbitrary command execution as root** on the dedicated host at the
next 30-second timer fire — inside the same unit that performs the irreversible `FLUSHALL` and
writes the flush latch.

The exposure was armed rather than latent: the host is live, the timer fires every 30 seconds, and
the config carries the production Postgres DSN.

### 2. The decision

**A Doppler config is an untrusted name-space for host units, not only an untrusted value-space.**

Two consequences, and they are not interchangeable — they close different holes:

1. **A `doppler run` unit enumerates what it injects.** `--only-secrets` filters *before* `exec`,
   which makes it the only mechanism that reaches the names bash honours without the script ever
   naming them — `BASH_ENV`, `PATH`, `LD_PRELOAD`, `IFS`. Measured against live Doppler on
   2026-09-03: the bare form injected 10 names including `INNGEST_POSTGRES_URI`; the bounded form
   injects `INNGEST_CUTOVER_FLIP` and `INNGEST_REDIS_PASSWORD`.
2. **A script whose behaviour an environment value can redirect gates that value on something the
   secrets store cannot produce.** Here that is argv: the seams are honoured only under
   `--fixture-seams`. An environment-keyed sentinel would have been forgeable by exactly the writer
   being excluded.

Neither half is sufficient alone. The unit's bound cannot express "this name is a test seam"; the
script's gate cannot reach the names bash consumes on its own.

`--no-exit-on-missing-only-secrets` is set on this unit and diverges from house convention
deliberately. `INNGEST_CUTOVER_FLIP` is legitimately **absent** on a pre-arm host — a designed FSM
state, not an error — and measured, `doppler run` exits 1 on a listed-but-absent name, which would
stop the 30-second poll dead. The trade is that a mis-authored list degrades quietly instead of
loudly, which is why **these lists are authored and commented, never derived**: two independent
exhaustive derivations over the same sibling scripts disagreed in both directions, and the misses
are invisible at run time. It is not wholly silent — `doppler` still emits a `Warning:` naming the
missing secret, and that rides journald to Better Stack.

### 3. The invariant's stated limit

`--only-secrets` **cannot** bound a unit whose secret *name* is per-host. A tracked unit holds a
*variable* name (`${!WEB_ZOT_CONSUMER_URL_KEY}`), never the secret's name, so there is nothing to
enumerate — that alone is the limit, and it is sufficient.

An earlier revision of this addendum also argued "the flag is fail-closed on a listed-but-absent
name, so the same unit shipped to a second web host would break." **That is refuted two paragraphs
above**, where this same decision ships `--no-exit-on-missing-only-secrets` and thereby makes the
flag fail-OPEN. It is recorded here as removed rather than silently deleted, because it is the
rationale a future author would route around using the very flag this ADR adopts.

Measured correction to the exemption's scope: only **two** of the four probe units are per-host
today (`server.tf` builds `WEB_NIC_GUARD_URL_KEY` and `WEB_ZOT_CONSUMER_URL_KEY` as
`<NAME>_${upper(...)}`); the inngest and git-data keys are identity mappings, because there is one
of each host. The exemption holds for all four on the never-named-in-the-unit ground, and the other
two become per-host on the multi-host path the fleet is opening.

The four indirect-name probe units are therefore a **recorded exemption class**, not a false
positive to be predicated away: `web-zot-consumer-probe.service`, `inngest-consumer-probe.service`,
`web-git-data-probe.service`, `web-private-nic-guard.service`. They resolve their own secret by
indirect expansion over a per-host key Terraform bakes in. Bounding them needs a different
mechanism. This is stated here so it is a known boundary rather than something a future author
discovers as a red build.

### 4. Scope actually delivered

This addendum records the decision fleet-wide; the **remediation shipped on one host**. Four sibling
`doppler run`-wrapped root units whose scripts take a command from the environment remain unbounded
— `container-restart-monitor.service`, `cron-egress-firewall.service`, `cron-egress-resolve.service`
and `git-data-gc.service` — and they are tracked separately. They were split out rather than bundled
because this change's delivery path (`apply_target=inngest-host`) reaches none of them: bundling
would have merged them green and left them undeployed, reproducing the exact failure mode the
rollout phase exists to prevent.

**Sequencing, corrected against the live estate.** An earlier revision of this addendum said
`git-data-gc.service` was "the largest single narrowing available" and should be sequenced first,
on the ground that it injects "roughly 129 secrets … into a script running on the host that holds
every connected user's source code". That figure was uncited and the present tense is wrong.
Measured 2026-09-03: `doppler configs -p soleur` returns 13 configs and **`prd_git_data` is not
among them** (a direct read fails `Could not find requested config`), and `knowledge-base/operations/expenses.md`
records the git-data host as PHANTOM — "this host has NEVER existed … re-verified absent from
Terraform state 2026-07-27" — with no birth route at all (#6977). So that unit injects nothing
today, because neither its host nor its config exists.

The branch-config inheritance finding itself stands (`knowledge-base/project/learnings/security-issues/2026-07-07-doppler-branch-config-does-not-isolate-secrets.md`,
audited under #6167): a branch config under `prd` resolves the whole root, which today carries
**130** names (measured). It is the right reason to bound `git-data-gc` **before** the host is ever
born — cheaper then than after — but it is a pre-birth hardening item, not a live exposure, and it
must not be described as one. The **live** members of this set are the three web-host units.

## Addendum — 2026-09-11 (#8054) — "host dark" is a positive reading, and `op=execute` 2.0 accepts it

The 2026-08-25 addendum decided that *"host dark" is not "query finds nothing"*. This is its
continuation: what a positive reading of darkness IS, and that the cutover's own pre-flight now
accepts one. Eight records, each measured on 2026-09-10/11 against host 165451537
(`boot_id=402c0d5b…`, `probe_schema=8`) unless stated otherwise.

### 1. The P1-5 guard and 2.0 were written against different worlds — the guard is right

`op=execute` step 2.0 required the webhook's GQL forward to the dedicated host to answer HTTP 200
with `registry_empty=true`. `inngest-server-flip-guard.sh` (P1-5) refuses a prod-URI start while
`INNGEST_CUTOVER_FLIP ∉ {armed, flipping, flushed, done}`; every pre-arm value is outside that set,
and the flag leaves it only via `op=arm`, which runs AFTER execute. So on the first execute of a
cutover the host is dark BY DESIGN and 2.0 exited 1 (run 34529824513: `HTTP 500 …
errors=["__FETCH_FAILED__"]`; the host's own line: `BLOCK: prod Postgres URI with cutover
flag='aborted' not in {armed,flipping,flushed,done}`). 2.0's remediation step (2) — "stop the dark
inngest-server so nothing re-syncs functions" — presumed a running-but-unarmed host, the world
before P1-5. The guard is the correct component; 2.0 was never updated to match it. Same class as
#8017: a predicate written against a world the surrounding guards later changed, failing closed and
so going unnoticed until someone ran it.

### 2. 2.0's property, restated

*The dedicated host is not carrying a function registry that could double-fire.* Two readings
satisfy it: the host **answered and reported an empty registry** (the pre-existing arm, unchanged
and still reachable — the wiring suite renders it), or the host is **positively dark** — it cannot
start, so it cannot register anything. Silence satisfies neither: a host that emits nothing has an
UNKNOWN state, and 2.0 refuses it (`silent`) exactly as Guard 2 of the recut does.

### 3. The probe row's own `cutover_flag` is the P1-5 cause, without a join

`SOLEUR_INNGEST_SERVER_PROBE` at `probe_schema=8` carries, on ONE row, `http_code=000`,
`server_active` (measured `activating` — the refuse loop never settles to `inactive`),
`registry_fns=__UNREADABLE__` and `cutover_flag`. The flag is graded as a **positive allowlist**
`{aborted, rolled-back}`; the arm set `{armed, flipping, flushed, done}` names its own remedy
(`flag_armed`); anything else — `unknown`, `rollback`, empty, absent — is `flag_unreadable`. The
G20 lesson applies: the empty string was once an accepting value in this lib. The allowlist is
defined ONCE (`_erg_flag_class`) and the wiring suite asserts it set-equal to the flip guard's own
`case` arm, because the partition already drifted once (#6553 added `flushed`).

### 4. The flip FSM's heartbeat is the freshness bridge — freshness, not corroboration

The probe row is hourly, so alone it proves darkness as of up to 90 minutes ago.
`inngest-cutover-flip.timer` fires every 30 s and the FSM emits one JSON line per tick on EVERY
flag, terminal ones included (P0-1/P0-2), carrying the journald `_BOOT_ID` envelope (measured: 500
rows/24 h at the limit, ~1–2/min, all `_BOOT_ID=402c0d5b…`, `.message` an OBJECT
`{flag, reason, guard, exit_code, start_ts}` in the warehouse). **Who parses it matters for the
remedy:** the FSM logs a JSON *string* (`logger -t inngest-cutover-flip "$json"`), Vector ships it
as a string (`vector.toml` ends every transform in `encode_json`), and it is **Better Stack's
ingest-side parse** that yields the object the gate selects on. If that parse stopped, every
heartbeat would be present and unreadable — a warehouse read-path change, which the gate reports
as `fsm_unreadable` ("do not replace the host for it"), never as `fsm_silent`. Joined on
`_BOOT_ID == strip_hyphens(boot_id)`,
the NEWEST same-boot heartbeat within 15 minutes upgrades the probe's stale darkness to a fresh
one. Its value is FRESHNESS: the probe's flag and the heartbeat's flag may legitimately differ
(`aborted` on the hourly row, `rolled-back` a minute ago) and the gate does not require them to
agree — it grades each against the allowlist. Only the newest same-boot heartbeat is graded, never
"any arm-set flag in the window": the real post-abort trace holds an `armed` row minutes before
the `aborted` one, and a gate that over-rejected it would refuse the exact state `op=execute` meets
after a failed arm.

### 4b. The dark arm is admitted only by the host's OWN refusal signature

A non-200 from the webhook is not, by itself, evidence about the host: a CF Access 403, a WAF 5xx,
`webhook.service` down, or a GQL error from a *reachable* server all arrive as non-200. The one
non-200 that IS evidence is the web-host probe's own `inngest-registry-probe: FATAL … errors=
["__FETCH_FAILED__"]` (HTTP 500 through the hook's error passthrough), emitted when its fetch of
`10.0.1.40:8288/v0/gql` **failed** — refused, connect-timed-out, or reset; the probe discards
curl's rc, so this is "the endpoint did not answer the web host just now", not specifically
"refused" — the only *synchronous* reading this step ever gets, and the one thing the hourly probe
row (≤90 min old) and the heartbeat (a flag, not a port) cannot supply. So 2.0 enters the dark arm
only on that signature and refuses every other non-200 as `webhook_path` (remedy:
`op=registry-probe`), **without reading Better Stack at all** — a stale dark row and a fresh
heartbeat must not be consulted when the live path said nothing about the host. 2.1 capture uses
the same webhook path, so this costs nothing in reachability. (Found at review, 2026-09-11; the
"connection-refused" overstatement in the first cut of this section was corrected the same day.)

### 4c. The probe row must postdate the newest FSM transition (E14)

The hourly probe row can be up to 90 minutes old, and the FSM can change the host's state inside
that window: an `op=arm` starts the server, `verify_or_abort` fails, the flag is driven to
`aborted` — the FSM's own text names the case "a prod scheduler is STILL RUNNING on this host
under a terminal flag" when `stop_server` also fails. A probe row from before that arm says
`http_code=000`; a heartbeat from after it says `aborted`; both are true and the host may be
bound. So the execute gate also requires the graded probe row to POSTDATE the newest same-boot
heartbeat whose `reason` is not `noop-*` (a transition row — `verify-*`, `rolled-back`,
`flip-complete`, `unexpected-exit`…), refusing `stale_row` otherwise. The cost is a wait of one
probe period after any FSM transition; the next probe row then reads `http_code=200` if the server
is in fact bound and E9 refuses `host_serving`. (Found at review, 2026-09-11.)

### 5. The `BLOCK:`-stream design was measured unsatisfiable and is REJECTED

The first design corroborated darkness from `inngest-server-flip-guard`'s `BLOCK:` line. Measured:
that line is emitted only when systemd attempts a start, so after any `stop_server` (the 5.4-day
post-stop state the plan found) the stream is silent while the host is perfectly dark — the
corroboration was unsatisfiable in exactly the state it was meant to certify. Recorded so it is not
proposed again. The heartbeat (§4) has no such gap: it is emitted on every tick regardless of the
unit's state.

### 6. Two streams, two reads — never one `--grep`

An OR-combined read (`--grep 'SOLEUR_INNGEST_SERVER_PROBE|inngest-cutover-flip'`) was measured
returning 500 rows and **zero** probe rows: the refuse-loop and `doppler run` wrapper noise fill a
500-row window in ~13 minutes and starve the hourly probe row out of the limit. `_bs_query_rows`
takes exactly one term; 2.0 calls it twice; the wiring suite asserts one term per call and distinct
terms. Host isolation happens after decoding, never in `--grep`.

### 7. The deliberate G8/E10 divergence — RESOLVED 2026-10-07 (#8078)

Guard 2 (`inngest_host_dark_gate`) requires `server_active == "inactive"`. The execute gate
(`inngest_execute_registry_gate`) requires `server_active != "active"`. Under the P1-5 refuse loop
the unit sits in `activating` indefinitely, so **G8 refuses today's live host as `host_serving`** —
the same defect class as this addendum — and is tracked as **#8078** rather than changed under a
destroy-authorizing gate here. E1–E7 and G1–G7 are one shared helper (`_ihdg_graded_row`); the
suite's mutation harness runs every shared-helper mutation row through `mutate_both` (asserted:
any single-consumer `mutate ERG-*` row must be function-scoped) so a tightening that reddens only
one consumer is visible. **One tightening this extraction applied to the recut gate too,
recorded here rather than left to be rediscovered:** E7 requires the probe row's `boot_id` to be
the `/proc/sys/kernel/random/boot_id` UUID shape (it is the E13 join key after hyphen-stripping),
so a `boot_id=unknown` row — the emitter's read-failed fallback — now refuses BOTH gates as
`unreadable`, where Guard 2 previously required only presence. Safe direction; the recut battery
stayed green.

**RESOLVED 2026-10-07 (#8078):** G8 now carries E10's predicate verbatim — present, non-empty,
not `unknown`, and not `active` — so `activating` (the P1-5 start-refusal loop) and `failed` (a
latched start-limit) read as not-serving while `unknown`/empty still refuse `unreadable`. The
broadening is safe because G9 independently requires a non-200 loopback, G19 re-reads the flag
synchronously and allows only `rolled-back`/`aborted`, and under P1-5 `activating` cannot reach
`active` without the flag leaving the safe pre-arm state. The fixtures prove both new
non-serving states, and the mutation battery carries the widen-back row (restoring `== inactive`
must red the `activating` fixture) and the `!= unknown` deletion row.

### 8. The reachable-arm asymmetry is deferred

A dedicated host that ANSWERS pre-arm is out of sequence (P1-5 should keep it dark), yet its empty
registry still satisfies 2.0. The arm now prints a `::warning::` naming this and proceeds; whether
it should instead refuse is **#8072**.

**Where the code is.** Gate: `tests/scripts/lib/inngest-host-dark-gate.sh` (second entry point,
E-table in the file). Consumer: `scripts/cutover-inngest.sh`, `execute)` 2.0. Suites:
`tests/scripts/test-inngest-host-dark-gate.sh` (predicates + mutation harness, both entry points)
and `apps/web-platform/infra/cutover-inngest-workflow.test.sh` (wiring, rendered arms,
`mutate_file` rows). No emitter, guard, FSM or workflow-secret change — no image bump, no host
replace.

## Amendment (2026-09-14, Ref #6921/#8077) — the quiesced unit shape refuses a start; an on-host marker attributes it

Extends the [2026-07-12 no-SSH quiesce/re-enable amendment](#amendment-2026-07-12-ref-6178--no-ssh-web-host-scheduler-quiescere-enable).
Two defects made the documented loop `op=execute` → `op=quiesce-web` → `op=execute` → `op=arm`
undrivable from CI: the second `op=execute` re-enumerated a scheduler the quiesce had just stopped
and failed at 2.1 (#6921), and the `*/15` watchdog read the deliberately stopped unit as
`inngest_down` and dispatched a restart that started it again (#8077). Both came from the same gap:
nothing on the host distinguished a deliberate quiesce from a fault.

The binding implementation contract for this amendment is
`knowledge-base/project/specs/archive/20260914-223454-feat-one-shot-6921-cutover-loop-drivable/review-fix-contract.md`
(the tri-state function, the marker JSON, the output lines and the per-site table). This section
records the decision and why; it does not restate the byte-level contract.

**Decision — two on-host signals, each answering one question (CTO ruling, review round 1).**

1. **The unit shape answers "must this unit not be started?"** The shape holds when
   `systemctl is-active inngest-server.service` prints `inactive` or `failed` AND
   `systemctl is-enabled inngest-server.service` prints `disabled`. Both `is-active` states count
   because a stop that ends in SIGKILL at `TimeoutStopSec` leaves the unit `failed`. `disabled` is
   the discriminator: a crashed unit that is still enabled cycles through `activating` under
   `Restart=on-failure` and never settles `disabled`.
2. **The marker answers "was this a deliberate `op=quiesce-web`, when, and against which capture?"**
   `/var/lib/inngest/quiesced-by-op` (root disk of the web host, beside
   `/var/lib/inngest/cutover-capture.json`) holds `v`, `epoch`, `boot_id`, `host_id`, `run_id`,
   `capture_sha256`, `capture_count`, and later `capture_consumed_at`. Its only writer is the
   `ci-deploy.sh` `quiesce inngest` handler (atomic `mktemp` + `mv -f`, inside the same flock-held
   handler that writes the capture). `inngest-rearm-reminders.sh` rewrites it once, adding
   `capture_consumed_at`, after a fully successful re-arm.

The two combine into one tri-state, byte-identical in `ci-deploy.sh`, `inngest-inventory.sh` and
`inngest-rearm-reminders.sh` (a parity test pins it):

| State | Shape | Marker | Meaning |
|---|---|---|---|
| `not_quiesced` | does not hold | — | the unit may run |
| `quiesced` | holds | valid (`v == 1`, numeric `epoch`) and not voided | a deliberate quiesce |
| `disabled_unattributed` | holds | absent, unparseable, or voided | stopped and disabled by something other than `op=quiesce-web` |

**Void rule.** If the unit's `ActiveEnterTimestamp` is later than `marker.epoch`, the unit started
after the quiesce, so the marker no longer describes it: the state is `disabled_unattributed`. An
empty `ActiveEnterTimestamp` does not void the marker.

**Reboot.** A disabled unit does not start at boot, and the marker is on the root disk, so the
state survives a reboot. After a reboot `ActiveEnterTimestamp` is empty, which by the rule above is
not a void; the inventory reports `rebooted_since_quiesce=true` (current `boot_id` != `marker.boot_id`)
so an operator can see it.

**Which site reads which signal.**

| Site | Signal | Outcome |
|---|---|---|
| `ci-deploy.sh` `restart` handler | shape (state != `not_quiesced`) | `inngest_quiesced_restart_refused` or `inngest_disabled_unattributed_restart_refused`; no restart verb runs |
| `ci-deploy.sh` `deploy inngest <tag>` arm (its `inngest-bootstrap.sh` enables and restarts the unit) | shape | `inngest_quiesced_deploy_refused` or `inngest_disabled_unattributed_deploy_refused`, at the top of the arm, before the image pull |
| `inngest-wiped-volume-verify.sh` | shape | abort `quiesced_refused`, BEFORE the enumeration gate (so before the scheduler is read, the throwaway reminder is armed, or anything is stopped, wiped or started) |
| `workspaces-cutover.sh` luks resume reconcile and its dead-man `sh -c` remount arm | shape | start skipped whenever `is-enabled` = `disabled` (the reconcile logs `SOLEUR_WORKSPACES_LUKS_INNGEST_START_SKIPPED feature=workspaces-luks op=workspaces-luks-inngest-start-skipped reason=quiesced`; the dead-man string logs the same marker via a separate `= disabled ] && logger` test, so a logger failure can never become a start) |
| `inngest-inventory.sh` non-array branch | tri-state | `QUIESCED` or `DISABLED_UNATTRIBUTED` body line |
| `inngest-rearm-reminders.sh` capture / rearm-from-capture | tri-state + `capture_sha256` | persisted resume, or a named refusal |

**Why start-refusal stays shape-only.** Every site that could START the unit refuses on the shape
alone, marker or no marker. If a refusal needed the marker, a lost marker (a wiped
`/var/lib/inngest`, a failed write, a manual `rm`) would turn a refusal into a start, and the
watchdog would bring back a second scheduler on prod Postgres. With shape-only refusal a lost
marker becomes a page (`DISABLED_UNATTRIBUTED`), never a restart. The marker only changes what the
READ sites report and whether a capture may be resumed.

**Writers of the shape — corrected.** The earlier text of this amendment said only the quiesce
handler writes `disabled`. That was false. The shape also arises from a failed `systemctl enable`
in `inngest-bootstrap.sh` (tolerated with `|| true`) and from a manual `systemctl disable`. Neither
writes a marker, so both now read `disabled_unattributed`, not `quiesced`. The deliberate writers
are:

- `quiesce inngest` (`op=quiesce-web`) writes shape + marker: capture, marker, disable, stop.
- `enable inngest` (`op=rollback`) clears both. BEFORE it enables or starts, it retires the capture
  to `cutover-capture.json.retired-<epoch>` and removes the marker, and logs
  `INNGEST_ENABLE: retired capture=<path|none> marker_removed=<true|false>`. A stale capture can
  therefore never be resumed by a later quiesce, and a marker never outlives the quiesce it
  describes.

`restart` stays pure: it still never re-enables, and now never starts a unit in the shape. This
closes the residue the 2026-07-12 amendment recorded as arch P2-4 (a pure `restart` on a web host
STARTS the disabled unit).

**`quiesce inngest` entry rules.** By state and `is-active`:

- `active` → bounded capture (`timeout --kill-after=5`, 120 s) → `capture_sha256` and
  `capture_count` → marker written atomically (failure → `quiesce_marker_write_failed`, nothing
  stopped) → disable → stop → verify → peer fan-out.
- `quiesced` (a re-dispatch) → no capture, marker untouched (its `epoch` must not move) →
  idempotent disable/stop → verify → fan-out.
- unit absent (`is-enabled` prints `not-found` or nothing, `is-active` `inactive`; web-2) → no
  capture, no marker → verify → fan-out.
- anything else (`failed`, `activating`, `deactivating`, inactive but enabled,
  `disabled_unattributed`) → `quiesce_capture_unavailable`, nothing disabled or stopped. There is
  no capture that could be trusted, so the handler refuses rather than stopping an uncaptured
  scheduler.

A failed or timed-out capture stops nothing and reports `quiesce_capture_failed`; its journald
`INNGEST_QUIESCE_CAPTURE_FAILED` stderr tail is passed through `_cred_err_tail` and then a URI/DSN
scrub. After `verify_inngest_quiesced` passes, the handler also requires the tri-state to read
`quiesced` on a host that has the unit, else `quiesced_shape_unrecognized`. Capture mode needs no
Bearer secret (it reads loopback GQL and writes a file), so a Doppler outage cannot block a quiesce.
An active unit whose GQL is dead can never be captured; it is still enabled, so not quiesced, so a
`restart-inngest-server.yml` dispatch followed by a new `op=quiesce-web` is the escape. No override
flag ships. `op=quiesce-web` also refuses, before any stop, when the on-host sha256 of
`ci-deploy.sh`, `inngest-inventory.sh`, `inngest-rearm-reminders.sh` and
`inngest-enumerate-reminders.sh` (from `/hooks/infra-config-status`) differs from the checkout, so a
quiesce never runs an on-host handler older than the scripts that read its marker (a pre-marker
handler would leave the shape with no marker, which reads `DISABLED_UNATTRIBUTED`).

**Capture at the quiesce boundary NARROWS the loss window; it does not close it — corrected.** The
earlier text implied capture-before-stop closed the window. It does not. A reminder armed through
`POST /api/internal/schedule-reminder` after the capture and before the stop lands in the web
scheduler, is not in the capture, and is lost when the unit stops. What closes that window is
refusing new reminders for the whole window: `INNGEST_CUTOVER_QUIESCE=1` in Doppler `soleur/prd`
plus a web-platform redeploy BEFORE `op=quiesce-web` (the route then answers `503` with
`X-Soleur-Unavailable: cutover-quiesce`), cleared by the 2.4 redeploy before `op=rearm`. The
runbook's window procedure carries it.

**Capture freshness is proven by sha, not by age.** A persisted capture is resumed only when the
capture file is a JSON array, its sha256 equals `marker.capture_sha256`, and the marker carries no
`capture_consumed_at`. Otherwise 2.1 refuses with a named reason: `already re-armed`
(consumed), `stale_capture` (missing, invalid or sha mismatch), or `capture_unattributed`
(`disabled_unattributed`). Each names `op=rollback` (then a fresh `op=quiesce-web`) as the remedy.
`rearm-from-capture` applies the same sha check when a marker exists, and HOLDS BACK every record
whose `fire_at` is at or before `marker.epoch`: the web scheduler was still running when it came
due, so it already fired there. The canonical line becomes
`re-armed=N failed=F held_back=H total=K` with `N+F+H == K`.

Residual, not closed here: a record whose `fire_at` falls after `marker.epoch` but before the stop
completes (the stop is bounded by `TimeoutStopSec=180`) can fire on the web scheduler and is then
re-sent. The re-send goes to the dedicated host's backend, which holds no event-id dedup keys from
the web host, so that record can fire twice.

**Consumers.**

- **Watchdog.** On `/health` != 200, `inngest-inventory.sh` answers (both liveness and full modes,
  before the `gql_error` timeout marker and the `ERROR:` logger line):
  - `quiesced` → `inngest-inventory: QUIESCED host_id=… unit=… enabled=disabled quiesced_since=<epoch>
    capture=<present|consumed|absent> rebooted_since_quiesce=<bool>`, journald
    `SOLEUR_INNGEST_LIVENESS_VERDICT mode=quiesced`. The classifier maps it to `inngest_quiesced`
    (not restart-family); the workflow prints a notice and records no failure.
  - `disabled_unattributed` → `inngest-inventory: DISABLED_UNATTRIBUTED host_id=… unit=… enabled=disabled`,
    journald `mode=disabled_unattributed`. The classifier maps it to `inngest_disabled_unattributed`:
    a recorded failure (Sentry `error` check-in, `[ci/inngest-disabled-unattributed]` issue, remedy
    `op=rollback`) that is NOT in the restart-dispatch condition.
  - `/health` = 200 still wins (DEGRADED in liveness mode, FATAL in full mode). Consumers parse only
    the fixed-vocabulary region before ` — `, anchored at line start.

  `inngest_quiesced` is deliberately not a failure mode: that would skip the pool probe for as long
  as the unit stays quiesced, which post-cutover is permanent.
- **No-live-scheduler alarm.** A quiesced web scheduler is only safe while another scheduler runs. A
  workflow step (`nolive`, `if: always()`) raises `alarm=true` when the web arm reported
  `quiesced_since`, the dedicated-host verdict is anything but `healthy` (empty, `probe-unavailable`
  and `stopped-by-brake` all count), and either `quiesced_since` is `unknown` or more than
  `INNGEST_QUIESCE_GRACE_MIN` (60) minutes old. On `true` it prints `::error::` and files or comments
  `[ci/inngest-no-live-scheduler]` (label `action-required`); it closes that issue when `false`. The
  Sentry check-in is `ok` only when the alarm is not `true`. Without it, a window left open (2.4
  never merged, or the dedicated host never came up) would read green for ever.
- **2.2 certifies the attributed state.** `op=execute` 2.2 passes only when no probe answered 200,
  at least one non-200 body carries the anchored QUIESCED sentinel, AND every answered non-200
  (non-000) body carries it. A `DISABLED_UNATTRIBUTED` body is UNKNOWN with remedy `op=rollback`.
  Before #6921 any stable non-200 passed, including a crash-looping enabled unit that could come
  back mid-flip.
- **2.1 resumes from the capture** under the freshness rule above (`source=persisted`,
  `captured_at` = ISO of `marker.epoch`, `quiesced_since`, `rebooted_since_quiesce`). Off the shape it
  enumerates live, and a failed live enumeration still fails; it never falls back to a file.

**Why the plan-time "no new state" choice was reversed.** The plan chose the systemd shape alone
because it needed no new state. Review falsified the premise that made that sufficient (the shape
has writers other than the quiesce), and exposed two needs the shape cannot carry: attribution (a
failed bootstrap enable must page, not read as a deliberate quiesce) and capture freshness (2.1 must
know the file belongs to THIS quiesce). The rejection the plan relied on was of OFF-host markers (a
repo variable or Doppler value written by an op with no reviewer gate, expiring on its own clock,
and needing a separate clear-on-rollback path). An on-host file written by the same flock-held
handler that writes the capture, cleared by the same `enable` handler that clears the shape, and
never consulted to permit a start, has none of those properties.

**Standing notes.**

1. `inngest-bootstrap.sh` still tolerates a failed `systemctl enable inngest-server.service`
   (`|| true`); making it loud is a baked-image change outside this amendment. That shape now reads
   `DISABLED_UNATTRIBUTED` and pages, so it is no longer a silent suppression. The runbook keeps an
   onset audit (the first `mode=quiesced` row must follow a `SUCCESS: quiesce inngest`) for a marker
   written by hand.
2. A web-1 REPLACED under `web_colocate_inngest=false` has no `inngest-server.service`. `is-enabled`
   is then not `disabled`, so the shape does not hold, the probe reads `FATAL`, and the watchdog
   churns `inngest_down` restarts into its age gate. This is pre-existing and not changed here;
   retiring or repointing the web-liveness arm is pinned to #7674/#6178.
3. The cattle web-2 (`10.0.1.11`, #6969, ADR-143) was born with `web_colocate_inngest=false` and has
   no unit. The quiesce fan-out to it is a tolerated no-op (absent-unit path: no capture, no marker).
   The `op=rollback` fan-out is NOT a no-op: its `systemctl enable` on an absent unit fails and writes
   `inngest_enable_failed` to web-2's own deploy-status slot. The originating host measures only the
   peer's 202 acceptance, so the rollback still reports `enabled`; the web-2 slot is expected noise.
   There is no web-2 freeze/recreate step.
4. `restart-inngest-server.yml`, `cutover-inngest.yml` and `deploy-inngest-image.yml` share the
   concurrency group `deploy-inngest-restart` with `cancel-in-progress: false`. GitHub keeps one
   pending run per group, so a watchdog-dispatched restart that queues behind a running op can
   replace (cancel) a cutover op that was already pending.

**Correction to the 2026-07-12 amendment (appended, not edited in place).** Its rejected-alternative
paragraph describes a `restart-inngest-server.yml` restart as "LB-routed to a web host". It is not
load-balanced. The `deploy.` tunnel ingress rule targets web-1's private IP (`tunnel.tf`,
`service = "http://${var.web_hosts["web-1"].private_ip}:9000"`) and the `restart` handler does not
fan out to peers, so a restart only ever reaches web-1. The conclusion of that paragraph is
unchanged.

**Alternatives considered.**

| Alternative | Why rejected |
|---|---|
| Read `INNGEST_CUTOVER_FLIP` in the watchdog and suppress while armed/flipping/flushed | `op=arm` writes the flag AFTER the quiesce→execute window, so during the window it still holds its pre-arm value and cannot tell a deliberate quiesce from a fault. |
| OFF-host marker: `op=quiesce-web` writes a repo variable or Doppler value honoured for a bounded window | New mutable state written by an op with no reviewer gate, a second fuse (it can expire while the window is still open), a clear-on-rollback path to keep in sync, and no atomicity with the on-host capture it would have to describe. The chosen marker is on-host, written beside the capture by the same handler, and never permits a start. |
| A — timestamps only (date the quiesce from systemd timestamps / deploy-status, no marker) | Gives an age but no provenance: a failed bootstrap enable and a manual disable carry the same timestamps as a quiesce, and nothing ties the capture file to the quiesce that wrote it. |
| B — require the marker at every site, including the start refusals | A lost or unwritable marker would turn a refusal into a start and let the watchdog restart a second scheduler. Refusal must fail closed on the shape; the marker only attributes. |
| Provenance envelope inside the capture file | The capture is deleted on a full re-arm and retired on rollback, while the unit stays quiesced for good after the cutover; the provenance would vanish with it. It would also change the capture format the rearm path consumes. |
| Make `inngest-bootstrap.sh`'s enable failure loud instead of adding attribution | A baked-image change (pin bump / host replace), and it does not cover a manual `systemctl disable`. `DISABLED_UNATTRIBUTED` detects both without an image change. |
| Read `/hooks/deploy-status` `reason=quiesced` in the watchdog | A single slot overwritten by the next deploy or restart — a merge to main during the window would erase the signal and reopen the fuse. |
| Gate the healthy auto-close on a separate `web_scheduler=quiesced` output | Gating the whole step stops pool issues from ever auto-closing post-cutover; gating only the liveness closes adds a second output beside the single-source `failure_mode` contract, which is fail-open for a future consumer. A deliberate stop+disable resolves a "web scheduler down" issue, so the unchanged auto-close is correct. The `web_quiesced_since` output that does ship has exactly one reader (`nolive`). |
| Also treat `deactivating`+`disabled` as quiesced | Two predicates (lenient watchdog, strict gate) for a stop window that disable-before-stop already shrinks, whose worst case is one false `inngest_down` tick per window that the refusal and the next tick's auto-close absorb. |

## Addendum — 2026-09-15 (#6178, #8191) — the cutover completed

The 2026-08-12 addendum's "the cutover did not hold" is superseded, not edited. Measured this day,
in order: `op=quiesce-web` (run 34947786718) stopped and disabled web-1's scheduler with a quiesce
marker; the second `op=execute` (run 34947956908) resumed the persisted capture and passed the 2.2
QUIESCE HARD GATE; `op=arm` (run 34948112813) passed G1–G3.7 and confirmed the host FSM `done`
(`INNGEST_CUTOVER_FLIP=done`); `op=registry-probe` (run 34948634783) read 70 registered functions
from `10.0.1.40:8288`. The 2.4 app-repoint (#8191) moves `INNGEST_BASE_URL` to
`http://10.0.1.40:8288` in all four places. It also supersedes the 2026-09-07 interim repoint to
the co-located scheduler (#7897), which the 2026-08-12 addendum had recorded as declined.

The app<->host channel is plain HTTP on the Hetzner private network: transport confidentiality on
this link is accepted, not provided (encryption-posture ledger row, exception tracked on #6897).
The Phase-4 soak — the `adopting -> accepted` condition — starts after `op=rearm` and `op=verify`
pass, and this ADR stays `adopting` until it completes.

## Addendum — 2026-09-18 (#7695) — the recut target exists, and is dormant on the volume the cutover landed on

The 2026-08-25 addendum's "there is still no `apply_target` that recuts `/mnt/data`" is superseded,
not edited. `apply_target=inngest-volume-recut` merged 2026-09-04 (PR #7778, Merge B) behind the
`inngest-cutover` required-reviewer environment, dispatch-only, with the later `probe_schema` fixes
(through #8019 → `probe_schema=8`) live on the host. It has never been dispatched: across every
`workflow_dispatch` run of `apply-web-platform-infra.yml` (`gh api …/actions/runs/<id>/jobs`, read
2026-09-18) the `inngest_volume_recut` job has no conclusion other than `skipped`.

Against the live row of 2026-09-18 (`scripts/inngest-host-state.sh`: `cutover_flag=done`,
`server_active=active`, `http_code=200`, `redis_keys=1261`, `flush_latched=true`,
`data_mount_devid=scsi-0HC_Volume_106261946`, host `166317708`) its Guard 2 is unreachable on G19
alone — `INNGEST_CUTOVER_FLIP=done` is outside the gate's `{rolled-back, aborted}` set — and G9 and
G13 refuse independently (`http_code=200`, `redis_keys=1261`): correct refusals under ADR-199, which
never recuts a populated store on a serving host. G8 refuses for the right outcome
(`server_active=active`) through the `== inactive` predicate §7 of the 2026-09-11 addendum already
records as the #8078 defect class; it is re-graded p3 rather than fixed while its consumer is dormant.

The durable flush latch stands since the 2026-09-15 `op=arm` (run 34948112813, host `165451537`)
and survived both 2026-09-17 replaces (onto `166305436`, then `166317708`) — re-attaching the same
`hcloud_volume` is `apply_target=inngest-host-replace`'s contract, and `/mnt/data` is where
`inngest-cutover-flip.sh` writes the latch so it survives that replace. The store can therefore be emptied only through
the append-only latch clear #7777 defers, which makes the target **dormant on volume `106261946`**.

The plaintext posture of that volume is #6894's and is carried by ADR-142's additive blue-green path
(PR #8248), which copies and never flushes. Retire-or-keep for the dormant target is a separate
decision, tracked on #8316 together with #8285 (the scheduled retirement of this same volume as the
plaintext backstop once the ADR-142 cutover lands, expiring 2026-10-22), and gated on that path
landing. This addendum retires nothing; "dormant on this volume" is its only verb. ADR-199 is cited,
not edited here.

## Addendum — 2026-09-19 (#6178) — the soak reading at day 3.5 and what the day-7 probe measures

**The day-3.5 reading.** `op=verify` run 35415585389 (2026-09-19T02:40Z, `CUTOVER_ANCHOR_FROM=
2026-09-15T13:23:00Z`, 1200 s buckets, the 52-cron population) scanned 820 distinct runs from
2026-09-15T12:40:00Z and reported `DOUBLE-FIRE detected: 2 (functionID, tick-bucket) group(s)` —
`26e6836b-…` count=4 and `2e625d3c-…` count=2, both in bucket 1491374 = 2026-09-17T12:40–13:00Z.
A read-only `GET /rest/v1/routine_runs` on prd attributes every extra run to the 12:52:19–12:53:32Z
burst: the moment the replaced host resumed after the 76-minute no-scheduler window that PR #8252
documents (`op=resume` run 35223389582, created 2026-09-17T12:50:04Z). `cron-ghcr-token-minter`
(`*/20`) ran 4 times = the ticks 11:40, 12:00, 12:20, 12:40 it missed; `cron-anthropic-credit-probe`
(`47 * * * *`) ran 2 = 11:47 and 12:47; `cron-membership-health` (`17`) and `cron-oauth-probe` (`0`)
ran once each = their one missed tick. Each missed tick fired exactly once on resume, on the
dedicated host's own history (the probe reads only 10.0.1.40; web-1 is quiesced) — one scheduler
draining its backlog, not two schedulers on one tick. Full record: #6178 comment 5738682595. A
03:30Z re-read this day (the plan phase) gave 826 runs and the same two groups; a 03:57Z read that
ordered the population file gave 831; the committed probe's own first run at 04:18Z gave 838 runs, the
same two groups, and nothing else.

**Why the proxy flags it.** Decision 7 defines exactly-once as "every occupied
`(functionID, floor(startedAt / cron_period))` bucket has exactly one run". That buckets by the
instant a run STARTED, so a backlog drained in one burst places several ticks' runs in one bucket
and the criterion is violated without exactly-once being violated — the proxy over-approximates,
and only attribution against `routine_runs` (each run's intended tick) can tell catch-up from a
second scheduler. The host's projection carries no `queuedAt`, so the probe cannot do that
attribution itself. The two groups are therefore recorded here as an operator-attributed,
immutable, historical EXCEPTION to Decision 7's bucket criterion, and the flip condition is
"the criterion holds outside that one bucket". [Updated 2026-09-25 — the exception now spans four
buckets (five groups); see the update at the end of this addendum.] The accepted residual runs the other way (P2-c):
two runs of one tick started more than 20 minutes apart land in different buckets and read clean.

**What the day-7 probe measures.** `scripts/followthroughs/inngest-soak-6178.sh` is enrolled on
#6178 with `earliest=` at its enrollment instant (2026-09-19 — so the day-7 reading is not the
first-ever execution of the runner-path credentials; the daily NOT YET comments until 09-22 are
the liveness signal) and replaces the 07-07 extraction plan's Phase 4.1
prescription (`inngest-double-fire-6178.sh`, exit 0 = close) with a NOTIFY-ONLY probe (exit 2 NOT
YET / 3 CANNOT ESTABLISH / 5 ACTION REQUIRED; never 0, never 1) — the close authorises this
status flip and the release of four rollback snapshots, which are operator verbs. It reads the
same on-host doublefire probe in five population slices [seven since 2026-09-25, see the update
at the end of this addendum] (the deploy webhook forwards only `from`
and `function_ids`, so there is no time slicing), buckets exactly as `op=verify` 2.6 does, and pins
the two groups above as exact RUN-ID SETS: the host's `.id` is the ULID the run-log middleware
writes to `routine_runs.run_id`, and the join on 2026-09-19 matched the minter's four ids
(`01M2QPSG3066…`, `01M2QPSGN9WF…`, `01M2QPSH0C5M…`, `01M2QPSHH0TR…`) and the credit probe's two
(`01M2QPSG3C1H…`, `01M2QPSGKXBT…`) exactly — so the functionID→name mapping above is proven by
join, not inferred from counts, and the minter at 5 or at 3, a third function in bucket 1491374,
or the same counts with other members are all UNEXPLAINED. Before any slice it GETs the registry:
a pinned cron that vanished refuses (`registry_drift`); a registry that grew (70 on 09-15, 09-19
and at the probe's first run) is reported as UNMEASURED functions and qualifies the verdict rather
than blocking it. A manual trigger of a cron within 1200 s of its scheduled tick reads as a group
(three manual runs of `cron-compound-promote` already sit in the window without colliding [as of
09-19; two later ones did, see the update at the end of this addendum]); the
probe cannot see `trigger_source`, so that attribution against `routine_runs` is the operator's
step. On a clean day-7 reading its ACTION REQUIRED text names the verbs in order: flip this ADR
`adopting → accepted` (reversible); wait for the NEXT sweep's comment to read SOAK CLEAN again — a
fresh reading between the reversible and the irreversible verb is what protects the snapshots;
release the four `inngest-cutover-pre-*` hcloud images (398857857, 406654994, 407991378, 411798619 —
none from 09-15; no `op=backup` ran for the completed cutover) [superseded as to 411798619 on
2026-09-28, see the #8734 addendum]; and close #6178 LAST, because a
notify-only probe never exits 1 and a group found after the close is dropped by the sweeper's
closed-set path. Past 2026-10-06 the probe refuses before any GET (`horizon_passed`): the heaviest
slice has outgrown the host's page budget by then and the verbs are overdue.

**Anchor provenance (ADR-146).** The probe's `from` is `bucket_floor(2026-09-15T13:23:00Z) − 2 ×
1200 s = 2026-09-15T12:40:00Z`, where 13:23:00Z is the 09-15 `op=verify` pass (run 34974655656).
That pass was itself QUALIFIED — its log reads `anchor_source=floor(override)` and
`2.6 exactly-once VERIFIED (QUALIFIED) — … population scoped to function_ids=[…]` — so the day-7
reading inherits both qualifications (an operator-typed anchor and a 52-cron population) and is
a soak reading over the post-verify window, not a re-proof of the coexistence region. Its scope
is the dedicated host's run index only (op=verify P2-a); web-1's quiesced shape, read with
`scripts/inngest-host-state.sh`, is the second evidence held before the flip.

**Hazards this addendum records.** A `Closes #6178` in any PR body before 2026-09-22 would close
the tracker three days early; the sweeper's closed-set path returns silently on exit 2/3/5, so the
day-7 reading would never be posted (the enrolling PR says `Ref #6178`, and its ship step sweeps
open PRs for a premature close keyword). The sweeper itself has no `sentry-heartbeat`, so a sweep
that never fires on 09-22 is indistinguishable from one that found nothing — pre-existing, tracked
on #8349. The reading stays takeable for roughly one to two weeks after day 7 [measured shorter on
2026-09-25, see the update at the end of this addendum]; after that the
heaviest slice outgrows the host's page budget and the probe reports CANNOT ESTABLISH until the
tracker is closed, which is expected. The status stays `adopting` until the day-7 reading is clean
outside the explained set; this addendum flips nothing.

[Updated 2026-09-25 — three more groups attributed.] The day-9 readings reported three further
groups, and each was attributed read-only against `routine_runs` and Better Stack: `cron-compound-promote`
×2 in bucket 1491540 (09-19, two manual triggers, a failed run and its retry) and `cron-terraform-drift`
×2 in bucket 1491858 (09-24, a scheduled tick plus a manual trigger) are the manual-trigger residual
named above, and `cron-ghcr-token-minter` ×3 in bucket 1491719 (09-22) is a catch-up of the same shape
as 09-17, after a dedicated-host replace left no scheduler until `op=resume` run 35698687536. Each is
pinned into the probe's explained set as its exact run-id set; #6178 comment 5829980093 is the full
record, including web-1's quiesced shape across the window. The same change re-deals the probe's
population into 7 slices (it was 5): on 2026-09-25 the 1023-run heaviest slice timed out on the
host's page 8 on every retry, while at 7 slices the live read-only reading was clean (2304 runs,
explained=5, UNEXPLAINED=0). That buys days, not weeks: the heaviest slice is almost all the `*/20`
minter (~72 runs/day), round-robin cannot thin it further, and at that rate it passes the failing
1023 again around 2026-09-28, after which the probe reports CANNOT ESTABLISH until #6178 closes. So
the flip, the re-read and the release should follow a clean reading promptly. In practice the flip
condition is now "every multi-run group outside the explained set is attributed to one scheduler",
because both shapes recur: a catch-up after a host replace (the private-NIC boot race behind 09-22
stays open as #8562) and a manual trigger near a tick. Nothing is flipped, released or closed by
this update.

## Addendum — 2026-09-19 (#6488, #6617) — the dark tables are gone, and the probe that could not see its own verdict

Two follow-through trackers that had been reporting FAIL every night are retired here. They had
opposite causes and only one of them was about the tables.

### The drop (#6488)

`INNGEST_CUTOVER_FLIP` reads `done` and the live `INNGEST_POSTGRES_URI` username is
`postgres.pigsfuxruiopinouvjwy` — the dedicated project, not `mlwiodleouzwniehynfz`. The
co-tenancy that `0002_dev_inngest_tables_lockdown.sql` existed to defend therefore ended, and its
ADR-030 I8 "must not be retired while co-tenanted" condition was met by date.

Three dispatches, each watched synchronously:

| Run | Arm | Result |
|---|---|---|
| [35470553967](https://github.com/jikig-ai/soleur/actions/runs/35470553967) | `mode=dry-run` | `tables_present=14 posture_ok=14`; listing ILLEGIBLE (see below) |
| [35471079218](https://github.com/jikig-ai/soleur/actions/runs/35471079218) | `mode=dry-run` | same counters, listing legible — the reading the drop was authorised on |
| [35471968669](https://github.com/jikig-ai/soleur/actions/runs/35471968669) | `mode=drop` | `DROP executed (HTTP 201)`, `tables_remaining=0` |

State immediately before the drop, from run 35471968669's own log — all 14 in `public`, every one
`rls=true policies=0 anon_select=false`, and only two holding any rows at all:

```
relname                schema  reltuples  n_live_tup  rls   policies  anon_select
apps                   public  -1         1           true  0         false
goose_db_version       public  -1         6           true  0         false
(the other twelve: n_live_tup 0, same posture)
tables_present=14 posture_ok=14 | REPORTED-ONLY: dependents_outside=0 foreign_sessions=1 runs=0 events=0
```

`runs=0 events=0` — no scheduler state was discarded. `foreign_sessions=1` is the workflow's own
`mgmt-api` backend sampling itself, which is why that counter reports and gates nothing.

The statement, echoed immediately before its POST so the run log binds run → SQL without depending
on a commit a squash merge will not preserve:

```sql
SET lock_timeout TO '10s'; DROP TABLE public.apps, public.event_batches, public.events, public.function_finishes, public.function_runs, public.functions, public.goose_db_version, public.history, public.migrations, public.queue_snapshot_chunks, public.spans, public.trace_runs, public.traces, public.worker_connections;
```

No `CASCADE` — `DROP TABLE` without it IS the exhaustive dependent check, enforced by Postgres. No
`IF EXISTS` — a partial state had to fail rather than be papered over, which is what
`tables_present == 14` exists to catch. Verified independently from a terminal after the run:
`PASS: all 14 dark-Inngest tables are gone from soleur-dev`.

**No committed probe survives to re-answer "are the 14 still gone".** `inngest-rls-drop-6488.sh`
was deleted with the tracker it served, so a future reader wanting that answer issues an ad-hoc
Management API `pg_class` count against `mlwiodleouzwniehynfz`. That is deliberate — a probe whose
tracker is closed is cruft that reports into nothing — but it is recorded so nobody goes looking
for a file that was removed on purpose.

### The verdict that was recorded for two months and never seen (#6617)

#6617's probe was not broken and the dedicated host was not dark. The operator posted
`RESULT: PASS` on 2026-07-20. The probe filtered comments on
`authorAssociation in (OWNER, MEMBER, COLLABORATOR)` — the anti-forgery control #7448 added for a
public repo — and **`authorAssociation` is computed against the READING token's visibility**.
Measured on the same comment, two tokens, within one hour:

| Token | `authorAssociation` for `deruelle` | Old filter |
|---|---|---|
| operator PAT | `MEMBER` | honoured |
| sweeper `GITHUB_TOKEN` | `CONTRIBUTOR` | **dropped** |

The operator's `jikig-ai` membership is private, so under the sweeper's token the verdict silently
vanished and the probe reported FAIL nightly against an issue that had already answered. The fix
for a forgery hole was itself undetectably lossy.

`scripts/lib/trusted-verdict.sh` resolves `GET /repos/{owner}/{repo}/collaborators/{login}/permission`
instead — effective permission, independent of membership visibility — and honours `admin`,
`maintain` or `write` only. It answered 200 under `GITHUB_TOKEN` (measured in sweeper run
[35470503032](https://github.com/jikig-ai/soleur/actions/runs/35470503032), which prints
`observed authorAssociation=CONTRIBUTOR` next to `would close with verdict=PASS` — the reading and
its fix in one log), so the CODEOWNERS-derived fallback held in reserve was not needed.

This addendum flips nothing. ADR-100 stays `adopting`; the `accepted` flip is #6178 `[corrected 2026-09-28, #7230: this read #7230, which closes with the placement rule and never owned the flip]` and the day-7
soak reading it depends on is the 2026-09-19 (#6178) addendum above.

## Addendum — 2026-09-20 (#8079) — `op=registry-probe` becomes three-valued, and the dark-host gate gains a second consumer

**What changed.** `op=registry-probe` used to have two outcomes: a live `registry_empty=` reading on
HTTP 200, or `exit 1` on any non-200. Since #8079 its non-200 branch routes through the same
`inngest_execute_registry_gate` that op=execute step 2.0 consumes (`tests/scripts/lib/inngest-host-dark-gate.sh`,
#8054), so the op now has THREE outcomes: the live reading (exit 0, `registry_empty=…`), a
`HOST-STATE VERDICT: dark` (exit 0, NO `registry_empty=` line, a `::warning::` naming what was not
measured), and a `REFUSED (<token>)` (exit 1) whose remedy is written for a standalone read-only
diagnostic — never a mutating op, never SSH. The plan at
`knowledge-base/project/plans/archive/20260920-221311-2026-09-20-fix-registry-probe-dark-gate-plan.md` is the design record
(D1–D10 and its review round).

**Why `dark` exits 0 here.** The op answers "is the dedicated registry empty"; a dark host answers
that question from its own rows rather than from a live read, which is a verdict, not a failure to
run. Non-zero is reserved for "could not measure". The confusion cost — a green run that measured no
registry — is paid in the message: the notice omits the `registry_empty=` triple and the warning says
so. The runbook's Window procedure 1(a) and pre-flight-hang item 3 read it that way.

**What `dark` establishes post-cutover, precisely.** The cutover completed on 2026-09-15 (addendum
above), so `dark` is reachable today only after `op=rollback` — which is `systemctl stop` on the same
`boot_id`. The gate establishes "not serving as of the newest probe row, flag pre-arm on the
heartbeat, no FSM transition since". It does NOT establish "nothing registered since boot": the
server served ~70 registered functions on that boot before the stop, and those registrations persist
in the durable backend. The op's messages were corrected to that scope in the #8426 review.

**The duplication is accepted and ledgered.** The probe arm's plumbing is byte-parallel to 2.0's
(prefix-normalised and pinned by the suite's plumbing-parity guard; `SOLEUR-DEBT` marker at the arm's
head, trigger: a third consumer). The lib's header still names 2.0 as its consumer; the census in
`apps/web-platform/infra/cutover-inngest-workflow.test.sh` pins the consumer set at exactly
`{execute, registry-probe}` by occurrence count over every arm plus the whole file.

## Addendum — 2026-09-25 (#8754) — the inngest firewall is bound at server creation; the attachment is forgotten

**What was wrong.** The deny-all firewall `soleur-inngest` (id 11269127) was bound by
`hcloud_firewall_attachment.inngest`, whose `server_ids` held one server id. Measured on
2026-09-25 through the Hetzner API: the firewall had `applied_to=[]`, the live host 167310350
(born 2026-09-24 18:57 UTC by an `inngest-host-replace` run) had `firewalls=[]`, and a TCP connect
to its public IP answered on port 22. The data ports (6379, 8288, 8289, 9000) did not answer: they
are closed or dropped by the host itself, not by Hetzner. Host-local nftables and the HMAC
boundary on `/api/inngest` were unaffected, but the public-interface control this ADR records
(Decision, SEC-H1/H2) was absent for the host's whole life.

**The premise that kept the attachment out of the replace is withdrawn.** It was not in the
Apply-path constraint bullet (recorded #6197), which never mentions the attachment. It was in two
code comments. The old `inngest-host.tf` comment on the attachment said the new host "boots with NO
hcloud firewall attached until the next full/drift apply reconciles server_ids". The
`inngest-host-replace-gate.sh` header said `hcloud_firewall_attachment.*` "(server_ids,
non-ForceNew) does NOT change, so it is DELIBERATELY absent from the allow-set". No actor ever did
that reconcile: the drift check only plans, the per-merge apply never targeted the attachment, and no
other workflow applies it. The gap was not new. The 2026-07-20 plan
(`knowledge-base/project/plans/archive/20261013-041741-2026-07-20-feat-inngest-liveness-marker-discriminators-and-registry-probe-op-plan.md`,
architecture P1-4) recorded that for this reconcile "no such automated path exists", and the gap was
accepted anyway, on a premise that plan had just shown false. The Apply-path bullet itself stands. Its replace gate now also requires the
replacement to be born bound to the firewall (`firewall_not_bound`).

**Decision.** The firewall binds through `hcloud_server.inngest.firewall_ids =
[hcloud_firewall.inngest.id]`. The hcloud provider (v1.63.0) sends `firewall_ids` as
`opts.Firewalls` inside ServerCreate, so every birth and every `-replace` creates the host with the
firewall already applied, before first boot. An `hcloud_firewall_attachment` attaches only after
first boot, even when it is targeted (the difference ADR-145 records). `firewall_ids` is not
ForceNew, and a later change to it applies in place. It is also Optional+Computed, so deleting the
line detaches nothing and plans nothing. No plan-level check would see that regression, which is why
Guard 1 in `apps/web-platform/infra/inngest-host.test.sh` exists. The attachment becomes
`removed { from = hcloud_firewall_attachment.inngest  lifecycle { destroy = false } }`. Under
`-target`, a `removed` block is planned only if its address is targeted, so the per-merge `apply` job
targets that address. The `inngest_host` job stops targeting it (its shape gate would refuse a
forget). The block and the `-target` stay permanently, as the `doppler-write-token.tf` forgets do: a
`removed` block for an absent address is a no-op tombstone. The rationale for the two `-target`
lines is in `apply-web-platform-infra-job-rationale.md` (preamble note), per ADR-231.

**Why the live gap does not close in this PR.** Any binding that references
`hcloud_server.inngest` pulls the server into a `-target` plan. The server there carries the pending
ForceNew `user_data` replace, so a merge apply could not bind the firewall without replacing the sole
scheduler. The live host gains the firewall at its next `inngest-host-replace`. Until then two
dispatches refuse: `inngest-host` (its shape gate reds `server_touched`) and `inngest-volume-recut`
(its gate reds `inngest_server_touched`, since it must plan zero server actions). The route is the
replace first, then either of them.

**Alternatives added to the record (both rejected):**

| Alternative | Why rejected |
|---|---|
| Target the attachment in the `inngest_host_replace` job and add a gate counter that requires its update | It still leaves a window: the attachment applies after first boot, so the host still boots unfirewalled. It also leaves a partial-failure dead end: a replace that creates the server and then fails on the attachment strands the host unfirewalled, and a retry is another replace. It also adds a gate change and a new recovery route. |
| Bind by `label_selectors` on the firewall (`apply_to { label_selector = … }`) | Every production host here shares the label `app = "soleur-web-platform"`, so this needs a dedicated label. That label becomes a new security-bearing key on a shared label scheme, where any host that carries it gets the deny-all firewall. It also opens a second binding channel that Guard 1 would have to police. |

**Guard.** Guard 1 in `apps/web-platform/infra/inngest-host.test.sh` pins the binding, the deny-all
firewall and the forget; its header lists the properties.

**Still open.** git-data, the registry, grok_dogfood and the web hosts still bind by attachment. They
re-attach inside their replace plans, so each boots briefly before its firewall attaches. Moving them
to `firewall_ids` is tracked on #6442.

**Post-replace check — measured 2026-09-27.** The replace this addendum waited on has run.
`inngest-host-replace` run 36327637204 was dispatched from `main` at 517bf59d85, after PR #8831 and
PR #8873. It created server 167651172 at 2026-09-27T14:56:48Z and deleted 167310350, which now
returns 404. Hetzner API reads at about 15:02Z:

- the server's `public_net.firewalls` is [11269127: `applied`];
- firewall 11269127 (0 rules) has `applied_to` = [167651172].

On those API reads, the sentence above that the live host gains the firewall at its next
`inngest-host-replace` is superseded: it has gained it. As corroboration only, TCP connects to
95.217.161.110 on ports 22, 8288 and 6379 time out (dropped, not refused). Whether the
`inngest-host` and `inngest-volume-recut` dispatches stopped refusing after the replace was not
measured. The legal record is the 2026-09-27 addendum of
`knowledge-base/legal/audits/2026-09-25-8754-inngest-cloud-firewall-determination.md`.

## Addendum — 2026-09-28 (#8734) — 411798619 is released before SOAK CLEAN

**What changed.** Hetzner snapshot image `411798619` (`inngest-cutover-pre-20260723T153403Z`, web-1's
root disk, taken by `scripts/cutover-inngest.sh` `op=backup` on 2026-07-23) was deleted on
2026-09-28T08:01:45Z, on the operator's per-command go-ahead: `DELETE /v1/images/411798619` answered
`204` and the next `GET` answered `404 not_found`. The evidence record is #8734 comment 5865894224.
This departs, for this one image, from the verb order in the 2026-09-19 addendum: "wait for the NEXT
sweep's comment to read SOAK CLEAN again … release the four `inngest-cutover-pre-*` hcloud images
(398857857, 406654994, 407991378, 411798619 …)".
That addendum is superseded as to `411798619` only, not edited. The other three images it names
(398857857, 406654994, 407991378) were already gone when the project was read on 2026-09-28: the
Hetzner image actions show `delete_image` for each on 2026-09-24, recorded on the unmerged PR #8626.
That PR also carries a 2026-09-23 addendum to this ADR that retains `411798619` until SOAK CLEAN.
This addendum supersedes that clause. On rebase, #8626 orders its 2026-09-23 addendum above this one
and marks the clause `Superseded 2026-09-28 (#8734)`.

The image was this ADR's Inngest-cutover rollback substrate. It was never ADR-119's rollback anchor:
ADR-119 §(b) says not to take a pre-cutover Hetzner snapshot, and a server snapshot holds the root
disk only, never an attached volume. ADR-119 is cited, not edited here.

**Rollback value: about nil.**

- No arm restores from the image. `op=rollback` re-arms web-1's own quiesced scheduler from its live
  root disk, and no op reads an `inngest-cutover-pre-*` image back.
- The image predates the completed cutover. It was taken for the 2026-07-23 attempt, and no
  `op=backup` ran for the 2026-09-15 cutover (2026-09-19 addendum).
- A restore would bring back a root disk two months stale, whose credentials have since been revoked
  or rotated: the prd token on 2026-07-30, `workspaces-luks-boot` (#8632, PR #8703),
  `web-probes-read` (#8705, PR #8733) and the minter tokens (#8737).

**Retention cost.** The image held `soleur/prd` secret values and personal data from web-1's root
disk past their purpose. That is an Art. 5(1)(e) storage-limitation cost and an Art. 32 security
cost. Rotating the tokens that could read Doppler does not invalidate the other secret values the
image held; only rotating those values, or deleting the image, does (#8734). The legal records
carry the determination: `knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md`
§Addendum — 2026-09-28 (#8734), where the image-use sub-limb is CLEAN from the image's creation to
its deletion, and the matching `knowledge-base/legal/breach-register.md` and
`knowledge-base/legal/compliance-posture.md` entries.

**Soak state.** SOAK CLEAN is unlikely before the 2026-10-06 horizon. The soak read `UNEXPLAINED=1`
on 2026-09-27. The 2026-09-25 update to the 2026-09-19 addendum expects the heaviest slice to
outgrow the host's page budget around 2026-09-28, after which the probe reads CANNOT ESTABLISH
until #6178 closes, and past 2026-10-06 it refuses (`horizon_passed`). Waiting for SOAK CLEAN would
have kept the image to #8734's own 2026-10-06 expiry for a rollback that has no value.

**Scope.** This ADR's status (`adopting`) and #6178's close order are unchanged: flip
`adopting → accepted` on a clean reading, re-read SOAK CLEAN, then close #6178 last. The release
verb has no image left to act on, since #8734 satisfied it for `411798619` ahead of SOAK CLEAN.
`scripts/followthroughs/inngest-soak-6178.sh` still names `411798619` in its `SNAPSHOTS` line, so
its ACTION REQUIRED text for the release verb is stale; the #8626 branch rewrites that line. This
addendum flips nothing and closes nothing.

## Addendum — 2026-09-28 (#8562) — a new actor on the sole scheduler: the provision unit, and the ordering rule it creates

[ADR-257](./ADR-257-inngest-host-provisioning-runs-in-a-latched-retrying-unit.md) moves the dedicated
host's zot login, isolation check and pull → bootstrap block out of once-per-instance `runcmd` into
`soleur-inngest-provision.service`, a oneshot that retries (120 s at first, backing off to 15
minutes) and is re-started 90 s after every boot until a latch is written after a non-degraded
`inngest-bootstrap.sh` success. This addendum records what
that means for this ADR. It amends no Decision.

- **A new actor.** Each retry re-runs the bootstrap, and the bootstrap restarts `inngest-redis` and
  `inngest-server` and re-enables the flip timer. Before #8562 only one first-boot run did that. The
  unit can now do it again, on the fleet's sole scheduler, at any time until the host latches.
- **The FSM quiesce.** Immediately before every bootstrap run, the unit stops
  `inngest-cutover-flip.timer` and `inngest-luks-cutover.timer` and waits, bounded at 300 s, until
  neither `inngest-cutover-flip.service` nor `inngest-luks-cutover.service` is activating. If the
  bound expires it emits `provision-fsm-busy` and the attempt retries. Without it, a retry that
  coincided with `op=resume` could restart the server inside the flip's `verify_serving` window and
  drive the FSM to `aborted`, which `op=resume` does not accept and which needs a `/mnt/data` recut
  to leave. The same bounded wait also holds while `/var/lib/inngest-luks-cutover/frozen-active`
  is non-empty or the flip FSM's host state slot shows `"flag":"flipping"`. The timers come back
  on both paths: on success the bootstrap re-enables them as before, and on a failed attempt the
  unit's exit handler restarts every timer that was active when the quiesce stopped it.
- **`op=resume` runs only after the new host's `bootstrap-done`.** `bootstrap-done` now carries
  `iid=<cloud-init instance-id>`, so the new host's row cannot be confused with a late row from the
  destroyed one (both share `host_name` during a replace). This is runbook order
  (`inngest-server.md` § "Provision unit (#8562)"), backed by the unit-side quiesce. A cutover gate
  row that refuses `op=resume` until the new `iid` has emitted `bootstrap-done` is a tracked
  deferral, not part of this change. **Shipped 2026-10-07 as op=resume G4 (#9177)** — the gate runs
  `inngest-provision-unit-8562.sh` itself and refuses anything but `verdict=PASS` for the current
  iid, so the runbook ordering rule can no longer be silently skipped (see the 2026-10-07 addendum).
- **The singleton property is unchanged.** A host that provisions late never serves on its own
  authority: `inngest-server-flip-guard.sh` refuses a production start on an inherited `done`, one
  this host carries no `done-owner` marker for (Decision 6, added 2026-08-12, #7228). A replaced
  host's fresh root disk has no marker until its own verified flip, which `op=resume` drives. systemd runs one instance of the unit, so the timer and `runcmd`'s single start
  serialize onto one job.
- **Delivery is unchanged.** The 2026-08-25 addendum's replace-only constraint holds: the unit
  reaches the host only at its next `inngest-host-replace` plus `op=resume`, and a provisioned
  host's reboot does not re-provision it. Recovery is never an SSH step or a latch delete;
  re-provisioning is a replace.

## Amendment (2026-09-29, Ref #7463/#7308) — the CLI pin gains a named freshness owner; Phase-0 findings re-spiked against v1.45.1

### CLI pin freshness

The `inngest_cli_version` / `inngest_cli_sha256{,_arm64}` pin in `inngest.tf` sat at
v1.19.4 for ~4.5 months (29 stable releases behind `releases/latest` at bump time)
with no owner — the gap #7308 named and #7463 fixed. The mechanism now has all three
halves, matching the zot-pin precedent (#7282):

- **Detection** — the `Detect inngest CLI pin drift` step on `.github/workflows/rule-audit.yml`
  (1st + 15th — **lands in PR-B; absent until it merges**) computes the tag-ordered
  release delta and pin age, and files one idempotent issue labeled
  `inngest-pin-drift` + `action-required` at >= 5 releases or >= 45 days.
- **Enforcement** — `apps/web-platform/infra/inngest-cli-staleness.test.sh` (offline,
  per-PR, deploy-script-tests): arch-keyed tf<->sidecar coherence, exactly-once pin
  form, single-source checksums.txt, 60-day capture-age backstop, previous-pin
  rollback rows, version-scoped follower-claim register. Mutation battery:
  `inngest-cli-staleness-mutation.test.sh` (25 cases, incl. the two declared
  stay-green boundaries: a coherent two-file arch swap and a fully coherent
  rollback are not offline-detectable — the poll is the network half).
- **Analysis of record** — `apps/web-platform/infra/inngest-cli.provenance.md`
  (same sidecar shape as `zot-image.provenance.md`), refreshed at every bump by its
  `## Bump procedure`, which prescribes re-measuring rather than re-wording.
- **Nothing auto-writes the pin.** The monitor files an issue; a human/agent opens
  the CI-gated PR. This is deliberate, not an unfinished follow-up: an auto-bump
  would land a scheduler upgrade without the re-spike the bump procedure requires.
- Liveness probe for operators: `apps/web-platform/infra/inngest-cli-pin-probe.sh`
  prints `PINNED=`, `CAPTURE_DATE=`, `VERDICT=` in under a second, offline.

### Phase-0 findings re-spiked against v1.45.1 (evidence: `knowledge-base/project/specs/archive/20261013-051752-feat-one-shot-7463-inngest-cli-pin-bump/phase0-respike-evidence.md`)

| Finding | Verdict on v1.45.1 |
|---|---|
| Route-once fan-out (multi `--sdk-url`, same app id) | **HOLDS** — one app, last-writer URL, 4/4 events on one instance |
| `runs(filter: RunsFilterV2!)` enumeration + `startedAt` | **HOLDS** — and `cronSchedule` is now POPULATED on run nodes (was null on v1.19.4). Probes still bucket on `startedAt`; the invariant never depended on the field |
| Postgres swap with retained Redis → FLUSHALL mandate | **HOLDS** — identical replay observed: stale continuation completed against the empty backend, cron fired from the stale Redis schedule |
| Flag surface the repo passes | **HOLDS** — `start --help` diff is additions-only (`--connect-*-grpc-*`); `--postgres-conn-max-idle-time` is MINUTES per `cmd/start` source at tag, `signkey-prod-` strip still required |
| `inngest pause` drain verb | **ABSENT on both endpoints** — the `warn`-guarded drain call in `inngest-bootstrap.sh` was dead on v1.19.4 too; not an upgrade regression (follow-up #9219 filed) |
| Connect listeners | **UNCHANGED bind set, corrected in review** — v1.19.4 already binds `*:50052`/`*:50053`/`*:8289` wildcard (measured both binaries); v1.45.1 only adds the `--connect-*-grpc-ip/-port` ADVERTISE flags. And the host's nftables input chain is `policy accept` with drops on `:8288`/`:8289` only — the connect ports are reachable intra-subnet on BOTH versions. Decision 3's ":8289 binds loopback if Connect is unused" is stale (see correction marker there) |

### Merge-vs-apply boundary (unchanged)

Merging the pin is host-inert but pipeline-active: `mint-inngest-bootstrap-tag.yml`
fires on the pin change, mints the next `vinngest-v*` tag (its own semver series —
patch+1 over remote max, NOT the CLI version), and the ADR-232 bump bot opens the
cloud-init pin PR. The LIVE flip still needs that auto-PR merged plus an
operator-gated `inngest-host-replace` dispatch in its own window (the only flip
path — `deploy inngest` posts to the web host where the inngest arm is quiesced and
refuses; replace is destroy+recreate, i.e. minutes of scheduler-dark, and in-flight
runs are SIGKILLed at destroy — the in-place drain never runs on that path) — after
enumerating the FULL pending `user_data` delta, the shared-Postgres concurrency
check, and a pre-flip Postgres backup, because `start` runs goose migrations and the
v1.19.4→v1.45.1 delta includes two data-destroying migrations
(`000006_apps_unique_active_name` force-archives+renames duplicate app names;
`000007_spans_is_deferred` DROPs the column) plus rebuildable index DROP+recreates
(000008/000009/000010). The follow-through tracker is filed at this PR's merge.

## Addendum — 2026-10-07 (#7777, #8078, #9177) — the latch becomes a ledger, and two gate rows close

Three related changes, all on the surfaces this ADR owns. It amends no Decision.

- **The latch is now an append-only LEDGER, and `op=reflush` is its second record type
  (#7777).** The monotonic latch that #7228 added — existence of
  `/mnt/data/inngest-cutover/flip-done.latch` means "a FLUSHALL has already run" — had no
  authorized way to be superseded: a deliberate recut (the `inngest-volume-recut` apply target's
  `redis_keys > 0` refusal) could require the store emptied a second time, and the only answers
  were a volume wipe or an out-of-band latch delete against the deny-all host. The latch now
  holds one record per line — `flushed_at=… host=… dbsize=…` for a performed FLUSHALL, and
  `cleared_at=… run=… by=… boot_id=…` for a reviewer-gated authorization to flush again —
  appended with `>>` and never edited or truncated. `flush_already_performed` reads the NEWEST
  record: a `cleared_at` supersedes the `flushed_at` it follows without erasing it, a later
  `flushed_at` re-latches, and any other tail fails closed. That is the same monotonicity one
  level up — a record is superseded only by a *later* record, never rewritten.
- **The authorization rides the flag value, not a new secret.** `soleur-inngest/prd`'s
  boot-isolation self-check is an exact-set match on the config, so no new secret name can
  exist (the same constraint that kept the done-owner marker out of Doppler, #7228). `op=reflush`
  writes `INNGEST_CUTOVER_FLIP=reflush,run=<gha-run-id>,by=<actor>` — the run id and the
  dispatching actor ARE the evidence — and the on-host `reflush` arm appends the `cleared_at`
  record, stamping `cleared_at` and the host's own `boot_id` at the host so a clear can never be
  attributed to a boot that did not record it, then re-enters the shared
  `stop → FLUSHALL → assert → flushed → start → done` path. A bare or malformed `reflush`
  carries no authorization and is refused twice over: G4 refuses it off-host before the write,
  and the FSM arm refuses it again on-host (`reflush-evidence-invalid`). The op sits behind the
  same `inngest-cutover` required-reviewer environment as `op=arm`, gated on a terminal flag
  (G1), latch-must-EXIST off-host — the inverse of arm's G3.7 (G2) — and host audibility (G3).
  `_erg_flag_class` deliberately does NOT learn `reflush`: the execute gate's armed class stays
  set-equal to the flip guard's prod-start allowlist (`armed|flipping|flushed|done`), and a
  `reflush` value correctly fails both unreadable.
- **G8 carries E10's not-serving predicate (#8078).** Recorded under §7's RESOLVED note.
- **`op=resume` proves the host generation finished provisioning (G4, #9177).** The deferral
  named in the #8562 addendum is shipped: `flushed` starts a prod scheduler on the current host
  generation, and the generation's `bootstrap-done` must be evidenced first. The gate runs
  `inngest-provision-unit-8562.sh` — the same probe the page-triage runbook uses — which anchors
  on the newest `provision-unit-armed` row's `iid=` so a predecessor's done can never satisfy
  it, and `resume_bootstrap_decide` proceeds only on literal `verdict=PASS` + exit 0.
  `bootstrap-done-DEGRADED` (SQLite-only) is a named refusal, never a pass; `not-delivered`,
  `in-progress`, probe-fault, and every unexpected shape each refuse with their own remediation.
  The check sits after G3's audibility gate and before the mutating `flushed` write, so a
  refusal costs nothing to leave.

## Addendum — 2026-10-09 (#8285)

Appended; nothing above is changed. Where this ADR names `apply_target=inngest-volume-recut` as a
remediation dispatch, that dispatch no longer exists once PR A of #8285 has merged (the job is
converted into `inngest-backstop-retire`, which retires the plaintext Redis backstop and recuts
nothing). A standing flush latch therefore has no in-repo remediation dispatch (#7777, closed, is the
record of why the latch has no append-only clear). See the ADR-142 addendum of 2026-10-08.

**Appended 2026-10-09 (#8285 PR B).** The `inngest-backstop-retire` dispatch the paragraph above says PR A converted the recut job into has itself been deleted: it ran three times on 2026-10-09 (runs 37950928039, 37955244979, 37958051426), the plaintext volume answered 404, and PR B removed the job, its gate library and its wipe host. The Inngest dispatch surfaces that share the `deploy-inngest-restart` mutex are now `inngest-host`, `inngest-host-replace`, `cutover-inngest.yml` (`op=luks-cutover` and the rest; `op=luks-rollback` is retired), `deploy-inngest-image.yml` and `restart-inngest-server.yml`. See the ADR-142 addendum of 2026-10-09.

## Addendum — 2026-10-18 (#10136) — transport confidentiality on the `:8288` send path gets a successor decision, ADR-294

Appended; nothing above is changed, and no dated record is edited. The 2026-09-15 addendum records transport confidentiality on the app-to-host link as "accepted, not provided" (encryption-posture ledger row, exception tracked on #6897 and now #10136). [ADR-294](ADR-294-inngest-link-tls-terminator-and-flagged-flip.md) (status `adopting`) decides how that acceptance ends for the `:8288` send path: a host-local `stunnel4` terminator on `10.0.1.40:8443`, a Terraform-minted pinned certificate delivered through Doppler, and a Doppler-flagged, data-driven URL flip chosen by a single resolver in `ci-deploy.sh`.

Until ADR-294 reaches `accepted` (a verified handshake plus a 48 hour soak in which the `legacy_8288` packet counter does not move), the acceptance above stands unchanged and this ADR's wording about the link is still true of production. Once it does, ADR-294 supersedes that acceptance **for the `:8288` send path only**. It does not cover the `sdk_url` poll from the Inngest server to the app (a dated, tracked disposition to 2026-12-10) or the step-call leg through Cloudflare (blocked on #10479). Two facts here are unchanged by it: the host has no inbound path, and a change to the host template still reaches the host only through the `inngest-host-replace` dispatch (the 2026-08-25 addendum), followed by the human-approved `cutover-inngest.yml -f op=resume` while the cutover flag is `done` (#7228). The one host replace that delivers the terminator is that same bounded disruption of the sole scheduler. See ADR-140 for the posture-as-design-default rule and ADR-118 for the pinned-certificate precedent.

## Addendum — 2026-10-25 (#10112) — the boot-trace retention claim is superseded, but only for as long as the window lasts

Appended; nothing above is changed. Consequences item 4 of the 2026-07 incident addendum (the text anchored to Decision 6a) states the `SOLEUR_INNGEST_BOOT_STAGE` sink retention as about 3 days and the boot trace as irrecoverable by construction. That figure was a free-tier reading. `betterstack-log-query.md` records that source `soleur-inngest-vector-prd` reported `logs_retention=90` when measured on 2026-09-04 (#7772; the attribute is per source). The trace is therefore recoverable only while it is inside that window; it is not recoverable by construction and not guaranteed either. It was measured on two endpoint shapes on that one day, so re-read the attribute before relying on it. The decision (diagnose with a boot that can try to bind) does not depend on it.

## Addendum — 2026-10-26 (#11080) — the provision unit's quiesce is the flip FSM only

Appended; nothing above is changed. The 2026-09-28 (#8562) provision-unit addendum's "FSM quiesce" bullet names both the flip and the LUKS cutover timers and services and the `frozen-active` hold. The LUKS cutover leg left the user_data template at #11080 (the image stopped baking it at `vinngest-v1.1.61`, #10966); see the addendum of the same date in ADR-257 for the current shape. Nothing else in this ADR changes.

## Addendum — 2026-10-26 (#9927 item 2) — the terminal arms now run a bounded read-only probe

Appended; nothing above is changed. The four terminal arms of `run_flip` (`done`, `rolled-back`, `aborted`, and an unset or unknown flag) still change no flag and emit no FSM row, but they now call a bounded read-only probe (`luks_key_probe_tick`); see ADR-282's addendum of 2026-10-26. Decision 6a's "idempotent no-ops" wording reads with that exception.

## Addendum — 2026-10-27 (#10540) — Decision 4 amendment: the app copy of the channel keys is now derived, and rotation has a route, ADR-307

Appended; nothing above is changed, and no dated record is edited. The 2026-07-24 amendment to Decision 4 records that `INNGEST_EVENT_KEY` and `INNGEST_SIGNING_KEY` are one shared app-to-host channel credential whose values in `soleur/prd` and `soleur-inngest/prd` must be equal, and that its live fix was a copy "out-of-band" into `soleur/prd`, with a reconcile that used "the Doppler copy (or `terraform apply -replace=random_id.inngest_{event,signing}_key_dedicated` + copy)". That description is superseded for how the app copy is produced; the shared-channel contract and the G3.5 parity gate it states are unchanged and still hold.

Since #10540 the `doppler_secret.inngest_{signing,event}_key_prd` values in `inngest.tf` derive from `random_id.inngest_{signing,event}_key_dedicated`, the same source the dedicated secrets use, so equality holds by construction and there is no separate copy step and no out-of-band write. `ignore_changes = [value]` stays on the app secrets, so a plain apply still moves nothing; a rotation is `-replace` of the dedicated `random_id`s and then of the app secrets, reached only through the dispatch-only `inngest-key-rotate.yml` route. The route, its two-phase order, the Hetzner soft reboot that restarts the dedicated scheduler (the earlier `restart-inngest-server.yml` lever terminates on web-1 and cannot reach `10.0.1.40`), the rollback confirm in the link flip, and the accepted residuals are decided in [ADR-307](ADR-307-inngest-key-rotation-route.md). Between the two phases the copies legitimately differ, and the G3.5 gate fails closed in that window. The orphaned `random_id.inngest_{signing,event}_key_prd` are state-only and their removal is tracked in #11293.

## Addendum — 2026-11-07 (#6178) — flip to `accepted`

Appended; nothing above is changed, and no dated record is edited. The status line above and the
frontmatter `status:` now read `accepted`; everything below stays as written.

- **Authority.** Ruled by CTO agent, 2026-11-07, on #6178 (epic #10390 residual, scope/close
  call): the motivating scope — extraction off the web backends onto a dedicated host — is
  delivered and has run production ~7.5 weeks. `hcloud_server.inngest`
  (`apps/web-platform/infra/inngest-host.tf`), cutover completed 2026-09-15 (`op=execute`,
  run 34947956908); `web_colocate_inngest=false` gates bootstrap on fresh web hosts
  (`cloud-init.yml`); the dedicated host runs no cloudflared; `INNGEST_BASE_URL=http://10.0.1.40:8288`
  ends the split-brain this decision was written to prevent.
- **Acceptance evidence.** The 7-day per-`(function_id, startedAt-bucket)` exactly-once reading
  was the planned acceptance test, and it substantially ran: the enrolled probe
  (`scripts/followthroughs/inngest-soak-6178.sh`) reported `UNEXPLAINED=0` on 2026-09-25 (2404
  measured runs, comment 5839440887) and again on 2026-09-26 (2631 runs, comment 5849570153),
  each qualified by newly-registered functions whose trigger attribution was a precondition to
  flipping (2, later 4). That attribution and the flip verbs never ran, and the probe reported
  `horizon_passed` on 2026-10-06 — the heaviest slice outgrew the host's page budget and the
  day-7 reading can no longer be taken. Measured production is the corroborating evidence:
  ~7.5 weeks on the dedicated host including the live sanctioned host replace of 2026-10-26
  (`SOLEUR_INFRA_PULL_APPLIED version=5` 2026-10-26T13:44:27Z, tracked on epic #10390) —
  a stronger acceptance signal than the planned 7-day sample.
- **Disclosed residual — the terminal reading was NOT clean.** The last takeable full reading
  (2026-10-03, comment 5973167424: `SOAK NOT CLEAN`, qualified) carried `UNEXPLAINED=2` multi-run
  groups — bucket 1492102 (function `26e6836b`, ×2 within 2026-09-27T15:20–15:40Z, ~25 min after
  the #8754 firewall-replace host birth, sharing the function id and catch-up shape of two
  groups the probe had already attributed to resume catch-up — a hypothesis, never recorded as
  attribution) and bucket 1492317 (function `4b7b1e68`, ×2 within 2026-09-30T15:00–15:20Z) —
  plus 4 unmeasured functions. The probe's own operator verb was to attribute each group
  against `routine_runs` before any flip; that investigation lapsed undischarged when the
  horizon passed, so the groups were never established benign or malignant. They are recorded
  here rather than smoothed into "incident-free": the flip rests on the two clean readings plus
  ~7.5 weeks of production, and the post-horizon window is unmeasured — the honest limit of
  this record.
- **Cutover sequence precision.** "Cutover completed 2026-09-15" above anchors on the
  `op=execute` run 34947956908; the full sequence was `op=execute` (34947956908) → the FSM
  `done` write under `op=arm` (34948112813) → `op=verify` (34974655656).
- **Close-out state.** The four `inngest-cutover-pre-*` rollback snapshots were verified
  released 2026-11-07 (all four ids answer 404 image-not-found on the Hetzner API). HA is
  re-filed as #6185 (open); nothing rides the ~2026-11-23 window — a failover pair is
  meaningless-or-harmful while queue/run state sits on the sole-copy LUKS volume. #6178 closes
  once this flip merges.

## Addendum — 2026-11-10 (#9421) — Decision 1's private VIP is scheduled

[ADR-327](ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md) puts a private Hetzner load balancer in front
of the web hosts for the Inngest SDK URL (PR 4 of the #9421 sequence), which is Decision 1's "private VIP when
active-active-N". Until then the SDK URL is unchanged. The web private IP allowlist on this host is now derived from
`var.web_hosts` and renders the same string.

> **Superseded in part 2026-12-27 (#12868):** the private load balancer is not built. Decision 1's amendment of 2026-11-13
> (public `--sdk-url`) stands, and ADR-327's addendum of 2026-12-27 records the decision. The allowlist sentence is unchanged.

## Amendment (2026-11-30, Ref #12787) — CLI pin v1.45.1 to v1.53.0; findings changed, corrected or added

Evidence and the full row list: `knowledge-base/engineering/operations/references/inngest-cli-respike.md`. Every other Phase-0 finding in the 2026-09-29 amendment holds on v1.53.0.

| Finding | Verdict on v1.53.0 |
|---|---|
| Poll semantics | Both versions write the `unreachable` placeholder at boot and re-ping only rows with a stored error; a healthy steady state sends no PUT. v1.53.0 adds a ping from an in-memory mark (2 PUTs at boot against 1) and keeps the columns of an active named row that the upsert hits. Supersedes "each 60 s sync" in Decision 1 and "periodic sync" and "the server's cron self-heal" in rejected alternative (b), except that the server's own cron health check re-syncs a lost schedule of a stored function |
| Epoch `Time!` bound | The "rejected" finding in the v1.45.1 provenance sidecar did not reproduce: both versions accept an RFC3339 epoch and reject a numeric one |
| Postgres migrations | None between the tags, so the pre-flip backup protects against operator error rather than a schema change |
| Event batch with one invalid event | v1.53.0 accepts the valid rest; v1.45.1 stops at the first invalid event |
| Throttle and retries | From v1.53.0 a retry of a throttled run's first step takes a throttle slot (#5026); on v1.45.1 only a retry more than 5 minutes after the attempt's lease does. Later-step retries, including `claude-eval`, take none on either version. Nothing is dropped in steady state |
| Hard kill during a step | The executing step runs again after the boot, on every version pair including v1.45.1 to itself. `inngest-host-replace` destroys the host, so its window must be quiet |

## Addendum — 2026-12-02 (#12742) — stale app rows are archived by a gated op, never by name

Appended; nothing above is changed. App rows live in the dedicated Supabase Postgres, not Redis, so they survive every host
replace. Under `inngest start` (Poll=false) both v1.45.1 and v1.53.0 ping every row whose `error` is non-empty on
each 60 s tick (see the 2026-11-30 amendment above), so the two placeholder rows left from the private-URL era (`http://10.0.1.10:3000/api/inngest` and
`http://localhost:3000/api/inngest`, both named `""`, owning no functions) keep a plaintext poll to web-1 alive after the
public-sdk_url replace.

- **Removal.** Only through `cutover-inngest.yml op=archive-stale-apps`: the web-host hook
  `apps/web-platform/infra/inngest-archive-stale-apps.sh` calls `deleteApp(id)` (a soft delete: `archived_at` is set) on
  exactly those two URLs, after one complete read and every precondition passing, and re-reads to verify. The op runs in the
  `inngest-cutover` environment (reviewer-gated); `op=archive-stale-apps-dry-run` is the ungated read that precedes it.
- **No restore op.** The op is forward-only (CTO ruling, 2026-12-02). The archived rows are inert: the predicates and the
  re-read prove they owned no function and the public row did not move. Recovery is the dry-run, then apply; a lost public
  row is fixed by the SDK re-sync (the next web deploy, or the runbook's `PUT` re-sync).
- **Forbidden.** `deleteAppByName` deletes the first row whose name matches; every placeholder is named `""`, so it can hit the
  wrong row. No code calls it.
- **Known re-appearance path.** `inngest-bootstrap.sh` defaults `SDK_URL` to the loopback URL; a boot without the rendered
  `sdk_url` would un-archive the localhost row (#13371).

This records the shipped mechanism, not a run: the archive itself happens on the owner's go. The contract (preconditions,
reasons, verification, recovery) is in the runbook's "Stale app rows: `op=archive-stale-apps` (#12742)" section of
`knowledge-base/engineering/operations/runbooks/inngest-server.md`, and the rulings are in
`knowledge-base/project/plans/archive/20261202-231638-2026-12-02-feat-inngest-archive-stale-apps-op-plan.md` ("Technical Rulings"). No new ADR: this
extends Decision 1's control plane, it does not reverse it.

## Addendum — 2026-12-08 (#10544, #13204, #13360, #13535, #13663) — pre-destroy interlocks, the rehearsal, and the birth liveness gate

The replace path now refuses before any destroy when it cannot prove the boot is consistent with what is recorded;
the birth path runs the ledger-scope check and the liveness gate (items 1 and 4 say which check runs where):

1. **Interlocks (replace path).** One step, `tests/scripts/lib/inngest-replace-preflight.sh all`, runs after the
   inherited-`done` preflight and before `terraform init`. It refuses when the CLI version or sha baked in the pinned
   bootstrap image differs from `inngest_cli_version` / `inngest_cli_sha256` (`image`); when the pinned version or arch is
   not the single build named by the encryption-posture ledger row `dedicated inngest host -> web-platform app sdk_url
   poll` (`scope`, fail closed on an unreadable row); and when `soleur-inngest/prd` holds a secret NAME the boot
   isolation check would reject, or fewer than six admitted names (`names`, which executes the `CHKEOF` body of
   `cloud-init-inngest.yml` itself, so the admitted list has one source). The plan step then re-runs `scope` against the
   plan's `after.server_type` and checks the id-pin.
2. **Id-pin.** A replace requires `expected_inngest_server_id`, and it must equal both the plan's `before.id` of
   `hcloud_server.inngest` and the single live `soleur-inngest` server (exact name and `app` label, never `?name=`
   alone). There is no `none` pin: a lost host is reborn by `apply_target=inngest-host`, and this job's destroy-guard
   refuses a bare create anyway. The apply step re-reads the live server and refuses if its id, name or label moved
   since the plan. Modelled on `bastion_replace_identity`.
3. **Rehearsal.** `plan_only=true` now applies to `inngest-host-replace`: it runs every preflight, carries interlock
   refusals (never an instrument fault, which stops it) on to a report, and stops before any apply. The report's one
   `::notice::[inngest-rehearsal]` log line gives the live id and the verdict counts; the exact real-dispatch command is
   printed only when every interlock passed. That is how an inherited `done` flag and the id are learned before the
   operator types the go.
4. **Birth liveness.** The `inngest_host` birth job now ends in the same first-probe gate as the replace
   (`tests/scripts/lib/inngest-first-probe-gate.sh`, reading a 90-minute window against the hourly probe timer), so a
   birth that never emits is a red run; its timeout is 40 min. The birth runs `scope` before terraform and on the plan,
   not `image` or `names`: it destroys nothing, and a foreign name or a stale image shows as a failed liveness gate.
   `deploy-inngest-image.yml`, which deploys to the co-located web scheduler and not to this host (above), runs
   `scope --image-tag` as a conservative check: the dispatched tag and `inngest.tf` on `main` must name the same
   verified build, so a patch or a rollback lands on `main` first.

**Deliberately absent: a zot-digest interlock.** Probing production zot from the privileged runner would add a
CF-Access pull credential to a privileged destroy job, a new credential scope for that job; the boot unit's retry and
the `mirror_only` backfill bound the outage. CTO ruling 2026-12-08, tracked by #13758.

The interlocks prove a dispatch matches the record, not that the record is true: a pin bump that edits the ledger
sentence without the hop-1 re-take still passes `scope`. A rollback to a build already measured (v1.45.1 linux amd64)
rotates the sentence back in the revert commit (`inngest-cli.provenance.md`, Previous known-good pin). The
owner-reserved local untargeted apply runs none of these checks. Refusal tags and remedies: the runbook section "Pre-destroy
interlocks and the rehearsal" in `knowledge-base/engineering/operations/runbooks/inngest-server.md`.

## Addendum — 2026-12-26 (#12158) — the token of Decision 6b leaves config

#14722 removes `doppler_service_token.inngest_arm_write` and its repo secret `DOPPLER_TOKEN_INNGEST_ARM` from config, and its
merge apply destroys both. The proof is the record on #12158; until that apply has logged 2 destroyed, the token is live.
Decision 6b's no-SSH write path stays: `op=rollback` and `op=resume` write to `soleur-inngest/prd` with
`doppler_service_token.inngest_cutover_write`, delivered as a secret of the reviewer-gated `inngest-cutover` environment.
