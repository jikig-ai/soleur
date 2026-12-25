import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { closeSync, existsSync, fstatSync, mkdtempSync, openSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import ts from "typescript";

import { reportSilentFallback } from "@/server/observability";
import type { RecheckDeps } from "@/scripts/recheck-repo-bindings";

// Post-deploy re-check of existing repo bindings (authorization hardening on the
// repo-setup path). Two parts:
//   1. Guard 1 — an AST scan proving the script, shared core, scheduled cron,
//      and the two helper modules they reach (`server/github-login.ts`,
//      `server/reachable-installations.ts`) contain no statement that can write:
//      strict per-file import allowlists plus a deny-list of DB/Auth/Storage/
//      Functions/Inngest/Node-builtin mutating names, dynamic/reflective calls,
//      and string-keyed or assertion-wrapped element-access escapes.
//      Threat model: accidental regression across the 5 directly scanned files.
//      Deeper shared infrastructure modules (`server/github-app.ts`,
//      `_cron-shared.ts`, `customer-bindings.ts`, `ops-bindings.ts`,
//      `client.ts`, plus leaf/logging modules `event-id.ts`, `github-repo-parse.ts`,
//      `userid-pseudonymize.ts`, `service.ts`, `observability.ts`, `logger.ts`)
//      are intentionally outside this 5-file AST scan (they perform bounded
//      substrate writes such as ephemeral `POST /access_tokens`, Sentry
//      heartbeats, and `routine_runs` telemetry).
//   2. The script's behaviour, run in-process through `main()` with injected
//      helpers, synthetic ids and synthetic repository URLs.

const APP_ROOT = resolve(__dirname, "..");
const SCRIPT_PATH = join(APP_ROOT, "scripts/recheck-repo-bindings.ts");
const CORE_PATH = join(APP_ROOT, "server/repo-binding-recheck.ts");
const CRON_PATH = join(APP_ROOT, "server/inngest/functions/cron-repo-binding-recheck.ts");
const SCANNED_MODULES = [
  join(APP_ROOT, "server/github-login.ts"),
  join(APP_ROOT, "server/reachable-installations.ts"),
];

// ---------------------------------------------------------------------------
// Guard 1 — committed constants
// ---------------------------------------------------------------------------

type AllowlistSpec = readonly string[] | null | { readonly defaultOnly: true };

const SCRIPT_IMPORT_ALLOWLIST: Readonly<Record<string, AllowlistSpec>> = {
  "node:fs": ["openSync", "writeSync", "closeSync", "realpathSync"],
  "node:path": null,
  "node:os": ["tmpdir"],
  "@/server/reachable-installations": ["checkBindingAuthority"],
  "@/server/github-repo-parse": ["parseGithubOwnerRepoStrict"],
  "@/server/github-app": ["checkAppAuth"],
  "@/server/userid-pseudonymize": ["hashUserIdValue"],
  "@/lib/supabase/service": ["createServiceClient"],
  "@/server/repo-binding-recheck": [
    "runRepoBindingRecheck",
    "BindingVerdict",
  ],
};

const CORE_IMPORT_ALLOWLIST: Readonly<Record<string, AllowlistSpec>> = {
  "@/server/reachable-installations": [
    "BINDING_AUTHORITY_DEADLINE_MS",
    "checkBindingAuthority",
  ],
  "@/server/github-repo-parse": ["parseGithubOwnerRepoStrict"],
};

const CRON_IMPORT_ALLOWLIST: Readonly<Record<string, AllowlistSpec>> = {
  pino: { defaultOnly: true },
  "@/server/inngest/client": ["inngest"],
  "@/lib/supabase/service": ["createServiceClient"],
  "@/server/github-app": ["checkAppAuth"],
  "@/server/reachable-installations": ["checkBindingAuthority"],
  "@/server/github-repo-parse": ["parseGithubOwnerRepoStrict"],
  "@/server/observability": ["reportSilentFallback"],
  "@/server/repo-binding-recheck": [
    "RECHECK_SENTRY_FEATURE",
    "runRepoBindingRecheck",
    "RecheckRunResult",
  ],
  "@/server/inngest/event-id": ["eventIdOf"],
  "./_cron-shared": ["postSentryHeartbeat", "HandlerArgs"],
};

const DENIED_NAMES: readonly string[] = [
  "insert",
  "update",
  "upsert",
  "delete",
  "rpc",
  "functions",
  "invoke",
  "getBuiltinModule",
  "require",
  "Reflect",
  "call",
  "apply",
  "eval",
  "Function",
  "globalThis",
  "global",
  "constructor",
  "bind",
  "deleteUser",
  "updateUserById",
  "createUser",
  "inviteUserByEmail",
  "generateLink",
  "signOut",
  "deleteFactor",
  "createClient",
  "updateClient",
  "deleteClient",
  "regenerateClientSecret",
  "createProvider",
  "updateProvider",
  "deleteProvider",
  "signUp",
  "updateUser",
  "signInAnonymously",
  "resetPasswordForEmail",
  "linkIdentity",
  "unlinkIdentity",
  "resend",
  "reauthenticate",
  "storage",
  "upload",
  "uploadToSignedUrl",
  "remove",
  "move",
  "copy",
  "createBucket",
  "deleteBucket",
  "emptyBucket",
  "destination",
  "transport",
];

const MODULE_IMPORT_ALLOWLIST: Readonly<Record<string, Readonly<Record<string, AllowlistSpec>>>> = {
  "server/github-login.ts": {
    "@/server/logger": null,
    "@/server/observability": ["reportSilentFallback"],
  },
  "server/reachable-installations.ts": {
    "@/server/github-app": [
      "awaitWithSignal",
      "checkCallerRepoWriteAccess",
      "findInstallationForLoginDetailed",
      "findRepoInstallation",
      "probeOrgMembership",
      "generateInstallationToken",
    ],
    "@/server/observability": ["reportSilentFallback"],
    "@/server/covered-probe": ["COVERED_PROBE_STAGE"],
    "@/server/github-login": ["resolveGithubLoginForUser", "GithubLoginForUserResult"],
    "@/server/github/app-private-key": ["AppKind"],
    "@/server/github/customer-bindings": ["assertCustomerInstallationBound"],
    "@/server/github/installation-errors": ["isInstallationBindingRefusalError"],
    "@/server/github/ops-bindings": ["assertOpsInstallationAllowed"],
  },
};

// ---------------------------------------------------------------------------
// Guard 1 — scanner
// ---------------------------------------------------------------------------

function parse(source: string, fileName: string): { sf: ts.SourceFile; syntaxErrors: number } {
  const sf = ts.createSourceFile(fileName, source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
  const diagnostics = (sf as unknown as { parseDiagnostics?: readonly ts.Diagnostic[] }).parseDiagnostics ?? [];
  return { sf, syntaxErrors: diagnostics.length };
}

function unwrapExpr(node: ts.Expression): ts.Expression {
  let n = node;
  for (;;) {
    if (ts.isParenthesizedExpression(n)) {
      n = n.expression;
    } else if (
      ts.isNonNullExpression(n) ||
      ts.isAsExpression(n) ||
      ts.isTypeAssertionExpression(n) ||
      ts.isSatisfiesExpression(n)
    ) {
      n = n.expression;
    } else {
      return n;
    }
  }
}

function isStringLikeExpr(node: ts.Expression): boolean {
  const n = unwrapExpr(node);
  if (
    ts.isStringLiteral(n) ||
    ts.isNoSubstitutionTemplateLiteral(n) ||
    ts.isTemplateExpression(n)
  ) {
    return true;
  }
  if (ts.isBinaryExpression(n) && n.operatorToken.kind === ts.SyntaxKind.PlusToken) {
    return isStringLikeExpr(n.left) || isStringLikeExpr(n.right);
  }
  return false;
}

function calleeName(expr: ts.Expression): string | null {
  const e = unwrapExpr(expr);
  if (ts.isIdentifier(e)) return e.text;
  if (ts.isPropertyAccessExpression(e)) return e.name.text;
  return null;
}

/** Deny-list violations: mutating names, element-access escapes, dynamic imports, reflective calls. */
function denyListViolations(sf: ts.SourceFile, extraDenied: readonly string[]): string[] {
  const denied = new Set([...DENIED_NAMES, ...extraDenied]);
  const out: string[] = [];
  const visit = (node: ts.Node) => {
    if ((ts.isIdentifier(node) || ts.isPrivateIdentifier(node)) && denied.has(node.text)) {
      out.push(`denied name ${node.text}`);
    }
    if (ts.isCallExpression(node) || ts.isNewExpression(node)) {
      if (node.expression.kind === ts.SyntaxKind.ImportKeyword) out.push("dynamic import");
      if (ts.isElementAccessExpression(unwrapExpr(node.expression))) out.push("element-access call");
    }
    if (
      ts.isTaggedTemplateExpression(node) &&
      ts.isElementAccessExpression(unwrapExpr(node.tag))
    ) {
      out.push("element-access call");
    }
    if (ts.isElementAccessExpression(node) && isStringLikeExpr(node.argumentExpression)) {
      out.push("string-keyed element-access");
    }
    if (
      ts.isBindingElement(node) &&
      node.propertyName &&
      (ts.isStringLiteral(node.propertyName) || ts.isComputedPropertyName(node.propertyName))
    ) {
      out.push("string/computed destructuring");
    }
    if (ts.isImportEqualsDeclaration(node)) out.push("import-equals");
    ts.forEachChild(node, visit);
  };
  visit(sf);
  return out;
}

const SCRIPT_ONLY_DENIED_NAMES: readonly string[] = ["fetch", "githubFetch"];
const CORE_ONLY_DENIED_NAMES: readonly string[] = [
  "fetch",
  "githubFetch",
  "createServiceClient",
  "getServiceClient",
];
const CRON_ONLY_DENIED_NAMES: readonly string[] = [
  "fetch",
  "githubFetch",
  "send",
  "sendSignal",
  "sendEvent",
  "publish",
];
const MODULE_ONLY_DENIED_NAMES: readonly string[] = ["fetch", "githubFetch"];

function importViolationsForAllowlist(
  sf: ts.SourceFile,
  allowlist: Readonly<Record<string, AllowlistSpec>>,
): string[] {
  const out: string[] = [];
  for (const stmt of sf.statements) {
    if (ts.isExportDeclaration(stmt) && stmt.moduleSpecifier) out.push("re-export");
    if (!ts.isImportDeclaration(stmt)) continue;
    const spec = (stmt.moduleSpecifier as ts.StringLiteral).text;
    if (!Object.hasOwn(allowlist, spec)) {
      out.push(`import from ${spec}`);
      continue;
    }
    const allowed = allowlist[spec];
    const clause = stmt.importClause;
    if (!clause) {
      out.push(`side-effect import ${spec}`);
      continue;
    }
    const isDefaultOnly =
      allowed !== null &&
      typeof allowed === "object" &&
      "defaultOnly" in allowed &&
      allowed.defaultOnly === true;
    if (isDefaultOnly) {
      if (!clause.name) out.push(`non-default import from ${spec}`);
      if (clause.namedBindings) out.push(`named/namespace import from ${spec}`);
      continue;
    }
    if (clause.name && allowed !== null) out.push(`default import from ${spec}`);
    const bindings = clause.namedBindings;
    if (!bindings) continue;
    if (!ts.isNamedImports(bindings)) {
      out.push(`namespace import from ${spec}`);
      continue;
    }
    for (const el of bindings.elements) {
      const imported = (el.propertyName ?? el.name).text;
      if (Array.isArray(allowed) && !allowed.includes(imported)) {
        out.push(`import ${imported} from ${spec}`);
      }
    }
  }
  return out;
}

function callsNamedCallee(sf: ts.SourceFile, name: string): boolean {
  let found = false;
  const visit = (node: ts.Node) => {
    if (ts.isCallExpression(node) && calleeName(node.expression) === name) {
      found = true;
    }
    if (!found) ts.forEachChild(node, visit);
  };
  visit(sf);
  return found;
}

/** Guard 1 over the script source; `null` = the file is missing. */
function scanScript(source: string | null): string[] {
  if (source === null) return ["script missing"];
  const { sf, syntaxErrors } = parse(source, "recheck-repo-bindings.ts");
  const out: string[] = [];
  if (syntaxErrors > 0 || sf.statements.length === 0) out.push("script does not parse");
  if (!callsNamedCallee(sf, "runRepoBindingRecheck")) {
    out.push("script does not call runRepoBindingRecheck");
  }
  out.push(...importViolationsForAllowlist(sf, SCRIPT_IMPORT_ALLOWLIST));
  out.push(...denyListViolations(sf, SCRIPT_ONLY_DENIED_NAMES));
  return out;
}

/** Guard 1 over the shared read-only core; `null` = the file is missing. */
function scanCore(source: string | null): string[] {
  if (source === null) return ["core missing"];
  const { sf, syntaxErrors } = parse(source, "repo-binding-recheck.ts");
  const out: string[] = [];
  if (syntaxErrors > 0 || sf.statements.length === 0) out.push("core does not parse");
  if (!callsNamedCallee(sf, "checkBindingAuthority")) {
    out.push("core does not call checkBindingAuthority");
  }
  out.push(...importViolationsForAllowlist(sf, CORE_IMPORT_ALLOWLIST));
  out.push(...denyListViolations(sf, CORE_ONLY_DENIED_NAMES));
  return out;
}

/** Guard 1 over the scheduled Inngest cron; `null` = the file is missing. */
function scanCron(source: string | null): string[] {
  if (source === null) return ["cron missing"];
  const { sf, syntaxErrors } = parse(source, "cron-repo-binding-recheck.ts");
  const out: string[] = [];
  if (syntaxErrors > 0 || sf.statements.length === 0) out.push("cron does not parse");
  if (!callsNamedCallee(sf, "runRepoBindingRecheck")) {
    out.push("cron does not call runRepoBindingRecheck");
  }
  out.push(...importViolationsForAllowlist(sf, CRON_IMPORT_ALLOWLIST));
  out.push(...denyListViolations(sf, CRON_ONLY_DENIED_NAMES));
  return out;
}

/** Guard 1 over an allowlisted server module the script reaches. */
function scanModule(source: string, fileName: string): string[] {
  const { sf, syntaxErrors } = parse(source, fileName);
  const out: string[] = [];
  if (syntaxErrors > 0 || sf.statements.length === 0) out.push("module does not parse");
  const key = Object.keys(MODULE_IMPORT_ALLOWLIST).find((k) => fileName.endsWith(k));
  if (!key) {
    out.push(`no module import allowlist for ${fileName}`);
  } else {
    out.push(...importViolationsForAllowlist(sf, MODULE_IMPORT_ALLOWLIST[key]));
  }
  out.push(...denyListViolations(sf, MODULE_ONLY_DENIED_NAMES));
  return out;
}

function readOrNull(path: string): string | null {
  return existsSync(path) ? readFileSync(path, "utf8") : null;
}

describe("Guard 1 — the re-check script, core, cron, and helpers perform zero writes", () => {
  const script = readOrNull(SCRIPT_PATH);
  const core = readOrNull(CORE_PATH);
  const cron = readOrNull(CRON_PATH);

  test("harness: the committed constants are the reviewed literals and non-empty", () => {
    expect(DENIED_NAMES).toEqual([
      "insert",
      "update",
      "upsert",
      "delete",
      "rpc",
      "functions",
      "invoke",
      "getBuiltinModule",
      "require",
      "Reflect",
      "call",
      "apply",
      "eval",
      "Function",
      "globalThis",
      "global",
      "constructor",
      "bind",
      "deleteUser",
      "updateUserById",
      "createUser",
      "inviteUserByEmail",
      "generateLink",
      "signOut",
      "deleteFactor",
      "createClient",
      "updateClient",
      "deleteClient",
      "regenerateClientSecret",
      "createProvider",
      "updateProvider",
      "deleteProvider",
      "signUp",
      "updateUser",
      "signInAnonymously",
      "resetPasswordForEmail",
      "linkIdentity",
      "unlinkIdentity",
      "resend",
      "reauthenticate",
      "storage",
      "upload",
      "uploadToSignedUrl",
      "remove",
      "move",
      "copy",
      "createBucket",
      "deleteBucket",
      "emptyBucket",
      "destination",
      "transport",
    ]);
    expect(SCRIPT_ONLY_DENIED_NAMES).toEqual(["fetch", "githubFetch"]);
    expect(CORE_ONLY_DENIED_NAMES).toEqual([
      "fetch",
      "githubFetch",
      "createServiceClient",
      "getServiceClient",
    ]);
    expect(CRON_ONLY_DENIED_NAMES).toEqual([
      "fetch",
      "githubFetch",
      "send",
      "sendSignal",
      "sendEvent",
      "publish",
    ]);
    expect(MODULE_ONLY_DENIED_NAMES).toEqual(["fetch", "githubFetch"]);
    expect(SCRIPT_IMPORT_ALLOWLIST).toEqual({
      "node:fs": ["openSync", "writeSync", "closeSync", "realpathSync"],
      "node:path": null,
      "node:os": ["tmpdir"],
      "@/server/reachable-installations": ["checkBindingAuthority"],
      "@/server/github-repo-parse": ["parseGithubOwnerRepoStrict"],
      "@/server/github-app": ["checkAppAuth"],
      "@/server/userid-pseudonymize": ["hashUserIdValue"],
      "@/lib/supabase/service": ["createServiceClient"],
      "@/server/repo-binding-recheck": ["runRepoBindingRecheck", "BindingVerdict"],
    });
    expect(CORE_IMPORT_ALLOWLIST).toEqual({
      "@/server/reachable-installations": [
        "BINDING_AUTHORITY_DEADLINE_MS",
        "checkBindingAuthority",
      ],
      "@/server/github-repo-parse": ["parseGithubOwnerRepoStrict"],
    });
    expect(CRON_IMPORT_ALLOWLIST).toEqual({
      pino: { defaultOnly: true },
      "@/server/inngest/client": ["inngest"],
      "@/lib/supabase/service": ["createServiceClient"],
      "@/server/github-app": ["checkAppAuth"],
      "@/server/reachable-installations": ["checkBindingAuthority"],
      "@/server/github-repo-parse": ["parseGithubOwnerRepoStrict"],
      "@/server/observability": ["reportSilentFallback"],
      "@/server/repo-binding-recheck": [
        "RECHECK_SENTRY_FEATURE",
        "runRepoBindingRecheck",
        "RecheckRunResult",
      ],
      "@/server/inngest/event-id": ["eventIdOf"],
      "./_cron-shared": ["postSentryHeartbeat", "HandlerArgs"],
    });
    expect(SCANNED_MODULES).toEqual([
      join(APP_ROOT, "server/github-login.ts"),
      join(APP_ROOT, "server/reachable-installations.ts"),
    ]);
    expect(Object.keys(MODULE_IMPORT_ALLOWLIST)).toEqual([
      "server/github-login.ts",
      "server/reachable-installations.ts",
    ]);
    expect(MODULE_IMPORT_ALLOWLIST["server/reachable-installations.ts"]["@/server/github-app"]).toEqual([
      "awaitWithSignal",
      "checkCallerRepoWriteAccess",
      "findInstallationForLoginDetailed",
      "findRepoInstallation",
      "probeOrgMembership",
      "generateInstallationToken",
    ]);
    expect(DENIED_NAMES.length).toBeGreaterThan(0);
    expect(SCRIPT_ONLY_DENIED_NAMES.length).toBeGreaterThan(0);
    expect(Object.keys(SCRIPT_IMPORT_ALLOWLIST).length).toBeGreaterThan(0);
  });

  test("the committed script, shared core, and Inngest cron pass the guard", () => {
    expect(script).not.toBeNull();
    expect(core).not.toBeNull();
    expect(cron).not.toBeNull();
    expect(scanScript(script)).toEqual([]);
    expect(scanCore(core)).toEqual([]);
    expect(scanCron(cron)).toEqual([]);
    // service-role-allowlist-gate.sh forbids any raw token occurrence in server/repo-binding-recheck.ts.
    expect(core).not.toMatch(/createServiceClient|getServiceClient/);
  });

  test.each(SCANNED_MODULES)("the allowlisted module %s passes the deny-list", (path) => {
    expect(scanModule(readFileSync(path, "utf8"), path)).toEqual([]);
  });

  test("H2: a comment naming a write and a delete-by string literal still pass (identifiers only)", () => {
    const mutated = `${script}\n// update the binding? never: this script is read-only\nconst note = "delete by 2099-01-01";\nvoid note;\n`;
    expect(scanScript(mutated)).toEqual([]);
  });

  const mutations: Array<[string, (s: string) => string]> = [
    [
      "1: an update on workspaces",
      (s) => `${s}\nservice.from("workspaces").update({ repo_status: "error" }).eq("id", id);\n`,
    ],
    [
      "5: an rpc after a compliant select",
      (s) => `${s}\nservice.from("workspaces").select("id");\nservice.rpc("is_workspace_owner", {});\n`,
    ],
    [
      "6: importing the repo write helper without calling it",
      (s) => `import { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror";\n${s}`,
    ],
    ["9: a raw fetch with a variable method", (s) => `${s}\nconst m = "POST";\nfetch(url, { method: m });\n`],
    ["11: a bare fs import", (s) => s.replace('from "node:fs"', 'from "fs"')],
    ["12: an element-access call building the method name", (s) => `${s}\nservice.from("workspaces")["upd" + "ate"]({});\n`],
    ["13: a dynamic import of the write helper", (s) => `${s}\nawait import("@/server/workspace-repo-mirror");\n`],
    ["14: a destructured update invoked reflectively", (s) => `${s}\nconst { update } = q;\nupdate.call(q, {});\n`],
    ["18: new Function escape", (s) => `${s}\nnew Function("return fetch")();\n`],
  ];

  test.each(mutations)("mutation %s goes red on script", (_label, mutate) => {
    expect(script).not.toBeNull();
    const mutated = mutate(script!);
    expect(mutated).not.toBe(script);
    expect(scanScript(mutated).length).toBeGreaterThan(0);
  });

  test("core, cron, & helper mutations go red with specific reasons (DB/Auth/Functions/Inngest/defaultOnly/escapes/empty)", () => {
    expect(scanCore("")).toContain("core does not call checkBindingAuthority");
    expect(scanCore(null)).toEqual(["core missing"]);
    expect(scanCron("")).toContain("cron does not call runRepoBindingRecheck");
    expect(scanCron(null)).toEqual(["cron missing"]);
    expect(scanModule("", SCANNED_MODULES[0])).toContain("module does not parse");

    expect(
      scanCore(`${core}\nservice.from("workspaces").update({ github_installation_id: null });\n`),
    ).toContain("denied name update");
    expect(
      scanCore(`${core}\ncreateServiceClient();\n`),
    ).toContain("denied name createServiceClient");
    expect(
      scanCore(`${core}\nimport { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror";\n`),
    ).toContain("import from @/server/workspace-repo-mirror");
    expect(
      scanCron(`${cron}\ninngest.send({ name: "foo", data: {} });\n`),
    ).toContain("denied name send");
    expect(
      scanCron(`${cron}\ninngest.sendSignal({ signal: "x", data: {} });\n`),
    ).toContain("denied name sendSignal");
    expect(
      scanCron(`${cron}\nstep.sendEvent("emit", { name: "x", data: {} });\n`),
    ).toContain("denied name sendEvent");
    expect(
      scanCron(`${cron}\nservice.functions.invoke("mutate", { body: {} });\n`),
    ).toEqual(expect.arrayContaining(["denied name functions", "denied name invoke"]));
    expect(
      scanCron(`${cron}\nservice.auth.admin.mfa.deleteFactor({ id: "1", userId: "u" });\n`),
    ).toContain("denied name deleteFactor");
    expect(
      scanCore(`${core}\nprocess.getBuiltinModule("node:https");\n`),
    ).toContain("denied name getBuiltinModule");
    expect(
      scanCore(`${core}\n(service.from("workspaces") as Record<string, (v: object) => void>)["upd" + "ate"]!({});\n`),
    ).toEqual(expect.arrayContaining(["element-access call", "string-keyed element-access"]));
    expect(
      scanCron(`${cron}\nconst q = (service as Record<string, unknown>)["stor" + "age"];\nvoid q;\n`),
    ).toContain("string-keyed element-access");
    expect(
      scanCore(`${core}\nconst { ["upd" + "ate"]: mut } = service.from("workspaces") as Record<string, unknown>;\nvoid mut;\n`),
    ).toContain("string/computed destructuring");
    expect(
      scanCron(`${cron}\npino.destination("/tmp/out");\n`),
    ).toContain("denied name destination");
    // Non-denied named & namespace pino imports exercise defaultOnly directly (not DENIED_NAMES).
    expect(
      scanCron(`import { multistream } from "pino";\n${cron}`),
    ).toEqual(expect.arrayContaining(["non-default import from pino", "named/namespace import from pino"]));
    expect(
      scanCron(`import * as pinoNs from "pino";\n${cron}`),
    ).toEqual(expect.arrayContaining(["non-default import from pino", "named/namespace import from pino"]));
    // Disallowed import placed AFTER a compliant first import still fails.
    expect(
      scanCron(`${cron}\nimport { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror";\n`),
    ).toContain("import from @/server/workspace-repo-mirror");
    // Raw fetch inside a scanned helper module goes red.
    const reachableSrc = readFileSync(SCANNED_MODULES[1], "utf8");
    expect(
      scanModule(`${reachableSrc}\nexport async function bad() { await fetch("https://api.github.com", { method: "DELETE" }); }\n`, SCANNED_MODULES[1]),
    ).toContain("denied name fetch");
  });

  test("mutation 10: an empty or missing script goes red", () => {
    expect(scanScript("")).toContain("script does not call runRepoBindingRecheck");
    expect(scanScript(null)).toEqual(["script missing"]);
    expect(scanScript(readOrNull(join(APP_ROOT, "scripts/does-not-exist.ts")))).toEqual(["script missing"]);
  });

  test("mutation 15: an update added to a copy of the reachable-set module goes red", () => {
    const path = SCANNED_MODULES[1];
    const copy = `${readFileSync(path, "utf8")}\nexport async function x(s: any) { await s.from("workspaces").update({}); }\n`;
    expect(scanModule(copy, path).length).toBeGreaterThan(0);
  });

  test("mutation 16: importing a write helper into a scanned module goes red", () => {
    const path = SCANNED_MODULES[1];
    const copy = `import { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror";\n${readFileSync(path, "utf8")}\nvoid writeRepoColsToWorkspace;\n`;
    expect(scanModule(copy, path).length).toBeGreaterThan(0);
  });

  test("mutation 17: importing a mutating export (createRepo) from an allowlisted module goes red", () => {
    const path = SCANNED_MODULES[1];
    const copy = `import { createRepo } from "@/server/github-app";\n${readFileSync(path, "utf8")}\nvoid createRepo;\n`;
    expect(scanModule(copy, path).length).toBeGreaterThan(0);
  });
});

// ---------------------------------------------------------------------------
// Behaviour, in-process through main()
// ---------------------------------------------------------------------------

type QueryResult = { data: unknown[] | null; error: unknown };

/** A read-only PostgREST stand-in: every chain method returns the chain; awaiting yields the table's result. */
function fakeService(tables: Record<string, QueryResult>) {
  const reads: string[] = [];
  const service = {
    from(table: string) {
      reads.push(table);
      const result = tables[table] ?? { data: [], error: null };
      const chain: Record<string, unknown> = {};
      for (const m of ["select", "not", "order", "range", "in", "eq", "is"]) {
        chain[m] = () => chain;
      }
      chain.then = (onFulfilled: (r: QueryResult) => unknown, onRejected?: (e: unknown) => unknown) =>
        Promise.resolve(result).then(onFulfilled, onRejected);
      return chain;
    },
  };
  return { service, reads };
}

const WS_A = "00000000-0000-4000-8000-00000000000a";
const WS_B = "00000000-0000-4000-8000-00000000000b";
const WS_C = "00000000-0000-4000-8000-00000000000c";
const USER_2 = "00000000-0000-4000-8000-000000000002";
const USER_3 = "00000000-0000-4000-8000-000000000003";

function binding(id: string, repoUrl = "https://github.com/Synthetic-Org/Synthetic-Repo", installId = 42) {
  return { id, repo_url: repoUrl, github_installation_id: installId };
}

function soloMember(workspaceId: string) {
  return { workspace_id: workspaceId, user_id: workspaceId, role: "owner" };
}

const fakeHash = (v: unknown) =>
  `h-${createHash("sha256").update(String(v)).digest("hex").slice(0, 12)}`;

const GOOD_ENV = { LOG_LEVEL: "silent", SENTRY_DSN: "" };

function makeStdout() {
  const chunks: string[] = [];
  return { write: (c: string) => chunks.push(c), text: () => chunks.join("") };
}

type AuthorityOutcome = Awaited<ReturnType<RecheckDeps["checkBindingAuthority"]>>;

function baseDeps(opts: {
  workspaces?: QueryResult;
  members?: QueryResult;
  authority?: (userId: string) => AuthorityOutcome | Promise<AuthorityOutcome>;
}): { deps: Partial<RecheckDeps>; reads: string[]; spies: Record<string, ReturnType<typeof vi.fn>> } {
  const { service, reads } = fakeService({
    workspaces: opts.workspaces ?? { data: [binding(WS_A)], error: null },
    workspace_members: opts.members ?? { data: [soloMember(WS_A)], error: null },
  });
  const spies = {
    createServiceClient: vi.fn(() => service),
    checkAppAuth: vi.fn(async () => true),
    checkBindingAuthority: vi.fn(async (_kind: string, args: { userId: string }) =>
      opts.authority ? opts.authority(args.userId) : ({ outcome: "owned", installId: 42 } as AuthorityOutcome),
    ),
    hashUserIdValue: vi.fn(fakeHash),
  };
  return { deps: spies as unknown as Partial<RecheckDeps>, reads, spies };
}

async function loadMain() {
  return (await import("@/scripts/recheck-repo-bindings")).main;
}

describe("recheck-repo-bindings main()", () => {
  let scratch: string;
  let stderrSpy: ReturnType<typeof vi.spyOn>;
  let consoleSpies: ReturnType<typeof vi.spyOn>[];

  beforeEach(() => {
    scratch = mkdtempSync(join(tmpdir(), "recheck-test-"));
    stderrSpy = vi.spyOn(process.stderr, "write").mockImplementation(() => true);
    consoleSpies = (["log", "error", "warn", "info"] as const).map((m) =>
      vi.spyOn(console, m).mockImplementation(() => {}),
    );
  });

  afterEach(() => {
    stderrSpy.mockRestore();
    for (const s of consoleSpies) s.mockRestore();
    rmSync(scratch, { recursive: true, force: true });
  });

  function expectQuietStreams() {
    expect(stderrSpy).not.toHaveBeenCalled();
    for (const s of consoleSpies) expect(s).not.toHaveBeenCalled();
  }

  async function run(argv: string[], deps: Partial<RecheckDeps>, env: Record<string, string | undefined> = GOOD_ENV) {
    const main = await loadMain();
    const stdout = makeStdout();
    const code = await main({ argv, env, stdout, deps: { tmpdir: () => scratch, ...deps } });
    return { code, out: stdout.text() };
  }

  test("an owner that owns the stored installation passes; stdout is the summary line only", async () => {
    const { deps, spies } = baseDeps({});
    const { code, out } = await run([], deps);
    expect(out).toBe("TOTAL=1 PASS=1 FAIL=0 INDETERMINATE=0\n");
    expect(code).toBe(0);
    expect(spies.checkBindingAuthority).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        userId: WS_A,
        owner: "synthetic-org",
        repo: "synthetic-repo",
        feature: "repo-binding-recheck",
      }),
    );
    expectQuietStreams();
  });

  test("owner and repository are lowercased before checkBindingAuthority, as the setup route does", async () => {
    const { deps, spies } = baseDeps({});
    await run([], deps);
    expect(spies.checkBindingAuthority).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        userId: WS_A,
        owner: "synthetic-org",
        repo: "synthetic-repo",
        feature: "repo-binding-recheck",
      }),
    );
  });

  test("a team binding passes when only the second owner owns the stored installation", async () => {
    const { deps, spies } = baseDeps({
      workspaces: { data: [binding(WS_B)], error: null },
      members: {
        data: [
          { workspace_id: WS_B, user_id: USER_3, role: "owner" },
          { workspace_id: WS_B, user_id: USER_2, role: "owner" },
          { workspace_id: WS_B, user_id: WS_A, role: "member" },
        ],
        error: null,
      },
      authority: (userId) =>
        userId === USER_3 ? { outcome: "owned", installId: 42 } : { outcome: "no-write" },
    });
    const { code, out } = await run([], deps);
    expect(out).toBe("TOTAL=1 PASS=1 FAIL=0 INDETERMINATE=0\n");
    expect(code).toBe(0);
    // Owners in a fixed order (by user id); members are never consulted.
    const owners = spies.checkBindingAuthority.mock.calls.map((c) => (c[1] as { userId: string }).userId);
    expect(owners).toEqual([USER_2, USER_3]);
  });

  async function detailFor(deps: Partial<RecheckDeps>): Promise<{ code: number; out: string; lines: string[] }> {
    const path = join(scratch, "detail.txt");
    const { code, out } = await run(["--detail-out", path], deps);
    const lines = readFileSync(path, "utf8").trimEnd().split("\n");
    return { code, out, lines };
  }

  test.each<[string, Parameters<typeof baseDeps>[0], string]>([
    ["no-owner", { members: { data: [], error: null } }, "FAIL no-owner"],
    [
      "malformed-repo-url",
      { workspaces: { data: [binding(WS_A, "https://example.invalid/synthetic/repo")], error: null } },
      "FAIL malformed-repo-url",
    ],
    ["installation-mismatch", { authority: () => ({ outcome: "owned", installId: 77 }) }, "FAIL installation-mismatch"],
    ["no-write", { authority: () => ({ outcome: "no-write" }) }, "FAIL no-write"],
    ["not-visible", { authority: () => ({ outcome: "not-visible" }) }, "FAIL not-visible"],
    ["installation-not-bound", { authority: () => ({ outcome: "installation-not-bound" }) }, "FAIL not-visible"],
    ["no-login", { authority: () => ({ outcome: "identity-required" }) }, "FAIL no-login"],
  ])("FAIL class %s", async (_label, opts, expected) => {
    const { deps } = baseDeps(opts);
    const { code, out, lines } = await detailFor(deps);
    expect(out).toBe("TOTAL=1 PASS=0 FAIL=1 INDETERMINATE=0\n");
    expect(code).toBe(0);
    expect(lines[1]).toBe(`${fakeHash(WS_A)} ${expected}`);
    expectQuietStreams();
  });

  test.each<[string, Parameters<typeof baseDeps>[0], string]>([
    ["a lookup fault", { authority: () => ({ outcome: "indeterminate", stage: "lookup" }) }, "INDETERMINATE lookup"],
    ["a covered-probe fault", { authority: () => ({ outcome: "indeterminate", stage: "covered-probe" }) }, "INDETERMINATE covered-probe"],
    ["a deadline", { authority: () => ({ outcome: "indeterminate", stage: "deadline" }) }, "INDETERMINATE deadline"],
    ["a degraded identity read", { authority: () => ({ outcome: "identity-unavailable" }) }, "INDETERMINATE identity"],
  ])("INDETERMINATE carries its stage: %s", async (_label, opts, expected) => {
    const { deps } = baseDeps(opts);
    const { out, lines } = await detailFor(deps);
    expect(out).toBe("TOTAL=1 PASS=0 FAIL=0 INDETERMINATE=1\n");
    expect(lines[1]).toBe(`${fakeHash(WS_A)} ${expected}`);
  });

  test("a helper that reports a fallback or throws with a URL leaves stdout as the summary and stderr empty", async () => {
    const { deps } = baseDeps({
      workspaces: { data: [binding(WS_A), binding(WS_B)], error: null },
      members: { data: [soloMember(WS_A), soloMember(WS_B)], error: null },
      authority: (userId) => {
        if (userId === WS_A) {
          reportSilentFallback(null, {
            feature: "repo-binding-recheck",
            op: "synthetic",
            message: "synthetic fallback for https://github.com/synthetic-org/synthetic-repo",
          });
          return { outcome: "owned", installId: 42 };
        }
        throw new Error("boom at https://github.com/synthetic-org/synthetic-repo");
      },
    });
    const { code, out } = await run([], deps);
    expect(out).toBe("TOTAL=2 PASS=1 FAIL=0 INDETERMINATE=1\n");
    expect(out).not.toMatch(/github\.com|synthetic-/);
    expect(code).toBe(0);
    expectQuietStreams();
  });

  test("a failed selection read exits 2", async () => {
    const { deps } = baseDeps({ workspaces: { data: null, error: { message: "synthetic" } } });
    const { code, out } = await run([], deps);
    expect(code).toBe(2);
    expect(out).toBe("SELECT=failed\n");
  });

  test("a failed owner read exits 2", async () => {
    const { deps } = baseDeps({ members: { data: null, error: { message: "synthetic" } } });
    const { code } = await run([], deps);
    expect(code).toBe(2);
  });

  test("a failed App-JWT preflight prints APP_AUTH=failed, exits 2 and reads nothing", async () => {
    const { deps, spies, reads } = baseDeps({});
    spies.checkAppAuth.mockResolvedValue(false);
    const { code, out } = await run([], deps);
    expect(out).toBe("APP_AUTH=failed\n");
    expect(code).toBe(2);
    expect(reads).toEqual([]);
    expect(spies.createServiceClient).not.toHaveBeenCalled();
  });

  test("an empty selection exits 1", async () => {
    const { deps } = baseDeps({ workspaces: { data: [], error: null } });
    const { code, out } = await run([], deps);
    expect(out).toBe("TOTAL=0 PASS=0 FAIL=0 INDETERMINATE=0\n");
    expect(code).toBe(1);
  });

  test.each([["0"], ["x"], ["-1"], ["2.5"]])("--limit %s is invalid and exits 1 before any read", async (value) => {
    const { deps, spies } = baseDeps({});
    const { code } = await run(["--limit", value], deps);
    expect(code).toBe(1);
    expect(spies.checkAppAuth).not.toHaveBeenCalled();
    expect(spies.createServiceClient).not.toHaveBeenCalled();
  });

  test("an unknown argument exits 1", async () => {
    const { deps } = baseDeps({});
    expect((await run(["--write"], deps)).code).toBe(1);
  });

  test("--limit 2 checks two bindings, appends LIMIT=2 and exits 3", async () => {
    const { deps, spies } = baseDeps({
      workspaces: { data: [binding(WS_A), binding(WS_B), binding(WS_C)], error: null },
      members: { data: [soloMember(WS_A), soloMember(WS_B), soloMember(WS_C)], error: null },
    });
    const { code, out } = await run(["--limit", "2"], deps);
    expect(out).toBe("TOTAL=2 PASS=2 FAIL=0 INDETERMINATE=0 LIMIT=2\n");
    expect(code).toBe(3);
    expect(spies.checkBindingAuthority).toHaveBeenCalledTimes(2);
  });

  test.each<[string, Record<string, string | undefined>]>([
    ["LOG_LEVEL missing", { SENTRY_DSN: "" }],
    ["LOG_LEVEL not silent", { LOG_LEVEL: "info", SENTRY_DSN: "" }],
    ["SENTRY_DSN set", { LOG_LEVEL: "silent", SENTRY_DSN: "https://synthetic@example.invalid/1" }],
  ])("precondition: %s exits 1 before any read", async (_label, env) => {
    const { deps, spies, reads } = baseDeps({});
    const { code, out } = await run([], deps, env);
    expect(code).toBe(1);
    expect(out).toBe("PRECONDITION=failed\n");
    expect(spies.checkAppAuth).not.toHaveBeenCalled();
    expect(reads).toEqual([]);
  });

  test("precondition: an unset pepper exits 1 before any read", async () => {
    const { deps, spies, reads } = baseDeps({});
    spies.hashUserIdValue.mockReturnValue("pepper_unset");
    const { code } = await run([], deps);
    expect(code).toBe(1);
    expect(spies.checkAppAuth).not.toHaveBeenCalled();
    expect(reads).toEqual([]);
  });

  test("--detail-out outside the OS temp directory exits 1 before any read", async () => {
    const elsewhere = mkdtempSync(join(tmpdir(), "recheck-elsewhere-"));
    try {
      const { deps, spies } = baseDeps({});
      const target = join(elsewhere, "detail.txt");
      const { code } = await run(["--detail-out", target], deps);
      expect(code).toBe(1);
      expect(existsSync(target)).toBe(false);
      expect(spies.checkAppAuth).not.toHaveBeenCalled();
    } finally {
      rmSync(elsewhere, { recursive: true, force: true });
    }
  });

  test("--detail-out pointing at an existing path exits 1 and leaves it unchanged", async () => {
    const target = join(scratch, "existing.txt");
    writeFileSync(target, "keep\n");
    const { deps, spies } = baseDeps({});
    const { code } = await run(["--detail-out", target], deps);
    expect(code).toBe(1);
    expect(readFileSync(target, "utf8")).toBe("keep\n");
    expect(spies.checkAppAuth).not.toHaveBeenCalled();
  });

  test("the detail file is mode 0600, starts with the delete-by line and carries hashed ids only", async () => {
    const { deps } = baseDeps({});
    const path = join(scratch, "detail.txt");
    const now = new Date("2026-01-01T00:00:00Z");
    const { code } = await run(["--detail-out", path], { ...deps, now: () => now });
    expect(code).toBe(0);
    // Stat and read through one descriptor so both observe the same file.
    const fd = openSync(path, "r");
    let text: string;
    try {
      expect(fstatSync(fd).mode & 0o777).toBe(0o600);
      text = readFileSync(fd, "utf8");
    } finally {
      closeSync(fd);
    }
    expect(text.split("\n")[0]).toBe("delete by 2026-01-31");
    expect(text).toContain(`${fakeHash(WS_A)} PASS`);
    expect(text).not.toContain(WS_A);
    expect(text).not.toMatch(/github\.com|synthetic-/);
  });
});
