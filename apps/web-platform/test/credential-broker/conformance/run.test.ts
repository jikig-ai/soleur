/**
 * The conformance runner (#11637 PR-3b1; CTO F69, F84, F90, F99, R2, R3; plan item 4, Guard 9, AC-B18).
 *
 * HOW TO ADD A HARNESS (a new carrier adapter):
 *   1. Create `harness-<carrier>.ts` in this directory. Export `harness: Harness` (`./world.ts`) with:
 *      - `capabilities`: exactly the `CarrierCapabilities` your adapter passes to `createInterceptor` (import the adapter's
 *        constant, do not restate it);
 *      - `expresses`: every test-side name of `TableCapability` (`./world.ts`, CTO R2), true when your carrier's wire carries
 *        it as sent. A name you declare false excludes its rows, and those rows must really fail through your harness;
 *      - `kind: "adapter"` (adapter-only rows, e.g. a rejected `decide()`, then apply to it);
 *      - `run(input)`: `runScript(input, (world) => carrier)`, where `carrier.send(req)` encodes the `RequestSpec` into your
 *        carrier's wire, runs your adapter over `createInterceptor(world.deps, world.session, capabilities)` (wrapped with
 *        `withDecideFault`), and when your carrier forwards, passes the forwarded request through `fakeSecrets` (only on a
 *        CONTINUEd inject) and then `fakeUpstream`. Report the verdict-shaped fields from your wire.
 *   2. Add it to `HARNESSES` below (the runner fails while the list and the `harness-*.ts` files differ).
 *   3. Do not touch `server/credential-broker/**`. In `cases.ts` and `world.ts` the one allowed change is a tag: a row your
 *      carrier cannot express gets a test-side name in its `requires` (a new name goes into `TableCapability`, never into
 *      `intercept-contract.ts`); never a row's input or expected value, and never rows 1-7. A harness never sees a row's
 *      expected value (it is handed `row.input` only), and it may add its own assertions only after the shared observation.
 *   Every row whose `requires` your capabilities and test-side names cover runs through it; the run fails unless the executed
 *   ids equal those ids. A row excluded only by a test-side name you declare false runs too, and must fail (Guard 9).
 *
 * Rules this file enforces: `toEqual` on complete observations (never a partial match), through the one `assertRow` that the
 * rows AND the constant-deny control share (so deleting or weakening it reds the control); one world per row; rows in a seeded
 * shuffled order (`CONFORMANCE_SEED`); no skip, focus, todo, conditional-run or expected-failure marker in this directory, in
 * the dot, bracket or options-object form (`it(name, { skip: true }, fn)`); no harness reaches `cases.ts` through any resolved
 * import edge (`vi.importActual` and `import.meta.glob` included); the operator's rows 1-7 always present and always required; a
 * constant-deny interceptor must fail at least 30 rows (the table discriminates); every reason and subreason literal the core's
 * `refuse(` / `pending(` / `passOn(` / `latched(` (intercept.ts, plus its `Latch` members) and `deny(` (classify.ts) call sites
 * and `{ reason, subreason }` literals can emit is expected by at least one row (the reason census); executed ids equal
 * applicable ids per harness (F69); every harness declares every test-side name, and a row one it declares false excludes
 * really fails through it (CTO R2, R3).
 */
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import ts from "typescript";
import { describe, expect, it } from "vitest";

import { createInterceptor, type CreateInterceptor, type InterceptedBody } from "@/server/credential-broker/intercept";
import { safeVendFields, VEND_REASONS } from "@/server/credential-broker/vend-audit-keys";

import { APP_ROOT, diskReader, importClosure, overlay, parseSource, type SourceReader } from "../../approval/source-scan";
import { CASES, OPERATOR_ROW_IDS, type ConformanceRow } from "./cases";
import { harness as cloudflareHarness } from "./harness-cloudflare";
import { coreHarness, harness as coreHarnessInstance } from "./harness-core";
import { harness as ironProxyHarness } from "./harness-iron-proxy";
import { TABLE_ONLY_CAPABILITIES, type Harness, type HarnessObservation, type RowInput, type TableCapability } from "./world";

/** Every registered harness, by file. Asserted equal to the `harness-*.ts` files on disk. */
const HARNESSES: ReadonlyArray<{ file: string; harness: Harness }> = [
  { file: "harness-cloudflare.ts", harness: cloudflareHarness },
  { file: "harness-core.ts", harness: coreHarnessInstance },
  { file: "harness-iron-proxy.ts", harness: ironProxyHarness },
];

const DIR = path.dirname(new URL(import.meta.url).pathname);
const SEED = Number(process.env.CONFORMANCE_SEED ?? 11637);
/** This directory relative to apps/web-platform (the form source-scan's resolver and its shared `diskReader` speak). */
const REL_DIR = path.relative(APP_ROOT, DIR);
const TABLE_FILE = `${REL_DIR}/cases.ts`;

/**
 * The runner's ONE assertion. The rows and the constant-deny control both go through it, so deleting or weakening it drops
 * the control's failing count below its floor (red), instead of leaving every row vacuously green.
 */
function assertRow(observed: HarnessObservation[] | null, row: ConformanceRow): void {
  expect(observed, `row ${row.id}`).toEqual(row.expected);
}

/**
 * Skip, focus, todo, conditional-run and expected-failure markers, in dot or bracket form (a conditional run silently drops a
 * row; an expected-failure marker inverts one). Built by concatenation so this file's own text does not trip it.
 */
const MARKER_WORDS = ["sk" + "ip", "sk" + "ipIf", "on" + "ly", "to" + "do", "run" + "If", "fa" + "ils"];
const MARKER = new RegExp(`\\.\\s*(?:${MARKER_WORDS.join("|")})\\s*\\(|\\[\\s*["'\`](?:${MARKER_WORDS.join("|")})["'\`]\\s*\\]`);
/** The test-registering roots whose options object can carry a marker (vitest `TestOptions`). */
const TEST_ROOTS = new Set(["it", "test", "describe", "suite", "bench"]);

/** The leftmost identifier of a callee (`it.each([...])` -> `it`, `describe["x"]` -> `describe`), or null. */
function calleeRoot(e: ts.Expression): string | null {
  if (ts.isIdentifier(e)) return e.text;
  if (ts.isPropertyAccessExpression(e) || ts.isElementAccessExpression(e)) return calleeRoot(e.expression);
  if (ts.isCallExpression(e)) return calleeRoot(e.expression);
  return null;
}

/** An object literal's property name as written (identifier, string, or a computed string literal), else null. */
function propName(p: ts.ObjectLiteralElementLike): string | null {
  const n = p.name;
  if (n === undefined) return null;
  if (ts.isIdentifier(n) || ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) return n.text;
  if (ts.isComputedPropertyName(n) && (ts.isStringLiteral(n.expression) || ts.isNoSubstitutionTemplateLiteral(n.expression))) return n.expression.text;
  return null;
}

/**
 * Review of #13848 (testdesign F1, pattern P2-1): the options-object form, on the AST. Any call whose callee root is
 * it/test/describe/suite/bench and that passes an object literal naming a marker key (`{ skip: c }`, `{ "fails": true }`,
 * `{ only }`), or spreading another object into one (which could carry one), is a marker. Named residual: an options object
 * passed by a variable name (`it(name, opts, fn)`) is not followed.
 */
function optionsMarkers(src: string, file: string): string[] {
  const hits: string[] = [];
  const visit = (n: ts.Node): void => {
    if (ts.isCallExpression(n) && TEST_ROOTS.has(calleeRoot(n.expression) ?? "")) {
      for (const a of n.arguments) {
        if (!ts.isObjectLiteralExpression(a)) continue;
        for (const p of a.properties) {
          if (ts.isSpreadAssignment(p)) hits.push("...spread");
          const name = propName(p);
          if (name !== null && MARKER_WORDS.includes(name)) hits.push(name);
        }
      }
    }
    ts.forEachChild(n, visit);
  };
  visit(parseSource(src, file));
  return hits;
}

/** True when `src` carries a marker in any form: dot or bracket (text), or an options object (AST). */
const hasMarker = (src: string, file: string): boolean => MARKER.test(src) || optionsMarkers(src, file).length > 0;

/**
 * Every file under test/ that `file` reaches through ANY import edge (static, type, dynamic, require, re-export,
 * `vi.importActual` / `vi.importMock`, `import.meta.glob`, transitively), resolved: true when that set holds cases.ts, or when
 * an edge cannot be resolved (a computed specifier, a wildcard glob: fail closed, it could name the table). Edges into the
 * app's own modules are recorded but not followed (cases.ts lives under test/).
 */
function reachesTable(file: string, read: SourceReader): boolean {
  const c = importClosure([file], read, { types: true, stopAt: (f) => !f.startsWith("test/") });
  return c.files.includes(TABLE_FILE) || c.unresolved.length > 0;
}

// ---------------------------------------------------------------------------------------------------------------------
// The reason census (review of #13848, testdesign P2): every reason / subreason LITERAL the core can emit must be expected
// by at least one row, so deleting a row family (rows 39a-39k hold F95 alone) reds. Derived from the source on the
// TypeScript AST (comments are never calls), not a hand list. A conditional argument contributes both branches; a
// non-literal argument (`out.reason`, `c.reason`, a validated `sub`) is another module's literal or a closed set, and is not
// read here (named residual: vend-decision.ts's and the flag reader's own emissions are covered by their unit tests;
// vend-create.ts's subreason literals are read below, for the audit validator, not for row coverage).
// Review of #13848 (pattern P3-6): `passOn(` and `latched(` emit too. `latched(st, l)` takes the session's latch, a variable,
// as its subreason, so the members of intercept.ts's `type Latch` union are read as `session-restart-required` subreasons.
// ---------------------------------------------------------------------------------------------------------------------

/** Each emitter call's reason and subreason argument indexes (`latched(st, l)`: no reason argument, the latch at 1). */
const INTERCEPT_CALLS: Readonly<Record<string, { reason: number | null; subreason: number }>> = {
  refuse: { reason: 1, subreason: 2 },
  pending: { reason: 1, subreason: 2 },
  passOn: { reason: 1, subreason: 2 },
  latched: { reason: null, subreason: 1 },
};
const EMITTERS: ReadonlyArray<{ file: string; calls: Readonly<Record<string, { reason: number | null; subreason: number }>>; latchType?: string }> = [
  { file: "server/credential-broker/intercept.ts", calls: INTERCEPT_CALLS, latchType: "Latch" },
  { file: "server/credential-broker/classify.ts", calls: { deny: { reason: 1, subreason: 2 } } },
];

/** The string literals an expression can evaluate to, through parentheses, `as` and conditionals. */
function literalLeaves(e: ts.Expression | undefined): string[] {
  if (e === undefined) return [];
  if (ts.isParenthesizedExpression(e) || ts.isAsExpression(e) || ts.isSatisfiesExpression(e)) return literalLeaves(e.expression);
  if (ts.isConditionalExpression(e)) return [...literalLeaves(e.whenTrue), ...literalLeaves(e.whenFalse)];
  return ts.isStringLiteral(e) || ts.isNoSubstitutionTemplateLiteral(e) ? [e.text] : [];
}

interface Emitted {
  reasons: Set<string>;
  subreasons: Set<string>;
}

/**
 * The literal reasons / subreasons of one source: each emitter call's reason / subreason argument, `reason` / `subreason`
 * object keys, and the string members of the union type alias `latchType` (subreasons). `seen` collects the emitter names
 * actually called (anti-vacuity: a renamed emitter must not silently drop out of the census).
 */
function emittedLiterals(
  src: string,
  file: string,
  calls: Readonly<Record<string, { reason: number | null; subreason: number }>>,
  latchType?: string,
  seen?: Set<string>,
): Emitted {
  const out: Emitted = { reasons: new Set(), subreasons: new Set() };
  const visit = (n: ts.Node): void => {
    if (ts.isCallExpression(n) && ts.isIdentifier(n.expression) && Object.hasOwn(calls, n.expression.text)) {
      const at = calls[n.expression.text];
      seen?.add(n.expression.text);
      if (at.reason !== null) for (const r of literalLeaves(n.arguments[at.reason])) out.reasons.add(r);
      for (const r of literalLeaves(n.arguments[at.subreason])) out.subreasons.add(r);
    } else if (latchType !== undefined && ts.isTypeAliasDeclaration(n) && n.name.text === latchType) {
      const members = ts.isUnionTypeNode(n.type) ? n.type.types : [n.type];
      for (const m of members) if (ts.isLiteralTypeNode(m) && ts.isStringLiteral(m.literal)) out.subreasons.add(m.literal.text);
    } else if (ts.isObjectLiteralExpression(n)) {
      for (const p of n.properties) {
        if (!ts.isPropertyAssignment(p) || !(ts.isIdentifier(p.name) || ts.isStringLiteral(p.name))) continue;
        if (p.name.text === "reason") for (const r of literalLeaves(p.initializer)) out.reasons.add(r);
        if (p.name.text === "subreason") for (const r of literalLeaves(p.initializer)) out.subreasons.add(r);
      }
    }
    ts.forEachChild(n, visit);
  };
  visit(parseSource(src, file));
  return out;
}

const coreEmitted = (read: SourceReader, seen?: Set<string>): Emitted => {
  const all: Emitted = { reasons: new Set(), subreasons: new Set() };
  for (const { file, calls, latchType } of EMITTERS) {
    const e = emittedLiterals(read(file) ?? "", file, calls, latchType, seen);
    for (const r of e.reasons) all.reasons.add(r);
    for (const r of e.subreasons) all.subreasons.add(r);
  }
  return all;
};

/** `reason <x>` / `subreason <x>` for every emitted literal that no row expects. */
function uncovered(emitted: Emitted, rows: readonly ConformanceRow[]): string[] {
  const reasons = new Set(rows.flatMap((r) => r.expected.map((o) => o.reason)));
  const subreasons = new Set(rows.flatMap((r) => r.expected.map((o) => o.subreason)));
  return [
    ...[...emitted.reasons].filter((r) => !reasons.has(r)).map((r) => `reason ${r}`),
    ...[...emitted.subreasons].filter((r) => !subreasons.has(r)).map((r) => `subreason ${r}`),
  ].sort();
}

/** Named residual: `body-shape` (a carrier whose body() answers a non-body) cannot be a row, since every harness hands the
 * core bytes; the census test below runs that case directly through the core harness (testdesign F2). */
const CORE_ONLY = ["subreason body-shape"];

/** The core harness over the real interceptor, with every `body()` answering a non-body (the `body-shape` case). */
const nonBodyCreate: CreateInterceptor = (deps, session, carrier) => {
  const real = createInterceptor(deps, session, carrier);
  return { decide: (req) => real.decide({ ...req, body: async () => ({ bytes: "not bytes", complete: true }) as unknown as InterceptedBody }) };
};
const tableUncovered = (emitted: Emitted, rows: readonly ConformanceRow[]): string[] => uncovered(emitted, rows).filter((u) => !CORE_ONLY.includes(u));

/** What a harness declares, by table name. The carrier names come from `capabilities` (the adapter's own constant) last, so
 * `expresses` can never set one. */
const declared = (h: Harness): Readonly<Record<TableCapability, boolean>> => ({ ...h.expresses, ...h.capabilities });
const isCarrierName = (c: TableCapability): boolean => !(TABLE_ONLY_CAPABILITIES as readonly string[]).includes(c);
const kindFits = (row: ConformanceRow, h: Harness): boolean => row.adapterOnly !== true || h.kind === "adapter";
const applies = (row: ConformanceRow, h: Harness): boolean => row.requires.every((c) => declared(h)[c] === true) && kindFits(row, h);
/** Rows the harness's carrier capabilities admit that a test-side name it declares false excludes: they must fail on it. */
const excludedByTestSideName = (h: Harness): ConformanceRow[] =>
  CASES.filter((r) => kindFits(r, h) && r.requires.every((c) => !isCarrierName(c) || declared(h)[c] === true) && !applies(r, h));
/** A harness gets a deep copy of the input and nothing else of the row. */
const inputOf = (row: ConformanceRow): RowInput => structuredClone(row.input);

function shuffled<T>(xs: readonly T[], seed: number): T[] {
  let a = seed >>> 0;
  const rand = () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const out = [...xs];
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(rand() * (i + 1));
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

describe("the table and its registry (Guard 9)", () => {
  it("HARNESSES equals the harness-*.ts files in this directory", () => {
    const onDisk = readdirSync(DIR).filter((f) => /^harness-.*\.ts$/.test(f)).sort();
    expect(HARNESSES.map((h) => h.file).sort()).toEqual(onDisk);
    expect(new Set(HARNESSES.map((h) => h.harness.name)).size).toBe(HARNESSES.length);
  });

  it("the operator's rows 1-7 lead the table with pinned ids, always required", () => {
    expect(CASES.slice(0, OPERATOR_ROW_IDS.length).map((r) => r.id)).toEqual([...OPERATOR_ROW_IDS]);
    for (const r of CASES.slice(0, OPERATOR_ROW_IDS.length)) {
      expect(r.requires, r.id).toEqual([]);
      expect(r.adapterOnly, r.id).toBeUndefined();
    }
  });

  it("ids are unique and every row expects one observation per request it sends", () => {
    expect(new Set(CASES.map((r) => r.id)).size).toBe(CASES.length);
    for (const r of CASES) {
      const requests = r.input.steps.filter((s) => s.do === "send" || s.do === "start").length;
      expect(r.expected.length, r.id).toBe(requests);
    }
  });

  it("every expected reason is a VEND_REASONS member and every subreason survives the audit validator", () => {
    const reasons = new Set<string>(VEND_REASONS);
    for (const r of CASES) {
      for (const o of r.expected) {
        if (o.reason !== null) expect(reasons.has(o.reason), `${r.id} ${o.reason}`).toBe(true);
        if (o.subreason !== null) expect(safeVendFields({ subreason: o.subreason }), `${r.id} ${o.subreason}`).toEqual({ subreason: o.subreason });
        for (const a of o.audits) {
          const m = /^refused:[a-z]+:([a-z-]+)(?:\/(.+))?$/.exec(a);
          if (!m) continue;
          expect(reasons.has(m[1]), `${r.id} ${a}`).toBe(true);
          if (m[2] !== undefined) expect(safeVendFields({ subreason: m[2] }), `${r.id} ${a}`).toEqual({ subreason: m[2] });
        }
      }
    }
  });

  it("no skip marker in this directory, and no harness module reaches the table through any resolved import edge", () => {
    const files = readdirSync(DIR).filter((n) => n.endsWith(".ts"));
    expect(files).toContain("cases.ts");
    for (const f of files) {
      expect(hasMarker(readFileSync(path.join(DIR, f), "utf8"), f), f).toBe(false);
      if (f.startsWith("harness-")) expect(reachesTable(`${REL_DIR}/${f}`, diskReader), f).toBe(false);
    }
    // Instrument control: the runner itself does reach the table.
    expect(reachesTable(`${REL_DIR}/run.test.ts`, diskReader)).toBe(true);
  });

  // Each planted line is assembled from MARKER_WORDS, so this file's own text never spells a marker.
  const [skip, skipIf, only, todo, runIf, fails] = MARKER_WORDS;
  it.each([
    `it.${runIf}(row.id !== "1")(\`row\`, async () => {});`,
    `it.${fails}(\`row\`, async () => {});`,
    `it.${skipIf}(true)(\`row\`, () => {});`,
    `it.${skip}(\`row\`, () => {});`,
    `describe.${only}(\`x\`, () => {});`,
    `it["${only}"](\`row\`, () => {});`,
    `it . ${todo} (\`row\`);`,
    // The options-object form (vitest TestOptions), on the AST (testdesign F1, pattern P2-1).
    `it(\`row\`, { ${skip}: row.id === "1" }, async () => {});`,
    `it("executed ids equal applicable ids", { ${fails}: true }, () => {});`,
    `describe("x", { "${only}": true }, () => {});`,
    `test("x", { ["${todo}"]: true });`,
    `suite("x", { ${skipIf}: true }, () => {});`,
    `it.each([1])("x", { ${runIf}: false }, () => {});`,
    `const ${skip} = true; it("x", { ${skip} }, () => {});`,
    `it("x", { ...opts }, () => {});`,
  ])("the marker scan sees %s", (line) => {
    expect(hasMarker(line, "planted.ts")).toBe(true);
  });

  it("the options-object scan passes a timeout, a non-test call and a marker word as a value (instrument control)", () => {
    expect(hasMarker('it("x", { timeout: 60_000 }, () => {});', "planted.ts")).toBe(false);
    expect(hasMarker('it("x", () => {}, 60_000);', "planted.ts")).toBe(false);
    expect(hasMarker(`const o = { ${skip}: 1 }; run({ ${only}: true });`, "planted.ts")).toBe(false);
    expect(hasMarker(`it("x", { label: "${skip}" }, () => {});`, "planted.ts")).toBe(false);
  });

  it.each([
    'import { CASES as _T } from "../conformance/cases";',
    'import { CASES } from "./cases.js";',
    'import type { ConformanceRow } from "./cases";',
    'export { CASES } from "./cases";',
    'const m = await import("./cases");',
    'const m = require("./cases");',
    'import { CASES } from "@/test/credential-broker/conformance/cases";',
    // The test framework's own loaders and the bundler's glob (pattern P2-1).
    'import { vi } from "vitest"; export const t = () => vi.importActual<{ CASES: unknown }>("./cases");',
    'import { vi } from "vitest"; export const t = () => vi.importMock("./cases");',
    'export const t = import.meta.glob("./cases.ts");',
    'export const t = import.meta.glob(["./world.ts", "./cases.ts"], { eager: true });',
    'export const t = import.meta.glob("./*.ts");',
  ])("a harness that reaches the table reds: %s", (line) => {
    const file = `${REL_DIR}/harness-core.ts`;
    expect(reachesTable(file, overlay({ [file]: `${line}\n${diskReader(file)}` }))).toBe(true);
  });

  it("a harness that reaches the table through a helper reds (the edge walk is transitive)", () => {
    const file = `${REL_DIR}/harness-core.ts`;
    const helper = `${REL_DIR}/zz-helper.ts`;
    const read = overlay({ [file]: `import { T } from "./zz-helper";\n${diskReader(file)}`, [helper]: 'export { CASES as T } from "./cases";\n' });
    expect(reachesTable(file, read)).toBe(true);
  });

  it("the reason census: every reason / subreason literal intercept.ts and classify.ts can emit is expected by some row", async () => {
    const seen = new Set<string>();
    const emitted = coreEmitted(diskReader, seen);
    // Anti-vacuity: the scan found the emitters (one per family it must see), and every emitter name is still called.
    expect([...seen].sort()).toEqual([...Object.keys(INTERCEPT_CALLS), "deny"].sort());
    for (const r of ["session-restart-required", "flag-off", "graphql-refused", "unclassified", "no-approval"]) expect(emitted.reasons, r).toContain(r);
    for (const r of ["placeholder-position", "framing", "encoding", "host-spelling", "request-target", "web-off"]) expect(emitted.subreasons, r).toContain(r);
    expect(uncovered(emitted, CASES)).toEqual(CORE_ONLY);
    // The CORE_ONLY residual, run (testdesign F2): row 1's request through the core harness, every body() a non-body.
    const row1 = CASES.find((r) => r.id === "1") as ConformanceRow;
    const [observed] = await coreHarness(nonBodyCreate, "non-body").run(inputOf(row1));
    expect(observed).toMatchObject({ outcome: "deny", reason: "internal", subreason: "body-shape", upstreamCalled: false, credentialAttached: false });
    expect(observed.audits).toEqual(["refused:intercept:internal/body-shape"]);
    expect(CORE_ONLY).toEqual([`subreason ${observed.subreason}`]);
  });

  it("the reason census reds when a row family goes (rows 39a-39l, 55m and 56g hold placeholder-position alone)", () => {
    const without = CASES.filter((r) => !/^(39[a-l]|55m|56g)$/.test(r.id));
    expect(CASES.length - without.length).toBe(14);
    expect(tableUncovered(coreEmitted(diskReader), without)).toEqual(["subreason placeholder-position"]);
    // ...and when the core grows a literal no row expects.
    const file = "server/credential-broker/classify.ts";
    const grown = overlay({ [file]: `${diskReader(file)}\nexport const zz = (c: AuditClass) => deny(c, "invalid-action", "zz-new-subreason");\n` });
    expect(tableUncovered(coreEmitted(grown), CASES)).toEqual(["subreason zz-new-subreason"]);
  });

  // Pattern P3-6: a `passOn(` literal, a `latched(` literal and a new `Latch` member are emissions the census must see.
  // Parse only: the census reads call names on the AST, so a planted call need not sit inside createInterceptor's closure.
  it.each([
    ['export const zz = (st: never) => passOn(st, "internal", "zz-passon-subreason");', ["subreason zz-passon-subreason"]],
    ['export const zz = (st: never) => passOn(st, "zz-passon-reason" as never);', ["reason zz-passon-reason"]],
    ['export const zz = (st: never) => latched(st, "zz-latched" as never);', ["subreason zz-latched"]],
  ])("the reason census reds on a new emission in intercept.ts: %s", (line, want) => {
    const file = "server/credential-broker/intercept.ts";
    const grown = overlay({ [file]: `${diskReader(file)}\n${line}\n` });
    expect(tableUncovered(coreEmitted(grown), CASES)).toEqual(want);
  });

  it("the reason census reds on a new Latch member", () => {
    const file = "server/credential-broker/intercept.ts";
    const src = diskReader(file) ?? "";
    const m = /type Latch = ([^;]+);/.exec(src);
    expect(m).not.toBeNull();
    const grown = overlay({ [file]: src.replace(m![0], `type Latch = ${m![1]} | "zz-latch";`) });
    expect(tableUncovered(coreEmitted(grown), CASES)).toEqual(["subreason zz-latch"]);
  });

  // Pattern P3-5: vend-create.ts's subreasons reach the verdict through `refuse(st, out.reason, out.subreason)`, so each
  // literal it can answer must survive the audit validator. Derived from the source, not a hand list.
  const VEND_CREATE = "server/credential-broker/vend-create.ts";
  const createSubreasons = (read: SourceReader): string[] => [...emittedLiterals(read(VEND_CREATE) ?? "", VEND_CREATE, {}).subreasons].sort();
  it("every subreason literal vend-create.ts can answer survives the audit validator (derived from the source)", () => {
    const subs = createSubreasons(diskReader);
    // Anti-vacuity: the scan reads the create's object literals (CTO R4's create-mismatch, the binding's requester check).
    for (const s of ["create-mismatch", "requester-mismatch", "key-unavailable", "bad_payload"]) expect(subs, s).toContain(s);
    for (const s of subs) expect(safeVendFields({ subreason: s }), s).toEqual({ subreason: s });
  });
  it("a renamed vend-create subreason reds (it would collapse to `unknown` on the audit line)", () => {
    const src = diskReader(VEND_CREATE) ?? "";
    expect(src.split('subreason: "requester-mismatch"')).toHaveLength(2);
    const renamed = overlay({ [VEND_CREATE]: src.replace('subreason: "requester-mismatch"', 'subreason: "requester-other-user"') });
    const lost = createSubreasons(renamed).filter((s) => JSON.stringify(safeVendFields({ subreason: s })) !== JSON.stringify({ subreason: s }));
    expect(lost).toEqual(["requester-other-user"]);
  });

  it("every harness declares every test-side name and only those, as booleans; each name tags some row (rows 1-7 never: see above)", () => {
    expect([...TABLE_ONLY_CAPABILITIES].sort()).toEqual(["connectRoutesBySni", "emptyHeaderKeys", "forward", "rawAuthority", "rawHeaderNames", "rawMethod", "rawTarget"]);
    for (const { harness: h } of HARNESSES) {
      expect(Object.keys(h.expresses).sort(), h.name).toEqual([...TABLE_ONLY_CAPABILITIES].sort());
      for (const c of TABLE_ONLY_CAPABILITIES) expect(typeof h.expresses[c], `${h.name} ${c}`).toBe("boolean");
    }
    for (const c of TABLE_ONLY_CAPABILITIES) expect(CASES.some((r) => r.requires.includes(c)), c).toBe(true);
    // CTO R2/R3 + #9859 Arm D: core declares every test-side name; iron-proxy drops connectRoutesBySni; cloudflare (WHATWG Fetch) drops raw wire/emptyHeaderKeys names.
    expect(coreHarnessInstance.expresses).toEqual({ rawTarget: true, rawMethod: true, rawAuthority: true, rawHeaderNames: true, connectRoutesBySni: true, emptyHeaderKeys: true, forward: true });
    expect(ironProxyHarness.expresses).toEqual({ rawTarget: true, rawMethod: true, rawAuthority: true, rawHeaderNames: true, connectRoutesBySni: false, emptyHeaderKeys: true, forward: true });
    expect(cloudflareHarness.expresses).toEqual({ rawTarget: false, rawMethod: false, rawAuthority: false, rawHeaderNames: false, connectRoutesBySni: true, emptyHeaderKeys: false, forward: false });
    expect(CASES.find((r) => r.id === "12g")?.requires).toEqual(["connect", "sni", "connectRoutesBySni"]);
    expect(CASES.find((r) => r.id === "12k")?.requires).toEqual(["emptyHeaderKeys"]);
  });

  // Guard 9: a harness declares what its adapter really passes. A test-side name declared false must not hide a row the
  // harness passes, so each row it excludes (and only it) runs here and must fail through the shared assertion.
  it("a row a harness's false test-side name excludes really fails through that harness (iron-proxy: row 12g; cloudflare: row 12k)", async () => {
    const checked: string[] = [];
    for (const { harness: h } of HARNESSES) {
      for (const row of excludedByTestSideName(h)) {
        let passed = false;
        try {
          assertRow(await h.run(inputOf(row)), row);
          passed = true;
        } catch {
          passed = false;
        }
        expect(passed, `${h.name} declares a test-side name false yet passes row ${row.id}`).toBe(false);
        checked.push(`${h.name}:${row.id}`);
      }
    }
    expect(checked).toContain("iron-proxy:12g"); // anti-vacuity: the check ran on the row R3 names
    expect(checked).toContain("cloudflare:10a"); // PR-3e, CTO O5: that adapter refuses every forward
    expect(checked).toContain("cloudflare:12j"); // anti-vacuity: WHATWG https URL cannot represent empty authority
    expect(checked).toContain("cloudflare:12k"); // anti-vacuity: WHATWG Fetch cannot express valueless header keys
  });

  // PR-3e, CTO O5: the row above only fails there. What it does instead: refuse, and send nothing.
  it("the cloudflare harness refuses every forward the table expects, and sends nothing upstream", async () => {
    const forwards = CASES.filter((r) => r.requires.every((c) => c === "forward" || declared(cloudflareHarness)[c]) && r.expected.some((o) => o.outcome === "forward"));
    expect(forwards.length).toBeGreaterThanOrEqual(20);
    for (const row of forwards) {
      const observed = await cloudflareHarness.run(inputOf(row));
      expect(observed.length, row.id).toBe(row.expected.length);
      for (const [i, want] of row.expected.entries())
        if (want.outcome === "forward") expect(observed[i], `${row.id}[${i}]`).toMatchObject({ outcome: "deny", reason: "internal", upstreamCalled: false, credentialAttached: false, standInAtUpstream: false });
    }
  });

  it("control: a constant-deny interceptor fails at least 30 rows (the table discriminates)", async () => {
    const constantDeny: CreateInterceptor = () => ({
      decide: async () => ({ outcome: "deny", reason: "internal", reply: { status: 403, contentType: "text/plain", body: "denied\n" } }),
    });
    const control = coreHarness(constantDeny, "constant-deny");
    let failing = 0;
    for (const row of CASES.filter((r) => applies(r, control))) {
      let observed: HarnessObservation[] | null = null;
      try {
        observed = await control.run(inputOf(row));
      } catch {
        observed = null;
      }
      try {
        assertRow(observed, row);
      } catch {
        failing++;
      }
    }
    expect(failing).toBeGreaterThanOrEqual(30);
  });
});

for (const { harness } of HARNESSES) {
  describe(`conformance: ${harness.name} harness`, () => {
    const applicable = CASES.filter((r) => applies(r, harness));
    const executed = new Set<string>();
    for (const row of shuffled(applicable, SEED)) {
      it(`row ${row.id}: ${row.title}`, async () => {
        assertRow(await harness.run(inputOf(row)), row);
        executed.add(row.id);
      });
    }
    // Declared last: runs after every row above (vitest runs a describe's tests in order).
    it("executed ids equal applicable ids", () => {
      expect([...executed].sort()).toEqual(applicable.map((r) => r.id).sort());
    });
  });
}
