/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Second-Bundle Transitive Import-Boundary Gate
 * Prototype (extending `apps/web-platform/.service-role-allowlist`).
 *
 * Why `.service-role-allowlist` alone is insufficient for the Stage-1 executor bundle:
 *   `service-role-allowlist-gate.sh` checks ONLY direct `createServiceClient|getServiceClient`
 *   matches per file. A file that imports `lib/supabase/tenant.ts`, `server/workspace-resolver.ts`,
 *   or `server/crm/crm-tools.ts` passes the direct grep while transitively pulling
 *   `lib/supabase/service.ts` and master signing secrets into the executor bundle.
 *
 * This prototype enforces a strict, fail-closed transitive closure boundary:
 *   1. Closed runtime package allowlist (Node built-ins minus `node:module`/`node:vm` + `zod/v4`).
 *   2. Closed type-only package allowlist (`@anthropic-ai/claude-agent-sdk` may only be `import type`
 *      for pure leaf helpers, or explicitly permitted only on the designated executor runtime entry).
 *   3. Zero transitive edges into forbidden control-plane/secret prefixes or any path listed in
 *      `apps/web-platform/.service-role-allowlist`.
 *   4. Fail-closed `unresolved.length === 0` (CTO T1 dissent: computed `import(expr)`, wildcard
 *      `import.meta.glob`, or unresolvable paths fail the gate).
 *   5. Evasive loader scan on comment-stripped source (`process.getBuiltinModule`, `createRequire`,
 *      `process.dlopen`, `module.require`, `globalThis.require`, `new Function`, `eval`, bracket glob).
 */
import {
  diskReader,
  importClosure,
  moduleEdges,
  stripComments,
  type ModuleEdge,
  type SourceReader,
} from "../approval/source-scan";

const moduleEdgeCache = new Map<string, { readonly src: string; readonly edges: readonly ModuleEdge[] }>();
function cachedModuleEdges(src: string, file: string): readonly ModuleEdge[] {
  const hit = moduleEdgeCache.get(file);
  if (hit !== undefined && hit.src === src) return hit.edges;
  const edges = moduleEdges(src, file);
  moduleEdgeCache.set(file, { src, edges });
  return edges;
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
  /** Runtime external/Node packages permitted inside executor bundle modules. */
  readonly allowedRuntimePackages: ReadonlySet<string>;
  /** Packages permitted ONLY via type-only imports (`!edge.runtime`). */
  readonly typeOnlyPackages: ReadonlySet<string>;
  /** In-repo path prefixes that are strictly forbidden anywhere in the transitive closure. */
  readonly forbiddenModulePrefixes: readonly string[];
  /** Paths listed in `.service-role-allowlist` (normalized relative to `apps/web-platform`). */
  readonly serviceRoleAllowlist: ReadonlySet<string>;
  /** Optional explicit files permitted to import `@anthropic-ai/claude-agent-sdk` at runtime (e.g. `narrate-tool.ts`). */
  readonly runtimeSdkPermittedFiles?: ReadonlySet<string>;
}

export interface SecondBundleAuditResult {
  readonly ok: boolean;
  readonly filesScanned: readonly string[];
  readonly edgeCount: number;
  readonly unresolved: readonly string[];
  readonly violations: readonly BoundaryViolation[];
}

export const DEFAULT_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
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
export const DEFAULT_TYPE_ONLY_PACKAGES = new Set<string>(TYPE_ONLY_PACKAGES_LIST);

export const DEFAULT_FORBIDDEN_MODULE_PREFIXES: readonly string[] = [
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
];

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\bprocess\s*(?:\?\.|\.)\s*dlopen\b|\bprocess\s*\[\s*["'`]dlopen["'`]\s*\]|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|\(\s*require\s*\)|\bnew\s+Function\b|\beval\s*\(|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob/;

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
    allowedRuntimePackages: DEFAULT_ALLOWED_RUNTIME_PACKAGES,
    typeOnlyPackages: DEFAULT_TYPE_ONLY_PACKAGES,
    forbiddenModulePrefixes: DEFAULT_FORBIDDEN_MODULE_PREFIXES,
    serviceRoleAllowlist: loadAllowlist(read),
    runtimeSdkPermittedFiles: new Set(opts?.runtimeSdkPermittedFiles ?? []),
  };
}

function isInRepoSpecifier(spec: string): boolean {
  return spec.startsWith("./") || spec.startsWith("../") || spec.startsWith("@/") || spec.startsWith("/");
}

function isForbiddenFile(file: string, policy: SecondBundlePolicy): boolean {
  if (policy.serviceRoleAllowlist.has(file)) return true;
  return policy.forbiddenModulePrefixes.some(
    (prefix) => file === prefix || file.startsWith(prefix),
  );
}

/**
 * Audit executor-bundle entry files across their full transitive import closure (runtime + types).
 * Fails closed on any forbidden module, forbidden package, `.service-role-allowlist` path,
 * evasive loader token, or unresolved edge (`unresolved.length > 0`).
 *
 * Uses `stopAt` once a forbidden control-plane module is reached (still recording the module
 * itself and its violation) so auditing massive control-plane trees stays fast without weakening
 * soundness on any compliant executor bundle.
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
  const closure = importClosure(entries, read, {
    types: true,
    stopAt: (file) => isForbiddenFile(file, policy),
  });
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
    if (policy.serviceRoleAllowlist.has(file)) {
      violations.push({
        kind: "forbidden-service-role-allowlisted-module",
        file,
        detail: `${file} is listed in apps/web-platform/.service-role-allowlist`,
      });
    }
    for (const prefix of policy.forbiddenModulePrefixes) {
      if (file === prefix || file.startsWith(prefix)) {
        violations.push({
          kind: "forbidden-module",
          file,
          detail: `${file} matches forbidden control-plane prefix ${prefix}`,
        });
        break;
      }
    }

    const src = read(file);
    if (src === undefined) continue;

    // Skip expensive comment-stripping on files already flagged as forbidden control-plane modules.
    if (!isForbiddenFile(file, policy)) {
      const stripped = stripComments(src, file);
      if (EVASIVE_LOADER_RE.test(stripped)) {
        violations.push({
          kind: "evasive-loader",
          file,
          detail: `${file} contains dynamic/evasive module loader construct`,
        });
      }
    }

    for (const edge of cachedModuleEdges(src, file)) {
      if (edge.spec === null || isInRepoSpecifier(edge.spec)) continue;
      if (policy.typeOnlyPackages.has(edge.spec)) {
        const runtimePermitted = policy.runtimeSdkPermittedFiles?.has(file) ?? false;
        if (edge.runtime && !runtimePermitted) {
          violations.push({
            kind: "runtime-import-of-type-only-package",
            file,
            detail: `${file} imports ${edge.spec} at runtime without explicit runtimeSdkPermittedFiles entry`,
          });
        }
        continue;
      }
      if (!policy.allowedRuntimePackages.has(edge.spec)) {
        violations.push({
          kind: "forbidden-package",
          file,
          detail: `${file} imports unallowlisted package ${edge.spec}`,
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
