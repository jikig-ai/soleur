import { afterEach, describe, expect, it } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { createServer, type Server } from "node:net";
import { tmpdir } from "node:os";
import path from "node:path";
import {
  OPENCODE_BROKER_FRAME_TYPES,
  OPENCODE_BROKER_PROTOCOL_VERSION,
  createBrokerFrameDecoder,
  encodeBrokerFrame,
} from "../server/opencode-broker-contract";
import { createOpencodeBrokerClient } from "../server/opencode-broker-client";

const cleanupDirs: string[] = [];
const cleanupServers: Server[] = [];

afterEach(async () => {
  while (cleanupServers.length > 0) {
    const s = cleanupServers.pop()!;
    await new Promise<void>((resolve) => s.close(() => resolve()));
  }
  while (cleanupDirs.length > 0) {
    rmSync(cleanupDirs.pop()!, { recursive: true, force: true });
  }
});

describe("opencode-broker-client (W08 / T43 UDS transport)", () => {
  it("exchanges length-prefixed CONTROL_REQ / CONTROL_RES over a real Unix socket", async () => {
    const dir = mkdtempSync(path.join(tmpdir(), "opencode-broker-client-"));
    cleanupDirs.push(dir);
    const sockPath = path.join(dir, "control.sock");

    const server = createServer((socket) => {
      const dec = createBrokerFrameDecoder();
      socket.on("data", (chunk) => {
        for (const frame of dec.push(chunk)) {
          expect(frame.frameType).toBe(OPENCODE_BROKER_FRAME_TYPES.CONTROL_REQ);
          const req = JSON.parse(frame.payload.toString("utf8")) as {
            protocol: string;
            capabilityToken: string;
            op: string;
          };
          expect(req.protocol).toBe(OPENCODE_BROKER_PROTOCOL_VERSION);
          const resPayload = Buffer.from(
            JSON.stringify({ ok: true, op: req.op, echoCap: req.capabilityToken.length }),
          );
          socket.end(
            encodeBrokerFrame(OPENCODE_BROKER_FRAME_TYPES.CONTROL_RES, resPayload),
          );
        }
      });
    });
    cleanupServers.push(server);
    await new Promise<void>((resolve) => server.listen(sockPath, resolve));

    const client = createOpencodeBrokerClient({ socketPath: sockPath });
    const res = await client.sendControl<{ ok: boolean; op: string; echoCap: number }>({
      op: "attempt.read",
      capabilityToken: "c".repeat(64),
      payload: { attemptId: "att-1" },
    });
    expect(res).toEqual({ ok: true, op: "attempt.read", echoCap: 64 });
  });

  it("streams STREAM_HEAD + STREAM_CHUNK + STREAM_END and transmits 0x08 CANCEL on AbortSignal", async () => {
    const dir = mkdtempSync(path.join(tmpdir(), "opencode-broker-stream-"));
    cleanupDirs.push(dir);
    const sockPath = path.join(dir, "attempt.sock");

    let cancelFrameReceived = false;
    const server = createServer((socket) => {
      const dec = createBrokerFrameDecoder();
      socket.on("data", (chunk) => {
        for (const frame of dec.push(chunk)) {
          if (frame.frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_OPEN) {
            socket.write(
              encodeBrokerFrame(
                OPENCODE_BROKER_FRAME_TYPES.STREAM_HEAD,
                Buffer.from(JSON.stringify({ status: 200, headers: { "content-type": "text/event-stream" } })),
              ),
            );
            socket.write(
              encodeBrokerFrame(
                OPENCODE_BROKER_FRAME_TYPES.STREAM_CHUNK,
                Buffer.from("chunk-1"),
              ),
            );
          } else if (frame.frameType === OPENCODE_BROKER_FRAME_TYPES.CANCEL) {
            cancelFrameReceived = true;
            socket.end();
          }
        }
      });
    });
    cleanupServers.push(server);
    await new Promise<void>((resolve) => server.listen(sockPath, resolve));

    const client = createOpencodeBrokerClient({ socketPath: sockPath });
    const ac = new AbortController();
    const opened = await client.openStream({
      capabilityToken: "d".repeat(64),
      attemptId: "att-stream-1",
      method: "POST",
      path: "/api/v1/chat/completions",
      effectDigestSha256: "e".repeat(64),
      body: Buffer.from('{"model":"openrouter/deepseek/deepseek-v4.1-flash"}'),
      signal: ac.signal,
    });

    expect(opened.status).toBe(200);
    const reader = opened.body.getReader();
    const first = await reader.read();
    expect(Buffer.from(first.value!).toString("utf8")).toBe("chunk-1");

    ac.abort(new Error("user cancelled"));
    await new Promise((r) => setTimeout(r, 30));
    expect(cancelFrameReceived).toBe(true);
  });

  it("rejects empty capabilityToken before connecting", async () => {
    const client = createOpencodeBrokerClient({ socketPath: "/nonexistent/sock" });
    await expect(
      client.sendControl({ op: "ping", capabilityToken: "", payload: {} }),
    ).rejects.toThrow(/capabilityToken/);
  });
});
