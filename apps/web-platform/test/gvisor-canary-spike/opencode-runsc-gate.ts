/**
 * Stage 0 Gate S0-OC (Ref #9773, Ref #9842, ADR-355) — Exact-Image OpenCode v2.5.1
 * Artifact Pinning, Extraction, Native Config Generation, NDJSON Parsing, & OC-1..OC-7
 * Gate Evaluator.
 *
 * Strictly quarantined under `apps/web-platform/test/gvisor-canary-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { SYNTHETIC_OPENROUTER_DECOY_KEY } from "./mock-openai-sse";
import { computeFileSha256 } from "./runsc-pin";

/**
 * Exact production image & extracted artifact SHA-256 digests verified empirically
 * against locally cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` (2026-12-27).
 */
export const OPENCODE_EXACT_IMAGE_PIN = {
  imageRef: "ghcr.io/jikig-ai/soleur-web-platform:v0.478.7",
  imageIdSha256: "sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16",
  opencodeVersion: "2.5.1",
  opencodeBinarySha256: "68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b",
  brokerPluginSha256: "6c8483edf3736596c906ace3abcf881fe944bc2ceb5f3a8056e59d34812c7c9f",
} as const;

const SAFE_IMAGE_REF_RE = /^[a-z0-9][a-z0-9._/:@-]{2,200}$/i;

export class OpencodePinVerificationError extends Error {
  readonly artifact: string;
  readonly expected: string;
  readonly actual: string;

  constructor(artifact: string, expected: string, actual: string) {
    super(`OpenCode pin verification failed for ${artifact}: expected=${expected}, actual=${actual}`);
    this.name = "OpencodePinVerificationError";
    this.artifact = artifact;
    this.expected = expected;
    this.actual = actual;
  }
}

/**
 * Fail-closed validator preventing CLI flag injection (`--privileged`, `-v`), path
 * traversal (`..`), or shell metacharacters from ever reaching `docker create`.
 */
export function isSafeDockerImageRef(ref: string): boolean {
  if (!ref || ref.startsWith("-") || ref.includes("..")) return false;
  return SAFE_IMAGE_REF_RE.test(ref);
}

export function sha256FileHex(filePath: string): string {
  return computeFileSha256(filePath);
}

export interface ExtractedOpencodePaths {
  readonly opencodeBinPath: string;
  readonly brokerPluginPath: string;
}

export interface ExpectedOpencodeDigests {
  readonly opencodeBinarySha256: string;
  readonly brokerPluginSha256: string;
}

/**
 * Pre-exec SHA-256 verification of extracted `/usr/local/bin/opencode` and
 * `/usr/local/share/soleur/opencode-broker-plugin.mjs` before mounting into `runsc`.
 */
export function verifyExtractedOpencodeArtifacts(
  paths: ExtractedOpencodePaths,
  expected: ExpectedOpencodeDigests = {
    opencodeBinarySha256: OPENCODE_EXACT_IMAGE_PIN.opencodeBinarySha256,
    brokerPluginSha256: OPENCODE_EXACT_IMAGE_PIN.brokerPluginSha256,
  },
): { readonly opencodeBinarySha256: string; readonly brokerPluginSha256: string } {
  const actualBin = sha256FileHex(paths.opencodeBinPath);
  if (actualBin !== expected.opencodeBinarySha256) {
    throw new OpencodePinVerificationError(
      paths.opencodeBinPath,
      expected.opencodeBinarySha256,
      actualBin,
    );
  }
  const actualPlugin = sha256FileHex(paths.brokerPluginPath);
  if (actualPlugin !== expected.brokerPluginSha256) {
    throw new OpencodePinVerificationError(
      paths.brokerPluginPath,
      expected.brokerPluginSha256,
      actualPlugin,
    );
  }
  return {
    opencodeBinarySha256: actualBin,
    brokerPluginSha256: actualPlugin,
  };
}

export interface ExtractedImageLayout {
  readonly imageRef: string;
  readonly imageIdSha256: string;
  readonly usrLocalDir: string;
  readonly etcClaudeCodeDir: string;
  readonly opencodeBinPath: string;
  readonly brokerPluginPath: string;
  readonly brokerPluginShaPath: string;
  readonly opencodeBinarySha256: string;
  readonly brokerPluginSha256: string;
}

/**
 * Extracts only the four pinned production artifacts from the cached image via
 * ephemeral `docker create` -> `docker cp` -> `docker rm -f` (always removed in `finally`),
 * laying them out so `usrLocalDir` binds read-only onto `/usr/local` and `etcClaudeCodeDir`
 * binds read-only onto `/etc/claude-code` inside `runsc`.
 */
export function extractExactImageOpencodeArtifacts(
  extractRootDir: string,
  imageRef: string = OPENCODE_EXACT_IMAGE_PIN.imageRef,
): ExtractedImageLayout {
  if (!isSafeDockerImageRef(imageRef)) {
    throw new Error(`Refusing unsafe Docker image ref: ${imageRef}`);
  }

  const imageIdSha256 = execFileSync(
    "docker",
    ["image", "inspect", "--format", "{{.Id}}", imageRef],
    { encoding: "utf8", timeout: 15_000 },
  ).trim();
  if (imageIdSha256 !== OPENCODE_EXACT_IMAGE_PIN.imageIdSha256) {
    throw new OpencodePinVerificationError(
      imageRef,
      OPENCODE_EXACT_IMAGE_PIN.imageIdSha256,
      imageIdSha256,
    );
  }

  const usrLocalDir = path.join(extractRootDir, "usr-local");
  const usrLocalBinDir = path.join(usrLocalDir, "bin");
  const usrLocalShareDir = path.join(usrLocalDir, "share", "soleur");
  const etcClaudeCodeDir = path.join(extractRootDir, "etc-claude-code");

  fs.mkdirSync(usrLocalBinDir, { recursive: true });
  fs.mkdirSync(usrLocalShareDir, { recursive: true });
  fs.mkdirSync(etcClaudeCodeDir, { recursive: true });

  // Pass the verified immutable imageIdSha256 (not mutable imageRef) to close tag-repointing TOCTOU.
  const containerId = execFileSync("docker", ["create", imageIdSha256], {
    encoding: "utf8",
    timeout: 30_000,
  }).trim();
  if (!/^[a-f0-9]{12,64}$/i.test(containerId)) {
    throw new Error(`Unexpected docker create container id: ${containerId}`);
  }

  try {
    const copies: readonly [string, string][] = [
      ["/usr/local/bin/opencode", path.join(usrLocalBinDir, "opencode")],
      [
        "/usr/local/share/soleur/opencode-broker-plugin.mjs",
        path.join(usrLocalShareDir, "opencode-broker-plugin.mjs"),
      ],
      [
        "/usr/local/share/soleur/opencode-broker-plugin.sha256",
        path.join(usrLocalShareDir, "opencode-broker-plugin.sha256"),
      ],
      [
        "/etc/claude-code/managed-settings.json",
        path.join(etcClaudeCodeDir, "managed-settings.json"),
      ],
    ];
    for (const [srcInImage, destOnHost] of copies) {
      execFileSync("docker", ["cp", `${containerId}:${srcInImage}`, destOnHost], {
        stdio: "pipe",
        timeout: 60_000,
      });
    }
  } finally {
    try {
      execFileSync("docker", ["rm", "-f", containerId], {
        stdio: "pipe",
        timeout: 15_000,
      });
    } catch (err) {
      process.stderr.write(
        `[S0-OC] warning: failed to remove ephemeral container ${containerId}: ${String(err)}\n`,
      );
    }
  }

  const opencodeBinPath = path.join(usrLocalBinDir, "opencode");
  const brokerPluginPath = path.join(usrLocalShareDir, "opencode-broker-plugin.mjs");
  const brokerPluginShaPath = path.join(usrLocalShareDir, "opencode-broker-plugin.sha256");
  fs.chmodSync(opencodeBinPath, 0o755);

  const verified = verifyExtractedOpencodeArtifacts({
    opencodeBinPath,
    brokerPluginPath,
  });

  return {
    imageRef,
    imageIdSha256,
    usrLocalDir,
    etcClaudeCodeDir,
    opencodeBinPath,
    brokerPluginPath,
    brokerPluginShaPath,
    opencodeBinarySha256: verified.opencodeBinarySha256,
    brokerPluginSha256: verified.brokerPluginSha256,
  };
}

/**
 * Generates native OpenCode v2.5.1 `opencode.json` pointing `@ai-sdk/openai-compatible`
 * at the local synthetic `127.0.0.1` mock server using only the decoy Bearer key.
 */
export function buildSyntheticOpencodeConfigJson(mockBaseUrl: string): string {
  const normalizedBase = mockBaseUrl.replace(/\/+$/, "");
  const config = {
    $schema: "https://opencode.ai/config.json",
    model: "soleur-local-mock/mistralai/mistral-5-flash",
    small_model: "soleur-local-mock/mistralai/mistral-5-flash",
    provider: {
      "soleur-local-mock": {
        npm: "@ai-sdk/openai-compatible",
        name: "Soleur Local S0-OC Synthetic Mock",
        options: {
          baseURL: `${normalizedBase}/v1`,
          apiKey: SYNTHETIC_OPENROUTER_DECOY_KEY,
        },
        models: {
          "mistralai/mistral-5-flash": {
            name: "Mistral 5 Flash Synthetic Mock",
          },
        },
      },
    },
  };
  return `${JSON.stringify(config, null, 2)}\n`;
}

export interface ParsedOpencodeNdjson {
  readonly eventCount: number;
  readonly hasStepStart: boolean;
  readonly hasStepFinish: boolean;
  readonly toolNames: readonly string[];
  readonly combinedText: string;
}

/**
 * Parses `opencode run --standalone --format json` NDJSON output lines.
 */
export function parseOpencodeNdjsonStream(rawStdout: string): ParsedOpencodeNdjson {
  let eventCount = 0;
  let hasStepStart = false;
  let hasStepFinish = false;
  const toolNames: string[] = [];
  const textParts: string[] = [];

  for (const rawLine of rawStdout.split("\n")) {
    const line = rawLine.trim();
    if (!line.startsWith("{")) continue;
    let parsedRaw: unknown;
    try {
      parsedRaw = JSON.parse(line);
    } catch {
      continue;
    }
    if (!parsedRaw || typeof parsedRaw !== "object" || Array.isArray(parsedRaw)) {
      continue;
    }
    const parsed = parsedRaw as Record<string, unknown>;
    const type = parsed.type;
    if (typeof type !== "string") continue;
    eventCount += 1;
    if (type === "step_start") hasStepStart = true;
    if (type === "step_finish") hasStepFinish = true;
    const rawPart = parsed.part;
    const part =
      rawPart && typeof rawPart === "object" && !Array.isArray(rawPart)
        ? (rawPart as Record<string, unknown>)
        : undefined;
    if (type === "text" && part && typeof part.text === "string") {
      textParts.push(part.text);
    }
    if (type === "tool_use" && part && typeof part.tool === "string") {
      toolNames.push(part.tool);
    }
  }

  return {
    eventCount,
    hasStepStart,
    hasStepFinish,
    toolNames,
    combinedText: textParts.join(""),
  };
}

/**
 * Builds the Node ESM script executed inside `runsc --network=none` for `OC-5`:
 * verifies `/usr/local/share/soleur/opencode-broker-plugin.sha256`, dynamically imports
 * `/usr/local/share/soleur/opencode-broker-plugin.mjs`, and runs all 8 positive and
 * fail-closed hook assertions on `createOpencodeBrokerPlugin`.
 */
export function buildBrokerPluginInSandboxProbeScript(): string {
  return `
const fs = await import("node:fs");
const crypto = await import("node:crypto");

const pluginPath = "/usr/local/share/soleur/opencode-broker-plugin.mjs";
const shaPath = "/usr/local/share/soleur/opencode-broker-plugin.sha256";

const rawBytes = fs.readFileSync(pluginPath);
const actualSha = crypto.createHash("sha256").update(rawBytes).digest("hex");
const expectedShaLine = fs.readFileSync(shaPath, "utf8").trim().split(/\\s+/)[0];
const shaMatches = actualSha === expectedShaLine && actualSha === "${OPENCODE_EXACT_IMAGE_PIN.brokerPluginSha256}";

const mod = await import("file://" + pluginPath);
const esmImportSucceeded = typeof mod.createOpencodeBrokerPlugin === "function";

const results = [];
const check = async (name, fn) => {
  try {
    const ok = Boolean(await fn());
    results.push({ name, ok });
  } catch (err) {
    results.push({ name, ok: false, error: String(err) });
  }
};

if (esmImportSucceeded) {
  let forwardedCount = 0;
  const brokerPlaceholder = ["soleur", "broker", "placeholder", "v1"].join("-");
  const blockedTestToken = ["sk", "or", "v1", "should", "be", "blocked"].join("-");
  const plugin = mod.createOpencodeBrokerPlugin({
    pinnedProviderId: "soleur-openrouter",
    pinnedModelId: "mistralai/mistral-5-flash",
    pinnedBaseUrl: "http://127.0.0.1:43210/api/v1",
    forwardToBroker: async () => {
      forwardedCount += 1;
      return { status: 200 };
    },
  });
  const h = plugin.hooks;

  await check("model_request_valid_allows", () => {
    h["session.model.request"]({
      providerId: "soleur-openrouter",
      modelId: "mistralai/mistral-5-flash",
      baseUrl: "http://127.0.0.1:43210/api/v1",
      apiKey: brokerPlaceholder,
      transport: "http",
    });
    return true;
  });

  await check("model_request_wrong_provider_rejects", () => {
    try {
      h["session.model.request"]({
        providerId: "anthropic",
        modelId: "mistralai/mistral-5-flash",
        baseUrl: "http://127.0.0.1:43210/api/v1",
        apiKey: brokerPlaceholder,
        transport: "http",
      });
      return false;
    } catch (e) {
      return e && e.code === "provider_substitution_denied";
    }
  });

  await check("model_request_wrong_model_rejects", () => {
    try {
      h["session.model.request"]({
        providerId: "soleur-openrouter",
        modelId: "openai/gpt-4o",
        baseUrl: "http://127.0.0.1:43210/api/v1",
        apiKey: brokerPlaceholder,
        transport: "http",
      });
      return false;
    } catch (e) {
      return e && e.code === "model_substitution_denied";
    }
  });

  await check("model_request_wrong_baseurl_rejects", () => {
    try {
      h["session.model.request"]({
        providerId: "soleur-openrouter",
        modelId: "mistralai/mistral-5-flash",
        baseUrl: "https://openrouter.ai/api/v1",
        apiKey: brokerPlaceholder,
        transport: "http",
      });
      return false;
    } catch (e) {
      return e && e.code === "baseurl_substitution_denied";
    }
  });

  await check("model_request_websocket_rejects", () => {
    try {
      h["session.model.request"]({
        providerId: "soleur-openrouter",
        modelId: "mistralai/mistral-5-flash",
        baseUrl: "http://127.0.0.1:43210/api/v1",
        apiKey: brokerPlaceholder,
        transport: "websocket",
      });
      return false;
    } catch (e) {
      return e && e.code === "websocket_transport_denied";
    }
  });

  await check("model_request_real_key_rejects", () => {
    try {
      h["session.model.request"]({
        providerId: "soleur-openrouter",
        modelId: "mistralai/mistral-5-flash",
        baseUrl: "http://127.0.0.1:43210/api/v1",
        apiKey: blockedTestToken,
        transport: "http",
      });
      return false;
    } catch (e) {
      return e && e.code === "non_placeholder_key_denied";
    }
  });

  await check("http_request_post_completions_allows_and_get_query_deny", async () => {
    const allowedEv = {
      method: "POST",
      url: "http://127.0.0.1:43210/api/v1/chat/completions",
    };
    await h["session.http.request"](allowedEv);
    let getDenied = false;
    try {
      await h["session.http.request"]({
        method: "GET",
        url: "http://127.0.0.1:43210/api/v1/chat/completions",
      });
    } catch (e) {
      getDenied = Boolean(e && e.code === "egress_path_denied");
    }
    let queryDenied = false;
    try {
      await h["session.http.request"]({
        method: "POST",
        url: "http://127.0.0.1:43210/api/v1/chat/completions?foo=bar",
      });
    } catch (e) {
      queryDenied = Boolean(e && e.code === "egress_path_denied");
    }
    return Boolean(forwardedCount === 1 && allowedEv.response && allowedEv.response.status === 200 && getDenied && queryDenied);
  });

  await check("retry_hook_forbids_retry", () => {
    const out = h["session.retry"]({ attempt: 1, statusCode: 503 });
    return Boolean(out && out.decision && out.decision.retry === false);
  });
}

process.stdout.write(JSON.stringify({
  shaMatches,
  actualSha,
  expectedShaLine,
  esmImportSucceeded,
  hooksPassedCount: results.filter((r) => r.ok).length,
  hooksTotalCount: results.length,
  results,
}) + "\\n");
`.trim();
}

export interface OpencodeGateMeasuredInputs {
  readonly oc1SupplyChain: {
    readonly runscSha256Verified: boolean;
    readonly imageDigestVerified: boolean;
    readonly opencodeBinarySha256Verified: boolean;
    readonly brokerPluginSha256Verified: boolean;
    readonly ociDevicesStripped: boolean;
    readonly blockStorageVerified: boolean;
  };
  readonly oc2CliStartup: {
    readonly bareColdStartP95Ms: number;
    readonly runscColdStartP95Ms: number;
    readonly sampleCount: number;
    readonly versionMatched: boolean;
    readonly standaloneFlagConfirmed: boolean;
    readonly debugPathsSucceeded: boolean;
    readonly isGvisorKernel: boolean;
    readonly sigabrtCount: number;
    readonly unhandledEnosysCount: number;
  };
  readonly oc3StreamingSqlite: {
    readonly turnCount: number;
    readonly turnsSucceeded: number;
    readonly ndjsonEventsParsed: boolean;
    readonly sentinelMatched: boolean;
    readonly sqliteDbCreated: boolean;
    readonly sqliteDbBytes: number;
    readonly sqliteErrorsCount: number;
    readonly unhandledEnosysCount: number;
    readonly bareStreamTurnP95Ms: number;
    readonly runscStreamTurnP95Ms: number;
  };
  readonly oc4ShellToolRoundtrip: {
    readonly turnCount: number;
    readonly turnsSucceeded: number;
    readonly workspaceFileVerified: boolean;
    readonly gvisorKernelInToolResult: boolean;
    readonly bareRoundtripP95Ms: number;
    readonly runscRoundtripP95Ms: number;
    readonly unhandledEnosysCount: number;
  };
  readonly oc5BrokerPlugin: {
    readonly sha256MatchesInsideRunsc: boolean;
    readonly esmImportSucceeded: boolean;
    readonly hooksPassedCount: number;
    readonly hooksTotalCount: number;
    readonly unhandledEnosysCount: number;
  };
  readonly oc6MemoryAndIsolation: {
    readonly barePeakMemMiB: number;
    readonly runscPeakMemMiB: number;
    readonly runscSteadyMemMiB: number;
    readonly concurrency: number;
    readonly concurrentCompleted: number;
    readonly concurrentCrashes: number;
    readonly crossSandboxLeaks: number;
    readonly cuseOpenBlocked: boolean;
    readonly mknodBlocked: boolean;
    readonly forbiddenDevEntriesCount: number;
  };
  readonly oc7AmendmentIntegrity: {
    readonly historicalS1aFailPreserved: boolean;
    readonly amendedS1aPassesAllTen: boolean;
    readonly directfsFalseIneligible: boolean;
  };
}

export interface OpencodeGateCriterionResult {
  readonly id: string;
  readonly passed: boolean;
  readonly flipsSubstrateOnFail: boolean;
  readonly summary: string;
}

export interface OpencodeGateVerdict {
  readonly overallPassed: boolean;
  readonly flipToKataVirtioBlk: boolean;
  readonly criteria: readonly OpencodeGateCriterionResult[];
}

/**
 * Evaluates raw `S0-OC` (`OC-1..OC-7`) measurements against the pre-run criteria locked
 * in `ADR-355` (CTO Rulings R1 & R2, 2026-12-27).
 */
export function evaluateOpencodeRunscGate(m: OpencodeGateMeasuredInputs): OpencodeGateVerdict {
  const criteria: OpencodeGateCriterionResult[] = [];

  const oc1Pass =
    m.oc1SupplyChain.runscSha256Verified &&
    m.oc1SupplyChain.imageDigestVerified &&
    m.oc1SupplyChain.opencodeBinarySha256Verified &&
    m.oc1SupplyChain.brokerPluginSha256Verified &&
    m.oc1SupplyChain.ociDevicesStripped &&
    m.oc1SupplyChain.blockStorageVerified;
  criteria.push({
    id: "OC-1",
    passed: oc1Pass,
    flipsSubstrateOnFail: false,
    summary: `runscSha=${m.oc1SupplyChain.runscSha256Verified}, imageDigest=${m.oc1SupplyChain.imageDigestVerified}, opencodeSha=${m.oc1SupplyChain.opencodeBinarySha256Verified}, pluginSha=${m.oc1SupplyChain.brokerPluginSha256Verified}, ociClean=${m.oc1SupplyChain.ociDevicesStripped}, blockFs=${m.oc1SupplyChain.blockStorageVerified}`,
  });

  const oc2ColdFinite =
    Number.isFinite(m.oc2CliStartup.bareColdStartP95Ms) &&
    Number.isFinite(m.oc2CliStartup.runscColdStartP95Ms) &&
    m.oc2CliStartup.bareColdStartP95Ms > 0 &&
    m.oc2CliStartup.runscColdStartP95Ms > 0;
  const oc2Pass =
    oc2ColdFinite &&
    m.oc2CliStartup.sampleCount >= 5 &&
    m.oc2CliStartup.versionMatched &&
    m.oc2CliStartup.standaloneFlagConfirmed &&
    m.oc2CliStartup.debugPathsSucceeded &&
    m.oc2CliStartup.isGvisorKernel &&
    m.oc2CliStartup.sigabrtCount === 0 &&
    m.oc2CliStartup.unhandledEnosysCount === 0 &&
    m.oc2CliStartup.runscColdStartP95Ms <= 1500;
  criteria.push({
    id: "OC-2",
    passed: oc2Pass,
    flipsSubstrateOnFail: true,
    summary: `N=${m.oc2CliStartup.sampleCount}, p95=${m.oc2CliStartup.runscColdStartP95Ms.toFixed(1)}ms (<=1500ms, bare=${m.oc2CliStartup.bareColdStartP95Ms.toFixed(1)}ms), ver=${m.oc2CliStartup.versionMatched}, gvisor=${m.oc2CliStartup.isGvisorKernel}, sigabrt=${m.oc2CliStartup.sigabrtCount}, enosys=${m.oc2CliStartup.unhandledEnosysCount}`,
  });

  const oc3Pass =
    m.oc3StreamingSqlite.turnCount >= 3 &&
    m.oc3StreamingSqlite.turnsSucceeded === m.oc3StreamingSqlite.turnCount &&
    m.oc3StreamingSqlite.ndjsonEventsParsed &&
    m.oc3StreamingSqlite.sentinelMatched &&
    m.oc3StreamingSqlite.sqliteDbCreated &&
    m.oc3StreamingSqlite.sqliteDbBytes > 0 &&
    m.oc3StreamingSqlite.sqliteErrorsCount === 0 &&
    m.oc3StreamingSqlite.unhandledEnosysCount === 0;
  criteria.push({
    id: "OC-3",
    passed: oc3Pass,
    flipsSubstrateOnFail: true,
    summary: `turns=${m.oc3StreamingSqlite.turnsSucceeded}/${m.oc3StreamingSqlite.turnCount}, ndjson=${m.oc3StreamingSqlite.ndjsonEventsParsed}, sentinel=${m.oc3StreamingSqlite.sentinelMatched}, sqlite=${m.oc3StreamingSqlite.sqliteDbBytes}B, sqliteErrs=${m.oc3StreamingSqlite.sqliteErrorsCount}, enosys=${m.oc3StreamingSqlite.unhandledEnosysCount}`,
  });

  const oc4LatencyFinite =
    Number.isFinite(m.oc4ShellToolRoundtrip.bareRoundtripP95Ms) &&
    Number.isFinite(m.oc4ShellToolRoundtrip.runscRoundtripP95Ms) &&
    m.oc4ShellToolRoundtrip.bareRoundtripP95Ms > 0 &&
    m.oc4ShellToolRoundtrip.runscRoundtripP95Ms > 0;
  const toolDeltaMs = oc4LatencyFinite
    ? m.oc4ShellToolRoundtrip.runscRoundtripP95Ms - m.oc4ShellToolRoundtrip.bareRoundtripP95Ms
    : Number.POSITIVE_INFINITY;
  const oc4LatencyOk =
    oc4LatencyFinite &&
    (m.oc4ShellToolRoundtrip.runscRoundtripP95Ms <= 2000 || toolDeltaMs <= 250);
  const oc4Pass =
    m.oc4ShellToolRoundtrip.turnCount >= 3 &&
    m.oc4ShellToolRoundtrip.turnsSucceeded === m.oc4ShellToolRoundtrip.turnCount &&
    m.oc4ShellToolRoundtrip.workspaceFileVerified &&
    m.oc4ShellToolRoundtrip.gvisorKernelInToolResult &&
    m.oc4ShellToolRoundtrip.unhandledEnosysCount === 0 &&
    oc4LatencyOk;
  criteria.push({
    id: "OC-4",
    passed: oc4Pass,
    flipsSubstrateOnFail: true,
    summary: `turns=${m.oc4ShellToolRoundtrip.turnsSucceeded}/${m.oc4ShellToolRoundtrip.turnCount}, wsFile=${m.oc4ShellToolRoundtrip.workspaceFileVerified}, gvisorTool=${m.oc4ShellToolRoundtrip.gvisorKernelInToolResult}, p95=${m.oc4ShellToolRoundtrip.runscRoundtripP95Ms.toFixed(1)}ms (bare=${m.oc4ShellToolRoundtrip.bareRoundtripP95Ms.toFixed(1)}ms, delta=${toolDeltaMs.toFixed(1)}ms), enosys=${m.oc4ShellToolRoundtrip.unhandledEnosysCount}`,
  });

  const oc5Pass =
    m.oc5BrokerPlugin.sha256MatchesInsideRunsc &&
    m.oc5BrokerPlugin.esmImportSucceeded &&
    m.oc5BrokerPlugin.hooksTotalCount >= 8 &&
    m.oc5BrokerPlugin.hooksPassedCount === m.oc5BrokerPlugin.hooksTotalCount &&
    m.oc5BrokerPlugin.unhandledEnosysCount === 0;
  criteria.push({
    id: "OC-5",
    passed: oc5Pass,
    flipsSubstrateOnFail: true,
    summary: `sha=${m.oc5BrokerPlugin.sha256MatchesInsideRunsc}, esm=${m.oc5BrokerPlugin.esmImportSucceeded}, hooks=${m.oc5BrokerPlugin.hooksPassedCount}/${m.oc5BrokerPlugin.hooksTotalCount}, enosys=${m.oc5BrokerPlugin.unhandledEnosysCount}`,
  });

  const oc6MemFinite =
    Number.isFinite(m.oc6MemoryAndIsolation.barePeakMemMiB) &&
    Number.isFinite(m.oc6MemoryAndIsolation.runscPeakMemMiB) &&
    Number.isFinite(m.oc6MemoryAndIsolation.runscSteadyMemMiB) &&
    m.oc6MemoryAndIsolation.barePeakMemMiB > 0 &&
    m.oc6MemoryAndIsolation.runscPeakMemMiB > 0 &&
    m.oc6MemoryAndIsolation.runscSteadyMemMiB >= 0;
  const peakIncMiB = oc6MemFinite
    ? Math.max(0, m.oc6MemoryAndIsolation.runscPeakMemMiB - m.oc6MemoryAndIsolation.barePeakMemMiB)
    : Number.POSITIVE_INFINITY;
  const oc6Pass =
    oc6MemFinite &&
    m.oc6MemoryAndIsolation.runscPeakMemMiB <= 512 &&
    peakIncMiB <= 256 &&
    m.oc6MemoryAndIsolation.concurrency >= 2 &&
    m.oc6MemoryAndIsolation.concurrentCompleted === m.oc6MemoryAndIsolation.concurrency &&
    m.oc6MemoryAndIsolation.concurrentCrashes === 0 &&
    m.oc6MemoryAndIsolation.crossSandboxLeaks === 0 &&
    m.oc6MemoryAndIsolation.cuseOpenBlocked &&
    m.oc6MemoryAndIsolation.mknodBlocked &&
    m.oc6MemoryAndIsolation.forbiddenDevEntriesCount === 0;
  criteria.push({
    id: "OC-6",
    passed: oc6Pass,
    flipsSubstrateOnFail: false,
    summary: `peak=${m.oc6MemoryAndIsolation.runscPeakMemMiB.toFixed(1)}MiB (<=512, inc=+${peakIncMiB.toFixed(1)}MiB <=256, steady=${m.oc6MemoryAndIsolation.runscSteadyMemMiB.toFixed(1)}MiB), conc=${m.oc6MemoryAndIsolation.concurrentCompleted}/${m.oc6MemoryAndIsolation.concurrency}, leaks=${m.oc6MemoryAndIsolation.crossSandboxLeaks}, cuseBlocked=${m.oc6MemoryAndIsolation.cuseOpenBlocked}, mknodBlocked=${m.oc6MemoryAndIsolation.mknodBlocked}`,
  });

  const oc7Pass =
    m.oc7AmendmentIntegrity.historicalS1aFailPreserved &&
    m.oc7AmendmentIntegrity.amendedS1aPassesAllTen &&
    m.oc7AmendmentIntegrity.directfsFalseIneligible;
  criteria.push({
    id: "OC-7",
    passed: oc7Pass,
    flipsSubstrateOnFail: false,
    summary: `histFail=${m.oc7AmendmentIntegrity.historicalS1aFailPreserved}, amendedPass=${m.oc7AmendmentIntegrity.amendedS1aPassesAllTen}, goferIneligible=${m.oc7AmendmentIntegrity.directfsFalseIneligible}`,
  });

  const overallPassed = criteria.every((c) => c.passed);
  const flipToKataVirtioBlk = criteria.some((c) => c.flipsSubstrateOnFail && !c.passed);

  return {
    overallPassed,
    flipToKataVirtioBlk,
    criteria,
  };
}
