// #11637 PR-3b1, Guard 8 (constraint 1; CTO F68, F81, F83; CLO L-f, AC-L13a core half, AC-L14a, AC-B19): the broker core is
// transport-neutral. Three scans, each over its whole population:
//
//   1. deny scan: every file under server/credential-broker/** and server/approval/**, AND every file in intercept.ts's
//      import closure over type and runtime edges (lib/ included), names no iron-proxy, gRPC or Cloudflare package or type,
//      in any import form (static, `import type`, inline `type`, re-export, `import x = require`, dynamic `import()` /
//      `require()` with a literal, `import("x").T`), comments stripped.
//   2. closure walk: the transitive RUNTIME import closure of intercept.ts. A line starting `import type` / `export type` is
//      erased at compile time and skipped (depcruise `tsPreCompilationDeps: false`, F81); an inline `type` specifier inside a
//      value import counts. Only in-repo modules plus a closed package list are admitted; client-bearing and env-reading
//      modules are denied by exact path; any `process.env` read or `hkdfSync` in a closure file fails.
//   3. adapter isolation: nothing outside server/egress-adapters/** imports an adapter, except the two test surfaces admitted
//      by exact name.
//   4. adapter reach: the closures of the iron-proxy adapter's handler/route/translate (type and runtime edges) reach
//      server/credential-broker/ and server/approval/ only through intercept.ts or intercept-contract.ts, and never reach
//      the hash key, the canonical builder or the service-role Supabase client.
//
// The allowlist and the denied paths are literals here; widening them is a reviewed edit of this file (CLO L-f binds the
// closure rule). A guard against accidental wiring, not against an adversary: a computed specifier is invisible to scans 1
// and 3, and fails scan 2 as unresolvable.
import { existsSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import ts from "typescript";
import { describe, expect, it } from "vitest";

import {
  censusSource,
  codeTree,
  importClosure,
  moduleEdges,
  parseSource,
  resolveModuleFile,
  resolveSpecifier,
  stripComments,
  type SourceReader,
} from "../approval/source-scan";

const ROOT = join(__dirname, "..", "..");
const tree = (dir: string): string[] => codeTree(ROOT, dir);

/** A path (relative to apps/web-platform) -> its source, or undefined. `overlay` plants a synthesized file over the tree. */
type Reader = SourceReader;
const diskReader: Reader = (file) => {
  const p = join(ROOT, file);
  return existsSync(p) && statSync(p).isFile() ? readFileSync(p, "utf8") : undefined;
};
const overlay = (planted: Record<string, string>): Reader => (file) => (Object.hasOwn(planted, file) ? planted[file] : diskReader(file));

// Module edges (every form, on the TypeScript AST) and their resolution are source-scan.ts's `moduleEdges` /
// `resolveModuleFile`, shared with the conformance runner and the dark-boundary guard.
const resolveFile = resolveModuleFile;

// ---------------------------------------------------------------------------------------------------------------------
// Scan 1: the deny scan.
// ---------------------------------------------------------------------------------------------------------------------

const DENIED_SPECIFIERS: readonly RegExp[] = [/egress-adapters/, /iron-?proxy/i, /^@grpc\//, /^grpc(\/|$)/, /\.proto\b/, /^cloudflare:/, /^@cloudflare\//];
/** Transport names that must not appear in code (comments stripped): the iron-proxy hook types, the gRPC package, Workers. */
const DENIED_NAMES = /\bTransformRequest\w*|\btransform\.v1\b|\biron-?proxy\b|\bgrpc\b|\bWorkerEntrypoint\b|\binterceptOutboundHttps\b|\bcloudflare\b/i;

function denyScan(src: string, file: string): string[] {
  const problems = moduleEdges(src, file)
    .filter((e) => e.spec !== null && DENIED_SPECIFIERS.some((re) => re.test(e.spec as string)))
    .map((e) => `${file}: imports ${e.spec}`);
  const name = stripComments(src, file).match(DENIED_NAMES);
  if (name) problems.push(`${file}: names ${name[0]}`);
  return problems;
}

const CORE_DIRS = ["server/credential-broker/", "server/approval/"];

/** Scan 1 over its whole population: the two core directories plus intercept.ts's type-and-runtime closure. */
function scan1Population(read: Reader): string[] {
  const closure = importClosure([ENTRY], read, { types: true });
  return [...new Set([...CORE_FILES, ...closure.files])].sort();
}
const scan1 = (read: Reader): string[] => scan1Population(read).flatMap((f) => denyScan(read(f) ?? "", f));

// ---------------------------------------------------------------------------------------------------------------------
// Scan 2: the runtime closure of intercept.ts.
// ---------------------------------------------------------------------------------------------------------------------

const ENTRY = "server/credential-broker/intercept.ts";
/** The closed package list (AC-L13a). Everything else that is not an in-repo module fails, `node:https` and `fs` included. */
const ALLOWED_PACKAGES: readonly string[] = ["node:crypto", "node:zlib", "zod/v4"];
/** Denied by exact path (F81, AC-L13a): Supabase clients, Flagsmith, the broker's flag and audit (Sentry, logger), the logger, the env-reading hash key. */
const DENIED_PATHS: readonly RegExp[] = [
  /^lib\/supabase\/(service|server|client|tenant)\.tsx?$/,
  /^lib\/feature-flags\//,
  /^server\/credential-broker\/(flag|vend-audit)\.ts$/,
  /^server\/logger/,
  /^server\/approval\/hash-key\.ts$/,
];
const DENIED_PACKAGES = /^@sentry\//;
const ENV_READ = /\bprocess\s*(\.\s*env\b|\[\s*["'`]env["'`]\s*\])/;
const KEY_DERIVATION = /\bhkdfSync\b/;
/** Anti-vacuity floor (mutation row 6): the closure must reach at least these. */
const CLOSURE_FLOOR: readonly string[] = [
  ENTRY,
  "server/credential-broker/classify.ts",
  "server/credential-broker/egress-policy.ts",
  "server/credential-broker/receive-pack.ts",
  "server/credential-broker/fast-forward.ts",
  "server/credential-broker/vend-decision.ts",
  "server/approval/canonical.ts",
];

interface Closure {
  files: string[];
  problems: string[];
}

function runtimeClosure(entry: string, read: Reader): Closure {
  const seen = new Set<string>();
  const problems: string[] = [];
  const queue = [entry];
  while (queue.length > 0) {
    const file = queue.shift() as string;
    if (seen.has(file)) continue;
    seen.add(file);
    if (DENIED_PATHS.some((re) => re.test(file))) {
      problems.push(`${file}: denied path in the closure`);
      continue;
    }
    const src = read(file);
    if (src === undefined) {
      problems.push(`${file}: unreadable`);
      continue;
    }
    const code = stripComments(src, file);
    if (ENV_READ.test(code)) problems.push(`${file}: reads process.env`);
    if (KEY_DERIVATION.test(code)) problems.push(`${file}: names hkdfSync`);
    for (const e of moduleEdges(src, file)) {
      if (!e.runtime) continue;
      if (e.spec === null) {
        problems.push(`${file}: computed import specifier`);
        continue;
      }
      const target = resolveFile(file, e.spec, read);
      if (target === null) {
        if (DENIED_PACKAGES.test(e.spec)) problems.push(`${file}: denied package ${e.spec}`);
        else if (!ALLOWED_PACKAGES.includes(e.spec)) problems.push(`${file}: package ${e.spec} is not in the closed allowlist`);
      } else if (target === undefined) problems.push(`${file}: unresolved ${e.spec}`);
      else queue.push(target);
    }
  }
  return { files: [...seen].sort(), problems };
}

const floorMissing = (c: Closure): string[] => CLOSURE_FLOOR.filter((f) => !c.files.includes(f));

/**
 * Mutation row 9, one normalizer: route.ts imports `normalizeHost` from intercept.ts and calls it, defines no function but
 * `route`, and spells no host normalization of its own; intercept.ts re-exports the very `normalizeHost` it uses.
 */
function oneNormalizer(routeSrc: string, interceptSrc: string): string[] {
  const R = "server/egress-adapters/iron-proxy/route.ts";
  const problems: string[] = [];
  const r = censusSource(routeSrc, R, "normalizeHost", ["server/credential-broker/intercept"]);
  if (!r.some((h) => h.kind === "edge" && h.role === "import")) problems.push("route.ts does not import normalizeHost from intercept");
  if (!r.some((h) => h.role === "call")) problems.push("route.ts does not call normalizeHost");
  const sf = parseSource(routeSrc, R);
  const fns: string[] = [];
  const visit = (n: ts.Node): void => {
    if ((ts.isFunctionDeclaration(n) || ts.isMethodDeclaration(n)) && n.name && ts.isIdentifier(n.name)) fns.push(n.name.text);
    else if (ts.isVariableDeclaration(n) && ts.isIdentifier(n.name) && n.initializer && (ts.isArrowFunction(n.initializer) || ts.isFunctionExpression(n.initializer))) fns.push(n.name.text);
    else if (ts.isArrowFunction(n) || ts.isFunctionExpression(n)) fns.push("<anonymous>");
    ts.forEachChild(n, visit);
  };
  visit(sf);
  if (fns.join() !== "route") problems.push(`route.ts defines ${fns.join(", ")}`);
  if (/toLowerCase|toASCII|domainToASCII|new\s+URL|normalize\s*\(/.test(stripComments(routeSrc, R))) problems.push("route.ts normalizes a host itself");
  const I = "server/credential-broker/intercept.ts";
  const policy = ["server/credential-broker/egress-policy"];
  const i = censusSource(interceptSrc, I, "normalizeHost", policy);
  if (!i.some((h) => h.kind === "edge" && h.role === "reexport")) problems.push("intercept.ts does not re-export normalizeHost from egress-policy");
  if (!i.some((h) => h.kind === "edge" && h.role === "import")) problems.push("intercept.ts does not use egress-policy's normalizeHost");
  return problems;
}

// ---------------------------------------------------------------------------------------------------------------------
// Scan 3: adapter isolation.
// ---------------------------------------------------------------------------------------------------------------------

/** dark-boundary.test.ts's roots, plus infra/ and test/ (where the two admitted importers live). */
const ISOLATION_TREES = ["server", "lib", "app", "components", "hooks", "scripts", "infra", "test"];
const ISOLATION_FILES = ["middleware.ts", "instrumentation.ts", "sentry.server.config.ts", "sentry.edge.config.ts", "sentry.client.config.ts"];
const ADMITTED_IMPORTERS: readonly string[] = ["test/credential-broker/conformance/harness-iron-proxy.ts"];
const ADMITTED_TEST = /^test\/egress-adapters\/iron-proxy\/[^/]+\.test\.ts$/;

/** Every in-repo adapter path `file` imports, in any form, unless `file` is admitted. */
function adapterImports(src: string, file: string, read: Reader): string[] {
  if (!src.includes("egress-adapters")) return []; // a plain text search finds the candidates; only matches are parsed
  if (file.startsWith("server/egress-adapters/") || ADMITTED_IMPORTERS.includes(file) || ADMITTED_TEST.test(file)) return [];
  return moduleEdges(src, file)
    .filter((e) => e.spec !== null && resolveSpecifier(file, e.spec)?.startsWith("server/egress-adapters/"))
    .map((e) => `${file} -> ${resolveFile(file, e.spec as string, read) ?? e.spec}`);
}

// ---------------------------------------------------------------------------------------------------------------------
// Scan 4: what the adapter reaches.
// ---------------------------------------------------------------------------------------------------------------------

const ADAPTER_ENTRIES = ["handler.ts", "route.ts", "translate.ts"].map((f) => `server/egress-adapters/iron-proxy/${f}`);
/** The core's two seams; every adapter edge into server/credential-broker/ or server/approval/ must land on one of them. */
const CORE_SEAMS: readonly string[] = ["server/credential-broker/intercept.ts", "server/credential-broker/intercept-contract.ts"];
/** Never reachable from the adapter side (constraint 4's single hashing site; the service-role client). */
const ADAPTER_DENIED: readonly string[] = ["server/approval/hash-key.ts", "server/approval/canonical.ts", "lib/supabase/service.ts"];

function adapterReach(read: Reader): string[] {
  const inCore = (f: string) => CORE_DIRS.some((d) => f.startsWith(d));
  // Walk type and runtime edges from the adapter entries; stop at the core (its own closure is scans 1 and 2).
  const c = importClosure(ADAPTER_ENTRIES, read, { types: true, stopAt: inCore });
  const problems = c.unresolved.map((u) => `adapter closure: ${u}`);
  for (const [from, to] of c.edges) {
    if (inCore(to) && !inCore(from) && !CORE_SEAMS.includes(to)) problems.push(`${from} -> ${to}: reaches the core outside intercept.ts / intercept-contract.ts`);
  }
  for (const f of c.files) if (ADAPTER_DENIED.includes(f)) problems.push(`${f}: denied on the adapter side`);
  // Anti-vacuity: the walk reached the seam.
  if (!c.files.includes(ENTRY)) problems.push("adapter closure does not reach intercept.ts");
  return [...new Set(problems)];
}

/** True when `file` value-imports the iron-proxy handler (a resolved runtime edge, never a comment or a string). */
function importsHandler(src: string, file: string): boolean {
  return moduleEdges(src, file).some((e) => e.runtime && e.spec !== null && resolveSpecifier(file, e.spec) === "server/egress-adapters/iron-proxy/handler");
}

// ---------------------------------------------------------------------------------------------------------------------
// The tree.
// ---------------------------------------------------------------------------------------------------------------------

const CORE_FILES = [...tree("server/credential-broker"), ...tree("server/approval")].sort();
const ISOLATION_POPULATION = [...ISOLATION_TREES.flatMap(tree), ...ISOLATION_FILES.filter((f) => diskReader(f) !== undefined)];
const read = (f: string): string => diskReader(f) ?? "";

describe("Guard 8: transport boundary", () => {
  it("scan 1 read the whole core population", () => {
    expect(CORE_FILES.length).toBeGreaterThanOrEqual(35);
    for (const f of [ENTRY, "server/credential-broker/intercept-contract.ts", "server/approval/canonical.ts", "server/approval/hash-key.ts"]) {
      expect(CORE_FILES).toContain(f);
    }
  });

  it("scan 1: no file under server/credential-broker/ or server/approval/, nor in intercept.ts's type+runtime closure, names iron-proxy, gRPC or Cloudflare", () => {
    const population = scan1Population(diskReader);
    expect(population.length).toBeGreaterThanOrEqual(CORE_FILES.length);
    expect(scan1(diskReader)).toEqual([]);
  });

  it("scan 2: intercept.ts's runtime closure is in-repo plus node:crypto, node:zlib, zod/v4; no denied path, no env read, no hkdfSync", () => {
    const c = runtimeClosure(ENTRY, diskReader);
    expect(c.problems).toEqual([]);
    expect(floorMissing(c)).toEqual([]);
    expect(c.files).not.toContain("server/approval/hash-key.ts");
    // Nothing in the closure reaches back into an adapter (scan 1 covers the core directories; this covers lib/ too).
    expect(c.files.filter((f) => f.startsWith("server/egress-adapters/"))).toEqual([]);
  });

  it("scan 3: nothing outside server/egress-adapters/ imports an adapter, except the admitted test surfaces", () => {
    expect(ISOLATION_POPULATION.length).toBeGreaterThan(1000);
    expect(ISOLATION_POPULATION.flatMap((f) => adapterImports(read(f), f, diskReader))).toEqual([]);
  });

  it("scan 4: the adapter's handler/route/translate closures reach the core only through intercept.ts / intercept-contract.ts", () => {
    expect(adapterReach(diskReader)).toEqual([]);
  });

  it("row 9: route.ts and intercept.ts share one host normalizer", () => {
    expect(oneNormalizer(read("server/egress-adapters/iron-proxy/route.ts"), read(ENTRY))).toEqual([]);
  });
});

describe("Guard 8 must-PASS rows", () => {
  it("vend-decision.ts's `import type { BrokerFlag } from \"./flag\"` is erased, so flag.ts is not in the closure", () => {
    expect(read("server/credential-broker/vend-decision.ts")).toContain('import type { BrokerFlag } from "./flag";');
    expect(runtimeClosure(ENTRY, diskReader).files).not.toContain("server/credential-broker/flag.ts");
  });

  it("every adapter file that reaches the core imports @/server/credential-broker/intercept (the SANCTIONED directory key)", () => {
    for (const f of ["handler.ts", "route.ts", "translate.ts"]) {
      const file = `server/egress-adapters/iron-proxy/${f}`;
      const specs = moduleEdges(read(file), file).map((e) => e.spec).filter((s) => s?.includes("credential-broker"));
      expect(specs.length, file).toBeGreaterThan(0);
      expect(new Set(specs), file).toEqual(new Set(["@/server/credential-broker/intercept"]));
    }
  });

  it("a comment that mentions @grpc/grpc-js is not an import", () => {
    expect(denyScan('// the carrier is @grpc/grpc-js and iron-proxy\n/* TransformRequest via cloudflare: */\nexport const a = 1;', "server/approval/x.ts")).toEqual([]);
  });

  it("harness-iron-proxy.ts and test/egress-adapters/iron-proxy/handler.test.ts may import the adapter", () => {
    const src = 'import { handleTransform } from "@/server/egress-adapters/iron-proxy/handler";';
    expect(adapterImports(src, "test/credential-broker/conformance/harness-iron-proxy.ts", diskReader)).toEqual([]);
    expect(adapterImports(src, "test/egress-adapters/iron-proxy/handler.test.ts", diskReader)).toEqual([]);
    // ...and the real handler.test.ts does (a resolved runtime edge; a comment naming it does not count).
    const T = "test/egress-adapters/iron-proxy/handler.test.ts";
    expect(importsHandler(read(T), T)).toBe(true);
  });
});

describe("Guard 8 mutation matrix: each planted violation reds", () => {
  const planted = (file: string, edit: (src: string) => string): Reader => overlay({ [file]: edit(read(file)) });
  const closureProblems = (r: Reader) => runtimeClosure(ENTRY, r).problems;

  it.each([
    'import type { TransformRequest } from "@/server/egress-adapters/iron-proxy/types";',
    'import { type TransformRequest } from "../egress-adapters/iron-proxy/types";',
    'export type { HttpRequest } from "@/server/egress-adapters/iron-proxy/types";',
    'export * from "@/server/egress-adapters/iron-proxy/route";',
    'const m = await import("@/server/egress-adapters/iron-proxy/handler");',
    'const g = require("@grpc/grpc-js");',
    'import x = require("grpc");',
    'type T = import("@grpc/proto-loader").Options;',
    'import { WorkerEntrypoint } from "cloudflare:workers";',
    'import type { Fetcher } from "@cloudflare/workers-types";',
    'const p = "./transform.proto"; import(p); import("./transform.proto");',
    'const kind = "transform.v1.TransformService";',
    "export function f(x: { interceptOutboundHttps: boolean }) { return x; }",
  ])("row 1 / scan 1: %s", (line) => {
    const file = "server/credential-broker/classify.ts";
    expect(denyScan(`${read(file)}\n${line}\n`, file).length).toBeGreaterThan(0);
  });

  it("row 1 / scan 1 reaches server/approval/ too", () => {
    expect(denyScan('import type { TransformRequest } from "@/server/egress-adapters/iron-proxy/types";', "server/approval/render.ts").length).toBeGreaterThan(0);
  });

  it.each(["./vend-audit", "./flag"])("row 2: intercept.ts value-imports %s", (spec) => {
    expect(closureProblems(planted(ENTRY, (s) => `import "${spec}";\n${s}`))).toEqual([`${spec.replace("./", "server/credential-broker/")}.ts: denied path in the closure`]);
  });

  it.each([
    ['import { request } from "node:https";', "node:https"],
    ['import { readFileSync } from "node:fs";', "node:fs"],
    ['import * as net from "net";', "net"],
    ['import { spawn } from "child_process";', "child_process"],
    ['import * as Sentry from "@sentry/nextjs";', "@sentry/nextjs"],
    ['import { createHash } from "crypto";', "crypto"],
  ])("row 3: fast-forward.ts adds %s", (line, pkg) => {
    const problems = closureProblems(planted("server/credential-broker/fast-forward.ts", (s) => `${line}\n${s}`));
    expect(problems).toHaveLength(1);
    expect(problems[0]).toContain(pkg);
  });

  it("row 4: canonical.ts regains an env-default key derivation", () => {
    const problems = closureProblems(
      planted("server/approval/canonical.ts", (s) => `${s}\nexport const k = (pepper = process.env.SENTRY_USERID_PEPPER) => hkdfSync("sha256", pepper ?? "", "", "", 32);\n`),
    );
    expect(problems).toEqual(["server/approval/canonical.ts: reads process.env", "server/approval/canonical.ts: names hkdfSync"]);
    expect(closureProblems(planted("server/approval/canonical.ts", (s) => `${s}\nconst e = process["env"];\n`))).toEqual(["server/approval/canonical.ts: reads process.env"]);
  });

  it("row 4b: a closure module value-imports hash-key.ts", () => {
    const problems = closureProblems(planted("server/credential-broker/vend-decision.ts", (s) => `import { computeActionHash } from "@/server/approval/hash-key";\n${s}`));
    expect(problems).toEqual(["server/approval/hash-key.ts: denied path in the closure"]);
  });

  it("row 5 / scan 3: server/cc-dispatcher.ts imports the adapter", () => {
    const src = `${read("server/cc-dispatcher.ts")}\nimport { handleTransform } from "@/server/egress-adapters/iron-proxy/handler";\n`;
    expect(adapterImports(src, "server/cc-dispatcher.ts", diskReader)).toEqual(["server/cc-dispatcher.ts -> server/egress-adapters/iron-proxy/handler.ts"]);
    for (const [file, line] of [
      ["lib/x.ts", 'import type { HttpRequest } from "../server/egress-adapters/iron-proxy/types";'],
      ["infra/x.mjs", 'const r = await import("../server/egress-adapters/iron-proxy/route");'],
      ["test/approval/x.test.ts", 'export * from "@/server/egress-adapters/iron-proxy/translate";'],
      ["test/egress-adapters/iron-proxy/helper.ts", 'import { route } from "@/server/egress-adapters/iron-proxy/route";'],
    ]) {
      expect(adapterImports(line, file, diskReader), file).toHaveLength(1);
    }
  });

  it("row 6: a closure that resolves below its floor reds", () => {
    const stripped = planted(ENTRY, () => 'export { normalizeHost } from "./egress-policy";\n');
    expect(floorMissing(runtimeClosure(ENTRY, stripped)).length).toBeGreaterThan(0);
    expect(floorMissing(runtimeClosure(ENTRY, overlay({ [ENTRY]: "" })))).toEqual(CLOSURE_FLOOR.filter((f) => f !== ENTRY));
  });

  it("row 7: vend-decision.ts turns its BrokerFlag type import into a value import", () => {
    const file = "server/credential-broker/vend-decision.ts";
    const from = 'import type { BrokerFlag } from "./flag";';
    expect(read(file)).toContain(from);
    for (const to of ['import { BrokerFlag } from "./flag";', 'import { type BrokerFlag } from "./flag";']) {
      expect(closureProblems(planted(file, (s) => s.replace(from, to))), to).toEqual(["server/credential-broker/flag.ts: denied path in the closure"]);
    }
  });

  it("row 8: a `/* */` inside a string literal cannot hide a @grpc/ specifier (instrument control)", () => {
    const src = 'const open = "/*";\nimport { Server } from "@grpc/grpc-js";\nconst close = "*/";\nexport { open, close, Server };\n';
    expect(denyScan(src, "server/approval/synthetic.ts")).toEqual(["server/approval/synthetic.ts: imports @grpc/grpc-js", "server/approval/synthetic.ts: names grpc"]);
  });

  it("row 9: route.ts grows its own host normalizer", () => {
    const local = [
      'export type Route = "injector" | "forwarder";',
      'const INJECT = new Set(["github.com", "api.github.com"]);',
      "export function route(h: string | null | undefined): Route {",
      '  return INJECT.has((h ?? "").toLowerCase()) ? "injector" : "forwarder";',
      "}",
    ].join("\n");
    expect(oneNormalizer(local, read(ENTRY)).length).toBeGreaterThan(0);
    const helper = `${read("server/egress-adapters/iron-proxy/route.ts")}\nfunction normalizeHostLocal(h: string) { return h; }\n`;
    expect(oneNormalizer(helper, read(ENTRY))).toEqual(["route.ts defines route, normalizeHostLocal"]);
    const split = read(ENTRY).replace('export { normalizeHost } from "./egress-policy";', "");
    expect(oneNormalizer(read("server/egress-adapters/iron-proxy/route.ts"), split)).toEqual(["intercept.ts does not re-export normalizeHost from egress-policy"]);
  });

  it("row 10 / scan 1 (plant B): a runtime-closure module outside the core directories names the gRPC service", () => {
    const file = "lib/is-uuid.ts";
    expect(runtimeClosure(ENTRY, diskReader).files).toContain(file);
    const B = [
      'export const HOOK_SERVICE = "transform.v1.TransformService";',
      "export const GRPC_MAX_RECEIVE_MESSAGE_LENGTH = 4 * 1024 * 1024;",
      "export type TransformRequestRequest = { httpRequest: { url: string } };",
    ].join("\n");
    expect(scan1(planted(file, (s) => `${s}\n${B}\n`)).some((p) => p.startsWith(`${file}: `))).toBe(true);
  });

  it("row 11 / scan 1 (plant C): intercept-contract.ts re-exports a gRPC shape through a type-only edge into lib/", () => {
    const contract = "server/credential-broker/intercept-contract.ts";
    const read2 = overlay({
      [contract]: `import type { HookWire } from "@/lib/carrier-wire";\nexport type { HookWire };\n${read(contract)}`,
      "lib/carrier-wire.ts": "export interface TransformRequestRequest { httpRequest: { url: string } }\nexport type HookWire = TransformRequestRequest;\n",
    });
    expect(scan1(read2).some((p) => p.startsWith("lib/carrier-wire.ts: "))).toBe(true);
  });

  it.each([
    ['import { computeActionHash } from "@/server/approval/hash-key";', "server/approval/hash-key.ts"],
    ['import { canonicalizeVendAction } from "@/server/approval/canonical";', "server/approval/canonical.ts"],
    ['import { createServiceClient } from "@/lib/supabase/service";', "lib/supabase/service.ts"],
    ['import type { BrokerFlag } from "@/server/credential-broker/flag";', "server/credential-broker/flag.ts"],
    ['import { normalizeHost } from "../../credential-broker/egress-policy";', "server/credential-broker/egress-policy.ts"],
  ])("row 12 / scan 4: handler.ts adds %s", (line, target) => {
    const problems = adapterReach(planted("server/egress-adapters/iron-proxy/handler.ts", (s) => `${line}\n${s}`));
    expect(problems.some((p) => p.includes(target)), problems.join("; ")).toBe(true);
  });

  it("row 12b / scan 4: a lib/ helper the adapter imports reaches the hash key (the walk is transitive)", () => {
    const read2 = overlay({
      "server/egress-adapters/iron-proxy/route.ts": `import { h } from "@/lib/zz-adapter-helper";\n${read("server/egress-adapters/iron-proxy/route.ts")}`,
      "lib/zz-adapter-helper.ts": 'export { computeActionHash as h } from "@/server/approval/hash-key";\n',
    });
    expect(adapterReach(read2).some((p) => p.includes("server/approval/hash-key.ts"))).toBe(true);
  });

  it("row 13: handler.test.ts stops importing the adapter but keeps a comment naming it", () => {
    const T = "test/egress-adapters/iron-proxy/handler.test.ts";
    const stubbed = read(T)
      .split("\n")
      .map((l) => (/^import .*egress-adapters\/iron-proxy\/handler";$/.test(l) ? `// was: ${l}` : l))
      .join("\n");
    expect(stubbed).not.toEqual(read(T));
    expect(importsHandler(stubbed, T)).toBe(false);
  });

  it("an unresolvable or computed specifier in the closure reds", () => {
    expect(closureProblems(planted(ENTRY, (s) => `import "./no-such-module";\n${s}`))).toEqual(["server/credential-broker/intercept.ts: unresolved ./no-such-module"]);
    expect(closureProblems(planted(ENTRY, (s) => `${s}\nconst m = "./flag"; void import(m);\n`))).toEqual(["server/credential-broker/intercept.ts: computed import specifier"]);
  });
});
