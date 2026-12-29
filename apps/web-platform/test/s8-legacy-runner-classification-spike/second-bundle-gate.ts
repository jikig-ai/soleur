/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Second-Bundle Transitive Import-Boundary Gate
 * Prototype (extending `apps/web-platform/.service-role-allowlist`).
 *
 * Enforces a strict, fail-closed transitive closure boundary for Stage-1 executor modules:
 *   1. Closed runtime package allowlist (pure Node built-ins minus `node:module`/`node:vm` + `zod/v4`).
 *   2. Closed type-only package allowlist (`@anthropic-ai/claude-agent-sdk` type-only unless
 *      explicitly listed in `runtimeSdkPermittedFiles`).
 *   3. Canonical path normalization (`path.posix.normalize`) so unnormalized `@/./...`, `@/a//b`,
 *      `@/a/../b`, or leading-`/` absolute-path specifiers cannot bypass `.service-role-allowlist`,
 *      `forbiddenModulePrefixes`, or `stopAt`.
 *   4. Fail-closed `unresolved.length === 0` (CTO T1 dissent: computed `import(expr)`, wildcard
 *      `import.meta.glob`, absolute-path imports, or unresolvable paths fail the gate).
 *   5. JS escape decoding + evasive-loader scan on comment-stripped source (`getBuiltinModule`,
 *      `createRequire`, `process.dlopen`, `process.binding`, `_linkedBinding`, `mainModule`,
 *      bare `require`, direct/indirect `eval`, `Function(...)`, bracket `import.meta["glob"]`).
 */
import path from "node:path";
import {
  diskReader,
  moduleEdges,
  resolveModuleFile,
  resolveSpecifier,
  stripComments,
  type ModuleEdge,
  type SourceReader,
} from "../approval/source-scan";

const moduleEdgeCache = new Map<string, { readonly src: string; readonly edges: readonly ModuleEdge[] }>();
const evasiveScanCache = new Map<string, { readonly src: string; readonly hasEvasive: boolean }>();

function cachedModuleEdges(src: string, file: string): readonly ModuleEdge[] {
  const hit = moduleEdgeCache.get(file);
  if (hit !== undefined && hit.src === src) return hit.edges;
  const edges = moduleEdges(src, file);
  moduleEdgeCache.set(file, { src, edges });
  return edges;
}

function cachedHasEvasiveLoader(src: string, file: string): boolean {
  const hit = evasiveScanCache.get(file);
  if (hit !== undefined && hit.src === src) return hit.hasEvasive;
  const stripped = decodeJsEscapes(stripComments(src, file));
  const hasEvasive = EVASIVE_LOADER_RE.test(stripped);
  evasiveScanCache.set(file, { src, hasEvasive });
  return hasEvasive;
}

export type BoundaryViolationKind =
  | "forbidden-module"
  | "forbidden-service-role-allowlisted-module"
  | "forbidden-package"
  | "runtime-import-of-type-only-package"
  | "unresolved-edge"
  | "evasive-loader";

export interface BoundaryViolation {
  readonly kind: BoundaryViolationKind;
  readonly file: string;
  readonly detail: string;
}

export interface SecondBundlePolicy {
  readonly allowedRuntimePackages: ReadonlySet<string>;
  readonly typeOnlyPackages: ReadonlySet<string>;
  readonly forbiddenModulePrefixes: readonly string[];
  readonly serviceRoleAllowlist: ReadonlySet<string>;
  readonly runtimeSdkPermittedFiles?: ReadonlySet<string>;
}

export interface SecondBundleAuditResult {
  readonly ok: boolean;
  readonly filesScanned: readonly string[];
  readonly edgeCount: number;
  readonly unresolved: readonly string[];
  readonly violations: readonly BoundaryViolation[];
}

export const DEFAULT_ALLOWED_RUNTIME_PACKAGES: ReadonlySet<string> = new Set<string>([
  "node:buffer",
  "node:crypto",
  "node:events",
  "node:net",
  "node:path",
  "node:readline",
  "node:stream",
  "node:tls",
  "node:url",
  "zod",
  "zod/v4",
]);

const TYPE_ONLY_PACKAGES_LIST: readonly string[] = ["@anthropic-ai/claude-agent-sdk"];
export const DEFAULT_TYPE_ONLY_PACKAGES: ReadonlySet<string> = new Set<string>(TYPE_ONLY_PACKAGES_LIST);

export const DEFAULT_FORBIDDEN_MODULE_PREFIXES: readonly string[] = Object.freeze([
  "lib/supabase/",
  "server/byok",
  "server/github-app",
  "server/github-api",
  "server/github/",
  "server/approval/grants",
  "server/approval/service",
  "server/approval/rpc-client",
  "server/dsar-export",
  "server/account-delete",
  "server/email-triage/",
  "server/inngest/",
  "server/cc-dispatcher",
  "server/agent-runner.ts",
  "server/model-relay",
  "server/workspace-resolver",
  "server/kb-semantic-service",
  "server/service-tools",
  "server/routines/",
  "server/workstream/",
  "server/crm/",
  "server/c4-writer",
  "server/push-branch",
]);

/**
 * Decode JS string/template escape forms (line-continuation, `\u{...}`, `\uXXXX`, `\xXX`,
 * and identity backslash escapes) so hex/unicode-obfuscated loader tokens cannot evade scanning.
 */
export function decodeJsEscapes(src: string): string {
  if (!src.includes("\\")) return src;
  return src
    .replace(/\\\r?\n/g, "")
    .replace(
      /\\u\{([0-9a-fA-F]{1,6})\}|\\u([0-9a-fA-F]{4})|\\x([0-9a-fA-F]{2})/g,
      (_m, uBrace: string | undefined, u4: string | undefined, x2: string | undefined) => {
        const hex = uBrace ?? u4 ?? x2 ?? "0";
        const cp = Number.parseInt(hex, 16);
        return Number.isFinite(cp) && cp <= 0x10ffff ? String.fromCodePoint(cp) : "";
      },
    )
    .replace(/\\([^ux0-7])/g, "$1");
}

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\b(?:dlopen|binding|_linkedBinding|mainModule)\b|["'`](?:dlopen|binding|_linkedBinding|mainModule)["'`]|\brequire\b|\beval\b|\bFunction\s*\(|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob/;

function loadAllowlist(read: SourceReader): Set<string> {
  const raw = read(".service-role-allowlist") ?? "";
  const out = new Set<string>();
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    out.add(
      trimmed.startsWith("apps/web-platform/")
        ? trimmed.slice("apps/web-platform/".length)
        : trimmed,
    );
  }
  return out;
}

export function createDefaultSecondBundlePolicy(
  read: SourceReader = diskReader,
  opts?: { readonly runtimeSdkPermittedFiles?: readonly string[] },
): SecondBundlePolicy {
  return {
    allowedRuntimePackages: new Set(DEFAULT_ALLOWED_RUNTIME_PACKAGES),
    typeOnlyPackages: new Set(DEFAULT_TYPE_ONLY_PACKAGES),
    forbiddenModulePrefixes: [...DEFAULT_FORBIDDEN_MODULE_PREFIXES],
    serviceRoleAllowlist: loadAllowlist(read),
    runtimeSdkPermittedFiles: new Set(opts?.runtimeSdkPermittedFiles ?? []),
  };
}

function canonicalizeAppPath(raw: string): string {
  return path.posix.normalize(raw).replace(/^\.\//, "");
}

function isEscapingOrUnnormalizedPath(raw: string, normalized: string): boolean {
  return (
    normalized.startsWith("..") ||
    normalized.startsWith("/") ||
    raw.startsWith("/") ||
    raw.includes("//") ||
    raw !== normalized
  );
}

function isForbiddenFile(file: string, policy: SecondBundlePolicy): boolean {
  const normalized = canonicalizeAppPath(file);
  if (isEscapingOrUnnormalizedPath(file, normalized)) return true;
  if (policy.serviceRoleAllowlist.has(normalized)) return true;
  return policy.forbiddenModulePrefixes.some(
    (prefix) => normalized === prefix || normalized.startsWith(prefix),
  );
}

/**
 * Audit executor-bundle entry files across their full transitive import closure (runtime + types).
 * Fails closed on any forbidden module, forbidden package, `.service-role-allowlist` path,
 * absolute/unnormalized path specifier, evasive loader token, or unresolved edge (`unresolved.length > 0`).
 */
export function auditExecutorBundleBoundary(
  entries: readonly string[],
  baseRead: SourceReader = diskReader,
  policy: SecondBundlePolicy = createDefaultSecondBundlePolicy(baseRead),
): SecondBundleAuditResult {
  const cache = new Map<string, string | undefined>();
  const read: SourceReader = (file) => {
    if (cache.has(file)) return cache.get(file);
    const val = baseRead(file);
    cache.set(file, val);
    return val;
  };
  // Cached BFS matching `source-scan.ts:importClosure(..., { types: true, stopAt })`
  // while reusing `cachedModuleEdges` across repeated gate runs and mutation rows.
  const entrySet = new Set(entries);
  const seen = new Set<string>();
  const edges: Array<[string, string]> = [];
  const unresolved: string[] = [];
  const queue = [...entries];
  while (queue.length > 0) {
    const file = queue.shift() as string;
    if (seen.has(file)) continue;
    seen.add(file);
    if (isForbiddenFile(file, policy) && !entrySet.has(file)) continue;
    const src = read(file);
    if (src === undefined) {
      unresolved.push(`${file}: unreadable`);
      continue;
    }
    for (const e of cachedModuleEdges(src, file)) {
      if (e.spec === null) {
        unresolved.push(`${file}: computed import specifier`);
        continue;
      }
      if (e.glob && /[*?[{!]/.test(e.spec)) {
        unresolved.push(`${file}: glob ${e.spec}`);
        continue;
      }
      const target = resolveModuleFile(file, e.spec, read);
      if (target === null) continue;
      if (target === undefined) {
        unresolved.push(`${file}: unresolved ${e.spec}`);
        continue;
      }
      edges.push([file, target]);
      if (!seen.has(target)) queue.push(target);
    }
  }
  const closure = { files: [...seen].sort(), edges, unresolved };
  const violations: BoundaryViolation[] = [];

  for (const unresolvedEntry of closure.unresolved) {
    const colonIdx = unresolvedEntry.indexOf(":");
    const file = colonIdx > 0 ? unresolvedEntry.slice(0, colonIdx) : unresolvedEntry;
    violations.push({
      kind: "unresolved-edge",
      file,
      detail: unresolvedEntry,
    });
  }

  for (const file of closure.files) {
    const normalized = canonicalizeAppPath(file);
    if (isEscapingOrUnnormalizedPath(file, normalized)) {
      violations.push({
        kind: "forbidden-module",
        file: normalized,
        detail: `${file} uses an unnormalized or escaping app path (canonical: ${normalized})`,
      });
    }
    if (policy.serviceRoleAllowlist.has(normalized)) {
      violations.push({
        kind: "forbidden-service-role-allowlisted-module",
        file: normalized,
        detail: `${normalized} is listed in apps/web-platform/.service-role-allowlist`,
      });
    }
    for (const prefix of policy.forbiddenModulePrefixes) {
      if (normalized === prefix || normalized.startsWith(prefix)) {
        violations.push({
          kind: "forbidden-module",
          file: normalized,
          detail: `${normalized} matches forbidden control-plane prefix ${prefix}`,
        });
        break;
      }
    }

    const src = read(file);
    if (src === undefined) continue;

    // Skip expensive comment-stripping on files already flagged as forbidden control-plane modules.
    if (!isForbiddenFile(file, policy) && cachedHasEvasiveLoader(src, file)) {
      violations.push({
        kind: "evasive-loader",
        file: normalized,
        detail: `${normalized} contains dynamic/evasive module loader construct`,
      });
    }

    for (const edge of cachedModuleEdges(src, file)) {
      if (edge.spec === null) continue;
      if (edge.spec.startsWith("/")) {
        violations.push({
          kind: "forbidden-module",
          file: normalized,
          detail: `${normalized} uses forbidden absolute-path specifier ${edge.spec}`,
        });
        continue;
      }
      // Partition identically to `source-scan.ts:resolveSpecifier` so no specifier slips between closure and package checks.
      if (resolveSpecifier(file, edge.spec) !== null) continue;
      if (policy.typeOnlyPackages.has(edge.spec)) {
        const runtimePermitted = policy.runtimeSdkPermittedFiles?.has(normalized) ?? false;
        if (edge.runtime && !runtimePermitted) {
          violations.push({
            kind: "runtime-import-of-type-only-package",
            file: normalized,
            detail: `${normalized} imports ${edge.spec} at runtime without explicit runtimeSdkPermittedFiles entry`,
          });
        }
        continue;
      }
      if (!policy.allowedRuntimePackages.has(edge.spec)) {
        violations.push({
          kind: "forbidden-package",
          file: normalized,
          detail: `${normalized} imports unallowlisted package ${edge.spec}`,
        });
      }
    }
  }

  return {
    ok: violations.length === 0 && closure.unresolved.length === 0,
    filesScanned: closure.files,
    edgeCount: closure.edges.length,
    unresolved: closure.unresolved,
    violations,
  };
}
