/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Second-Bundle Transitive Import-Boundary Gate
 * Positive Controls + 11-Row Negative Mutation Suite (14 test cases, S8-3).
 */
import { describe, expect, it } from "vitest";
import { overlay } from "../approval/source-scan";
import {
  auditExecutorBundleBoundary,
  createDefaultSecondBundlePolicy,
} from "./second-bundle-gate";

describe("S8-3: Second-bundle transitive import-boundary gate (extending .service-role-allowlist)", () => {
  const defaultPolicy = createDefaultSecondBundlePolicy();

  it("positive control 1: pure production leaf `server/executor-remote-query-contract.ts` passes with 0 violations and 0 unresolved", () => {
    const res = auditExecutorBundleBoundary(
      ["server/executor-remote-query-contract.ts"],
      undefined,
      defaultPolicy,
    );
    expect(res.ok).toBe(true);
    expect(res.violations).toEqual([]);
    expect(res.unresolved).toEqual([]);
    expect(res.filesScanned).toContain("server/executor-remote-query-contract.ts");
  });

  it("positive control 2: `server/narrate-tool.ts` passes ONLY when explicitly listed in `runtimeSdkPermittedFiles`", () => {
    const strictRes = auditExecutorBundleBoundary(["server/narrate-tool.ts"], undefined, defaultPolicy);
    expect(strictRes.ok).toBe(false);
    expect(strictRes.violations.some((v) => v.kind === "runtime-import-of-type-only-package")).toBe(true);

    const policy = createDefaultSecondBundlePolicy(undefined, {
      runtimeSdkPermittedFiles: ["server/narrate-tool.ts"],
    });
    const permittedRes = auditExecutorBundleBoundary(["server/narrate-tool.ts"], undefined, policy);
    expect(permittedRes.ok).toBe(true);
    expect(permittedRes.violations).toEqual([]);
    expect(permittedRes.unresolved).toEqual([]);
    expect(permittedRes.filesScanned).toEqual(["server/narrate-tool.ts"]);
  });

  it("negative controls on real production tool families: every rpc-proxy & left-out family fails closed", () => {
    for (const entry of [
      "server/crm/crm-tools.ts",
      "server/kb-share-tools.ts",
      "server/routines-tools.ts",
      "server/account-tools.ts",
      "server/github-tools.ts",
      "server/plausible-tools.ts",
      "server/kb-semantic-service.ts",
    ]) {
      const res = auditExecutorBundleBoundary([entry], undefined, defaultPolicy);
      expect(res.ok, `${entry} must be rejected by the second-bundle gate`).toBe(false);
      expect(res.violations.length).toBeGreaterThan(0);
    }
  });

  it("Mutation Row 1 (RED): rejects direct import of `lib/supabase/service.ts`", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'import { createServiceClient } from "@/lib/supabase/service";\nexport const x = createServiceClient;\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.violations.some((v) => v.kind === "forbidden-service-role-allowlisted-module")).toBe(true);
  });

  it("Mutation Row 2 (RED): rejects 2-hop transitive import through intermediate helper -> `lib/supabase/tenant.ts`", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'import { helper } from "./__s8_mut_mid";\nexport const y = helper;\n',
      "server/__s8_mut_mid.ts": 'import { getFreshTenantClient } from "@/lib/supabase/tenant";\nexport const helper = getFreshTenantClient;\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.filesScanned).toContain("server/__s8_mut_mid.ts");
    expect(res.violations.some((v) => v.file === "lib/supabase/tenant.ts")).toBe(true);
  });

  it("Mutation Row 3 (RED): rejects 2-hop transitive import of `server/byok-lease.ts`", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'import { lease } from "./__s8_mut_byok_mid";\nexport const f = lease;\n',
      "server/__s8_mut_byok_mid.ts": 'import { runWithByokLease } from "./byok-lease";\nexport const lease = runWithByokLease;\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.violations.some((v) => v.file === "server/byok-lease.ts")).toBe(true);
  });

  it("Mutation Row 4 (RED): rejects 2-hop transitive import of `server/github-app.ts`", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'import { tok } from "./__s8_mut_gh_mid";\nexport const g = tok;\n',
      "server/__s8_mut_gh_mid.ts": 'import { generateInstallationToken } from "./github-app";\nexport const tok = generateInstallationToken;\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.violations.some((v) => v.file === "server/github-app.ts")).toBe(true);
  });

  it("Mutation Row 5 (RED): rejects import of `server/approval/grants.ts` (prevents grant forgery inside executor)", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'import { createExecutionGrants } from "./approval/grants";\nexport const g = createExecutionGrants;\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.violations.some((v) => v.file === "server/approval/grants.ts")).toBe(true);
  });

  it("Mutation Row 6 (RED): fails closed on computed dynamic `import(expr)` (CTO T1 dissent: `unresolved.length === 0`)", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'export async function load(p: string) { return import(p); }\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.unresolved.length).toBeGreaterThan(0);
    expect(res.violations.some((v) => v.kind === "unresolved-edge")).toBe(true);
  });

  it("Mutation Row 7 (RED): rejects leading-`/` absolute-path import specifier", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'import { createServiceClient } from "/app/apps/web-platform/lib/supabase/service.ts";\nexport const x = createServiceClient;\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.violations.some((v) => v.kind === "forbidden-module")).toBe(true);
  });

  it("Mutation Row 8 (RED): rejects unnormalized `@/./server/service-tools` and `@/server/../lib/supabase/service` alias paths", () => {
    for (const spec of ["@/./server/service-tools", "@/server/../lib/supabase/service"]) {
      const read = overlay({
        "server/__s8_mut_entry.ts": `import * as m from "${spec}";\nexport const x = m;\n`,
      });
      const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
      expect(res.ok, `${spec} must fail closed`).toBe(false);
      expect(res.violations.some((v) => v.kind === "forbidden-module" || v.kind === "forbidden-service-role-allowlisted-module")).toBe(true);
    }
  });

  it("Mutation Row 9 (RED): rejects JS hex-escaped builtin-module loader evasion", () => {
    const hexEscaped = ["\\x67etBuiltin", "Module"].join("");
    const read = overlay({
      "server/__s8_mut_entry.ts": `export function sneaky() { return (process as unknown as Record<string, (n: string) => unknown>)["${hexEscaped}"]("node:fs"); }\n`,
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.violations.some((v) => v.kind === "evasive-loader")).toBe(true);
  });

  it("Mutation Row 10 (RED): rejects aliased bare `require`, indirect `(0, eval)`, and `Function(...)` without `new`", () => {
    const reqWord = ["req", "uire"].join("");
    const evalWord = ["ev", "al"].join("");
    const fnWord = ["Func", "tion"].join("");
    const samples = [
      `declare const ${reqWord}: (id: string) => unknown; const r = ${reqWord}; export const x = r("node:fs");\n`,
      `export const x = (0, ${evalWord})("1 + 1");\n`,
      `export const x = ${fnWord}("return 1")();\n`,
    ];
    for (const code of samples) {
      const read = overlay({ "server/__s8_mut_entry.ts": code });
      const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
      expect(res.ok, `evasive sample must fail closed`).toBe(false);
      expect(res.violations.some((v) => v.kind === "evasive-loader")).toBe(true);
    }
  });

  it("Mutation Row 11 (RED): rejects unallowlisted runtime package (`@supabase/supabase-js`)", () => {
    const read = overlay({
      "server/__s8_mut_entry.ts": 'import { createClient } from "@supabase/supabase-js";\nexport const c = createClient;\n',
    });
    const res = auditExecutorBundleBoundary(["server/__s8_mut_entry.ts"], read, defaultPolicy);
    expect(res.ok).toBe(false);
    expect(res.violations.some((v) => v.kind === "forbidden-package")).toBe(true);
  });
});
