// #11637 PR-3b2 Phase 6, Guard 12 (CTO R14, R22; CLO AC-B4, P14): the B-1 seam has no bypass. Production's seam refuses every
// session until PR-3c, there is no B-1 stub, and no tracked production file calls the chain spawn function except
// b1-seam.ts, once, behind the seam's admission. The posture resolver reads the flag once and records a refusal the notice
// hook can read; the per-session NO_PROXY drops exactly the entries an inject host matches (CTO Phase 6 fork 7).
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import ts from "typescript";
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  flag: { on: false } as { on: boolean; subreason?: string },
  flagReads: 0,
  mirror: false,
  refusals: [] as Array<[string, string, unknown]>,
  spawns: 0,
  generation: 0,
}));
vi.mock("@/server/credential-broker/flag", () => ({
  resolveCredentialBrokerFlag: vi.fn(async () => {
    h.flagReads += 1;
    return h.flag;
  }),
  credentialBrokerMirrorOn: () => h.mirror,
}));
vi.mock("@/server/egress-chain", () => ({
  refuseEgressChain: (c: string, stage: string, extra?: unknown) => {
    h.generation += 1;
    h.refusals.push([c, stage, extra]);
  },
  egressChainStatus: () => ({ generation: h.generation, state: "ended", cause: "refused", stage: null }),
  spawnEgressChain: vi.fn(async () => {
    h.spawns += 1;
    return { ok: false, stage: "spawn-failed" };
  }),
}));

import {
  B1_REFUSAL_CONDITIONS,
  b1Admit,
  PRE_SPAWN_STEPS,
  brokerFlagReadsOff,
  brokerSessionNoProxy,
  resolveBrokerPosture,
  startBrokerChain,
} from "@/server/credential-broker/b1-seam";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { noProxyMatches, WEB_EGRESS_NO_PROXY } from "@/server/sandbox-network-access";

const APP = join(__dirname, "..", "..");
const SEAM = "server/credential-broker/b1-seam.ts";
const CONV = "11111111-1111-4111-8111-111111111111";
const WS = "22222222-2222-4222-8222-222222222222";
const USER = "33333333-3333-4333-8333-333333333333";
const session = (over: Record<string, unknown> = {}) => ({
  conversationId: CONV,
  workspaceId: WS,
  requesterUserId: USER,
  repoUrl: "https://github.com/acme/widgets",
  installationId: 4242,
  ...over,
});

beforeEach(() => {
  h.flag = { on: false, subreason: "off" };
  h.flagReads = 0;
  h.mirror = false;
  h.refusals.length = 0;
  h.spawns = 0;
});

describe("the production seam refuses every session (Guard 12 row 1)", () => {
  it("refuses with the one condition for every workspace, including random ones", () => {
    expect(B1_REFUSAL_CONDITIONS).toEqual(["store-absent"]);
    for (const workspaceId of [WS, "", "00000000-0000-4000-8000-000000000000", ...Array.from({ length: 64 }, () => randomUUID())]) {
      expect(b1Admit({ workspaceId })).toEqual({ admit: false, condition: "store-absent" });
    }
  });

  it("the seam has no admitting literal, takes one parameter, and reads no environment, global or store (rows 1 and 3)", () => {
    const src = readFileSync(join(APP, SEAM), "utf8");
    const sf = ts.createSourceFile(SEAM, src, ts.ScriptTarget.Latest, true);
    const fn = sf.statements.find((s): s is ts.FunctionDeclaration => ts.isFunctionDeclaration(s) && s.name?.text === "b1Admit");
    expect(fn).toBeDefined();
    expect(fn!.parameters).toHaveLength(1);
    const body = fn!.body!.getText(sf);
    expect(body).not.toMatch(/admit\s*:\s*true/);
    expect(src).not.toMatch(/(?<!readonly )admit\s*:\s*true/);
    expect(src).not.toMatch(/process\.env|globalThis|process\.argv|readFileSync|createServiceClient|supabase/);
  });
});

// CTO R1 (review D1): the dispatcher reads the flag once, in its cold-dispatch Promise.all, for every repo-lifecycle session; the
// posture takes that read and the web-access grant and makes no read of its own.
describe("the cold-dispatch posture", () => {
  const ON = { on: true } as const;
  const reads = (flag: { on: boolean; subreason?: string }, webEntitled = true) => ({ flag: flag as never, webEntitled });

  it("flag off: off, no read of its own, nothing recorded", () => {
    expect(resolveBrokerPosture(session(), reads({ on: false, subreason: "off" }))).toEqual({ kind: "off" });
    expect(h.flagReads).toBe(0);
    expect(h.refusals).toEqual([]);
  });

  it.each(["read-failed", "fell-back", "no-workspace"])("flag unresolvable (%s), mirror 0: off, as today", (subreason) => {
    expect(resolveBrokerPosture(session(), reads({ on: false, subreason }))).toEqual({ kind: "off" });
    expect(h.refusals).toEqual([]);
  });

  it.each(["read-failed", "fell-back"])("flag unreadable (%s), mirror 1: refused flag-unreadable, never off (no unscoped mint)", (subreason) => {
    h.mirror = true;
    const p = resolveBrokerPosture(session(), reads({ on: false, subreason }));
    expect(p).toEqual({ kind: "refused", stage: "flag-unreadable", generation: h.generation });
    expect(h.refusals).toEqual([[CONV, "flag-unreadable", undefined]]);
    expect(h.flagReads).toBe(0);
  });

  it("flag off, mirror 1: off (the mirror alone never refuses a definite off, and never turns anything on)", () => {
    h.mirror = true;
    expect(resolveBrokerPosture(session(), reads({ on: false, subreason: "off" }))).toEqual({ kind: "off" });
    expect(resolveBrokerPosture(session(), reads({ on: false, subreason: "no-workspace" }))).toEqual({ kind: "off" });
  });

  it("flag on, web access off (or its read blipped false): refused web-off before the seam, no admission", () => {
    const p = resolveBrokerPosture(session(), reads(ON, false));
    expect(p).toEqual({ kind: "refused", stage: "web-off", generation: h.generation });
    expect(h.refusals).toEqual([[CONV, "web-off", undefined]]);
    expect(h.spawns).toBe(0);
  });

  it("flag on: B-1 refused, mirrored with only the workspace id and the condition name, with the tombstone's generation", () => {
    const p = resolveBrokerPosture(session(), reads(ON));
    expect(p).toEqual({ kind: "refused", stage: "b1-refused", generation: h.generation });
    expect(h.refusals).toEqual([[CONV, "b1-refused", { workspaceId: WS, condition: "store-absent" }]]);
    expect(h.flagReads).toBe(0);
    expect(h.spawns).toBe(0);
  });

  it("flag on: the seam is consulted before the scope (no repository still reads b1-refused)", () => {
    const p = resolveBrokerPosture(session({ repoUrl: null, installationId: null }), reads(ON));
    expect(p).toMatchObject({ kind: "refused", stage: "b1-refused" });
  });
});

describe("the gated spawn (Guard 12 row 2)", () => {
  it("a forged admission spawns nothing and refuses spawn-failed", async () => {
    const forged = Object.freeze({ ...session(), scope: { repositories: ["acme/widgets"], tokenRepositoryNames: ["widgets"] } });
    const deps = { spawnForwarder: vi.fn(), armForwarder: vi.fn(), channelDepsFactory: vi.fn() };
    const out = await startBrokerChain(forged as never, deps as never);
    expect(out).toMatchObject({ kind: "refused", stage: "spawn-failed" });
    // The pre-spawn refusal names its step (a closed-set token, never error text; observability P3-1, CLO L28c).
    expect(h.refusals.at(-1)).toEqual([CONV, "spawn-failed", { step: "admission" }]);
    expect(h.spawns).toBe(0);
    expect(deps.spawnForwarder).not.toHaveBeenCalled();
    expect(deps.channelDepsFactory).not.toHaveBeenCalled();
  });
});

describe("pre-spawn refusal steps (observability P3-1)", () => {
  it("every pre-spawn spawn-failed refusal in the seam passes a step from the closed set", () => {
    const src = readFileSync(join(APP, SEAM), "utf8").replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
    const calls = [...src.matchAll(/refused\(([^)]*?"spawn-failed"[^)]*)\)/g)].map((m) => m[1]);
    expect(calls.length).toBeGreaterThanOrEqual(3);
    for (const c of calls) expect(c, c).toMatch(/\{ step(: (step|"[a-z-]+"))? \}/);
    const steps = [...src.matchAll(/(?:step = |step: )"([a-z-]+)"/g)].map((m) => m[1]);
    for (const st of steps) expect(PRE_SPAWN_STEPS as readonly string[], st).toContain(st);
  });
});

describe("the per-session NO_PROXY (Guard 6 row 4; CTO Phase 6 fork 7)", () => {
  it("no inject host matches it", () => {
    for (const host of GITHUB_INJECT_HOSTS) expect(noProxyMatches(host, brokerSessionNoProxy())).toBeUndefined();
  });
  it("the remaining entries keep their order, and the dropped set is exactly the entries an inject host matched", () => {
    const base = WEB_EGRESS_NO_PROXY.split(",");
    const kept = brokerSessionNoProxy().split(",");
    const dropped = base.filter((e) => !kept.includes(e));
    expect(kept).toEqual(base.filter((e) => kept.includes(e)));
    expect(dropped.sort()).toEqual(base.filter((e) => GITHUB_INJECT_HOSTS.some((h) => noProxyMatches(h, e) !== undefined)).sort());
    expect(dropped.sort()).toEqual(["*.github.com", "github.com"]);
  });
  it("the flag-off value is untouched", () => {
    expect(WEB_EGRESS_NO_PROXY).toBe(
      "localhost,127.0.0.1,::1,api.anthropic.com,mcp-proxy.anthropic.com,statsig.anthropic.com,*.sentry.io,*.datadoghq.com,*.supabase.co,*.supabase.in,api.stripe.com,github.com,*.github.com",
    );
  });
});

describe("the F5 warm re-read", () => {
  it.each([
    [{ on: true }, false],
    [{ on: false, subreason: "off" }, true],
    [{ on: false, subreason: "read-failed" }, false],
    [{ on: false, subreason: "fell-back" }, false],
  ])("%j -> definitively off: %s", async (flag, off) => {
    h.flag = flag;
    await expect(brokerFlagReadsOff(WS)).resolves.toBe(off);
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Guard 12: the caller scan over every tracked production file of the app (R22)
// ---------------------------------------------------------------------------------------------------------------------------

const SPAWN = "spawnEgressChain";
const TEST_PATH = /(^|\/)test\/|\.test\.|\.spec\.|__tests__/;

/** Every `spawnEgressChain(...)` call in production sources: [file, enclosing function name, admission-checked before it]. */
function spawnCallers(sources: ReadonlyArray<{ file: string; text: string }>): Array<{ file: string; fn: string; gated: boolean }> {
  const out: Array<{ file: string; fn: string; gated: boolean }> = [];
  for (const { file, text } of sources) {
    if (!text.includes(SPAWN)) continue;
    const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true, file.endsWith("x") ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
    const visit = (n: ts.Node) => {
      if (ts.isCallExpression(n)) {
        const callee = n.expression;
        const name = ts.isIdentifier(callee) ? callee.text : ts.isPropertyAccessExpression(callee) ? callee.name.text : "";
        if (name === SPAWN) {
          let p: ts.Node | undefined = n.parent;
          while (p && !ts.isFunctionDeclaration(p) && !ts.isFunctionExpression(p) && !ts.isArrowFunction(p) && !ts.isMethodDeclaration(p)) p = p.parent;
          const fnName = p && (ts.isFunctionDeclaration(p) || ts.isMethodDeclaration(p)) && p.name ? p.name.getText(sf) : "<anonymous>";
          const before = p ? text.slice(p.getStart(sf), n.getStart(sf)) : "";
          out.push({ file, fn: fnName, gated: /if \(!admissions\.has\(admission\)\)/.test(before) && /admissions\.delete\(admission\)/.test(before) });
        }
      }
      ts.forEachChild(n, visit);
    };
    visit(sf);
  }
  return out;
}

function trackedProductionSources(): Array<{ file: string; text: string }> {
  const files = execFileSync("git", ["ls-files", "-z", "--cached", "--others", "--exclude-standard"], { cwd: APP, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 })
    .split("\0")
    .filter((f) => /\.(ts|tsx|mts|cts|js|jsx|mjs|cjs)$/.test(f) && !/\.d\.ts$/.test(f) && !TEST_PATH.test(f) && !f.includes("node_modules/") && existsSync(join(APP, f)));
  return files.map((file) => ({ file, text: readFileSync(join(APP, file), "utf8") }));
}

const violations = (callers: ReturnType<typeof spawnCallers>): string[] => {
  const out: string[] = [];
  if (callers.length === 0) out.push("the scan found zero call sites");
  for (const c of callers) {
    if (c.file !== SEAM) out.push(`${c.file} calls ${SPAWN}`);
    else if (c.fn !== "startBrokerChain" || !c.gated) out.push(`${SEAM}:${c.fn} calls ${SPAWN} outside the admission check`);
  }
  if (callers.filter((c) => c.file === SEAM).length > 1) out.push(`${SEAM} calls ${SPAWN} more than once`);
  return out;
};

describe("Guard 12: no production caller of the spawn bypasses the seam", () => {
  const sources = trackedProductionSources();

  it("the scan read the tracked production tree", () => {
    expect(sources.length).toBeGreaterThan(900);
    for (const f of ["server/cc-dispatcher.ts", SEAM, "server/egress-chain.ts", "infra/egress-forwarder.mjs"]) expect(sources.some((s) => s.file === f), f).toBe(true);
  });

  it("exactly one production call, in b1-seam.ts's startBrokerChain, behind the single-use admission", () => {
    expect(violations(spawnCallers(sources))).toEqual([]);
    expect(spawnCallers(sources)).toEqual([{ file: SEAM, fn: "startBrokerChain", gated: true }]);
  });

  it("must-pass: a call of the spawn function from test/** is not a production caller", () => {
    expect(TEST_PATH.test("test/infra/egress-chain/harness.ts")).toBe(true);
    expect(violations(spawnCallers([...sources, { file: "test/infra/egress-chain/harness.ts", text: `${SPAWN}(x);` }].filter((s) => !TEST_PATH.test(s.file))))).toEqual([]);
  });

  it("row 2: a second production call after the seam-guarded one is red", () => {
    const seam = sources.find((s) => s.file === SEAM)!;
    const extra = { file: SEAM, text: `${seam.text}\nexport async function bypass(i: never) { return ${SPAWN}(i); }\n` };
    expect(violations(spawnCallers([...sources.filter((s) => s.file !== SEAM), extra]))).not.toEqual([]);
    const dispatcher = { file: "server/cc-dispatcher.ts", text: `${SPAWN}(input);` };
    expect(violations(spawnCallers([...sources, dispatcher]))).toContain(`server/cc-dispatcher.ts calls ${SPAWN}`);
  });

  it("row 2b: the admission check removed from the one call is red", () => {
    const seam = sources.find((s) => s.file === SEAM)!;
    expect(seam.text.split("if (!admissions.has(admission))")).toHaveLength(2);
    const mutated = { file: SEAM, text: seam.text.replace("if (!admissions.has(admission))", "if (false)") };
    expect(violations(spawnCallers([...sources.filter((s) => s.file !== SEAM), mutated]))).not.toEqual([]);
  });

  it("row 4 and the harness row: a scan limited to cc-dispatcher.ts finds zero sites, which is red", () => {
    expect(violations(spawnCallers(sources.filter((s) => s.file === "server/cc-dispatcher.ts")))).toEqual(["the scan found zero call sites"]);
  });
});
