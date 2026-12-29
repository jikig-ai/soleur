---
component: web-platform
updated: 2026-12-22
primary_location: apps/web-platform/
dependencies: [skills, agents, knowledge-base]
---

# Web Platform

The Soleur Command Center: a Next.js 16 web app that hosts the chat router (`/soleur:go`), the KB Concierge sidebar, and the Claude Agent SDK runners that execute Soleur skills and agents on behalf of signed-in users.

## Purpose

Give founders a browser-based surface for the same Company-as-a-Service workflows the CLI plugin provides, without a local Claude Code install.

## Responsibilities

- Authenticate users and isolate per-user workspaces (Supabase auth + RLS)
- Run agent sessions server-side through the Claude Agent SDK with sandboxing and approval gates
- Render the knowledge base, including C4 diagrams, from the connected GitHub repository
- Serve internal cron/Inngest endpoints and observability (Sentry)

## Key Interfaces

- `app/` — Next.js App Router pages and API routes (`app/api`, `app/internal`)
- `server/` — agent runner, engine adapters, sandbox config, account lifecycle (server-only; guarded by the client/server import boundary in `server/README.md`)
- `components/` — React UI, including the Button primitive family (`components/ui/README.md`)
- `lib/` — shared client/server helpers (feature flags, Inngest, auth, C4 embed)
- `supabase/` — migrations and RLS policies

### Hosted OpenCode

- `server/opencode-route-config.ts` is the default-deny provider/model/billing eligibility chokepoint (including the Stage-1 PR B synthetic `opencode-openrouter-byok` `UNVERIFIED` route); a route row or flag flip alone does not authorize customer production use.
- `server/opencode-model-config.ts` provides the non-secret constrained atomic versioned `opencode.json` writer (mode `0600`, realpath containment, canonical SHA-256 digest, synthetic broker-plugin integrity schema), and `server/opencode-broker-decoy.ts` provides the deterministic network-free PR B validation decoy port (zero `validateToken` fallback; sibling-container `soleur-opencode-broker` lands in Stage-2 PR C).
- The OpenCode launcher, derived sandbox deny census (split from legacy Claude injection via `LEGACY_EXCLUDED_SERVICE_ENV_VARS` in `server/agent-auth-env-vars.ts`), exact-host egress evidence, settings eligibility enumeration, and route-decision events are the shared provider-onboarding interfaces. `server/opencode-credential-provider.ts` is custody/synthetic comparison evidence only (not a production credential-delivery path); production provider enablement uses broker-only validation and decryption over the reviewed `opencode.broker.v1` sibling-container boundary with `api_key_versions` custody and placeholder-only delivery to OpenCode.
- The engine is flag-off and synthetic-only. Provider additions reuse these reviewed interfaces and the generic Connected Services `PROVIDER_CONFIG` write path (with pure-leaf `rolloutHidden` / `CONNECTED_SERVICES_UI_PROVIDERS` fail-closed hiding while flag-off, keeping 13 visible cards per CTO T46) rather than parallel custody, network-control, or observability subsystems. See [ADR-349](../../engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md).

## Dependencies

- **Internal**: [skills](skills.md), [agents](agents.md), [knowledge-base](knowledge-base.md)
- **External**: Next.js, Supabase, Claude Agent SDK, Inngest, Sentry, Doppler, GitHub App

## Related Files

- `apps/web-platform/README.md` — requirements and local development
- `apps/web-platform/AGENTS.md` — app-scoped agent rules

## See Also

- [Skills](./skills.md)
- [Agents](./agents.md)
- [Knowledge Base](./knowledge-base.md)
