// Runtime feature flags (ADR-038 v2). Two kinds:
//   ENV (sync, build/deploy-time) for DCE-friendly flags like dev-signin.
//   RUNTIME (async, identity-aware) via Flagsmith with per-role segmentation.
// Env-var fallback mirrors the prd-segment Flagsmith state — see ADR §"Fallback semantics".

import { Flagsmith } from "flagsmith-nodejs";
import { mirrorWarnWithDebounce } from "@/server/observability";
import { LRUCache } from "./lru-cache";

const DEFAULT_FLAGSMITH_API_URL = "https://edge.api.flagsmith.com/api/v1/";
// 200 ms PER ATTEMPT, not a ceiling: the client passes no `retries`, so flagsmith-nodejs keeps its default of 3 retries
// 1 s apart, and one uncached read can take about 3.8 s in the worst case (measured, review perf P2-1). Callers on a request
// path overlap the read with their other work (CTO R3) rather than await it alone, but only the slowest other leg hides it: a
// retry beyond that leg still adds about 1.1 s per timed-out attempt, up to about 3.7 s (accepted residual, CTO R3). The
// retries stay (a single 200 ms timeout would otherwise pin every runtime flag of the segment to its env mirror for
// CACHE_TTL_MS).
const REQUEST_TIMEOUT_SECONDS = 0.2;
const CACHE_TTL_MS = 30_000;

// INVARIANT (enforced by soleur:flag-set-role in PR #2): every FLAG_* env var
// below mirrors the flag's prd-segment Flagsmith state. Editing one side
// without the other breaks the env-var-fallback fidelity story in ADR §"Fallback semantics".
//
// dev-signin stays ENV by design. It pairs with the DCE tripwire
// `apps/web-platform/scripts/assert-dev-signin-eliminated.sh` which fails the
// prd build if "dev-signin", isDevSignInEnabled, or dev-sign-in-panel tokens
// leak into client bundles. Sync getFlag() + `process.env.NODE_ENV !== "development"`
// literals are what SWC/Terser need to eliminate the panel.
//
// team-workspace-invite and byok-delegations are RUNTIME_FLAGS under Flagsmith
// with per-org targeting via per-feature `<flag>-orgs` segments (ADR-043
// §"Per-feature segment scoping"): each org-targetable flag gets its own segment
// whose `EQUAL orgId` conditions are the sole per-org gate for that flag. byok runs
// on `byok-delegations-orgs`; team-workspace-invite runs on `team-workspace-invite-orgs`
// (migrated off the legacy shared `org-targeted` segment, which was retired 2026-05-29
// per #4617). Which segment carries the override is transparent to getRuntimeFlag here.
// FLAG_* env vars remain as the Flagsmith outage fallback (env-fallback mirror).
//
// New flags: if the call-site needs DCE elimination → ENV. Otherwise → RUNTIME.
// See ADR-038 + ADR-043.
const ENV_FLAGS = {
  "dev-signin": "FLAG_DEV_SIGNIN",
} as const;

const RUNTIME_FLAGS = {
  "kb-chat-sidebar": "FLAG_KB_CHAT_SIDEBAR",
  "team-workspace-invite": "FLAG_TEAM_WORKSPACE_INVITE",
  "byok-delegations": "FLAG_BYOK_DELEGATIONS",
  // Gates the interactive LikeC4 C4-model visualizer in the KB viewer
  // (replaces static Mermaid C4 rendering). Per-user rollout via role/segment.
  "c4-visualizer": "FLAG_C4_VISUALIZER",
  // feat-debug-mode-stream — availability flag for the workspace debug
  // stream panel. Read ONLY through `isDebugModeAvailable`. Open to ALL
  // roles during beta (the P0-8 `dev`-cohort hard-gate was retired so users
  // can send harness logs for debugging); this flag remains the kill
  // switch. Note the env fallback `FLAG_DEBUG_MODE=1` is role-blind — on a
  // Flagsmith outage it opens the stream to everyone; emission still also
  // requires the owner-set per-workspace `debug_mode` toggle.
  "debug-mode": "FLAG_DEBUG_MODE",
  // feat-c4-viewer-remove-code-panel-gate-edit — gates ONLY the user-direct
  // C4 edit surface (PUT /api/kb/c4 + the Code panel UI). Default OFF for all
  // roles; user editing is removed pending substrate fixes, re-enabled later by
  // flipping the Flagsmith flag. Does NOT gate view (c4-visualizer) or the
  // Concierge edit tool (also c4-visualizer). Fail-closed: FLAG_C4_EDIT=0 mirror.
  "c4-edit": "FLAG_C4_EDIT",
  // feat-web-app-shortcuts — gates the ⌘K command palette + ? help overlay
  // command layer (apps/web-platform/components/command-palette). Default OFF
  // for all roles; dev-cohort rollout via Flagsmith. Fail-closed: FLAG_COMMAND_PALETTE=0 mirror.
  "command-palette": "FLAG_COMMAND_PALETTE",
  // feat-support-interface — gates the floating support launcher + slide-over
  // support chat (apps/web-platform/components/support). Currently ON for all prd.
  // Whether a sent message gets a LIVE Concierge reply or the canned interface-
  // preview reply is gated SEPARATELY by `support-live` below. Fail-closed:
  // FLAG_SUPPORT=0 mirror.
  support: "FLAG_SUPPORT",
  // feat-wire-concierge-support-chat (ADR-113) — gates the LIVE Concierge backend
  // for the support chat (SSE via POST /api/support, support-scoped skills). Default
  // OFF for all roles: while OFF the bubble shows the canned interface-preview reply
  // (no network). Flip ON only AFTER the Phase-4 product-help corpus + search-root
  // restriction are validated against a deployed env (else the read-only support
  // agent could grep the internal knowledge base). Fail-closed: FLAG_SUPPORT_LIVE=0 mirror.
  "support-live": "FLAG_SUPPORT_LIVE",
  // feat-guided-tour — gates the onboarding tour: spotlight overlay + TourProvider
  // (apps/web-platform/components/tour) and the "Take a tour" launch points. Default
  // OFF for all roles until rollout. Fail-closed: FLAG_GUIDED_TOUR=0 mirror (the
  // env fallback is role-blind, so keep it 0 until the Flagsmith feature is created).
  "guided-tour": "FLAG_GUIDED_TOUR",
  // feat-pluggable-web-agent-engines — gates Codex rollout independently of
  // registry capability, authorization, and qualification checks. Keep the
  // env mirror default-off because it is role-blind during a Flagsmith outage.
  "codex-engine": "FLAG_CODEX_ENGINE",
  // feat-cloud-harness-sandbox-eligibility (ADR-349) — gates OpenCode rollout
  // independently of registry capability, authorization, and qualification
  // checks. Keep the env mirror default-off because it is role-blind during
  // a Flagsmith outage. Fail-closed: FLAG_OPENCODE_ENGINE=0 mirror.
  "opencode-engine": "FLAG_OPENCODE_ENGINE",
  // #4671 / ADR-287 — one flag, five annotate-only things (apps/web-platform/server/untrusted-content.ts):
  // three hooks (the WebFetch scan, and the static notes after `gh` Bash reads and chat-attachment reads, #11076),
  // the label on long-PDF text in prompts, and the label on board write results (#10194). The last two do not need web access.
  // In the leader the document label also selects the shared sanitiser for the chapter text.
  // prd default OFF. Before enabling in prd: the ADR-287 preconditions (addenda 2026-11-08 item 8,
  // 2026-12-27 and 2026-12-28), tracked on #10195, including the PA-8(c) register amendment. Read ONLY through `isUntrustedContentClassifyEnabled`.
  // Fail-closed: FLAG_UNTRUSTED_CONTENT_CLASSIFY=0 mirror.
  "untrusted-content-classify": "FLAG_UNTRUSTED_CONTENT_CLASSIFY",
  // #4671 / ADR-287 — subordinate to the flag above: ALSO rewrites a flagged WebFetch
  // result into the data-only envelope (`updatedToolOutput`). prd default OFF; enabling
  // it is a separate, operator-visible flip after >=7 days of prd telemetry.
  // Fail-closed: FLAG_UNTRUSTED_CONTENT_WRAP=0 mirror.
  "untrusted-content-wrap": "FLAG_UNTRUSTED_CONTENT_WRAP",
  // #9545 / ADR-288 — egress audit rollup collection (the Vector -> app ingest route,
  // apps/web-platform/server/egress-audit-ingest.ts). Dark by default and evaluated PER
  // ORG after the ingest route has authenticated the batch: environment default OFF
  // (kill switch), a Jikigai-owned canary org enabled by a per-org segment override (ruling
  // A); external orgs stay OFF until an operator enables them (after PR2's member read path and
  // the owner notice). Evaluated through server/egress-audit-collection.ts, which three readers
  // share so the per-org identity cannot drift: the ingest module, the egress audit view
  // (which empty state is true) and the Scope Grants card (whether the enable dialog may say
  // hosts are recorded). The member read itself is NOT gated on this flag (history stays readable).
  // Fail-closed: FLAG_EGRESS_AUDIT_COLLECTION=0 mirror.
  "egress-audit-collection": "FLAG_EGRESS_AUDIT_COLLECTION",
  // #10455 (a) / ADR-075 addendum 2026-10-19 — selects the AF_UNIX-deny seccomp artifact for NO-EGRESS
  // agent sessions (egress sessions always stay on the base artifact). Default OFF = today's posture.
  // Read ONLY through `isAgentSandboxUnixDenyEnabled` (via server/resolve-sandbox-unix-deny.ts, which
  // resolves any error or timeout to OFF). The flag is global (anonymous identity; the anonymous identity
  // resolves to the prd segment, so a dev-only flip does nothing). Turning it ON is a
  // production write that waits for a green deploy SDK Bash smoke (tracker #10548). Fail-closed:
  // FLAG_AGENT_SANDBOX_UNIX_DENY=0 mirror.
  "agent-sandbox-unix-deny": "FLAG_AGENT_SANDBOX_UNIX_DENY",
  // #8211 / Vehicle #3 (Ref #14081) — quiet-window kill-switch. ON refuses NEW agent
  // sessions on every web host with a maintenance message (server/quiet-window.ts); a
  // session already running is never touched. Global, never per-org: read ONLY through
  // `readNewAgentSessionsPausedDetailed` with the anonymous identity so a segment override
  // cannot split the fleet. Fail-CLOSED: only an authoritative Flagsmith `paused: false`
  // admits new sessions; missing client (`no-client`), env-mirror fallback (`fallback`),
  // expired-cache fallback (`stale`), or read error (`error`) return `status: "unknown"`,
  // which `newAgentSessionsRefused` refuses. FLAG_NEW_SESSIONS_PAUSED=0 mirror stays
  // registered for `getFeatureFlags` / `flag-set-role` parity.
  "new-sessions-paused": "FLAG_NEW_SESSIONS_PAUSED",
  // #13364 (CTO B-7) — emergency stop for the per-host workspace-tree erasure reconciler
  // (server/workspace-tree-erasure-reconciler.ts). Read every tick with the anonymous identity (fleet-wide,
  // never per-org; 30 s cache). Default OFF = the reconciler runs (on at merge); absent means OFF. ON makes
  // every tick reap, mark and finalize nothing and log paused=1, without a redeploy; the host heartbeat and the
  // read-only age read still run, so a stuck pause is caught by the 20d escalation (R3-2). While ON the L1
  // disclosure (DPD 10.3(k)) is untrue. FLAG_WORKSPACE_TREE_ERASURE_RECONCILER_PAUSED=0 mirror.
  "workspace-tree-erasure-reconciler-paused": "FLAG_WORKSPACE_TREE_ERASURE_RECONCILER_PAUSED",
  // #4672 / ADR-309 — durable action-bound approval requests (gated platform tools held as rows a user decides).
  // Dark by default; read ONLY through server/approval/flag.ts (`isApprovalQueueEnabled`), evaluated once per gate
  // per workspace identity so a cohort can be targeted by a per-workspace segment override. Fail-closed:
  // FLAG_APPROVAL_QUEUE=0 mirror; absent means OFF. Creating and flipping it is an operator step (flag-create).
  "approval-queue": "FLAG_APPROVAL_QUEUE",
  // #14893 — the pull request tool of web conversations (and, from its next phase, the merge tool). Dark by default; read
  // ONLY through server/approval/flag.ts (`readMergeToolFlagDetailed`), per workspace. It works only beside `approval-queue`: every
  // call still needs the Owner's approval. Fail-closed: FLAG_MERGE_TOOL=0 mirror; absent means OFF. Creating the Flagsmith
  // feature and turning it on are operator steps.
  "merge-tool": "FLAG_MERGE_TOOL",
  // #11637 / ADR-311 — credential broker (vend a scoped GitHub credential after a consumed approval). Dark: nothing
  // in PR-1 calls the vend. Read to authorize a vend ONLY through server/credential-broker/flag.ts
  // (`resolveCredentialBrokerFlag`, over `readCredentialBrokerFlagDetailed`), with a per-workspace identity; the bulk
  // snapshot of `getFeatureFlags` also carries its value. Fail-closed: only a Flagsmith `true` (read or cached within
  // CACHE_TTL_MS) turns it on; an env-mirror answer (Flagsmith failed) or a missing Flagsmith client never does, so
  // FLAG_CREDENTIAL_BROKER can never turn the broker on. It can only refuse: at cold dispatch, a read that fell back or
  // failed while the mirror reads 1 (`credentialBrokerEnvMirrorOn`) refuses the session's GitHub credential (CTO R1),
  // unless the internal-test list answers that the workspace is not on it (#13946; ADR-325, amendment of 2026-12-29).
  // Creating the Flagsmith feature is an operator action.
  "credential-broker": "FLAG_CREDENTIAL_BROKER",
  // #13311 / ADR-337 Stage 3 — hosted in-process hybrid knowledge-base semantic search
  // (node:sqlite FTS5 + quantized Xenova/all-MiniLM-L6-v2 ONNX RRF) for /api/kb/search and
  // hosted Command Center Concierge (kb_semantic_search MCP tool). Enabled by default for
  // role-dev and role-prd since 2026-12-08 with FLAG_KB_SEMANTIC_SEARCH=1 fallback mirror;
  // flag remains available as an operational kill switch. Evaluated with active-workspace organizationId.
  "kb-semantic-search": "FLAG_KB_SEMANTIC_SEARCH",
} as const;

export type EnvFlagName = keyof typeof ENV_FLAGS;
export type RuntimeFlagName = keyof typeof RUNTIME_FLAGS;
export type FlagName = EnvFlagName | RuntimeFlagName;

export type Role = "prd" | "dev";

export type Identity = {
  userId: string | null;
  role: Role;
  orgId: string | null;
  // Additive fields for the dashboard chrome server-render (Phase 6,
  // perf-dashboard-section-load-latency): email comes free from
  // userData.user.email; subscriptionStatus rides the widened users select.
  // ANON_IDENTITY keeps literal null for both (no widening of the anon shape).
  email: string | null;
  subscriptionStatus: string | null;
};

export const ANON_IDENTITY: Identity = {
  userId: null,
  role: "prd",
  orgId: null,
  email: null,
  subscriptionStatus: null,
};

function envIsOn(name: string): boolean {
  return process.env[name] === "1";
}

// Sync. Kept separate from getRuntimeFlag because dev-signin's call sites
// rely on `process.env.NODE_ENV !== "development"` literals for DCE in
// production bundles (see components/auth/dev-sign-in-panel.tsx). Routing
// through async Flagsmith would weaken that.
export function getFlag(name: EnvFlagName): boolean {
  return envIsOn(ENV_FLAGS[name]);
}

/**
 * #11637 (review R-C, CTO R1): the credential-broker flag's env mirror reads on, by this module's own name mapping and parse.
 * Never an authority to turn the broker on (`readCredentialBrokerFlagDetailed`); server/credential-broker/flag.ts consults it
 * only after an unreadable read, and only to refuse.
 */
export function credentialBrokerEnvMirrorOn(): boolean {
  return envIsOn(RUNTIME_FLAGS["credential-broker"]);
}

let _client: Flagsmith | null = null;

/** #11637 CTO R2: whether a Flagsmith client is configured (`FLAGSMITH_ENVIRONMENT_KEY` set). Reports nothing. */
export function flagsmithClientConfigured(): boolean {
  return client() !== null;
}

function client(): Flagsmith | null {
  if (_client) return _client;
  const key = process.env.FLAGSMITH_ENVIRONMENT_KEY;
  if (!key) return null;
  _client = new Flagsmith({
    environmentKey: key,
    apiUrl: process.env.FLAGSMITH_API_URL ?? DEFAULT_FLAGSMITH_API_URL,
    enableLocalEvaluation: false,
    requestTimeoutSeconds: REQUEST_TIMEOUT_SECONDS,
  });
  return _client;
}

type RuntimeSnapshot = Record<RuntimeFlagName, boolean>;

const CACHE_MAX_ENTRIES = parseInt(process.env.FLAGSMITH_CACHE_MAX_ENTRIES || "1000");
// Shorter negative-cache TTL for fallback snapshots (5s vs 30s CACHE_TTL_MS):
// stays 100% fail-closed per CTO Fork T1 while recovering quickly after a brief
// Flagsmith edge blip without hammering Flagsmith on every request.
const FALLBACK_CACHE_TTL_MS = 5_000;
let _roleCache = new LRUCache<string, RuntimeSnapshot>(CACHE_MAX_ENTRIES, CACHE_TTL_MS);
const _inFlightSnapshots = new Map<string, Promise<RuntimeSnapshot>>();

// Snapshots built from the env mirror because the Flagsmith fetch failed. A WeakSet, not a
// field, so the snapshot shape every consumer reads is unchanged. `readNewAgentSessionsPausedDetailed`
// uses it to tell "Flagsmith answered authoritatively" from "Flagsmith did not answer".
const _fallbackSnapshots = new WeakSet<RuntimeSnapshot>();

function runtimeEnvFallback(): RuntimeSnapshot {
  const out = {} as RuntimeSnapshot;
  for (const [name, envVar] of Object.entries(RUNTIME_FLAGS) as [RuntimeFlagName, string][]) {
    out[name] = envIsOn(envVar);
  }
  _fallbackSnapshots.add(out);
  return out;
}

async function fetchRuntimeFlagsFromFlagsmith(
  role: Role,
  orgId: string | null,
): Promise<RuntimeSnapshot | null> {
  const c = client();
  if (!c) return null;
  try {
    const identifier = orgId ? `org:${orgId}:${role}` : `role:${role}`;
    const traits: Record<string, string> = { role, ...(orgId ? { orgId } : {}) };
    const flags = await c.getIdentityFlags(identifier, traits, true);
    const out = {} as RuntimeSnapshot;
    for (const name of Object.keys(RUNTIME_FLAGS) as RuntimeFlagName[]) {
      out[name] = flags.isFeatureEnabled(name);
    }
    return out;
  } catch (err) {
    // The page degrades gracefully via runtimeEnvFallback() below — this is a
    // recovered path, not a user-facing failure. Report at WARNING level and
    // debounce per-segment so a Flagsmith edge slowdown cannot burst Sentry.
    // (The error-level, undebounced burst fired `auth-callback-no-code-burst`,
    // whose filters were empty 2026-05-17..06-02 so it matched every issue
    // (#4781); Sentry ID
    // ac2d712121d94ad9ab154a16f6178fa7 / #4571.) Dedup key is the snapshot
    // cache key shape (role:orgId), never a userId — in-process, never emitted.
    mirrorWarnWithDebounce(
      err,
      {
        feature: "feature-flags",
        op: "flagsmith.getIdentityFlags",
        extra: { role, orgId },
      },
      `${role}:${orgId ?? "__anon__"}`,
      "flagsmith:getidentityflags-timeout",
    );
    return null;
  }
}

async function getRuntimeSnapshot(role: Role, orgId: string | null): Promise<RuntimeSnapshot> {
  const cacheKey = `${role}:${orgId ?? "__anon__"}`;
  const hit = _roleCache.get(cacheKey);
  if (hit) return hit;
  // Single-flight coalescing: concurrent callers on cache expiry share one
  // Flagsmith fetch so bursts cannot stampede Flagsmith or let an older timed-out
  // fallback overwrite a fresher authoritative entry.
  const pending = _inFlightSnapshots.get(cacheKey);
  if (pending) return pending;
  const fetchPromise = (async () => {
    const fetched = await fetchRuntimeFlagsFromFlagsmith(role, orgId);
    const flags = fetched ?? runtimeEnvFallback();
    _roleCache.set(cacheKey, flags, fetched ? CACHE_TTL_MS : FALLBACK_CACHE_TTL_MS);
    return flags;
  })().finally(() => {
    if (_inFlightSnapshots.get(cacheKey) === fetchPromise) {
      _inFlightSnapshots.delete(cacheKey);
    }
  });
  _inFlightSnapshots.set(cacheKey, fetchPromise);
  return fetchPromise;
}

export async function getRuntimeFlag(
  name: RuntimeFlagName,
  identity: Identity,
): Promise<boolean> {
  return (await getRuntimeSnapshot(identity.role, identity.orgId))[name];
}

export async function getFeatureFlags(
  identity: Identity,
): Promise<Record<FlagName, boolean>> {
  const runtime = await getRuntimeSnapshot(identity.role, identity.orgId);
  const envFlags = {} as Record<EnvFlagName, boolean>;
  for (const [name, envVar] of Object.entries(ENV_FLAGS) as [EnvFlagName, string][]) {
    envFlags[name] = envIsOn(envVar);
  }
  return { ...envFlags, ...runtime };
}

export async function isTeamWorkspaceInviteEnabled(orgId: string, identity: Identity): Promise<boolean> {
  if (!orgId) return false;
  return getRuntimeFlag("team-workspace-invite", identity);
}

export async function isByokDelegationsEnabled(orgId: string | null | undefined, identity: Identity): Promise<boolean> {
  if (!orgId) return false;
  return getRuntimeFlag("byok-delegations", identity);
}

/**
 * Engine rollout mapping. A null entry means the reviewed engine is always
 * available once registry capability checks pass; a runtime flag keeps an
 * engine dark until its qualification and cohort gates are complete. Engines
 * are deliberately fail-closed until they are registered here.
 */
const ENGINE_ROLLOUT_FLAGS: Readonly<Record<string, RuntimeFlagName | null>> = {
  "claude-code": null,
  codex: "codex-engine",
  opencode: "opencode-engine",
};

export async function isEngineRolloutEnabled(
  engineId: string,
  orgId: string | null | undefined,
  identity: Identity,
): Promise<boolean> {
  const rolloutFlag = ENGINE_ROLLOUT_FLAGS[engineId];
  if (rolloutFlag === undefined) return false;
  if (rolloutFlag === null) return true;
  if (!orgId || identity.orgId !== orgId) return false;
  return getRuntimeFlag(rolloutFlag, identity);
}

/**
 * feat-pluggable-web-agent-engines — internal Codex rollout gate.
 *
 * A workspace is required so anonymous or unbound requests cannot enter the
 * rollout cohort. Dispatch still must resolve the persisted binding through
 * the engine registry; this flag only controls cohort exposure.
 */
export async function isCodexEngineEnabled(
  orgId: string | null | undefined,
  identity: Identity,
): Promise<boolean> {
  return isEngineRolloutEnabled("codex", orgId, identity);
}

// #14182: `isOpencodeEngineEnabled` deleted — zero callers (grep-proven);
// the opencode cohort gate is the route resolver + factory `enabled` opt in
// opencode-web-runtime.ts. Reintroduce with a real caller when dispatch wires.

/**
 * feat-debug-mode-stream — availability of the harness instruction stream for
 * `identity`. Open to ALL roles during beta so users can capture and send
 * harness logs for debugging; the `debug-mode` flag is the sole cohort gate
 * and remains the kill switch.
 *
 * The original P0-8 `role !== "dev"` hard-gate is retired: the stream stays a
 * scoped exception to the #2138 raw-tool-input invariant, but every frame is
 * redacted/probe-gated at the emit boundary (server/debug-event.ts) and
 * emission additionally requires the owner-set per-workspace `debug_mode`
 * toggle — neither control is role-dependent. The Flagsmith identity still
 * carries the real role so the flag can be re-segmented if beta needs a
 * partial rollback.
 */
export async function isDebugModeAvailable(identity: Identity): Promise<boolean> {
  return getRuntimeFlag("debug-mode", identity);
}

/**
 * #4671 / ADR-287 — classify + annotate WebFetch results. Resolve with the session's REAL identity. The same flag also
 * gates the notes and labels listed at `"untrusted-content-classify"` above: turning the scorer off removes those too.
 */
export async function isUntrustedContentClassifyEnabled(identity: Identity): Promise<boolean> {
  return getRuntimeFlag("untrusted-content-classify", identity);
}

/** #4671 / ADR-287 — rewrite flagged WebFetch results into the data-only envelope. Subordinate to classify. */
export async function isUntrustedContentWrapEnabled(identity: Identity): Promise<boolean> {
  return getRuntimeFlag("untrusted-content-wrap", identity);
}

/** #10455 (a) — AF_UNIX-deny seccomp artifact for no-egress sessions. Global flag: resolve with the anonymous identity. */
export async function isAgentSandboxUnixDenyEnabled(identity: Identity = ANON_IDENTITY): Promise<boolean> {
  return getRuntimeFlag("agent-sandbox-unix-deny", identity);
}

/** #13311 / ADR-337 Stage 3 — hosted hybrid KB semantic search (/api/kb/search + Command Center Concierge). */
export async function isKbSemanticSearchEnabled(identity: Identity): Promise<boolean> {
  return getRuntimeFlag("kb-semantic-search", identity);
}

/**
 * The same read as `getRuntimeFlag`, plus whether Flagsmith ANSWERED. `fellBack` is true when the value came from the
 * container's env mirror because a configured Flagsmith client failed to answer (a cold one-shot process hits a 200 ms
 * timeout routinely). With no `FLAGSMITH_ENVIRONMENT_KEY` configured the env mirror IS the authority, so `fellBack` is
 * false: nothing was supposed to answer. A caller that must not act on a mirror value reads `fellBack`, not `value`.
 */
export async function readRuntimeFlagDetailed(
  name: RuntimeFlagName,
  identity: Identity,
): Promise<{ value: boolean; fellBack: boolean }> {
  const snap = await getRuntimeSnapshot(identity.role, identity.orgId);
  return { value: snap[name], fellBack: client() !== null && _fallbackSnapshots.has(snap) };
}

/**
 * #10455 (b) — the same read as `isAgentSandboxUnixDenyEnabled`, plus whether Flagsmith ANSWERED (see
 * `readRuntimeFlagDetailed`). The runtime Bash synthetic's resolver CLI reports `unresolved` on `fellBack` instead of
 * testing the wrong artifact.
 *
 * `fellBack` here is BROADER than in `readRuntimeFlagDetailed`: it is also true when no Flagsmith client is configured
 * (there `readRuntimeFlagDetailed` reports false). The resolver CLI exists to test the artifact actually in use, and an
 * env mirror with no Flagsmith behind it is not that artifact, so "nothing was supposed to answer" still means unresolved.
 */
export async function readAgentSandboxUnixDenyDetailed(
  identity: Identity = ANON_IDENTITY,
): Promise<{ value: boolean; fellBack: boolean }> {
  const r = await readRuntimeFlagDetailed("agent-sandbox-unix-deny", identity);
  // Unlike the audit view, the resolver CLI also treats "no Flagsmith key" as unresolved (the env mirror is not the artifact in use).
  return client() === null ? { value: r.value, fellBack: true } : r;
}

/**
 * #11637 — the credential-broker flag read, plus whether Flagsmith ANSWERED. Same shape as
 * `readAgentSandboxUnixDenyDetailed`: `fellBack` is also true when no Flagsmith client is configured, because the env
 * mirror is never an authority for the broker. Called ONLY by server/credential-broker/flag.ts, which treats any
 * `fellBack: true` answer as off.
 */
export async function readCredentialBrokerFlagDetailed(
  identity: Identity,
): Promise<{ value: boolean; fellBack: boolean }> {
  const r = await readRuntimeFlagDetailed("credential-broker", identity);
  return client() === null ? { value: r.value, fellBack: true } : r;
}

/** Reason `readNewAgentSessionsPausedDetailed` could not produce an authoritative Flagsmith answer. */
export type NewAgentSessionsPausedUnknownReason =
  | "no-client"
  | "fallback"
  | "stale"
  | "error";

/** Discriminated quiet-window pause flag read (Vehicle #3, Ref #14081). */
export type NewAgentSessionsPausedRead =
  | { readonly status: "authoritative"; readonly paused: boolean }
  | { readonly status: "unknown"; readonly reason: NewAgentSessionsPausedUnknownReason };

let _hadAuthoritativePausedRead = false;

/**
 * #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
 * discriminated fail-closed read of the global quiet-window kill-switch
 * (`new-sessions-paused`, anonymous `role:prd` identity).
 *
 * Mirrors `readCredentialBrokerFlagDetailed` / `readAgentSandboxUnixDenyDetailed`:
 *   - `no-client`: `FLAGSMITH_ENVIRONMENT_KEY` is not configured (env mirror never authorizes).
 *   - `authoritative`: Flagsmith answered within `CACHE_TTL_MS` (30 s).
 *   - `fallback`: cold-start Flagsmith failure (no prior authoritative read in this process).
 *   - `stale`: Flagsmith failed after a prior authoritative read expired out of the 30 s cache.
 *   - `error`: unexpected throw during client setup or snapshot evaluation.
 *
 * No 10-minute stale hold and no env-mirror fail-open bypass.
 */
export async function readNewAgentSessionsPausedDetailed(): Promise<NewAgentSessionsPausedRead> {
  try {
    if (client() === null) {
      return { status: "unknown", reason: "no-client" };
    }
    const snap = await getRuntimeSnapshot(ANON_IDENTITY.role, ANON_IDENTITY.orgId);
    if (!_fallbackSnapshots.has(snap)) {
      _hadAuthoritativePausedRead = true;
      return {
        status: "authoritative",
        paused: snap["new-sessions-paused"] === true,
      };
    }
    return {
      status: "unknown",
      reason: _hadAuthoritativePausedRead ? "stale" : "fallback",
    };
  } catch (err) {
    mirrorWarnWithDebounce(
      err,
      {
        feature: "feature-flags",
        op: "readNewAgentSessionsPausedDetailed",
        extra: { role: ANON_IDENTITY.role, orgId: ANON_IDENTITY.orgId },
      },
      `${ANON_IDENTITY.role}:__anon__:new-sessions-paused`,
      "flagsmith:new-sessions-paused-error",
    );
    return { status: "unknown", reason: "error" };
  }
}

export function __resetFeatureFlagsForTests(): void {
  _client = null;
  _hadAuthoritativePausedRead = false;
  _inFlightSnapshots.clear();
  const maxEntries = parseInt(process.env.FLAGSMITH_CACHE_MAX_ENTRIES || "1000");
  _roleCache = new LRUCache<string, RuntimeSnapshot>(maxEntries, CACHE_TTL_MS);
}

const OPENCODE_OPENROUTER_BYOK_ENV_VAR = "FLAG_OPENCODE_OPENROUTER_BYOK" as const;

/**
 * #14404 Stage-2 PR C (W16): fail-closed, org-scoped rollout gate for OpenRouter
 * customer-BYOK hosted OpenCode enablement. Default OFF (returns false unless
 * orgId is provided, FLAG_OPENCODE_OPENROUTER_BYOK=1 is armed, Flagsmith answered
 * authoritatively without falling back, and opencode-engine is enabled for that org).
 */
export async function isOpencodeOpenRouterByokEnabled(
  orgId: string | null = null,
  identity: Omit<Identity, "orgId"> = ANON_IDENTITY,
): Promise<boolean> {
  if (!orgId || !envIsOn(OPENCODE_OPENROUTER_BYOK_ENV_VAR)) {
    return false;
  }
  const snap = await getRuntimeSnapshot(identity.role, orgId);
  if (_fallbackSnapshots.has(snap)) {
    return false;
  }
  return snap["opencode-engine"] === true;
}
