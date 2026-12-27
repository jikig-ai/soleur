/**
 * Shared fixture of the approved-push suites (#14597): a workspace directory with a UUID name and a private `WORKTREE_ROOT`,
 * as production has them. No git helper lives here on purpose, so importing this file does not move a suite to another vitest
 * project. The environment is restored by `cleanup()`.
 */
import { randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

export interface ApprovedPushFixture {
  readonly base: string;
  readonly workspacesRoot: string;
  readonly worktreeRoot: string;
  readonly workspaceId: string;
  /** `<workspacesRoot>/<workspaceId>` (created, empty). */
  readonly ws: string;
  /** `<worktreeRoot>/.soleur-push` (not created: the code under test does that). */
  readonly pushRoot: string;
  /** The `run-*` names under the push root; an absent root is `undefined`, never an empty list that reads as "clean". */
  runDirs(): string[] | undefined;
  cleanup(): void;
}

export function makeApprovedPushFixture(workspaceId: string = randomUUID()): ApprovedPushFixture {
  const base = realpathSync(mkdtempSync(join(tmpdir(), "approved-push-")));
  const workspacesRoot = join(base, "workspaces");
  const worktreeRoot = join(base, "worktrees");
  const ws = join(workspacesRoot, workspaceId);
  mkdirSync(ws, { recursive: true });
  mkdirSync(worktreeRoot, { recursive: true });
  // The runner's own TMPDIR would contain this fixture, and a directory under TMPDIR counts as writable by the agent.
  const tmp = join(base, "tmp");
  mkdirSync(tmp);
  const before = { WORKSPACES_ROOT: process.env.WORKSPACES_ROOT, WORKTREE_ROOT: process.env.WORKTREE_ROOT, TMPDIR: process.env.TMPDIR };
  process.env.WORKSPACES_ROOT = workspacesRoot;
  process.env.WORKTREE_ROOT = worktreeRoot;
  process.env.TMPDIR = tmp;
  const pushRoot = join(worktreeRoot, ".soleur-push");
  return {
    base,
    workspacesRoot,
    worktreeRoot,
    workspaceId,
    ws,
    pushRoot,
    runDirs: () => (existsSync(pushRoot) ? readdirSync(pushRoot).filter((n) => n.startsWith("run-")) : undefined),
    cleanup() {
      for (const [k, v] of Object.entries(before)) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
      }
      rmSync(base, { recursive: true, force: true });
    },
  };
}

/** True where the copy can hold its parents open. In CI `APPROVED_PUSH_LINUX_REQUIRED=1` turns the skip into a failure. */
export const HAS_PROC_FD = existsSync("/proc/self/fd");
if (!HAS_PROC_FD && process.env.APPROVED_PUSH_LINUX_REQUIRED === "1") {
  throw new Error("approved-push suites: /proc/self/fd is required in this environment");
}

/** Open descriptors of this process whose target lies under `prefix` (Linux only). */
export async function openDescriptorsUnder(prefix: string): Promise<string[]> {
  const { readlinkSync } = await import("node:fs");
  const out: string[] = [];
  for (const fd of readdirSync("/proc/self/fd")) {
    try {
      const target = readlinkSync(`/proc/self/fd/${fd}`);
      if (target.startsWith(prefix)) out.push(target);
    } catch {
      // The descriptor of the listing itself is gone by now.
    }
  }
  return out;
}
