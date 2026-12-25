import type { ScopedMutator } from "swr";
import type { SWRConfiguration } from "swr";
import { throwIfSignedOut } from "@/lib/auth/revocation-bounce";

/**
 * Global SWR configuration for the dashboard client-data cache (ADR-067).
 *
 * The cache is **in-memory / session-only** — SWR's default Map provider, NO
 * localStorage/sessionStorage/persistent provider (CPO condition C1). It holds
 * data the user already has access to; the single load-bearing safeguard is
 * that it is CLEARED on sign-out and workspace switch so one (user, workspace)
 * never sees another's cached content (FR4, brand-survival threshold =
 * single-user incident). See `clearSwrCache` below and its two call sites:
 * `components/auth/use-sign-out.ts` (GAP A / C2) and
 * `components/dashboard/org-switcher-container.tsx` (GAP B).
 *
 * `revalidateOnReconnect: false` is deliberate (GAP B): a workspace switch does
 * a hard navigation through an offline-park window; reconnect-revalidation in
 * that window could write workspace-A keys after the user committed to
 * workspace B. We revalidate on focus (cheap, scoped to the mounted view) but
 * never on reconnect for content keys.
 */
export const swrConfig: SWRConfiguration = {
  revalidateOnFocus: true,
  revalidateOnReconnect: false,
  // Coalesce duplicate requests for the same key fired within this window
  // (e.g. Dashboard + Inbox both keying `/api/inbox/emails` — free dedup).
  dedupingInterval: 2000,
  // Bound error retries (#9178): the raw-fetch predecessors issued ONE
  // attempt per mount/focus — SWR's unbounded backoff would keep retrying a
  // persistently-failing endpoint for the life of the mount, multiplying
  // both request traffic and the per-attempt silent-fallback Sentry mirrors
  // during an outage. 3 keeps modest resilience while bounding the blast.
  errorRetryCount: 3,
};

/**
 * Clear the entire in-memory SWR cache without triggering revalidation.
 *
 * `mutate(() => true, undefined, { revalidate: false })` matches every key
 * (the `() => true` filter), sets each to `undefined`, and suppresses the
 * background refetch SWR would otherwise schedule. Awaiting it guarantees the
 * cache is empty BEFORE the caller navigates, closing the cross-principal leak
 * window (a soft `router.push` would otherwise let the module-singleton cache
 * survive into the next principal's first paint).
 *
 * Pass the `mutate` from `useSWRConfig()` — the bound, cache-scoped mutator.
 */
export async function clearSwrCache(mutate: ScopedMutator): Promise<void> {
  await mutate(() => true, undefined, { revalidate: false });
}

/**
 * Typed cache-key builders (TR4 / FR5).
 *
 * Keys are tuples `[endpoint, ...params]` so a view with filters caches each
 * distinct filter state under its own key without collisions (e.g. Inbox
 * active vs archived). Co-locating them here keeps the convention consistent
 * and lets the Dashboard share a key with Inbox for `/api/inbox/emails` (free
 * dedup). A `null`/`undefined` key short-circuits the fetch (SWR convention),
 * used to gate a request until a precondition (e.g. a contextPath) is known.
 */
export const swrKeys = {
  // Unified severity-ranked inbox (feat-severity-ranked-inbox #6007). The
  // surface + the nav badge share this key so one request feeds both (free
  // dedup) and they can never disagree. (The former `inboxEmails` key was
  // removed once both consumers migrated here — no remaining consumer.)
  inbox: (status: string) => ["/api/inbox", status] as const,
  kbTree: () => ["/api/kb/tree"] as const,
  chatThreadInfo: (contextPath: string | null) =>
    contextPath ? (["/api/chat/thread-info", contextPath] as const) : null,
  dashboardToday: () => ["/api/dashboard/today"] as const,
  workspaceActiveRepo: () => ["/api/workspace/active-repo"] as const,
  // Not an HTTP endpoint — the fetcher runs a Supabase count query. Key is a
  // plain sentinel (no URL shape) so it can't be mistaken for a route.
  dashboardOrphanCount: () => ["dashboard:orphan-conversation-count"] as const,
  // Onboarding users-row read (PostgREST transport, no URL shape — sentinel
  // like orphanCount). Shared because dashboard/page.tsx AND tour-provider
  // both instantiate useOnboarding at every mount (#9180 review).
  onboardingState: () => ["onboarding:state"] as const,
  // Nav-badge count of conversations needing founder attention/decision, scoped
  // to the active workspace's repo (matches the dashboard list scope). Keyed on
  // (repoUrl, workspaceId) so it re-counts on workspace switch and gates until
  // the active repo resolves. Supabase count query — no URL shape.
  dashboardConversationAttention: (repoUrl: string, workspaceId: string) =>
    ["dashboard:conversation-attention-count", repoUrl, workspaceId] as const,
  routinesList: () => ["/api/dashboard/routines"] as const,
  // Mount-fetch contract (#9178): every mount-time /api/* GET on the dashboard
  // shell keys here so SWR's per-key in-flight coalescing dedupes across
  // consumers — a raw fetch() GET on the mount path is a defect (the census
  // guard test/dashboard-mount-fetch-dedup.test.tsx enforces this).
  listMemberships: () => ["/api/workspace/list-memberships"] as const,
  byokEffectiveStatus: () => ["/api/byok/effective-status"] as const,
  pendingInvites: () => ["/api/workspace/pending-invites"] as const,
  teamNames: () => ["/api/team-names"] as const,
  // LeaderLoopStatus cost poll — keyed per messageId; the URL embeds the id so
  // jsonFetcher works (cf. crmContactDetail convention above).
  todayCost: (messageId: string) =>
    [`/api/dashboard/today/${encodeURIComponent(messageId)}/cost`] as const,
  // Foundation-card completion stat — keyed "dashboard"-scoped, deliberately
  // NOT kbTree() (richer payload + distinct error mapping, see page.tsx).
  dashboardFoundationStatus: () =>
    ["/api/dashboard/foundation-status", "dashboard"] as const,
  releasesList: () => ["/api/dashboard/releases"] as const,
  // The board's fetcher negotiates `Accept: text/event-stream` (progressive
  // delta frames, lib/workstream-feed.ts); other consumers — the nav badge's
  // jsonFetcher — get the unchanged bulk JSON. Both resolve `{issues, board}`
  // so one shared entry feeds every reader.
  workstreamIssues: () => ["/api/workstream/issues"] as const,
  /** Picker options (labels/assignees/milestones) for the edit-fields drawer —
   *  fetched lazily (key gated to null until an editor opens). */
  workstreamIssueOptions: () => ["/api/workstream/issues/options"] as const,
  // Read-only beta-CRM surfaces (feat-beta-crm-ui #6172). The first tuple
  // element is the fetch URL (jsonFetcher reads key[0]); the detail key embeds
  // the id in the URL so each contact caches distinctly. A null id gates the
  // fetch (SWR convention) until a contact is selected.
  crmContacts: () => ["/api/crm/contacts"] as const,
  crmContactDetail: (id: string | null) =>
    id ? ([`/api/crm/contacts/${encodeURIComponent(id)}`] as const) : null,
  crmFunnel: () => ["/api/crm/funnel"] as const,
  conversations: (filters: {
    statusFilter?: string;
    domainFilter?: string;
    archiveFilter?: string;
    limit?: number;
  }) => ["conversations", filters] as const,
} as const;

/**
 * Default JSON fetcher for HTTP `useSWR` keys. Throws on non-2xx so SWR routes
 * the response into `error` (powering the stale-failure retry bar) rather than
 * caching an error body as data. The first tuple element is always the URL.
 */
export async function jsonFetcher<T = unknown>(
  key: readonly [string, ...unknown[]] | string,
): Promise<T> {
  const url = Array.isArray(key) ? key[0] : key;
  const res = await fetch(url);
  throwIfSignedOut(res);
  if (!res.ok) {
    throw new Error(`Request failed: ${res.status} ${url}`);
  }
  return (await res.json()) as T;
}
