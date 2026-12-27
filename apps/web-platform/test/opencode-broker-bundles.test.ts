import { describe, expect, it } from "vitest";
import * as esbuild from "esbuild";
import { createHash } from "node:crypto";
import {
  BROKER_SUPERVISOR_BUNDLE_OPTIONS,
  BROKER_SIDECAR_BUNDLE_OPTIONS,
  BROKER_PLUGIN_BUNDLE_OPTIONS,
} from "../scripts/build-opencode-broker-bundles.mjs";

const FORBIDDEN_IMPORTS = [
  "@sentry/nextjs",
  "flagsmith-nodejs",
  "next/",
  "react",
  "server/logger.ts",
  "server/observability.ts",
  "server/ws-handler.ts",
  "server/agent-runner.ts",
  "lib/supabase/",
];

describe("opencode-broker-bundles closure allowlist & SHA-256 pinning (W08 / T43)", () => {
  it("exports three frozen esbuild option objects", () => {
    expect(Object.isFrozen(BROKER_SUPERVISOR_BUNDLE_OPTIONS)).toBe(true);
    expect(Object.isFrozen(BROKER_SIDECAR_BUNDLE_OPTIONS)).toBe(true);
    expect(Object.isFrozen(BROKER_PLUGIN_BUNDLE_OPTIONS)).toBe(true);
  });

  it("builds supervisor, sidecar, and plugin bundles cleanly with zero forbidden imports and deterministic SHA-256", async () => {
    const bundles = [
      ["supervisor", BROKER_SUPERVISOR_BUNDLE_OPTIONS],
      ["sidecar", BROKER_SIDECAR_BUNDLE_OPTIONS],
      ["plugin", BROKER_PLUGIN_BUNDLE_OPTIONS],
    ] as const;

    for (const [name, opts] of bundles) {
      const result = await esbuild.build({
        ...opts,
        metafile: true,
        write: false,
      });
      expect(result.errors, `${name} esbuild errors`).toEqual([]);
      expect(result.outputFiles?.length).toBe(1);

      const inputs = Object.keys(result.metafile?.inputs ?? {});
      expect(inputs.length, `${name} metafile inputs`).toBeGreaterThan(0);

      for (const forbidden of FORBIDDEN_IMPORTS) {
        const hit = inputs.find((inp) => inp.includes(forbidden));
        expect(hit, `${name} bundle must not pull forbidden module ${forbidden}`).toBeUndefined();
      }

      // Plugin bundle must NEVER pull byok.ts or encryption code
      if (name === "plugin") {
        expect(inputs.find((inp) => inp.includes("byok.ts"))).toBeUndefined();
      }

      const bytes = result.outputFiles![0].contents;
      const digest1 = createHash("sha256").update(bytes).digest("hex");
      const result2 = await esbuild.build({ ...opts, metafile: false, write: false });
      const digest2 = createHash("sha256").update(result2.outputFiles![0].contents).digest("hex");
      expect(digest1).toMatch(/^[0-9a-f]{64}$/);
      expect(digest1).toBe(digest2);
    }
  });
});
