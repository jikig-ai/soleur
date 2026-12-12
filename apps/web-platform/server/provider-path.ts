import path from "path";
import { isPathInWorkspace } from "./sandbox";

/**
 * File tools permitted to read baked, read-only third-party provider skill packs
 * under `getProvidersPath()` (`/usr/local/share/soleur/providers`). Write tools
 * (`Write`, `Edit`, `NotebookEdit`) are NEVER included (#14052, ADR-346).
 */
export const READ_ONLY_PROVIDER_TOOLS: ReadonlySet<string> = new Set([
  "Read",
  "Glob",
  "Grep",
  "LS",
  "NotebookRead",
]);

/**
 * Returns true iff `toolName` is strictly read-only AND `rawPath` is an absolute
 * path whose canonicalized `realpathSync` target sits inside `providersPath`.
 *
 * Security invariants:
 * - Short-circuits `false` when `providersPath` is empty/unset (prevents
 *   `path.resolve("") === process.cwd()` from opening `/app`).
 * - Requires `path.isAbsolute(rawPath.trim())` so a relative workspace symlink
 *   (`evil -> /etc/passwd`) cannot be anchored against `providersPath`.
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
  if (!providersPath || !providersPath.trim()) return false;
  if (!READ_ONLY_PROVIDER_TOOLS.has(toolName)) return false;
  if (!rawPath) return false;
  const trimmed = rawPath.trim();
  if (!trimmed || !path.isAbsolute(trimmed)) return false;
  return isPathInWorkspace(trimmed, providersPath);
}
