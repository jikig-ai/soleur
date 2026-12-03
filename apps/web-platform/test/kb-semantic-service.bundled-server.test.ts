import { describe, expect, it } from "vitest";
import { join } from "node:path";
import { bundleAndExec, VITEST_TIMEOUT_MS } from "./helpers/bundled-server";

describe("kb-semantic-service bundled-server (production CJS -> native ESM path)", () => {
  it(
    "loads lib/kb-semantic/*.mjs via native Node ESM when bundled with build:server flags",
    async () => {
      const entry = join(__dirname, "fixtures", "kb-semantic-entry.ts");
      const result = await bundleAndExec(entry, "kb-semantic");

      const ctx = {
        status: result.status,
        stdout: result.stdout.slice(0, 800),
        stderr: result.stderr.slice(0, 800),
      };

      expect(result.status, `bundled exec failed: ${JSON.stringify(ctx)}`).toBe(0);
      expect(result.parsed, `unexpected output: ${JSON.stringify(ctx)}`).toEqual({
        ok: true,
        modelId: "Xenova/all-MiniLM-L6-v2",
        indexed: 1,
        hitCount: 1,
        firstPath: "knowledge-base/alpha.md",
        pruned: true,
      });
    },
    VITEST_TIMEOUT_MS,
  );
});
