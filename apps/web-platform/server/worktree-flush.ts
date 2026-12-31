/**
 * The executor of ADR-358 (#12870): a one-shot container that ci-deploy.sh starts beside the app, one per root, because every
 * worktree generation has the same path inside a container. It mounts its root read-only and changes nothing.
 *
 *   node dist/server/worktree-flush.cjs count       how many trees under this root hold work the store lacks
 *   node dist/server/worktree-flush.cjs carry-check     which copies the running deploy may delete (#14806, worktree-carry.ts)
 *   node dist/server/worktree-flush.cjs carry-recheck   which of those did not change until the old app had stopped
 *   node dist/server/worktree-flush.cjs self-test   run at image build: the bundle loads and this image's git can do the job
 *
 * `count` prints one line, `WORKTREE_FLUSH_RESULT <json>`, which ci-deploy.sh adds up. It holds totals only. Each tree's own row
 * goes to the container log at `warn`, the lowest level that is shipped to Better Stack.
 *
 * The two carry verbs write workspace ids to the files of this deploy, and nothing about a single copy anywhere else (CLO A9): the
 * container has no log driver, Sentry gets no event from them, and the output holds one closed word for the host.
 */
// First, as in index.ts: Sentry has to start before anything it instruments.
import "../sentry.server.config";

import * as Sentry from "@sentry/nextjs";
import { execFileSync } from "node:child_process";
import { appendFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { createServiceClient } from "@/lib/supabase/service";
import { installCrashHandlers } from "./crash-handlers";
import { listGitDataStore } from "./git-data-client";
import { isFlushGeneration, type FlushCopy, type StoreListing } from "./git-data-flush-refs";
import { readGitDataKeyEnv } from "./git-data-key";
import { hasWorkspaceErasureTombstone } from "./git-data-markers";
import { resolveGitDataHostKeyPin } from "./git-data-replication";
import { GIT_HARDENING_ENV } from "./inngest/functions/_git-hardening";
import { describeHostIdentity } from "./host-identity";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";
import { readRepoDisconnectedAtForCarry } from "./workspace-disconnect-record";
import { isGitDataStoreEnabled } from "./workspace-resolver";
import { workspaceTreeErasureOwnerGone } from "./workspace-tree-erasure-ledger";
import { defaultRootProofSys, mountedOnWorkspacesMapper } from "./workspaces-mount";
import { checkCopies, recheckCopies } from "./worktree-carry";
import { countRoot, type CountResult, type CountUnknownReason, type OwnerRead } from "./worktree-flush-count";
import { WORKTREE_ROOT_DEFAULT } from "./worktree-root-default";
import { snapshotWorkspace } from "./worktree-snapshot";

const FEATURE = "worktree-flush";
const DB_TIMEOUT_MS = 15_000;
const SENTRY_CLOSE_MS = 5_000;
/** Listings that fail one after the other before the store counts as down and the other trees are not asked for. */
const STORE_DOWN_AFTER = 3;
const log = createChildLogger(FEATURE);

function withTimeout<T>(work: PromiseLike<T>): Promise<T> {
  let timer: NodeJS.Timeout | undefined;
  const limit = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new Error("database read timed out")), DB_TIMEOUT_MS);
  });
  return Promise.race([Promise.resolve(work), limit]).finally(() => clearTimeout(timer));
}

async function readOwner(workspaceId: string): Promise<OwnerRead> {
  const service = createServiceClient();
  if (await withTimeout(workspaceTreeErasureOwnerGone(service, workspaceId))) return { gone: true };
  const { count, error } = await withTimeout(
    service.from("workspace_members").select("user_id", { count: "exact", head: true }).eq("workspace_id", workspaceId),
  );
  if (error || typeof count !== "number") throw new Error("workspace_members read failed");
  return { gone: false, members: count };
}

/** What makes any number from this container meaningless, or `null`. */
function configFault(host: string): CountUnknownReason | null {
  const identity = describeHostIdentity();
  if (identity.source !== "web-host-key" || identity.id !== host) return "host_unverified";
  if (!isGitDataStoreEnabled()) return "store_disabled";
  resolveGitDataHostKeyPin(); // throws when it is absent or malformed
  return readGitDataKeyEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY") ? null : "config_missing";
}

const generationRoot = (): string => process.env.WORKTREE_ROOT || WORKTREE_ROOT_DEFAULT;

/** What the count and the carry check have in common, or why nothing this container finds out would mean anything. */
function readers() {
  const copy: FlushCopy = { host: process.env.SOLEUR_FLUSH_HOST ?? "", generation: process.env.SOLEUR_FLUSH_GENERATION ?? "" };
  const scratchDir = process.env.SOLEUR_FLUSH_SCRATCH ?? "";
  const root = copy.generation === "workspaces" ? process.env.WORKSPACES_ROOT || "/workspaces" : generationRoot();
  let fault: CountUnknownReason | null = "config_missing";
  if (isFlushGeneration(copy.generation) && scratchDir.startsWith("/")) {
    try {
      fault = configFault(copy.host);
    } catch {
      /* config_missing */
    }
  }
  let listing: StoreListing | undefined;
  let failures = 0;
  const listStore = async (workspaceId: string): Promise<StoreListing> => {
    if (listing !== undefined && failures >= STORE_DOWN_AFTER) return listing;
    listing = await listGitDataStore(workspaceId);
    failures = listing.kind === "failed" ? failures + 1 : 0;
    return listing;
  };
  const rootProof = (): CountUnknownReason | null => (mountedOnWorkspacesMapper(root, defaultRootProofSys) ? null : "root_not_mounted");
  return { fault, copy, root, scratchDir, listStore, rootProof, owner: readOwner };
}

async function count(): Promise<CountResult> {
  const { fault, ...deps } = readers();
  const { copy } = deps;
  if (fault !== null) return { status: "unknown", copy, reason: fault };
  return await countRoot({
    ...deps,
    tombstoned: hasWorkspaceErasureTombstone,
    emitRow: (row) => log.warn({ op: "worktree-flush-count-tree", host: copy.host, generation: copy.generation, ...row }, "worktree flush count: tree"),
  });
}

/** The files of the running deploy, one set per generation. The root helper of infra/ci-deploy.sh reads them. */
function carryFile(suffix: "" | ".same"): string {
  const dir = process.env.SOLEUR_CARRY_DIR ?? "";
  const generation = process.env.SOLEUR_FLUSH_GENERATION ?? "";
  if (!dir.startsWith("/") || !isFlushGeneration(generation)) throw new Error("carry: no place for the verdicts");
  return join(dir, `${generation}${suffix}`);
}

/** Each line is on disk before the next copy is read: the host ends this container when the time is up. */
function lineWriter(path: string): (line: string) => void {
  writeFileSync(path, "", { flag: "wx", mode: 0o600 });
  return (line) => appendFileSync(path, `${line}\n`);
}

/** A closed word for the host: `complete`, or why some copies have no verdict. */
async function carry(verb: "carry-check" | "carry-recheck"): Promise<string> {
  const seconds = Number(process.env.SOLEUR_CARRY_SECONDS || Number.NaN);
  if (!(seconds > 0) || !isFlushGeneration(process.env.SOLEUR_FLUSH_GENERATION ?? "")) return "config_missing";
  const deadline = Date.now() + seconds * 1000;
  if (verb === "carry-recheck") {
    recheckCopies({ root: generationRoot(), verdicts: readFileSync(carryFile(""), "utf8"), deadline, write: lineWriter(carryFile(".same")) });
    return "complete";
  }
  const { fault, ...deps } = readers();
  if (fault !== null) return fault;
  return (await checkCopies({ ...deps, disconnectedAt: readRepoDisconnectedAtForCarry, deadline, write: lineWriter(carryFile("")) })) ?? "complete";
}

/** A repository with one unsaved file, read twice: the same sha both times, and not clean. */
async function selfTest(): Promise<void> {
  const dir = mkdtempSync(join(tmpdir(), "worktree-flush-"));
  try {
    const treeDir = join(dir, "tree");
    const scratchDir = join(dir, "scratch");
    mkdirSync(treeDir);
    mkdirSync(scratchDir);
    execFileSync("git", ["init", "-q", "--template=", treeDir], { stdio: "pipe", env: { PATH: process.env.PATH, HOME: dir, ...GIT_HARDENING_ENV } as unknown as NodeJS.ProcessEnv });
    writeFileSync(join(treeDir, "file"), "unsaved\n");
    const read = async (): Promise<string> => {
      const { units } = await snapshotWorkspace({ treeDir, scratchDir, savedTips: [] });
      if (units.length !== 1 || units[0].state !== "unsaved") throw new Error(`self-test: ${JSON.stringify(units)}`);
      return units[0].sha;
    };
    if ((await read()) !== (await read())) throw new Error("self-test: the snapshot is not reproducible");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

async function main(verb: string | undefined): Promise<number> {
  if (verb === "self-test") {
    await selfTest();
    process.stdout.write("WORKTREE_FLUSH_SELF_TEST_OK\n");
    return 0;
  }
  if (verb === "carry-check" || verb === "carry-recheck") {
    Sentry.getGlobalScope().addEventProcessor(() => null);
    const word = await carry(verb);
    await new Promise<void>((resolve, reject) => {
      process.stdout.write(`WORKTREE_CARRY_CHECK ${word}\n`, (err) => (err ? reject(err) : resolve()));
    });
    return word === "complete" ? 0 : 3;
  }
  if (verb !== "count") {
    process.stderr.write("usage: worktree-flush.cjs count|carry-check|carry-recheck|self-test\n");
    return 2;
  }
  const result = await count();
  if (result.status === "complete") {
    log.warn({ op: "worktree-flush-count-root", ...result.copy, ...result.totals }, "worktree flush count: root");
  } else {
    reportSilentFallback(null, {
      feature: FEATURE,
      op: "worktree-flush-count-unknown",
      message: "worktree flush count: a root could not be counted",
      extra: { ...result.copy, reason: result.reason },
    });
  }
  await Sentry.close(SENTRY_CLOSE_MS);
  // Last, and only when it reached the pipe: a truncated line has to read as a missing one.
  await new Promise<void>((resolve, reject) => {
    process.stdout.write(`WORKTREE_FLUSH_RESULT ${JSON.stringify(result)}\n`, (err) => (err ? reject(err) : resolve()));
  });
  return result.status === "complete" ? 0 : 3;
}

installCrashHandlers();
// The owner read has the workspace id in its URL, and Sentry keeps the URL of every request as a breadcrumb. No event of this
// process may carry them.
Sentry.getGlobalScope().addEventProcessor((event) => {
  delete event.breadcrumbs;
  return event;
});
main(process.argv[2]).then(
  (code) => process.exit(code),
  async (err: unknown) => {
    reportSilentFallback(err, { feature: FEATURE, op: "worktree-flush-executor-failed", message: "worktree flush executor failed" });
    await Sentry.close(SENTRY_CLOSE_MS).catch(() => undefined);
    process.exit(1);
  },
);
