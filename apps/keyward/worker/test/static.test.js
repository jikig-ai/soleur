// Static assembly checks for Guard 1 (mutation 3): exactly one call site for
// derivePassphrase, and only the /v1/release handler returns derived bytes.
import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const SRC = join(import.meta.dir, "..", "src");
const files = readdirSync(SRC).filter((f) => f.endsWith(".js"));
// Strip comments so prose cannot satisfy or trip an assertion.
const strip = (s) => s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
const src = Object.fromEntries(files.map((f) => [f, strip(readFileSync(join(SRC, f), "utf8"))]));

describe("static assembly", () => {
  test("scans the expected modules (anti-vacuity)", () => {
    for (const f of ["index.js", "label-do.js", "control-do.js", "policy.js", "crypto.js", "telemetry.js", "config.js"])
      expect(files).toContain(f);
  });

  test("derivePassphrase has exactly one call site, inside label-do.js handleRelease", () => {
    const sites = [];
    for (const [f, s] of Object.entries(src)) {
      for (const m of s.matchAll(/derivePassphrase\s*\(/g)) {
        const before = s.slice(Math.max(0, m.index - 30), m.index);
        if (/function\s+$/.test(before)) continue; // the definition
        sites.push({ f, index: m.index });
      }
    }
    expect(sites.length).toBe(1);
    expect(sites[0].f).toBe("label-do.js");
    const s = src["label-do.js"];
    const start = s.indexOf("async function handleRelease(");
    expect(start).toBeGreaterThanOrEqual(0);
    const next = s.indexOf("\nasync function ", start + 1);
    const end = next === -1 ? s.length : next;
    expect(sites[0].index).toBeGreaterThan(start);
    expect(sites[0].index).toBeLessThan(end);
  });

  test("no module other than label-do.js names the passphrase response field", () => {
    for (const [f, s] of Object.entries(src)) {
      if (f === "label-do.js" || f === "crypto.js" || f === "telemetry.js") continue;
      expect(`${f}:${/passphrase/.test(s)}`).toBe(`${f}:false`);
    }
  });

  test("the Worker routes only /v1/release to the release handler", () => {
    const routes = [...src["index.js"].matchAll(/"\/v1\/[a-z0-9/-]*"/g)].map((m) => m[0]);
    expect(routes).toContain('"/v1/release"');
    expect(routes.filter((r) => r.startsWith('"/v1/release')).length).toBe(1);
  });
});
