/**
 * Stage 0 Gate S0-OC (Ref #9773, Ref #9842, ADR-355) — Guard 3 & Always-On Offline
 * Unit Suite for Exact-Image OpenCode v2.5.1-in-`runsc` Verification Gate & Synthetic
 * OpenAI-Compatible SSE Mock Server.
 *
 * Always-on, 100% offline (< 5 s), zero Docker/`runsc`/network dependency, zero
 * production imports.
 */
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  MAX_MOCK_OPENAI_BODY_BYTES,
  startMockOpenAiSseServer,
  SYNTHETIC_OPENROUTER_DECOY_KEY,
} from "./mock-openai-sse";
import {
  buildBrokerPluginInSandboxProbeScript,
  buildSyntheticOpencodeConfigJson,
  evaluateOpencodeRunscGate,
  isSafeDockerImageRef,
  OPENCODE_EXACT_IMAGE_PIN,
  OpencodePinVerificationError,
  parseOpencodeNdjsonStream,
  verifyExtractedOpencodeArtifacts,
  type OpencodeGateMeasuredInputs,
} from "./opencode-runsc-gate";

function makePassingGateInputs(): OpencodeGateMeasuredInputs {
  return {
    oc1SupplyChain: {
      runscSha256Verified: true,
      imageDigestVerified: true,
      opencodeBinarySha256Verified: true,
      brokerPluginSha256Verified: true,
      ociDevicesStripped: true,
      blockStorageVerified: true,
    },
    oc2CliStartup: {
      bareColdStartP95Ms: 95,
      runscColdStartP95Ms: 310,
      sampleCount: 5,
      versionMatched: true,
      standaloneFlagConfirmed: true,
      debugPathsSucceeded: true,
      isGvisorKernel: true,
      sigabrtCount: 0,
      unhandledEnosysCount: 0,
    },
    oc3StreamingSqlite: {
      turnCount: 3,
      turnsSucceeded: 3,
      ndjsonEventsParsed: true,
      sentinelMatched: true,
      sqliteDbCreated: true,
      sqliteDbBytes: 65536,
      sqliteErrorsCount: 0,
      unhandledEnosysCount: 0,
      bareStreamTurnP95Ms: 420,
      runscStreamTurnP95Ms: 780,
    },
    oc4ShellToolRoundtrip: {
      turnCount: 3,
      turnsSucceeded: 3,
      workspaceFileVerified: true,
      gvisorKernelInToolResult: true,
      bareRoundtripP95Ms: 510,
      runscRoundtripP95Ms: 690,
      unhandledEnosysCount: 0,
    },
    oc5BrokerPlugin: {
      sha256MatchesInsideRunsc: true,
      esmImportSucceeded: true,
      hooksPassedCount: 8,
      hooksTotalCount: 8,
      unhandledEnosysCount: 0,
    },
    oc6MemoryAndIsolation: {
      barePeakMemMiB: 165,
      runscPeakMemMiB: 240,
      runscSteadyMemMiB: 210,
      concurrency: 2,
      concurrentCompleted: 2,
      concurrentCrashes: 0,
      crossSandboxLeaks: 0,
      cuseOpenBlocked: true,
      mknodBlocked: true,
      forbiddenDevEntriesCount: 0,
    },
    oc7AmendmentIntegrity: {
      historicalS1aFailPreserved: true,
      amendedS1aPassesAllTen: true,
      directfsFalseIneligible: true,
    },
  };
}

describe("Guard 3: synthetic OpenAI-compatible SSE mock server (mock-openai-sse.ts)", () => {
  it("Mutation 2 (RED): rejects non-decoy Bearer tokens (403), non-allowlisted paths (404), and >1 MiB bodies (413)", async () => {
    const srv = await startMockOpenAiSseServer({ deltaCount: 3, deltaIntervalMs: 1 });
    try {
      const badAuth = await fetch(`${srv.baseUrl}/v1/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: "Bearer sk-or-v1-live-secret-should-reject",
        },
        body: JSON.stringify({ model: "mistralai/mistral-5-flash", messages: [] }),
      });
      expect(badAuth.status).toBe(403);

      const badPath = await fetch(`${srv.baseUrl}/v1/models`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
        },
        body: JSON.stringify({ model: "mistralai/mistral-5-flash", messages: [] }),
      });
      expect(badPath.status).toBe(404);

      const badMethod = await fetch(`${srv.baseUrl}/v1/chat/completions`, {
        method: "GET",
        headers: { authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}` },
      });
      expect(badMethod.status).toBe(404);

      const nonObjectJson = await fetch(`${srv.baseUrl}/v1/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
        },
        body: "null",
      });
      expect(nonObjectJson.status).toBe(400);

      const oversized = "x".repeat(MAX_MOCK_OPENAI_BODY_BYTES + 128);
      const tooBig = await fetch(`${srv.baseUrl}/v1/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
        },
        body: oversized,
      });
      expect(tooBig.status).toBe(413);
    } finally {
      await srv.close();
    }
  });

  it("Mutation 4 (PASS): discriminates title request (tools=[]) vs agent streaming & shell tool_calls round-trip on /api/v1/chat/completions", async () => {
    const srv = await startMockOpenAiSseServer({
      deltaCount: 4,
      deltaIntervalMs: 1,
      toolCommand: "uname -r",
    });
    try {
      // 1. Title request (tools=[]) returns short non-tool stop sequence without touching delta metrics
      const titleRes = await fetch(`${srv.baseUrl}/api/v1/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
        },
        body: JSON.stringify({
          model: "mistralai/mistral-5-flash",
          stream: true,
          tools: [],
          messages: [{ role: "user", content: "Generate a short title" }],
        }),
      });
      expect(titleRes.status).toBe(200);
      const titleBody = await titleRes.text();
      expect(titleBody).toContain("data: [DONE]");
      expect(srv.getTitleRequestCount()).toBe(1);
      expect(srv.getEmissions().length).toBe(0);

      // 2. Streaming delta agent turn (tools includes shell)
      const streamRes = await fetch(`${srv.baseUrl}/v1/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
        },
        body: JSON.stringify({
          model: "mistralai/mistral-5-flash",
          stream: true,
          tools: [{ type: "function", function: { name: "shell" } }],
          messages: [{ role: "user", content: "Stream synthetic deltas" }],
        }),
      });
      expect(streamRes.status).toBe(200);
      const streamBody = await streamRes.text();
      expect(streamBody).toContain("OC_STREAM_DONE");
      expect(streamBody).toContain("data: [DONE]");
      expect(srv.getEmissions().length).toBe(4);

      // 3. Tool round-trip mode: turn 1 emits `shell` tool_calls, turn 2 accepts role: "tool"
      srv.setMode("tool_roundtrip", { toolCommand: "echo OPENCODE_RUNSC_TOOL_OK:gvisor" });
      const turn1 = await fetch(`${srv.baseUrl}/v1/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
        },
        body: JSON.stringify({
          model: "mistralai/mistral-5-flash",
          stream: true,
          tools: [{ type: "function", function: { name: "shell" } }],
          messages: [{ role: "user", content: "Run shell probe" }],
        }),
      });
      expect(turn1.status).toBe(200);
      const turn1Body = await turn1.text();
      expect(turn1Body).toContain('"name":"shell"');
      expect(turn1Body).toContain('"finish_reason":"tool_calls"');

      const turn2 = await fetch(`${srv.baseUrl}/v1/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
        },
        body: JSON.stringify({
          model: "mistralai/mistral-5-flash",
          stream: true,
          tools: [{ type: "function", function: { name: "shell" } }],
          messages: [
            { role: "user", content: "Run shell probe" },
            { role: "assistant", content: null },
            { role: "tool", tool_call_id: "call_oc_1", content: "OPENCODE_RUNSC_TOOL_OK:4.19.0-gvisor" },
          ],
        }),
      });
      expect(turn2.status).toBe(200);
      const turn2Body = await turn2.text();
      expect(turn2Body).toContain("OC_TOOL_TURN_COMPLETE");
      const rts = srv.getToolRoundtrips();
      expect(rts.length).toBe(1);
      expect(rts[0].toolResultReceivedAtMs).not.toBeNull();
      expect(rts[0].toolResultSnippet).toContain("4.19.0-gvisor");
    } finally {
      await srv.close();
    }
  });

  it("closes promptly (< 500 ms) even with an in-flight paced SSE stream", async () => {
    const srv = await startMockOpenAiSseServer({ deltaCount: 50, deltaIntervalMs: 250 });
    const ac = new AbortController();
    const pending = fetch(`${srv.baseUrl}/v1/chat/completions`, {
      method: "POST",
      signal: ac.signal,
      headers: {
        "content-type": "application/json",
        authorization: `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`,
      },
      body: JSON.stringify({
        model: "mistralai/mistral-5-flash",
        stream: true,
        tools: [{ type: "function", function: { name: "shell" } }],
        messages: [{ role: "user", content: "Slow stream" }],
      }),
    }).catch(() => undefined);

    // Poll deterministically until emission 0 has been written so close() cancels an active timer
    const deadline = Date.now() + 2000;
    while (srv.getEmissions().length < 1 && Date.now() < deadline) {
      await new Promise((r) => setTimeout(r, 5));
    }
    expect(srv.getEmissions().length).toBeGreaterThanOrEqual(1);
    const t0 = Date.now();
    await srv.close();
    const closeMs = Date.now() - t0;
    ac.abort();
    await pending;
    expect(closeMs).toBeLessThan(500);
  });
});

describe("Guard 3: exact-image pin verification, NDJSON parser, & OC-1..OC-7 evaluator", () => {
  it("Mutation 1 (RED/PASS): rejects unsafe Docker image refs and rejects 1-byte tampered artifacts pre-exec", () => {
    expect(isSafeDockerImageRef(OPENCODE_EXACT_IMAGE_PIN.imageRef)).toBe(true);
    expect(isSafeDockerImageRef("--privileged")).toBe(false);
    expect(isSafeDockerImageRef("-v")).toBe(false);
    expect(isSafeDockerImageRef("../evil:latest")).toBe(false);
    expect(isSafeDockerImageRef("ghcr.io/foo/../bar:latest")).toBe(false);
    expect(isSafeDockerImageRef("ghcr.io/foo/bar;rm -rf /")).toBe(false);

    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s0-oc-pin-"));
    try {
      const fakeOpencode = path.join(scratch, "opencode");
      const fakePlugin = path.join(scratch, "opencode-broker-plugin.mjs");
      const fakeOpencodeBytes = Buffer.from("synthetic-opencode-elf-v2.5.1");
      const fakePluginBytes = Buffer.from("export function createOpencodeBrokerPlugin() {}");
      fs.writeFileSync(fakeOpencode, fakeOpencodeBytes);
      fs.writeFileSync(fakePlugin, fakePluginBytes);

      const expectedOpencodeSha = crypto.createHash("sha256").update(fakeOpencodeBytes).digest("hex");
      const expectedPluginSha = crypto.createHash("sha256").update(fakePluginBytes).digest("hex");

      // Must-PASS with exact matching digests
      const verified = verifyExtractedOpencodeArtifacts(
        { opencodeBinPath: fakeOpencode, brokerPluginPath: fakePlugin },
        { opencodeBinarySha256: expectedOpencodeSha, brokerPluginSha256: expectedPluginSha },
      );
      expect(verified.opencodeBinarySha256).toBe(expectedOpencodeSha);
      expect(verified.brokerPluginSha256).toBe(expectedPluginSha);

      // RED: 1-byte flip in opencode binary
      fs.writeFileSync(fakeOpencode, Buffer.from("synthetic-opencode-elf-v2.5.2"));
      expect(() =>
        verifyExtractedOpencodeArtifacts(
          { opencodeBinPath: fakeOpencode, brokerPluginPath: fakePlugin },
          { opencodeBinarySha256: expectedOpencodeSha, brokerPluginSha256: expectedPluginSha },
        ),
      ).toThrow(OpencodePinVerificationError);

      // Restore binary, flip 1 byte in broker plugin
      fs.writeFileSync(fakeOpencode, fakeOpencodeBytes);
      fs.writeFileSync(fakePlugin, Buffer.from("export function createOpencodeBrokerPlugin() { return 1; }"));
      expect(() =>
        verifyExtractedOpencodeArtifacts(
          { opencodeBinPath: fakeOpencode, brokerPluginPath: fakePlugin },
          { opencodeBinarySha256: expectedOpencodeSha, brokerPluginSha256: expectedPluginSha },
        ),
      ).toThrow(OpencodePinVerificationError);
    } finally {
      fs.rmSync(scratch, { recursive: true, force: true });
    }
  });

  it("builds native OpenCode v2.5.1 config JSON, broker-plugin probe script, and parses NDJSON events", () => {
    const cfgRaw = buildSyntheticOpencodeConfigJson("http://127.0.0.1:45123");
    const cfg = JSON.parse(cfgRaw) as {
      $schema: string;
      model: string;
      provider: Record<string, { npm: string; options: { baseURL: string; apiKey: string } }>;
    };
    expect(cfg.$schema).toBe("https://opencode.ai/config.json");
    expect(cfg.provider["soleur-local-mock"].npm).toBe("@ai-sdk/openai-compatible");
    expect(cfg.provider["soleur-local-mock"].options.baseURL).toBe("http://127.0.0.1:45123/v1");
    expect(cfg.provider["soleur-local-mock"].options.apiKey).toBe(SYNTHETIC_OPENROUTER_DECOY_KEY);

    const script = buildBrokerPluginInSandboxProbeScript();
    expect(script).toContain("/usr/local/share/soleur/opencode-broker-plugin.mjs");
    expect(script).toContain("createOpencodeBrokerPlugin");

    const parsed = parseOpencodeNdjsonStream(
      [
        JSON.stringify({ type: "step_start", timestamp: 1000 }),
        JSON.stringify({ type: "tool_use", part: { tool: "shell", state: { output: "4.19.0-gvisor" } } }),
        JSON.stringify({ type: "text", part: { text: "OC_STREAM_DONE [D0:1001]" } }),
        JSON.stringify({ type: "step_finish", timestamp: 1050 }),
        "non-json-diagnostic-line",
      ].join("\n"),
    );
    expect(parsed.hasStepStart).toBe(true);
    expect(parsed.hasStepFinish).toBe(true);
    expect(parsed.toolNames).toContain("shell");
    expect(parsed.combinedText).toContain("OC_STREAM_DONE");
  });

  it("Mutation 3 & 4 (RED/PASS): evaluateOpencodeRunscGate passes clean payload and flips to Kata on OC-2..OC-5 failures", () => {
    const pass = evaluateOpencodeRunscGate(makePassingGateInputs());
    expect(pass.overallPassed).toBe(true);
    expect(pass.flipToKataVirtioBlk).toBe(false);
    expect(pass.criteria.length).toBe(7);
    expect(pass.criteria.every((c) => c.passed)).toBe(true);

    // (a) non-gvisor kernel -> OC-2 FAIL + flipToKataVirtioBlk
    const nonGvisor = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc2CliStartup: { ...makePassingGateInputs().oc2CliStartup, isGvisorKernel: false },
    });
    expect(nonGvisor.overallPassed).toBe(false);
    expect(nonGvisor.flipToKataVirtioBlk).toBe(true);
    expect(nonGvisor.criteria.find((c) => c.id === "OC-2")?.passed).toBe(false);

    // (b) missing SQLite db -> OC-3 FAIL + flipToKataVirtioBlk
    const noSqlite = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc3StreamingSqlite: { ...makePassingGateInputs().oc3StreamingSqlite, sqliteDbCreated: false },
    });
    expect(noSqlite.overallPassed).toBe(false);
    expect(noSqlite.flipToKataVirtioBlk).toBe(true);
    expect(noSqlite.criteria.find((c) => c.id === "OC-3")?.passed).toBe(false);

    // (c) unhandled ENOSYS in shell tool -> OC-4 FAIL + flipToKataVirtioBlk
    const toolEnosys = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc4ShellToolRoundtrip: { ...makePassingGateInputs().oc4ShellToolRoundtrip, unhandledEnosysCount: 1 },
    });
    expect(toolEnosys.overallPassed).toBe(false);
    expect(toolEnosys.flipToKataVirtioBlk).toBe(true);
    expect(toolEnosys.criteria.find((c) => c.id === "OC-4")?.passed).toBe(false);

    // (d) broker plugin hook failure -> OC-5 FAIL + flipToKataVirtioBlk
    const pluginFail = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc5BrokerPlugin: { ...makePassingGateInputs().oc5BrokerPlugin, hooksPassedCount: 7 },
    });
    expect(pluginFail.overallPassed).toBe(false);
    expect(pluginFail.flipToKataVirtioBlk).toBe(true);
    expect(pluginFail.criteria.find((c) => c.id === "OC-5")?.passed).toBe(false);

    // (e) cross-sandbox leak -> OC-6 FAIL, must NOT set flipToKataVirtioBlk
    const leakFail = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc6MemoryAndIsolation: { ...makePassingGateInputs().oc6MemoryAndIsolation, crossSandboxLeaks: 1 },
    });
    expect(leakFail.overallPassed).toBe(false);
    expect(leakFail.flipToKataVirtioBlk).toBe(false);
    expect(leakFail.criteria.find((c) => c.id === "OC-6")?.passed).toBe(false);

    // (f) OC-1 supply-chain fail -> overallPassed=false, flipToKataVirtioBlk=false
    const oc1Fail = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc1SupplyChain: { ...makePassingGateInputs().oc1SupplyChain, opencodeBinarySha256Verified: false },
    });
    expect(oc1Fail.overallPassed).toBe(false);
    expect(oc1Fail.flipToKataVirtioBlk).toBe(false);
    expect(oc1Fail.criteria.find((c) => c.id === "OC-1")?.passed).toBe(false);

    // (g) OC-7 amendment integrity fail -> overallPassed=false, flipToKataVirtioBlk=false
    const oc7Fail = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc7AmendmentIntegrity: { ...makePassingGateInputs().oc7AmendmentIntegrity, historicalS1aFailPreserved: false },
    });
    expect(oc7Fail.overallPassed).toBe(false);
    expect(oc7Fail.flipToKataVirtioBlk).toBe(false);
    expect(oc7Fail.criteria.find((c) => c.id === "OC-7")?.passed).toBe(false);

    // (h) Zero-sample-count floors & non-finite Infinity bypass rejection
    const zeroSamples = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc2CliStartup: { ...makePassingGateInputs().oc2CliStartup, sampleCount: 0 },
    });
    expect(zeroSamples.criteria.find((c) => c.id === "OC-2")?.passed).toBe(false);

    const zeroHooks = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc5BrokerPlugin: { ...makePassingGateInputs().oc5BrokerPlugin, hooksPassedCount: 0, hooksTotalCount: 0 },
    });
    expect(zeroHooks.criteria.find((c) => c.id === "OC-5")?.passed).toBe(false);

    const infToolBare = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc4ShellToolRoundtrip: {
        ...makePassingGateInputs().oc4ShellToolRoundtrip,
        bareRoundtripP95Ms: Number.POSITIVE_INFINITY,
        runscRoundtripP95Ms: 60_000,
      },
    });
    expect(infToolBare.criteria.find((c) => c.id === "OC-4")?.passed).toBe(false);

    const infMemBare = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc6MemoryAndIsolation: {
        ...makePassingGateInputs().oc6MemoryAndIsolation,
        barePeakMemMiB: Number.POSITIVE_INFINITY,
        runscPeakMemMiB: 500,
      },
    });
    expect(infMemBare.criteria.find((c) => c.id === "OC-6")?.passed).toBe(false);

    const cuseFail = evaluateOpencodeRunscGate({
      ...makePassingGateInputs(),
      oc6MemoryAndIsolation: { ...makePassingGateInputs().oc6MemoryAndIsolation, cuseOpenBlocked: false },
    });
    expect(cuseFail.criteria.find((c) => c.id === "OC-6")?.passed).toBe(false);
  });
});
