// Pure, service-injected read-only core for repo-binding authorization
// re-verification (#14378, Ref #13980).
//
// Shared by:
//   - scripts/recheck-repo-bindings.ts (one-off CLI with --limit / --detail-out)
//   - server/inngest/functions/cron-repo-binding-recheck.ts (daily counts-only cron)
//
// Strictly read-only: performs only paginated SELECT queries on `workspaces` and
// `workspace_members` and delegates authorization checks to `checkBindingAuthority`.
// Zero tenant/binding DB writes and zero GitHub resource mutations (proven by
// Guard 1 in test/recheck-repo-bindings.test.ts).

import {
  BINDING_AUTHORITY_DEADLINE_MS,
  checkBindingAuthority,
} from "@/server/reachable-installations";
import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";

const PAGE_SIZE = 1000;
const MAX_PAGES = 100;
const MEMBER_CHUNK = 100;
export const RECHECK_SENTRY_FEATURE = "repo-binding-recheck";
const LOGIN_FEATURE = RECHECK_SENTRY_FEATURE;

type BindingAuthorityService = Parameters<typeof checkBindingAuthority>[1]["service"];

export interface RecheckServiceClient extends BindingAuthorityService {
  from: (table: string) => unknown;
}

export interface BindingRow {
  readonly id: string;
  readonly repo_url: string;
  readonly github_installation_id: number;
}

export interface MemberRow {
  readonly workspace_id: string;
  readonly user_id: string;
  readonly role: string;
}

export type FailClass =
  | "no-owner"
  | "no-login"
  | "not-visible"
  | "no-write"
  | "installation-mismatch"
  | "malformed-repo-url";

export type BindingVerdict =
  | { readonly verdict: "PASS" }
  | { readonly verdict: "FAIL"; readonly cls: FailClass }
  | { readonly verdict: "INDETERMINATE"; readonly stage: string };

type OwnerVerdict =
  | { readonly kind: "pass" }
  | { readonly kind: "fail"; readonly cls: Exclude<FailClass, "no-owner" | "malformed-repo-url"> }
  | { readonly kind: "indeterminate"; readonly stage: string };

// When no owner passes, the class reported is the one closest to passing.
const FAIL_PRECEDENCE: readonly FailClass[] = [
  "installation-mismatch",
  "no-write",
  "not-visible",
  "no-login",
];

export interface RecheckCoreDeps {
  readonly service: RecheckServiceClient;
  readonly checkBindingAuthority: typeof checkBindingAuthority;
  readonly parseGithubOwnerRepoStrict: typeof parseGithubOwnerRepoStrict;
  readonly now?: () => number;
}

export interface RecheckRunOptions {
  readonly limit?: number | null;
  readonly concurrency?: number;
  readonly budgetMs?: number;
  readonly quiet?: boolean;
  readonly onVerdict?: (row: BindingRow, verdict: BindingVerdict) => void;
}

export interface RecheckRunResult {
  readonly status: "ok" | "select-failed" | "budget-exceeded" | "empty-selection";
  readonly total: number;
  readonly pass: number;
  readonly fail: number;
  readonly indeterminate: number;
}

type BindingSelectChain = {
  select: (cols: string) => {
    not: (
      col: string,
      op: string,
      val: null,
    ) => {
      not: (
        col2: string,
        op2: string,
        val2: null,
      ) => {
        order: (
          col3: string,
          opts: { ascending: boolean },
        ) => {
          range: (
            from: number,
            to: number,
          ) => PromiseLike<{ data: unknown[] | null; error: unknown }>;
        };
      };
    };
  };
};

type MemberSelectChain = {
  select: (cols: string) => {
    in: (
      col: string,
      vals: string[],
    ) => {
      order: (
        col1: string,
        opts1: { ascending: boolean },
      ) => {
        order: (
          col2: string,
          opts2: { ascending: boolean },
        ) => {
          range: (
            from: number,
            to: number,
          ) => PromiseLike<{ data: unknown[] | null; error: unknown }>;
        };
      };
    };
  };
};

const MAX_TIMEOUT_MS = 2_147_483_647;

async function raceWithBudget<T>(
  promise: PromiseLike<T>,
  remainingMs?: () => number | undefined,
): Promise<{ readonly timedOut: false; readonly value: T } | { readonly timedOut: true }> {
  const safePromise = Promise.resolve(promise);
  const rem = remainingMs?.();
  if (rem === undefined) {
    return { timedOut: false, value: await safePromise };
  }
  if (rem <= 0) {
    void safePromise.catch(() => {});
    return { timedOut: true };
  }
  // Absorb late rejections if the budget timer wins the race first.
  void safePromise.catch(() => {});
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    const delayMs = Math.min(MAX_TIMEOUT_MS, Math.max(1, rem));
    return await Promise.race([
      safePromise.then((value) => ({ timedOut: false as const, value })),
      new Promise<{ readonly timedOut: true }>((resolve) => {
        timer = setTimeout(() => resolve({ timedOut: true }), delayMs);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

type SelectBindingsResult =
  | { readonly ok: true; readonly rows: BindingRow[] }
  | { readonly ok: false; readonly reason: "error" | "budget" };

async function selectBindings(
  service: RecheckServiceClient,
  opts?: { readonly limit?: number | null; readonly remainingMs?: () => number | undefined },
): Promise<SelectBindingsResult> {
  const rows: BindingRow[] = [];
  const seen = new Set<string>();
  const limit = opts?.limit ?? null;
  try {
    for (let pageIndex = 0; pageIndex < MAX_PAGES; pageIndex++) {
      const rem = opts?.remainingMs?.();
      if (rem !== undefined && rem <= 0) return { ok: false, reason: "budget" };
      const from = pageIndex * PAGE_SIZE;
      const raced = await raceWithBudget(
        (service.from("workspaces") as BindingSelectChain)
          .select("id, repo_url, github_installation_id")
          .not("repo_url", "is", null)
          .not("github_installation_id", "is", null)
          .order("id", { ascending: true })
          .range(from, from + PAGE_SIZE - 1),
        opts?.remainingMs,
      );
      if (raced.timedOut) return { ok: false, reason: "budget" };
      const { data, error } = raced.value;
      if (error || !Array.isArray(data)) return { ok: false, reason: "error" };
      const page = data as BindingRow[];
      for (const row of page) {
        if (!seen.has(row.id)) {
          seen.add(row.id);
          rows.push(row);
          if (limit !== null && rows.length >= limit) {
            return { ok: true, rows };
          }
        }
      }
      if (page.length < PAGE_SIZE) return { ok: true, rows };
    }
    // Exceeded MAX_PAGES without reaching the final partial page: fail closed.
    return { ok: false, reason: "error" };
  } catch {
    return { ok: false, reason: "error" };
  }
}

export type SelectWorkspaceMembersResult =
  | { readonly ok: true; readonly byWorkspace: Map<string, MemberRow[]> }
  | { readonly ok: false; readonly reason: "error"; readonly error: unknown }
  | { readonly ok: false; readonly reason: "page-limit" }
  | { readonly ok: false; readonly reason: "budget" };

/**
 * Chunked (`MEMBER_CHUNK`), paginated (`PAGE_SIZE` / `MAX_PAGES`), deduplicated
 * `workspace_members` reader shared by `runRepoBindingRecheck` and
 * `cron-workspace-sync-health` arm-1 solo verification. Fails closed on DB
 * error, non-array data, page-bound exhaustion, or budget exhaustion.
 * When `onChunk` is supplied, classifies each chunk immediately without
 * retaining rows across chunks (`O(MEMBER_CHUNK)` memory).
 */
export async function selectWorkspaceMembers(
  service: { from: (table: string) => unknown },
  workspaceIds: readonly string[],
  opts?: {
    readonly remainingMs?: () => number | undefined;
    readonly onChunk?: (
      chunkIds: readonly string[],
      chunkByWorkspace: Map<string, MemberRow[]>,
    ) => void;
  },
): Promise<SelectWorkspaceMembersResult> {
  const retainAll = opts?.onChunk === undefined;
  const byWorkspace = new Map<string, MemberRow[]>();
  const uniqueIds = [...new Set(workspaceIds)];
  try {
    for (let i = 0; i < uniqueIds.length; i += MEMBER_CHUNK) {
      const chunk = uniqueIds.slice(i, i + MEMBER_CHUNK);
      const chunkTarget = retainAll ? byWorkspace : new Map<string, MemberRow[]>();
      const seen = new Set<string>();
      let chunkDone = false;
      for (let pageIndex = 0; pageIndex < MAX_PAGES; pageIndex++) {
        const rem = opts?.remainingMs?.();
        if (rem !== undefined && rem <= 0) return { ok: false, reason: "budget" };
        const from = pageIndex * PAGE_SIZE;
        const raced = await raceWithBudget(
          (service.from("workspace_members") as MemberSelectChain)
            .select("workspace_id, user_id, role")
            .in("workspace_id", chunk)
            .order("workspace_id", { ascending: true })
            .order("user_id", { ascending: true })
            .range(from, from + PAGE_SIZE - 1),
          opts?.remainingMs,
        );
        if (raced.timedOut) return { ok: false, reason: "budget" };
        const { data, error } = raced.value;
        if (error || !Array.isArray(data)) {
          return {
            ok: false,
            reason: "error",
            error: error ?? new Error("workspace_members returned non-array data"),
          };
        }
        const page = data as MemberRow[];
        for (const row of page) {
          const key = `${row.workspace_id}:${row.user_id}`;
          if (seen.has(key)) continue;
          seen.add(key);
          const list = chunkTarget.get(row.workspace_id) ?? [];
          list.push(row);
          chunkTarget.set(row.workspace_id, list);
        }
        if (page.length < PAGE_SIZE) {
          chunkDone = true;
          break;
        }
      }
      if (!chunkDone) return { ok: false, reason: "page-limit" };
      opts?.onChunk?.(chunk, chunkTarget);
    }
    return { ok: true, byWorkspace };
  } catch (error) {
    return { ok: false, reason: "error", error };
  }
}

/**
 * The distinct owners whose authority a binding rests on, ordered by user id.
 * Solo workspaces carry a single `{ user_id: workspaceId, role: "owner" }` row;
 * team workspaces carry one or more `{ role: "owner" }` rows.
 */
export function bindingOwners(members: readonly MemberRow[]): string[] {
  const unique = new Set<string>();
  for (const m of members) {
    if (m.role === "owner") unique.add(m.user_id);
  }
  return [...unique].sort();
}

async function checkOwner(
  deps: Pick<RecheckCoreDeps, "service" | "checkBindingAuthority">,
  ownerId: string,
  owner: string,
  repo: string,
  storedInstallationId: number,
  opts?: { readonly quiet?: boolean; readonly signal?: AbortSignal },
): Promise<OwnerVerdict> {
  const owning = await deps.checkBindingAuthority("customer", {
    service: deps.service,
    userId: ownerId,
    owner,
    repo,
    feature: LOGIN_FEATURE,
    ...(opts?.quiet ? { quiet: true } : {}),
    ...(opts?.signal ? { signal: opts.signal } : {}),
  });
  switch (owning.outcome) {
    case "owned":
      return owning.installId === storedInstallationId
        ? { kind: "pass" }
        : { kind: "fail", cls: "installation-mismatch" };
    case "identity-unavailable":
      return { kind: "indeterminate", stage: "identity" };
    case "identity-required":
      return { kind: "fail", cls: "no-login" };
    case "no-write":
      return { kind: "fail", cls: "no-write" };
    case "installation-not-bound":
    case "not-visible":
      return { kind: "fail", cls: "not-visible" };
    case "indeterminate":
      return { kind: "indeterminate", stage: owning.stage };
    default: {
      const unreachable: never = owning;
      return unreachable;
    }
  }
}

async function checkBinding(
  deps: Pick<RecheckCoreDeps, "service" | "checkBindingAuthority" | "parseGithubOwnerRepoStrict">,
  row: BindingRow,
  members: readonly MemberRow[],
  opts?: { readonly quiet?: boolean; readonly remainingMs?: () => number | undefined },
): Promise<BindingVerdict> {
  const parsed = deps.parseGithubOwnerRepoStrict(row.repo_url);
  if (!parsed) return { verdict: "FAIL", cls: "malformed-repo-url" };
  const owners = bindingOwners(members);
  if (owners.length === 0) return { verdict: "FAIL", cls: "no-owner" };
  // GitHub path segments are case-insensitive; `checkBindingAuthority` lowercases too.
  const owner = parsed.owner.toLowerCase();
  const repo = parsed.repo.toLowerCase();
  const verdicts: OwnerVerdict[] = [];
  for (const ownerId of owners) {
    const rem = opts?.remainingMs?.();
    if (rem !== undefined && rem <= 0) {
      return { verdict: "INDETERMINATE", stage: "budget" };
    }
    const clampedToBudget = rem !== undefined && rem < BINDING_AUTHORITY_DEADLINE_MS;
    const signal =
      rem !== undefined
        ? AbortSignal.timeout(Math.max(1, Math.min(BINDING_AUTHORITY_DEADLINE_MS, rem)))
        : undefined;
    let v: OwnerVerdict;
    try {
      v = await checkOwner(
        deps,
        ownerId,
        owner,
        repo,
        row.github_installation_id,
        { quiet: opts?.quiet, signal },
      );
    } catch {
      v = { kind: "indeterminate", stage: "exception" };
    }
    if (v.kind === "pass") return { verdict: "PASS" };
    if (
      v.kind === "indeterminate" &&
      ((clampedToBudget && signal?.aborted) || (opts?.remainingMs?.() ?? 1) <= 0)
    ) {
      return { verdict: "INDETERMINATE", stage: "budget" };
    }
    verdicts.push(v);
  }
  for (const v of verdicts) {
    if (v.kind === "indeterminate") return { verdict: "INDETERMINATE", stage: v.stage };
  }
  for (const cls of FAIL_PRECEDENCE) {
    if (verdicts.some((v) => v.kind === "fail" && v.cls === cls)) {
      return { verdict: "FAIL", cls };
    }
  }
  return { verdict: "INDETERMINATE", stage: "unclassified" };
}

export async function runRepoBindingRecheck(
  deps: RecheckCoreDeps,
  opts?: RecheckRunOptions,
): Promise<RecheckRunResult> {
  const now = deps.now ?? (() => Date.now());
  const startedAt = now();
  const rawBudgetMs = opts?.budgetMs;
  const budgetMs =
    rawBudgetMs !== undefined && Number.isFinite(rawBudgetMs) ? rawBudgetMs : undefined;
  const remainingMs =
    budgetMs === undefined ? undefined : () => budgetMs - (now() - startedAt);
  const rawLimit = opts?.limit ?? null;
  const limit =
    rawLimit !== null && Number.isFinite(rawLimit) && rawLimit >= 0
      ? Math.floor(rawLimit)
      : null;
  const rawConcurrency = opts?.concurrency ?? 1;
  const concurrency =
    Number.isFinite(rawConcurrency) && rawConcurrency >= 1
      ? Math.floor(rawConcurrency)
      : 1;
  const quiet = opts?.quiet === true;
  if (limit === 0) {
    return { status: "empty-selection", total: 0, pass: 0, fail: 0, indeterminate: 0 };
  }

  const selected = await selectBindings(deps.service, { limit, remainingMs });
  if (!selected.ok) {
    return {
      status: selected.reason === "budget" ? "budget-exceeded" : "select-failed",
      total: 0,
      pass: 0,
      fail: 0,
      indeterminate: 0,
    };
  }
  const bindings = limit === null ? selected.rows : selected.rows.slice(0, limit);
  if (bindings.length === 0) {
    return { status: "empty-selection", total: 0, pass: 0, fail: 0, indeterminate: 0 };
  }
  const membersResult = await selectWorkspaceMembers(
    deps.service,
    bindings.map((b) => b.id),
    { remainingMs },
  );
  if (!membersResult.ok) {
    return {
      status: membersResult.reason === "budget" ? "budget-exceeded" : "select-failed",
      total: 0,
      pass: 0,
      fail: 0,
      indeterminate: 0,
    };
  }
  const members = membersResult.byWorkspace;

  const results: BindingVerdict[] = new Array(bindings.length);
  let nextIndex = 0;
  let budgetExceeded = false;

  const evaluateOne = async (idx: number): Promise<void> => {
    const row = bindings[idx];
    const rem = remainingMs?.();
    if (rem !== undefined && rem <= 0) {
      budgetExceeded = true;
      results[idx] = { verdict: "INDETERMINATE", stage: "budget" };
      return;
    }
    let verdict: BindingVerdict;
    try {
      verdict = await checkBinding(deps, row, members.get(row.id) ?? [], {
        quiet,
        remainingMs,
      });
    } catch {
      verdict = { verdict: "INDETERMINATE", stage: "exception" };
    }
    if (
      verdict.verdict === "INDETERMINATE" &&
      (verdict.stage === "budget" || (remainingMs?.() ?? 1) <= 0)
    ) {
      budgetExceeded = true;
    }
    results[idx] = verdict;
  };

  if (concurrency === 1) {
    for (let i = 0; i < bindings.length; i++) {
      await evaluateOne(i);
      opts?.onVerdict?.(bindings[i], results[i]);
    }
  } else {
    const workerCount = Math.min(concurrency, bindings.length);
    const workers = Array.from({ length: workerCount }, async () => {
      while (nextIndex < bindings.length) {
        const idx = nextIndex++;
        await evaluateOne(idx);
      }
    });
    await Promise.all(workers);
    if (opts?.onVerdict) {
      for (let i = 0; i < bindings.length; i++) {
        opts.onVerdict(bindings[i], results[i]);
      }
    }
  }

  let pass = 0;
  let fail = 0;
  let indeterminate = 0;
  for (const verdict of results) {
    switch (verdict.verdict) {
      case "PASS":
        pass++;
        break;
      case "FAIL":
        fail++;
        break;
      case "INDETERMINATE":
        indeterminate++;
        break;
      default: {
        const unreachable: never = verdict;
        return unreachable;
      }
    }
  }

  return {
    status: budgetExceeded ? "budget-exceeded" : "ok",
    total: bindings.length,
    pass,
    fail,
    indeterminate,
  };
}
