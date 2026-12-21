#!/usr/bin/env bun
// scripts/recheck-repo-bindings.ts
//
// Read-only post-deploy re-check for the authorization hardening on the
// repo-setup path. Runs the SHIPPED binding predicate (the reachable-set read
// and resolveOwningInstallationForRepoDetailed, with the login read through
// resolveGithubLoginForUser and owner/repo from parseGithubOwnerRepoStrict)
// against every workspace whose repo_url and github_installation_id are both
// set. A binding PASSES when any of its owners yields `owned` with the stored
// installation id.
//
// Output contract:
//   - stdout: exactly `TOTAL=<n> PASS=<n> FAIL=<n> INDETERMINATE=<n>`, plus
//     ` LIMIT=<n>` on a --limit run. Counts only, never ids, logins or URLs.
//   - per-binding lines (hashed workspace id, class, INDETERMINATE stage) go
//     only to --detail-out <path>: a new file under the OS temp directory,
//     created exclusively with mode 0600, first line "delete by <date>".
//   - exit 0: TOTAL > 0, no limit (FAIL > 0 still exits 0: counts are data).
//     exit 1: a precondition or argument failure, or TOTAL == 0.
//     exit 2: the App-JWT preflight failed (APP_AUTH=failed) or the selection
//     read failed (SELECT=failed). exit 3: a --limit run. exit 4: a crash.
//
// Nothing is written to the database, a repository or an installation,
// whatever the outcome (Guard 1, test/recheck-repo-bindings.test.ts). The
// installation-token mints inside the shipped helpers are the only POSTs.
//
// Usage (from apps/web-platform):
//   DETAIL="$(mktemp -d)/recheck-detail.txt"
//   doppler run -p soleur -c dev -- env LOG_LEVEL=silent NODE_ENV=production \
//     SENTRY_DSN= NODE_NO_WARNINGS=1 \
//     bun scripts/recheck-repo-bindings.ts --limit 5 --detail-out "$DETAIL"

import { openSync, writeSync, closeSync, realpathSync } from "node:fs";
import { dirname, resolve, sep } from "node:path";
import { tmpdir } from "node:os";
import { resolveGithubLoginForUser } from "@/server/github-login";
import {
  resolveReachableInstallationIdsDetailed,
  resolveOwningInstallationForRepoDetailed,
} from "@/server/reachable-installations";
import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";
import { checkAppAuth } from "@/server/github-app";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import { createServiceClient } from "@/lib/supabase/service";

// The setup route's shared GitHub deadline (REPO_ACCESS_CHECK_DEADLINE_MS),
// restated here so the script imports only its allowlisted modules.
const CHECK_DEADLINE_MS = 20_000;
const PAGE_SIZE = 1000;
const MEMBER_CHUNK = 100;
const DETAIL_RETENTION_DAYS = 30;
const LOGIN_FEATURE = "repo-binding-recheck";

export type FailClass =
  | "no-owner"
  | "no-login"
  | "not-visible"
  | "no-write"
  | "installation-mismatch"
  | "malformed-repo-url";

export type BindingVerdict =
  | { verdict: "PASS" }
  | { verdict: "FAIL"; cls: FailClass }
  | { verdict: "INDETERMINATE"; stage: string };

type OwnerVerdict =
  | { kind: "pass" }
  | { kind: "fail"; cls: Exclude<FailClass, "no-owner" | "malformed-repo-url"> }
  | { kind: "indeterminate"; stage: string };

// When no owner passes, the class reported is the one closest to passing.
const FAIL_PRECEDENCE: readonly FailClass[] = [
  "installation-mismatch",
  "no-write",
  "not-visible",
  "no-login",
];

type ServiceClient = ReturnType<typeof createServiceClient>;

export interface RecheckDeps {
  createServiceClient: () => ServiceClient;
  checkAppAuth: () => Promise<boolean>;
  resolveGithubLoginForUser: typeof resolveGithubLoginForUser;
  resolveReachableInstallationIdsDetailed: typeof resolveReachableInstallationIdsDetailed;
  resolveOwningInstallationForRepoDetailed: typeof resolveOwningInstallationForRepoDetailed;
  parseGithubOwnerRepoStrict: typeof parseGithubOwnerRepoStrict;
  hashUserIdValue: typeof hashUserIdValue;
  tmpdir: () => string;
  now: () => Date;
}

export const defaultDeps: RecheckDeps = {
  createServiceClient,
  checkAppAuth: () => checkAppAuth("customer"),
  resolveGithubLoginForUser,
  resolveReachableInstallationIdsDetailed,
  resolveOwningInstallationForRepoDetailed,
  parseGithubOwnerRepoStrict,
  hashUserIdValue,
  tmpdir,
  now: () => new Date(),
};

export interface MainArgs {
  argv: string[];
  env: Record<string, string | undefined>;
  stdout: { write: (chunk: string) => unknown };
  deps?: Partial<RecheckDeps>;
}

interface ParsedArgs {
  limit: number | null;
  detailOut: string | null;
}

function parseArgs(argv: string[]): ParsedArgs | null {
  let limit: number | null = null;
  let detailOut: string | null = null;
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i];
    const value = argv[i + 1];
    if (flag === "--limit") {
      if (value === undefined || !/^[0-9]+$/.test(value)) return null;
      const n = Number(value);
      if (!Number.isSafeInteger(n) || n < 1) return null;
      limit = n;
      i++;
    } else if (flag === "--detail-out") {
      if (value === undefined || value.length === 0) return null;
      detailOut = value;
      i++;
    } else {
      return null;
    }
  }
  return { limit, detailOut };
}

/** Open the detail file: its directory must resolve under the OS temp directory; never overwrite. */
function openDetailFile(path: string, tmp: string): number | null {
  try {
    const root = realpathSync(tmp);
    const dir = realpathSync(dirname(resolve(path)));
    if (dir !== root && !dir.startsWith(root + sep)) return null;
    return openSync(path, "wx", 0o600);
  } catch {
    return null;
  }
}

interface BindingRow {
  id: string;
  repo_url: string;
  github_installation_id: number;
}

interface MemberRow {
  workspace_id: string;
  user_id: string;
  role: string;
}

async function selectBindings(service: ServiceClient): Promise<BindingRow[] | null> {
  const rows: BindingRow[] = [];
  for (let from = 0; ; from += PAGE_SIZE) {
    const { data, error } = await service
      .from("workspaces")
      .select("id, repo_url, github_installation_id")
      .not("repo_url", "is", null)
      .not("github_installation_id", "is", null)
      .order("id", { ascending: true })
      .range(from, from + PAGE_SIZE - 1);
    if (error) return null;
    const page = (data ?? []) as BindingRow[];
    rows.push(...page);
    if (page.length < PAGE_SIZE) return rows;
  }
}

async function selectMembers(
  service: ServiceClient,
  workspaceIds: string[],
): Promise<Map<string, MemberRow[]> | null> {
  const byWorkspace = new Map<string, MemberRow[]>();
  for (let i = 0; i < workspaceIds.length; i += MEMBER_CHUNK) {
    const chunk = workspaceIds.slice(i, i + MEMBER_CHUNK);
    const { data, error } = await service
      .from("workspace_members")
      .select("workspace_id, user_id, role")
      .in("workspace_id", chunk);
    if (error) return null;
    for (const row of (data ?? []) as MemberRow[]) {
      const list = byWorkspace.get(row.workspace_id) ?? [];
      list.push(row);
      byWorkspace.set(row.workspace_id, list);
    }
  }
  return byWorkspace;
}

/**
 * The owners whose authority a binding rests on. Solo: a single member whose
 * id equals the workspace id (the arm-1 rule). Team: every owner row, ordered
 * by user id.
 */
export function bindingOwners(workspaceId: string, members: MemberRow[]): string[] {
  if (members.length === 1 && members[0].user_id === workspaceId) {
    return [workspaceId];
  }
  return members
    .filter((m) => m.role === "owner")
    .map((m) => m.user_id)
    .sort();
}

async function checkOwner(
  deps: RecheckDeps,
  service: ServiceClient,
  ownerId: string,
  owner: string,
  repo: string,
  storedInstallationId: number,
): Promise<OwnerVerdict> {
  const identity = await deps.resolveGithubLoginForUser(service, ownerId, LOGIN_FEATURE);
  if (!identity.ok) return { kind: "indeterminate", stage: "identity" };
  if (!identity.login) return { kind: "fail", cls: "no-login" };
  const deadline = AbortSignal.timeout(CHECK_DEADLINE_MS);
  const reachable = await deps.resolveReachableInstallationIdsDetailed(
    "customer",
    service,
    ownerId,
    identity.login,
    deadline,
  );
  const owning = await deps.resolveOwningInstallationForRepoDetailed("customer", {
    reachable,
    owner,
    repo,
    callerLogin: identity.login,
    signal: deadline,
  });
  switch (owning.outcome) {
    case "owned":
      return owning.installId === storedInstallationId
        ? { kind: "pass" }
        : { kind: "fail", cls: "installation-mismatch" };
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
  deps: RecheckDeps,
  service: ServiceClient,
  row: BindingRow,
  members: MemberRow[],
): Promise<BindingVerdict> {
  const parsed = deps.parseGithubOwnerRepoStrict(row.repo_url);
  if (!parsed) return { verdict: "FAIL", cls: "malformed-repo-url" };
  const owners = bindingOwners(row.id, members);
  if (owners.length === 0) return { verdict: "FAIL", cls: "no-owner" };
  // GitHub path segments are case-insensitive; the setup route lowercases too.
  const owner = parsed.owner.toLowerCase();
  const repo = parsed.repo.toLowerCase();
  const verdicts: OwnerVerdict[] = [];
  for (const ownerId of owners) {
    const v = await checkOwner(deps, service, ownerId, owner, repo, row.github_installation_id);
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

function deleteByLine(now: Date): string {
  const due = new Date(now.getTime() + DETAIL_RETENTION_DAYS * 24 * 60 * 60 * 1000);
  return `delete by ${due.toISOString().slice(0, 10)}\n`;
}

export async function main({ argv, env, stdout, deps: overrides }: MainArgs): Promise<number> {
  const deps: RecheckDeps = { ...defaultDeps, ...overrides };
  const emit = (line: string) => {
    stdout.write(line + "\n");
  };

  // Preconditions, before any read: no log line or Sentry event may carry a
  // per-binding detail, and the detail file's ids must be pseudonymous.
  if (env.LOG_LEVEL !== "silent" || (env.SENTRY_DSN ?? "") !== "") {
    emit("PRECONDITION=failed");
    return 1;
  }
  if (deps.hashUserIdValue("recheck-precondition") === "pepper_unset") {
    emit("PRECONDITION=failed");
    return 1;
  }
  const args = parseArgs(argv);
  if (!args) {
    emit("ARGS=invalid");
    return 1;
  }
  let detailFd: number | null = null;
  if (args.detailOut !== null) {
    detailFd = openDetailFile(args.detailOut, deps.tmpdir());
    if (detailFd === null) {
      emit("DETAIL_OUT=invalid");
      return 1;
    }
  }

  try {
    if (detailFd !== null) writeSync(detailFd, deleteByLine(deps.now()));

    if (!(await deps.checkAppAuth())) {
      emit("APP_AUTH=failed");
      return 2;
    }

    const service = deps.createServiceClient();
    const selected = await selectBindings(service);
    if (selected === null) {
      emit("SELECT=failed");
      return 2;
    }
    const bindings = args.limit === null ? selected : selected.slice(0, args.limit);
    const members = await selectMembers(
      service,
      bindings.map((b) => b.id),
    );
    if (members === null) {
      emit("SELECT=failed");
      return 2;
    }

    let pass = 0;
    let fail = 0;
    let indeterminate = 0;
    for (const row of bindings) {
      let verdict: BindingVerdict;
      try {
        verdict = await checkBinding(deps, service, row, members.get(row.id) ?? []);
      } catch {
        verdict = { verdict: "INDETERMINATE", stage: "exception" };
      }
      if (verdict.verdict === "PASS") pass++;
      else if (verdict.verdict === "FAIL") fail++;
      else indeterminate++;
      if (detailFd !== null) {
        const detail =
          verdict.verdict === "PASS"
            ? "PASS"
            : verdict.verdict === "FAIL"
              ? `FAIL ${verdict.cls}`
              : `INDETERMINATE ${verdict.stage}`;
        writeSync(detailFd, `${deps.hashUserIdValue(row.id)} ${detail}\n`);
      }
    }

    const total = bindings.length;
    let summary = `TOTAL=${total} PASS=${pass} FAIL=${fail} INDETERMINATE=${indeterminate}`;
    if (args.limit !== null) summary += ` LIMIT=${args.limit}`;
    emit(summary);
    if (total === 0) return 1;
    return args.limit !== null ? 3 : 0;
  } finally {
    if (detailFd !== null) closeSync(detailFd);
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  // A crash prints one fixed line: an error message could carry a URL or login.
  const crash = () => {
    process.stdout.write("RECHECK=crashed\n");
    process.exit(4);
  };
  process.on("uncaughtException", crash);
  process.on("unhandledRejection", crash);
  main({ argv: process.argv.slice(2), env: process.env, stdout: process.stdout }).then(
    (code) => process.exit(code),
    crash,
  );
}
