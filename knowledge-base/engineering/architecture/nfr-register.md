# Non-Functional Requirements Register

Tracks NFRs across the Soleur platform with per-container and per-link applicability. Each NFR maps to specific C4 containers and relationships, with evidence of enforcement at each point.

**Last updated:** 2026-12-02

## Status Legend

| Status | Meaning |
|--------|---------|
| Implemented | Fully in place and enforced |
| Partial | Some coverage but gaps remain |
| Not Implemented | Not yet addressed |
| N/A | Not applicable at current scale |

**System-level rollup rule:** Not Implemented > Partial > Implemented. N/A rows are excluded from rollup. An NFR where all containers are N/A has system-level N/A.

## Container & Link Inventory

Source of truth: `knowledge-base/engineering/architecture/diagrams/c4-model.md` (12 containers, 6 external systems, 19 relationships).

### Container Classification

| Container | Type | C4 ID | Description |
|-----------|------|-------|-------------|
| Dashboard | Runtime | `dashboard` | React, Next.js conversation UI |
| API Routes | Runtime | `api` | Next.js API REST endpoints |
| Auth Module | Runtime (lifecycle shared with Dashboard/API Routes) | `auth` | Supabase Auth JWT and OAuth |
| Agent Runtime | Runtime | `claude` | Claude Code agent orchestration |
| Skill Loader | Runtime (lifecycle shared with Agent Runtime) | `skillloader` | Plugin discovery for skills and agents |
| Hook Engine | Runtime | `hooks` | PreToolUse syntactic guards |
| Skills | Passive | `skills` | 102 workflow skills (Markdown SKILL.md) |
| Agents | Passive | `agents` | 68 domain agents (Markdown definitions) |
| Knowledge Base | Passive | `kb` | Conventions, learnings, ADRs, specs (Markdown + YAML) |
| Supabase PostgreSQL | Infrastructure | `supabase` | Users, BYOK-encrypted API keys, sessions |
| Cloudflare Tunnel | Infrastructure | `tunnel` | Zero-trust inbound access (cloudflared) |
| Compute | Infrastructure | `hetzner` | Hetzner Cloud Docker host |

### Link Classification

| Link | Type | Protocol |
|------|------|----------|
| Founder -> Dashboard | Network | HTTPS |
| Dashboard -> API Routes | Network | HTTPS |
| API Routes -> Agent Runtime | Network | WebSocket |
| API Routes -> Supabase | Network | HTTPS |
| API Routes -> Stripe | Network | HTTPS |
| Agent Runtime -> Supabase | Network | HTTPS |
| Agent Runtime -> Anthropic | Network | HTTPS |
| Agent Runtime -> GitHub | Network | HTTPS/SSH |
| Auth Module -> Supabase | Network | HTTPS |
| Cloudflare Tunnel -> API Routes | Network | HTTPS |
| Doppler -> Agent Runtime | Network | CLI |
| Dashboard -> Plausible | Network | JS snippet |
| Agent Runtime -> Skill Loader | Internal | File I/O |
| Skill Loader -> Skills | Internal | Directory scan |
| Skill Loader -> Agents | Internal | Recursive scan |
| Hook Engine -> Agent Runtime | Internal | Event hook |
| Skills -> Knowledge Base | Internal | File I/O |
| Agents -> Knowledge Base | Internal | File I/O |
| Compute -> Agent Runtime | Infrastructure | Docker |

### NFR Scope Classification

| Scope | Description | Rows to Include |
|-------|-------------|-----------------|
| Container-scoped | Applies to individual containers | Container rows only |
| Link-scoped | Applies to relationships between containers | Link rows only |
| Both | Applies to containers and links | Both container and link rows |

---

## Observability

### NFR-001: Logging

**Category:** Observability | **Scope:** Container | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Partial | console.log | Next.js client/server console logging; no structured format |
| API Routes | Partial | console.log | Next.js API route logging; no structured format |
| Agent Runtime | Partial | Docker logs | Container stdout/stderr captured via `docker logs` |
| Hook Engine | Partial | stderr | Guard scripts write to stderr on block |
| Supabase PostgreSQL | Implemented | Supabase Dashboard | Built-in query and auth logs |
| Compute | Partial | Docker logs | `docker logs` available on host; no centralized aggregation |

### NFR-002: System-Level Monitoring

**Category:** Observability | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No system metrics collection |
| API Routes | Not Implemented | — | No system metrics collection |
| Agent Runtime | Not Implemented | — | No system metrics collection |
| Supabase PostgreSQL | Partial | Supabase Dashboard | Built-in database usage metrics |
| Compute | Partial | Hetzner Console + disk-monitor.sh | Hetzner console metrics + disk usage alerts at 80%/95% via Discord (#1409) |

### NFR-003: Service-Level Monitoring

**Category:** Observability | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No health dashboards or uptime monitoring |
| API Routes | Not Implemented | — | No uptime monitoring |
| Agent Runtime | Not Implemented | — | No service health tracking |
| Supabase PostgreSQL | Implemented | Supabase Dashboard | Built-in service health monitoring |
| Inngest session pool (durable backend) | Implemented | `scheduled-inngest-health.yml` pool-utilization probe (#5562, metric corrected #5563) | External 15-min Management-API read of `pg_stat_activity`, counting ONLY inngest-attributable client backends (not infra baseline); alerts at ~80% of inngest's worst-case TOTAL footprint (`INNGEST_CLIENT_CAP` = P × per-pool cap 5 ≤ 20; `--postgres-max-open-conns` is per-pool, #6258/ADR-105) as a leading indicator BEFORE `EMAXCONNSESSION`, and classifies the cliff as `pool_exhausted` (alert, excluded from auto-restart). Capacity/utilization monitor, not just up/down. |

### NFR-004: Process-Level Monitoring

**Category:** Observability | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No process metrics |
| API Routes | Not Implemented | — | No process metrics |
| Agent Runtime | Not Implemented | — | No process metrics; Docker restart provides basic recovery |
| Compute | Partial | Docker | `restart: unless-stopped` provides basic process recovery |

### NFR-005: Telemetry Dashboards

**Category:** Observability | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | Plausible Analytics | Page views, referrers, device data via JS snippet |
| API Routes | Not Implemented | — | No API telemetry dashboards |
| Agent Runtime | Not Implemented | — | No agent session telemetry |

### NFR-006: Distributed Tracing

**Category:** Observability | **Scope:** Link | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard -> API Routes | Not Implemented | — | No trace context propagation |
| API Routes -> Agent Runtime | Not Implemented | — | No WebSocket trace context |
| Agent Runtime -> Anthropic | Not Implemented | — | No trace headers to external API |
| Agent Runtime -> Supabase | Not Implemented | — | No trace headers to database |
| Agent Runtime -> GitHub | Not Implemented | — | No trace headers to GitHub |

### NFR-006b: Overlay Change Events

**Category:** Observability | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No deployment event correlation with metrics |
| API Routes | Not Implemented | — | No deployment event correlation |
| Agent Runtime | Not Implemented | — | GitHub Releases track versions but no performance correlation |

### NFR-033: Unified Logging Format

**Category:** Observability | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | Next.js default console output format |
| API Routes | Not Implemented | — | Next.js default console output format |
| Agent Runtime | Not Implemented | — | Unstructured stdout/stderr |
| Hook Engine | Not Implemented | — | Ad-hoc stderr messages |

### NFR-044: Dynamic Logging Configuration

**Category:** Observability | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No runtime log level control |
| API Routes | Not Implemented | — | No runtime log level control |
| Agent Runtime | Not Implemented | — | No runtime log level control |

---

## Resilience

### NFR-007: Circuit Breaker

**Category:** Resilience | **Scope:** Link | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Agent Runtime -> Anthropic | Not Implemented | — | Failures propagate directly to agent session |
| Agent Runtime -> Supabase | Not Implemented | — | No fallback for database errors |
| API Routes -> Supabase | Not Implemented | — | No fallback for database errors |
| API Routes -> Stripe | Not Implemented | — | No fallback for payment failures |
| Agent Runtime -> GitHub | Not Implemented | — | No fallback for git operations |

### NFR-008: Low Latency

**Category:** Resilience | **Scope:** Link | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Founder -> Dashboard | Implemented | Cloudflare CDN | Static assets cached at edge |
| Dashboard -> API Routes | Implemented | Cloudflare Tunnel | Low-latency internal routing |
| API Routes -> Agent Runtime | Partial | WebSocket | Real-time streaming; latency depends on Anthropic response time |
| Cloudflare Tunnel -> API Routes | Implemented | cloudflared | Local tunnel, minimal added latency |

### NFR-009: High Throughput

**Category:** Resilience | **Scope:** Container | **System-Level Status:** N/A

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| API Routes | N/A | — | Single-founder usage; not a current constraint |
| Agent Runtime | N/A | — | Per-user sessions provide natural sharding |
| Compute | N/A | — | Single VPS sufficient for current scale |

### NFR-010: Linear Horizontal Scalability

**Category:** Resilience | **Scope:** Container | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | Next.js, Docker | Stateless; supports multiple instances |
| API Routes | Partial | Next.js, Docker | Stateless but WebSocket sessions are per-instance |
| Agent Runtime | Partial | Docker | Containerized; natural per-user sharding; no load balancer |
| Compute | Partial | Hetzner Cloud | Can add VPS instances; no orchestrator configured |

### NFR-045: API Backwards Compatibility

**Category:** Resilience | **Scope:** Link | **System-Level Status:** N/A

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard -> API Routes | N/A | — | Internal API with single consumer |
| API Routes -> Agent Runtime | N/A | — | Internal WebSocket protocol |

---

## Testing

### NFR-011: Automated Functional Testability

**Category:** Testing | **Scope:** Container | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | Bun test | Web platform test suite |
| API Routes | Implemented | Bun test | API endpoint tests |
| Agent Runtime | Implemented | Bun test, Lefthook | 964+ plugin tests; pre-commit hooks enforce |
| Hook Engine | Implemented | Bun test | Hook behavior tests |
| Skills | Implemented | Bun test | Component count validation tests |

### NFR-012: Automated Performance Testability

**Category:** Testing | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No load testing |
| API Routes | Not Implemented | — | No API performance benchmarks |
| Agent Runtime | Not Implemented | — | Performance-oracle agent provides advisory; no automated benchmarks |

### NFR-013: Synthetic Monitoring

**Category:** Testing | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | Plausible tracks real users; no synthetic probes |
| API Routes | Not Implemented | — | No synthetic endpoint monitoring |

### NFR-037: FOSS Compatibility Scanning

**Category:** Testing | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | npm dependencies not license-scanned |
| Agent Runtime | Not Implemented | — | Plugin dependencies not license-scanned |

### NFR-046: Automated Failure Injection Testing

**Category:** Testing | **Scope:** Both | **System-Level Status:** N/A

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | N/A | — | Single-instance scale; chaos engineering not applicable |
| API Routes | N/A | — | Single-instance scale; chaos engineering not applicable |
| Agent Runtime | N/A | — | Single-instance scale; chaos engineering not applicable |
| Dashboard -> API Routes | N/A | — | No fault injection infrastructure |
| API Routes -> Agent Runtime | N/A | — | No fault injection infrastructure |
| Agent Runtime -> Anthropic | N/A | — | No fault injection infrastructure |

---

## Configuration & Delivery

### NFR-014: Externalized Environment Configuration

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | Doppler | Secrets injected via `doppler run` |
| API Routes | Implemented | Doppler | Shared environment with Dashboard |
| Agent Runtime | Implemented | Doppler | `doppler run` for all secrets (ADR-007) |
| Supabase PostgreSQL | Implemented | Supabase Dashboard | Configuration via dashboard; no local .env |

### NFR-015: Documentation of Internal Services

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | Knowledge Base, Git | Component docs, ADRs, specs |
| API Routes | Implemented | Knowledge Base, Git | API documented in specs |
| Agent Runtime | Implemented | Knowledge Base | 20 ADRs, 120+ learnings, constitution.md |
| Skills | Implemented | SKILL.md | Each skill self-documents via SKILL.md |
| Agents | Implemented | Agent .md | Each agent self-documents via markdown definition |
| Knowledge Base | Implemented | Git | Architecture decisions, conventions, specs, plans |

### NFR-016: Continuous Automated Delivery

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | GitHub Actions | Push-to-deploy via Cloudflare Tunnel webhook |
| API Routes | Implemented | GitHub Actions | Shared deployment with Dashboard |
| Agent Runtime | Implemented | GitHub Actions | ci-deploy.sh handles Docker build and health checks |
| Skills | Implemented | Git, semver labels | Version bumped by CI on merge (ADR-017) |

### NFR-017: Graceful Shutdown

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Partial | Docker | SIGTERM with 10s grace; no in-flight request draining |
| API Routes | Partial | Docker | SIGTERM with 10s grace; WebSocket connections dropped |
| Agent Runtime | Partial | Docker | SIGTERM with 10s grace; active agent sessions terminated |

### NFR-018: Canary Upgrade

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | Single-instance deployment; rollback via previous Docker tag |
| API Routes | Not Implemented | — | Shared deployment with Dashboard |
| Agent Runtime | Not Implemented | — | Single-instance; no canary strategy |

### NFR-032: Automatic Rollback on KPI Alert

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No KPI-based rollback triggers |
| API Routes | Not Implemented | — | No error rate monitoring for rollback |
| Agent Runtime | Not Implemented | — | No deployment health scoring |

### NFR-034: Stable Dependency Versioning

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | package-lock.json | Lockfile committed; pinned dependency versions (ADR-191) |
| API Routes | Implemented | package-lock.json | Shared lockfile with Dashboard |
| Agent Runtime | Implemented | package-lock.json | Plugin lockfile committed |
| Egress Injector (iron-proxy image) | Partial | `iron-proxy-image-pin.test.ts`, `iron-proxy-image-mirror.yml` | Image index pinned by digest in `apps/web-platform/infra/iron-proxy-image.provenance.md`; mirror into GHCR and zot owed by an operator-approved run; bus factor 1 accepted for dark adoption only (`knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`, #11637) |

### NFR-035: Semantic Versioning

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Agent Runtime | Implemented | GitHub Actions | semver labels -> git tags -> GitHub Releases (ADR-017) |
| Skills | Implemented | GitHub Actions | Version derived from plugin release tags |

### NFR-036: Immutable Releases

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | GHCR | Docker image tagged with SHA and version |
| Agent Runtime | Implemented | GHCR | Docker image tagged with SHA and version |
| Skills | Implemented | GitHub Releases | Release artifacts immutable once published |

### NFR-043: Rolling Update Deployment

**Category:** Configuration & Delivery | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | Single instance; replaced atomically |
| API Routes | Not Implemented | — | Shared deployment with Dashboard |
| Agent Runtime | Not Implemented | — | Single instance; no rolling strategy |

---

## Scaling & Recovery

### NFR-019: Auto-Scaling

**Category:** Scaling & Recovery | **Scope:** Container | **System-Level Status:** Adopting (ADR-068; horizontal multi-host lands 3.D, realized at Phase-3 GA cutover — soak-gated)

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Adopting | ADR-068 | Per-user host-sticky routing (ADR-068 D0 `worktree_id`) retires the ADR-027 replicas=1 invariant; process-local state now host-affine. Horizontal 2-host scale-out lands 3.D; realized at GA cutover (soak-gated, AC11) |
| API Routes | Adopting | ADR-068 | Per-user host-sticky routing retires the replicas=1 invariant; realized at GA cutover (soak-gated, AC11) |
| Agent Runtime | Adopting | ADR-068 | Per-user worktree lease + host-sticky routing; realized at GA cutover (soak-gated, AC11) |
| Compute | N/A | — | No orchestrator for auto-scaling (fixed 2-host user-sticky topology, not elastic auto-scale) |

### NFR-020: Auto-Healing

**Category:** Scaling & Recovery | **Scope:** Container | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Partial | Docker | `restart: unless-stopped`; no health check recovery |
| API Routes | Partial | Docker | `restart: unless-stopped` |
| Agent Runtime | Partial | Docker | `restart: unless-stopped` |
| Supabase PostgreSQL | Implemented | Supabase | Managed service with automatic recovery |

### NFR-021: Readiness Endpoint

**Category:** Scaling & Recovery | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No `/ready` endpoint |
| API Routes | Not Implemented | — | No `/ready` endpoint |
| Agent Runtime | Not Implemented | — | ci-deploy.sh health check not exposed as HTTP endpoint |

### NFR-022: Liveness Endpoint

**Category:** Scaling & Recovery | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No `/health` or `/live` endpoint |
| API Routes | Not Implemented | — | No liveness endpoint |
| Agent Runtime | Not Implemented | — | Docker health check relies on process existence |

### NFR-031: Periodic Backup & Recovery

**Category:** Scaling & Recovery | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Supabase PostgreSQL | Partial | Supabase | Daily automatic backups (Pro plan); no tested restore procedure |
| Knowledge Base | Implemented | Git | Full history in Git; recoverable via `git checkout` |
| Compute | Not Implemented | — | No server volume backups on Hetzner |

---

## Security

### NFR-023: Attack Detection and Blocking

**Category:** Security | **Scope:** Both | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | Cloudflare WAF | Managed rulesets for web traffic |
| API Routes | Implemented | Cloudflare WAF | WAF rules on API endpoints |
| Agent Runtime | Implemented | Cloudflare Tunnel | No exposed ports (ADR-008) |
| Founder -> Dashboard | Implemented | Cloudflare WAF | WAF inspects all inbound traffic |
| Cloudflare Tunnel -> API Routes | Implemented | Zero Trust | Tunnel-only access; no exposed ports |

### NFR-024: Attack Prevention

**Category:** Security | **Scope:** Both | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Implemented | Cloudflare | DDoS protection at edge |
| API Routes | Implemented | Cloudflare | DDoS protection |
| Supabase PostgreSQL | Implemented | Supabase RLS | Row-Level Security for data isolation |
| Agent Runtime | Implemented | BYOK | AES-256-GCM with HKDF per-user derivation (ADR-004) |
| Founder -> Dashboard | Implemented | Cloudflare | DDoS + WAF |
| API Routes -> Supabase | Implemented | Supabase RLS | Row-level data isolation |

### NFR-025: Rate Limiting

**Category:** Security | **Scope:** Link | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Founder -> Dashboard | Implemented | Cloudflare | Rate limiting on external traffic |
| Dashboard -> API Routes | Partial | Cloudflare | HTTP rate limiting; no WebSocket rate limiting |
| API Routes -> Agent Runtime | Not Implemented | — | No rate limiting on WebSocket connections |

### NFR-026: Encryption In-Transit

**Category:** Security | **Scope:** Link | **System-Level Status:** Partially Implemented (the Web Host -> Owner Host row is Adopting; the Cloudflare edge to web-host origin link for `app.soleur.ai` is Implemented since 2026-11-07, #10479; the private-network Inngest `sdk_url` poll between the web hosts and the job scheduler is plain HTTP and has no row here, #10538)

> **Amended 2026-12-03 (#12742, PR #13479):** the `sdk_url` poll is no longer private-network plain HTTP. Since the 2026-12-02 `inngest-host-replace` and the 2026-12-03T14:03Z archive of the stale private app rows, the dedicated host polls `https://app.soleur.ai/api/inngest`: public-CA TLS to the Cloudflare edge, then `strict` to the origin (the Cloudflare edge to web-host origin link above). Hop 1 is measured for Inngest v1.45.1 linux amd64 only. The authoritative row is `scripts/encryption-posture-ledger.json`, 'dedicated inngest host -> web-platform app sdk_url poll'.
>
> **Amended 2026-12-04 (#12742, PR #13544):** Inngest v1.53.0 linux amd64 has run on the dedicated host since the 2026-12-04T04:31Z `inngest-host-replace` and has served the leg since the 08:09:31Z `op=resume`; hop 1 was measured for it for the first time at 08:26:35Z to 08:29:57Z (#12742 comments 7406037537 and 7406150498, CLO ruling 7408001826). The measurement came after the replace, not before it, and the ledger row records that ordering. Hop 1 is now measured for v1.45.1 and v1.53.0, both linux amd64.

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Founder -> Dashboard | Implemented | Cloudflare | TLS terminated at Cloudflare edge |
| Cloudflare edge -> web-host origin (`app.soleur.ai`) | Implemented | Cloudflare `strict` + Origin CA certificate | Cloudflare reaches the origin over TLS in `strict` mode, verifying the Origin CA certificate served by the `443:3443` listener (`apps/web-platform/server/origin-tls.ts`, ADR-321): strict written 2026-11-07T23:43:43.865Z (Cloudflare ruleset v7 last_updated), first proven effective 2026-11-07T23:44:39Z (origin-tls-probe --require-tls, first poll); 23:41:54Z was the dispatch, not the start. Measured read-only 2026-11-13 06:50Z: zone SSL mode `strict`; `app.soleur.ai` `strict` through enabled strict Configuration Rules (last match wins) that override the adopted rule then described "Flexible SSL for web platform"; 0 page rules; a public-hostname probe 3/3 HTTP 200 with origin transport TLSv1.3. After the merge-apply of PR #12737 the adopted `set_config` rule in `apps/web-platform/infra/seo-config-rules.tf` (ref dcb85b75, described "Strict SSL for app.soleur.ai (ADR-321, #10479)") is itself `strict`. Not defended: Cloudflare terminates TLS and sees plaintext; port 80 stays open behind the Cloudflare IP allowlist; no Authenticated Origin Pulls. #10479 |
| Dashboard -> API Routes | Implemented | HTTPS | **[Superseded 2026-10-29 (#10479): not HTTPS between Cloudflare and the origin; see the Cloudflare edge row above.]** **[Superseded 2026-11-13 (#10479): since 2026-11-07, TLS (Cloudflare `strict`) between Cloudflare and the origin; see the Cloudflare edge row above.]** Internal HTTPS via Next.js |
| API Routes -> Agent Runtime | Implemented | WebSocket WSS | Encrypted WebSocket protocol |
| API Routes -> Supabase | Implemented | TLS | Supabase requires TLS connections |
| API Routes -> Stripe | Implemented | HTTPS | Stripe SDK enforces HTTPS |
| Agent Runtime -> Supabase | Implemented | TLS | Supabase requires TLS |
| Agent Runtime -> Anthropic | Implemented | HTTPS | Anthropic SDK enforces HTTPS |
| Agent Runtime -> GitHub | Implemented | HTTPS/SSH | Both protocols encrypted |
| Auth Module -> Supabase | Implemented | HTTPS | Supabase Auth client uses HTTPS |
| Cloudflare Tunnel -> API Routes | Implemented | HTTPS | Tunnel uses encrypted connection |
| Doppler -> Agent Runtime | Implemented | HTTPS | Doppler CLI uses HTTPS for secret fetch |
| Dashboard -> Plausible | Implemented | HTTPS | JS snippet loaded via HTTPS |
| Web Host -> Owner Host (proxy) | Adopting | One-way TLS | Host↔host WS relay: long-lived self-signed server cert, client pins our CA (`rejectUnauthorized:true`, ADR-068 §6 amendment). Realized + verified at GA cutover (soak-gated) — status flips to Implemented only after the one-way-TLS channel is verified in prod |

### NFR-027: Encryption At-Rest

**Category:** Security | **Scope:** Container | **System-Level Status:** Partially Implemented (4 of 5 rows Implemented — Supabase PostgreSQL, Agent Runtime, Compute, Container Registry (zot) store volume; `git-data volume` remains Adopting pending the 3.D GA cutover)

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Supabase PostgreSQL | Implemented | Supabase | Database encrypted at rest by default |
| Agent Runtime | Implemented | BYOK | User API keys: AES-256-GCM + HKDF per-user (ADR-004) |
| git-data volume | Adopting | LUKS (cryptsetup) | Fresh LUKS-encrypted git-data volume, guest-side (Doppler-env key at boot, never argv; idempotent `cryptsetup isLuks` guard; mount `/dev/mapper/git-data`). Lands 3.D; realized + verified at GA cutover (soak-gated) — flips to Implemented after LUKS-at-rest verified in prod |
| Compute | Implemented (web-1) | LUKS (cryptsetup) | The **web-1** host's `/mnt/data` workspaces volume runs on the guest-side LUKS mapper `/dev/mapper/workspaces`, backed by the Terraform volume `hcloud_volume.workspaces_luks` (ADR-119, #6588) — the volume resource is a plain block device; the encryption is guest-side, per the `git-data-luks.tf` sharp-edge note. Cutover certified 2026-07-23, re-asserted 2026-07-24 (`workspaces-luks-verify` run 30130277489) and again at merge on 2026-08-02 (run 30749271370 — `device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable`, `workspace_count=8 expected=8`, `/health=200`). That run also re-confirmed **#6808 is still live**: `WARN: WORKSPACES_LUKS_HEARTBEAT_URL absent — heartbeat not pushed`, so the daily monitor pushes nothing and a silent revert (#6812) would go unpaged between dispatches. **Scope is web-1 only:** web-2's workspaces volume is knowingly left plaintext-but-empty pre-flip — a recorded, gate-enforced deviation from #6588's "every `var.web_hosts` member" AC, tracked #6931. The superseded pre-cutover plaintext volume is retained attached-unmounted as the rollback backstop pending a soak blocked on #6808 (ledgered `plaintext-exception`, #6897) **[Superseded 2026-10-08 (#6604):** that volume, web-1's `hcloud_volume.workspaces["web-1"]` (Hetzner `105149570`), was retained from the 2026-07-23 cutover until 2026-10-08, when the wipe dispatch D concluded with `delete_issued=true` — logically zeroed, verified by a full-device direct-IO read-back (`readback=zero` over 21474836480 bytes, 15:41:41Z), and deleted 2026-10-08T15:42:04Z; physical erasure of the underlying media is not attested (`knowledge-base/legal/audits/workspaces-plaintext-destruction-record.md`); "pending a soak blocked on #6808" is as recorded 2026-08-02 — #6808 closed 2026-08-06 and the soak passed 2026-09-24. On the merge of PR #9348, Terraform declares `prevent_destroy` and `delete_protection` on `hcloud_volume.workspaces_luks` (`106443278`, from D's deletion the only copy, no backup or snapshot — #5274, #8625) and `prevent_destroy` on its attachment; the Hetzner-side delete protection is effective after the post-merge SSH-stage apply; and the `plaintext-exception` row is re-scoped to web-2's still-existing instance (#6931).**]** Pointer (2026-10-01, #6931): guest-side fresh-boot LUKS for web-2 is decided in ADR-263; the web-1-only scope above holds until that decision's live conversion of web-2 (#9372) has run and its probe has read `crypto_LUKS` **[Superseded 2026-10-11 (#9372), as to web-2:** the pre-flip scope note above no longer holds. web-2's volume (Hetzner id 107059048) is LUKS-formatted and was opened by the running instance, and the ledger row reads `luks` with `live_verification: available`. That is formatted/opened plus green probes, not a reopen test; web-2 holds no data (ADR-263 addendum 2026-10-11).]** |
| Container Registry (zot) store volume | Implemented | LUKS (cryptsetup) | Guest-side luks2 on the raw `hcloud_volume.registry`, opened as `/dev/mapper/registry` and mounted at `/var/lib/zot`; key `random_password.registry_luks` + `doppler_secret.registry_luks_key` (apparatus: `cloud-init-registry.yml`). Recut 2026-08-10 (run 31437037877). `live_verification: available` since PR #8423 (`SOLEUR_ZOT_DISK` `store_luks=yes`, graded by `scripts/followthroughs/registry-luks-live-8386.sh`); fail-closed launch gate and daily escrow re-test delivered 2026-09-22 (#8408). Does not defend a leaked credential, an app-layer read on the unlocked host, or a compromised zot process. Disclosed: `not-publicly-claimed`. Source of truth, with boot-level evidence: the `hcloud_volume.registry` row of `scripts/encryption-posture-ledger.json` |

### NFR-028: Geo Distribution

**Category:** Security | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Partial | Cloudflare CDN | Static assets cached at edge; SSR single-region |
| API Routes | Not Implemented | — | Single Hetzner EU region |
| Agent Runtime | Not Implemented | — | Single Hetzner EU region |
| Supabase PostgreSQL | Not Implemented | — | Single Supabase region |

### NFR-038: Least Privilege Container Images

**Category:** Security | **Scope:** Container | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Partial | Dockerfile | Node.js base image; not fully hardened |
| Agent Runtime | Partial | Dockerfile | Runs as non-root in some configurations |

### NFR-039: Container Image Security Scanning

**Category:** Security | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Not Implemented | — | No Trivy/Snyk/Grype scanning in CI |
| Agent Runtime | Not Implemented | — | No image vulnerability scanning |

### NFR-040: Data Retention Policy

**Category:** Security | **Scope:** Container | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Supabase PostgreSQL | Not Implemented | — | No automated data lifecycle management |
| Agent Runtime | Not Implemented | — | Session data retained indefinitely |

### NFR-041: Link-Level Access Control

**Category:** Security | **Scope:** Link | **System-Level Status:** Not Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Founder -> Dashboard | Implemented | Cloudflare Zero Trust | Access policies on tunnel |
| Cloudflare Tunnel -> API Routes | Implemented | cloudflared | No exposed ports; tunnel-only access |
| API Routes -> Supabase | Implemented | Supabase RLS | Row-level security policies |
| Agent Runtime -> Supabase | Implemented | Supabase RLS | Service role key scoped by RLS |
| Dashboard -> API Routes | Partial | Session auth | Session-based auth; no network-level ACL |
| API Routes -> Agent Runtime | Partial | WebSocket auth | WebSocket auth; no network-level ACL |

### NFR-047: Certificate Scope Control

**Category:** Security | **Scope:** Link | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Founder -> Dashboard | Implemented | Cloudflare | Per-domain certificates; no wildcards |
| Cloudflare Tunnel -> API Routes | Implemented | Cloudflare | Origin certificates per tunnel |

---

## Data Quality

### NFR-029: Data Freshness

**Category:** Data Quality | **Scope:** Both | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Dashboard | Partial | Supabase real-time | Real-time subscriptions for conversations; no SLA on staleness |
| Agent Runtime | Partial | Supabase | Direct database access; freshness depends on query timing |
| Knowledge Base | Implemented | Git | File-based; always fresh via git pull in worktrees |
| API Routes -> Supabase | Partial | Supabase | No caching layer; queries always hit database |
| Agent Runtime -> Supabase | Partial | Supabase | No caching layer |

### NFR-030: Data Accuracy

**Category:** Data Quality | **Scope:** Both | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| API Routes | Partial | TypeScript | Type-safe data access; no data quality monitoring |
| Agent Runtime | Partial | TypeScript | Type-safe; no anomaly detection |
| Supabase PostgreSQL | Implemented | Supabase RLS | Row-Level Security prevents cross-user data leakage |
| API Routes -> Supabase | Implemented | Supabase RLS | RLS enforces data isolation per query |
| Agent Runtime -> Supabase | Implemented | Supabase RLS | Service role respects RLS policies |

### NFR-042: LLM-Ready Documentation

**Category:** Data Quality | **Scope:** Container | **System-Level Status:** Partial

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Skills | Implemented | SKILL.md | Each skill has structured markdown consumable by Claude |
| Agents | Implemented | Agent .md | Each agent has structured markdown with routing description |
| Knowledge Base | Implemented | Markdown | AGENTS.md, constitution.md loaded every session |
| Dashboard | Partial | — | No llms.txt or structured API documentation for LLM consumption |

### NFR-048: Local Semantic Retrieval & Index Integrity

**Category:** Data Quality | **Scope:** Container | **System-Level Status:** Implemented

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| Knowledge Base | Implemented | `paths.mjs` + `store.mjs` + `kb-semantic-guards.test.sh` | Derived-only `.soleur/cache/kb-semantic/index.sqlite` (`0700`/`0600`, `.soleur/.gitignore` verified, `PRAGMA secure_delete = ON`, SHA256 incremental refresh with `meta.write_gen` cache coherency, ADR-174 + `INDEX.md` parity, ADR-337) |
| Agent Runtime | Implemented | `embedder.mjs` + `search.mjs` + `kb-semantic-cli.mjs` + `kb-semantic-recall.sh` + `hydrate-kb-semantic-deps.sh` + `kb-semantic.test.ts` + `kb-semantic-stage2.test.sh` | Stage 1 offline engine + bench gate proven (zero runtime egress, SHA256-pinned `Xenova/all-MiniLM-L6-v2`, `intraOpNumThreads <= 2`, `maxConcurrent = 1`, `learning-retrieval-metrics-2026-12-01.json`); Stage 2 (`#13310`, PR `#13344`) wired `kb-search --semantic`, `--deps-dir` standalone hydration, and passive phase-boundary recall hooks (`--no-embed-sync`, hosted `ENOENT` silence, fail-loud integrity) |
| API Routes | Implemented (Dark-Launched behind kb-semantic-search) | `apps/web-platform/server/kb-semantic-service.ts` + `lib/kb-semantic/{paths,store,embedder,search}.mjs` + `lib/feature-flags/server.ts` + `Dockerfile` + `kb-semantic-mirror.test.ts` + `kb-semantic-service.test.ts` + `kb-semantic-oom-soak-13311.sh` | Stage 3 (`#13311`, PR `#13450`) dark-launched behind Flagsmith `"kb-semantic-search"` (default OFF): byte-identical 4-file mirror, build-time SHA256-verified weights under `/usr/local/share/soleur/models/`, non-blocking canary probe, `/api/kb/search` hybrid routing + `command_center`-only Concierge `kb_semantic_search`, unconditional Art. 17 prune + reap abort + SIGTERM dispose, debounced Sentry static-code warnings, multi-mount `disk-monitor.sh` + `web-2` twin, and 72h OOM soak follow-through |

### NFR-049: Hosted OpenCode Sibling Broker, Credential Custody, Cap Ledger & Telemetry Isolation

**Category:** Security | **Scope:** Container | **System-Level Status:** Implemented (Dark-Launched behind `FLAG_OPENCODE_OPENROUTER_BYOK=0` / `FLAG_OPENCODE_ENGINE=0`)

| Container/Link | Status | Enforced By | Evidence |
|----------------|--------|-------------|----------|
| OpenCode Engine (sandbox) | Implemented (Dark-Launched) | `apps/web-platform/server/opencode-broker-{contract,client,sidecar,supervisor,plugin}.ts` + `server/opencode-inference-broker.ts` + `server/index.ts` + `Dockerfile` + `server/byok.ts` + `server/opencode-launcher.ts` + `test/opencode-broker-*.test.ts` | Stage-2 PR C (`#14404`, PR `#14403`, CTO T43/T44/T45): sibling `soleur-opencode-broker` (`UID/GID 1002:1002`), sole holder of `OPENCODE_BROKER_ENCRYPTION_KEY` (web container fails closed at boot if present), unconditional `"SBYK"` v1 envelope + canonical tuple AAD, binary UDS `0x01`–`0x08` single-attempt broker, single-level minimal-allowlist bwrap (`OPENCODE_DISABLE_MODELS_FETCH=1`), zero live OpenRouter calls (`$0.00` spend) |
| Web Platform API & Supabase | Implemented (Dark-Launched) | `apps/web-platform/supabase/migrations/207..212_*.sql` + `server/opencode-{canonicalization,credential-lifecycle,residency-policy,cap-ledger,offboarding,ui-copy-projection,telemetry-outbox,telemetry-synthetic-writer}.ts` + `server/customer-authorization.ts` + `components/settings/opencode/*` + `scripts/opencode-telemetry-{deadman,quota-monitor}*.sh` | Topological migrations `207`–`212` (sole `api_key_versions` store with column-level non-ciphertext `service_role` SELECT, default `eu_eligible=false` residency, W42 hash-chained customer authorization grants/receipts, canonical binding provenance v2, micro-USD cap ledger with CFO variance SQL CHECKs, 4-layer offboarding + WORM events with 26-WORM parity, STABLE read-back RPCs, CLO Art. 17(3)(e) legal-hold pause + atomic advisory-locked `anonymise_opencode_all_with_legal_hold_guard` RPC), dark-gated `safe_lifecycle` API & 18-frame BYOK UI (`rolloutEnabled \|\| presence.hasAnyRows`), synchronous `fsync` JSONL outbox (`512 MiB` fail-closed `w17-outbox-v2`), and born-paused `workflow_dispatch`-only deadman/quota monitors |

---

## Summary

System-level statuses derived from per-container rollup using precedence: Not Implemented > Partial > Implemented (N/A excluded).

| Category | Implemented | Partial | Not Implemented | N/A | Total |
|----------|-------------|---------|-----------------|-----|-------|
| Observability | 0 | 1 | 8 | 0 | 9 |
| Resilience | 0 | 2 | 1 | 2 | 5 |
| Testing | 1 | 0 | 3 | 1 | 5 |
| Configuration & Delivery | 5 | 2 | 3 | 0 | 10 |
| Scaling & Recovery | 0 | 1 | 3 | 1 | 5 |
| Security | 5 | 1 | 6 | 0 | 12 |
| Data Quality | 1 | 3 | 0 | 0 | 4 |
| **Total** | **12** | **10** | **24** | **4** | **50** |
