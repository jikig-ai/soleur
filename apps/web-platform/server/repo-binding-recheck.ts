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
const LOGIN_FEATURE = "repo-binding-recheck";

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

async function selectBindings(service: RecheckServiceClient): Promise<BindingRow[] | null> {
  const rows: BindingRow[] = [];
  const seen = new Set<string>();
  try {
    for (let pageIndex = 0; pageIndex < MAX_PAGES; pageIndex++) {
      const from = pageIndex * PAGE_SIZE;
      const { data, error } = await (service.from("workspaces") as BindingSelectChain)
        .select("id, repo_url, github_installation_id")
        .not("repo_url", "is", null)
        .not("github_installation_id", "is", null)
        .order("id", { ascending: true })
        .range(from, from + PAGE_SIZE - 1);
      if (error) return null;
      const page = (data ?? []) as BindingRow[];
      for (const row of page) {
        if (!seen.has(row.id)) {
          seen.add(row.id);
          rows.push(row);
        }
      }
      if (page.length < PAGE_SIZE) return rows;
    }
    // Exceeded MAX_PAGES without reaching the final partial page: fail closed.
    return null;
  } catch {
    return null;
  }
}

async function selectMembers(
  service: RecheckServiceClient,
  workspaceIds: readonly string[],
): Promise<Map<string, MemberRow[]> | null> {
  const byWorkspace = new Map<string, MemberRow[]>();
  try {
    for (let i = 0; i < workspaceIds.length; i += MEMBER_CHUNK) {
      const chunk = workspaceIds.slice(i, i + MEMBER_CHUNK);
      let chunkDone = false;
      for (let pageIndex = 0; pageIndex < MAX_PAGES; pageIndex++) {
        const from = pageIndex * PAGE_SIZE;
        const { data, error } = await (service.from("workspace_members") as MemberSelectChain)
          .select("workspace_id, user_id, role")
          .in("workspace_id", chunk)
          .order("workspace_id", { ascending: true })
          .order("user_id", { ascending: true })
          .range(from, from + PAGE_SIZE - 1);
        if (error) return null;
        const page = (data ?? []) as MemberRow[];
        for (const row of page) {
          const list = byWorkspace.get(row.workspace_id) ?? [];
          list.push(row);
          byWorkspace.set(row.workspace_id, list);
        }
        if (page.length < PAGE_SIZE) {
          chunkDone = true;
          break;
        }
      }
      if (!chunkDone) return null;
    }
    return byWorkspace;
  } catch {
    return null;
  }
}

/**
 * The owners whose authority a binding rests on.
 * Solo: a single member row whose user_id equals the workspace id AND role is "owner".
 * Team: every owner row, ordered by user id.
 */
export function bindingOwners(workspaceId: string, members: readonly MemberRow[]): string[] {
  if (
    members.length === 1 &&
    members[0].user_id === workspaceId &&
    members[0].role === "owner"
  ) {
    return [workspaceId];
  }
  return members
    .filter((m) => m.role === "owner")
    .map((m) => m.user_id)
    .sort();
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

export async function checkBinding(
  deps: Pick<RecheckCoreDeps, "service" | "checkBindingAuthority" | "parseGithubOwnerRepoStrict">,
  row: BindingRow,
  members: readonly MemberRow[],
  opts?: { readonly quiet?: boolean; readonly remainingMs?: () => number | undefined },
): Promise<BindingVerdict> {
  const parsed = deps.parseGithubOwnerRepoStrict(row.repo_url);
  if (!parsed) return { verdict: "FAIL", cls: "malformed-repo-url" };
  const owners = bindingOwners(row.id, members);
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
    const signal =
      rem !== undefined
        ? AbortSignal.timeout(Math.max(1, Math.min(BINDING_AUTHORITY_DEADLINE_MS, rem)))
        : undefined;
    const v = await checkOwner(
      deps,
      ownerId,
      owner,
      repo,
      row.github_installation_id,
      { quiet: opts?.quiet, signal },
    );
    if (v.kind === "pass") return { verdict: "PASS" };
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
  const selected = await selectBindings(deps.service);
  if (selected === null) {
    return { status: "select-failed", total: 0, pass: 0, fail: 0, indeterminate: 0 };
  }
  const limit = opts?.limit ?? null;
  const bindings = limit === null ? selected : selected.slice(0, limit);
  if (bindings.length === 0) {
    return { status: "empty-selection", total: 0, pass: 0, fail: 0, indeterminate: 0 };
  }
  const members = await selectMembers(
    deps.service,
    bindings.map((b) => b.id),
  );
  if (members === null) {
    return { status: "select-failed", total: 0, pass: 0, fail: 0, indeterminate: 0 };
  }

  const now = deps.now ?? (() => Date.now());
  const startedAt = now();
  const budgetMs = opts?.budgetMs;
  const remainingMs =
    budgetMs === undefined ? undefined : () => budgetMs - (now() - startedAt);
  const quiet = opts?.quiet === true;
  const concurrency = Math.max(1, Math.floor(opts?.concurrency ?? 1));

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
    if (verdict.verdict === "INDETERMINATE" && verdict.stage === "budget") {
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
