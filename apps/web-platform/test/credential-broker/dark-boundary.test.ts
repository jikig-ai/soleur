// #11637, CTO Q9 + security P2-3/P3-4: the broker is dark. Nothing in production imports it except two import-free constant
// leaves (decision-challenges W1, W3), and no code outside the approval set passes the vend name to anything.
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { describe, expect, it } from "vitest";

const ROOT = join(__dirname, "..", "..");
const TREES = ["server", "lib", "app", "components", "hooks", "scripts"];
const FILES = ["middleware.ts", "instrumentation.ts", "sentry.server.config.ts", "sentry.edge.config.ts", "sentry.client.config.ts"];
const CODE = /\.(ts|tsx|mts|cts|js|jsx|mjs|cjs)$/;
const TEST_FILE = /(\.test\.|\.spec\.|__tests__|(^|\/)test\/)/;

/** Comments out, strings kept: a specifier is a string, and a commented-out import is not an import. */
export function stripComments(src: string): string {
  let out = "";
  let i = 0;
  let quote = "";
  while (i < src.length) {
    const c = src[i];
    const two = src.slice(i, i + 2);
    if (quote) {
      out += c;
      if (c === "\\") {
        out += src[i + 1] ?? "";
        i += 2;
        continue;
      }
      if (c === quote || (c === "\n" && quote !== "`")) quote = "";
      i += 1;
    } else if (two === "//") {
      while (i < src.length && src[i] !== "\n") i += 1;
    } else if (two === "/*") {
      const end = src.indexOf("*/", i + 2);
      out += " ";
      i = end === -1 ? src.length : end + 2;
    } else {
      if (c === '"' || c === "'" || c === "`") quote = c;
      out += c;
      i += 1;
    }
  }
  return out;
}

/**
 * Every quoted string that contains `credential-broker/`: the specifier of an import, export-from, require, import(),
 * import.meta or jest/vi-style call, whatever the alias or relative prefix. A path fragment is the signal, not the call form,
 * so a new call form cannot slip past.
 */
export function brokerSpecifiers(src: string): string[] {
  return [...stripComments(src).matchAll(/["'`]([^"'`\n]*credential-broker[^"'`\n]*)["'`]/g)].map((m) => m[1]).filter((s) => s.includes("/"));
}

const VEND = /CREDENTIAL_VEND_TOOL|credential_vend/;

function walk(dir: string): string[] {
  if (!existsSync(dir)) return [];
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n);
    if (n === "node_modules" || n.startsWith(".")) return [];
    return statSync(p).isDirectory() ? walk(p) : [p];
  });
}

const sources = new Map(
  [...TREES.flatMap((t) => walk(join(ROOT, t))), ...FILES.map((f) => join(ROOT, f)).filter((f) => existsSync(f))]
    .filter((f) => CODE.test(f))
    .map((f) => [relative(ROOT, f), readFileSync(f, "utf8")] as const)
    .filter(([f]) => !TEST_FILE.test(f)),
);
const outside = [...sources].filter(([f]) => !f.startsWith("server/credential-broker/"));

/** file -> the one specifier it may use. */
const SANCTIONED: Record<string, string> = {
  "server/approval/canonical.ts": "@/server/credential-broker/inject-hosts",
  "server/sentry-scrub.ts": "./credential-broker/vend-audit-keys",
};

describe("dark boundary", () => {
  it("the scan read the production tree", () => {
    expect(outside.length).toBeGreaterThan(400);
    for (const t of TREES) expect([...sources.keys()].some((f) => f.startsWith(`${t}/`))).toBe(true);
    for (const f of ["server/cc-dispatcher.ts", "server/agent-runner.ts", "server/agent-env.ts", "server/permission-callback.ts"]) {
      expect(sources.has(f)).toBe(true);
    }
  });

  it("nothing outside server/credential-broker/ imports it, except the two constant leaves", () => {
    const found = outside.flatMap(([f, src]) => brokerSpecifiers(src).map((s) => [f, s]));
    expect(found.sort()).toEqual(Object.entries(SANCTIONED).sort());
  });

  it("the two leaves import nothing, so they cannot carry the decision module in", () => {
    for (const leaf of ["inject-hosts", "vend-audit-keys"]) {
      const src = stripComments(sources.get(`server/credential-broker/${leaf}.ts`) ?? "");
      expect(src.length).toBeGreaterThan(100);
      expect(src).not.toMatch(/\bimport\b|\brequire\b|\bfrom\s+["']/);
    }
  });

  it("the flag is read only by flag.ts, through its one reader", () => {
    const readers = [...sources].filter(([f, src]) => f !== "lib/feature-flags/server.ts" && /readCredentialBrokerFlagDetailed|["'`]credential-broker["'`]/.test(stripComments(src))).map(([f]) => f);
    expect(readers).toEqual(["server/credential-broker/flag.ts"]);
  });

  it("the vend name is in the approval set, its canonical builder, the re-emit skip, the tier map and the broker only", () => {
    const named = [...sources].filter(([, src]) => VEND.test(stripComments(src))).map(([f]) => f).sort();
    expect(named).toEqual([
      "server/approval/canonical.ts",
      "server/approval/reattach.ts",
      "server/approval/tools.ts",
      "server/credential-broker/vend-decision.ts",
      "server/tool-tiers.ts",
    ]);
  });
});

describe("the scanner reds on what it must", () => {
  it.each([
    'import { decideVend } from "@/server/credential-broker/vend-decision";',
    "import x from '../credential-broker/flag';",
    'export * from "./credential-broker/vend-decision";',
    'const m = await import("@/server/credential-broker/vend-decision");',
    "const m = require(`@/server/credential-broker/flag`);",
    'import { a } from "./ok"; // fine\nimport { b } from "./credential-broker/vend-audit";',
    'const url = "http://x"; import("./credential-broker/flag");',
  ])("%s", (src) => {
    expect(brokerSpecifiers(src)).toHaveLength(1);
  });
  it("a comment is not an import, and a string that looks like a comment does not hide one", () => {
    expect(brokerSpecifiers('// import "@/server/credential-broker/flag"')).toEqual([]);
    expect(brokerSpecifiers('/* import "@/server/credential-broker/flag" */')).toEqual([]);
    expect(brokerSpecifiers('const a = "/*"; import "@/server/credential-broker/flag"; const b = "*/";')).toHaveLength(1);
  });
  it("the vend-name pattern sees the identifier and the literal", () => {
    expect(VEND.test('create({ tool: "mcp__soleur_platform__credential_vend" })')).toBe(true);
    expect(VEND.test("create({ tool: CREDENTIAL_VEND_TOOL })")).toBe(true);
  });
});
