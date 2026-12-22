import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import path from "node:path";
import { OPENCODE_OBSERVABILITY_OP_REGISTRY } from "../server/opencode-telemetry-outbox";

const OPENCODE_SERVER_FILES = [
  "server/opencode-credential-lifecycle.ts",
  "server/opencode-residency-policy.ts",
  "server/customer-authorization.ts",
  "server/opencode-cap-ledger.ts",
];

describe("opencode observability static op contract (W17 / OBS-02)", () => {
  it("exports a non-empty frozen static op registry with unique feature:op pairs", () => {
    expect(Object.isFrozen(OPENCODE_OBSERVABILITY_OP_REGISTRY)).toBe(true);
    expect(OPENCODE_OBSERVABILITY_OP_REGISTRY.length).toBeGreaterThanOrEqual(6);
    const keys = OPENCODE_OBSERVABILITY_OP_REGISTRY.map((e) => `${e.feature}:${e.op}`);
    expect(new Set(keys).size).toBe(keys.length);
  });

  it("every reportSilentFallback call in PR C OpenCode server modules passes literal null as first arg", () => {
    let totalSites = 0;
    for (const rel of OPENCODE_SERVER_FILES) {
      const src = readFileSync(path.join(__dirname, "..", rel), "utf8");
      const matches = [...src.matchAll(/reportSilentFallback\(([^,]+),/g)];
      for (const m of matches) {
        totalSites++;
        expect(
          m[1].trim(),
          `${rel} must pass literal null to reportSilentFallback for tag-filtered alerts`,
        ).toBe("null");
      }
    }
    expect(totalSites).toBeGreaterThanOrEqual(6);
  });
});
