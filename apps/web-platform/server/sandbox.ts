import path from "path";

import { kernelRealpathOfTargetSync, kernelRealpathSync } from "./kernel-realpath.mjs";

/** For a refusal by isPathInWorkspace, which does not tell a path outside the workspace from one that does not resolve. */
export const UNRESOLVED_PATH_HINT =
  "A path whose symlinks cannot be resolved is refused too: use the real path, or repair the symlink.";

/**
 * Resolves a file path to its canonical form, following symlinks. A path that does not exist yet (a Write or Edit target)
 * resolves through its deepest existing ancestor.
 *
 * Returns null if the path cannot be safely resolved (ELOOP, EACCES, a link without a target, etc.).
 *
 * TOCTOU note: a race exists between this check and the file operation.
 * Mitigated by bubblewrap sandbox (layer 1) and the fact that the attacker
 * cannot interleave commands within a single tool invocation.
 *
 * @see https://cwe.mitre.org/data/definitions/59.html (CWE-59: Improper Link Resolution)
 * @see CVE-2025-55130 (Node.js Permissions Model symlink bypass)
 */
function resolveRealPath(filePath: string): string | null {
  try {
    return kernelRealpathOfTargetSync(path.resolve(filePath));
  } catch {
    return null; // cannot verify safety -- deny
  }
}

/**
 * Resolves a workspace path to its canonical form.
 * Falls back to path.resolve() only on ENOENT (e.g., test environments
 * with mock paths). Returns null on ELOOP, EACCES, or other errors
 * to maintain fail-closed consistency with resolveRealPath.
 */
function resolveWorkspacePath(workspacePath: string): string | null {
  try {
    return kernelRealpathSync(path.resolve(workspacePath));
  } catch (err: unknown) {
    const code = (err as NodeJS.ErrnoException).code;
    if (code === "ENOENT") {
      return path.resolve(workspacePath);
    }
    return null;
  }
}

/**
 * Checks whether a file path resolves to a location within the workspace.
 *
 * Canonicalizes both paths -- resolving symlinks --
 * then checks containment with a trailing `/` guard to prevent prefix
 * collisions (e.g., /workspaces/user1 must not match /workspaces/user10).
 *
 * A leading `~` (expanded to the process HOME by the CLI's file tools) is refused, and a string with surrounding whitespace is
 * judged in its trimmed form as well, because the CLI trims before it expands (#10455).
 *
 * @see https://cwe.mitre.org/data/definitions/22.html (CWE-22)
 * @see https://cwe.mitre.org/data/definitions/59.html (CWE-59)
 */
export function isPathInWorkspace(
  filePath: string,
  workspacePath: string,
): boolean {
  if (!filePath) return false;

  // The CLI's path expander trims the string BEFORE it expands `~` or tests for an absolute path, so " ~/.claude/x" or
  // " /etc/passwd" is acted on as the trimmed path while a raw-string check would anchor it under the workspace as a
  // relative name. Judge the trimmed form too, and require both to be inside (#10455).
  const trimmed = filePath.trim();
  if (trimmed !== filePath) {
    if (!trimmed) return false;
    if (!isPathInWorkspace(trimmed, workspacePath)) return false;
  }

  // A leading `~` is expanded to the process HOME by the CLI's file tools, so anchoring it under the workspace
  // as a literal `~` directory would approve a read of the shared HOME's persisted CLI state (#10455).
  if (/^~(?:[\\/]|$)/.test(filePath)) return false;

  // 2026-05-06 follow-up to #3353 — Bug A2 in plan
  // 2026-05-06-fix-sidebar-pdf-summarize-out-of-boundary-plan.md.
  //
  // The agent's SDK Query is configured with `cwd = users.workspace_path`,
  // so any `Read({ file_path: "knowledge-base/foo.pdf" })` it emits is
  // workspace-relative. Pre-fix, `resolveRealPath` called `path.resolve()`
  // which uses the Next.js process CWD — divergent from the agent's CWD.
  // The relative path resolved outside the workspace, this function
  // returned false, the sandbox-hook denied with "outside workspace
  // boundary", and the model paraphrased that to the end user (#3376
  // reproduction).
  //
  // Resolve relative paths against `workspacePath` BEFORE realpath so
  // workspace-relative reads succeed. The post-realpath containment
  // check below remains the load-bearing guard against `..`-traversal
  // and absolute-outside escape — a relative path like
  // "../../../etc/passwd" resolves to a real path outside the workspace
  // and fails containment, exactly as it did before.
  const anchored = path.isAbsolute(filePath)
    ? filePath
    : path.resolve(workspacePath, filePath);

  const realPath = resolveRealPath(anchored);
  if (realPath === null) return false;

  const resolvedWorkspace = resolveWorkspacePath(workspacePath);
  if (resolvedWorkspace === null) return false;

  return (
    realPath === resolvedWorkspace ||
    realPath.startsWith(resolvedWorkspace + "/")
  );
}
