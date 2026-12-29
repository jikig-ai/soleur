import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { bundleAndExec, parseBuildServerScript, VITEST_TIMEOUT_MS } from "./helpers/bundled-server";

const APP = resolve(__dirname, "..");

describe("kb-semantic-service bundled-server (production CJS -> native ESM path)", () => {
  it("keeps @huggingface/transformers and onnxruntime-node external in both build:server and next.config.ts", () => {
    const { externals } = parseBuildServerScript();
    expect(externals).toContain("@huggingface/transformers");
    expect(externals).toContain("onnxruntime-node");

    const nextCfg = readFileSync(join(APP, "next.config.ts"), "utf8");
    const pkgMatch = nextCfg.match(/serverExternalPackages\s*:\s*\[([\s\S]*?)\]/);
    expect(pkgMatch).not.toBeNull();
    expect(pkgMatch![1]).toContain('"@huggingface/transformers"');
    expect(pkgMatch![1]).toContain('"onnxruntime-node"');
  });

  it(
    "loads lib/kb-semantic/*.mjs via native Node ESM when bundled with build:server flags and prunes deleted docs",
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
        deleted: 1,
      });
    },
    VITEST_TIMEOUT_MS,
  );
});
