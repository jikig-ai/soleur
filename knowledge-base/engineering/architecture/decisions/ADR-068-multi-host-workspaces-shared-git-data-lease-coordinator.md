# ADR-068: Multi-host `/workspaces` via shared git-data + per-user worktrees + lease-routed coordinator

- **Status:** adopting — flips to `accepted` when the GA phase (Phase 3) lands in prod. The `replicas = 1` invariant ADR-027 codified remains operationally in force until then; this ADR is the governance gate ADR-027 required for raising it.
- **Date:** 2026-06-30
- **Issue:** #5274 (the explicit re-evaluation trigger); epic plan `knowledge-base/project/plans/archive/20261013-032858-2026-06-29-feat-multi-host-workspaces-layer-plan.md` (PR #5710). Related: #5240, #5273, #5275, #5338, #5546, #5547, #5723.
- **Supersedes:** **ADR-027** (`ADR-027-process-local-state-for-runners.md` — `superseded-by: ADR-068`). ADR-027 self-mandates supersession for any multi-replica diff; this ADR is that diff and carries the Bucket-A migration.
- **Re-opens:** **ADR-059** (`ADR-059-stream-since-disconnect-replay-buffer.md`) — it rejected Redis because "no multi-instance requirement exists." This ADR creates that requirement; the replay buffer migrates to Redis in Phase 4a.
- **Lineage:** AP-013 "Process-local state for runner sessions" → ADR-027 (the governing tier principle this ADR supersedes); ADR-059 (in-process replay buffer); ADR-033 (credential-heavy real-stack execution — the pure-TS Inngest cron substrate for lease reclaim); ADR-038 (team workspaces / workspace-as-grain); ADR-044 (workspace-as-source-of-truth owner-gate, `is_workspace_member`); ADR-030 (self-hosted Inngest Redis — the AOF + `--requirepass` precedent the **distinct** session-Redis reuses). Migration precedents: `029_plan_tier_and_concurrency_slots.sql` / `093_*` (`acquire_conversation_slot` fenced-upsert shape), #5338 (`user_session_state.current_workspace_id` lazy rehydrate).

## Context

Today the backend is entirely single-host: one Hetzner server → one RWO block
volume (`apps/web-platform/infra/server.tf:937-940`) mounted `/mnt/data` →
container `/workspaces` → one Node process → in-memory state Maps. ADR-027
codifies a hard `replicas = 1` invariant; ADR-059 puts the stream-replay buffer in
process memory assuming same-process reconnect. To go live and scale with real
users — for concurrent capacity, HA, GA-readiness, and cost bin-packing (all four
confirmed by the operator) — the `/workspaces` layer must become a cluster. This is
the explicit re-evaluation trigger for **#5274**.

The operator chose the maximum target on both axes: **one workspace's users
servable across multiple hosts concurrently**, and **failover invisible even on
unplanned crash, with near-zero loss of uncommitted (un-pushed) work**. Delivery is
**Approach A** — a staged path that reaches that full end-state, hardest-part first,
with the operator choosing which step gates GA.

**The architectural reframe (settled at brainstorm):** never have multiple hosts
write one git index — it corrupts on any filesystem, a git property, not a storage
one. "One workspace spans hosts" therefore means shared git **data**
(objects/refs) + **per-user worktrees** on host-local NVMe, with collaboration
mediated by git refs + a shared state layer.

**The load-bearing research correction.** The spec/brainstorm inherited
"externalize the 7 ADR-027 Maps → Redis." Focused code research (2026-06-29)
falsifies that as written. Only **1 of 7** Maps needs cross-host visibility AND is
serializable (`userWorkspaces`, registry:46 — and it is **already** Postgres-backed
via #5338). The other live handles cannot be serialized at all: `activeSessions` =
AbortController + Promise resolvers; `_locks` = a Promise-chain mutex;
`pendingDisconnects` = `NodeJS.Timeout`; `_ccBashGates` = AgentSession w/ resolvers;
`activeQueries` = Timers + live SDK `Query` + input queue; `sessions` = the live
socket. A turn's AbortController / SDK `Query` executes in the owning host's
process; only that host can abort it. **The cross-host control problem is not a
serialization problem — it is a routing problem.**

## Considered Options

- **Option A — Shared git-data + per-user worktrees + Postgres write-lease +
  lease-routed stateless coordinator (rejecting Ceph/k8s/NFS-for-the-live-tree).**
  Bare repos (objects/refs) on a shared git-data host over the private net;
  worktrees on host-local NVMe; a per-worktree write-lease in Postgres (mirroring the
  canonical `acquire_conversation_slot` fenced upsert) with writer-side CAS fencing
  at the git-data host; a **stateless** coordinator that routes a session to the
  lease-holding host and forwards control ops (abort/gate/grace) to it. Live-handle
  state stays host-local by nature; cross-host control is routed, not serialized.
  Redis enters only in Phase 4a, scoped to the ADR-059 replay buffer. **(Chosen.)**
- **Option B — Externalize all 7 ADR-027 Maps to Redis (the inherited spec).**
  Rejected — 5 of 7 hold AbortControllers / timers / a live SDK `Query` / Promise
  resolvers that are **not serializable**; "put them in Redis" is not expressible.
  The 1 serializable cross-host Map is already Postgres-backed (#5338); a distributed
  concurrency counter is already Postgres-backed (`concurrency.ts:77-129`). This
  option also front-loads a hard Redis dependency before any host can even land a
  second replica. Recorded as rejected in ADR-027's Alternatives.
- **Option C — Ceph / Kubernetes / shared-NFS for the live working tree.**
  Rejected — shared POSIX storage under a live git index still corrupts on
  concurrent writers (the git-index property above); k8s/Ceph buys an orchestration
  - storage substrate whose operational cost dwarfs the need. The "light path" (no
  Ceph/k8s) was an explicit operator + COO constraint to bound operational burden.
- **Option D — Cloudflare sticky-cookie / Load-Balancer affinity.** Rejected as the
  routing authority — sticky cookies pin to a **dead** host on crash and are not
  lease-aware (route to the wrong host). The Postgres lease is the placement
  authority; affinity is derived from it, not from an edge cookie.

## Decision

Adopt **Option A**, delivered as staged **Approach A**. The decisions this ADR
fixes for every per-step plan:

1. **Shared git-data, per-user worktrees, never a shared working tree.** Bare repos
   (objects/refs) live on a shared git-data host reachable over a private
   `hcloud_network`; each user's worktree is created on its host's local NVMe.
   GitHub remains the durable rehydration source (`ensure-workspace-repo.ts`
   self-heal, #5546).

2. **The Postgres write-lease is the placement authority.** A per-`(workspace_id,
   worktree_id)` lease row (migration 116) records `{host_id, lease_generation,
   acquired_at, heartbeat_at}`. Acquire/reclaim is **one atomic statement** under
   `pg_advisory_xact_lock` — `INSERT … ON CONFLICT DO UPDATE … WHERE heartbeat_at <
   now() - interval '120s' RETURNING`, with `lease_generation + 1` computed
   **in-statement** (never app-side — no SELECT-then-INSERT TOCTOU). A live lease ⇒
   zero rows returned ⇒ the caller lost. Expiry uses **server-side Postgres `now()`**
   only; hosts never self-judge expiry (clock-skew hazard). This is a 1:1 mirror of
   the canonical `acquire_conversation_slot` precedent (`029_*.sql:101-210`,
   re-issued `093_*.sql:50-125`) — not a new pattern.

3. **Fencing is writer-side compare-and-write, NOT a pre-check.** A generation check
   *before* the ref write is TOCTOU: a GC-paused holder reads `gen=N` still-current,
   gets reclaimed to `N+1`, resumes, and writes — the check passed, the write
   corrupts. The **git-data host** holds the per-`(workspace,worktree)` monotonic max
   generation and **atomically rejects any write with `gen < max`** under a per-ref
   lock. The resource server enforces the token (Kleppmann), not the client. Fencing
   — not the heartbeat timeout — is the load-bearing invariant that makes reclaim
   safe.

> **Amendment (CTO ruling, 2026-06-30, PR A review).** `lease_generation` is a
> **globally-monotonic fencing token per `(workspace_id, worktree_id)` that
> survives lock release** — this is a precondition of §3's `gen < max` reject.
> The PR-A review caught that a literal 1:1 mirror of `acquire_conversation_slot`
> made `release_worktree_lease` **DELETE** the row, so the next acquire reset
> `gen` to the column default `1`; with §3's fence that inverts into a
> workspace-level **write outage** (HOST_B reclaims → `gen=2`, releases, next
> acquire `gen=1 < max=2` → every push rejected). Resolution: **`release`
> TOMBSTONES the row** (retains it + its `lease_generation`, ages `heartbeat_at`
> to `-infinity` so the next acquire takes over immediately via the expiry
> disjunct), `host_id` kept so the acquire CASE is unchanged. The monotonic-token
> responsibility stays at the **lock service** (the lease), and §3's fence remains
> the unmodified dumb `reject gen < max` — no `(epoch, gen)` scheme needed. The
> FK `ON DELETE CASCADE` is untouched (Art.17 erasure intact; the tombstone is
> non-personal operational state bounded by worktree count). **Rejected:** (A1) a
> per-resource sequence / side-counter table — breaks the single-atomic-statement
> acquire and shares a hot object; (B) keep DELETE + amend the fence to tolerate
> the epoch reset — pushes safety-critical state into the resource server (wrong
> Kleppmann layer) and the crash path never releases, so the fence would need to
> persist epoch boundaries independently anyway (strictly more state, zero
> benefit). The slot precedent (029) was only ever a concurrency slot, never a
> fence token, so DELETE-on-release was correct there and silently wrong here.

> **Amendment (CTO ruling, 2026-07-01, PR B write-path).** §1's "worktrees on
> NVMe, bare data on git-data" has no native git form (a worktree's objects must
> be local), so PR B adopts the **dedicated-remote replication-push model**: the
> NVMe worktree is an ordinary clone with a SECOND git remote `git-data`
> (`git+ssh://git@<private-ip>/<workspace_id>.git`) ALONGSIDE GitHub `origin`. An
> internal `git push git-data` over `gitWithPrivateKeyAuth` (private net),
> triggered at the **turn/session boundary** (the existing `syncPush` sync points
> — `unregisterSession`/`handleCcCloseQuery` finally), is the push §3's
> `pre-receive` CAS fence guards; it carries `--push-option=lease-gen=<N>
> --push-option=worktree-id=primary`. **The push-options attach to the git-data
> push ONLY, never to the GitHub `syncPush`/`origin` push** (GitHub runs no fence
> hook). The two pushes are distinct durability tiers, not a redundant double-write:
> GitHub = external durable rehydration (the §8 SPOF mitigation, #5546, PUSHED refs
> only); git-data = the shared object store Phase 3's 2nd host reads. Clone wiring
> is **additive** — clone from git-data when enabled AND retain `origin`→GitHub
> (orphaning GitHub would collapse the rehydration story). **Rejected:** (b)
> alternates/network-mount borrow — the `pre-receive` fence would never fire
> (no push), pushing enforcement onto a network-FS write-lock = the shared-POSIX
> corruption surface Option C already rejected; (c) bare-authoritative
> checkout-pull — forces a checkout-from-remote on every session open (latency +
> a private-net failure mode at the worst moment) and makes PR C a semantic
> authority-flip instead of the additive rsync-then-flag-flip it is designed to be
> (Phase 3's 2nd-host *read* of the shared bare store is a (c)-flavored read
> ADDITIVE on top of (a), not a replacement). **Lease activation: GATED behind
> `isGitDataStoreEnabled()`, NOT live, at replicas=1.** A live "monitored
> fail-closed" lease around every write (handoff note 3) adds a fail-closed
> Postgres dependency to every prod turn for ZERO multi-host safety benefit (the
> fence provably never rejects at replicas=1 — same-host gen is stable); it trades
> a concrete single-user-incident regression (silent write block on a lease-RPC
> outage) for a non-existent benefit (`hr-weigh-every-decision-against-target-user-impact`).
> The one flag flips clone + path-split + push-with-gen + lease lifecycle ATOMICALLY
> at cutover; the live lease path is first exercised under real contention at PR C /
> Phase 3, not dark-run on prod. **Scope:** the in-sandbox `GIT_PUSH_OPTION_*` env
> injection is DEFERRED to Phase 3 (the in-sandbox agent pushes to GitHub `origin`,
> not git-data; Phase-2 replication is entirely app-server-side) — `receive.advertisePushOptions
> true` stays in the bootstrap (forward-compat). **Prereq:** `gitWithPrivateKeyAuth`
> (git-auth.ts) is unbuilt and must land before any git-data push/clone wiring.

> **Amendment (CTO ruling, 2026-07-01, PR B bare-repo provisioning).** §3's
> `pre-receive` fence guards a `git push`, but `git-receive-pack` never
> auto-creates its target — the per-workspace bare repo MUST exist before the
> first replication push, and the transport `git` user is `git-shell`-restricted
> (`git-shell -c` permits only `receive-pack`/`upload-pack`/`upload-archive` and
> does NOT consult `~/git-shell-commands/`, so the app cannot `git init --bare`
> through the transport key). **Resolution: a dedicated, separately-keyed SSH
> forced-command provisioning path.** A SECOND ED25519 key on the git-data host —
> distinct from the git-shell transport key, same `git` OS user (repo root is
> `git:git 0750`; per-key `command=` is RUN BY the login shell as `<shell> -c "<command>"`, so
> the login shell must be a real shell — git-shell refuses it with `fatal: unrecognized
> command`, rc=128, measured in the pinned image and corrected by #8043 to `/bin/sh`; the
> confinement is the forced-command map, never the shell) — carries a FIXED
> forced command `command="/usr/local/bin/git-data-provision.sh"`. The wrapper
> reads `workspace_id` from `SSH_ORIGINAL_COMMAND` as an OPAQUE argument (validated,
> NEVER `eval`'d), enforces `^[A-Za-z0-9._-]+$` and rejects `.`/`..`/slash
> (CWE-22, the same posture the fence hook applies to `worktree-id`), builds
> `/mnt/git-data/repositories/<workspace_id>.git`, refuses if it does not
> canonicalize under the repo root, and runs an idempotent `git init --bare`
> under `flock` on a per-workspace init lock (concurrent first-init safe). The
> transport (git-shell) key is UNTOUCHED — provisioning authority and ref-write
> authority are separate credentials with separate blast radii (ADR-068 §6:
> never a cluster-wide cred). A freshly inited repo needs no sidecar seeding: it
> inherits `core.hooksPath` (the fail-closed placeholder → the real CAS fence)
> automatically, and the fence's `stored_max` defaults to 0 on the absent
> `fence/` dir, so the first push at `gen=N` advances `0→N` correctly; the repo
> is inited ON THE BLOCK VOLUME, preserving the reboot-durable fence guarantee.
> The app calls provision UNCONDITIONALLY before each git-data push (idempotent,
> no existence pre-check), gated behind `isGitDataStoreEnabled()`, over the
> private net from the web host — a pure additive `create` that never touches
> GitHub `origin` or the NVMe worktree, keeping the additive rsync-then-flag-flip
> cutover shape intact. The key + wrapper ship via cloud-init ONLY (like the
> git-shell key and `git-data-bootstrap.sh`; the wrapper is a fixed low-churn
> security boundary, NOT the iterate-heavy fence, so cloud-init immutability is
> its correct home); no SSH provisioner, CI never SSHes. **Rejected:** (a) a
> server-side hook/wrapper that inits "on first push contact" — `receive-pack`
> requires the repo to pre-exist and `pre-receive` cannot fire before its repo
> exists, so this necessarily REPLACES git-shell with a parser over the untrusted
> `SSH_ORIGINAL_COMMAND` on the hot write path (the exact surface the fixed
> git-shell forced command eliminates) and couples provisioning to the data-plane
> key; (c) relax the forced command to allow a constrained `init` on the SAME key
> — `git-shell -c` cannot run `init`, so "relax" collapses into (a)'s wrapper,
> and one leaked transport key could then fabricate repos store-wide, not merely
> write existing refs; (b-HTTP) a standalone provisioning HTTP RPC — adds a new
> daemon, open port, inbound firewall rule, and auth layer to a deliberately
> SSH-only, deny-all-public-ingress host, where the SSH-forced-command form
> reuses the existing sshd + private-net + key-auth substrate.

4. **Live-handle state stays host-local; control is routed by a stateless
   coordinator.** The coordinator holds **no live handles** (the lease lives in
   Postgres), so it is **stateless and replicable — N replicas behind the one
   tunnel**. It routes a session to the lease-holding host and **forwards control
   ops** (abort `registry:200-211`, gate-resolve `cc-dispatcher.ts:1296-1388`, grace)
   to the owning host: WS frame → local resolver → on not-found, RPC-forward to the
   lease-holder → same resolver there. It **composes** with the existing intra-host
   prefix broadcast (registry:206-212); it does not replace it. The single
   enabling change in Phase 1 is making `abortSession` return a **found-count** so
   "turn already finished" is distinguishable from "lives on another host."

5. **Affinity derives from the lease (not an edge cookie).** A reconnect routes back
   to the lease-holding host, keeping the disconnect grace-abort cancel **host-local**
   — avoiding the TOCTOU race a cross-host poll would reintroduce. The single
   Cloudflare tunnel keeps ONE ingress; its `service` target becomes the coordinator
   (IaC option (c)), which proxies to the lease-holder over the private net.

6. **Cross-tenant isolation is per-`workspace_id`, enforced at every new boundary.**
   The bwrap `denyRead` guard (`agent-runner-sandbox-config.ts`, constant parent deny since the
   2026-10-07 ADR-075 addendum / #5862)
   does **not** cover remote git-data — the bare-repo fetch runs in the Node process,
   outside the sandbox. Network access to git-data MUST carry a per-`workspace_id`
   credential / mTLS (reuse the `resolve_workspace_installation_id` membership-RPC
   shape — per-workspace token, NULL for non-members), **never a cluster-wide mount
   cred**; encryption-at-rest on the git-data volume. The session-Redis replay frames
   carry **user content** (assistant output / tool results / file content), so they
   require TLS + per-`workspace_id` key namespacing + an app-layer scope-check on read
   - TTL ≤ conversation retention. Coordinator↔host is mTLS and the **owning host
   re-verifies** the requester owns the target conversation/lease before honoring any
   forwarded op (defense-in-depth, never trust-the-coordinator).

> **Amendment (operator decision + CTO ruling, 2026-07-01, Phase 3 GA — routing).**
> §4's "stateless coordinator that **forwards control ops** cross-host" and §5's
> tunnel-`service`→coordinator ingress are **superseded by USER-STICKY routing**
> (operator chose the GA D0 fork). `worktree_id` becomes **per-user** (it was
> hardcoded `"primary"`, `worktree-write-lease.ts:23`); the migration-116 PK
> `(workspace_id, worktree_id)` already supports it, so this is **zero schema
> change**. A session routes to the host holding **that user's** worktree lease; two
> users of one workspace hold **two leases** → **two hosts** (ADR-068 G1 satisfied).
> Because each conversation's control ops are **sticky to its owning host**, there is
> **no cross-host control-op forwarding plane, no two-registry union-forward, no
> mTLS-RPC**: the §4 `abortSession` found-count "lives-elsewhere" discriminator and
> the RPC-forward-on-not-found reduce to a **local** ownership lookup
> (`abortSession()>0 || hasActiveCcQuery(convId)` on the arriving host). The
> "coordinator" (§4/C4 `coordinator`) is redefined as a **co-located stateless
> reverse-proxy in the web-host process** (no separate coordinator box / cloud-init):
> inbound WS on any host → resolve the conversation's owning host from the per-user
> lease → local ⇒ serve, remote ⇒ proxy over the private net. The routing decision is
> taken at the **WS-upgrade handshake, not after** (never upgrade-then-redirect;
> fly-replay shape). The owning host **re-verifies membership** before serving a
> proxied session (§6 defense-in-depth, preserved).
> **D0-ref — distinct per-user refs.** Each worktree pushes ONLY to
> `refs/soleur/worktrees/<worktree_id>/heads/*` (+ `/tags/*`) — sole writer of its
> namespace, so `--force` stays safe and the per-`(workspace,worktree)` fence aligns
> 1:1 with the namespace. The **current** `replicateToGitData` refspec
> (`refs/heads/*:refs/heads/*` `--force`, `worktree-id=primary`,
> `git-data-replication.ts:195-207`) is safe only at `replicas=1`; under a 2nd writer
> it **silently clobbers a peer user's commits** (the fence guards monotonicity
> *within* a gen-stream, not last-writer-wins *across* streams). So the namespaced
> refspec + per-user `worktree_id` are a **hard prerequisite** of the flip, plus a
> **namespace-ownership check** in `git-data-pre-receive.sh` (`worktree-id=W` may write
> only `refs/soleur/worktrees/W/`) and app-side CWE-22 validation of `worktree_id`
> (symmetric to `assertSafeWorkspaceId`). Cross-user visibility = `git fetch` the peer
> namespace; reconciliation = explicit user merge; **GitHub `origin/main` stays
> canonical** (rehydration intact). **Rejected:** (A) **workspace-sticky** — re-scopes
> G1 (a workspace's users can no longer span hosts); (B) **coordinator-forwarding** —
> the §4-drafted cross-host control plane + two-registry union-forward + mTLS-RPC, an
> over-built substrate for a goal user-sticky meets with a local lookup (CTO/DHH/
> simplicity converged). (C) a **shared** git-data ref serialized across users —
> re-introduces the last-writer-wins clobber the fence cannot prevent across streams.
> The `coordinator` C4 description is refined to "co-located stateless sticky router";
> the `tunnel -> coordinator` ingress relation is corrected by the TLS/cred amendment.

> **Amendment (CTO ruling, 2026-07-01, Phase 3 GA — placement hook point / b2).**
> The routing amendment above said the placement decision is "taken at the
> **WS-upgrade handshake, not after**". That literal timing is **superseded**: it is
> **impossible** under the codebase's first-message-auth model — the client connects
> to `/ws` with **no** token and sends `{type:"auth",token}` as the FIRST WS message
> (`ws-client.ts:757-765`), so `userId` does not exist at the raw TCP `upgrade` event
> (`ws-handler.ts` `server.on("upgrade")`); the router needs `(workspaceId, userId)`
> to read the per-user lease. **New hook point (b2):** placement is decided at
> **first-message auth** — the earliest point `userId` exists — **before `auth_ok`**
> and before any session bootstrap, gated on `isGitDataStoreEnabled()` (inert, no
> per-connection DB read, until the 3.D flip). A peer-owned session is then
> **transparently proxied** to the owner over one-way TLS with **NO client-visible
> reconnect** (`session-proxy.ts`): the proxying host relays the authenticated socket
> and forwards frames + close codes both ways; the owner runs `verifyProxiedSession
> Membership` (AP-2, fail-closed) before serving. **The preserved fly-replay invariant
> is "never upgrade-then-REDIRECT"** (no client reconnect / no blip) — NOT "decide
> before the TCP upgrade", which is unnecessary because a transparent socket relay
> preserves end-to-end stream continuity (so no ADR-059 replay buffer is pulled from
> Phase 4a). **Rejected:** (A) move auth into the handshake (token in URL/subprotocol)
> — a net-new credential-exposure surface (CF edge access logs are not app-scrubbed)
> and it perturbs the hottest, deliberately-TOCTOU-safe first-message-auth path for
> zero functional gain over b2; (b1) close-code + owner-hint reconnect — the browser
> only ever dials the CF ingress (not lease-aware; edge sticky-affinity was the
> rejected Option D) and the owner's address is a **private-net** address the browser
> cannot dial → reconnect-loop. A **forced drain/migration** still uses a non-transient
> close code (`ROUTING_MIGRATED`) → the client reconnects via the CF ingress → is
> re-proxied by b2 to the new owner (coexists with b2 placement). **AC2's negative
> test** is reframed: *a peer-owned session is proxied transparently to the owner
> before `auth_ok` — assert NO `ROUTING_MIGRATED`/reconnect close on the initial
> placement path, and the owner runs `verifyProxiedSessionMembership`* (asserted at the
> router/handler entry, never via an LLM prompt). **Scope note:** Sub-PR 3.B lands the
> data-correctness core (per-user `worktree_id` + namespaced refspec + pre-receive
> namespace check), the router decision, the b2 transport (`session-proxy.ts`), the
> proxying-side hook, and the owner-side AP-2 acceptor — all inert until 3.D. The
> owner-side **native-session attach** (binding a proxied socket into the session
> lifecycle) + the private-net listener **boot** land with the 3.D 2nd-host bring-up,
> where the relay is first exercisable and soak-validated (AC7/AC8).

> **Amendment (CTO ruling, 2026-07-01, Phase 3 GA — TLS + credential + D2).**
> §6's "**mTLS** coordinator↔host" and "per-`workspace_id` credential / mTLS ... never
> a cluster-wide cred" are concretized for the 2-host owned line:
> **(a) One-way TLS on the host↔host WS proxy.** A long-lived self-signed **server**
> cert per host (`tls_private_key`/`tls_self_signed_cert`, cloud-init + Doppler); the
> proxying client **pins our self-signed CA** (`rejectUnauthorized:true`, never
> `false` — MITM). **Mutual / client certs are dropped** (over-built for 2 hosts we own
> — DHH/simplicity); a multi-year cert ⇒ **no rotation cron** (startup `notAfter` log +
> Sentry handshake-error + one Better Stack cert-expiry monitor). Encryption-in-transit
> (NFR-026) is satisfied by the one-way channel. **(b) The git-data cross-tenant
> credential is a MEMBERSHIP SHAPE, not a new per-workspace secret.**
> `resolve_workspace_installation_id` is reused for its **NULL-for-non-member** shape;
> 3.C adds a **membership-gated fetch authorization** on the existing single
> cluster-wide transport key (de-inflation — the bwrap `denyRead:["/workspaces"]`
> (`agent-runner-sandbox-config.ts`) cannot cover the in-Node fetch). **(c) D2 push-key
> trust — split by threat case.** The **logic-bug** cross-tenant write is **CLOSED** by
> an app-side fail-closed **write-boundary membership sentinel** on the push path
> (`git-data-replication.ts`, making the optional `userId` mandatory + authorizing when
> `isGitDataStoreEnabled()`, keyed on the exact `workspaceId` that builds the push URL —
> `hr-write-boundary-sentinel-sweep-all-write-sites`); it **gates the flip**. The
> **host-compromise** (transport-key abuse) cross-tenant write is an **accepted GA
> residual**, mirroring §8's shared-git-data-host SPOF acceptance — per-workspace push
> keys are disproportionate for a 2-host GA line (a full web-host breach already
> dominates via the DB service-role + GitHub App key), named as the **post-GA closer**
> with a tracking issue + a promotion tripwire (any key-leak/host-compromise incident,
> or workspace count crossing a blast-radius threshold). Cheap non-gating host-side
> hardening: a receive/upload-pack allowlist wrapper on the transport key. **Rejected:**
> mutual TLS + per-workspace push keys at GA (same proportionality bar that downgraded
> mTLS). **Status:** this ADR flips `adopting`→`accepted` when the GA cutover lands in
> prod (3.D — **only after LUKS-at-rest + one-way-TLS are verified**, NFR-026).

> **Amendment (CTO ruling, 2026-07-01, Phase 3 GA — deploy fan-out).** With the web
> host `for_each`'d to a 2-host cluster, deploys must deterministically **deliver the
> container to BOTH hosts** (drain-both, deliver-both). Today the release workflow
> POSTs an HMAC-signed webhook to `deploy.soleur.ai` → the single Cloudflare tunnel
> (`cloudflared.web`); both hosts run cloudflared on that ONE tunnel, so a POST
> load-balances to ONE connector non-deterministically. **Chosen: Option B — a
> receiving-host private-net fan-out.** One POST lands on host A; A deploys itself AND
> forwards the same HMAC-signed payload to each peer over the private net
> (`10.0.1.x:9000`), so one trigger reaches both. This is the deploy-path expression
> of the co-located-router decision already made (§4 user-sticky amendment) and reuses
> the git-data host's "second host that only exists post-apply, verified by a
> web-host-driven private-net script — never CI, never the merge-apply"
> precedent (`hr-fresh-host-provisioning-reachable-from-terraform-apply`). The webhook
> listener binds `0.0.0.0:9000` (was loopback) so the peer is reachable; this is safe
> because `hcloud_firewall.web` default-denies 9000 on the public interface — making
> that default-deny **load-bearing for webhook exposure**, so a drift-guard assertion
> pins it (a future firewall edit opening 9000 must fail CI). The peer list is
> **declarative** — the other hosts' `private_ip`s rendered from `var.web_hosts` into
> each host's config; empty at one host ⇒ the fan-out is a no-op ⇒ the single-host
> deploy path is byte-identical. **Binding constraints:** (a) the peer receives on a
> distinct `/hooks/deploy-peer` hook that runs `ci-deploy.sh` **without re-fanning**
> (A→B must never trigger B→A); (b) the forward result folds into the webhook's HTTP
> response so the release workflow's existing status check catches "web-1 ok, web-2
> down" (`ci-deploy.sh` is idempotent + flock-serialized → a full retry re-delivers to
> both); (c) AC5's per-host state verification is **private-net + peer-driven** (query
> `10.0.1.11:9000`, no SSH — `hr-no-ssh-fallback-in-runbooks`), and the peer-forward
> failure path reaches Sentry/Better Stack from the RECEIVING host
> (`hr-observability-layer-citation`). **Rejected:** (A) **per-host tunnels** —
> `for_each`-ing `cloudflared.web` risks REPLACING the live tunnel (import artifact,
> `config_src` forces replacement) = deploy-path outage; cannot be dormant (rewrites
> `deploy.soleur.ai` at merge, before web-2 exists); collides with 3.D's ingress
> rewire; its only edge (clean per-host CI status) is recovered in B via the
> synchronous forward result. (C) **per-host SSH deploy** — same tunnel restructure as
> A plus a new host-to-host key surface (the 11 SSH provisioners are all
> `web-1`-scoped). (D) **defer** — ships a maintenance-window apply that creates web-2
> which silently misses deploys (a fix then hits ~50% stale code, invisibly): a
> single-user-incident trap the threshold exists to prevent.

> **Implementation note (2026-10-19, #8743 — constraint (b)'s ASYNC arm realized).**
> Constraint (b) above — "the forward result folds into the webhook's HTTP
> response" — was built only for the SYNCHRONOUS arm: `fan_out_to_peers` folds
> the peer's 202-*acceptance* into the deploy response, and a refused forward
> degrades the reason to `ok_peer_fanout_degraded`. The peer's post-acceptance
> verdict — the `deploy-peer` run's own exit — was folded nowhere: a 202
> followed by an async exit 1 reached no channel. Measured consequence: web-2
> aborted every deploy at the plugin-mount seed for 25 days (2026-09-24→10-19)
> while every release run reported success. The async half is now realized by
> two pieces: `cat-deploy-state.sh` merges a `peers` map into
> `/hooks/deploy-status` (each fan-out peer's whole status JSON, read
> private-net `http://<peer>:9000` with the shared `webhook_deploy_secret` HMAC,
> `curl --max-time 3`, error-slotted `unreachable|http_<code>|not_json` —
> fail-open for the merge, the workflow owns the verdict), and
> `web-platform-release.yml`'s `Verify peer deploy completion` step fails the
> run on any expected peer not reporting `exit_code==0 && tag==v$VERSION`. This
> is the fold-into-response semantics extended to the verdict the synchronous
> response could not carry at accept time — and it satisfies constraint (c) by
> construction (peer-driven, private-net, no SSH). The `deploy-peer` hook still
> does not re-fan (constraint (a)): it writes no `fanout_peers`, so the merge is
> inert on the peer and cannot recurse.

> **Extension ([ADR-114](./ADR-114-one-tunnel-many-connectors-ingress-must-be-origin-relative.md), 2026-07-15, #6416) — the finding above generalizes beyond the deploy path.**
> Nothing above is retracted. This ADR correctly stated the multi-connector fact — *"both
> hosts run cloudflared on that ONE tunnel, so a POST load-balances to ONE connector
> non-deterministically"* — and correctly rejected per-host tunnels (A). ADR-114 **cites**
> that rejection rather than re-deciding it.
>
> The gap is narrower: **Option B solved connector nondeterminism for the `deploy.` route
> only.** The same nondeterminism applies to every other ingress rule on the same tunnel, and
> was never generalized:
>
> - **`registry.` → `tcp://10.0.1.30:5000`** is already origin-relative, so it is correct
>   *provided every connector host is a 10.0.1.0/24 member*. #6416: web-2 had **no** private-net
>   attachment, so ~50% of CI registry-bridge attempts landed on a connector with no route to
>   zot — and, being masked by `continue-on-error`, silently skipped the mirror on every release.
> - **`ssh.` → `ssh://localhost:22`** is connector-relative and therefore host-NONdeterministic.
>   The 12 `web-1`-scoped provisioners below can land on the wrong host.
>
> ADR-114 records this as two normative invariants (I1 connector homogeneity, I2 origin-relative
> ingress) plus the anti-pattern that a per-hostname ingress does **not** pin a connector.
>
> **Count correction (measured 2026-07-15).** "the 11 SSH provisioners" above is **stale** —
> `server.tf` now carries **12** `terraform_data.*` blocks with
> `connection { host = hcloud_server.web["web-1"].ipv4_address }` (a 13th, `deploy_pipeline_fix`,
> has no `connection {}` at all). The original text is left verbatim above as this ADR wrote it;
> **12** is the live number. Each of the 12 now carries an in-band `hostname` tripwire (#6416) so
> a wrong-host landing fails the apply loudly instead of writing web-1's config to web-2.

> **Amendment (CTO ruling, 2026-07-02, Phase 3 GA — cutover + read-source overlay, Sub-PR 3.D).**
> The GA cutover to the shared git-data store is a hardened, coordinated operation, and
> the rehydration contract (§1) is refined for the multi-host read side:
> **(a) LUKS-at-rest cutover.** The cutover target is a FRESH **guest-side LUKS** git-data
> volume (`cryptsetup`, not an `hcloud_volume` attribute; idempotent `isLuks` guard so a
> 2nd cloud-init run is a no-op; key delivered via Doppler-env at boot, NEVER argv —
> #5560; mount `/dev/mapper/git-data`). This is the load-bearing NFR-027 at-rest control
> for user git-data, NOVEL to the infra (no prior `cryptsetup`).
> **(b) Set-identity cutover, not count-match.** A two-pass **freeze-rsync** (bulk with
> writers live, then a delta under a git-data write-freeze — the real writers are per-turn
> `syncPush`/`replicateToGitData`, not just crons) copies old→fresh volume; identity is
> verified by `git for-each-ref` diff **and** `git rev-list --all | sort | sha256sum`
> equal per bare repo (a ref-count match is insufficient). The flip is **coordinated
> across both hosts** (drain+reload together — Doppler propagation to two containers is
> not atomic). The `terraform apply` + cutover run **Inngest-dispatches-GHA** off-host
> (cloud-admin creds never on the app host); the placement-group attach reboots `web-1`,
> so it is a **maintenance-window** apply. **Rollback = flag off + re-drain**, which loses
> post-flip git-data writes — acceptable ONLY because pushed refs are also on GitHub
> `origin` (rehydration); this dependency is stated, not implicit. The old unencrypted
> volume is decommissioned/wiped only after a confirmed-healthy flip (CLO DL-2), and
> Art. 17 erasure hits BOTH volumes during dual-existence.
> **(c) Owner-side relay completion.** 3.B landed the proxying-host half (inert); 3.D boots
> the private-net TLS proxy listener on the OWNER host and attaches a pre-authed proxied
> socket into the native session lifecycle (register→bind→idle→heartbeat→`auth_ok`,
> skipping the auth + placement blocks) — a drain/deploy-migrated session must NOT greet
> fresh (AC8).
> **(d) Read-source overlay — rehydration = clone(GitHub) → overlay(git-data).** §1 said
> GitHub `origin` is the canonical rehydration source; it remains the canonical **clone
> base + durable long-term history and is never orphaned**, but git-data is authoritative
> for the **most-recent per-user worktree tip**. Rationale: git-data ⊇ GitHub origin in
> committed-ref completeness — `syncPush` auto-commits only `knowledge-base/**` and reroutes
> a protected-default push to a `soleur/kb-sync` PR branch, so the agent's real commits
> never land on origin's default branch, while `replicateToGitData` `--force`-pushes ALL
> `refs/heads/*` + `refs/tags/*`. So a fresh GitHub clone can be strictly behind the user's
> latest tip. **Mechanism:** `fetchFromGitData` fetches the worktree namespace into
> remote-tracking `refs/remotes/git-data/*` (NEVER local `refs/heads/*`), then the
> fresh-graft path (`ensure-workspace-repo.ts`, past the `isValidGitWorkTree` early-return
> that guarantees zero local-only commits) does a guarded `reset --hard
> refs/remotes/git-data/<primary>` when that ref exists (else keeps the GitHub clone).
> Fail-soft: a git-data blip mirrors to Sentry and keeps the GitHub clone. **Rejected:**
> (Option 3) refs-only, no working-tree overlay — leaves git-data's newer tip in an unread
> ref, so the user silently resumes on stale state (single-user brand trap); (Option 1)
> detach-HEAD + fetch into `refs/heads/*` + re-checkout — same end state but keeps a
> destructive `:refs/heads/*` refspec one bad guard away from clobbering a live branch,
> plus a detach/re-checkout dance and shallow-vs-branch ambiguity. Follow-ups (LOW,
> post-GA, non-blocking): `--unshallow` for full-history parity; last-checked-out-branch
> restoration (needs the HEAD symref, not currently replicated).
> *Status note (2026-10-31, #11704): (d) is superseded in part — where the store tip does not descend from the clone tip the clone stands; see the addendum of that date.*
> **(e) Host-side hardening (non-gating).** The transport key's bare `git-shell -c` is
> replaced by a receive/upload-pack **allowlist wrapper** + CWE-22 path canonicalization.
> **Status:** UNCHANGED — this ADR stays `adopting` and flips `adopting`→`accepted` only at
> the Phase-3 GA soak (AC11: ≥7 days both hosts owning live per-user leases, zero fence
> false-rejects, zero cross-tenant denials) AND after LUKS-at-rest + one-way-TLS are
> verified in prod (NFR-026/027). It does NOT flip at 3.D merge (the flag ships OFF; the
> cutover is post-merge).

> **Amendment (CTO ruling, 2026-07-02, Phase 3 GA — proxy-listener origin control + token
> scope, Sub-PR 3.D security review).** Activating the owner proxy listener (3.D) surfaced
> that one-way TLS + a token-less `proxy_hello` handshake makes network reachability the
> only control — and Hetzner **cloud firewalls do NOT filter the private net** (intra-`
> hcloud_network` traffic is open by network membership; git-data.tf, resource "hcloud_firewall" "git_data" — no rule blocks). So ANY
> `10.0.1.0/24` host — including the deliberately-lesser-privileged **git-data host** —
> could open port 8443 and `attachProxiedSession` grants it a full act-as-user session:
> account **takeover**, strictly ⊃ the §D2 "cross-tenant WRITE" residual, and reachable
> from a NON-web host, defeating §6's separation-of-authority. This **exceeds** the
> accepted residual and is CLOSED, not documented-away. **(a) Guest-side peer-origin
> allowlist (load-bearing).** `createProxyServer` rejects any connection whose private-net
> source is not in `SOLEUR_PROXY_PEER_ALLOWLIST` (the web-host private IPs, excluding
> git-data) BEFORE the handshake, and is **fail-closed** (TLS material present but no
> allowlist ⇒ the listener refuses to start). Enforced on the guest (the infra firewall
> cannot see the private net), unit-testable, no PKI. **(b) git-data Doppler token scoped**
> to a dedicated read-only `prd_git_data` config holding only `GIT_DATA_LUKS_KEY` — the
> git-data host no longer carries the full-prd token (which exposed `SUPABASE_SERVICE_ROLE`,
> `GIT_REMOVE_SSH_PRIVATE_KEY`, `PROXY_TLS_KEY/CERT`), restoring the "separate blast radii"
> property. **Rejected:** an `hcloud_firewall` rule scoping 8443 — NON-FUNCTIONAL on Hetzner
> (cloud firewall filters only the public interface; the attack traverses the private net).
> **Rejected:** mutual TLS (`requestCert:true`) — reverses the §6 mTLS-drop, adds CA/rotation,
> and is dominated (a git-data compromise holding `PROXY_TLS_KEY` mints a valid client cert
> unless the token is scoped first, after which (a) already suffices). **Residual (now
> narrower):** a *root*-compromised git-data host could IP-spoof a web-host private IP to
> bypass (a); Hetzner's `hcloud_network` enforces source-IP at the vSwitch, so this is
> materially harder and the same host-compromise class already accepted — per-workspace
> keys remain the post-GA closer. Optional follow-up (non-blocking): a host-level nft DROP
> on 8443 for non-web sources (belt-and-suspenders).

7. **Self-host the session-Redis on EU Hetzner; secrets via `random_password`.**
   Hetzner has no managed Redis. A self-hosted dedicated EU Redis adds **no new
   sub-processor / DPA** (the deciding GDPR reason over Upstash/Aiven). It is a
   **distinct** resource from the loopback Inngest Redis (different node, port-binding,
   password var — never co-located or conflated). The password is generated in-band
   via a `random_password` TF resource → `doppler_secret`, delivered to the daemon at
   runtime via **env, never argv** (#5560 Inngest argv-leak precedent) — dissolving the
   operator-mint / PR-split. `terraform.tfstate` (R2, no client KMS) holds the
   password + TLS key in plaintext → treat tfstate as secret-bearing; R2 credential
   scope is the control.

8. **GA gates at Phase 3 (operator decision, OQ3 — 2026-06-30).** **Phase 3** —
   concurrent multi-host (two users on one workspace served by two hosts, each on
   their own worktree), planned moves/deploys seamless, **committed/pushed work
   durable** via GitHub-rehydration — is the GA line (panel + deepen consensus).
   **Phase 4a** (Nomad + lease-expiry reclaim + EU session-Redis — seamless
   *unplanned-crash* recovery of committed state) and **Phase 4b** (continuous
   worktree checkpoint — near-zero loss of *uncommitted* work) are **post-GA
   hardening**, built against real load / a real crash-loss incident — not on the
   GA-blocking path. The residual shared-git-data-host SPOF at the Phase-3 GA line is
   accepted with honest reconnect; #5723 (Garage) closes it post-GA (OQ1).

   > **Ledger at birth (2026-10-12).** The session-Redis PR must add an `encryption-posture-ledger.json` row for the new store in the same change. A ledger row for it existed before the store did and was removed as describing nothing; see `encryption-posture-audit-2026-07-23.md` §`redis.session_store — designed, not provisioned`. For an IaC volume `lint-encryption-posture.py` already refuses an unledgered `hcloud_volume`; for the Redis client it refuses a Redis dependency with no `redis.*` ledger row.

**Staged delivery (each phase is its own `/soleur:plan` + spec + PR):** Phase 0
(this ADR + C4) → Phase 1 (host-local correctness, no new infra, still `replicas=1`)
→ Phase 2 (split git-data/worktrees + lease + fencing) → **Phase 3 (2nd host +
coordinator routing — GA)** → Phase 4a (Nomad + reclaim cron + Redis buffer) →
Phase 4b (continuous checkpoint).

> **Amendment (CTO ruling, 2026-07-02, #5877/#5887 — moved-block migration sequencing).** A
> `moved {}` block that re-addresses a resource in `OPERATOR_APPLIED_EXCLUSIONS`
> **wedges every target-scoped CI apply** (`apply-web-platform-infra.yml`,
> `apply-deploy-pipeline-fix.yml`) until an operator full apply consumes the pending
> move — Terraform requires every pending `moved` source/target base address to be
> inside the `-target=` set on a targeted plan, or it aborts with `Error: Moved
> resource instances excluded by targeting`. The Phase-3 GA singleton→`for_each`
> migration (#5877) added four `moved` blocks to `placement-group.tf`
> (`hcloud_server.web`, `hcloud_volume.workspaces`, `hcloud_volume_attachment.workspaces`,
> `hcloud_server_network.web`) but shipped WITHOUT the cutover apply, so the targeted
> CI plan went red on every run from 2026-07-01 18:03 (#5887). **Rule:** a
> singleton→`for_each` migration on an operator-excluded host must ship **with** its
> operator maintenance-window cutover, **never** as a routine per-PR `-target=`
> allow-list edit — adding `hcloud_server.web` to the unattended per-PR target set
> forces a power-off reboot of the running prod host (it carries `placement_group_id`
>
> - `for_each`; see `server.tf`) and the Cloudflare-scoped, `delete`-only destroy-guard
> is blind to that in-place reboot. After that maintenance-window apply consumes the moves, no
> pending moves remain and the targeted CI plan self-heals with zero workflow change.
> A recurrence guard lives in `plugins/soleur/test/terraform-target-parity.test.ts`
> (`moved`/`-target` parity block, `MOVED_OPERATOR_CONSUMED`): a future migration that
> re-addresses an operator-excluded resource fails at plan-review time instead of
> silently wedging CI. (Residual, **closed by #5911**: the destroy-guard is no longer
> blind to reboot-forcing in-place `update` on `hcloud_server.*`. A third counter —
> `reboot_updates` — was added to `tests/scripts/lib/destroy-guard-filter-web-platform.jq`
> and the `apply-web-platform-infra.yml` destroy-guard step; it selects
> `actions==["update"]` on `hcloud_server.*` whose `placement_group_id` or `server_type`
> changed and folds into the same `destroy_count`/`[ack-destroy]` gate. Scope: the
> **unattended per-PR apply path only** (`hcloud_server.web` is reachable there as a
> dependency of the targeted `hcloud_firewall_attachment.web`); the operator's
> human-attended maintenance-window full apply does not run this jq gate. **Resolution
> boundary:** a `reboot_updates` trip is resolved by the **operator maintenance-window
> apply** (which consumes the pending change), NOT by `[ack-destroy]` — because
> `hcloud_server.web` is transitively in the saved plan, an ack-through would *execute*
> the reboot on the unattended `terraform apply tfplan`, re-introducing the exact hazard
> the guard prevents. `[ack-destroy]` still functions (per the issue's
> "`[ack-destroy]`-style" requirement) but is an emergency override, not the normal
> reboot resolution. `location`/`datacenter` changes force a full REPLACE and remain
> caught by the pre-existing `resource_deletes` counter; the reboot clause deliberately
> does not compare them (a REPLACE never matches `actions==["update"]`).)

> **Amendment (2026-07-03, #5887 — blue-green ingress prerequisites & reboot deferral).**
> Refines the moved-block amendment above: by 2026-07-03 the four `moved` blocks were
> already consumed in state and web-2 existed (bare), so the CI red was NOT the moved
> error but the `reboot_updates` guard halting on web-1's pending `placement_group_id`
> attach. **(a) Reboot deferral (zero-downtime CI unwedge).** Adding `placement_group_id`
> to `hcloud_server.web`'s `lifecycle.ignore_changes` (`server.tf`) removes web-1's
> pending `0 → web_spread` attach from **every** plan (verified: a full plan drops from
> `31 add, 2 change` to `31 add, 1 change, 0 destroy` — the only residual change is the
> in-place `hcloud_firewall_attachment.web` server-id update). The `reboot_updates`
> counter then reads 0, so both targeted apply pipelines self-heal green with **zero
> reboot**, via a normal PR merge — no maintenance window. web-2 was born INTO the group
> at create time, so this defers ONLY web-1. **GA-window removal trigger:** the GA
> maintenance-window PR removes this `ignore_changes` entry as its FIRST diff and takes
> the reboot on a **drained** host (blue-green), never on the sole live origin. A static
> guard in `plugins/soleur/test/terraform-target-parity.test.ts` fails if the entry is
> dropped silently. **(b) Deferred GA ingress design.** The multi-host ingress is a
> **Cloudflare Load Balancer** (v4 provider syntax — the repo pins `cloudflare ~> 4.0`,
> NOT v5; drain via origin `weight = 0`, not the v5-only `endpoint_drain_duration`),
> health-checked. Its monitor MUST be **reachability-only** (`expected_codes = "2xx"`
> against `/health`) and MUST NOT parse the `supabase` body field: `/health` always
> returns 200 (`server/index.ts`) and both hosts share one Supabase, so a body-coupled
> monitor would eject the sole live origin on a DB blip → full ingress outage. The A→LB
> record migration is a live-record operation (no `moved` block / stable import id on
> `cloudflare_record.app`) and its gaplessness is an **unverified** Cloudflare-behavior
> claim — verify against CF docs + a staging convert before the GA window. The LB is a
> paid add-on (~$5/mo) — record the recurring expense. web-2 sits in the pool at
> **weight 0** (drained) until GA. **(c) Hard invariant.** NO live LB weight to web-2
> before BOTH the owner-side relay is active (`PEER_ALLOWLIST`/`HOST_ROSTER` set AND
> `session-proxy.ts createProxyServer` binds; the bind address is the literal
> `-e SOLEUR_PROXY_BIND=0.0.0.0` in `ci-deploy.sh`, NOT a Doppler value, and
> `createProxyServer` refuses to bind without it) AND the git-data store
> is cut over (`isGitDataStoreEnabled()` true, 3.C write-boundary sentinel merged, 3.D
> LUKS cutover soak-verified). Rationale: with the router gated off (default) each host
> serves purely locally on its own `/workspaces` volume, so any live request round-robined
> to web-2 hits an empty workspace — a single-user (workspace-gone) incident. A truly
> zero-downtime web-1 reboot therefore requires (b)+(c), i.e. it IS the GA line (§8), not
> a prerequisite. Plan: `knowledge-base/project/plans/archive/20261013-041741-2026-07-03-feat-multi-host-blue-green-ingress-prereqs-plan.md`.

> **Amendment (2026-07-03, #5966 — deep-readiness endpoint / Sharp Edge C1).** The blue-green
> amendment above (b) fixes the LB monitor as reachability-only on `/health` — correct, but it
> means the monitor alone **cannot distinguish a ready host from a bare one**: `/health` is
> liveness-only (`server/health.ts buildHealthResponse()` hardcodes `status:"ok"` and probes the
> SHARED Supabase), so a bare web-2 (running, empty/unmounted `/workspaces`, not in rotation)
> returns `200 / status:ok / supabase:connected` — a routing lie. **Decision:** deep-readiness
> lives on a SEPARATE internal endpoint `GET /internal/readyz` (`server/readiness.ts`,
> `handleReadyzRequest`), gated to the **loopback transport peer** (`req.socket.remoteAddress` —
> unspoofable off-host; the Host header is client-supplied secondary), returning **non-2xx unless
> the responding host can actually serve locally**: `/workspaces` is **writable** AND
> **populated**. `/health` stays liveness-only — the physical endpoint split enforces the "no
> mount coupling on `/health`" invariant (b) requires.
>
> - **Why writable, not a mountpoint check.** `buildReadinessResponse()` runs INSIDE the webapp
>   container where `/workspaces` is a docker `-v /mnt/data/workspaces:/workspaces` bind mount over
>   an overlay root, so the classic `st_dev(/workspaces) !== st_dev(/)` mountpoint check is **always
>   true and inert** — it cannot detect a failed Hetzner volume attach (docker auto-creates the
>   source dir on the host root fs). A **write+unlink dotfile probe** is the only signal that proves
>   "this host can serve": it fails on absent (ENOENT), read-only (EROFS — the silent-write-loss
>   mode), permission (EACCES), and I/O (EIO). `populated` = ≥1 host-local workspace dir
>   (`.orphaned-`/`.cron`/`lost+found` excluded) — rejects a fresh/empty volume.
> - **v1 identity = writable + populated; the Hetzner block-volume RWO single-attach guarantee is
>   the identity backstop** (a host physically cannot mount another host's live volume, so
>   "populated" is a sound proxy for "this host's own state"). The residual wrong-volume-attached
>   gap is closed by the ADR-082 `host_id` sentinel as a fast-follow — not a v1 dependency.
> - **Fail-closed is complete.** `buildReadinessResponse()` never throws (any internal error →
>   `ready:false`) AND the route wraps it in try/catch → 503. An unguarded throw here would reach
>   `installCrashHandlers()` → `process.exit(1)` = a *restart* of live web-1, strictly worse than a
>   503.
> - **Boot-time observability.** A latched `verifyWorkspacesMountOnce()` mirrors a not-ready boot to
>   Sentry once via `reportSilentFallback` (`op=boot-readiness`). `verifyPluginMountOnce` checks the
>   PLUGIN mount, NOT `/workspaces`, and passes on a bare volume — so `/workspaces` had no boot
>   coverage before this. This is the async/push layer the pull-only readyz endpoint lacks.
> - **Flap-safety (hard contract, not deferred to the GA PR).** Any consumer draining a **live**
>   origin on a readyz not-ready read MUST require **N≥2 consecutive** not-ready reads — the
>   fail-closed single-shot bias applies ONLY to the *candidate*/pre-pool decision, never to
>   draining the sole live origin on one transient probe error. readyz is NOT the continuous LB
>   liveness monitor (that stays reachability-only on `/health`); the GA LB config (b) inherits this
>   N≥2-consecutive precondition as a stated invariant.
> - **On-host consumer only.** readyz is gated to the loopback transport peer AND a loopback Host
>   header, so it is NOT directly reachable by an off-host LB health probe (that gets 403). The GA
>   pre-pool / drain consumer therefore MUST execute **on-host** (drain-undrain tooling, deploy
>   sidecar) hitting `127.0.0.1:3000/internal/readyz` with a loopback Host, or via the private-net
>   proxy — never as a direct off-host CF-LB monitor. The continuous LB monitor stays
>   reachability-only on `/health` (b); readyz is the on-host pre-pool check, a distinct consumer.
>   - **Amendment 2026-07-23 (#6812 fix).** "On-host" is necessary but NOT sufficient: the prod
>     container runs on the default docker bridge with `-p 0.0.0.0:3000:3000` (not `--network host`),
>     so a bare host-side `curl 127.0.0.1:3000/internal/readyz` reaches the app with the docker
>     BRIDGE GATEWAY (e.g. 172.17.0.1) as its socket peer — not loopback — and still gets 403. An
>     on-host consumer MUST run the probe *inside* the container (`docker exec soleur-web-platform
>     curl 127.0.0.1:3000/internal/readyz`), the transport now centralized in
>     `apps/web-platform/infra/workspaces-luks-emit.sh:wl_probe_readyz`, so the peer is a genuine
>     loopback. (Contrast `/internal/metrics`, Host-only-gated, which IS reachable by a bare host
>     curl.) Do NOT "fix" this by widening `isLoopbackPeer` to the gateway — under docker's default
>     userland-proxy the gateway is indistinguishable from off-host traffic through the published
>     port, which would collapse the boundary to the attacker-set Host header.
> - **Necessary-but-not-sufficient.** `/internal/readyz` is an ADDITIONAL pre-pool gate layered on
>   top of the unchanged hard invariant (c) (relay active AND git-data cut over). Shipping it does
>   NOT relax (c) or by itself unlock pooling. Plan:
>   `knowledge-base/project/plans/archive/20261013-041741-2026-07-03-feat-deep-readiness-endpoint-workspaces-mount-plan.md`.

> **Amendment (2026-07-05, #6055 — web-2 must boot post-#6055 cloud-init before pooling).** A new
> pre-pool gate, layered on the §(c) hard invariant above (necessary, not sufficient — does NOT
> relax (c)): web-2 MUST be (re)created from a cloud-init dated on or after #6055 before its pool is
> added to `default_pool_ids`. #6055 adds the `GIT_LOCK_CHARDEVICE_SWEEP` NOPASSWD grant that lets
> `ci-deploy.sh`'s pre-canary char-device `.git/config.lock` sweep (#5934 / ADR-081) run as root;
> WITHOUT it the sweep is sudo-DENIED (and `ci-deploy.sh`'s `|| true` hides the denial), so the
> residual char-device node is never cleared and the #5912 worktree-creation wedge can strand every
> agent session on that host. **Delivery asymmetry (the load-bearing reason this is a gate):** the 11
> SSH provisioners are web-1-scoped by design (`server.tf` §"web-2 is fresh — provisioned entirely
> by cloud-init at boot"), so a RUNNING web-2 gets **no live grant push** from `apply-deploy-pipeline-fix.yml`
> — cloud-init at (re)create is the sole delivery path. A web-2 whose cloud-init predates #6055 boots
> grant-less and MUST be **recreated** (the #6030 CI-driven `-replace` recreate), not merely
> LB-undrained, before pooling. Enforcement today = this checklist item + #6030; making it
> programmatic (a `/internal/readyz` pre-pool assertion that `grep -q GIT_LOCK_CHARDEVICE_SWEEP
> /etc/sudoers.d/deploy-inngest-bootstrap` succeeds on-host) is a deep-readiness follow-up.

> **Correction to §(b) (2026-07-03, gaplessness verification — PR #5968).** The §(b) remedy
> ("verify against CF docs + a staging convert before the GA window") was executed via a
> verification runbook + two agent pressure-tests (infra-security against the live CF DNS/zone
> API + docs; platform-strategist against the LB steering/monitor design), then a 4-agent PR
> review. It **corrects two claims (b.1, b.3) and adds one hard requirement (b.2)** — the
> corrected form governs the GA cutover PR:
> **(b.1) Overlay-ADD, NOT destroy+recreate — the gapless mechanism.** §(b)'s "the A→LB record
> migration is a live-record operation (no `moved` block / stable import id on
> `cloudflare_record.app`)" describes the **gapped** path and is superseded. Verified (CF docs):
> a Load Balancer and a proxied A record **can coexist on the same hostname** — the LB record
> takes precedence while active, and the plain record is served when the LB is disabled. So the
> GA PR **RETAINS `cloudflare_record.app`** and **adds** a `cloudflare_load_balancer` on
> `app.soleur.ai` as an overlay; it MUST NOT model the two as a Terraform replace (a destroy of
> the record first opens an authoritative-NXDOMAIN window). Because both are **proxied**, the
> edge swap propagates in seconds with **no client-side DNS TTL wait**. Gaplessness verdict:
> **GAPLESS-ONLY-IF** {LB subscription present (zone is Free plan — add-on; spend operator-
> approved 2026-07-03 + recorded in `expenses.md`, provisions with the apply); overlay-not-
> replace; `fallback_pool_id` = web-1 pool; Hetzner firewall — **VERIFIED** already allows the
> CF monitor ranges, no change needed (`firewall.tf` allowlists the published CF ranges on
> 80/443)}. The retained A record also becomes the disabled-LB fallback — the instant-abort
> lever. `dns.tf`'s stale `for_each` round-robin comment is rewritten in the same PR.
> **(b.2) `fallback_pool_id` = web-1 pool is a HARD requirement (new).** With one healthy origin
> and no second pool, a transient probe miss on web-1 marks the sole pool down and — with no
> fallback — returns **530/HTTP 1016 to every user** (a CF fallback pool's health is not
> evaluated, so it keeps serving; it also covers the pre-first-probe cold-LB unknown-health
> window). Without it the LB is a net **availability regression** vs. today's bare A record.
> **(b.3) Drain web-2 STRUCTURALLY (omit its pool from `default_pool_ids`), not `weight = 0`.**
> §(b)'s "`weight = 0` (drained)" is refined: `weight = 0` is a **soft** steering signal — a
> session-affinity cookie overrides it, and it lives in `random_steering`/`origin_steering`
> blocks a refactor can silently drop — so it is not a durable enforcement of the §(c) hard
> invariant. Express the drain as pool-absent-from-`default_pool_ids` (schema fact); reserve
> `weight` for post-GA traffic-proportioning. (The v4-vs-v5 point stands: v4 has no
> `endpoint_drain_duration`.) Also: LB affinity is defense-in-depth only — the §(c) owner-side
> relay is the workspace-correctness mechanism; affinity failover to a bare host is actively
> harmful. Deep-readiness (#5966) gates web-2 *into* the pool via drain/undrain tooling, not the
> live monitor (which stays reachability-only on `/health` to avoid DB-coupling).
> **v4 provider keys:** the load-balancer keys are `default_pool_ids` / `fallback_pool_id` (v5
> renamed them to `default_pools` / `fallback_pool` — the GA PR uses the v4 names since the repo
> pins `cloudflare ~> 4.0`). Verification runbook:
> `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`.

> **Amendment (CTO ruling, 2026-07-04, Phase 3 GA — autonomous warm-standby apply + programmatic
> §(c) gate).** The blue-green prerequisites amendment (2026-07-03, #5887) and the
> `moved-block-wedge-cutover-5887.md` runbook carried **human-in-the-loop** ops — an
> operator-local maintenance-window apply, a private-net remote-shell readiness check, and a
> "book a window / decide before the window" human decision. Soleur users are non-technical and
> act only through the web app / CI, so each is an automation bug to close, not a valid step
> (`hr-exhaust-all-automated-options-before`,
> `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-no-ssh-fallback-in-runbooks`).
> This amendment closes that class for the warm-standby line:
>
> **(1) Warm-standby provisioning is a `workflow_dispatch`, never local.** The 6 additive
> resources (private network + subnet + `hcloud_server_network.web[*]` + web-2 `/workspaces`
> volume + attachment) provision through `apply-web-platform-infra.yml -f apply_target=warm-standby`
> inside the **existing R2-backend concurrency serializer** (`terraform-apply-web-platform-host`,
> `cancel-in-progress:false` — the sole writer-serializer for the lock-less R2 backend; NOT a
> second workflow, which would reintroduce an unserialized second-writer hazard). It is never a
> laptop-local run and never remote-shells a host. The plan-scoped `reboot_updates=0` destroy-guard
> runs before the apply so no placement reboot can enter the additive path.
>
> **(2) §(c) WAS a fail-closed, SHAPE-ONLY programmatic check — the checker is now DELETED.**
>
> **CORRECTION 2026-07-20 (#6575).** `apps/web-platform/infra/lb-weight-gate.sh` was deleted with
> the web-2 dispatch sweep. It was never wired to a required CI context, and after web-2 retired
> (2026-07-17, #6538) its first assertion — `SOLEUR_HOST_ROSTER` must contain web-2 — could only
> ever FAIL: a *correct* post-retire roster omitting web-2 trips `A_web2_not_in_roster` forever.
> A gate that a correct configuration cannot pass is not a guard. It was removed under the
> retention rule (retain a verifier iff it is named in a procedure an operator can execute today);
> its design record is preserved in ADR-128. **There is no programmatic §(c) checker today** — the
> paragraph below describes what it DID, retained because the contract it encoded (especially the
> `GIT_DATA_LUKS_CUTOVER_AT` soak-marker semantics) still binds any future implementation.
>
> *Amendment 2026-11-07 (#12167):* the rebuilt gate no longer shape-checks `SOLEUR_PROXY_BIND` (the
> bind is a literal in `ci-deploy.sh`, not a Doppler value). Bind/reachability evidence is the serve
> arm's relay-evidence step (#12168), not the gate.
>
> As deleted, it verified the config-shape of BOTH §(c) conditions
> over injected env (owner-side relay: `SOLEUR_PROXY_PEER_ALLOWLIST` +
> `SOLEUR_HOST_ROSTER` with web-2 in-roster and allowlist ⊆ roster, parser-parity with
> `parseProxyPeerAllowlist`/`loadHostRoster`; git-data cut-over: `GIT_DATA_STORE_ENABLED=="true"`
>
> - a LUKS-cutover soak marker). On success it prints **`requires_runtime_bind_probe=true`** and a
> SHAPE-ONLY banner, so no consumer — CI or the orchestrator — can mistake exit 0 for weight-flip
> authorization. It **defines the `GIT_DATA_LUKS_CUTOVER_AT` soak-marker contract**: a Doppler
> `prd` ISO-8601 key written by the deferred cutover, satisfied only when
> `now - GIT_DATA_LUKS_CUTOVER_AT >= GIT_DATA_LUKS_SOAK_DAYS` (default 3, §3.D); an
> absent / malformed / future-dated marker is **not satisfied** (the correct fail-closed default
> today, before GA has happened).
>
> *Amendment 2026-11-18 (#12849):* "`GIT_DATA_LUKS_SOAK_DAYS` (default 3, §3.D)" is now a floor of 3 (`SOAK_FLOOR_DAYS` in `lb-weight-gate.sh`), not a default; a configured value may only lengthen it. See the ADR-263 addendum of 2026-11-18.
>
> **(3) Warm-standby verification: apply output = attach proof; deploy-status `reason` =
> web-2-accepted; readyz is the DEFERRED on-host gate.** The volume attach is proven by the
> terraform **apply output = attach proof** (`hcloud_volume_attachment.workspaces["web-2"]` +
> `hcloud_server_network.web["web-2"]` shown created, in-job) — NOT by an off-host readiness
> probe. web-2 liveness/acceptance is proven off-host by web-1's `/hooks/deploy-status` `reason`
> (`ok` vs `ok_peer_fanout_degraded`), the only web-2 signal reachable through the single tunnel
> (the off-host runner cannot read web-2 directly; web-2 has zero LB weight + no public ingress).
> The **`/internal/readyz` serve-readiness gate is the DEFERRED orchestrator's on-host pre-pool
> check** — in-container `docker exec` at `127.0.0.1:3000` with a loopback Host, requiring
> `workspaces_writable && populated`, N≥2 consecutive reads — explicitly **NOT** `readyz==200`
> off-host (loopback-peer gated → 403 off-host; empty `/workspaces` → 503 by design) and **NOT**
> `workspaces_writable` as the attach proof (it passes on the host-root fallback dir, so it does
> not prove the Hetzner volume attached). The readyz probe is therefore **dropped from the
> warm-standby PR** and lands with the deferred orchestrator.
>
> **De-manualization + enforcement.** The multi-host blue-green plan (Phase 2 + Apply path +
> Post-merge bullet) and the runbook Scope B are rewritten to the dispatch path; a CI lint
> (`scripts/lint-infra-no-human-steps.py`, actor+imperative co-occurrence model, wired into
> `ci.yml` + `lefthook.yml`, scan dirs including this ADR dir) fails any future plan / spec /
> runbook that re-introduces a human terraform / SSH / reboot / verify-on-private-net step.
>
> <!-- lint-infra-ignore start (deferred-orchestrator apply+reboot prose below; the actor is the orchestrator, not a human) -->
> **Deferred orchestrator (unchanged, not this line).** The live cutover remains the
> Inngest-dispatched GHA maintenance-window workflow that — only after the §(c) gate AND its
> separate on-host runtime-bind probe are both green — shifts web-2 LB weight 0→1 → drains web-1 →
> removes `ignore_changes=[placement_group_id]` → power-cycle reboots the drained, non-serving
> web-1 → restores, with auto-rollback. It is gated on the warm-standby + gate landing and
> soak-verifying, and it is the only step that takes the placement reboot.
> <!-- lint-infra-ignore end -->
>
> **Rejected:** (A) a second apply workflow for warm-standby — reintroduces the unserialized
> second-writer hazard against the lock-less R2 backend; (B) `readyz==200` off-host or
> `workspaces_writable` as attach proof — the readiness endpoint is loopback-gated (403 off-host)
> and `workspaces_writable` passes on the host-root fallback dir, so neither proves the attach.
> **Status:** UNCHANGED — this ADR stays `adopting`; the warm-standby + gate are inert-additive
> (no LB weight, no reboot, no ingress change on merge), and the flip to `accepted` still gates on
> the Phase-3 GA soak (AC11). Plan:
> `knowledge-base/project/plans/archive/20261013-041741-2026-07-04-feat-autonomous-multihost-ga-warm-standby-and-gate-plan.md`.

> **Amendment (2026-07-05, #5887 — autonomous no-SSH web-2 host bootstrap via scoped
> `-replace`).** The first live warm-standby dispatch (2026-07-05) attached web-2's private-net
> interface + `/workspaces` volume cleanly, and the fail-closed verify correctly RED'd
> (`reason=ok_peer_fanout_degraded`; web-2 stays drained / zero-weight / no user impact) — but
> web-2's `:9000` webhook listener never bound: its ORIGINAL first-boot cloud-init aborted before
> the webhook-enable step (most consistently at `stage=verify`, the baked-host-scripts hash-verify
> that turns the ADR-080 stale-image trap into a loud abort). This amendment adds the **prerequisite**
> that binds web-2 `:9000` before the warm-standby fan-out can verify `reason==ok`:
>
> **(1) web-2-recreate is an autonomous, no-SSH menu-ack dispatch.** `hcloud_server.web` carries
> `lifecycle.ignore_changes = [user_data, ssh_keys, image, placement_group_id]`, so no plain apply
> re-pushes cloud-init to the existing web-2 — only an instance RECREATE re-runs first-boot. The new
> `web_2_recreate` job (`apply-web-platform-infra.yml -f apply_target=web-2-recreate`) runs a scoped
> `-replace` of `hcloud_server.web["web-2"]` + its two id-referencing dependents
> (`hcloud_server_network.web["web-2"]`, `hcloud_volume_attachment.workspaces["web-2"]`) inside the
> EXISTING R2 concurrency serializer (`terraform-apply-web-platform-host` — a job of THIS workflow,
> not a second workflow). web-2 is weight-0 / drained / in no serving pool → zero ingress impact;
> web-1 (the sole live origin) is untargeted. The 20 GB `hcloud_volume.workspaces["web-2"]` is a
> SEPARATE resource — recreating the server does not recreate the volume (0-destroy, guard-asserted).
>
> **(2) The destroy-guard permits ONLY the exact scoped recreate — no `[ack-destroy]` bypass.** A
> POSITIVE-scope counter `web2_out_of_scope_changes` (any create/update/delete whose address ∉ the
> 3-address web-2 allow-set, exact-equality membership) plus `web2_server_replaced` gate the plan:
> PASS iff `web2_out_of_scope_changes==0 && nested_deletes==0 && reboot_updates==0 &&
> web2_server_replaced==1`. This is strictly stronger than a delete-only counter — it also catches a
> web-1 in-place update rebooting via a non-`placement_group_id`/`server_type` attribute (the
> `reboot_updates` counter is known-uncovered for those) and any stray change. There is no ack
> override: an ack could also permit a web-1 delete, so the precision guard is safer.
>
> **(3) Digest-pin determinism — the durable `:latest` fix.** The recreate/boot pins an immutable
> `@sha256` INDEX digest whose baked host-scripts hash provably matches the applied
> `local.host_scripts_content_hash`, never the mutable `:latest`. The `web_2_recreate` job resolves
> web-1's known-good running tag off-host, resolves it to a digest EXACTLY ONCE (frozen `$PINNED`,
> TOCTOU-safe), and runs a **coherence preflight** off-host BEFORE the recreate: it extracts the
> pinned image's `/opt/soleur/host-scripts` and recomputes the boot-identical hash, asserting
> `== local.host_scripts_content_hash`. A mismatch aborts loud BEFORE anything is destroyed
> (remediation: redeploy web-1 to current `main`, then re-dispatch). This is the off-host equivalent
> of the boot check — the durable determinism decision for recreate/boot.
>
> **(4) Verification + idempotence.** web-2 binding `:9000` (fresh cloud-init completed past the
> webhook-enable step) is proven off-host by web-1's `/hooks/deploy-status` `reason` flipping
> `ok_peer_fanout_degraded → ok` under the single-peer invariant (no SSH, no private-IP curl) — the
> same reachable signal the warm-standby verify uses (shared, not re-derived). Re-dispatch is
> idempotent: a create-success + cloud-init abort still lands the server (verify RED, re-dispatch
> re-runs the boot); a TF-layer create failure is recoverable by re-dispatch.
>
> **C4 impact:** no new element. The existing `hetzner -> ghcr` edge (`model.c4`) is refined to note
> the recreate/boot pins an `@sha256` digest (not `:latest`) — see the `## C4 impact` refinement
> below. **Status:** UNCHANGED — this stays additive/inert on merge (the recreate is a post-merge
> menu-ack dispatch, never runs pre-merge). Plan:
> `knowledge-base/project/plans/archive/20261013-041741-2026-07-05-feat-web-2-recreate-bootstrap-plan.md`.

> **Amendment (2026-07-05, #6051/#6040 — off-host verify auto-retries the fresh-boot degraded
> window; warm_standby de-duplicated onto the shared script).** The first live `web-2-recreate`
> dispatch (run 28747333763) confirmed the previous amendment's recreate path end-to-end (coherence
> preflight ✓, destroy-guard ✓, `-replace` + attach-proof + volume-preserved ✓, web-1 untouched, prod
> 200 throughout) — but the off-host verify RED'd on a **timing** bug, not a safety one: it fired ONE
> fan-out `SETTLE_SECONDS` (30s) after apply and aborted on the first `ok_peer_fanout_degraded`, while
> a full fresh `-replace` boot of web-2 (apt + docker + multi-image pull + webhook-enable) takes ~10
> min to bind `:9000`. This amendment refines the verify's degraded-handling and ends the
> two-divergent-copies hazard flagged in #6040:
>
> **(1) Bounded in-verify degraded-retry (operationalizes the "idempotent re-dispatch" contract).**
> `deploy-status-fanout-verify.sh` no longer aborts on the FIRST `*_peer_fanout_degraded`. On the
> first degraded completion it passively waits until `elapsed-since-verify-start ≥ FRESH_BOOT_WINDOW_S`
> (default 600s), then re-POSTs the fan-out **exactly once** (`DEGRADED_RETRY_MAX`, default 1) and
> re-verifies. This performs the ADR's already-stated "`ci-deploy.sh` is idempotent + flock-serialized
> → a full retry re-delivers" recovery INSIDE the verify for the `-replace` fresh-boot case, instead of
> requiring a manual operator re-dispatch. `fan_out_to_peers` (`ci-deploy.sh`) is single-attempt
> fire-and-forget with NO host-side peer retry, so the client-side re-POST is the ONLY off-host
> mechanism to re-deliver to web-2 after it boots (web-2 `:9000` is private-net-deny). This is an
> **amend, not a reversal** — no prior decision changes; the fail-loud, no-green-on-timeout contract is
> preserved (terminal `exit 1` on budget exhaustion / genuine failure / non-202 (re)trigger /
> unexpected reason).
>
> **(2) web-1 re-swap amplification is bounded (single-user-incident mitigation).** Each fan-out
> re-POST re-swaps web-1 (the sole live origin) BEFORE fanning to web-2 (`ci-deploy.sh` fans out AFTER
> web-1's own canary-gated swap) — and the web-platform re-POST is a FULL canary + cron-drain + docker
> swap, NOT a same-tag no-op (that ~50ms shortcut is inngest-only). So the retry is capped at ONE
> re-POST (≤2 web-1 swaps total) and gated on the boot window so it never stacks onto an in-flight
> swap; `lock_contention` (a lost `flock -n`, `exit_code=1`) is treated as retryable, not a deploy
> failure. The re-POST re-reads + adopts the freshest tag (downgrade guard) and rebinds the tag the
> verify matches against, so a release landing during the ≥600s wait does not RED a healthy web-2.
> Residual: `reason==ok` proves web-2 ACCEPTED + bound `:9000`, NOT its post-accept canary health
> (private-net-only, invisible off-host by the ADR-068 topology) — a pre-existing limit, tracked as a
> GA-cutover prerequisite (a private-net web-2 health probe), NOT widened by the retry.
>
> **(3) warm_standby de-duplicated onto the shared script (#6040).** The `warm_standby` job's ~94-line
> inline baseline/trigger/verify copy is replaced by a single call to the SAME
> `deploy-status-fanout-verify.sh` (parameterized by `OP_CONTEXT` for the per-context recovery
> wording; the script emits `deployed_tag` to `$GITHUB_OUTPUT` for the surviving summary step). Both
> the recreate and warm-standby paths now run one verify with the retry robustness, ending the
> silent-drift hazard of two load-bearing copies. A booted warm-standby web-2 returns `reason==ok` on
> the first fan-out, so the retry branch never fires there — behavior unchanged.
>
> **C4 impact:** none — internal CI verify control-flow only; no new actor/system/container/edge
> (verified against `model.c4`/`views.c4`/`spec.c4`). **Status:** UNCHANGED — additive/inert on merge
> (both dispatches are operator-gated, never run pre-merge). `Ref #6051`, `Ref #6040`. Plan:
> `knowledge-base/project/plans/archive/20261013-041741-2026-07-05-fix-web2-recreate-fanout-verify-retry-and-warm-standby-dedup-plan.md`.
>
> **Amendment (2026-07-05, #6060 item (c) — cross-pipeline web-1-swap serialization).** Closes
> FINDING 1 from #6051's review: the frequent push-release `deploy` job
> (`web-platform-release.yml`) and the operator-dispatched swap jobs were in DISJOINT concurrency
> groups, so a release landing inside a recreate's in-flight window could issue its own web-1
> container swap concurrent with the recreate's re-POST swap on the sole live prod origin
> (`app.soleur.ai`). The verified harm is not merely the transient single-probe 521 (deferred item
> (a)): if the recreate's detached `ci-deploy.sh` swap wins the on-host `flock`, the release's
> detached swap writes `exit_code=1 reason=lock_contention`, and the release's "Verify deploy script
> completion" step has NO `exit_code=1` case → the routine push-release fails **RED**; the recreate
> also re-POSTs web-1 at its existing (possibly older) tag, risking a **tag-downgrade** of the sole
> origin. **Decision:** the **four** jobs that POST `command: deploy web-platform` to `/hooks/deploy`
> and thereby swap web-1 — release `deploy` (`web-platform-release.yml`), `web_2_recreate` +
> `warm_standby` (`apply-web-platform-infra.yml`), and the `apply` job in
> `apply-deploy-pipeline-fix.yml` — share ONE job-level `web-1-swap` concurrency group
> (`cancel-in-progress: false`) so GitHub's scheduler guarantees at most one web-1 swap in flight at
> a time across ALL pipelines. This is an **atomic scheduler mutex** (no check-then-act TOCTOU),
> **bidirectional** (blocks release-during-recreate AND recreate-during-release), and
> **queue-not-fail** (a superseded push release queues then deploys, or is latest-wins-cancelled by a
> newer SHA — never hard-failed/stranded ahead of prod). **Operator-op priority-inversion (accepted,
> mitigated by the merge-freeze):** GitHub keeps at most ONE pending run per concurrency group and the
> newest arrival wins the pending slot, so an operator recovery dispatch (`web_2_recreate` etc.) that is
> *pending* behind an in-flight release can be cancelled by a subsequent routine push entering
> `web-1-swap` — the release then runs, not the recovery. It fails SAFE (nothing half-runs) and is
> visible in the Actions UI; engage the merge-freeze/edit-lock (`guardrails.sh`) BEFORE an operator
> recovery dispatch, and re-dispatch the recovery op if a release preempts it. A related mild coupling:
> while a recreate/warm-standby job is pending on `web-1-swap` it still holds the workflow-level
> `terraform-apply-web-platform-host` group, so a routine infra `apply` queues behind it for the
> release-swap duration (liveness preserved — no cycle; a scheduling-latency residual alongside the G10
> migrate-window one). The job-level `web-1-swap` group **coexists
> with** the workflow-level `terraform-apply-web-platform-host` R2 state serializer (independent
> scopes per the GitHub workflow-syntax reference) — the R2 serializer is UNCHANGED, so
> `web_2_recreate`/`warm_standby`/pipeline-fix-`apply` keep their existing mutual serialization AND
> gain the cross-pipeline web-1-swap mutex.
>
> **Load-bearing lock-hold-duration invariant.** Serialization is only correct because every member
> POSTs `/hooks/deploy` then **polls deploy-status to a terminal state** — the GHA job (and thus the
> `web-1-swap` mutex) is held across the multi-minute on-host detached swap, not just the 202 POST. A
> future edit making any member fire-and-forget would release the mutex in seconds while the swap ran
> on, silently restoring the overlap while the drift-guard stays green. **`cancel-in-progress: false`
> is load-bearing:** cancelling an in-progress `ci-deploy.sh` mid-`docker run` (or a mid-apply
> `terraform apply`) would itself widen a 521 window / risk R2 state. The routine `apply` job in
> `apply-web-platform-infra.yml` is **excluded** (it runs terraform but does NOT POST `/hooks/deploy`
> — enrolling it would over-serialize every routine release behind every routine infra apply).
> **Accepted residual:** the inngest deploy workflows (`restart-inngest-server.yml`,
> `deploy-inngest-image.yml`) POST the same `/hooks/deploy` and contend for the same on-host `flock`
> but swap a DIFFERENT container (inngest, not web-1) and are out of `web-1-swap` scope; promote
> `web-1-swap` to cover them (or rename to a `hooks-deploy` mutex) only IF an inngest-caused release
> RED is observed. The 4-member allow-list + `cancel-in-progress: false` are CI-gated by
> `apps/web-platform/infra/web-1-swap-concurrency-parity.test.sh`.
>
> **C4 impact:** none — CI-scheduler serialization metadata over already-modeled internal control
> edges (release→web-1 deploy webhook; apply→recreate→fan-out); no new actor/system/store/edge
> (verified against `model.c4`/`views.c4`/`spec.c4`: operator dispatch, Hetzner web hosts, GHCR,
> BetterStack origin-absence detector all pre-existing). **Status:** UNCHANGED — pure workflow
> concurrency metadata, additive/inert on merge; **amend, not a reversal** (no prior decision
> changes). Items (a) truly-zero-downtime swap / web-2-only path and (b) private-net web-2
> post-accept health probe remain OPEN on #6060 (GA-cutover / owner-side-relay scoped). `Ref #6060`.
> Plan: `knowledge-base/project/plans/archive/20261013-041741-2026-07-05-fix-cross-pipeline-web-1-swap-serialization-plan.md`.

> **Amendment (2026-07-15, #6425 — the tunnel carries ONE connector, and this ADR assumed otherwise).**
> This ADR's Phase-3 verification design rests on a premise about the shared Cloudflare Tunnel
> that was false in production from the moment web-2 first booted. Five corrections:
>
> **(1) Premise correction.** This ADR reasoned that "both hosts run cloudflared on that ONE
> tunnel, **so** a POST load-balances to ONE connector non-deterministically" and chose
> **Option B** (a receiving-host private-net fan-out) to absorb it. The premise is right and the
> conclusion was too narrow: the fan-out fixes `/hooks/deploy` **only**. It was never applied to
> `/hooks/deploy-status`, `/hooks/inngest-liveness`, `/hooks/infra-config`, or `ssh.`, all of
> which resolve `localhost:` against whichever connector the caller's colo selected. Deploys
> survived the coin flip; everything else silently did not. De-pooling does not reverse Option B
> — the fan-out is retained unchanged; only the entry point becomes deterministic.
>
> **(2) The falsified contract.** Two claims in this ADR — *"the off-host runner cannot read
> web-2 directly"* and *"web-2 `:9000` is private-net-deny"* (grep them; line numbers move) —
> are **false under two connectors**: the
> warm-standby verify can POST to web-2 and read web-1, or vice versa, and report either as
> fact. Those lines described the intent, not the behavior. De-pooling makes them true for the
> first time — this amendment *repairs* the verification design rather than weakening it.
>
> **(3) Designated-ingress-host invariant (normative).** Exactly ONE host — the designated
> ingress host, currently `web-1` — registers a `cloudflared` connector on the
> `soleur-web-platform` tunnel (`server.tf`'s `web_tunnel_connector = each.key == "web-1"`).
> Every other web host installs the binary and registers nothing. See ADR-114 (I1/I2).
>
> **This invariant is NOT bound to §(c).** §(c) (`:594`) is a hard invariant on **live LB
> weight** to web-2 — a different mechanism on a different surface. Clearing §(c) at GA
> (owner-side relay active + git-data cut over) says nothing about connectors, and a reading
> that treats "§(c) cleared" as "web-2 may re-join the tunnel" would **regress #6425 with a
> staler host**: post-de-pool, web-2 receives infra-config pushes and SSH-bridged applies 0% of
> the time, so its host scripts and seccomp/apparmor profiles freeze at whatever `PINNED` baked
> and drift permanently. A freshly-recreated web-2 has no `inngest-inventory.sh` at all — its
> `/hooks/inngest-liveness` is broken by construction. Re-pooling therefore requires a full
> infra-config + SSH-bridge re-delivery, **not a weight flip**, and is gated on the
> host-addressability prerequisite (#6466), not on §(c).
>
> **(4) The availability trade, stated.** De-pooling removes deploy-ingress survival of a web-1
> **cloudflared-process-only** failure — previously web-2's connector would have answered. That
> is bounded by the systemd `restart-on-failure` on the unit, and worthless if web-1's *host*
> dies (`app.soleur.ai` is a direct A record to web-1 anyway, so the user-facing surface is gone
> regardless). **A silent-wrong-answer mode is traded for a loud-total-outage mode.** That is
> the right trade — a management plane that lies is worse than one that is visibly down — and it
> must be a stated one, so the zero-connector census verdict pages `action-required`.
>
> **(5) Sole-consumer note.** The tunnel is purely a **management plane**: it carries no `app.`
> ingress rule (`grep -c 'hostname = "app\.' tunnel.tf` → 0), and `app.soleur.ai` is a direct
> CF-proxied A record to web-1 (`dns.tf:13-20`). So the de-pool has **no user-facing surface**.
> Operator break-glass is preserved via the direct A record + `admin_ips` firewall
> (`tunnel.tf:4`), which does not traverse the tunnel being constrained.
>
> **Status:** AMEND, not a reversal — Option B stands, and no prior decision changes. `Ref #6425`.
> Plan: `knowledge-base/project/plans/archive/20261013-041741-2026-07-15-fix-web2-tunnel-depool-host-id-plan.md`.

> **Amendment (operator decision, 2026-07-17, #6538/#6463 — the warm standby is retired).**
> `web-2` (`fsn1`, `10.0.1.11`) — the ADR-068 Phase 3 warm standby, provisioned in the
> §5877/§5887 amendments and moved to `fsn1` for cross-DC failover — is **retired**. It
> never carried user-facing web traffic: `app.soleur.ai` is a direct A record to web-1
> (§5 sole-consumer note above), it sat at **LB weight 0** by §(c)'s hard invariant, and
> the multi-host DNS rewire that would have let it serve was deferred to the operator
> cutover and never built. It stood by at a real recurring cost for a cutover with no
> consumer. **§(c) survives unchanged** — it remains the normative gate on any future
> live LB weight to a second host; this amendment removes the *host that §(c) was gating*,
> not the invariant.
>
> **HA is deferred, not abandoned.** The DC-failover posture web-2 nominally provided is
> re-scoped to **active-active-N (#6459)**. That work has a hard placement prerequisite
> this ADR now records as normative: **every active-active host must be *born* in `hel1`
> inside `hcloud_placement_group.web_spread`** (the location-scoped spread group —
> `server.tf` gates that cross-DC hosts cannot join it). A host born in another DC cannot
> later join the group; it must be created in `hel1` from the start. **git-data (#6570) is
> the gating blocker** — active-active needs the shared bare store cut over first (§(c)'s
> `isGitDataStoreEnabled()` prerequisite), so #6459 cannot start until #6570 lands.
>
> **Alternatives considered (both rejected).**
>
> 1. **Keep web-2 as-is (a non-rebuildable cross-DC standby).** Rejected: `cx33` — web-2's
>    type — is orderable in **exactly one datacenter (`hel1-dc2`)** and on 2026-07-15 was
>    orderable in **zero** (#6463). A `-replace` of web-2 would destroy it and fail to
>    re-place it in `fsn1`, wedging every apply-on-merge on `resource_unavailable` (the
>    2026-07-13 #6374 incident). A standby that cannot be rebuilt is not a standby.
> 2. **Keep a *rebuildable* cross-DC standby (upgrade web-2 to `cpx32`).** Rejected on
>    cost. `cpx32` (€35.49/mo net) is the cheapest ≥8 GB machine `fsn1` will sell — there
>    is nothing between it and `cx33` (€8.49/mo) in that DC. A rebuildable cross-DC standby
>    therefore costs **+€27/mo (+€324/yr, ~47% of all Hetzner spend)** to insure a
>    failover that §(c) keeps drained and that has no traffic-serving consumer until
>    active-active ships anyway. The insurance premium exceeds the risk it covers.
>
> Retiring web-2 is the **first step of active-active**, not a detour: #6459's hosts start
> from a clean single-host `web_hosts` roster born in `hel1`, not from an orphaned fsn1
> standby that would have to be destroyed first regardless.
>
> **Status:** AMEND, not a reversal — Option A / Approach A stand; the GA end-state
> (§8) is unchanged. `Ref #6538`, `Ref #6463`. Plan:
> `knowledge-base/project/plans/archive/20261013-041741-2026-07-16-chore-retire-web-2-fsn1-orphan-plan.md`.

> **Amendment (2026-07-20, #6718 — factual status: both web-2 dispatch jobs are now unrunnable,
> and the warm-standby apply cannot birth a host).** No decision is reversed here; this records
> what the 2026-07-17 retirement did to the two dispatch surfaces this ADR introduced.
>
> **`warm_standby` (the "autonomous warm-standby apply", 2026-07-04 amendment) is unrunnable to
> completion.** Three of its six `-target`s name `web-2` addresses, and `var.web_hosts` no longer
> contains that key. **Measured on Terraform v1.10.5:** a `-target` whose `for_each` instance key
> is absent is **silently ignored** — exit 0, `No changes`, no error, no mention of the missing
> key. So those three are no-ops rather than failures, and the job's advertised "additive
> 6-target set" is really a 3-target set. Tracked in #6575.
>
> It does **not**, however, silently succeed: after the (0-change) apply it runs an attach proof
> requiring `hcloud_volume_attachment.workspaces["web-2"]` and `hcloud_server_network.web["web-2"]`
> in state, and exits 1 naming both. So the job always **fails loudly**. (An earlier revision of
> this amendment said "nothing warns an operator who dispatches it" — that described a
> silent-success failure mode which does not exist; corrected in #6725's review. The
> `workflow_dispatch` menu description now says UNRUNNABLE rather than DEGRADED, since "degraded"
> invites an expectation of partial success.)
>
> **`web_2_recreate` is unreachable for a stronger reason.** It keys every address off `web-2`
> *and* its gate requires `web2_server_replaced == 1`, which is unsatisfiable when the instance is
> absent from state. This is why the #6712 resolver extraction was cut rather than deferred: the
> extraction's only call site cannot run.
>
> **The warm-standby apply can no longer birth a host, by design (#6718).** It reaches
> `hcloud_server.web["web-1"]` transitively (via the surviving
> `hcloud_server_network.web["web-1"]` target — `-target` closes over **dependencies**) while
> passing **no `-var image_name`**, so a birth there would have used the mutable `:latest`
> default. It now carries a `host_creates > 0` HALT with no `[ack-destroy]` bypass.
>
> **Consequence for #6459.** The retirement note above says active-active's hosts "start from a
> clean single-host `web_hosts` roster". That remains right, but the roster is now the *only*
> thing that is clean: no automated path can create a **web** host — every route that reaches
> `hcloud_server.web` HALTs on `host_creates > 0`. Enumerated, because #6725's first revision
> asserted this without enumerating and was wrong: `apply` (#6416), `warm_standby` (#6718),
> `apply-deploy-pipeline-fix.yml` (#6718 — a `push:main` workflow that was still unguarded until
> that review), `web_2_recreate` (gate unsatisfiable), `workspaces_luks_cutover` (gate requires
> zero actions on the web-1 server). `inngest_host` is out of scope and still births a host.
> #6459 will need that birth path as a prerequisite, and it is tracked separately in **#6730** so
> it is not gated behind #6459's own ADR.

## Consequences

- **Positive.** The serializable-vs-live-handle split (research reconciliation) kills
  a premature Phase-1 control-plane module and an unbuildable "all-7-Maps-to-Redis"
  migration. The cross-host control problem reduces to lease-keyed routing over
  primitives that already exist in-process. Every new substrate (Redis, shared
  git-data, Nomad) is deferred to the phase that actually needs it.
- **Positive.** The coordinator's statelessness (lease in Postgres) makes it
  N-replica-safe behind the one tunnel — the coordinator is not a new hard SPOF, only
  a router. `abortSession` returning a found-count is harmless at `replicas=1` and is
  the load-bearing affordance for the Phase-3 coordinator-forward decision.
- **Positive.** Fencing at the git-data host (writer-side CAS) makes a GC-paused or
  clock-skewed stale holder safe *by construction* — the heartbeat timeout governs
  *when* reclaim is allowed, but the fence is what makes a late write from the old
  holder a no-op rather than corruption.
- **Negative / watch.** Operational burden grows: a self-hosted session-Redis + a
  shared git-data host + (Phase 4a) Nomad are each first-class cost and failure
  surfaces. The light path (no Ceph/k8s) bounds it; per-step PRs must add Better Stack
  monitors + Sentry op slugs (`session_store_op`, `control_plane_route`,
  `worktree_lease`, `worktree_checkpoint`).
- **Negative / watch.** `terraform.tfstate` becomes secret-bearing (Redis password +
  TLS key in plaintext on R2). The mitigation is R2 credential scope + env-not-argv
  secret delivery; there is no client-side KMS on the R2 backend.
- **Negative.** GA at Phase 3 ships with two known, *accepted* residuals: the shared
  git-data host is a SPOF (honest reconnect + GitHub-rehydration cover it; #5723
  closes it post-GA), and uncommitted-work loss on an *unplanned* crash is not yet
  bounded (Phase 4b, built only after evidence). Both are recorded as deliberate
  GA-line trade-offs, not gaps.

## Cost Impacts

Net new recurring Hetzner spend, phased so cost tracks delivered capability:

- **Phase 2:** +1 shared git-data host + private `hcloud_network` (no public IP).
- **Phase 3 (GA):** +1 `hcloud_server` (2nd web host) + `hcloud_placement_group`
  (placement groups are free).
- **Phase 4a:** +1 dedicated session-Redis node (CAX/ARM) + its AOF `hcloud_volume`;
  Nomad agents co-locate on existing hosts (no new node for the scheduler itself).

No new **vendor / sub-processor**: self-hosting Redis + git-data on Hetzner EU is the
deciding reason over Upstash/Aiven/Redis-Cloud (each would add a DPA). Record each
new host in `knowledge-base/operations/expenses.md` at the per-step PR that
provisions it (`wg-record-recurring-vendor-expense-before-ready`). *Verify current
Hetzner pricing at the provider page before each phase's budget decision* — no managed
Redis tier exists at Hetzner.

## NFR Impacts

- **NFR-019 (Auto-Scaling).** Currently `N/A (by ADR-027)` for Dashboard / API Routes
  / Agent Runtime. This ADR opens the migration path; the register flips **when the
  GA phase (Phase 3) lands in prod**, not at this ADR's authoring — the `replicas = 1`
  invariant is still operationally in force while ADR-068 is `adopting`. The per-step
  Phase 3 PR updates `nfr-register.md` (N/A → the achieved tier) and re-points the
  rows from ADR-027 to ADR-068.
- **NFR-016 (Continuous Automated Delivery).** Phase 3 introduces the `for_each`
  multi-host refactor (with `moved` blocks; verify `0 to destroy`); Phase 4a adds
  Nomad rolling deploys. Both extend, not change, the existing single-container deploy
  contract.
- **NFR-026 (Encryption In-Transit) / encryption-at-rest.** Strengthened: mTLS
  coordinator↔host, TLS on session-Redis, encryption-at-rest on the git-data volume —
  all GA-blocking per the Legal/CLO finding.
- **NFR-014 (Externalized Environment Configuration).** Aligned — session-Redis
  secrets flow `random_password` → `doppler_secret` → runtime env, never argv.

## Principle Alignment

- **AP-013 (Process-local state for runner sessions).** **Superseded-in-governance by
  this ADR.** AP-013's canonical source (ADR-027) is now `superseded-by: ADR-068`. The
  principle's *operational* claim (live-handle state is process-local) is **preserved
  and sharpened** by this ADR — live handles stay host-local *by nature*; what changes
  is that cross-host control is now *routed* rather than *forbidden*. The
  principles-register row re-points to ADR-068 at the Phase-3 PR (when the invariant
  actually relaxes), not at this ADR's authoring.
- **AP-001 (Terraform-only infrastructure).** Aligned — every new host/network/Redis
  node is `hcloud_*` / `hcloud_network` in `apps/web-platform/infra/`; lease state is a
  Supabase migration (116), not TF. Every new TF root carries a `terraform validate`
  CI gate.
- **AP-006 (All knowledge in committed repo files).** Aligned — the staged decision,
  the GA line, and the rejected alternatives live in this committed ADR + the epic
  plan.
- **AP-011 (ADRs capture "why we chose X over Y").** Aligned — Options B (all-Maps-to-
  Redis), C (Ceph/k8s/NFS), and D (sticky-cookie affinity) are recorded with
  load-bearing rejection rationale.

## C4 impact

This ADR's Phase-0 deliverable IS a C4 change. Edited
`knowledge-base/engineering/architecture/diagrams/model.c4` and `views.c4`
(spec.c4 unchanged — the new elements are existing kinds). `likec4 validate`
is clean and all four new elements render in the Container view.

**New `infra` elements (`model.c4`), all included in `view containers of platform` (`views.c4`):**

| C4 id | Kind | Phase it ships | Role |
|---|---|---|---|
| `coordinator` | container | 3 (GA path) | Co-located stateless **sticky** router (in each web-host process; user-sticky amendment 2026-07-01) — routes to the per-user lease-holder at **first-message auth** (b2 hook-point amendment), transparently proxies over one-way TLS; control ops are host-local (no cross-host forwarder) |
| `gitDataStore` | database | 2 (GA path) | Shared bare repos (objects/refs) over the private net; writer-side CAS fence (reject `gen < max`) |
| `scheduler` | container | 4a (post-GA) | Nomad — placement / health-reschedule / rolling deploy |
| `sessionStore` | database | 4a (post-GA) | Self-hosted EU Redis — ADR-059 replay buffer; DISTINCT from the loopback Inngest Redis |

**New relationships (`model.c4`):** `tunnel -> coordinator` (replaces the former
`tunnel -> api` ingress shape); `coordinator -> claude` (lease-keyed placement);
`coordinator -> supabase` (reads the worktree lease); `api -> sessionStore`;
`claude -> sessionStore`; `claude -> gitDataStore`; `scheduler -> hetzner`. The
`hetzner` description widens from single host → Nomad-client cluster (spread
placement).

**Refinement (2026-07-05, #5887 web-2-recreate).** No new C4 element. The existing
`hetzner -> ghcr` edge (`model.c4`) description is refined to note that the recreate/boot pins an
`@sha256` digest (not `:latest`) whose baked host-scripts hash is coherence-checked against the
applied `host_scripts_content_hash`. The operator dispatch is the existing menu-ack actor; `ghcr`
and `hetzner` are already modeled. Run `apps/web-platform/test/c4-code-syntax.test.ts` +
`c4-render.test.ts` after the edit.

The `## Diagram` below is a **runtime reconnect-path** sketch; its node labels map
to the C4 ids as `coord→coordinator`, `pg→supabase` (the `worktree_write_lease`
table), `gitdata→gitDataStore`, `redis→sessionStore`, `hostA/hostB→hetzner`
cluster nodes, `wtA/wtB→host-local NVMe worktrees`. `scheduler` (Nomad) is a
placement-time element and is intentionally absent from this request-path flow.

## Diagram

```mermaid
flowchart TB
  user[User reconnect] --> tunnel[Cloudflare Tunnel — ONE ingress]
  tunnel --> coord["Coordinator (stateless, N replicas)"]
  coord -->|reads lease| pg[(Postgres: worktree_write_lease<br/>placement authority + gen fence source)]
  coord -->|routes / forwards control op| hostA["Host A (lease holder)"]
  coord -. forward on not-found .-> hostB["Host B"]
  hostA -->|per-user worktree on local NVMe| wtA[(NVMe worktree A)]
  hostB -->|per-user worktree on local NVMe| wtB[(NVMe worktree B)]
  hostA -->|"bare objects/refs (per-workspace cred/mTLS)"| gitdata[(git-data host<br/>writer-side CAS fence: reject gen &lt; max)]
  hostB --> gitdata
  hostA -. "Phase 4a: replay buffer (per-workspace ns, TLS)" .-> redis[(session-Redis — EU, dedicated)]
  hostB -. Phase 4a .-> redis
  classDef ga fill:#efe
  classDef post fill:#eef
  class coord,pg,gitdata,hostA,hostB,wtA,wtB ga
  class redis post
```

## Addendum — 2026-07-27: the git-data host is repinned `cax11` → `cpx22` and its arch is derived (#6570)

**Filed here, not in ADR-143.** ADR-143 is scoped to active-active web ingress and drain-gated host
lifecycle; **git-data is this ADR's element**. ADR-143:149 assigns *ownership* of the decision to
#6570 and calls the move "its own work" — that assigns who decides, not where the record lives, and
"its own work" reads closer to *not here*. Someone reading ADR-068 for the git-data host shape would
otherwise not find the type decision, the dual-arch derivation, or the born-on-LUKS rejection.
ADR-143 carries only the correction to its own closing paragraph plus a pointer.

**No new ordinal** — this is an addendum, per the same convention as the ADR-100 dual-arch addendum.

### The defect

`var.git_data_server_type` defaulted to `cax11` (2 vCPU ARM64/Ampere). The **entire** Hetzner `cax`
line was orderable in **0 of 3** EU datacentres at both recorded probes (2026-07-15 and 2026-07-26),
so `soleur-git-data` could never be born on its declared type — and never has been. Its cloud-init
compounded this by hardcoding the **arm64** Doppler CLI build and checksum, so the type was not a
free variable: flipping it to an x86 type without touching the template would have installed a
wrong-arch binary. That is why this was a real code change and not a var flip.

### Decisions

| # | Decision |
|---|---|
| **D1** | Repin the default to **`cpx22`** (2 vCPU AMD x86 / 4 GB, ~EUR 19.49/mo net). Forced by **orderability**. **On sizing this row was too strong, and #6982 corrects it (D-SIZE below):** a bare-repo git store is neither CPU- nor RAM-bound *in steady state*, but git's DEFAULTS made it burst-bound, so the unqualified claim was false as written. It is true now because #6982 removed the regime that made it false — an enforced invariant, not an inherent property. |
| **D2** | **Derive** the host arch from the type prefix (`local.git_data_arch`: `cax*` → arm64, else amd64) rather than hardcoding it, mirroring `local.registry_arch` / `local.inngest_arch`. The host now boots on either arm, so a future Ampere restock is a var flip. |
| **D3** | Select the Doppler CLI checksum off the same local (`local.git_data_doppler_sha256`), reusing the per-arch pair already live at `inngest-host.tf` and `zot-registry.tf`. |
| **D4** | Reject `cx23` (cheaper) on stock durability — the whole `cx` line was also 0-of-3 at the 2026-07-26 probe. |
| **D5** | Add a `validation` block constraining the **prefix** only. It deliberately does not encode which types are orderable *today*; that rots. |
| **D6** | Add `data "hcloud_server_type" "git_data"` as a plan-time **phantom-type** tripwire (the #6288 `cx32` class, which destroyed the registry host before failing on the create). |
| **D7** | Reference that data source from a `lifecycle.precondition` on `hcloud_server.git_data`. **Load-bearing, not cosmetic** — see below. |
| **D8** | Keep the arch enums **mapped**, never compared: hcloud reports `x86`/`arm`, the local is `amd64`/`arm64`. |
| **D9** | **This ADR authorizes no birth.** The repin changes declared state only. |
| **D10** | **Born-on-LUKS rejected** — keep the additive cutover topology (plaintext source volume + fresh LUKS target, flipped by `git-data-cutover.sh`). Revisiting it would rewrite a cutover path that is already built and tested for a host that does not exist yet. |

**Addendum — 2026-09-15 (#6680).** The access path and root credential for this cutover, and for every
rotation cutover D10 keeps on the same route, are decided in
[ADR-220](./ADR-220-git-data-root-access-via-web-1-jump-and-a-dedicated-terraform-minted-key.md):
a jump through web-1's existing `ssh.` ingress, and a dedicated Terraform-minted root key provisioned
by #8189. Rotation cutovers inherit ADR-220's rule that the read credential is scoped to the window,
and they need **no host replace per rotation**. Only the first key delivery rides a git-data replace.
Rotations against a populated store stay gated on #7226 (host-key pinning), per ADR-220 D4.

> **Superseded 2026-09-15 (#8189), as to the window-scoped read credential:** the read token has no
> window and does not expire, and the root key persists across replaces. Rotation cutovers still need no
> replace for access. The real cutover route itself is being rebuilt under #8211, and the first real
> cutover needs a fresh replace plus a `GIT_DATA_LUKS_KEY` rotation. See ADR-220, "Amendment log".
>
> **Amended 2026-09-21 (#7226, PR #8511):** host-key pinning is decided in
> [ADR-237](./ADR-237-ssh-host-keys-are-pinned.md); this gate is discharged when ADR-237 reaches
> `accepted` (its post-merge step 4), and every git-data replace now also rotates the host key.
>
> **Superseded 2026-09-23 (#8211, PR #8564), as to D10 in full:** born-on-LUKS is **adopted**, in
> [ADR-239](./ADR-239-git-data-serves-from-luks-at-birth.md). D10's stated ground — that revisiting
> it "would rewrite a cutover path that is already built and tested" — is false today: #8189 deleted
> that path, and it had never run (ADR-220, Context). The git-data render now always mounts
> `/dev/mapper/git-data` at `/mnt/git-data`, there is no plaintext/LUKS selector and no additive
> cutover topology, and the serving change rides ADR-237's post-merge step 3 `git_data_host_replace`
> while the store is empty and `GIT_DATA_STORE_ENABLED` is off. The plaintext volume
> `hcloud_volume.git_data` is retained, read once per instance read-only to prove it holds no
> repository, and never mounted after boot. Read ADR-239 for the rationale, the consequences (there
> is no rollback to plaintext, and copy mode is deferred to #8571) and the alternatives; this marker
> records only that D10 no longer governs.

**Correction — 2026-09-15 (#6680).** The "Inngest-dispatches-GHA" claim in the 2026-07-02 Phase 3 GA
amendment, item (b), is false for the git-data cutover: `git-data-cutover.yml` is dispatched by hand
only, and no dispatcher exists.

### Why D7 is mandatory

Terraform **prunes an unreferenced data source under `-target=`** (probed against the pinned
toolchain: `-target` an unrelated resource and the data source is never read; add a
`lifecycle.precondition` edge and it reads). **Every** git-data dispatch is `-target`ed, so D6
without D7 would fire on **zero** production paths — live only in the untargeted PR-time plan. The
`zot-registry.tf` precedent is not a counterexample but the proof: its data source feeds
`local.registry_memory_cap_mb`, and that is what makes it an ancestor under `-target`.

D7 is also the **only** mis-derivation detector, and **#6982 does not change that**. The checksum
cannot be one: it is selected **by** the derived arch, so a wrong derivation verifies the tarball it
just chose and passes. That is a property of the *selection*, so no amount of failing closed reaches
it — D7 remains the only guard that fires on a mis-derived arch.

**Amended by #6982 — the fail-closed half of this paragraph is now historical.** As originally
written it continued: *"the `sha256sum -c -` runcmd item additionally carries no `set -e`, so even a
genuine checksum failure does not stop the following `tar xzf` — and nothing aborts at all."* That
was true and is no longer: the runcmd path is armed with a top-level `trap`/`set -e` ahead of the
checksum block, so a genuine checksum failure now ABORTS rather than continuing into `tar xzf` and
`chmod +x` on an unverified tarball. The host also no longer surfaces the failure only in on-host
`/var/log/cloud-init-output.log` — `/usr/local/bin/git-data-emit` ships it to Sentry (and, once the
Doppler stage has run, Better Stack). What still stands: the LUKS block's `set -euo pipefail` is
line 1 of the heredoc that `doppler run` executes, so on a missing or wrong-arch binary that line
runs zero times — do not credit *that* `set -e` with failing closed.

### What this does NOT unblock

The host still has **no birth route** (**#6977**): `git-data-host-replace` requires
`{delete, create}` so a first CREATE hard-aborts, its dependencies are unprovisioned so
`out_of_scope` blows the allow-set, and no `git-data-host-create` target exists. The only remaining
route is an **operator-local** untargeted prod-wide apply, which runs neither the destroy-guard nor
the stock preflight — and a plan taken 2026-07-27 showed that apply carrying **9 destroys**, so it is
not a route. (The *CI* untargeted path is not a route either, for a stronger reason: the
`host_creates` HALT counts every `hcloud_server` create with no type filter and is evaluated outside
the `destroy_count` sum, so `[ack-destroy]` cannot bypass it.)
`stock-preflight-gate.sh` remains the **sole orderability** guard (D6 catches only *phantom* types;
`cax11` resolves fine in the catalog, so it would never have caught this defect) — but note it is
**unreachable on the birth path today**: the destroy-guard runs first in the same step and hard-aborts
a pure CREATE, so the preflight below it never executes. It arms only once #6977 ships a birth route. ADR-115's
normative blocker also still stands: git-data is excluded from the reboot primitive until its
`luksOpen` is reboot-safe.

## Addendum — 2026-07-27: the sizing claim is made true by construction (#6982, D-SIZE)

**No new ordinal**, same convention as the repin addendum above: git-data is this ADR's
element, so its type decision belongs here.

### The contradiction #6982 inherited

Two artifacts disagreed, neither citing telemetry:

- **D1 above** — *"a bare-repo git store is neither CPU- nor RAM-bound"*.
- **The 2026-07-27 git-data-server-type brainstorm** — rejects `cpx12` **because** `git gc`
  and `repack` are spiky on a single vCPU.

Both cannot be load-bearing. The resolution is that **each is right about a different
regime**, and the weaker claim was false only because of a configuration nobody had looked at:

| | |
|---|---|
| `receive.autogc` | default **ON** — *every push* can trigger a server-side `gc --auto` → `repack`, inline, while the client waits |
| `pack.windowMemory` | default **0 = unlimited**, on a 4 GB box with **no swap** |
| `gc.autoDetach` | default **on** — the resulting OOM kill is **invisible** to the pushing client, which sees a stalled push |

So the burst the brainstorm feared is real, and it is a **config artifact of the store, not a
property of it**.

### D-SIZE — keep `cpx22`, and remove the regime rather than argue about it

#6982's W4 tuning (`receive.autogc=false`, `gc.auto=0`, `gc.autoDetach=false`, bounded
`pack.*`, plus a resource-capped daily `git-data-gc.timer`) moves maintenance **off the
push path** and bounds its peak. **After it, "neither CPU- nor RAM-bound" is an ENFORCED
INVARIANT rather than an unbacked assertion** — which is why the tuning and the sizing are
one decision and not two, and why every setting is re-asserted fail-loud in
`git-data-bootstrap.sh` (a `git config` that silently failed to take is indistinguishable
from one never written, and its failure mode is an OOM weeks later on the push path).

**Not downsized to `cpx12`** (−$103.68/yr), on two arguments of unequal weight:

1. *Supporting.* One vCPU serialises the gc timer against concurrent `git-receive-pack`.
   Stated honestly: W4's own `IOSchedulingClass=idle` + `Nice=19` + `CPUQuota=` **are** a
   serialisation mitigation, so this is weaker than it first looks — `Nice` does not preempt
   and `CPUQuota` caps gc's *share* without bounding receive-pack *latency*.
2. **Carrying the decision on its own.** The correction path is **destructive**. A
   post-birth type change routes through `git-data-host-replace`: a destroy-then-create of
   the host holding every connected user's source code, with the store and the writer-side
   CAS fence offline and passphrase preservation resting on omission. $104/yr does not buy
   that exposure on a host that has never been measured.

**Not upsized to `ccx13`** (+$304.56/yr, and it would consume 2 of 8 dedicated vCPUs):
over-provisions against no measurement.

**`cx23`/`cx33`/`cax11` were not candidates** — all out of stock in all three EU DCs at the
live 2026-07-27 probe. A host cannot be born on a type nobody will sell.
> **Re-probed 2026-08-06 (#7309):** `cx23` is ✓ in all three EU DCs and `cx33` is ✓ in
> `nbg1-dc3`/`fsn1-dc14` (✗ in `hel1-dc2`); `cax11` remains ✗ everywhere. The `cpx22`
> DECISION is unaffected — it was made on stock DURABILITY, not on a single reading, and
> availability has since flipped in both directions. Recorded so the ✗ marks above are
> not re-cited as current.

### The claim this addendum retires

An earlier framing said sizing is **uncorrectable** after birth. That is **false**:
`git-data-host-replace` exists and plans `-replace='hcloud_server.git_data'`, and its own
stock-preflight error text describes the var-flip-and-merge remediation. The directional
conclusion (decide before birth) survives on the **replace-is-destructive** argument, which
is the one that actually holds. Shipping the stronger-but-false version would let a reviewer
who checks it discount everything around it.

### Residual, stated rather than papered over

**No pre-birth measurement is possible.** The honest statement is *"unmeasured, sized for the
burst, with the burst now explicitly bounded"* — not *"measured and unbound"*. ADR-149 gains
a checklist item (9 as merged — #7003 landed a sibling item ahead of it) so the next
person confronts this rather than inheriting it.

### Companion decision — no swap file

The obvious OOM backstop is **rejected**: an unencrypted root-disk swapfile can hold
plaintext git object data paged out from under the LUKS posture the whole `git_data_luks`
apparatus exists to establish. Encrypted swap (random-key dm-crypt) would work but adds a
second crypt device to a host already barred from ADR-115's reboot primitive. **Bound memory
instead** — which is what `MemoryMax=`/`MemorySwapMax=0` on the gc unit do.

## Amendment — 2026-09-23 (#8611, ADR-243)

Adding a second host that serves `/api/inngest` step calls reopens ADR-243 §2 (the process-local
single-flight guard that stops duplicate paid Claude sessions assumes one step-executing host).

## Addendum — 2026-10-02 (#9358)

`apps/web-platform/infra/lb-weight-gate-with-marker.sh` is the Phase-6 sourcing entry for the workspaces cutover marker; `lb-weight-gate.sh` stays env-only. See the ADR-263 addendum of the same date.

## Addendum — 2026-10-27 (#8211): the app's remote URL is the wrapper's absolute bare-repo path

The remote form recorded in the 2026-07-01 write-path amendment under Decision (`git+ssh://git@<private-ip>/<workspace_id>.git`) is not what the app ever built, and the form it did build (`ssh://git@host/repositories/<id>.git`) was refused by the transport wrapper: git sends an `ssh://` path to the server unchanged and absolute, and the wrapper requires a direct `<root>/<id>.git` child of `/mnt/git-data/repositories`. The app now builds `ssh://git@host/mnt/git-data/repositories/<workspace_id>.git` (CTO ruling 2026-10-27, form A, no env override). The `/home/git/repositories` symlink serves only scp-style relative paths and is on no app path; it is vestigial, but the bootstrap still creates and asserts it (step 4b), so it goes only when the bootstrap changes at the next deliberate host replacement. The URL embeds the host's mount path, a known leak of the host layout into the client that the immutable host accepts; a wrapper taking a logical id would be the long-term shape. Parity of the app constant with the host-side literals is pinned by `apps/web-platform/test/git-data-remote-url-wrapper.test.ts` (R-PARITY).

The same day's R3 re-run then surfaced the second transport fault of the same class: the session-end replication push was remote-rejected `shallow update not allowed` (Better Stack `git-data replication push failed`, web-1 16:30:17Z) because the workspace clone is always `git clone --depth 1` and a shallow client's push needs the store's `.git/shallow` to gain roots. The transport wrapper now execs `git receive-pack` with `-c receive.shallowUpdate=true` — pinned on the command line for the same reason `core.hooksPath` is (a repo-local setting is git-writable), and receive-pack-only because shallow updates are a receive-side concern (the upload-pack argv is byte-identical). The read side mirrors it: the session-start overlay fetch runs `git fetch --update-shallow`, which accepts refs whose pack is cut at the store's shallow boundary instead of refusing them silently, and the replication push retries once on the positive-match transient class (`remote failure` / `failed to report status`) — never on `shallow update not allowed` or a fence reject, which are deterministic. The clone stays shallow: this ruling reaffirms the ADR-099 rejection of unshallowing (`--unshallow` remains a LOW post-GA follow-up). Posture is a transport refinement of this ADR's mechanism, not a new boundary; host delivery rides the existing cloud-init path, so it lands with the next owner-gated `git-data-host-replace`, not at merge.

## Addendum — 2026-10-31 (#11704): the session-start overlay reset is ancestry-gated, and a skipped adoption keeps the store tip

The session-start overlay (`ensure-workspace-repo.ts`) used to `reset --hard` a fresh GitHub clone onto the store tip unconditionally. The harm that can be shown is on the read side: when the store tip does not descend from the clone tip, that reset sets the working tree back to a tree that lacks commits only GitHub has, so the user resumes on a stale working tree and the GitHub-only commits are not visible. (The reset target is the store's own tip, so this addendum does not claim that the next replication push publishes an older tree.) The read side now asks first: the reset runs only when the store tip descends from the clone tip (`git merge-base --is-ancestor HEAD <store tip>`, exit 0). Exit 1 skips the reset. Any other exit is indeterminate: the overlay makes a best-effort rescue branch from the store tip (a failure of that secondary step is swallowed), then rethrows the original error into the existing level-50 catch, and no reset runs (CTO F14). Writes are unchanged: they stay ordered by the fence.

A skip is not free. Before it, the store tip is preserved on a local branch `soleur-store-tip-<12 hex of the tip>`, created from the full sha (plain `git branch <name> <fullSha>`, never forced; an existing branch at the same sha counts as success; any other failure falls into the level-50 catch and the reset path never runs). The name is flat on purpose: a slash name (`soleur/store-tip-...`) would let a store head called `soleur` make every later push for that user fail, because the local rescue branch persists. The next ordinary `refs/heads/*` replication push carries that branch into the store namespace, so the commits that existed only in the store are not overwritten by the session-end push. The read gate therefore feeds the write's content, and the two are no longer independent: the rescue branch is what makes the skip safe.

The replication therefore pushes in two steps (CTO F12, amended by F19, F20 and F21). Step 1 pushes the rescue ref alone into the worktree namespace with `--atomic` (skipped when there is no local `soleur-store-tip-*` branch). Step 2 is the ordinary `--force` push of `refs/heads/*` and tags and is NOT atomic (F20, below). Each step has its own single transient retry (`remote failure` / `failed to report status`), and a step-1 failure throws before `main` is touched, so the old store tip is referenced before anything overwrites it. Measured on a `file://` store with git 2.56: (a) in the real-git test (`ensure-workspace-repo-ancestry-real-git.test.ts`, S4) a single non-atomic push of `main` plus a second ref from a `--depth 1` clone forced `main` first and then failed the second ref with `failed to report status`, no cause asserted; (b) `--atomic` does NOT protect the old store tip in that shallow `failed to report status` class (`main` is still forced, only the rescue ref is left out), and covers only a ref rejected inside the ref transaction (a refname conflict on the rescue ref reproduced that case); (c) with the rescue ref pushed first, the old tip stayed referenced when the second push failed, and the fence accepts the equal lease generation on the second push; (d) `git push --atomic --force` with both `--push-option`s works from a `--depth 1` clone into a `receive.shallowUpdate=true` store. Not measured: the ssh wrapper path and the container's git. If a step fails after its retry, the error is reported once and no success marker is emitted.

Rescue heads are not free either. They are reachable refs, so the earlier claim that they are "bounded by the existing gc" is false (the gc job expires reflogs and prunes unreachable objects; it deletes no refs). The set grows by one per distinct store tip that was skipped (same tip sha, same name), which includes the common store-behind case and not only a true divergence. They are excluded from the overlay fetch by a negative refspec (`^refs/soleur/worktrees/<id>/heads/soleur-store-tip-*`) so they cannot slow or fail the 60 s graft fetch. No `--prune` on the push (it would delete store-only feature branches) and no fixed rescue name (it would overwrite the previous rescue). A host-side reaper is deferred (tracked in #11725; trigger: more than 10 `soleur-store-tip-*` heads in one namespace, or 150 or more refs under `refs/soleur/worktrees/`). Separately, `git-data-refs-assert.sh` reads at most `RA_BOUND=200` refs under `refs/soleur/worktrees/` across the whole store and reports `refs_unreadable` beyond that, so it will not scale with users (tracked in #11725).

There is one skip reason, `git-data-overlay-not-descendant` at warn level and without a Sentry event. On a `--depth 1` clone, `--is-ancestor` exiting 1 cannot separate "the store is behind the clone" from "the histories diverged", and deepening the clone to classify would add a network call to every session start. The reason is therefore expected after any GitHub-side change; read its count, not a single row. The expected first-session miss (a store repository that was never provisioned: exit 128 and `does not exist (provision it first)`) is logged at info, so the level-50 `git-data-overlay` signal stays meaningful for real faults; that info row is not evidence of "never provisioned" (a store lost to a rollback or restore reads the same), and the detector after any rollback or restore is `refs_assert` (CTO F5, F17).

The replication-success marker (`git_data_replication_success=1 transient_retried=<0|1>`, warn level, counts only) is capped at one per 60 s per process per `transient_retried` value (CTO F15), so it is presence evidence, not a count. The signal script's `MARKERS_PRESENT` therefore means at least one replication in the window: not every user, not every session, and one synthetic account can satisfy it (CTO F18).

**Supersedes §(d) in part (CTO F16, no new ADR).** Where the store tip does not descend from the GitHub clone tip, the clone stands and the store tip is preserved on `soleur-store-tip-<sha>`; git-data remains authoritative for writer ordering (the fence), not for overriding a newer clone. Where the store tip descends from the clone tip, §(d) is unchanged. Handing a rescue branch back to the user without SSH stays open as #11717; its re-evaluation trigger is the first non-zero `git-data-overlay-not-descendant` count on a real-user cohort, which is a read for the owner's flip decision.

Accepted residual, tracked as #11716: a stale clone that holds the current lease generation can still overwrite its own namespace tip, because the fence orders by generation and the namespace check confines the write to the pusher's own namespace. A characterization test against the real pre-receive hook pins that no write lands outside the pusher's namespace and that a stale generation is rejected. Handing the rescue branches back to a user without SSH is #11717.

**Amendments from the fix round (CTO F20-F23, 2026-10-31).**

- **F20, the step-2 push is not atomic (amends F12/F19).** Step 2 drops `--atomic`; step 1 (the rescue push) keeps it. Under `--atomic` a stale store head plus a later local ref of the same family blocked every ref for good, and with the rescue ref pushed first, step 2's atomicity is redundant. A partial rejection (main landed, some other ref rejected) makes git exit non-zero, `pushWithRetry` throws, and the existing outer catch reports `git-data replication push failed` loudly. The stderr is not in the transient regex, so there is no retry, and the success marker does not fire. Self-heal of a stale store head is deferred to a tracked issue. This also reads F12's and F19's "atomic keeps both" and "`--atomic --force` push" as applying to step 1 only.
- **F21, the pushed local rescue branch is deleted (amends F19).** After step 1's confirmed push the pushed local `soleur-store-tip-*` branches are deleted best-effort with `git update-ref -d <ref> <sha>` (compare-and-delete); a failure is logged at warn and replication carries on. The listing is `for-each-ref` over `refs/heads/soleur-store-tip-*` with `timeout: 5000`. The store copy persists (no prune, F13), so step 1 runs once per rescue and not at every session end. The slot hold is therefore up to about 240 s in the worst case (two steps, each with one transient retry) against the 120 s queue timeout; this is accepted and there is no shared deadline.
- **F22, a rescue that cannot be created is an accepted residual (amends F11/F14).** When the overlay cannot create a rescue branch (the store tip's object is missing, or `fetchFromGitData` failed), the old tip is left exposed to the next force-push. Same class as #11716; no code change, because either option costs more than the double fault it covers and a marker would block replication on a transient fault. A level-50 `git-data-overlay` row means the store tip may be unreferenced after the next replication; it is a flip go/no-go read for the owner, covered by the #11716 decision. A rescue-push failure (step 1 throws) likewise leaves the old tip exposed to the next force, same residual.
- **Reserved prefix.** The `soleur-store-tip-*` branch-name prefix is reserved. A user branch with that name is excluded from the overlay fetch by the negative refspec and is pushed as a rescue head.
- **Retention.** Rescue heads pushed by step 1 persist in the store until the reaper (#11725). The reaper must tolerate heads that live workspaces still carry.
- **Not measured.** The negative refspec needs git 2.29 or later; the container's git version is not measured (`node:22-slim` is Debian-based and expected to ship 2.39, unverified). The ssh wrapper path is unmeasured as before.
- **Credential posture of the flip pause read.** `--only-secrets` on the reader is hygiene: it narrows what doppler injects into the step, but the token itself can still read `prd_terraform`. It is not isolation.
- **Unanchored marker and reporter readers (accepted residual).** The success-marker and reporter-line readers (`scripts/followthroughs/git-data-replication-signal.sh`, the flip workflow, `quiet-window.ts`) match their closed grammars as substrings and take the host from the Better Stack `host_name` field. A foreign emitter that logs under a web host's `host_name` and quotes the phrase could supply a MARKERS_PRESENT reading or a reporter row. Pre-existing for the reporter line; the marker inherits it. The signal-script reads are advisory evidence for an owner decision, not an authorization. For the flip's pause read the direction matters: the every-row-equals-1 rule means a forged `=0` row can only add a refusal, but a forged `=1` row could stand in for a host whose real reporter row is missing, and nothing here prevents that; the writer would need to log under a web host's `host_name` in the Better Stack source.
- **F23, runbook R3.** A `git-data-overlay-not-descendant` warn row does not change the R3 verdict; it is read as a count and recorded in the rehearsal record, not treated as a gating blemish.

## Addendum — 2026-11-01 (#6027 continuation, PR #11766): GA LB monitor transport + web-2 as a drained member

Two corrections against §(b) as-shipped 2026-11-01, both verified live before this amendment:

1. **Monitor transport.** The `type=https` monitor probes origin:443/TLS, but the origin
   publishes only `0.0.0.0:80:3000` (cloud-init) and the `ssl="flexible"` config rule on
   `app.soleur.ai` makes HTTP:80 the real CF→origin path. Live CF pool-health read:
   `healthy:false` / `TCP connection failed` since the GA overlay applied — the B1
   self-fallback hid it (traffic still routes when every pool is down). The monitor is
   now `type="http"`, `port=80`, `/health`, `expected_codes="200"` — the probe replicates
   the request shape traffic actually takes. A new
   `cloudflare_notification_policy.web_lb_health` (`load_balancing_health_alert`,
   verified in `available_alerts` on this account's tier — unlike the `http_alert_*`
   Enterprise types) pages on origin-down: this exact silent failure class must page.
2. **web-2 pooling shape.** Correction **(b.3)** (PR #5968) — "drain web-2 STRUCTURALLY
   (omit its pool from `default_pool_ids`), not `weight = 0`" — is superseded by the
   drained member it always meant: web-2 is a pool origin at `weight = 0` — health-checked,
   zero traffic — until the #6027 window flips 0→1 behind the §(c) gate chain
   (`lb-weight-gate-with-marker.sh`, run fail-closed by the new `ga-pool-update` arm in
   `mode=serve` BEFORE plan). Live gate state 2026-11-01: `GIT_DATA_STORE_ENABLED=false`,
   `GIT_DATA_LUKS_CUTOVER_AT` absent (a `SOLEUR_PROXY_BIND` absence was also read as unmet until 2026-11-07, when that gate input was retired: #12167 — the bind is a literal in `ci-deploy.sh`, not a Doppler value) — the flip is not authorized
   today. LB `steering_policy` stays `"off"` (it selects between POOLS — one default
   pool); origin selection is pinned as `origin_steering { policy = "random" }` on the
   pool (CTO ruling: `hash` is de facto session affinity contradicting
   `session_affinity="none"`; `least_*` meaningless at a {1,0} drained shape).
   The new shape neutralizes (b.3)'s two objections to `weight = 0`: the
   affinity-cookie override is refused structurally (`session_affinity = "none"`
   pinned in cloudflare-lb.tf and re-asserted by the ga-pool-update grader), and
   the refactor-drops-the-block concern is closed by the C.3-sweep's block-scoped
   weight pairing in lb-weight-gate.test.sh.

Apply path unchanged in kind, widened in set: `ga-monitor-fix` and `ga-pool-update` are
two new purpose-scoped dispatch arms of `cf-lb-overlay.yml` (per-arm confirm literals,
`environment: web-platform-infra-apply`, saved-plan graders `cf_lb_gate_ga_monitor_update` +
`cf_lb_gate_ga_pool_update`) — the `ga-overlay` gate keeps create-only semantics.

## Addendum — 2026-11-08 (#12363): web-2 serves at weight 1 and `web2_lb_weight` defaults to 1

The 2026-11-01 addendum above records web-2 as a pool member at weight 0 "until the #6027 window flips 0→1". That is now history: the serve flip applied on 2026-11-08 (`cf-lb-overlay.yml` `arm=ga-pool-update mode=serve`, run 42488889045), so web-2 serves at pool weight 1 and live is `{web-1:1, web-2:1}`. This addendum is the dated record of what changes in the tree because of it.

- **The Terraform default follows live.** `variable "web2_lb_weight"` defaults to `1`. Before this change the tree said 0 while live said 1, so the scheduled full-root drift plan reported web-2 `1 -> 0` on every run and any full-root plan or `ga-overlay` run would have proposed a silent drain.
- **Drain is an explicit act.** `ga-pool-update mode=drain` already passed `-var=web2_lb_weight=0`; `ga-overlay` now passes the same explicit `0`, so a fresh GA3 create stays the drained two-member shape its grader (`cf_lb_gate_ga`) pins (it is create-only: it cannot drain a live pool). The gated 0-to-1 act is `ga_pool_update` `mode=serve` after the §(c) gate chain.
- **The structural guarantee ends at the first drain.** While the default was 0, weight 1 could be reached only through the serve arm and its gate chain. At default 1 that holds only until web-2 is first drained: afterwards, a full-root plan or apply that omits the variable (a local full-root run, a pool re-create after an out-of-band delete; CI cannot, its per-merge `-target` lists name no load-balancer address) restores weight 1 outside the gate chain. The runbook therefore carries a pre-step for full-root runs: the plan must show no `cloudflare_load_balancer_pool` change, or it is a re-serve outside the gate chain.
- **Serve accepts a no-op plan.** Against live `{1,1}` the pool plans as a no-op. `cf_lb_gate_ga_pool_update` is now a thin wrapper around the unchanged grader: serve requires exactly one pool entry, grades an update as before, and normalises a provably plain no-op pool entry into an update in a private copy beside the plan file so every origins and weight pin grades it on the same terms; an absent, duplicated or oddly-shaped pool entry refuses. Drain is untouched.
- **Operational rules that follow from the new default.** (1) An untargeted apply that creates or replaces `hcloud_server.web["web-2"]` (or the pool) MUST pass `-var=web2_lb_weight=0`, because at the default an empty replacement host would enter the pool at weight 1 before the serve gate chain runs; the same rule is in the runbooks. (2) A drain is not durable until the default is changed back: the next unrelated full-root apply restores weight 1, and a full-root plan after an intentional drain proposes `0 -> 1`.
- **Rejected option: keep the default at 0 and pass `-var=web2_lb_weight=1` in every non-serve plan.** Rejected because the drift workflow, the PR plan and every ad-hoc plan would each need the variable, and a forgotten variable drains web-2; it also makes the committed tree disagree with the live pool permanently.

The one-way language and the "only feeder is the serve arm" invariant lived in the `cf-lb-a-record-gaplessness-verify.md` runbook, the `variables.tf` comment and `lb-weight-gate.test.sh` C.4, not in this ADR (which did not name the variable before this addendum); they were rewritten with this change.

## Addendum — 2026-11-09 (#12288, #12289, #12290; ADR-323): the allowlist now really runs before the handshake, and the hello is signed

The 2026-07-02 amendment (a) says the peer allowlist is checked "BEFORE the handshake". Until this change it was not: `session-proxy.ts` checked `req.socket.remoteAddress` inside `wss.on("connection")`, i.e. after TLS and after the WebSocket upgrade, so any private-net host could force a handshake and one Sentry report per connection. The check now runs on the raw TCP `connection` event through a prepended listener (`admitProxyPeer`) and destroys a non-allowlisted source before Node's TLS wrapper reads a byte; the in-`wss` check remains as defence in depth. Denies are reported through a bounded reporter (5 events per reason per 60 s window plus an exact counter).

The proxy hello is no longer `{type, userId, workspaceId}`: it is `{type, userId, workspaceId, ts, nonce, mac}` with an HMAC-SHA256 under a dedicated key (`PROXY_HELLO_HMAC_KEY`), verified fail-closed before the AP-2 membership lookup, ±30 s skew and a replay window of about 61 s. A malformed `SOLEUR_PROXY_PORT` or an absent hello key stops only the relay (`proxy_state=error`). The mTLS option stays rejected as dominated, as in the original amendment. Decision, check order, residuals and the rolling-deploy behaviour are in ADR-323; this addendum does not restate them.

## Addendum — 2026-11-13 (#12600): the sync push keeps the GitHub tip an ancestor of the local branch

Appended; no earlier text is edited. §(d)'s rationale says `syncPush` auto-commits only `knowledge-base/**`, "so the
agent's real commits never land on origin's default branch". Until #12600 that was not enforced: the sync ran a bare
`git push` of the checked-out branch, which published whatever commits the agent had made on it. It now holds by
construction: the sync pushes only `S`, a commit the server builds on the remote tip `T` with `T`'s root tree and the
workspace's `knowledge-base` entry (ADR-309 addendum of this date). The overlay's precondition, "the GitHub tip is an
ancestor of the local branch", also holds after every sync push. On a push to the default branch, the local branch is
moved to `S` (a KB-only turn) or to a merge `M` of HEAD and `S` (agent code held local) by a compare-and-swap
`update-ref` BEFORE the push, and the tracking ref is set to `S` after it. When the `M` arm was taken only for side
lineage (a present side tip in HEAD's history, `S`'s tree equal to HEAD's) and the push to the default branch
succeeds, the local branch then moves back from `M` to `S` by a best-effort CAS (review fix-round 2, ruling D22(a)):
lossless, because the trees are equal, and it leaves local = `S` = GitHub's tip rather than an unpushed merge. For the
default branch, git-data therefore
still holds at least what GitHub holds: `S` and `M` are local `refs/heads/*` commits that `replicateToGitData`
replicates like any other. The protected-branch side commit on `soleur/kb-sync` is built on `T` the same way. Its
objects are handed over to the workspace BEFORE the side push (review fix-round 2, ruling D22(b), amending D14(2)), so
a failed hand-over delivers nothing. Right after the side push succeeds, and before the PR is ensured, the local
branch moves onto it by CAS (review round 1, ruling D5c; review fix-round 1, ruling D14(2)): to the side commit on a
KB-only turn, from `S`, or from `M` when a present side tip is already in HEAD's history (this `M -> side` CAS is
the steady state of a protected repo from its second KB-only turn on); or to `M'`, with parents the turn's HEAD
commit and the side commit, when code is held. The tracking ref is set to `T`, never to the side commit (D11). So the
side commit is in the local history, and in git-data, once its push succeeded, also when the PR call then fails
(`pr_failed` keeps the link; a later `side_pending` turn retries the PR, D17). The exception is a failed link CAS (a
held reason). When the agent commits between the side push and the CAS (`head_moved`), the side tip is present in the
workspace but not in HEAD's history: the next no-edit turn creates the PR (D17), and an editing turn is held
`side_ahead` until Phase 9 (#12718) adopts the side tip. A crash in the same window ends the same way. A fallback that
exits before the link (no side delivery: `side_ahead`, a side build or guard failure, a failed side push, or a failed
hand-over, which now precedes the push) rolls the local branch back from `S` / `M` to the turn's HEAD commit, best
effort (D14(4)), so a failed fallback leaves no undelivered Soleur commit on it. A non-protected push error to the default branch is not rolled back: the
remote state is then unknown, and `S` / `M` descend from what that push would have set.
A merge-commit merge of the PR fast-forwards a KB-only clone, whose local branch is the side commit. A squash merge,
or a held-code clone, is reconciled by the session-start pull. A squash-merged KB-only clone may also be reset by the
reconcile self-heal, which resets only when the local commits' content is already upstream (ADR-309 addendum of this
date, "Self-heal"). Pinned by `test/session-sync-kb-only-push-real-git.test.ts` (H7, matrix 14, matrix 20) and
`test/workspace-sync-self-heal-real-git.test.ts` (the squash-merged row).

## Addendum — 2026-11-18 (#12910): the lease host_id is the verified var.web_hosts key

§2 made the lease's `host_id` the Hetzner instance id (`hetzner-<id>`, read from metadata by `ci-deploy.sh`, with a hashed
`machine-<id>` fallback). That was the wrong id. It changes on every host replace, and it is not the key `SOLEUR_HOST_ROSTER` is
keyed by (`web-1`, `web-2`), so the router could not resolve a peer's lease: web-1 refused web-2's sessions as `owner-unresolved`
while the serve gate passed the roster. (§2's 120 s liveness figure is superseded by migration 133's 240 s,
`LEASE_LIVENESS_WINDOW_MS`.)

- **The id.** From the first deploy whose `ci-deploy.sh` carries `resolve_host_key` (CTO ruling T9; verified by the
  `host_key resolved=web-<n>` deploy line on both hosts), `host_id` is the host's `var.web_hosts` key. `resolve_host_key` derives
  it from the metadata hostname by inverting `server.tf`'s server-name expression and injects it as `SOLEUR_HOST_KEY` (empty on
  the canary). Until that deploy runs, a host keeps writing `hetzner-<id>`.
- **Self-verification (CTO ruling T1).** `host-identity.ts` `describeHostIdentity()` accepts the key only when the roster maps
  it to this container's own `SOLEUR_HOST_PRIVATE_IP`. Otherwise it falls back to `SOLEUR_HOST_ID`. Boot logs
  `host_identity source=<enum>`, and the prod container (not the canary or the first-boot one) sends Sentry `host_identity` /
  `resolveHostId.key-fallback` whenever it did not verify, including when a late private NIC left its IP empty. Two live hosts
  cannot share a private IP, so a wrong key can only degrade to the instance id, never to a peer's key. Migration 116's "same
  host" carve-out therefore now means "same `var.web_hosts` slot" for hosts that verified. When this host knows its private
  IP, the router refuses to proxy a session to its own address (`owner-is-self`), which a host that fell back would otherwise
  do for its own old-key leases. With a null IP the guard is inert and such a lease is proxied to itself until it expires
  (up to 240 s). In production that case is covered upstream: ci-deploy refuses a deploy whose next container could not
  verify the running key (`key_unverifiable`, below), and the boot sends the `resolveHostId.key-fallback` Sentry event.
- **Stickiness (CTO rulings T3, T3a).** A deploy aborts before the canary when the running prod container had verified a key
  and the new one differs (`key_change`) or is empty (`key_lost`), or when `docker inspect` fails (`inspect_failed`). Only a
  verified running key pins, so a stray Doppler `SOLEUR_HOST_KEY` or a key the app rejected cannot lock deploys out. The key
  string alone is not enough (round-2 CTO ruling Q1): after the env-file is final, ci-deploy puts the next prod container's
  env through the same verification rule and aborts `key_unverifiable` when it would not verify the running key (a late
  private NIC, or a Doppler roster that drifted). The shell check mirrors the verification RULE over the running env, not the
  running app's own decision, so an old image under the new script can abort `key_lost` once; a re-run recovers it.
- **Generation carry across a replace.** A replaced host re-acquires its predecessor's live leases at the same generation. That
  rests on the two never running at once: Terraform's default destroy-before-create for `hcloud_server.web` (no
  `create_before_destroy`, pinned by `web-hosts-generic.test.sh` C8 with the name round-trip and the five key regexes), plus
  Hetzner's per-project unique server names and per-network unique private IPs. A replace does not change the placement id (when the
  replaced host's first ci-deploy verifies its key; `SOLEUR_HOST_ID` does change); it leaves a gap. The cloud-init first-boot container has no usable id: it runs with an empty `-e SOLEUR_HOST_KEY=` (round-2 CTO ruling
  Q3, so a Doppler key cannot reach it) and no `SOLEUR_HOST_ID`. In production its first lease throws and its boot line reads
  `source=unresolved`. That lasts until the host's first ci-deploy writes `web-<n>` again.
- **ADR-143 D5 precondition.** A volume-preserving reprovision must stop the app before the detach (stricter than D5's
  write-quiesce), so the old host's leases are released (tombstoned) rather than carried by a host that is still writing.
- **The gate.** `lb-weight-gate.sh` A.3 checks the roster against the committed `var.web_hosts` default whenever web-2 is being
  pooled: every roster key is a committed key at its committed private IP, and every rotation member is in the roster
  (`SOLEUR_WEB_HOSTS`, derived by `lb-weight-gate-with-marker.sh` from `variables.tf`). It does not run on the weight-0 standby
  branch, and it checks configuration, not which key a running host actually wrote (that is the deploy and boot lines).
- **Transition cost.** On the first rollout, a worktree whose lease outlived the old container's SIGTERM drain stays live under
  `hetzner-<id>` for up to 240 s: the router closes its socket with 4014 (`owner-unresolved`) and the acquire is refused, then a
  generation-bumped takeover follows. A revert deletes the `owner-is-self` guard along with the key, so on a revert the same
  lease, live under `web-<n>` (a roster key at this host's own IP), is proxied to this host's own address until it expires (up
  to 240 s). Leases the drain released are unaffected.

Rejected options are recorded in
[decision-challenges.md](../../../project/specs/archive/20261120-012010-feat-one-shot-12910-host-roster-lease-id/decision-challenges.md).

## Addendum — 2026-11-19 (#12931): the GA load balancer is gated off on the new Cloudflare account

The 2026-11-08 addendum above records web-2 serving at pool weight 1 behind `cloudflare_load_balancer.app`. That state does not survive the 2026-11-18 move of the `soleur.ai` zone to the Soleur Cloudflare account (ADR-329): the new account has no Load Balancing subscription, so the load balancer, its pool, its monitor and `cloudflare_notification_policy.web_lb_health` are count-gated by `var.cf_load_balancing_enabled` (default `false`), their old-account state entries are forgotten by the migration, and `cf-lb-overlay.yml` refuses while the flag is false. `app.soleur.ai` is served from its plain proxied A record, so every request and every Inngest step call lands on web-1; web-2 serves no public traffic and holds only the tunnel connector (ADR-304). `var.web2_lb_weight` and the serve/drain arms are dormant, not deleted. Re-enabling is an operator money decision, tracked by #12983. The flag is locked to `false` by a `variables.tf` validation, so turning it on is a reviewed PR that deletes that validation; when it happens the pool is re-created in the new account and the §(c) gate chain and the 2026-11-08 operational rules apply again from a fresh create.

## Addendum — 2026-11-29 (#12983): the GA load balancer is back in the configuration, drained

This addendum supersedes the default in the 2026-11-08 addendum and the gating in the 2026-11-19 one; neither body is changed.

- **Flag.** `cf_load_balancing_enabled` defaults to true and its validation is deleted. The pool, monitor, policy and load
  balancer are counted, so their plan addresses end in `[0]`; the graders name those, and parity rows in
  `test-cf-lb-overlay-gate.sh` derive that from the `count` lines of `cloudflare-lb.tf`. Creation is by dispatch only
  (`ga-overlay`, then `ga-pool-update mode=drain` for the policy).
- **`web2_lb_weight` defaults to 0.** The 2026-11-08 rule is "the Terraform default follows live". Terraform has created no
  pool on the Soleur account (live state unverified until the pre-dispatch listing), and the first one is created drained,
  so the default that follows live is 0. This is not the option rejected on 2026-11-08 (default 0 against a live weight of
  1): after the create, tree and pool agree at 0, and an untargeted apply fails safe as to web-2's weight. It is not safe
  otherwise: before the dispatch it would create the four addresses outside every grader, so the rule for any
  local full-root run is to read its plan first and stop on them (runbook "Pre-step for any local full-root run"). A serve ends with a PR that sets the default back to 1; until that PR lands, drift proposes `1 -> 0`.
- **Weight 0 is not a wall (CTO ruling D1, 2026-11-29).** Cloudflare documents weight 0 as no pool traffic. Three paths are
  not documented for it, all unverified: zero-downtime failover retries one request on 521, 522, 523, 525 or 526 to "another
  healthy endpoint in the pool" without mentioning weight; a pool whose only healthy origin is the weight-0 one (web-1 down,
  web-2 healthy); and an all-unhealthy or cold pool, which falls back (B1) to this same pool. So no record claims that every request lands on web-1; a request on web-2 can leave a sole-copy workspace there.
  web-2 stays a weight-0 origin. Exposure starts at the dispatch, not at the merge. The controls are a `new-sessions-paused`
  window from before the create until one web-1 release has been sampled with no web-2 answer, and a disable of the load
  balancer otherwise. One release is weak evidence, and a sustained web-1 outage stays a residual: that page means disable
  the load balancer.
- **`ga-overlay` is not create-only.** This supersedes the 2026-11-01 addendum's "the `ga-overlay` gate keeps create-only
  semantics" and the 2026-11-08 "(it is create-only: it cannot drain a live pool)" as to create-only: it also admits a pool
  update beside the load balancer's own create. It still cannot drain a live pool.
- **Create shape.** `cf_lb_gate_ga` grades the whole shape the plan leaves behind, whichever verb carries it: exactly one
  monitor, one pool and one load balancer; exactly 2 origins bound by name to the plan-resolved addresses at weights
  `{web-1:1, web-2:0}`; the reviewed https monitor; session affinity `none`; both pool references resolving to the one
  graded pool. The shape is closed (D2): after-state equality, the configuration references, and a pin of the exact HCL text,
  because the plan JSON cannot show a foreign literal beside the pool id. A partial apply can be re-dispatched, including a pool update beside the load balancer create when web-2 came
  back on a new address. An update of a pool that already serves stays with `ga-pool-update`.
- **Two endpoints.** The purchase covers 2. A third origin or a second pool is refused, and so are the three staging arms.

## Addendum — 2026-12-02 (#13366, PR #13387): the DSAR export source follows the live lease

The self-serve DSAR export (`apps/web-platform/server/dsar-export.ts`) used to read workspace files from
`<WORKTREE_ROOT>/<id>` on whichever web host ran the export job. Under this ADR's host-local worktrees
that copy may be absent (a host that never held the lease, or one redeployed since) or stale (an older
copy left on a host that no longer holds the lease), and the export then held no workspace files, or an
older copy, without saying so (#13366).

CTO ruling Q3 and R-retry of 2026-12-02, narrowed by the CLO ruling of the same date on co-members:

- **The subject's own files only (CLO).** A worktree id is the user id (`resolveWorktreeId`), so the
  subject's saved state is the namespace `refs/soleur/worktrees/<subject id>/heads/*`. The export fetches
  that namespace only (`exportFetchRefspec` in `server/git-data-client.ts`), so no co-member ref or object
  reaches the export host, and the materializer refuses any ref outside it. The local working copy is one
  directory per workspace, shared by every member who ran a session on that host, so it is read only when
  no lease row names another worktree and the workspace has no other member. The manifest records
  `co_member_worktrees_excluded` (distinct co-member worktree ids among the lease rows; `null` when the
  lease read failed); no co-member id appears in any archive path or file name.
- **Local copy only under the live lease.** Within that rule, the export reads the local working copy only
  when this host holds the subject's live (non-tombstoned) lease.
- **Otherwise the git-data store.** It fetches the subject's tips, rescue heads included, from the shared
  git-data store into a temp dir `<WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` (mode 0700, removed
  in a `finally`, by a stale-dir reaper that runs every 15 min with a 1 h 45 min max age, so no temp dir
  outlives 2 h, and on account deletion), dedupes by tree, and runs it through the same enumerate and
  redaction pipeline. The manifest records `workspace_source`; a store-built export records
  `uncommitted_changes_not_included`. One fetch attempt is bounded at 120 s (`EXPORT_FETCH_TIMEOUT_MS`)
  and is killed by the export job's AbortSignal.
- **Fail, do not truncate.** A transient store failure is retried in the job (3 attempts, jittered, under
  7 minutes in the worst case). After that, or on a non-transient failure, the job fails with
  `workspace_source_unavailable` (no archive, a Sentry event, the failure email). One answer is not a
  failure: when there is no lease row and no local dir and the store says the workspace has no repository,
  nothing was ever saved, and the export completes with `workspace_source: none` and the reason
  `no_saved_workspace`. A missing repository for a workspace that had a lease or a local dir stays
  fail-closed.
- **Store disabled on the export host.** When `GIT_DATA_STORE_ENABLED` is not `true` on the host that runs
  the job (the store is never asked), the export reads the local path if it exists and the workspace has no
  other member; otherwise it completes with `workspace_source: none_store_disabled` and the named skip
  `store_disabled` (no local path) or `shared_with_members` (the shared copy cannot be scoped to the
  subject). A membership read error there fails the job closed. (An earlier draft of this addendum said
  "a store that is `unconfigured`"; the trigger is the per-host flag, not a store state.)
- **The job row is re-read (X6).** Before the upload and before `completed`, the worker re-reads the job;
  the `completed` and `failed` UPDATEs are conditional on `status = 'running'`. A job that left `running`
  (the Art. 17 cascade, or another process's startup orphan reset) is not uploaded, or its uploaded
  bundle is removed, and no email is sent for it.

This is a read edge from the web application to the git-data store, over the same pinned-host-key SSH
transport as replication (ADR-237). Checkpoint refs (`refs/checkpoints/*`) are never pushed: the session-end
push sends only the differing `refs/heads/*` and `refs/tags/*` (`replicateToGitData` in
`server/git-data-replication.ts`), so in-flight checkpoint state is not in a store-built export; that is what
`uncommitted_changes_not_included` states.

**Pending, not authored here:** the worktree-placement amendment (bind a per-generation directory on the
LUKS volume onto the unchanged in-container `WORKTREE_ROOT`, with session transcripts moved alongside, CTO
Q1) is PR-3's deliverable on #13365. Until it lands, the working copy, the session transcripts and the
export temp dir stay in the container writable layer on the unencrypted root disk (encryption-posture row
`web_host.container_writable_layer`). The cross-host erasure of these host-local copies is ADR-338.

## Addendum — 2026-12-07 (#13365): WORKTREE_ROOT and .claude relocated onto LUKS via disjoint per-generation sibling mounts

This addendum settles the placement gap flagged at the end of the 2026-12-02 addendum above and extends the at-rest encryption architecture of [ADR-119](./ADR-119-luks-at-rest-for-the-live-workspaces-volume.md) (live `/workspaces` LUKS volume), [ADR-140](./ADR-140-encryption-posture-as-a-design-time-default.md) (encryption posture as a design-time default), and [ADR-263](./ADR-263-guest-side-fresh-boot-luks-for-web-hosts.md) (guest-side fresh-boot LUKS on web hosts). Delivery was split under CTO ruling `R-PR3-ROLLOUT-ORDER` into host-side infrastructure (PR-3a, #13677, merged at `52b4e70355` and live-verified on both `soleur-web-platform` and `soleur-web-2` in Better Stack across all 8 `WORKTREES_LUKS_CHECK` phases and `WORKTREES_REAP` with 0 failures) followed by in-container enforcement (PR-3b, this change).

- **Disjoint per-generation sibling mounts (`R-PR3-CLAUDE-MOUNT`).** Each deploy generation `<gen>` under `/mnt/data/worktrees/<gen>` on `/dev/mapper/workspaces` exposes two disjoint sibling bind mounts into the container: `<gen>/worktrees:/var/lib/soleur/worktrees` (`WORKTREE_ROOT`) and `<gen>/claude:/home/soleur/.claude`, with `<gen>/claude/projects` pre-created `1001:1001 0700` by the one-shot prep helper container (zero sudoers expansion). Mounting `/home/soleur/.claude` directly (rather than nesting a mount at `.claude/projects`) keeps both directories on the same LUKS device without a rollback conflict for pre-PR-3 images whose writable layer lacked a pre-created `.claude/projects` mountpoint.
- **Pre-stop vs post-stop host `findmnt` gates.** `ci-deploy.sh` runs fail-closed host LUKS verification against `/dev/mapper/workspaces` across seven pre-stop phases (`canary_parent`, `canary_root`, `canary`, `prod_parent`, `prod_root`, `prod`, `prod_pre_stop`) so a missing or detached LUKS mount aborts **before** `docker stop`, preserving the live production container. A final post-stop check (`prod_pre_run`) runs immediately before `docker run`. Because `webhook.service` (`ProtectSystem=strict` + `ReadWritePaths=/mnt/data`) creates stacked mounts in `/proc/self/mountinfo` and `findmnt` prints oldest-first, every gate reads `tail -n 1` to verify the kernel-served top mount layer.
- **Rollback-safe idempotent reaping.** `reap_worktrees_generations` cleans old generations via a one-shot `-u 0` helper constrained to a strict `first-boot|canary-*|prod-*` allowlist: `single <gen>` removes only a failed canary/prod generation on rollback, and `except <prod_gen>` sweeps superseded generations after the new container is confirmed running. The reaper refuses to launch `-u 0` unless `validate_worktree_host_root` passes and `findmnt ... | tail -n 1` confirms `/dev/mapper/workspaces` is mounted, and it preserves any non-generation directories under `/mnt/data/worktrees`.
- **In-container `/internal/readyz` enforcement (`R-PR3-PROD-ENFORCE`).** `apps/web-platform/server/readiness.ts` adds four booleans to `ReadinessResponse["checks"]` — `worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, and `transcripts_writable` — probing raw `WORKTREE_ROOT` (never `workspaceEffectiveRoot()`, so a false `GIT_DATA_STORE_ENABLED` cannot mask an unmounted worktree root), `$HOME/.claude`, and `$HOME/.claude/projects` fresh on every call using `lstatSync` (symlink-rejecting, same `st_dev` as `WORKSPACES_ROOT`) and `O_EXCL` write+unlink probes (guarding `unlinkSync` on `created` against `EEXIST`). Enforcement is unconditional in `NODE_ENV=production`, independent of `GIT_DATA_STORE_ENABLED` (superseding PR-3a `Q6`'s `GIT_DATA_STORE_ENABLED` gate). Compatibility with `web-2` (`workspaces_populated=false`, HTTP 503 with all four LUKS booleans `true`) is preserved: `ci-deploy.sh`'s `worktrees_luks_canary_check` inspects the four booleans directly, and the rate-limited (15 min) `workspaces-luks` / `workspaces-luks-drift` Sentry drift mirror stays silent when all four LUKS checks pass. At boot, `verifyWorkspacesMountOnce` emits a single warn-level `worktrees_luks_probe` log line (`enforced=1|0`, `host`, and all six booleans) to Better Stack via Vector Source 3 (`app_container`).
- **DSAR export temp dir continuity and posture-ledger follow-up.** The DSAR store-fetch temp directory `<raw WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` (`server/dsar-workspace-source.ts`, CLO L7) rides the LUKS `WORKTREE_ROOT` bind mount automatically with zero DSAR code changes. Docs PR-C updates legal disclosures and `encryption-posture-ledger.json` only after production verification confirms `WORKTREES_LUKS_CANARY: ok` and `worktrees_luks_probe enforced=1` (all four booleans `true`, zero `workspaces-luks-drift` Sentry events) on both web hosts.

## Addendum — 2026-12-25 (#14696): the save retries its authorization, and only the last lease handle releases the row

A same-host re-acquire keeps the row and its generation, so two handles in one process can hold the same lease. A handle's
`release()` now frees the row only when no other live handle in the process holds the same workspace, worktree, host and
generation. Before, a session end that finished late could end the lease of a chat reopened meanwhile. A handle whose acquire has not
returned yet is not seen; its next heartbeat takes the row back.

A session-end save whose token mint fails checks its membership again after about 1 s and 4 s, before it takes the worktree chain or
a replication slot (ADR-033, 2026-12-25). When the process ends by SIGTERM or a crash, each save that is still being authorized or
queued, or whose push failed and whose membership re-check is pending, gets its backup-pending marker and page at once. A save that
has begun its store check or push gets none, and neither does a save that starts after the signal, such as those the shutdown's own
drain starts (#14713). A save whose workspace is erased on the same server while it runs, before
it provisions the store, stops there, with no marker or page, and the shutdown skips it too. One that times out in a queue or
fails later writes no marker but still pages. An erasure from before the save started changes nothing.

The held leases, the saves not yet pushed, the marker epochs and the worktree chains are one set per process on `globalThis`,
because the custom server and the Next.js bundle each load their own copy of the modules. The SIGTERM drain
(`releaseAllHeldLeases`) therefore frees the leases of both.

## Addendum — 2026-12-27 (#12870): unsaved work can be counted; its snapshots will be a second kind of ref

ADR-358 decides how work that no save has pushed is counted, and later saved. The count is live for web-1 only. It lists the store
over the replication transport and reads worktrees; it takes no lease and writes no ref.

Two statements above stay true today and will change with later pull requests of #12870:

- `refs/checkpoints/*` is never pushed (addendum of 2026-12-02). Snapshots will use `refs/soleur/worktrees/<id>/flush/` instead, which
  the fence accepts, and a DSAR export will then have to include them.
- Uncommitted work is lost on an unplanned crash (Phase 4b). Snapshots at a deploy will not change that: a crash between two deploys
  can still lose it. What they end is the loss at a *planned* deploy, which this ADR never accepted (#14806).

## Addendum — 2026-12-30 (#14806): a redeploy can carry working copies over

The addendum of 2026-12-07 on reaping changes. ADR-358, "Unsaved copies are carried over a redeploy", has the design. With
`WORKTREE_CARRY_UNSAVED=true`, `except <prod_gen>` runs after the copies that are not proven saved have moved into the new
generation, and it keeps those marked in that deploy. If a mark could not be written, it does not run. If the new container does
not start, the new generation is kept, because it can hold the only copy. While the setting is absent, that addendum stands
unchanged on a host that has never run with `true`.

## Addendum — 2027-01-01 (#15060): helper commit for saves that add a shallow boundary

Appended; no earlier text is edited. Ruled by the CTO agent on 2027-01-01 (rulings D1–D9, C1–C7, E1–E5, G1–G2, G5; CLO L1–L2; CPO P1).

- **Mechanism.** The git-data store is shallow on purpose (ADR-099). When a workspace merges a branch forked below the store's start, a plain push leaves out objects the store never had and is refused (`unresolved delta` / `missing necessary objects`). A save that would add a boundary now first pushes **one** helper commit to `refs/soleur/worktrees/<worktreeId>/carry`, alone, with a temporary shallow file ("the cut") carrying the held store tips, the edges (`rev-list --boundary`), the workspace's own `.git/shallow` boundaries, and on repair up to 100 carried old commits. All boundaries enter through that one ref because git's `receive-pack` stores only the first ref of a push that adds a boundary (also the root cause of #8211's "2+ refs" fault). Today's rescue and leased pushes then run unchanged without a shallow file, and after the `backup-pending` marker clears, the helper ref is deleted with an empty shallow file (a delete from a shallow workspace into a full store fails without one). A linear save that needs no cut runs the exact push subcommand arguments and options of today (with the three `-c push.*` safety overrides prepended by `gitWithPrivateKeyAuth` per ADR-050).
- **Repair, leases, shutdown and slot bound.** Every helper push and delete is forced with a lease read from the newest store listing (heads and tags keep the first listing's leases so a newer store tip is never overwritten); a lease miss on the helper ref is a failed helper, never `store_moved`. Each save has at most one repair (re-listing the store, retrying on lock, or falling back to a single head on turn in `saveState.failedSaves` after other helper failures, with old refs capped at 100 per repair). A save that uses the helper re-enters `unpushedSaves` just before its first helper push and leaves it in one tick with the marker clear; a save marked by `failWaitingSavesForShutdown` never clears its own marker. The bounded worst-case slot hold rises from 1,110 s to 1,410 s.
- **Full stores and store-side readers.** A cut keeps a full-history store full as long as no store ref is moved or removed without keeping its commits reachable; the app meets this via rescue heads. `git-data-refs-assert.sh` does not yet allow `carry`, and weekly gc does not yet remove a stale `shallow.lock`; both live under `apps/web-platform/infra/` and are tracked in #15131 (ruling C7).
- **Rejected alternatives.** Naming store tips only (109 s on the real commits vs the 60 s push limit, growing with repo age); one push per ref adding a boundary (cost scales with refs); `git push --no-thin` (still fails with `missing necessary objects`); retrying with a cut only after refusal (pays a failed upload every time); unshallowing the store (rejected in ADR-099).

## Addendum — 2027-01-01 (#15006): a session start loads the saved work into an existing copy

Until now only a fresh clone read git-data. While `GIT_DATA_STORE_ENABLED` is on, a session start in a valid existing copy now does so too. ADR-358,
"An existing copy is brought up to the saved work", has the design.

- **What it writes in the copy:** `refs/remotes/git-data/*` (the starting member's saved branches; what the store no longer has goes),
  `refs/remotes/origin/*` when more history has to come from GitHub, `refs/soleur/autostash/*` when an earlier merge had parked changes, and, only by a
  fast-forward, the checked-out branch and its files.
- **What it does not touch:** the store. It takes no lease and pushes nothing.
- **The lease comes later, and its holder is read first.** A Concierge session fetches before it asks for the write lease. The other host gives up the lease
  only after its save, except when it shuts down: then it frees all leases at once, while last saves can still run. If another host holds the lease, the session is
  refused before the fetch. Left, and not seen: another host that takes the lease, saves and gives it up within the setup of this session, and a save that still
  runs while its host shuts down (#14713). The next start sees it.
