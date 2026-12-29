// Static assembly checks for Guard 1 (mutation 3): exactly one call site for
// derivePassphrase, and only the /v1/release handler returns derived bytes.
import { describe, expect, test } from "bun:test";
import { lstatSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const WORKER_DIR = join(import.meta.dir, "..");
const INFRA_DIR = join(WORKER_DIR, "..", "infra");
const SRC = join(WORKER_DIR, "src");
const readNoSymlink = (p) => {
  if (lstatSync(p).isSymbolicLink()) throw new Error(`refusing symlink in static check: ${p}`);
  return readFileSync(p, "utf8");
};
const files = readdirSync(SRC).filter((f) => f.endsWith(".js"));
// Strip comments so prose cannot satisfy or trip an assertion.
const strip = (s) => s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
const stripTf = (s) =>
  s
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/(^|[^:"'`])\/\/.*$/gm, "$1")
    .replace(/(^|\s)#.*$/gm, "$1");
const src = Object.fromEntries(files.map((f) => [f, strip(readNoSymlink(join(SRC, f)))]));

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

  test("ADR-341 structural zero-dependency invariant: package.json has no runtime deps and src/*.js uses relative-only imports (#13779)", () => {
    const pkg = JSON.parse(readNoSymlink(join(WORKER_DIR, "package.json")));
    for (const field of ["dependencies", "optionalDependencies", "peerDependencies"]) {
      const val = pkg[field];
      expect(val === undefined || Object.keys(val).length === 0).toBe(true);
    }
    const importRe = /\b(?:import|export)\b[^;\n]*?\bfrom\s*["']([^"']+)["']|\bimport\s*\(\s*["']([^"']+)["']\s*\)/g;
    for (const [f, s] of Object.entries(src)) {
      for (const m of s.matchAll(importRe)) {
        const spec = m[1] ?? m[2];
        expect(`${f}:${spec}`).toStartWith(`${f}:./`);
      }
    }
  });

  test("ADR-341 draft Web Crypto flag ban: zero webcrypto_modern_algorithms or compatibility_flags in worker/infra (#13779)", () => {
    const bannedRe = /\b(webcrypto_modern_algorithms|compatibility_flags)\b/;
    const pkgRaw = readNoSymlink(join(WORKER_DIR, "package.json"));
    expect(bannedRe.test(pkgRaw)).toBe(false);
    for (const [f, s] of Object.entries(src)) {
      expect(`${f}:${bannedRe.test(s)}`).toBe(`${f}:false`);
    }
    for (const entry of readdirSync(WORKER_DIR)) {
      if (/^wrangler\./.test(entry)) {
        const body = stripTf(readNoSymlink(join(WORKER_DIR, entry)));
        expect(`${entry}:${bannedRe.test(body)}`).toBe(`${entry}:false`);
      }
    }
    const tfFiles = readdirSync(INFRA_DIR).filter((f) => f.endsWith(".tf"));
    expect(tfFiles.length).toBeGreaterThan(0);
    for (const f of tfFiles) {
      const body = stripTf(readNoSymlink(join(INFRA_DIR, f)));
      expect(`${f}:${bannedRe.test(body)}`).toBe(`${f}:false`);
    }
  });
});
