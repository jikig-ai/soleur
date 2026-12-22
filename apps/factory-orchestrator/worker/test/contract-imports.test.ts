import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

/**
 * ADR-352 D4 (plan Phase 1): `apps/factory-orchestrator/contract/` is shared by the Worker
 * (workerd, bundled) and the runner (Node 24 type stripping). It must therefore stay a leaf:
 * every import is a relative `./*.ts` sibling, never a `node:` builtin, a bare package, or
 * anything under `../worker`. Every export carries TSDoc, and the verifiers document `@throws`.
 */

const CONTRACT_DIR = join(import.meta.dir, "..", "..", "contract");
const EXPECTED_MODULES = ["bytes.ts", "canonical-hmac.ts", "runner-wire.ts"];

function contractModules(): ReadonlyArray<{ readonly name: string; readonly code: string }> {
  return readdirSync(CONTRACT_DIR)
    .filter((name) => name.endsWith(".ts"))
    .sort()
    .map((name) => ({ name, code: readFileSync(join(CONTRACT_DIR, name), "utf8") }));
}

/** Every module specifier: static `import`/`export ... from`, side-effect imports and dynamic `import()`. */
function specifiers(code: string): string[] {
  const out: string[] = [];
  for (const m of code.matchAll(/^\s*(?:import|export)\b[^;]*?\bfrom\s*["']([^"']+)["']/gms)) out.push(m[1]!);
  for (const m of code.matchAll(/^\s*import\s*["']([^"']+)["']/gm)) out.push(m[1]!);
  for (const m of code.matchAll(/\bimport\s*\(\s*["'`]([^"'`]+)["'`]\s*\)/g)) out.push(m[1]!);
  return out;
}

describe("contract module import boundary (ADR-352 D4)", () => {
  test("the contract directory holds exactly the three planned modules", () => {
    expect(contractModules().map((m) => m.name)).toEqual(EXPECTED_MODULES);
  });

  test("specifier scan is not vacuous: canonical-hmac.ts and runner-wire.ts import bytes.ts", () => {
    const byName = new Map(contractModules().map((m) => [m.name, specifiers(m.code)]));
    expect(byName.get("canonical-hmac.ts")).toContain("./bytes.ts");
    expect(byName.get("runner-wire.ts")).toContain("./bytes.ts");
  });

  test("every contract import is a relative ./*.ts sibling (no node:, no package, nothing under ../worker)", () => {
    const offenders: string[] = [];
    for (const m of contractModules()) {
      for (const spec of specifiers(m.code)) {
        if (!/^\.\/[a-z0-9-]+\.ts$/.test(spec)) offenders.push(`${m.name}: ${spec}`);
      }
      // Belt and braces for spellings the specifier regex could miss.
      if (/["']node:/.test(m.code)) offenders.push(`${m.name}: node: specifier text`);
      if (/\.\.\/worker\b/.test(m.code.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, ""))) {
        offenders.push(`${m.name}: ../worker reference`);
      }
      if (/\brequire\s*\(/.test(m.code)) offenders.push(`${m.name}: require()`);
    }
    expect(offenders).toEqual([]);
  });

  test("the import scan catches a forbidden specifier (mutation self-test)", () => {
    const sample = 'import { x } from "../worker/src/contracts.ts";\nimport { y } from "node:crypto";\n';
    expect(specifiers(sample)).toEqual(["../worker/src/contracts.ts", "node:crypto"]);
  });

  test("the contract uses no enum (erasable syntax for Node type stripping) and no Worker-only global", () => {
    for (const m of contractModules()) {
      expect(/^\s*(?:export\s+)?(?:const\s+)?enum\s/m.test(m.code)).toBe(false);
      expect(/\bcaches\b|\bDurableObject\b|\bWorkflowEntrypoint\b/.test(m.code)).toBe(false);
    }
  });

  test("every export carries a TSDoc block, and every exported verifier documents @throws", () => {
    const missingDoc: string[] = [];
    const missingThrows: string[] = [];
    let declarations = 0;
    for (const m of contractModules()) {
      const lines = m.code.split("\n");
      // Every top-level `export` must be a declaration this scan understands (no bare re-export lists).
      expect(lines.filter((l) => /^export\b/.test(l) && !/^export\s+(?:async\s+)?(?:function|const|class|interface|type)\s/.test(l))).toEqual([]);
      lines.forEach((line, idx) => {
        const decl = /^export\s+(?:async\s+)?(?:function|const|class|interface|type)\s+([A-Za-z0-9_]+)/.exec(line);
        if (decl === null) return;
        declarations += 1;
        // Walk back over blank lines to the closing `*/` of a `/** ... */` block.
        let j = idx - 1;
        while (j >= 0 && lines[j]!.trim() === "") j -= 1;
        if (j < 0 || !lines[j]!.trim().endsWith("*/")) {
          missingDoc.push(`${m.name}: ${decl[1]}`);
          return;
        }
        let k = j;
        while (k >= 0 && !lines[k]!.includes("/**")) k -= 1;
        if (k < 0) {
          missingDoc.push(`${m.name}: ${decl[1]}`);
          return;
        }
        const doc = lines.slice(k, j + 1).join("\n");
        if (/^verify/.test(decl[1]!) && /function/.test(line) && !doc.includes("@throws")) {
          missingThrows.push(`${m.name}: ${decl[1]}`);
        }
      });
    }
    // Vacuity floor: the three modules export well over 100 declarations today.
    expect(declarations).toBeGreaterThanOrEqual(100);
    expect(missingDoc).toEqual([]);
    expect(missingThrows).toEqual([]);
  });

  test("workflow.ts no longer holds an HMAC builder or verifier (FR-3)", () => {
    const workflow = readFileSync(join(import.meta.dir, "..", "src", "workflow.ts"), "utf8");
    for (const name of [
      "buildCanonicalHmacInput",
      "function createCanonicalHmacHeader",
      "function verifyCanonicalHmacHeader",
      "class BoundedNonceStore",
      "HMAC_DIRECTIONS",
      "importHmacKey",
    ]) {
      expect(workflow.includes(name)).toBe(false);
    }
  });

  test("every Worker module that uses the HMAC symbols imports them from the contract", () => {
    const srcDir = join(import.meta.dir, "..", "src");
    const scriptsDir = join(import.meta.dir, "..", "scripts");
    const files = [
      ...readdirSync(srcDir).filter((n) => n.endsWith(".ts")).map((n) => join(srcDir, n)),
      ...readdirSync(scriptsDir).filter((n) => n.endsWith(".ts")).map((n) => join(scriptsDir, n)),
    ];
    const offenders: string[] = [];
    for (const file of files) {
      const code = readFileSync(file, "utf8");
      for (const m of code.matchAll(/import\s*(?:type\s*)?\{([^}]*)\}\s*from\s*["']([^"']+)["']/g)) {
        const names = m[1]!.split(",").map((s) => s.replace(/\btype\b/, "").trim().split(/\s+as\s+/)[0]!);
        const hmacNames = names.filter((n) =>
          /^(?:createCanonicalHmacHeader|verifyCanonicalHmac\w*|BoundedNonceStore|NonceReplayStore|HMAC_DIRECTIONS|HmacDirection|HmacVerifyResult|TIMESTAMP_SKEW_MS)$/.test(n),
        );
        if (hmacNames.length > 0 && !m[2]!.endsWith("/contract/canonical-hmac.ts")) {
          offenders.push(`${file.slice(file.indexOf("worker/"))}: ${hmacNames.join(",")} from ${m[2]}`);
        }
      }
    }
    expect(offenders).toEqual([]);
  });
});
