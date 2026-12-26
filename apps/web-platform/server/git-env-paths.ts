/**
 * Which directories the agent can write, and whether the environment a server-side git child gets resolves programs or trust
 * stores from one of them. Shared by the two creators of a server-owned git directory: `git-isolated-push-dir.ts` (knowledge-base
 * sync) and `approved-push-store.ts` (approved push). It only answers; each creator throws its own refusal.
 */
import { basename, dirname, isAbsolute, join, sep } from "node:path";

import { AGENT_SESSION_TMP_ROOT } from "./agent-session-tmp";
import { isUnder } from "./git-hardened-env";
import { kernelRealpathSync } from "./kernel-realpath.mjs";
import { WORKTREE_ROOT_DEFAULT } from "./worktree-root-default";

const WORKSPACES_ROOT_DEFAULT = "/workspaces";

/**
 * Resolve through symlinks: the path itself when it exists, else its deepest existing ancestor plus the missing tail (a missing
 * leaf under a symlinked directory still lands where the link points, and the agent could create it).
 */
function resolveIfExists(p: string): string {
  const tail: string[] = [];
  let probe = p;
  for (;;) {
    try {
      return tail.length === 0 ? kernelRealpathSync(probe) : join(kernelRealpathSync(probe), ...tail.reverse());
    } catch {
      const parent = dirname(probe);
      if (parent === probe) return p;
      tail.push(basename(probe));
      probe = parent;
    }
  }
}

/**
 * The ONE list of directories the agent can write (or that hold other tenants' trees), used for BOTH the `HOME` placement check
 * and the `PATH` / `SSL_CERT_*` check: the resolved workspace, the forwarded `TMPDIR`, the CLI session tmp root, the workspaces
 * root and the worktree root. The sandbox's own set is `workspaceTenantDenyRoots()` (server/workspace-resolver.ts); importing that
 * module pulls in the error reporter, so this mirrors its two environment variables and the workspaces default (the worktree
 * default is imported from the shared leaf ./worktree-root-default, which imports nothing). A test pins it ONE WAY only:
 * the mirror must contain every root `workspaceTenantDenyRoots()` returns (a third sandbox root fails the test; a stale extra root
 * in the mirror does not), and it covers two environment settings. The mirror also differs on a bad value: the sandbox function
 * throws for a root of "/" or a relative root, while the mirror skips "/" (a root of "/" would put everything under it) and keeps
 * a relative one. Each root is listed as written and, when it exists, resolved.
 */
export function agentWritableRoots(ws: string): string[] {
  const raw = [
    ws,
    AGENT_SESSION_TMP_ROOT,
    process.env.WORKSPACES_ROOT || WORKSPACES_ROOT_DEFAULT,
    process.env.WORKTREE_ROOT || WORKTREE_ROOT_DEFAULT,
  ];
  if (process.env.TMPDIR && isAbsolute(process.env.TMPDIR)) raw.push(process.env.TMPDIR);
  const out = new Set<string>();
  for (const r of raw) {
    const trimmed = r.length > 1 ? r.replace(/\/+$/, "") : r;
    if (trimmed === "" || trimmed === sep) continue; // a root of "/" would put everything under it; it is never a tenant root
    out.add(trimmed);
    out.add(resolveIfExists(trimmed));
  }
  return [...out];
}

/** True when `path`, as written or resolved through symlinks, is at or under any of `roots`. */
export function underAny(path: string, roots: readonly string[]): boolean {
  const resolved = resolveIfExists(path);
  return roots.some((root) => isUnder(resolved, root) || isUnder(path, root));
}

/** False when an absolute entry of `PATH`, `SSL_CERT_FILE` or `SSL_CERT_DIR` lies under one of `roots`: the child would resolve it there. */
export function envPathsAreSafe(roots: readonly string[]): boolean {
  const candidates: string[] = [];
  for (const entry of (process.env.PATH ?? "").split(":")) if (entry && isAbsolute(entry)) candidates.push(entry);
  for (const v of [process.env.SSL_CERT_FILE, process.env.SSL_CERT_DIR]) if (v && isAbsolute(v)) candidates.push(v);
  return !candidates.some((c) => underAny(c, roots));
}
