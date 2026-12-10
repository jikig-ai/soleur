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
 * shuffled order (`CONFORMANCE_SEED`); no skip, focus, todo, conditional-run or expected-failure marker in this directory; no
 * harness reaches `cases.ts` through any resolved import edge; the operator's rows 1-7 always present and always required; a
 * constant-deny interceptor must fail at least 30 rows (the table discriminates); every reason and subreason literal the core's
 * `refuse(` / `pending(` (intercept.ts) and `deny(` (classify.ts) call sites and `{ reason, subreason }` literals can emit is
 * expected by at least one row (the reason census); executed ids equal applicable ids per harness (F69); every harness declares
 * every test-side name, and a row one it declares false excludes really fails through it (CTO R2, R3).
 */
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import ts from "typescript";
import { describe, expect, it } from "vitest";

import type { CreateInterceptor } from "@/server/credential-broker/intercept";
import { safeVendFields, VEND_REASONS } from "@/server/credential-broker/vend-audit-keys";

import { importClosure, parseSource, type SourceReader } from "../../approval/source-scan";
import { CASES, OPERATOR_ROW_IDS, type ConformanceRow } from "./cases";
import { coreHarness, harness as coreHarnessInstance } from "./harness-core";
import { harness as ironProxyHarness } from "./harness-iron-proxy";
import { TABLE_ONLY_CAPABILITIES, type Harness, type HarnessObservation, type RowInput, type TableCapability } from "./world";

/** Every registered harness, by file. Asserted equal to the `harness-*.ts` files on disk. */
const HARNESSES: ReadonlyArray<{ file: string; harness: Harness }> = [
  { file: "harness-core.ts", harness: coreHarnessInstance },
  { file: "harness-iron-proxy.ts", harness: ironProxyHarness },
];

const DIR = path.dirname(new URL(import.meta.url).pathname);
const SEED = Number(process.env.CONFORMANCE_SEED ?? 11637);
/** apps/web-platform, and this directory relative to it (the form source-scan's resolver speaks). */
const APP = path.resolve(DIR, "..", "..", "..");
const REL_DIR = path.relative(APP, DIR);
const TABLE_FILE = `${REL_DIR}/cases.ts`;

const diskReader: SourceReader = (file) => {
  const p = path.join(APP, file);
  return existsSync(p) && statSync(p).isFile() ? readFileSync(p, "utf8") : undefined;
};
const overlay = (planted: Record<string, string>): SourceReader => (file) => (Object.hasOwn(planted, file) ? planted[file] : diskReader(file));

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

/**
 * Every file under test/ that `file` reaches through ANY import edge (static, type, dynamic, require, re-export, transitively),
 * resolved: true when that set holds cases.ts. Edges into the app's own modules are recorded but not followed (cases.ts
 * lives under test/). Named residual: a computed specifier (`import(x)`) cannot be resolved.
 */
function reachesTable(file: string, read: SourceReader): boolean {
  return importClosure([file], read, { types: true, stopAt: (f) => !f.startsWith("test/") }).files.includes(TABLE_FILE);
}

// ---------------------------------------------------------------------------------------------------------------------
// The reason census (review of #13848, testdesign P2): every reason / subreason LITERAL the core can emit must be expected
// by at least one row, so deleting a row family (rows 39a-39k hold F95 alone) reds. Derived from the source on the
// TypeScript AST (comments are never calls), not a hand list. A conditional argument contributes both branches; a
// non-literal argument (`out.reason`, `c.reason`, a validated `sub`) is another module's literal or a closed set, and is not
// read here (named residual: vend-decision.ts's and the flag reader's own emissions are covered by their unit tests).
// ---------------------------------------------------------------------------------------------------------------------

const EMITTERS: ReadonlyArray<{ file: string; calls: readonly string[] }> = [
  { file: "server/credential-broker/intercept.ts", calls: ["refuse", "pending"] },
  { file: "server/credential-broker/classify.ts", calls: ["deny"] },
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

/** The literal reasons / subreasons of one source: argument 1 / 2 of each emitter call, and `reason` / `subreason` object keys. */
function emittedLiterals(src: string, file: string, calls: readonly string[]): Emitted {
  const out: Emitted = { reasons: new Set(), subreasons: new Set() };
  const visit = (n: ts.Node): void => {
    if (ts.isCallExpression(n) && ts.isIdentifier(n.expression) && calls.includes(n.expression.text)) {
      for (const r of literalLeaves(n.arguments[1])) out.reasons.add(r);
      for (const r of literalLeaves(n.arguments[2])) out.subreasons.add(r);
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

const coreEmitted = (read: SourceReader): Emitted => {
  const all: Emitted = { reasons: new Set(), subreasons: new Set() };
  for (const { file, calls } of EMITTERS) {
    const e = emittedLiterals(read(file) ?? "", file, calls);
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
 * core bytes; intercept.test.ts "body() answers a non-body" pins it. */
const CORE_ONLY = ["subreason body-shape"];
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
      expect(MARKER.test(readFileSync(path.join(DIR, f), "utf8")), f).toBe(false);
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
  ])("the marker scan sees %s", (line) => {
    expect(MARKER.test(line)).toBe(true);
  });

  it.each([
    'import { CASES as _T } from "../conformance/cases";',
    'import { CASES } from "./cases.js";',
    'import type { ConformanceRow } from "./cases";',
    'export { CASES } from "./cases";',
    'const m = await import("./cases");',
    'const m = require("./cases");',
    'import { CASES } from "@/test/credential-broker/conformance/cases";',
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

  it("the reason census: every reason / subreason literal intercept.ts and classify.ts can emit is expected by some row", () => {
    const emitted = coreEmitted(diskReader);
    // Anti-vacuity: the scan found the emitters (one per family it must see).
    for (const r of ["session-restart-required", "flag-off", "graphql-refused", "unclassified", "no-approval"]) expect(emitted.reasons, r).toContain(r);
    for (const r of ["placeholder-position", "framing", "encoding", "host-spelling", "request-target"]) expect(emitted.subreasons, r).toContain(r);
    expect(uncovered(emitted, CASES)).toEqual(CORE_ONLY);
    expect(diskReader("test/credential-broker/intercept.test.ts") ?? "").toMatch(/\[\s*"body\(\) answers a non-body",[^\n]*"body-shape"\s*\]/);
  });

  it("the reason census reds when a row family goes (rows 39a-39l hold placeholder-position alone)", () => {
    const without = CASES.filter((r) => !/^39[a-l]$/.test(r.id));
    expect(CASES.length - without.length).toBe(12);
    expect(tableUncovered(coreEmitted(diskReader), without)).toEqual(["subreason placeholder-position"]);
    // ...and when the core grows a literal no row expects.
    const file = "server/credential-broker/classify.ts";
    const grown = overlay({ [file]: `${diskReader(file)}\nexport const zz = (c: AuditClass) => deny(c, "invalid-action", "zz-new-subreason");\n` });
    expect(tableUncovered(coreEmitted(grown), CASES)).toEqual(["subreason zz-new-subreason"]);
  });

  it("every harness declares every test-side name and only those, as booleans; each name tags some row (rows 1-7 never: see above)", () => {
    expect([...TABLE_ONLY_CAPABILITIES].sort()).toEqual(["connectRoutesBySni", "rawAuthority", "rawHeaderNames", "rawMethod", "rawTarget"]);
    for (const { harness: h } of HARNESSES) {
      expect(Object.keys(h.expresses).sort(), h.name).toEqual([...TABLE_ONLY_CAPABILITIES].sort());
      for (const c of TABLE_ONLY_CAPABILITIES) expect(typeof h.expresses[c], `${h.name} ${c}`).toBe("boolean");
    }
    for (const c of TABLE_ONLY_CAPABILITIES) expect(CASES.some((r) => r.requires.includes(c)), c).toBe(true);
    // CTO R2/R3: the core and iron-proxy harnesses declare every test-side name but iron-proxy's `connectRoutesBySni`.
    expect(coreHarnessInstance.expresses).toEqual({ rawTarget: true, rawMethod: true, rawAuthority: true, rawHeaderNames: true, connectRoutesBySni: true });
    expect(ironProxyHarness.expresses).toEqual({ rawTarget: true, rawMethod: true, rawAuthority: true, rawHeaderNames: true, connectRoutesBySni: false });
    expect(CASES.find((r) => r.id === "12g")?.requires).toEqual(["connect", "sni", "connectRoutesBySni"]);
  });

  // Guard 9: a harness declares what its adapter really passes. A test-side name declared false must not hide a row the
  // harness passes, so each row it excludes (and only it) runs here and must fail through the shared assertion.
  it("a row a harness's false test-side name excludes really fails through that harness (iron-proxy: row 12g)", async () => {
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
