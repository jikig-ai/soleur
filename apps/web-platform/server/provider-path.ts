import path from "node:path";
import { isPathInWorkspace } from "./sandbox";

/**
 * File tools permitted to read baked, read-only third-party provider skill packs
 * under `getProvidersPath()` (`/usr/local/share/soleur/providers`). Write tools
 * (`Write`, `Edit`, `NotebookEdit`) are NEVER included (#14052, ADR-347).
 */
export const READ_ONLY_PROVIDER_TOOLS: ReadonlySet<string> = new Set([
  "Read",
  "Glob",
  "Grep",
  "LS",
  "NotebookRead",
]);

/**
 * Returns true iff `toolName` is strictly read-only AND `rawPath` is an exact
 * (unpadded) absolute path whose canonicalized `realpathSync` target sits
 * inside `providersPath`.
 *
 * Security invariants:
 * - Short-circuits `false` when `providersPath` is empty/unset or non-absolute
 *   (prevents `path.resolve("") === process.cwd()` from opening `/app`).
 * - Requires `rawPath === rawPath.trim()` AND `path.isAbsolute(rawPath)` so
 *   neither leading-whitespace ambiguity (#10455) nor a relative workspace
 *   symlink (`evil -> /etc/passwd`) can be anchored against `providersPath`.
 * - Intended to be called per-field inside `pathFieldsEscape` so every path
 *   field in a multi-field call is checked independently (#10455).
 *
 * Kept in its own module (separate from `./sandbox`) so the 40+ unit tests
 * that stub `vi.mock("../server/sandbox", () => ({ isPathInWorkspace }))`
 * do not break when evaluating out-of-workspace denies.
 */
export function isReadOnlyProviderPath(
  toolName: string,
  rawPath: string,
  providersPath: string | undefined,
): boolean {
  if (!providersPath || !path.isAbsolute(providersPath)) return false;
  if (!READ_ONLY_PROVIDER_TOOLS.has(toolName)) return false;
  if (!rawPath || rawPath !== rawPath.trim() || !path.isAbsolute(rawPath)) {
    return false;
  }
  return isPathInWorkspace(rawPath, providersPath);
}
