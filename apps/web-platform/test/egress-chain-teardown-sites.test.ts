/**
 * #11637 PR-3b2 Phase 5, Guard 11: every teardown reaches the chain (R5, R22, F3).
 *
 *   - every call of `teardownEgressForwarder` in production code passes a literal cause from the closed set, enumerated by
 *     AST across the whole app (not a fixed list, not one file);
 *   - `teardownEgressForwarder` calls `disposeEgressChain(conversationId, cause)` as its first statement (before its kill
 *     and before its no-forwarder early return);
 *   - every `egressForwarders.delete` outside the chokepoint sits under a `?.proc === proc` identity guard;
 *   - the forwarder's exit handler, inside its identity guard, calls `markChainDead(conversationId, "forwarder-exit", ...)`
 *     only behind the bind check (`entry.port !== 0`): an exit before the bind is `spawn-failed`, never chain-dead;
 *   - the reaper reaches the chain reaper;
 *   - the import runs one way: egress-forwarder.ts imports egress-chain.ts, and nothing under egress-chain imports the forwarder.
 *
 * Each checker is a pure function over source text; the mutation rows apply the plan's Guard 11 mutations to the real
 * sources (text edits) and assert the checker reports them.
 */
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";

import ts from "typescript";
import { describe, expect, it } from "vitest";

const APP = join(__dirname, "..");
const FORWARDER = "server/egress-forwarder.ts";
const DISPATCHER = "server/cc-dispatcher.ts";
const CHAIN = "server/egress-chain.ts";

/** The causes a teardown site may pass (`EgressTeardownCause`): the chain's own ends (chain-dead, token-expiry) are not teardowns. */
const TEARDOWN_CAUSES = new Set(["web-off", "flag-off", "session-end", "factory-throw", "superseded"]);

const read = (rel: string) => readFileSync(join(APP, rel), "utf8");
const parse = (rel: string, text: string) => ts.createSourceFile(rel, text, ts.ScriptTarget.Latest, true, rel.endsWith("x") ? ts.ScriptKind.TSX : ts.ScriptKind.TS);

/** Production sources: everything under the app's code roots, never tests, fixtures, node_modules or build output. */
function productionFiles(roots: readonly string[] = ["server", "app", "lib", "components", "hooks", "middleware.ts", "server.ts"]): string[] {
  const out: string[] = [];
  const walk = (rel: string) => {
    let st;
    try {
      st = statSync(join(APP, rel));
    } catch {
      return;
    }
    if (st.isDirectory()) {
      for (const e of readdirSync(join(APP, rel))) {
        if (e === "node_modules" || e.startsWith(".")) continue;
        walk(join(rel, e));
      }
    } else if (/\.(ts|tsx|mts)$/.test(rel) && !/\.d\.ts$/.test(rel) && !/\.test\.tsx?$/.test(rel)) out.push(relative(APP, join(APP, rel)));
  };
  for (const r of roots) walk(r);
  return out;
}

function walk(node: ts.Node, visit: (n: ts.Node) => void): void {
  visit(node);
  ts.forEachChild(node, (c) => walk(c, visit));
}

const isCallTo = (n: ts.Node, name: string): n is ts.CallExpression =>
  ts.isCallExpression(n) && ts.isIdentifier(n.expression) && n.expression.text === name;

interface Site {
  file: string;
  line: number;
  cause: string | null;
}

/** Every call of `teardownEgressForwarder` in the given sources, with its literal cause (null when not a string literal). */
function teardownSites(sources: ReadonlyArray<{ file: string; text: string }>): Site[] {
  const sites: Site[] = [];
  for (const { file, text } of sources) {
    if (!text.includes("teardownEgressForwarder")) continue;
    const sf = parse(file, text);
    walk(sf, (n) => {
      if (!isCallTo(n, "teardownEgressForwarder")) return;
      const arg = n.arguments[1];
      sites.push({
        file,
        line: sf.getLineAndCharacterOfPosition(n.getStart()).line + 1,
        cause: arg && (ts.isStringLiteral(arg) || ts.isNoSubstitutionTemplateLiteral(arg)) ? arg.text : null,
      });
    });
  }
  return sites;
}

/** Violations of "every site passes a literal cause from the closed set"; zero sites is itself a violation. */
function siteViolations(sites: readonly Site[]): string[] {
  if (sites.length === 0) return ["no teardownEgressForwarder call site found"];
  return sites.filter((s) => s.cause === null || !TEARDOWN_CAUSES.has(s.cause)).map((s) => `${s.file}:${s.line} cause ${s.cause ?? "<not a literal>"}`);
}

function findFunction(sf: ts.SourceFile, name: string): ts.FunctionDeclaration | undefined {
  let found: ts.FunctionDeclaration | undefined;
  walk(sf, (n) => {
    if (ts.isFunctionDeclaration(n) && n.name?.text === name) found ??= n;
  });
  return found;
}

/** `teardownEgressForwarder`'s first statement is `disposeEgressChain(conversationId, cause)`. */
function chokepointViolations(text: string): string[] {
  const fn = findFunction(parse(FORWARDER, text), "teardownEgressForwarder");
  if (!fn?.body) return ["teardownEgressForwarder not found"];
  const first = fn.body.statements[0];
  const ok =
    first !== undefined &&
    ts.isExpressionStatement(first) &&
    isCallTo(first.expression, "disposeEgressChain") &&
    first.expression.arguments.map((a) => a.getText()).join(",") === "conversationId,cause";
  return ok ? [] : ["disposeEgressChain(conversationId, cause) is not the first statement of teardownEgressForwarder"];
}

/** An `if` whose condition is `egressForwarders.get(<id>)?.proc === proc`. */
const isIdentityGuard = (n: ts.Node): n is ts.IfStatement =>
  ts.isIfStatement(n) && /egressForwarders\.get\([^)]*\)\?\.proc\s*===\s*proc\b/.test(n.expression.getText());

/** Every `egressForwarders.delete` outside the chokepoint sits under an identity guard. */
function deleteViolations(text: string): string[] {
  const sf = parse(FORWARDER, text);
  const out: string[] = [];
  walk(sf, (n) => {
    if (!(ts.isCallExpression(n) && n.expression.getText() === "egressForwarders.delete")) return;
    let p: ts.Node | undefined = n.parent;
    let ok = false;
    while (p) {
      if (isIdentityGuard(p)) ok = true;
      if (ts.isFunctionDeclaration(p) && p.name?.text === "teardownEgressForwarder") ok = true;
      p = p.parent;
    }
    if (!ok) out.push(`unguarded egressForwarders.delete at line ${sf.getLineAndCharacterOfPosition(n.getStart()).line + 1}`);
  });
  return out;
}

/**
 * The forwarder's `proc.on("exit", ...)` handler: inside its identity guard, `markChainDead(conversationId, "forwarder-exit",
 * ...)` behind `entry.port !== 0`; and no `markChainDead` anywhere else in the forwarder (a pre-bind exit path never calls it).
 */
function exitHandlerViolations(text: string): string[] {
  const sf = parse(FORWARDER, text);
  const out: string[] = [];
  const calls: ts.CallExpression[] = [];
  walk(sf, (n) => {
    if (isCallTo(n, "markChainDead")) calls.push(n);
  });
  const good = calls.filter((c) => {
    const [cid, stage] = c.arguments;
    if (cid?.getText() !== "conversationId" || !stage || !ts.isStringLiteral(stage) || stage.text !== "forwarder-exit") return false;
    let bindGuard = false;
    let identity = false;
    let exitHandler = false;
    for (let p: ts.Node | undefined = c.parent; p; p = p.parent) {
      if (ts.isIfStatement(p) && /^entry\.port\s*!==\s*0$/.test(p.expression.getText()) && !identity) bindGuard = true;
      if (isIdentityGuard(p)) identity = true;
      if (ts.isCallExpression(p) && p.expression.getText() === "proc.on" && p.arguments[0]?.getText() === '"exit"') exitHandler = true;
    }
    return bindGuard && identity && exitHandler;
  });
  if (good.length !== 1) out.push(`expected one guarded markChainDead(forwarder-exit) in the exit handler, found ${good.length}`);
  if (calls.length !== good.length) out.push(`${calls.length - good.length} markChainDead call(s) outside the guarded exit handler`);
  return out;
}

/** `reapOrphanEgressForwarders` calls `reapOrphanEgressChains()`. */
function reaperViolations(text: string): string[] {
  const fn = findFunction(parse(FORWARDER, text), "reapOrphanEgressForwarders");
  let found = false;
  if (fn) walk(fn, (n) => void (isCallTo(n, "reapOrphanEgressChains") && (found = true)));
  return found ? [] : ["reapOrphanEgressForwarders does not call reapOrphanEgressChains"];
}

function importSpecifiers(file: string, text: string): string[] {
  const sf = parse(file, text);
  const out: string[] = [];
  walk(sf, (n) => {
    if ((ts.isImportDeclaration(n) || ts.isExportDeclaration(n)) && n.moduleSpecifier && ts.isStringLiteral(n.moduleSpecifier)) out.push(n.moduleSpecifier.text);
    if (ts.isCallExpression(n) && n.expression.kind === ts.SyntaxKind.ImportKeyword && n.arguments[0] && ts.isStringLiteral(n.arguments[0])) out.push(n.arguments[0].text);
  });
  return out;
}

const naming = (spec: string, base: string) => new RegExp(`(^|/)${base}(\\.ts)?$`).test(spec);

/** The chain side never names the forwarder module; the forwarder imports the chain. */
function importDirectionViolations(sources: ReadonlyArray<{ file: string; text: string }>): string[] {
  const out: string[] = [];
  for (const { file, text } of sources) {
    const specs = importSpecifiers(file, text);
    if ((file === CHAIN || file.startsWith("server/egress-chain/")) && specs.some((s) => naming(s, "egress-forwarder"))) out.push(`${file} imports the forwarder`);
    if (file === FORWARDER && !specs.some((s) => naming(s, "egress-chain"))) out.push("the forwarder does not import egress-chain");
  }
  return out;
}

const chainSources = () =>
  [CHAIN, ...readdirSync(join(APP, "server/egress-chain")).filter((f) => f.endsWith(".ts")).map((f) => `server/egress-chain/${f}`), FORWARDER].map((file) => ({ file, text: read(file) }));

/**
 * F5 (CTO Phase 6 fork 6): the warm re-resolve's broker-flag branch disposes the chain alone, keyed to the generation it read:
 * exactly one `disposeEgressChain(conversationId, "flag-off", <generation>)` and no forwarder teardown with `flag-off`.
 */
function warmFlagOffViolations(dispatcherText: string): string[] {
  const fn = findFunction(parse(DISPATCHER, dispatcherText), "reResolveWarmWebEgress");
  if (!fn) return ["reResolveWarmWebEgress not found"];
  const out: string[] = [];
  const disposes: ts.CallExpression[] = [];
  walk(fn, (n) => {
    if (isCallTo(n, "disposeEgressChain")) disposes.push(n);
    if (isCallTo(n, "teardownEgressForwarder") && n.arguments[1]?.getText() === '"flag-off"') out.push("the forwarder is torn down with flag-off");
  });
  const flagOff = disposes.filter((c) => c.arguments[1]?.getText() === '"flag-off"');
  if (flagOff.length !== 1) out.push(`${flagOff.length} flag-off disposals`);
  for (const c of flagOff) {
    if (c.arguments.length !== 3 || !ts.isIdentifier(c.arguments[2])) out.push("the flag-off disposal is not keyed to a generation");
  }
  return out;
}

/** Replace exactly one occurrence (a mutation that matches nothing would be a vacuous row). */
function mutate(text: string, from: string | RegExp, to: string): string {
  const count = typeof from === "string" ? text.split(from).length - 1 : (text.match(new RegExp(from.source, `${from.flags.replace("g", "")}g`)) ?? []).length;
  if (count !== 1) throw new Error(`mutation anchor matched ${count} times: ${String(from)}`);
  return text.replace(from, to);
}

// ---------------------------------------------------------------------------------------------------------------------------

describe("Guard 11 on the real sources", () => {
  const sources = productionFiles().map((file) => ({ file, text: read(file) }));

  it("enumerates the call sites across the app by AST: the forwarder's and the dispatcher's", () => {
    const sites = teardownSites(sources);
    expect(new Set(sites.map((s) => s.file))).toEqual(new Set([FORWARDER, DISPATCHER]));
    expect(sites.length).toBeGreaterThanOrEqual(6);
    expect(siteViolations(sites)).toEqual([]);
  });

  it("the named sites pass their ruled causes (R22): pre-clean superseded (the only one), revoked-path defence web-off, workspace teardown web-off, warm re-resolve web-off, close session-end, factory catch factory-throw", () => {
    const sites = teardownSites(sources);
    const causesIn = (file: string) => sites.filter((s) => s.file === file).map((s) => s.cause).sort();
    expect(causesIn(FORWARDER)).toEqual(["superseded", "web-off", "web-off"]);
    expect(causesIn(DISPATCHER)).toEqual(["factory-throw", "session-end", "web-off"]);
    expect(sites.filter((s) => s.cause === "superseded").map((s) => s.file)).toEqual([FORWARDER]);
    // The warm re-resolve's web-access-off branch. Its broker-flag branch disposes the chain alone (F5, row below).
    const fn = findFunction(parse(DISPATCHER, read(DISPATCHER)), "reResolveWarmWebEgress");
    const inWarm: string[] = [];
    if (fn) walk(fn, (n) => void (isCallTo(n, "teardownEgressForwarder") && inWarm.push(n.arguments[1]?.getText() ?? "")));
    expect(inWarm).toEqual(['"web-off"']);
    // The revoked-path defence in the spawn: web-off, under the identity guard.
    const fwd = read(FORWARDER);
    expect(fwd).toMatch(/if \(egressForwarders\.get\(conversationId\)\?\.proc === proc\) teardownEgressForwarder\(conversationId, "web-off"\);/);
  });

  it("disposeEgressChain is the chokepoint's first statement; deletes are identity-guarded; the exit handler marks forwarder-exit behind the bind; the reaper reaches the chain reaper", () => {
    const fwd = read(FORWARDER);
    expect(chokepointViolations(fwd)).toEqual([]);
    expect(deleteViolations(fwd)).toEqual([]);
    expect(exitHandlerViolations(fwd)).toEqual([]);
    expect(reaperViolations(fwd)).toEqual([]);
  });

  it("F5: the warm re-resolve disposes the chain alone on flag-off, keyed to the generation it read (CTO Phase 6 fork 6)", () => {
    expect(warmFlagOffViolations(read(DISPATCHER))).toEqual([]);
  });

  it("the import runs one way: forwarder -> chain", () => {
    expect(importDirectionViolations(chainSources())).toEqual([]);
  });
});

describe("Guard 11 mutation matrix (each RED)", () => {
  const fwd = read(FORWARDER);

  it("F5: the flag-off disposal swapped for a forwarder teardown", () => {
    const m = mutate(read(DISPATCHER), 'disposeEgressChain(conversationId, "flag-off", generation)', 'teardownEgressForwarder(conversationId, "flag-off")');
    expect(warmFlagOffViolations(m)).not.toEqual([]);
  });

  it("F5: the flag-off disposal without its generation", () => {
    const m = mutate(read(DISPATCHER), 'disposeEgressChain(conversationId, "flag-off", generation)', 'disposeEgressChain(conversationId, "flag-off")');
    expect(warmFlagOffViolations(m)).not.toEqual([]);
  });
  const all = productionFiles().map((file) => ({ file, text: read(file) }));

  it("1: an egressForwarders.delete outside the chokepoint without the identity guard", () => {
    const m = mutate(
      fwd,
      "    if (egressForwarders.get(conversationId)?.proc === proc) {\n      egressForwarders.delete(conversationId);\n      logRouteEventsSuppressed(conversationId, entry);\n    }\n    proc.kill();",
      "    egressForwarders.delete(conversationId);\n    logRouteEventsSuppressed(conversationId, entry);\n    proc.kill();",
    );
    expect(deleteViolations(m)).not.toEqual([]);
  });

  it("2: teardownEgressForwarder calls disposeEgressChain after its own kill", () => {
    const m = mutate(fwd, "  disposeEgressChain(conversationId, cause);\n  const entry = egressForwarders.get(conversationId);", "  const entry = egressForwarders.get(conversationId);");
    const m2 = mutate(m, '    entry.proc.kill("SIGTERM");', '    entry.proc.kill("SIGTERM");\n    disposeEgressChain(conversationId, cause);');
    expect(chokepointViolations(m2)).not.toEqual([]);
  });

  it("3: the reaper skips the chain reaper", () => {
    expect(reaperViolations(mutate(fwd, "  reapOrphanEgressChains();\n", ""))).not.toEqual([]);
  });

  it("4: the site enumeration finds zero sites", () => {
    expect(siteViolations(teardownSites([]))).not.toEqual([]);
    expect(siteViolations(teardownSites(all.filter((s) => s.file.startsWith("components/"))))).not.toEqual([]);
  });

  it("5: a call site passes a variable instead of a literal cause, after compliant sites", () => {
    const disp = read(DISPATCHER);
    const m = mutate(disp, 'teardownEgressForwarder(args.conversationId, "factory-throw");', "teardownEgressForwarder(args.conversationId, cause);");
    const sites = teardownSites(all.map((s) => (s.file === DISPATCHER ? { file: s.file, text: m } : s)));
    expect(siteViolations(sites)).toEqual([expect.stringMatching(/^server\/cc-dispatcher\.ts:\d+ cause <not a literal>$/)]);
    // A literal outside the closed set is refused too (chain-dead is not a teardown cause).
    const m2 = mutate(disp, 'teardownEgressForwarder(conversationId, "session-end");', 'teardownEgressForwarder(conversationId, "chain-dead");');
    expect(siteViolations(teardownSites([{ file: DISPATCHER, text: m2 }]))).not.toEqual([]);
  });

  it("6: the forwarder's exit handler drops the markChainDead(forwarder-exit) call", () => {
    const m = mutate(fwd, '      if (entry.port !== 0) markChainDead(conversationId, "forwarder-exit", { exit_code: code, signal });\n', "");
    expect(exitHandlerViolations(m)).not.toEqual([]);
  });

  it("7: disposeEgressChain moves after the early return", () => {
    const m = mutate(
      fwd,
      "  disposeEgressChain(conversationId, cause);\n  const entry = egressForwarders.get(conversationId);\n  if (!entry) return;",
      "  const entry = egressForwarders.get(conversationId);\n  if (!entry) return;\n  disposeEgressChain(conversationId, cause);",
    );
    expect(chokepointViolations(m)).not.toEqual([]);
  });

  it("8: a forwarder exit before its bind calls markChainDead (it is spawn-failed, R22)", () => {
    // The bind check dropped: every exit, also one before the bind, marks the chain dead.
    const m = mutate(fwd, '      if (entry.port !== 0) markChainDead(conversationId, "forwarder-exit"', '      markChainDead(conversationId, "forwarder-exit"');
    expect(exitHandlerViolations(m)).not.toEqual([]);
    // A markChainDead added on the bind-failure path.
    const m2 = mutate(fwd, "    proc.kill();\n    rmSync(join(egressTokenDir(), token), { force: true });\n    // A toggle-off during the bind", '    markChainDead(conversationId, "forwarder-exit");\n    proc.kill();\n    rmSync(join(egressTokenDir(), token), { force: true });\n    // A toggle-off during the bind');
    expect(exitHandlerViolations(m2)).not.toEqual([]);
  });

  it("import direction: the chain importing the forwarder, or the forwarder dropping the chain import", () => {
    const chain = read(CHAIN);
    const m = mutate(chain, 'import { createChildLogger } from "./logger";', 'import { createChildLogger } from "./logger";\nimport { armEgressForwarder } from "./egress-forwarder";');
    expect(importDirectionViolations([{ file: CHAIN, text: m }])).not.toEqual([]);
    const m2 = mutate(fwd, /^import \{ disposeEgressChain[^\n]*\n/m, "");
    expect(importDirectionViolations([{ file: FORWARDER, text: m2 }])).not.toEqual([]);
  });
});

describe("Guard 11 harness rows", () => {
  it("RED: an AST walk limited to cc-dispatcher.ts misses the forwarder's sites", () => {
    const limited = teardownSites([{ file: DISPATCHER, text: read(DISPATCHER) }]);
    const full = teardownSites(productionFiles().map((file) => ({ file, text: read(file) })));
    expect(new Set(limited.map((s) => s.file))).not.toEqual(new Set(full.map((s) => s.file)));
  });

  it("must-PASS: a teardown call inside a finally block is enumerated and compliant", () => {
    const text = `export function close(id: string): void {\n  try {\n    work(id);\n  } finally {\n    teardownEgressForwarder(id, "session-end");\n  }\n}\n`;
    const sites = teardownSites([{ file: "server/synth-close.ts", text }]);
    expect(sites).toEqual([{ file: "server/synth-close.ts", line: 5, cause: "session-end" }]);
    expect(siteViolations(sites)).toEqual([]);
  });
});
