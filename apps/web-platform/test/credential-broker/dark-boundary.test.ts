// #11637, CTO Q9 + security P2-3/P3-4: the broker is dark. Nothing in production imports it except two leaves
// (decision-challenges W1, W3), and no code outside the approval set passes the vend name to anything.
//
// A guard against accidental wiring, not against an adversary (who can delete it). It does not see a path that is computed:
// concatenated or joined from parts, written with an escape (`\x2d`), or built in a template literal.
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { describe, expect, it } from "vitest";

import { PRODUCTION_FILES, PRODUCTION_TREES, stripComments } from "../approval/source-scan";

const ROOT = join(__dirname, "..", "..");
/** source-scan.ts's one production population, shared with the inject-host census and Guard 8 scan 3 (review of #13848, pattern P3-3). */
const TREES = PRODUCTION_TREES;
const FILES = PRODUCTION_FILES;
const CODE = /\.(ts|tsx|mts|cts|js|jsx|mjs|cjs)$/;
const TEST_FILE = /(\.test\.|\.spec\.|__tests__|(^|\/)test\/)/;

/**
 * Every quoted string that contains `credential-broker/`: the specifier of an import, export-from, require, import(),
 * import.meta or jest/vi-style call, whatever the alias or relative prefix. A path fragment is the signal, not the call form.
 */
function brokerSpecifiers(src: string, file?: string): string[] {
  if (!src.includes("credential-broker")) return []; // the parse below is the slow part
  return [...stripComments(src, file).matchAll(/["'`]([^"'`\n]*credential-broker[^"'`\n]*)["'`]/g)].map((m) => m[1]).filter((s) => s.includes("/"));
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

/**
 * file -> the one specifier it may use. A key ending in `/` is a directory prefix (CTO F83): every file under it may use that
 * one specifier and no other. An array value (CTO 2026-12-11 Phase 5; each array-valued key needs its own CTO ruling) is an
 * exact set: every listed specifier is found in the file and none other. The iron-proxy adapter reaches the core only through `intercept.ts`, which re-exports the
 * contract types, `normalizeHost`, `isGithubInjectHost` and `VEND_BODY_CAP_BYTES`.
 */
const SANCTIONED: Record<string, string | readonly string[]> = {
  "server/approval/canonical.ts": "@/server/credential-broker/inject-hosts",
  "server/sentry-scrub.ts": "./credential-broker/vend-audit-keys",
  "server/egress-adapters/iron-proxy/": "@/server/credential-broker/intercept",
  // #9859 Arm D (ADR-325): the Cloudflare outbound HTTPS Worker adapter reaches the core only through intercept.ts.
  "server/egress-adapters/cloudflare/": "@/server/credential-broker/intercept",
  // PR-3b2 (#11637, CTO R7): the egress chain's channel protocol, neither core nor adapter, takes TYPES only from the contract
  // seam (protocol.test.ts pins that the import is `import type`), so it adds no core module to any closure.
  "server/egress-chain/protocol.ts": "@/server/credential-broker/intercept-contract",
  // PR-3b2 (#11637, CTO 2026-12-11 Phase 4 fork A, Guard 6): the forwarder's chain-mode inject set and its arm line read the
  // one tuple; inject-hosts.ts is import-free, so this edge carries no core module.
  "server/egress-forwarder.ts": "./credential-broker/inject-hosts",
  // PR-3b2 (#11637, CTO 2026-12-11 Phase 5): the chain renders the injector config (the inject-host sets and the CA's name
  // constraints, Guard 6; the body cap plus one, F71) and arms the forwarder with the P-d text. Three pinned leaves, no core
  // module (the leaves test below pins each one's imports).
  "server/egress-chain.ts": ["./credential-broker/inject-hosts", "./credential-broker/vend-agent-text", "./credential-broker/vend-limits"],
  // PR-3b2 (#11637, CTO 2026-12-11 Phase 6 fork 1): the dispatcher reaches the broker through the B-1 seam alone (the posture,
  // the one gated chain spawn, the per-session NO_PROXY, the F5 re-read); the flag stays named only by flag.ts.
  "server/cc-dispatcher.ts": "./credential-broker/b1-seam",
  // PR-3b2 (#11637, CTO 2026-12-11 Phase 8 fork A, AC-B16): the human decide surfaces (the decide route, the WebSocket decide
  // and reattach, the landing page) read the broker flag through this one module, one import statement, no type re-export.
  // Nothing in intercept.ts's closure imports it (transport-boundary scans 2 and 4).
  "server/approval/vend-gate.ts": "@/server/credential-broker/flag",
  // PR-3d1 (#13946, CTO Item 2 2026-12-16, CPO P6-a limb 1): boot-time mirror posture self-check at server.listen,
  // through the B-1 seam alone (one import statement; zero direct flag/store imports).
  "server/index.ts": "./credential-broker/b1-seam",
};

const permitted = (k: string): readonly string[] => {
  const v = SANCTIONED[k];
  return typeof v === "string" ? [v] : v;
};

/** The SANCTIONED key that covers `file`: its exact key, else the directory-prefix key it sits under. */
function sanctionKey(file: string): string | undefined {
  if (Object.hasOwn(SANCTIONED, file)) return file;
  return Object.keys(SANCTIONED).find((k) => k.endsWith("/") && file.startsWith(k));
}

/** The (file, specifier) pairs that no SANCTIONED key permits. */
function unsanctioned(found: readonly (readonly [string, string])[]): [string, string][] {
  return found.filter(([f, s]) => {
    const k = sanctionKey(f);
    return k === undefined || !permitted(k).includes(s);
  }).map(([f, s]) => [f, s]);
}

const pairKey = ([f, s]: readonly [string, string]): string => `${f}\u0000${s}`;

/** (file, specifier, count) for every pair that occurs more than once, sorted. */
function repeatedPairs(found: readonly (readonly [string, string])[]): Array<[string, string, number]> {
  const counts = new Map<string, number>();
  for (const p of found) counts.set(pairKey(p), (counts.get(pairKey(p)) ?? 0) + 1);
  return [...counts]
    .filter(([, n]) => n > 1)
    .map(([k, n]) => {
      const [f, s] = k.split("\u0000");
      return [f, s, n] as [string, string, number];
    })
    .sort((a, b) => pairKey([a[0], a[1]]).localeCompare(pairKey([b[0], b[1]])));
}

/** The one pair that legitimately repeats: translate.ts's `import type { ... }` and `import { VEND_BODY_CAP_BYTES }` from intercept. */
const KNOWN_REPEATS: ReadonlyArray<[string, string, number]> = [["server/egress-adapters/iron-proxy/translate.ts", "@/server/credential-broker/intercept", 2]];

describe("dark boundary", () => {
  it("the scan read the production tree", () => {
    expect(outside.length).toBeGreaterThan(400);
    for (const t of TREES) expect([...sources.keys()].some((f) => f.startsWith(`${t}/`)), t).toBe(true);
    // infra/ ships into the image (Dockerfile COPY of infra/egress-forwarder.mjs) and next.config.ts is bundled at build.
    expect(TREES).toContain("infra");
    for (const f of ["next.config.ts", "infra/egress-forwarder.mjs"]) expect(sources.has(f), f).toBe(true);
    for (const f of ["server/cc-dispatcher.ts", "server/agent-runner.ts", "server/agent-env.ts", "server/permission-callback.ts"]) {
      expect(sources.has(f)).toBe(true);
    }
  });

  it("nothing outside server/credential-broker/ imports it, except the two constant leaves and the adapter (through intercept)", () => {
    const found = outside.flatMap(([f, src]) => brokerSpecifiers(src, f).map((s) => [f, s] as const));
    expect(unsanctioned(found)).toEqual([]);
    // Every key is used: an exact key by its file, the directory key by at least one adapter file (no stale entry).
    for (const k of Object.keys(SANCTIONED)) expect(found.some(([f]) => sanctionKey(f) === k), k).toBe(true);
    // An array value is an exact set: every listed specifier is used by its file (no stale entry hides behind the others).
    for (const [k, v] of Object.entries(SANCTIONED)) {
      if (typeof v === "string") continue;
      expect(new Set(found.filter(([f]) => sanctionKey(f) === k).map(([, s]) => s)), k).toEqual(new Set(v));
    }
    // Each edge counts: a second import of a sanctioned specifier is a new edge, not "the same" one (the subset check above
    // cannot see it). translate.ts splits its type and value imports of intercept, so that pair is pinned at 2.
    expect(repeatedPairs(found)).toEqual(KNOWN_REPEATS);
    expect(found.length).toBe(new Set(found.map(pairKey)).size + KNOWN_REPEATS.reduce((n, [, , c]) => n + c - 1, 0));
    const adapter = found.filter(([f]) => f.startsWith("server/egress-adapters/iron-proxy/")).map(([f]) => f);
    // PR-3b2 (#11637): the hook's CONNECT gate, channel client, service and entry point join, each through intercept only.
    expect(new Set(adapter)).toEqual(
      new Set(
        ["channel-client.ts", "connect.ts", "handler.ts", "hook-service.ts", "main.ts", "route.ts", "translate.ts"].map((f) => `server/egress-adapters/iron-proxy/${f}`),
      ),
    );
    const cfAdapter = found.filter(([f]) => f.startsWith("server/egress-adapters/cloudflare/")).map(([f]) => f);
    expect(new Set(cfAdapter)).toEqual(
      new Set(["handler.ts", "translate.ts", "types.ts"].map((f) => `server/egress-adapters/cloudflare/${f}`)),
    );
  });

  it("the leaves import only import-free modules, so they cannot carry the decision module in (W3, F10)", () => {
    const imports = (file: string) => {
      const src = stripComments(sources.get(file) ?? "", file);
      expect(src.length).toBeGreaterThan(100);
      expect(src).not.toMatch(/\brequire\b|\bimport\s*\(/);
      // No backtick and no whitespace: a static specifier has neither, and an agent text may hold "from `gh api`" or end a line in "from ".
      return [...src.matchAll(/\bfrom\s*["']([^"'\s]*)["']|\bimport\s*["']([^"'\s]*)["']/g)].map((m) => m[1] ?? m[2]).sort();
    };
    expect(imports("server/credential-broker/vend-audit-keys.ts")).toEqual(["./inject-hosts", "@/lib/is-uuid"]);
    expect(imports("server/credential-broker/inject-hosts.ts")).toEqual([]);
    // PR-3b2 (#11637, CTO 2026-12-11 Phase 5): the chain's two further leaves.
    expect(imports("server/credential-broker/vend-limits.ts")).toEqual([]);
    expect(imports("server/credential-broker/vend-agent-text.ts")).toEqual(["./inject-hosts", "./vend-audit-keys"]);
    expect(imports("lib/is-uuid.ts")).toEqual([]);
    // #13872: the REST body parser names canonical.ts in a type only, so the two form no import cycle at run time.
    expect(imports("server/approval/vend-rest-body.ts")).toEqual(["./canonical"]);
    expect(sources.get("server/approval/vend-rest-body.ts")).toMatch(/^import type \{ VendRestTemplate \} from "\.\/canonical";$/m);
  });

  it("the flag is named only by flag.ts, through its one reader (the bulk flag snapshot names no flag)", () => {
    const FLAG = /readCredentialBrokerFlagDetailed|["'`]credential-broker["'`]/;
    const readers = [...sources].filter(([f, src]) => f !== "lib/feature-flags/server.ts" && FLAG.test(src) && FLAG.test(stripComments(src, f))).map(([f]) => f);
    expect(readers).toEqual(["server/credential-broker/flag.ts"]);
  });

  it("the vend name is in the approval set, its canonical builder, the card surfaces (#11637 PR-3a), the tier map and the broker only", () => {
    const named = [...sources].filter(([f, src]) => VEND.test(src) && VEND.test(stripComments(src, f))).map(([f]) => f).sort();
    expect(named).toEqual([
      // PR-3a: the vend card. The landing page counts and echoes for vend rows, the wire carries the client-safe name, the
      // frame builder adds the hash, and render / view-model / reattach show a verified vend row.
      "app/(dashboard)/dashboard/approvals/[id]/page.tsx",
      "lib/approval-wire.ts",
      "server/approval/canonical.ts",
      "server/approval/card-frame.ts",
      // PR-3b2 (AC-B16): decide gates a vend approve on the broker flag before the RPC.
      "server/approval/decide.ts",
      "server/approval/reattach.ts",
      "server/approval/render.ts",
      "server/approval/tools.ts",
      // PR-3c (CTO T3, CPO P-3c-2): vend approval card emission and live status updates inside server/approval/.
      "server/approval/vend-card-emit.ts",
      "server/approval/view-model.ts",
      // PR-3c (CTO T3, CLO L28(b)): production channelDepsFactory filters listLive strictly to CREDENTIAL_VEND_TOOL.
      "server/credential-broker/channel-deps.ts",
      "server/credential-broker/vend-create.ts",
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
    'const r = /[/*]/; import("@/server/credential-broker/vend-decision"); /* x */',
    'const u = /^https?:\\/\\//; import("@/server/credential-broker/vend-decision");',
  ])("%s", (src) => {
    expect(brokerSpecifiers(src)).toHaveLength(1);
  });
  it("a comment is not an import, and a string that looks like a comment does not hide one", () => {
    expect(brokerSpecifiers('// import "@/server/credential-broker/flag"')).toEqual([]);
    expect(brokerSpecifiers('/* import "@/server/credential-broker/flag" */')).toEqual([]);
    expect(brokerSpecifiers('const a = "/*"; import "@/server/credential-broker/flag"; const b = "*/";')).toHaveLength(1);
  });
  it("the directory key permits only intercept, only under iron-proxy/ (F83)", () => {
    const ok = "@/server/credential-broker/intercept";
    expect(unsanctioned([["server/egress-adapters/iron-proxy/route.ts", ok]])).toEqual([]);
    expect(unsanctioned([["server/egress-adapters/iron-proxy/sub/x.ts", ok]])).toEqual([]);
    for (const bad of [
      ["server/egress-adapters/iron-proxy/route.ts", "@/server/credential-broker/egress-policy"],
      ["server/egress-adapters/iron-proxy/translate.ts", "@/server/credential-broker/intercept-contract"],
      ["server/egress-adapters/iron-proxy/translate.ts", "@/server/credential-broker/vend-limits"],
      ["server/egress-adapters/iron-proxy/handler.ts", "../../credential-broker/intercept"],
      ["server/egress-adapters/iron-proxy-v2/route.ts", ok],
      ["server/egress-adapters/other.ts", ok],
      ["server/cc-dispatcher.ts", ok],
      ["server/index.ts", "./credential-broker/flag"],
    ] as const) expect(unsanctioned([bad]), bad.join(" -> ")).toEqual([bad]);
  });
  it("a duplicate sanctioned import is a repeated pair (history F-H4: the subset check alone passes it)", () => {
    const base: Array<readonly [string, string]> = [
      ["server/approval/canonical.ts", "@/server/credential-broker/inject-hosts"],
      ["server/egress-adapters/iron-proxy/translate.ts", "@/server/credential-broker/intercept"],
      ["server/egress-adapters/iron-proxy/translate.ts", "@/server/credential-broker/intercept"],
    ];
    expect(repeatedPairs(base)).toEqual(KNOWN_REPEATS);
    const dup = [...base, ["server/approval/canonical.ts", "@/server/credential-broker/inject-hosts"] as const];
    expect(unsanctioned(dup)).toEqual([]);
    expect(repeatedPairs(dup)).not.toEqual(KNOWN_REPEATS);
  });
  it("the vend-name pattern sees the identifier and the literal", () => {
    expect(VEND.test('create({ tool: "mcp__soleur_platform__credential_vend" })')).toBe(true);
    expect(VEND.test("create({ tool: CREDENTIAL_VEND_TOOL })")).toBe(true);
  });
});
