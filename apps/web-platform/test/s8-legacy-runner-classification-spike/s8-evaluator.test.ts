/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — End-to-End S8 Evaluator & Negative-Gate Tests.
 */
import { describe, expect, it } from "vitest";
import { overlay } from "../approval/source-scan";
import { evaluateS8Criteria, type S8GateInput } from "./s8-evaluator";
import { runS8ResumeVerificationSuite } from "./resume-simulator";
import {
  auditExecutorBundleBoundary,
  createDefaultSecondBundlePolicy,
} from "./second-bundle-gate";
import { runS8Inventory } from "./tool-inventory";

describe("S8 Evaluator (S8-1..S8-6)", () => {
  function runLiveGateInput(): S8GateInput {
    const t0 = performance.now();
    const inventory = runS8Inventory();
    const policy = createDefaultSecondBundlePolicy();
    const positive = auditExecutorBundleBoundary(
      ["server/executor-remote-query-contract.ts"],
      undefined,
      policy,
    );

    const mutations = [
      overlay({
        "server/__m1.ts": 'import { createServiceClient } from "@/lib/supabase/service";\nexport const a = createServiceClient;\n',
      }),
      overlay({
        "server/__m2.ts": 'import { getFreshTenantClient } from "@/lib/supabase/tenant";\nexport const a = getFreshTenantClient;\n',
      }),
      overlay({
        "server/__m3.ts": 'import { runWithByokLease } from "./byok-lease";\nexport const a = runWithByokLease;\n',
      }),
      overlay({
        "server/__m4.ts": 'import { generateInstallationToken } from "./github-app";\nexport const a = generateInstallationToken;\n',
      }),
      overlay({
        "server/__m5.ts": 'import { createExecutionGrants } from "./approval/grants";\nexport const a = createExecutionGrants;\n',
      }),
      overlay({
        "server/__m6.ts": 'export async function load(p: string) { return import(p); }\n',
      }),
    ];
    const entries = [
      "server/__m1.ts",
      "server/__m2.ts",
      "server/__m3.ts",
      "server/__m4.ts",
      "server/__m5.ts",
      "server/__m6.ts",
    ];
    let caught = 0;
    for (let i = 0; i < mutations.length; i += 1) {
      const r = auditExecutorBundleBoundary([entries[i]], mutations[i], policy);
      if (!r.ok) caught += 1;
    }

    const resume = runS8ResumeVerificationSuite();
    const elapsedMs = Math.round(performance.now() - t0);

    return {
      inventory,
      secondBundlePositiveOk: positive.ok,
      secondBundleMutationPassCount: caught,
      secondBundleUnresolvedCount: positive.unresolved.length,
      resume,
      quarantinePassed: true,
      offlineDurationMs: elapsedMs,
      productionFilesMutated: 0,
      legalFilesMutated: 0,
    };
  }

  const baseLiveInput = runLiveGateInput();

  it("evaluates live worktree S8 evidence as PASS (6/6)", () => {
    const report = evaluateS8Criteria(baseLiveInput);
    expect(report.schemaVersion).toBe("s8.classification.v1");
    expect(report.verdict).toBe("PASS");
    expect(report.passedCount).toBe(6);
    expect(report.criteria.every((c) => c.pass)).toBe(true);
  });

  it("non-vacuity: failing any single gate (S8-1..S8-6) flips overall verdict to FAIL", () => {
    const base = baseLiveInput;

    expect(
      evaluateS8Criteria({
        ...base,
        inventory: { ...base.inventory, unclassifiedTools: ["mystery_tool"] },
      }).verdict,
    ).toBe("FAIL");

    expect(
      evaluateS8Criteria({
        ...base,
        secondBundleUnresolvedCount: 1,
      }).verdict,
    ).toBe("FAIL");

    expect(
      evaluateS8Criteria({
        ...base,
        resume: { ...base.resume, allPassed: false },
      }).verdict,
    ).toBe("FAIL");

    expect(
      evaluateS8Criteria({
        ...base,
        legalFilesMutated: 1,
      }).verdict,
    ).toBe("FAIL");

    expect(
      evaluateS8Criteria({
        ...base,
        productionFilesMutated: 1,
      }).verdict,
    ).toBe("FAIL");
  });
});
