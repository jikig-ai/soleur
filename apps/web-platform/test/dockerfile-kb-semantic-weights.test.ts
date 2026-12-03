import { describe, it, expect } from "vitest";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import os from "node:os";
import path from "node:path";
import { createHash } from "node:crypto";

const APP = path.resolve(__dirname, "..");
const DOCKERFILE = path.join(APP, "Dockerfile");
const DOCKERIGNORE = path.join(APP, ".dockerignore");
const CANARY_PROBE = path.join(APP, "scripts/kb-semantic-canary-probe.mjs");

describe("Dockerfile KB semantic weights & cache-ordering guard (Guard 2)", () => {
  const dockerfileText = readFileSync(DOCKERFILE, "utf8");
  const lines = dockerfileText.split("\n");
  const runnerStart = lines.findIndex((l) => /^FROM\s+\S+\s+AS\s+runner\b/.test(l));
  const runnerLines = lines.slice(runnerStart);

  it("bakes weights with 2-line relative /tmp/kb-bake layout ABOVE ARG BUILD_VERSION and BUILD_SHA", () => {
    expect(runnerStart).toBeGreaterThan(-1);

    const copyScriptIdx = runnerLines.findIndex((l) =>
      l.includes("COPY --from=builder /app/scripts/bake-kb-semantic-weights.mjs /tmp/kb-bake/scripts/bake-kb-semantic-weights.mjs"),
    );
    const copyLibIdx = runnerLines.findIndex(
      (l) =>
        l.includes("COPY --from=builder") &&
        l.includes("/app/lib/kb-semantic/embedder.mjs") &&
        l.includes("/app/lib/kb-semantic/paths.mjs") &&
        l.includes("/app/lib/kb-semantic/NOTICE") &&
        l.includes("/tmp/kb-bake/lib/kb-semantic/"),
    );
    const runBakeIdx = runnerLines.findIndex((l) =>
      l.includes("RUN node /tmp/kb-bake/scripts/bake-kb-semantic-weights.mjs /usr/local/share/soleur/models && rm -rf /tmp/kb-bake"),
    );
    const buildVersionIdx = runnerLines.findIndex((l) => /^ARG BUILD_VERSION\b/.test(l));
    const buildShaIdx = runnerLines.findIndex((l) => /^ARG BUILD_SHA\b/.test(l));

    expect(copyScriptIdx).toBeGreaterThan(-1);
    expect(copyLibIdx).toBeGreaterThan(copyScriptIdx);
    expect(runBakeIdx).toBeGreaterThan(copyLibIdx);
    expect(buildVersionIdx).toBeGreaterThan(runBakeIdx);
    expect(buildShaIdx).toBeGreaterThan(buildVersionIdx);
  });

  it("asserts @huggingface/transformers resolution in runner and copies lib/kb-semantic + canary probe without shipping baker", () => {
    expect(
      runnerLines.some((l) => l.includes("require.resolve('@huggingface/transformers')")),
    ).toBe(true);
    expect(
      runnerLines.some((l) =>
        l.includes("COPY --from=builder /app/lib/kb-semantic ./lib/kb-semantic"),
      ),
    ).toBe(true);
    expect(
      runnerLines.some((l) =>
        l.includes("COPY --from=builder /app/scripts/kb-semantic-canary-probe.mjs ./scripts/kb-semantic-canary-probe.mjs"),
      ),
    ).toBe(true);
    // bake-kb-semantic-weights.mjs must NEVER be copied into /app/scripts/
    expect(
      runnerLines.some(
        (l) =>
          l.includes("bake-kb-semantic-weights.mjs") &&
          (l.includes("./scripts/") || l.includes("/app/scripts/bake-kb-semantic-weights.mjs ./")),
      ),
    ).toBe(false);
    // kb-semantic-cli.mjs must never appear in Dockerfile
    expect(dockerfileText).not.toContain("kb-semantic-cli.mjs");
  });

  it(".dockerignore re-includes exact script paths and keeps _plugin-vendored/**/*.mjs excluded", () => {
    const ignoreLines = readFileSync(DOCKERIGNORE, "utf8")
      .split("\n")
      .map((l) => l.trim());
    expect(ignoreLines).toContain("!scripts/bake-kb-semantic-weights.mjs");
    expect(ignoreLines).toContain("!scripts/kb-semantic-canary-probe.mjs");
    expect(ignoreLines.some((l) => l === "!_plugin-vendored/**/*.mjs")).toBe(false);
    expect(ignoreLines.some((l) => l === "!scripts/")).toBe(false);
  });

  it("canary probe fails closed on tampered or unmanifested model dir (and passes when NOTICE sits in parent)", async () => {
    const tmp = mkdtempSync(path.join(os.tmpdir(), "kb-canary-probe-"));
    try {
      // Missing model dir -> exit non-zero
      const missingRes = spawnSync("node", [CANARY_PROBE, path.join(tmp, "absent")], {
        encoding: "utf8",
      });
      expect(missingRes.status).not.toBe(0);
      expect(missingRes.stderr).toContain("fail");

      // Unmanifested file inside model subdir -> exit non-zero
      const badModelDir = path.join(tmp, "bad-models");
      const sub = path.join(badModelDir, "Xenova", "all-MiniLM-L6-v2", "onnx");
      mkdirSync(sub, { recursive: true });
      writeFileSync(path.join(badModelDir, "Xenova", "all-MiniLM-L6-v2", "NOTICE"), "wrong place");
      const unmanifestedRes = spawnSync("node", [CANARY_PROBE, badModelDir], {
        encoding: "utf8",
      });
      expect(unmanifestedRes.status).not.toBe(0);

      // Must-PASS non-canonical control: verify verifyModelDirIntegrity accepts NOTICE in parent
      // alongside a valid synthetic manifest
      const { verifyModelDirIntegrity } = await import("../lib/kb-semantic/embedder.mjs");
      const validDir = path.join(tmp, "valid-models");
      const validSub = path.join(validDir, "Xenova", "test-model");
      mkdirSync(validSub, { recursive: true });
      const body = Buffer.from('{"ok":true}\n');
      writeFileSync(path.join(validSub, "config.json"), body);
      writeFileSync(path.join(validDir, "NOTICE"), "parent notice is allowed");
      const sha = createHash("sha256").update(body).digest("hex");
      const syntheticManifest = {
        "Xenova/test-model": {
          modelId: "Xenova/test-model",
          license: "Apache-2.0",
          revision: "0123456789abcdef0123456789abcdef01234567",
          dimensions: 384,
          pooling: "mean",
          normalize: true,
          queryPrefix: "",
          files: [{ path: "config.json", bytes: body.byteLength, sha256: sha }],
        },
      };
      const verified = verifyModelDirIntegrity(validDir, "Xenova/test-model", {
        manifest: syntheticManifest as never,
      });
      expect(verified.filesVerified).toBe(1);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});
