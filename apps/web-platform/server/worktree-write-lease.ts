import { createServiceClient } from "@/lib/supabase/service";
import { reportSilentFallback, warnSilentFallback } from "./observability";
import {
  assertHostIdNotUserId,
  HOST_KEY_RE,
  type HostIdentityBootReport,
} from "./host-identity";
import { loadHostRoster } from "./host-roster";
import { hashUserIdValue } from "./userid-pseudonymize";

/**
 * Thin RPC client over the migration-116 worktree-write-lease functions
 * (`acquire_worktree_lease` / `touch_worktree_lease` / `release_worktree_lease`).
 * Epic #5274 Phase 2, ADR-068 §2. Mirrors concurrency.ts:77-186 for the
 * RPC-call shape (lazy service client, transient retry on acquire,
 * reportSilentFallback on error, never throws).
 *
 * `host_id` is passed in by the caller — a host-STABLE infra identity (the
 * verified `var.web_hosts` key from `resolveHostId()`, #12910; the Hetzner
 * instance id only as a fallback), NEVER the per-container hostname
 * and NEVER an auth.uid(). Resolving that stable source + wiring acquire/touch/
 * release into the write path (SIGTERM-release, ≤50s heartbeat, fail-loud on a
 * touch-0, and the `git push --push-option=lease-gen=<N>` fence wrapper) is
 * PR B; this module provides only the lease primitives.
 */

// worktree_id names a lease row (migration 116 PK `(workspace_id, worktree_id)`),
// a fence sidecar file on the git-data host (`fence/<worktree_id>.gen`), AND a
// git-data ref namespace (`refs/soleur/worktrees/<worktree_id>/…`). So it must be
// an opaque safe token at every boundary that builds a path or ref from it. The
// allowlist mirrors `assertSafeWorkspaceId` (git-data-replication.ts) and the
// host-side shell guard (git-data-pre-receive.sh:92-96) — CWE-22.
const WORKTREE_ID_RE = /^[A-Za-z0-9._-]+$/;

/**
 * Assert `worktreeId` is a safe opaque token before it keys a lease row, names a
 * fence sidecar, or builds a `refs/soleur/worktrees/<id>/…` refspec. Throws
 * (fail-loud) on any unsafe value — defense-in-depth at the app boundary,
 * symmetric to the host-side pre-receive validation. (Epic #5274 Phase 3 D0.)
 */
export function assertSafeWorktreeId(worktreeId: string): void {
  if (
    worktreeId === "" ||
    worktreeId === "." ||
    worktreeId === ".." ||
    worktreeId.includes("/") ||
    !WORKTREE_ID_RE.test(worktreeId)
  ) {
    throw new Error(
      `worktree-write-lease: refusing unsafe worktree_id '${worktreeId}' (must ` +
        `match ${WORKTREE_ID_RE} and not be a dot/slash path — CWE-22).`,
    );
  }
}

/**
 * Resolve the PER-USER worktree id for `userId` (ADR-068 D0 amendment, epic
 * #5274 Phase 3). Under user-sticky routing each user of a workspace gets their
 * OWN worktree → own write-lease → own fence generation stream → own git-data
 * ref namespace. Keying the worktree id off the user's own id gives two users of
 * one workspace two distinct leases (routable to two hosts, ADR-068 G1) while
 * two lineages of the SAME user (legacy agent-runner + cc-dispatcher) share one
 * lease via migration-116's same-host carve-out.
 *
 * `userId` is a UUID, so it satisfies {@link assertSafeWorktreeId} natively; the
 * assertion is still run (fail-loud) so a corrupted/non-UUID id never silently
 * builds a bad ref path. This REPLACES the hardcoded `"primary"` constant — a
 * lingering hardcoded worktree id would re-pin the whole workspace to one host.
 */
export function resolveWorktreeId(userId: string): string {
  assertSafeWorktreeId(userId);
  return userId;
}

/** The lease a host currently holds: its infra `host_id` + the fencing
 *  generation token it presents to the git-data host's pre-receive CAS. */
export interface WorktreeLease {
  hostId: string;
  leaseGeneration: number;
}

/** Liveness window for a read-only holder lookup (session routing). Mirrors the
 *  migration-116/133 lease expiry: a lease whose `heartbeat_at` is older than this
 *  is reclaimable (acquire bumps gen past 240s of silence) and is NOT a live owner —
 *  a `release` tombstones by ageing the heartbeat out, so an expired/tombstoned
 *  row reads as "no live holder" (cold → the placing host acquires).
 *  Raised 120s→240s (Disk-IO write reduction, 2026-07-18) IN LOCKSTEP with the
 *  SQL takeover predicate (migration 133, acquire_worktree_lease) and the 25s→50s
 *  WORKTREE_LEASE_HEARTBEAT_MS below — the TS window and the SQL predicate MUST
 *  move together or a live lease-holder is stolen after only 120s of silence. */
export const LEASE_LIVENESS_WINDOW_MS = 240_000;

/** The LIVE holder of a `(workspaceId, worktreeId)` lease, as read by the session
 *  router to place an inbound session. */
export interface WorktreeLeaseHolder {
  hostId: string;
  leaseGeneration: number;
  heartbeatAt: string;
}

/** Discriminated result of a read-only worktree lease holder lookup (Vehicle #3, Ref #14081). */
export type WorktreeLeaseHolderReadResult =
  | { readonly status: "live"; readonly holder: WorktreeLeaseHolder }
  | { readonly status: "cold" }
  | { readonly status: "error"; readonly reason: "db-error" | "malformed-row" };

const WORKTREE_LEASE_READ_TIMEOUT_MS = 5_000;
const WORKTREE_LEASE_CENSUS_TIMEOUT_MS = 10_000;
// Supabase PostgREST default `max_rows = 1000` (supabase/config.toml): if a census
// response returns >= this count without an exact count proving completeness, fail
// closed to `status: "unknown", reason: "truncated"` rather than under-counting.
const WORKTREE_LEASE_CENSUS_MAX_ROWS = 1_000;
// Strict ISO-8601 date/time prefix so V8's permissive Date.parse("1") never passes.
const ISO_TIMESTAMP_PREFIX_RE = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}/;
const SAFE_UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const FALLBACK_HETZNER_HOST_RE = /^hetzner-[0-9]+$/;
const FALLBACK_MACHINE_HOST_RE = /^machine-[0-9a-f]+$/i;

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/**
 * Strictly parse `lease_generation` (`bigint not null default 1`, mig 116).
 * Rejects JS `Number()` coercion traps (`null`, `""`, `"   "`, `false`, `true`, `[]`,
 * `0`, floats, unsafe integers > `Number.MAX_SAFE_INTEGER`).
 */
function parseLeaseGeneration(raw: unknown): number | null {
  if (typeof raw === "number") {
    return Number.isSafeInteger(raw) && raw >= 1 ? raw : null;
  }
  if (typeof raw === "string") {
    const trimmed = raw.trim();
    if (!/^[1-9][0-9]*$/.test(trimmed)) return null;
    const n = Number(trimmed);
    return Number.isSafeInteger(n) && n >= 1 ? n : null;
  }
  return null;
}

/**
 * Classify a `host_id` for off-box logs (CLO M6): returns the id unchanged ONLY
 * when it matches a closed infra host-id shape (`var.web_hosts` key, `hetzner-<digits>`,
 * `machine-<hex>`, or `dev-local`) and is not UUID-shaped; otherwise returns
 * `"unrecognized"` so anomalous or tenant-like DB values never ship off-box.
 */
export function classifyHostIdForLog(hostId: string): string {
  if (
    hostId.length > 0 &&
    hostId === hostId.trim() &&
    !SAFE_UUID_RE.test(hostId) &&
    (HOST_KEY_RE.test(hostId) ||
      FALLBACK_HETZNER_HOST_RE.test(hostId) ||
      FALLBACK_MACHINE_HOST_RE.test(hostId))
  ) {
    return hostId;
  }
  return "unrecognized";
}

function hashedLeaseExtra(workspaceId: string, worktreeId: string): {
  workspaceIdHash: string;
  worktreeIdHash: string;
} {
  return {
    workspaceIdHash: hashUserIdValue(workspaceId),
    worktreeIdHash: hashUserIdValue(worktreeId),
  };
}

/**
 * Read the CURRENT LIVE holder of the `(workspaceId, worktreeId)` lease.
 *
 * Returns a 3-way discriminated result (`live` | `cold` | `error`):
 *   - `live`: row present with valid fields and heartbeat within {@link LEASE_LIVENESS_WINDOW_MS};
 *   - `cold`: row absent OR tombstoned (`"-infinity"` from `release_worktree_lease`) /
 *     expired (valid ISO heartbeat older than liveness window);
 *   - `error`: DB error, timeout/thrown exception (`db-error`), or malformed `host_id` /
 *     `heartbeat_at` / `lease_generation` (`malformed-row`) — mirrored to Sentry with
 *     hashed identifiers only (CLO M6) so the session router fails closed
 *     (`routing-unavailable`) instead of treating a read fault as a cold local session
 *     (CTO Fork T3).
 */
export async function readWorktreeLeaseHolder(
  workspaceId: string,
  worktreeId: string,
): Promise<WorktreeLeaseHolderReadResult> {
  let data: unknown;
  try {
    const baseQuery = supabase
      .from("worktree_write_lease")
      .select("host_id, lease_generation, heartbeat_at")
      .eq("workspace_id", workspaceId)
      .eq("worktree_id", worktreeId);
    const bounded =
      typeof (baseQuery as { abortSignal?: unknown }).abortSignal === "function"
        ? (baseQuery as { abortSignal: (s: AbortSignal) => typeof baseQuery }).abortSignal(
            AbortSignal.timeout(WORKTREE_LEASE_READ_TIMEOUT_MS),
          )
        : baseQuery;
    const res = await bounded.maybeSingle();
    if (res.error) throw res.error;
    data = res.data;
  } catch (err) {
    reportSilentFallback(err, {
      feature: "worktree_lease",
      op: "readWorktreeLeaseHolder",
      extra: hashedLeaseExtra(workspaceId, worktreeId),
    });
    return { status: "error", reason: "db-error" };
  }
  if (data === null || data === undefined) return { status: "cold" };
  if (!isRecord(data)) {
    reportSilentFallback(
      new Error("worktree_write_lease row payload is not an object in readWorktreeLeaseHolder"),
      {
        feature: "worktree_lease",
        op: "readWorktreeLeaseHolder.malformed-row",
        extra: hashedLeaseExtra(workspaceId, worktreeId),
      },
    );
    return { status: "error", reason: "malformed-row" };
  }
  const rawHostId = data.host_id;
  const hostId =
    typeof rawHostId === "string" && rawHostId.length > 0 && rawHostId === rawHostId.trim()
      ? rawHostId
      : "";
  const leaseGeneration = parseLeaseGeneration(data.lease_generation);
  const heartbeatAt = typeof data.heartbeat_at === "string" ? data.heartbeat_at : "";

  if (!hostId || leaseGeneration === null || !heartbeatAt) {
    reportSilentFallback(
      new Error("worktree_write_lease row failed field validation in readWorktreeLeaseHolder"),
      {
        feature: "worktree_lease",
        op: "readWorktreeLeaseHolder.malformed-row",
        extra: hashedLeaseExtra(workspaceId, worktreeId),
      },
    );
    return { status: "error", reason: "malformed-row" };
  }

  // `release_worktree_lease` (mig 116) tombstones released rows with
  // `heartbeat_at = '-infinity'::timestamptz`, serialized by PostgREST as `"-infinity"`.
  // That is a valid released/cold lease — never a malformed row.
  if (heartbeatAt === "-infinity") {
    return { status: "cold" };
  }

  const heartbeatMs = ISO_TIMESTAMP_PREFIX_RE.test(heartbeatAt)
    ? Date.parse(heartbeatAt)
    : Number.NaN;
  if (Number.isNaN(heartbeatMs)) {
    reportSilentFallback(
      new Error("worktree_write_lease row has invalid heartbeat_at in readWorktreeLeaseHolder"),
      {
        feature: "worktree_lease",
        op: "readWorktreeLeaseHolder.malformed-row",
        extra: hashedLeaseExtra(workspaceId, worktreeId),
      },
    );
    return { status: "error", reason: "malformed-row" };
  }
  if (Date.now() - heartbeatMs > LEASE_LIVENESS_WINDOW_MS) {
    return { status: "cold" }; // expired — no live owner
  }
  return {
    status: "live",
    holder: {
      hostId,
      leaseGeneration,
      heartbeatAt,
    },
  };
}

// Lazy-init: this module may be imported transitively by route files that
// `next build` evaluates with SUPABASE_URL unset. Evaluating
// createServiceClient() at module-eval time would throw there. Mirror
// concurrency.ts:48-58.
type ServiceClient = ReturnType<typeof createServiceClient>;
let _supabase: ServiceClient | null = null;
const supabase = new Proxy({} as ServiceClient, {
  get(_target, prop) {
    _supabase ??= createServiceClient();
    const value = Reflect.get(_supabase, prop);
    return typeof value === "function" ? value.bind(_supabase) : value;
  },
});

/** Transient Postgres error SQLSTATEs that warrant a single retry:
 *  40P01 deadlock_detected, 55P03 lock_not_available. Mirror concurrency.ts:62. */
const TRANSIENT_SQLSTATES = new Set(["40P01", "55P03"]);

function isTransient(err: unknown): boolean {
  const code = (err as { code?: string } | null)?.code;
  return typeof code === "string" && TRANSIENT_SQLSTATES.has(code);
}

function delay(ms: number): Promise<void> {
  return new Promise<void>((r) => setTimeout(r, ms));
}

/**
 * Acquire (or refresh) the write lease for `(workspaceId, worktreeId)` as
 * `hostId`. Returns the held lease on success, or `null` when the lease is held
 * live by ANOTHER host (the caller LOST — it must not write).
 *
 * Fail-closed: a non-transient RPC error is mirrored to Sentry and ALSO maps to
 * `null` — the caller cannot prove it holds the lease, so it must treat the
 * acquire as lost and not write. Bounded jittered retry covers deadlock /
 * lock-timeout on the per-key advisory xact lock. Never throws.
 */
export async function acquireWorktreeLease(
  workspaceId: string,
  worktreeId: string,
  hostId: string,
): Promise<WorktreeLease | null> {
  // The DSAR boundary (host-identity.ts assertHostIdNotUserId): host_id is pure
  // infra identity, never a user id (worktreeId IS the user id, resolveWorktreeId).
  // Fail closed as "lost", never throw; the Sentry message is fixed text, because
  // the guard's own error quotes the offending value, which would be a user id.
  try {
    assertHostIdNotUserId(hostId, worktreeId);
  } catch {
    reportSilentFallback(new Error("worktree lease: host_id failed the not-a-user-id guard"), {
      feature: "worktree_lease",
      op: "acquire.host-id-guard",
      extra: { workspaceIdHash: hashUserIdValue(workspaceId) },
    });
    return null;
  }
  for (let attempt = 0; attempt < 3; attempt++) {
    const { data, error } = await supabase.rpc("acquire_worktree_lease", {
      p_workspace_id: workspaceId,
      p_worktree_id: worktreeId,
      p_host_id: hostId,
    });
    // A clean response with a DEFINED payload: [] = a live lease held by another
    // host (legitimate loss — silent, no Sentry), one row = we hold it. Gate on
    // `data !== null` so an anomalous `{data: null, error: null}` PostgREST
    // response (e.g. an RPC timeout) is NOT mistaken for "lost" and silently
    // swallowed — it falls through to retry, then to the exhaustion mirror below
    // (mirror concurrency.ts:93-128; cq-silent-fallback-must-mirror-to-sentry).
    if (!error && data !== null) {
      const rows = data as { host_id: string; lease_generation: number }[];
      if (rows.length === 0) return null; // a live lease held by another host
      const row = rows[0]!;
      return { hostId: row.host_id, leaseGeneration: Number(row.lease_generation) };
    }
    if (isTransient(error) && attempt < 2) {
      await delay(80 + Math.random() * 40); // 80–120 ms jitter (mirror concurrency)
      continue;
    }
    if (error) {
      reportSilentFallback(error, {
        feature: "worktree_lease",
        op: "acquireWorktreeLease",
        extra: {
          ...hashedLeaseExtra(workspaceId, worktreeId),
          hostId: classifyHostIdForLog(hostId),
          attempt,
        },
      });
      return null; // fail-closed: caller cannot prove it holds → must not write
    }
    // !error && data === null (anomalous): retry while attempts remain.
    if (attempt < 2) {
      await delay(80 + Math.random() * 40);
      continue;
    }
  }
  // Exhausted: 3 transient errors OR 3 anomalous {data:null,error:null} responses.
  // Mirror to Sentry so the fail-close is operator-visible — now REACHABLE via the
  // null-data fall-through above (concurrency.ts:116-128).
  reportSilentFallback(
    new Error("acquireWorktreeLease exhausted 3 retries without data or error"),
    {
      feature: "worktree_lease",
      op: "acquireWorktreeLease",
      extra: {
        ...hashedLeaseExtra(workspaceId, worktreeId),
        hostId: classifyHostIdForLog(hostId),
      },
    },
  );
  return null;
}

/**
 * Heartbeat the held lease. Returns `true` while still held; `false` when the
 * lease was reclaimed (host_id changed, gen bumped, or row gone) — the caller
 * MUST treat `false` as "you no longer hold it", abort the in-flight write, and
 * fail loud (the Sentry `worktree_lease` slug wiring is PR B). The caller passes
 * the gen from its most-recent successful acquire. An RPC error maps to `false`
 * (treated as lost) and is mirrored to Sentry. Never throws.
 */
export async function touchWorktreeLease(
  workspaceId: string,
  worktreeId: string,
  hostId: string,
  leaseGeneration: number,
): Promise<boolean> {
  const { data, error } = await supabase.rpc("touch_worktree_lease", {
    p_workspace_id: workspaceId,
    p_worktree_id: worktreeId,
    p_host_id: hostId,
    p_lease_generation: leaseGeneration,
  });
  if (error) {
    reportSilentFallback(error, {
      feature: "worktree_lease",
      op: "touchWorktreeLease",
      extra: {
        ...hashedLeaseExtra(workspaceId, worktreeId),
        hostId: classifyHostIdForLog(hostId),
        leaseGeneration,
      },
    });
    return false;
  }
  // RPC returns the updated integer row count (0 or 1).
  const updated = typeof data === "number" ? data : Number(data ?? 0);
  return updated > 0;
}

/**
 * Graceful release: tombstone the lease row (release_worktree_lease keeps the row and
 * its generation, migration 116) only if `hostId` AND `leaseGeneration`
 * still match (a reclaimer's row is never stomped — a stale-gen release is a
 * server-side no-op). Best-effort teardown: errors are mirrored to Sentry but
 * not re-thrown. Never throws.
 */
export async function releaseWorktreeLease(
  workspaceId: string,
  worktreeId: string,
  hostId: string,
  leaseGeneration: number,
): Promise<void> {
  try {
    const { error } = await supabase.rpc("release_worktree_lease", {
      p_workspace_id: workspaceId,
      p_worktree_id: worktreeId,
      p_host_id: hostId,
      p_lease_generation: leaseGeneration,
    });
    if (error) {
      reportSilentFallback(error, {
        feature: "worktree_lease",
        op: "releaseWorktreeLease",
        extra: {
          ...hashedLeaseExtra(workspaceId, worktreeId),
          hostId: classifyHostIdForLog(hostId),
          leaseGeneration,
        },
      });
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "worktree_lease",
      op: "releaseWorktreeLease",
      extra: {
        ...hashedLeaseExtra(workspaceId, worktreeId),
        hostId: classifyHostIdForLog(hostId),
        leaseGeneration,
      },
    });
  }
}

// --- Held-lease registry (SIGTERM drain) ------------------------------------
// Process-local record of the leases this host currently holds, so the SIGTERM
// handler can release them before exit (a graceful release lets a surviving host
// reclaim immediately rather than waiting out the 240s heartbeat expiry). Mirrors
// the module-level Map pattern in agent-session-registry.ts, collocated here so
// the lease concern owns its own lifecycle state.

/** A lease currently held by this host. */
export interface HeldWorktreeLease {
  workspaceId: string;
  worktreeId: string;
  hostId: string;
  leaseGeneration: number;
}

// #5817 F3 — the registry is keyed PER-HANDLE (a monotonic token), NOT by
// `(workspaceId, worktreeId)`. Since Phase 3 (ADR-068 D0) `worktreeId` is PER-USER
// (`resolveWorktreeId(userId)`), so a single user's TWO lineages on ONE host
// (legacy agent-runner + cc-dispatcher, or two concurrent cc conversations for the
// same user) share the SAME `(workspaceId, worktreeId)` key and both acquire+hold a
// lease for it via migration-116's same-host carve-out (`where wl.host_id =
// excluded.host_id`, keep gen). (Two DIFFERENT users get distinct worktreeIds →
// distinct leases → routable to distinct hosts — the whole point of D0.)
// Under the old `(workspaceId, worktreeId)` key the second register OVERWROTE the
// first and the first `release()` then DELETED the shared entry out from under the
// still-live second handle — dropping the survivor from the SIGTERM drain. Keying
// per-handle makes coexisting same-workspace handles independent: each release
// removes only its own entry; the drain still covers every live handle.
export type HeldLeaseToken = number;

// Anchored on globalThis via Symbol.for, as in `agent-session-registry.ts` (#14696): the first sync after a repo setup
// runs in the Next.js bundle's copy of this module, chats and SIGTERM in the custom server's. The token counter is
// shared with the map: two counters over one map would hand out the same token twice.
const HELD_LEASES_KEY = Symbol.for("soleur.heldWorktreeLeases");
interface HeldLeasesState {
  leases: Map<HeldLeaseToken, HeldWorktreeLease>;
  seq: number;
}
const heldLeasesGlobals = globalThis as typeof globalThis & { [HELD_LEASES_KEY]?: HeldLeasesState };
const heldLeasesState = (heldLeasesGlobals[HELD_LEASES_KEY] ??= {
  leases: new Map<HeldLeaseToken, HeldWorktreeLease>(),
  seq: 0,
});
const heldLeases = heldLeasesState.leases;

/** Record a held lease (call after a successful acquire). Returns a unique token
 *  the caller passes to {@link unregisterHeldLease} so it removes ONLY its own
 *  entry — never a coexisting same-workspace handle's (F3). */
export function registerHeldLease(lease: HeldWorktreeLease): HeldLeaseToken {
  const token: HeldLeaseToken = ++heldLeasesState.seq;
  heldLeases.set(token, lease);
  return token;
}

/** #13364 — whether THIS host currently holds a live lease on any worktree of
 *  `workspaceId` (the erasure reconciler's live-member guard: never reap a tree a
 *  session here is still writing). Case-insensitive on the id. */
export function holdsWorktreeLeaseFor(workspaceId: string): boolean {
  const id = workspaceId.toLowerCase();
  for (const l of heldLeases.values()) if (l.workspaceId.toLowerCase() === id) return true;
  return false;
}

/** Drop a specific held lease from the registry by its token (call after release /
 *  on loss). No-op if already removed. */
export function unregisterHeldLease(token: HeldLeaseToken): void {
  heldLeases.delete(token);
}

/**
 * Whether another live handle on this host holds the same lease row at the same generation. It cannot see a handle whose
 * acquire has not returned yet: a release in that round trip still frees the row, and the new handle's next heartbeat
 * (at most 50 s later) takes it back.
 */
function holdsSameLease(lease: HeldWorktreeLease): boolean {
  return [...heldLeases.values()].some(
    (l) =>
      l.workspaceId.toLowerCase() === lease.workspaceId.toLowerCase() &&
      l.worktreeId === lease.worktreeId &&
      l.hostId === lease.hostId &&
      l.leaseGeneration === lease.leaseGeneration,
  );
}

/** #5817 F5 — per-release timeout for the SIGTERM drain. Without it, a single
 *  black-holed Postgres connection (release_worktree_lease never returns) could
 *  consume the whole graceful-shutdown budget before `Sentry.flush()` runs. Each
 *  release is raced against this bound; a timed-out lease simply expires at 240s
 *  and a surviving host reclaims it (the fence still guards a late write). */
export const WORKTREE_LEASE_RELEASE_TIMEOUT_MS = 2_000;

/**
 * Release every held lease — the SIGTERM drain step (server/index.ts, after the
 * cc-query drain, before server.close()). Best-effort + BOUNDED: each release is a
 * never-throwing RPC, run concurrently via allSettled AND raced against a
 * per-release timeout (F5) so one black-holed connection can't starve the 8s
 * shutdown budget. Clears the registry up front so a release that races a
 * concurrent acquire doesn't resurrect a stale entry.
 */
export async function releaseAllHeldLeases(): Promise<void> {
  const leases = [...heldLeases.values()];
  heldLeases.clear();
  await Promise.allSettled(
    leases.map((l) => {
      // Race the release against a timeout; the timer is unref'd so it never
      // itself holds the process open past exit.
      let timer: NodeJS.Timeout | undefined;
      const bounded = Promise.race([
        releaseWorktreeLease(
          l.workspaceId,
          l.worktreeId,
          l.hostId,
          l.leaseGeneration,
        ),
        new Promise<void>((resolve) => {
          timer = setTimeout(resolve, WORKTREE_LEASE_RELEASE_TIMEOUT_MS);
          timer.unref?.();
        }),
      ]);
      return bounded.finally(() => {
        if (timer) clearTimeout(timer);
      });
    }),
  );
}

// --- Session-lifetime lease handle (acquire + heartbeat + release) ----------

/** Heartbeat cadence — refresh well inside the 240s lease expiry (migration
 *  116/133). Mirrors the `touchSlot` ≤60s ping in ws-handler.ts. Raised 25s→50s
 *  (Disk-IO write reduction, 2026-07-18) in lockstep with LEASE_LIVENESS_WINDOW_MS
 *  240s so missed-beat tolerance (≈4.8 beats) is unchanged. */
export const WORKTREE_LEASE_HEARTBEAT_MS = 50_000;

/** Consecutive failed touches before declaring the lease lost. >1 so a single
 *  transient Postgres error (which `touchWorktreeLease` maps to `false`, same as
 *  a real reclaim) does not abort a valid session; 2 beats (~100s) stays well
 *  inside the 240s expiry. */
export const MAX_CONSECUTIVE_TOUCH_MISSES = 2;

/** A held lease's lifetime handle: the fencing generation to present on the
 *  git-data push, an idempotent release that stops the heartbeat + frees the
 *  row, and a detach that stops the heartbeat WITHOUT freeing the row. */
export interface WorktreeLeaseHandle {
  leaseGeneration: number;
  release(): Promise<void>;
  /** Stop heartbeating + unregister from the SIGTERM drain, WITHOUT
   *  tombstoning the row. Used by the cc stale-resume close (#9538) and the
   *  auth-failed close (#11086): the
   *  recovery retry's same-host keep-gen acquire needs the row alive, but
   *  the dead handle must not keep beating — `touch_worktree_lease` has
   *  no liveness predicate, so a zombie beat would resurrect the
   *  tombstone every ~50s forever (and keep the row permanently pinned
   *  to this host, blocking cross-host reclaim). */
  detach(): void;
}

/**
 * Acquire a write lease and hold it for the session lifetime: register it for
 * the SIGTERM drain and start a ≤50s heartbeat. Returns `null` when the lease is
 * held live by ANOTHER host — the caller LOST and MUST NOT write (fail-closed).
 *
 * On heartbeat loss the heartbeat stops, the registry entry is dropped, and
 * `onLost` fires exactly once — the caller aborts the in-flight write and fails
 * loud. `release()` is idempotent and is also suppressed once a loss is observed
 * (the row already belongs to the reclaimer; release_worktree_lease would no-op).
 *
 * Loss requires `MAX_CONSECUTIVE_TOUCH_MISSES` CONSECUTIVE failed touches, not
 * one: `touchWorktreeLease` maps a transient Postgres error to the same `false`
 * as a real reclaim, and a single DB blip should not abort an otherwise-valid
 * session. The 240s lease expiry affords ~4.8 missed 50s beats of slack, so two
 * consecutive misses (~100s) still declares a genuine reclaim well inside expiry
 * while tolerating one transient blip. A real reclaim returns `false` every
 * beat, so it still trips; the git-data fence is the ultimate guard against a
 * write by a host that has actually lost the row, so the slack cannot double-write.
 *
 * GATED: callers invoke this ONLY behind `isGitDataStoreEnabled()`. At
 * replicas=1 with the flag off the lease path is entirely inert (ADR-068
 * amendment) — the fence provably never rejects same-host pushes, so a live
 * lease would add a fail-closed Postgres dependency to every turn for zero
 * multi-host benefit (`hr-weigh-every-decision-against-target-user-impact`).
 */
export async function acquireAndHoldWorktreeLease(
  workspaceId: string,
  worktreeId: string,
  hostId: string,
  onLost: () => void,
): Promise<WorktreeLeaseHandle | null> {
  const lease = await acquireWorktreeLease(workspaceId, worktreeId, hostId);
  if (!lease) return null;
  const { leaseGeneration } = lease;
  const leaseRow: HeldWorktreeLease = { workspaceId, worktreeId, hostId, leaseGeneration };
  const heldToken = registerHeldLease(leaseRow);

  // Settled on the FIRST of {release, observed-loss}; both transitions are
  // idempotent and mutually exclusive thereafter.
  let settled = false;
  let consecutiveMisses = 0;
  const heartbeat = setInterval(() => {
    void touchWorktreeLease(
      workspaceId,
      worktreeId,
      hostId,
      leaseGeneration,
    ).then((held) => {
      if (settled) return;
      if (held) {
        consecutiveMisses = 0; // a single good beat clears a transient blip
        return;
      }
      if (++consecutiveMisses < MAX_CONSECUTIVE_TOUCH_MISSES) return;
      settled = true;
      clearInterval(heartbeat);
      unregisterHeldLease(heldToken);
      onLost();
    });
  }, WORKTREE_LEASE_HEARTBEAT_MS);
  // The heartbeat alone must never block process exit (mirror ws-handler:842).
  heartbeat.unref?.();

  return {
    leaseGeneration,
    release: async (): Promise<void> => {
      if (settled) return;
      settled = true;
      clearInterval(heartbeat);
      unregisterHeldLease(heldToken);
      // #14696 — a same-host re-acquire keeps the row and its generation, and a session end that waits for a token retry
      // releases late. Freeing the row now would end the reopened session's live lease; its own release frees it.
      if (holdsSameLease(leaseRow)) return;
      await releaseWorktreeLease(workspaceId, worktreeId, hostId, leaseGeneration);
    },
    detach: (): void => {
      if (settled) return;
      settled = true;
      clearInterval(heartbeat);
      unregisterHeldLease(heldToken);
    },
  };
}

/** Counts-only, PII-free lease census across verified web-host roster keys and fallback host IDs. */
export interface WorktreeLeaseCensusCounts {
  /** Per-roster-key live lease counts keyed by verified `SOLEUR_HOST_ROSTER` keys (generic per #9421). */
  readonly rosterHosts: Readonly<Record<string, number>>;
  readonly rosterTotal: number;
  readonly fallbackHetzner: number;
  readonly fallbackMachine: number;
  readonly unrecognized: number;
  readonly liveTotal: number;
}

/** Discriminated result of a fleet-wide live `worktree_write_lease` census (Vehicle #3, Ref #14081). */
export type WorktreeLeaseCensusResult =
  | { readonly status: "ok"; readonly counts: WorktreeLeaseCensusCounts }
  | { readonly status: "unknown"; readonly reason: "db-error" | "malformed-row" | "truncated" };

/**
 * Census live `worktree_write_lease` rows across all verified `SOLEUR_HOST_ROSTER`
 * web-host keys (`var.web_hosts`) and fallback `SOLEUR_HOST_ID` values
 * (`"hetzner-<id>"`, `"machine-<hex>"`), plus any `unrecognized` host IDs.
 *
 * PII-free by construction: selects ONLY `host_id, heartbeat_at` (with
 * `{ count: "exact" }` so PostgREST `max_rows` truncation fails closed) and
 * returns integer counts only. Fails CLOSED to
 * `{ status: "unknown", reason: "db-error" | "malformed-row" | "truncated" }`
 * on any DB error, timeout/throw, truncated response, or malformed row.
 */
export async function readWorktreeLeaseCensus(opts?: {
  env?: NodeJS.ProcessEnv;
  nowMs?: number;
}): Promise<WorktreeLeaseCensusResult> {
  const nowMs = opts?.nowMs ?? Date.now();
  const cutoffIso = new Date(nowMs - LEASE_LIVENESS_WINDOW_MS).toISOString();
  let data: unknown[];
  let exactCount: number | null = null;
  try {
    const baseQuery = supabase
      .from("worktree_write_lease")
      .select("host_id, heartbeat_at", { count: "exact" })
      .gte("heartbeat_at", cutoffIso);
    const bounded =
      typeof (baseQuery as { abortSignal?: unknown }).abortSignal === "function"
        ? (baseQuery as { abortSignal: (s: AbortSignal) => typeof baseQuery }).abortSignal(
            AbortSignal.timeout(WORKTREE_LEASE_CENSUS_TIMEOUT_MS),
          )
        : baseQuery;
    const res = await bounded;
    if (res.error) throw res.error;
    if (!Array.isArray(res.data)) {
      throw new Error("worktree_write_lease census returned non-array data");
    }
    data = res.data;
    exactCount = typeof res.count === "number" ? res.count : null;
  } catch (err) {
    warnSilentFallback(err, {
      feature: "worktree_lease",
      op: "readWorktreeLeaseCensus",
      message: "worktree_write_lease census query failed; returning status=unknown",
    });
    return { status: "unknown", reason: "db-error" };
  }

  if (
    (exactCount !== null && exactCount > data.length) ||
    (exactCount === null && data.length >= WORKTREE_LEASE_CENSUS_MAX_ROWS)
  ) {
    warnSilentFallback(
      new Error("worktree_write_lease census response hit PostgREST row cap; refusing partial count"),
      {
        feature: "worktree_lease",
        op: "readWorktreeLeaseCensus.truncated",
        message: "worktree_write_lease census truncated; returning status=unknown",
        extra: { returnedRows: data.length, exactCount },
      },
    );
    return { status: "unknown", reason: "truncated" };
  }

  const sortedRosterKeys = Object.keys(loadHostRoster(opts?.env ?? process.env))
    .filter((k) => HOST_KEY_RE.test(k))
    .sort();
  const rosterKeys = new Set(sortedRosterKeys);
  const rosterHosts: Record<string, number> = Object.create(null);
  for (const key of sortedRosterKeys) {
    rosterHosts[key] = 0;
  }
  const counts = {
    rosterHosts,
    rosterTotal: 0,
    fallbackHetzner: 0,
    fallbackMachine: 0,
    unrecognized: 0,
    liveTotal: 0,
  };

  for (const rawRow of data) {
    if (!isRecord(rawRow)) {
      warnSilentFallback(
        new Error("worktree_write_lease census saw non-object row"),
        {
          feature: "worktree_lease",
          op: "readWorktreeLeaseCensus.malformed-row",
          message: "worktree_write_lease census encountered malformed row; returning status=unknown",
        },
      );
      return { status: "unknown", reason: "malformed-row" };
    }
    const rawHostId = rawRow.host_id;
    const hostId =
      typeof rawHostId === "string" && rawHostId.length > 0 && rawHostId === rawHostId.trim()
        ? rawHostId
        : "";
    const heartbeatAt = typeof rawRow.heartbeat_at === "string" ? rawRow.heartbeat_at : "";
    if (!hostId || !heartbeatAt) {
      warnSilentFallback(
        new Error("worktree_write_lease census saw malformed host_id or heartbeat_at"),
        {
          feature: "worktree_lease",
          op: "readWorktreeLeaseCensus.malformed-row",
          message: "worktree_write_lease census encountered malformed row; returning status=unknown",
        },
      );
      return { status: "unknown", reason: "malformed-row" };
    }
    if (heartbeatAt === "-infinity") continue;
    const heartbeatMs = ISO_TIMESTAMP_PREFIX_RE.test(heartbeatAt)
      ? Date.parse(heartbeatAt)
      : Number.NaN;
    if (Number.isNaN(heartbeatMs)) {
      warnSilentFallback(
        new Error("worktree_write_lease census saw malformed host_id or heartbeat_at"),
        {
          feature: "worktree_lease",
          op: "readWorktreeLeaseCensus.malformed-row",
          message: "worktree_write_lease census encountered malformed row; returning status=unknown",
        },
      );
      return { status: "unknown", reason: "malformed-row" };
    }
    if (nowMs - heartbeatMs > LEASE_LIVENESS_WINDOW_MS) continue;
    counts.liveTotal += 1;
    if (rosterKeys.has(hostId)) {
      counts.rosterHosts[hostId] = (counts.rosterHosts[hostId] ?? 0) + 1;
      counts.rosterTotal += 1;
    } else if (FALLBACK_HETZNER_HOST_RE.test(hostId)) {
      counts.fallbackHetzner += 1;
    } else if (FALLBACK_MACHINE_HOST_RE.test(hostId)) {
      counts.fallbackMachine += 1;
    } else {
      counts.unrecognized += 1;
    }
  }

  return { status: "ok", counts };
}

/**
 * Format the counts-only, PII-free `worktree_lease_census` WARN line joined to
 * `host_identity` boot source, kernel `boot_id`, and numeric server ID. Never
 * emits raw unrecognized `host_id`s or tenant identifiers.
 */
export function formatWorktreeLeaseCensusLine(
  census: WorktreeLeaseCensusResult,
  bootReport: HostIdentityBootReport,
): string {
  const bootSuffix =
    `host_source=${bootReport.source} ` +
    `boot_id=${bootReport.bootId ?? "unknown"} ` +
    `server_id=${bootReport.numericServerId ?? "unknown"}`;
  switch (census.status) {
    case "ok": {
      const c = census.counts;
      const rosterEntries = Object.keys(c.rosterHosts)
        .filter((k) => HOST_KEY_RE.test(k))
        .sort()
        .map((k) => `${k}:${c.rosterHosts[k]}`);
      const rosterSummary = rosterEntries.length > 0 ? rosterEntries.join(",") : "none";
      return (
        `worktree_lease_census status=ok ` +
        `roster_hosts=${rosterSummary} roster_total=${c.rosterTotal} ` +
        `fallback_hetzner=${c.fallbackHetzner} fallback_machine=${c.fallbackMachine} ` +
        `unrecognized=${c.unrecognized} live_total=${c.liveTotal} ${bootSuffix}`
      );
    }
    case "unknown":
      return (
        `worktree_lease_census status=unknown reason=${census.reason} ` +
        `roster_hosts=unknown roster_total=unknown ` +
        `fallback_hetzner=unknown fallback_machine=unknown ` +
        `unrecognized=unknown live_total=unknown ${bootSuffix}`
      );
    default: {
      const _exhaustive: never = census;
      return _exhaustive;
    }
  }
}

/** Test-only registry accessors (the runtime never reads these). */
export const __test_only__ = {
  heldLeaseCount: (): number => heldLeases.size,
  clearHeldLeases: (): void => heldLeases.clear(),
};
