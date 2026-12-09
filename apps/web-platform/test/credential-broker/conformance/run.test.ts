/**
 * The conformance runner (#11637 PR-3b1; CTO F69, F84, F90, F99; plan item 4, Guard 9, AC-B18).
 *
 * HOW TO ADD A HARNESS (a new carrier adapter):
 *   1. Create `harness-<carrier>.ts` in this directory. Export `harness: Harness` (`./world.ts`) with:
 *      - `capabilities`: exactly the `CarrierCapabilities` your adapter passes to `createInterceptor` (import the adapter's
 *        constant, do not restate it);
 *      - `kind: "adapter"` (adapter-only rows, e.g. a rejected `decide()`, then apply to it);
 *      - `run(input)`: `runScript(input, (world) => carrier)`, where `carrier.send(req)` encodes the `RequestSpec` into your
 *        carrier's wire, runs your adapter over `createInterceptor(world.deps, world.session, capabilities)` (wrapped with
 *        `withDecideFault`), and when your carrier forwards, passes the forwarded request through `fakeSecrets` (only on a
 *        CONTINUEd inject) and then `fakeUpstream`. Report the verdict-shaped fields from your wire.
 *   2. Add it to `HARNESSES` below (the runner fails while the list and the `harness-*.ts` files differ).
 *   3. Do not touch `cases.ts`, `world.ts` or `server/credential-broker/**`: a harness never sees a row's expected value (it is
 *      handed `row.input` only), and it may add its own assertions only after the shared observation.
 *   Every row whose `requires` your capabilities cover runs through it; the run fails unless the executed ids equal those ids.
 *
 * Rules this file enforces: `toEqual` on complete observations (never a partial match); one world per row; rows in a seeded
 * shuffled order (`CONFORMANCE_SEED`); no skip markers in this directory; the operator's rows 1-7 always present and always
 * required; a constant-deny interceptor must fail at least 30 rows (the table discriminates).
 */
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";

import type { CreateInterceptor } from "@/server/credential-broker/intercept";
import { safeVendFields, VEND_REASONS } from "@/server/credential-broker/vend-audit-keys";

import { CASES, OPERATOR_ROW_IDS, type ConformanceRow } from "./cases";
import { coreHarness, harness as coreHarnessInstance } from "./harness-core";
import { harness as ironProxyHarness } from "./harness-iron-proxy";
import type { Harness, HarnessObservation, RowInput } from "./world";

/** Every registered harness, by file. Asserted equal to the `harness-*.ts` files on disk. */
const HARNESSES: ReadonlyArray<{ file: string; harness: Harness }> = [
  { file: "harness-core.ts", harness: coreHarnessInstance },
  { file: "harness-iron-proxy.ts", harness: ironProxyHarness },
];

const DIR = path.dirname(new URL(import.meta.url).pathname);
const SEED = Number(process.env.CONFORMANCE_SEED ?? 11637);

const applies = (row: ConformanceRow, h: Harness): boolean => row.requires.every((c) => h.capabilities[c]) && (row.adapterOnly !== true || h.kind === "adapter");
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

  it("no skip marker in this directory, and no harness module imports the table", () => {
    const marker = new RegExp(`\\.(?:${["sk" + "ip", "on" + "ly", "to" + "do"].join("|")})(?:If)?\\(`);
    for (const f of readdirSync(DIR).filter((n) => n.endsWith(".ts"))) {
      const src = readFileSync(path.join(DIR, f), "utf8");
      expect(marker.test(src), f).toBe(false);
      if (f.startsWith("harness-")) expect(/from\s+["']\.\/cases["']/.test(src), f).toBe(false);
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
        expect(observed).toEqual(row.expected);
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
        const observed = await harness.run(inputOf(row));
        expect(observed).toEqual(row.expected);
        executed.add(row.id);
      });
    }
    // Declared last: runs after every row above (vitest runs a describe's tests in order).
    it("executed ids equal applicable ids", () => {
      expect([...executed].sort()).toEqual(applicable.map((r) => r.id).sort());
    });
  });
}
