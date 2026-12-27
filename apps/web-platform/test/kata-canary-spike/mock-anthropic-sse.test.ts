/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Local Synthetic Anthropic Messages
 * SSE Server & Offline Fixture Unit Tests (always-on offline, zero real credentials).
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero KVM dependency.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterAll, describe, expect, it } from "vitest";
import { startMockAnthropicSseServer, SYNTHETIC_DECOY_API_KEY } from "./mock-anthropic-sse";
import {
  buildOpenCloseIoScript,
  createOfflineNpmFixture,
  createRepresentativeBareGitFixture,
} from "./workloads";

const scratchDir = fs.mkdtempSync(path.join(os.tmpdir(), "s1b-mock-sse-test-"));

afterAll(() => {
  fs.rmSync(scratchDir, { recursive: true, force: true });
});

describe("S1b Local Synthetic Anthropic SSE Server & Offline Fixtures", () => {
  it("streams 50 paced content_block_delta tokens and rejects non-allowlisted paths or non-decoy API keys", async () => {
    const server = await startMockAnthropicSseServer("streaming_delta", {
      deltaCount: 50,
      deltaIntervalMs: 1,
    });
    try {
      // Non-allowlisted path -> 404
      const notFound = await fetch(`${server.baseUrl}/v1/unknown`, { method: "POST" });
      expect(notFound.status).toBe(404);

      // Non-decoy key -> 403 fail-closed
      const badKey = await fetch(`${server.baseUrl}/v1/messages`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-api-key": "sk-ant-real-looking-key" },
        body: JSON.stringify({ model: "claude-sonnet-4-6", stream: false, messages: [] }),
      });
      expect(badKey.status).toBe(403);

      // Missing x-api-key -> 403 fail-closed
      const missingKey = await fetch(`${server.baseUrl}/v1/messages`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ model: "claude-sonnet-4-6", stream: false, messages: [] }),
      });
      expect(missingKey.status).toBe(403);

      // Non-decoy Authorization Bearer header -> 403 fail-closed
      const badBearer = await fetch(`${server.baseUrl}/v1/messages`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": SYNTHETIC_DECOY_API_KEY,
          authorization: "Bearer sk-ant-oat01-real-looking-token",
        },
        body: JSON.stringify({ model: "claude-sonnet-4-6", stream: false, messages: [] }),
      });
      expect(badBearer.status).toBe(403);

      // count_tokens endpoint -> 200
      const countRes = await fetch(`${server.baseUrl}/v1/messages/count_tokens`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-api-key": SYNTHETIC_DECOY_API_KEY },
        body: JSON.stringify({ model: "claude-sonnet-4-6", messages: [] }),
      });
      expect(countRes.status).toBe(200);

      // Streaming SSE -> 50 emitted deltas
      const sseRes = await fetch(`${server.baseUrl}/v1/messages`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-api-key": SYNTHETIC_DECOY_API_KEY },
        body: JSON.stringify({ model: "claude-sonnet-4-6", stream: true, messages: [] }),
      });
      expect(sseRes.status).toBe(200);
      const body = await sseRes.text();
      expect(body).toContain("event: content_block_delta");
      expect(body).toContain("event: message_stop");
      expect(server.getEmissions()).toHaveLength(50);
    } finally {
      await server.close();
    }
  });

  it("dispatches tool_use and records tool_result round-trip timing in tool_roundtrip mode", async () => {
    const server = await startMockAnthropicSseServer("tool_roundtrip", {
      toolCommand: 'echo "ok"',
    });
    try {
      const turn1 = await fetch(`${server.baseUrl}/v1/messages`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-api-key": SYNTHETIC_DECOY_API_KEY },
        body: JSON.stringify({
          model: "claude-sonnet-4-6",
          stream: true,
          messages: [{ role: "user", content: "run probe" }],
        }),
      });
      const turn1Text = await turn1.text();
      expect(turn1Text).toContain('"type":"tool_use"');

      const turn2 = await fetch(`${server.baseUrl}/v1/messages`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-api-key": SYNTHETIC_DECOY_API_KEY },
        body: JSON.stringify({
          model: "claude-sonnet-4-6",
          stream: true,
          messages: [
            { role: "user", content: "run probe" },
            {
              role: "user",
              content: [{ type: "tool_result", tool_use_id: "toolu_s1b_1", content: "ok" }],
            },
          ],
        }),
      });
      const turn2Text = await turn2.text();
      expect(turn2Text).toContain("S1B_TOOL_TURN_COMPLETE");
      expect(server.getToolRoundtrips()).toHaveLength(1);
      expect(server.getToolRoundtrips()[0]?.toolResultReceivedAtMs).not.toBeNull();
    } finally {
      await server.close();
    }
  });

  it("builds deterministic offline git, npm, and open/close I/O fixtures", () => {
    const git = createRepresentativeBareGitFixture(scratchDir, 50);
    expect(git.fileCount).toBe(50);
    expect(fs.existsSync(path.join(git.bareRepoDir, "HEAD"))).toBe(true);

    const npm = createOfflineNpmFixture(scratchDir, 4, 5);
    expect(npm.packageCount).toBe(4);
    expect(npm.totalFiles).toBe(20);
    expect(fs.existsSync(path.join(npm.fixtureDir, "package.json"))).toBe(true);

    const ioScript = buildOpenCloseIoScript(25);
    expect(ioScript).toContain("const N = 25;");
  });
});
