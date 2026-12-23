import { chmodSync, existsSync, lstatSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { withProductionEnv } from "./helpers/opencode-test-env";
import { createOpencodeTenantRoots, type OpencodeTenantRoots } from "@/server/opencode-launcher";
import {
  OPENCODE_MODEL_CONFIG_FILENAME,
  OPENCODE_MODEL_CONFIG_SCHEMA_VERSION,
  buildOpencodeModelConfig,
  computeOpencodeModelConfigDigest,
  verifyOpencodeModelConfigFile,
  writeOpencodeModelConfig,
  type OpencodeModelConfigInput,
} from "@/server/opencode-model-config";

const SYNTHETIC_PLUGIN_SHA256 = "a".repeat(64);
const SYNTHETIC_PLUGIN_PATH = "/usr/local/share/soleur/opencode-broker-plugin.mjs";

function validInput(over: Partial<OpencodeModelConfigInput> = {}): OpencodeModelConfigInput {
  return {
    routeId: "opencode-openrouter-byok",
    providerId: "openrouter",
    modelId: "openrouter/deepseek/deepseek-v4.1-flash",
    baseUrl: "https://openrouter.ai/api/v1",
    allowedHosts: ["openrouter.ai"],
    managedPlugin: {
      absolutePath: SYNTHETIC_PLUGIN_PATH,
      sha256: SYNTHETIC_PLUGIN_SHA256,
      synthetic: true,
    },
    ...over,
  };
}

describe("opencode-model-config (Stage-1 PR B W04 — non-secret atomic constrained writer)", () => {
  let base: string;
  let roots: OpencodeTenantRoots;

  beforeEach(() => {
    base = mkdtempSync(join(tmpdir(), "opencode-model-cfg-"));
    roots = createOpencodeTenantRoots(base, "tenant-synthetic-w04");
  });

  afterEach(() => {
    rmSync(base, { recursive: true, force: true });
  });

  it("writes a constrained non-secret config atomically with mode 0600, deterministic SHA-256 digest, and managed plugin integrity schema", () => {
    const written = writeOpencodeModelConfig(roots, validInput());

    expect(written.path).toBe(join(roots.configDir, OPENCODE_MODEL_CONFIG_FILENAME));
    expect(existsSync(written.path)).toBe(true);
    expect(written.config.schemaVersion).toBe(OPENCODE_MODEL_CONFIG_SCHEMA_VERSION);
    expect(written.config.routing).toEqual({
      allowFallbacks: false,
      autoRouter: false,
      discoverySubstitution: false,
      defaultModelFallback: false,
    });
    expect(written.config.savedAccounts).toBe(false);
    expect(written.config.tenantWritable).toBe(false);
    expect(written.config.managedPluginPolicy).toEqual({
      mode: "pinned-only",
      allowedPlugin: {
        absolutePath: SYNTHETIC_PLUGIN_PATH,
        sha256: SYNTHETIC_PLUGIN_SHA256,
        synthetic: true,
      },
      allowOtherPlugins: false,
      allowProjectPlugins: false,
      allowNpmProviders: false,
    });
    expect(written.configDigest).toMatch(/^[0-9a-f]{64}$/);
    expect(statSync(written.path).mode & 0o777).toBe(0o600);
    expect(readdirSync(roots.configDir)).toEqual([OPENCODE_MODEL_CONFIG_FILENAME]);

    const verified = verifyOpencodeModelConfigFile(roots, written.configDigest);
    expect(verified.ok).toBe(true);
    expect(verified.configDigest).toBe(written.configDigest);

    // Must-PASS: non-canonical key order produces identical canonical digest
    const reordered = JSON.stringify({
      tenantWritable: written.config.tenantWritable,
      savedAccounts: written.config.savedAccounts,
      schemaVersion: written.config.schemaVersion,
      routeId: written.config.routeId,
      providerId: written.config.providerId,
      modelId: written.config.modelId,
      baseUrl: written.config.baseUrl,
      routing: {
        defaultModelFallback: false,
        discoverySubstitution: false,
        autoRouter: false,
        allowFallbacks: false,
      },
      managedPluginPolicy: written.config.managedPluginPolicy,
    });
    expect(computeOpencodeModelConfigDigest(JSON.parse(reordered))).toBe(written.configDigest);
  });

  it("refuses tenant-writable mutations: allowFallbacks, model swap, shadowed duplicate keys (top-level & nested), __proto__ smuggling, non-canonical fields, invalid escapes, depth overflow, and missing file", () => {
    const written = writeOpencodeModelConfig(roots, validInput());
    const validRaw = readFileSync(written.path, "utf8");

    // Mutation 1: tenant edits allowFallbacks to true
    const tampered = JSON.parse(validRaw);
    tampered.routing.allowFallbacks = true;
    chmodSync(written.path, 0o600);
    writeFileSync(written.path, JSON.stringify(tampered));
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );

    // Mutation 2: tenant swaps model after approval
    const modelSwap = JSON.parse(validRaw);
    modelSwap.modelId = "openrouter/other/unapproved-model";
    writeFileSync(written.path, JSON.stringify(modelSwap));
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_digest_mismatch" }),
    );

    // Mutation 3a: shadowed top-level duplicate key (plain JSON.parse last-key-wins would PASS digest!)
    const shadowedTop = validRaw.replace(
      '"modelId":"openrouter/deepseek/deepseek-v4.1-flash"',
      '"modelId":"openrouter/evil/shadow","modelId":"openrouter/deepseek/deepseek-v4.1-flash"',
    );
    expect(shadowedTop).not.toBe(validRaw);
    writeFileSync(written.path, shadowedTop);
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid", message: expect.stringMatching(/duplicate JSON key/i) }),
    );

    // Mutation 3b: shadowed nested duplicate key inside routing
    const shadowedNested = validRaw.replace(
      '"allowFallbacks":false',
      '"allowFallbacks":true,"allowFallbacks":false',
    );
    writeFileSync(written.path, shadowedNested);
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid", message: expect.stringMatching(/duplicate JSON key/i) }),
    );

    // Mutation 4: __proto__ smuggling (would be invisible to Object.keys on a plain {})
    expect(validRaw.startsWith("{")).toBe(true);
    const protoSmuggled = `{"__proto__":{"polluted":true},${validRaw.slice(1)}`;
    writeFileSync(written.path, protoSmuggled);
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid", message: expect.stringMatching(/__proto__/) }),
    );

    // Mutation 5: silent re-normalization attack (uppercase providerId / whitespace around routeId / altered baseUrl spelling)
    const nonCanonical = JSON.parse(validRaw);
    nonCanonical.providerId = "OPENROUTER";
    writeFileSync(written.path, JSON.stringify(nonCanonical));
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );

    const nonCanonicalUrl = JSON.parse(validRaw);
    nonCanonicalUrl.baseUrl = "https://OPENROUTER.AI:443/api/v1";
    writeFileSync(written.path, JSON.stringify(nonCanonicalUrl));
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );

    // Mutation 6: unknown top-level field
    const extraField = { ...written.config, extraPlugins: ["evil-plugin"] };
    writeFileSync(written.path, JSON.stringify(extraField));
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );

    // Mutation 7: invalid JSON string escape throws typed error, not raw SyntaxError
    writeFileSync(written.path, '{"schemaVersion":"\\x"}');
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );

    // Mutation 8: excessive nesting depth throws typed error, not RangeError
    writeFileSync(written.path, `${'{"a":'.repeat(25)}1${"}".repeat(25)}`);
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );

    // Mutation 9: missing file throws typed error, not raw ENOENT
    rmSync(written.path);
    expect(() => verifyOpencodeModelConfigFile(roots, written.configDigest)).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );
  });

  it("rejects forbidden inputs: fixture model, empty model suffix, cross-provider prefix, unapproved host, URL query/fragment smuggling, bad plugin SHA/path, secret-shaped keys, or forbidden policy flags", () => {
    expect(() => buildOpencodeModelConfig(validInput({ modelId: "openrouter/mistral-fixture" }))).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );
    expect(() => buildOpencodeModelConfig(validInput({ modelId: "openrouter/" }))).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );
    expect(() => buildOpencodeModelConfig(validInput({ modelId: "openai/gpt-5" }))).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );
    expect(() => buildOpencodeModelConfig(validInput({ baseUrl: "https://evil.example/v1" }))).toThrowError(
      expect.objectContaining({ code: "opencode_egress_denied" }),
    );
    expect(() => buildOpencodeModelConfig(validInput({ baseUrl: "https://openrouter.ai/api/v1?api_key=decoy" }))).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );
    expect(() => buildOpencodeModelConfig(validInput({ baseUrl: "https://openrouter.ai/api/v1#token=decoy" }))).toThrowError(
      expect.objectContaining({ code: "opencode_model_config_invalid" }),
    );
    expect(() =>
      buildOpencodeModelConfig(
        validInput({
          managedPlugin: { absolutePath: "relative/plugin.mjs", sha256: SYNTHETIC_PLUGIN_SHA256, synthetic: true },
        }),
      ),
    ).toThrowError(expect.objectContaining({ code: "opencode_model_config_invalid" }));
    expect(() =>
      buildOpencodeModelConfig(
        validInput({
          managedPlugin: { absolutePath: SYNTHETIC_PLUGIN_PATH, sha256: "not-a-sha256", synthetic: true },
        }),
      ),
    ).toThrowError(expect.objectContaining({ code: "opencode_model_config_invalid" }));
    expect(() =>
      buildOpencodeModelConfig({ ...validInput(), apiKey: "decoy-forbidden-secret" } as OpencodeModelConfigInput),
    ).toThrowError(expect.objectContaining({ code: "opencode_model_config_invalid" }));
    expect(() =>
      buildOpencodeModelConfig({ ...validInput(), allowFallbacks: true } as OpencodeModelConfigInput),
    ).toThrowError(expect.objectContaining({ code: "opencode_model_config_invalid" }));
    expect(() =>
      buildOpencodeModelConfig({ ...validInput(), savedAccounts: true } as OpencodeModelConfigInput),
    ).toThrowError(expect.objectContaining({ code: "opencode_model_config_invalid" }));
  });

  it("refuses symlink at target opencode.json, symlink at configDir pointing outside tenantRoot, AND intra-tenantRoot symlink at configDir", () => {
    const outsideDir = mkdtempSync(join(tmpdir(), "opencode-outside-"));
    try {
      // Case 1: target opencode.json is a symlink
      const targetPath = join(roots.configDir, OPENCODE_MODEL_CONFIG_FILENAME);
      const outsideTarget = join(outsideDir, "escaped.json");
      symlinkSync(outsideTarget, targetPath);
      expect(() => writeOpencodeModelConfig(roots, validInput())).toThrowError(
        expect.objectContaining({ code: "opencode_model_config_containment_failed" }),
      );
      expect(existsSync(outsideTarget)).toBe(false);
      expect(lstatSync(targetPath).isSymbolicLink()).toBe(true);

      // Case 2: roots.configDir itself is a symlink pointing outside tenantRoot (lexical prefix passes; caught by lstat/realpath)
      rmSync(roots.configDir, { recursive: true, force: true });
      symlinkSync(outsideDir, roots.configDir);
      expect(() => writeOpencodeModelConfig(roots, validInput())).toThrowError(
        expect.objectContaining({ code: "opencode_model_config_containment_failed" }),
      );
      expect(() => verifyOpencodeModelConfigFile(roots, "b".repeat(64))).toThrowError(
        expect.objectContaining({ code: "opencode_model_config_containment_failed" }),
      );
      expect(existsSync(join(outsideDir, OPENCODE_MODEL_CONFIG_FILENAME))).toBe(false);

      // Case 3: roots.configDir is an intra-tenantRoot symlink pointing at roots.home
      rmSync(roots.configDir, { recursive: true, force: true });
      symlinkSync(roots.home, roots.configDir);
      expect(() => writeOpencodeModelConfig(roots, validInput())).toThrowError(
        expect.objectContaining({ code: "opencode_model_config_containment_failed" }),
      );
      expect(existsSync(join(roots.home, OPENCODE_MODEL_CONFIG_FILENAME))).toBe(false);
    } finally {
      rmSync(outsideDir, { recursive: true, force: true });
    }
  });

  it("handles rename failure atomically and gates beforeRename hook to test environments only", () => {
    const initial = writeOpencodeModelConfig(roots, validInput());
    const initialRaw = readFileSync(initial.path, "utf8");

    expect(() =>
      writeOpencodeModelConfig(roots, validInput({ routeId: "opencode-openrouter-byok-v2" }), {
        beforeRename: () => {
          throw new Error("simulated EIO before rename");
        },
      }),
    ).toThrowError(expect.objectContaining({ code: "opencode_model_config_write_failed" }));

    expect(readFileSync(initial.path, "utf8")).toBe(initialRaw);
    expect(readdirSync(roots.configDir)).toEqual([OPENCODE_MODEL_CONFIG_FILENAME]);

    // beforeRename hook refused outside test environment
    expect(() =>
      withProductionEnv(() =>
        writeOpencodeModelConfig(roots, validInput(), {
          beforeRename: () => undefined,
        }),
      ),
    ).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
  });

  it("refuses when configDir is outside tenantRoot", () => {
    const rogueDir = mkdtempSync(join(tmpdir(), "opencode-rogue-"));
    try {
      const escapedRoots: OpencodeTenantRoots = { ...roots, configDir: rogueDir };
      expect(() => writeOpencodeModelConfig(escapedRoots, validInput())).toThrowError(
        expect.objectContaining({ code: "opencode_model_config_containment_failed" }),
      );
      expect(existsSync(join(rogueDir, OPENCODE_MODEL_CONFIG_FILENAME))).toBe(false);
    } finally {
      rmSync(rogueDir, { recursive: true, force: true });
    }
  });
});
