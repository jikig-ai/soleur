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

/** Strip `#` comments and join trailing `\` line continuations into logical instructions. */
function parseDockerfileInstructions(text: string): string[] {
  const out: string[] = [];
  let buf = "";
  for (const rawLine of text.split("\n")) {
    const trimmed = rawLine.trim();
    if (!buf && (trimmed === "" || trimmed.startsWith("#"))) continue;
    if (trimmed.startsWith("#")) continue;
    if (trimmed.endsWith("\\")) {
      buf += trimmed.slice(0, -1).trimEnd() + " ";
    } else {
      buf += trimmed;
      if (buf.trim()) out.push(buf.trim());
      buf = "";
    }
  }
  if (buf.trim()) out.push(buf.trim());
  return out;
}

describe("Dockerfile KB semantic weights & cache-ordering guard (Guard 2)", () => {
  const dockerfileText = readFileSync(DOCKERFILE, "utf8");
  const instructions = parseDockerfileInstructions(dockerfileText);
  const runnerStart = instructions.findIndex((l) => /^FROM\s+\S+\s+AS\s+runner\b/.test(l));
  const runnerInstructions = instructions.slice(runnerStart);

  it("bakes weights from build context ABOVE WORKDIR /app and ARG BUILD_VERSION/BUILD_SHA (comment-stripped)", () => {
    expect(runnerStart).toBeGreaterThan(-1);

    const copyScriptIdx = runnerInstructions.findIndex(
      (l) =>
        l ===
        "COPY scripts/bake-kb-semantic-weights.mjs /tmp/kb-bake/scripts/bake-kb-semantic-weights.mjs",
    );
    const copyLibIdx = runnerInstructions.findIndex(
      (l) =>
        l ===
        "COPY lib/kb-semantic/embedder.mjs lib/kb-semantic/paths.mjs lib/kb-semantic/NOTICE /tmp/kb-bake/lib/kb-semantic/",
    );
    const runBakeIdx = runnerInstructions.findIndex(
      (l) =>
        l ===
        "RUN node /tmp/kb-bake/scripts/bake-kb-semantic-weights.mjs /usr/local/share/soleur/models && rm -rf /tmp/kb-bake",
    );
    const workdirIdx = runnerInstructions.findIndex((l) => /^WORKDIR\s+\/app\b/.test(l));
    const buildVersionIdx = runnerInstructions.findIndex((l) => /^ARG\s+BUILD_VERSION\b/.test(l));
    const buildShaIdx = runnerInstructions.findIndex((l) => /^ARG\s+BUILD_SHA\b/.test(l));

    expect(copyScriptIdx).toBeGreaterThan(-1);
    expect(copyLibIdx).toBeGreaterThan(copyScriptIdx);
    expect(runBakeIdx).toBeGreaterThan(copyLibIdx);
    expect(workdirIdx).toBeGreaterThan(runBakeIdx);
    expect(buildVersionIdx).toBeGreaterThan(workdirIdx);
    expect(buildShaIdx).toBeGreaterThan(buildVersionIdx);
  });

  it("asserts @huggingface/transformers resolution and enforces closed-set COPY for scripts/baker in runner", () => {
    expect(
      runnerInstructions.some(
        (l) => /^RUN\b/.test(l) && l.includes("require.resolve('@huggingface/transformers')"),
      ),
    ).toBe(true);
    expect(
      runnerInstructions.some(
        (l) =>
          /^COPY\b/.test(l) &&
          l.includes("/app/lib/kb-semantic") &&
          l.includes("./lib/kb-semantic"),
      ),
    ).toBe(true);

    // Closed-set assertion on EVERY runner COPY touching kb-semantic scripts:
    // ONLY the temporary /tmp/kb-bake baker copy (deleted in the next RUN) and
    // the runtime canary probe are permitted — baker can NEVER land in /app/scripts/.
    const kbScriptCopies = runnerInstructions.filter(
      (l) =>
        /^COPY\b/.test(l) &&
        (l.includes("bake-kb-semantic-weights") || l.includes("kb-semantic-canary-probe")),
    );
    expect(kbScriptCopies).toEqual([
      "COPY scripts/bake-kb-semantic-weights.mjs /tmp/kb-bake/scripts/bake-kb-semantic-weights.mjs",
      "COPY --from=builder /app/scripts/kb-semantic-canary-probe.mjs ./scripts/kb-semantic-canary-probe.mjs",
    ]);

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

  it("canary probe passes on valid model dir with parent NOTICE, and fails with exact codes on missing, tamper, and unmanifested files", async () => {
    const tmp = mkdtempSync(path.join(os.tmpdir(), "kb-canary-probe-"));
    try {
      // 1. CLI missing model dir -> exit non-zero with E_OFFLINE_MODEL_MISSING
      const missingRes = spawnSync("node", [CANARY_PROBE, path.join(tmp, "absent")], {
        encoding: "utf8",
      });
      expect(missingRes.status).not.toBe(0);
      const missingJson = JSON.parse(missingRes.stderr.trim());
      expect(missingJson.verdict).toBe("fail");
      expect(missingJson.code).toBe("E_OFFLINE_MODEL_MISSING");

      // Build a complete synthetic valid model dir + parent NOTICE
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

      // 2. Real canary probe happy path (drives verifyModelDirIntegrity + @huggingface/transformers resolve + node:sqlite FTS5)
      const { runCanaryProbe } = await import("../scripts/kb-semantic-canary-probe.mjs");
      const ok = runCanaryProbe(validDir, {
        modelId: "Xenova/test-model",
        manifest: syntheticManifest,
      });
      expect(ok.verdict).toBe("ok");
      expect(ok.files).toBe(1);
      expect(ok.transformersResolved).toBe(true);
      expect(ok.sqliteFts5).toBe(true);
      expect(ok.rssMiB).toBeGreaterThan(0);

      // 3. Single-fault unmanifested file inside valid model subdir -> E_UNEXPECTED_MODEL_FILE
      writeFileSync(path.join(validSub, "NOTICE"), "stray file inside model subdir");
      expect(() =>
        runCanaryProbe(validDir, {
          modelId: "Xenova/test-model",
          manifest: syntheticManifest,
        }),
      ).toThrowError(/unmanifested|unexpected/i);
      let unmanifestedCode = "";
      try {
        runCanaryProbe(validDir, {
          modelId: "Xenova/test-model",
          manifest: syntheticManifest,
        });
      } catch (err) {
        unmanifestedCode = (err as { code?: string })?.code ?? "";
      }
      expect(unmanifestedCode).toBe("E_UNEXPECTED_MODEL_FILE");

      // 4. Single-fault 1-byte tamper on valid manifest file -> E_WEIGHT_SHA256_MISMATCH
      rmSync(path.join(validSub, "NOTICE"));
      writeFileSync(path.join(validSub, "config.json"), Buffer.from('{"ok":flse}\n'));
      let tamperCode = "";
      try {
        runCanaryProbe(validDir, {
          modelId: "Xenova/test-model",
          manifest: syntheticManifest,
        });
      } catch (err) {
        tamperCode = (err as { code?: string })?.code ?? "";
      }
      expect(tamperCode).toBe("E_WEIGHT_SHA256_MISMATCH");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});
