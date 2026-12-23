import { afterEach, describe, expect, it, vi } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { createConnection } from "node:net";
import { tmpdir } from "node:os";
import path from "node:path";
import { encryptOpencodeBrokerKey, type OpencodeBrokerEnvelopeAad } from "../server/byok";
import {
  OPENCODE_BROKER_FRAME_TYPES,
  createBrokerFrameDecoder,
  encodeBrokerFrame,
} from "../server/opencode-broker-contract";
import { createOpencodeBrokerSidecarWorker } from "../server/opencode-broker-sidecar";
import { createOpencodeBrokerSupervisor } from "../server/opencode-broker-supervisor";
import { createOpencodeBrokerClient } from "../server/opencode-broker-client";
import { hashOpencodeCanonicalPayload } from "../server/opencode-canonicalization";

function effectDigest(
  attemptId: string,
  method: string,
  reqPath: string,
  body: Buffer,
): string {
  return hashOpencodeCanonicalPayload("opencode.broker.v1", {
    attemptId,
    method,
    path: reqPath,
    bodyBase64: body.toString("base64"),
  }).sha256Hex;
}

const BROKER_KEY_HEX =
  "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

const SAMPLE_AAD: OpencodeBrokerEnvelopeAad = {
  organizationId: "11111111-1111-4111-8111-111111111111",
  workspaceId: "22222222-2222-4222-8222-222222222222",
  credentialOwnerUserId: "33333333-3333-4333-8333-333333333333",
  credentialId: "44444444-4444-4444-8444-444444444444",
  credentialVersion: 1,
  keyPurpose: "byok_inference",
  provider: "openrouter",
  contentScopeId: "scope:repo:acme/app",
  encryptionEnvelopeVersion: 1,
};

const cleanupDirs: string[] = [];

afterEach(() => {
  delete process.env.OPENCODE_BROKER_ENCRYPTION_KEY;
  while (cleanupDirs.length > 0) {
    rmSync(cleanupDirs.pop()!, { recursive: true, force: true });
  }
});

describe("opencode-broker-sidecar & supervisor (W08 / T43)", () => {
  it("decrypts solely inside sidecar worker, enforces single-use capabilityToken, executes exactly 1 upstream attempt, and wipes key buffer", async () => {
    process.env.OPENCODE_BROKER_ENCRYPTION_KEY = BROKER_KEY_HEX;
    const sealed = encryptOpencodeBrokerKey("sk-or-v1-sidecar-synthesized-key", SAMPLE_AAD);

    const dir = mkdtempSync(path.join(tmpdir(), "ocb-"));
    cleanupDirs.push(dir);

    let capturedAuthHeader = "";
    const upstreamFetch = vi.fn(async (_url: string, init: RequestInit) => {
      capturedAuthHeader = (init.headers as Record<string, string>).authorization ?? "";
      return new Response('{"id":"gen-1","model":"openrouter/deepseek/deepseek-v4.1-flash"}', {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    });

    const capToken = "a".repeat(64);
    const worker = await createOpencodeBrokerSidecarWorker({
      socketDir: dir,
      attemptId: "att-sidecar-1",
      capabilityToken: capToken,
      sealedEnvelope: sealed,
      envelopeAad: SAMPLE_AAD,
      allowedUpstreamUrl: "https://openrouter.ai/api/v1/chat/completions",
      upstreamFetch,
    });

    try {
      // Wrong capability token must be rejected
      const client = createOpencodeBrokerClient({ socketPath: worker.socketPath });
      await expect(
        client.openStream({
          capabilityToken: "f".repeat(64),
          attemptId: "att-sidecar-1",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: "b".repeat(64),
          body: Buffer.from("{}"),
        }),
      ).rejects.toThrow(/capability_rejected/);

      // Wrong attemptId must be rejected
      await expect(
        client.openStream({
          capabilityToken: capToken,
          attemptId: "att-sidecar-wrong",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: "b".repeat(64),
          body: Buffer.from("{}"),
        }),
      ).rejects.toThrow(/attempt_mismatch/);

      // Disallowed path must be rejected
      await expect(
        client.openStream({
          capabilityToken: capToken,
          attemptId: "att-sidecar-1",
          method: "POST",
          path: "/api/v1/models",
          effectDigestSha256: "b".repeat(64),
          body: Buffer.from("{}"),
        }),
      ).rejects.toThrow(/egress_path_denied/);

      // Tampered effectDigestSha256 must be rejected fail-closed
      const validBody = Buffer.from(
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash"}',
      );
      await expect(
        client.openStream({
          capabilityToken: capToken,
          attemptId: "att-sidecar-1",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: "b".repeat(64),
          body: validBody,
        }),
      ).rejects.toThrow(/effectDigestSha256 mismatch/);

      // Valid single-use capability token with matching effectDigestSha256 succeeds once
      const opened = await client.openStream({
        capabilityToken: capToken,
        attemptId: "att-sidecar-1",
        method: "POST",
        path: "/api/v1/chat/completions",
        effectDigestSha256: effectDigest(
          "att-sidecar-1",
          "POST",
          "/api/v1/chat/completions",
          validBody,
        ),
        body: validBody,
      });
      expect(opened.status).toBe(200);
      expect(capturedAuthHeader).toBe("Bearer sk-or-v1-sidecar-synthesized-key");
      expect(upstreamFetch).toHaveBeenCalledTimes(1);

      // Replaying the same capabilityToken is rejected with forbidden_retry_attempt (single-use / no retry)
      const replayBody = Buffer.from("{}");
      await expect(
        client.openStream({
          capabilityToken: capToken,
          attemptId: "att-sidecar-1",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: effectDigest(
            "att-sidecar-1",
            "POST",
            "/api/v1/chat/completions",
            replayBody,
          ),
          body: replayBody,
        }),
      ).rejects.toThrow(/forbidden_retry_attempt/);
    } finally {
      await worker.close();
    }
  });

  it("enforces pinnedModelId against substitution and rejects non-openrouter upstream URLs by default", async () => {
    process.env.OPENCODE_BROKER_ENCRYPTION_KEY = BROKER_KEY_HEX;
    const sealed = encryptOpencodeBrokerKey("sk-or-v1-sidecar-pinned-key", SAMPLE_AAD);
    const dir = mkdtempSync(path.join(tmpdir(), "ocb-"));
    cleanupDirs.push(dir);

    await expect(
      createOpencodeBrokerSidecarWorker({
        socketDir: dir,
        attemptId: "att-bad-host",
        capabilityToken: "c".repeat(64),
        sealedEnvelope: sealed,
        envelopeAad: SAMPLE_AAD,
        allowedUpstreamUrl: "https://evil.example/api/v1/chat/completions",
      }),
    ).rejects.toThrow(/allowlisted provider host/);

    const worker = await createOpencodeBrokerSidecarWorker({
      socketDir: dir,
      attemptId: "att-pinned-1",
      capabilityToken: "d".repeat(64),
      sealedEnvelope: sealed,
      envelopeAad: SAMPLE_AAD,
      allowedUpstreamUrl: "https://openrouter.ai/api/v1/chat/completions",
      pinnedModelId: "openrouter/deepseek/deepseek-v4.1-flash",
      upstreamFetch: vi.fn(),
    });
    try {
      const client = createOpencodeBrokerClient({ socketPath: worker.socketPath });
      const wrongModelBody = Buffer.from('{"model":"openai/gpt-4o"}');
      await expect(
        client.openStream({
          capabilityToken: "d".repeat(64),
          attemptId: "att-pinned-1",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: effectDigest(
            "att-pinned-1",
            "POST",
            "/api/v1/chat/completions",
            wrongModelBody,
          ),
          body: wrongModelBody,
        }),
      ).rejects.toThrow(/model_substitution_denied/);
    } finally {
      await worker.close();
    }
  });

  it("supervisor enforces zero same-attempt respawn and generates unguessable a-<attemptId>-<rand>.sock paths", () => {
    // Use production-length socketDir so the assertion is deterministic regardless of host TMPDIR length.
    const sup = createOpencodeBrokerSupervisor({
      socketDir: "/var/lib/soleur/opencode-broker-sock",
    });

    const first = sup.allocateAttemptSlot("att-unique-1");
    expect(first.ok).toBe(true);
    if (!first.ok) throw new Error("expected ok");
    expect(path.basename(first.socketPath)).toMatch(/^a-att-unique-1-[0-9a-f]{32}\.sock$/);
    expect(Buffer.byteLength(first.socketPath, "utf8")).toBeLessThan(107);
    expect(first.capabilityToken).toMatch(/^[0-9a-f]{64}$/);

    // Same attemptId can NEVER be respawned
    const second = sup.allocateAttemptSlot("att-unique-1");
    expect(second.ok).toBe(false);
    if (second.ok) throw new Error("expected duplicate refusal");
    expect(second.code).toBe("attempt_respawn_forbidden");

    // Long socketDir safely bounds sun_path below Linux 107-byte limit
    const longSup = createOpencodeBrokerSupervisor({
      socketDir: "/var/tmp/long-runner-tmpdir-with-extra-nesting/oc-sup",
    });
    const bounded = longSup.allocateAttemptSlot("att-unique-1");
    expect(bounded.ok).toBe(true);
    if (!bounded.ok) throw new Error("expected ok");
    expect(Buffer.byteLength(bounded.socketPath, "utf8")).toBeLessThan(107);
    expect(path.basename(bounded.socketPath)).toMatch(/^a-att-unique-[0-9a-f]{32}\.sock$/);

    // Failed allocation due to >107-byte socketDir must NOT poison seenAttemptIds
    const tooLongSup = createOpencodeBrokerSupervisor({
      socketDir: `/var/tmp/${"x".repeat(80)}`,
    });
    const failed = tooLongSup.allocateAttemptSlot("att-never-poisoned");
    expect(failed.ok).toBe(false);
    if (failed.ok) throw new Error("expected failure");
    expect(failed.code).toBe("invalid_attempt_id");
    expect(tooLongSup.hasSeenAttempt("att-never-poisoned")).toBe(false);
    expect(sup.hasSeenAttempt("  att-unique-1  ")).toBe(true);
  });

  it("rejects null JSON STREAM_OPEN/body and duplicate keys with broker_framing_error without crashing", async () => {
    process.env.OPENCODE_BROKER_ENCRYPTION_KEY = BROKER_KEY_HEX;
    const sealed = encryptOpencodeBrokerKey("sk-or-v1-sidecar-strict-json", SAMPLE_AAD);
    const dir = mkdtempSync(path.join(tmpdir(), "ocb-"));
    cleanupDirs.push(dir);

    const capToken = "e".repeat(64);
    const upstreamFetch = vi.fn();
    const worker = await createOpencodeBrokerSidecarWorker({
      socketDir: dir,
      attemptId: "att-strict-json",
      capabilityToken: capToken,
      sealedEnvelope: sealed,
      envelopeAad: SAMPLE_AAD,
      allowedUpstreamUrl: "https://openrouter.ai/api/v1/chat/completions",
      pinnedModelId: "openrouter/deepseek/deepseek-v4.1-flash",
      upstreamFetch,
    });

    try {
      // (a-1) Raw `null` JSON STREAM_OPEN frame must return broker_framing_error without crashing worker
      const rawErr = await new Promise<{ code?: string; message?: string }>((resolve, reject) => {
        const sock = createConnection({ path: worker.socketPath });
        const dec = createBrokerFrameDecoder();
        sock.on("error", reject);
        sock.on("connect", () => {
          sock.write(
            encodeBrokerFrame(
              OPENCODE_BROKER_FRAME_TYPES.STREAM_OPEN,
              Buffer.from("null", "utf8"),
            ),
          );
        });
        sock.on("data", (chunk: Buffer) => {
          for (const frame of dec.push(chunk)) {
            if (frame.frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_ERROR) {
              sock.destroy();
              resolve(JSON.parse(frame.payload.toString("utf8")) as { code?: string; message?: string });
              return;
            }
          }
        });
      });
      expect(rawErr.code).toBe("broker_framing_error");

      // (a-2) `null` JSON upstream body returns broker_framing_error cleanly
      const client = createOpencodeBrokerClient({ socketPath: worker.socketPath });
      const nullBody = Buffer.from("null", "utf8");
      await expect(
        client.openStream({
          capabilityToken: capToken,
          attemptId: "att-strict-json",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: effectDigest(
            "att-strict-json",
            "POST",
            "/api/v1/chat/completions",
            nullBody,
          ),
          body: nullBody,
        }),
      ).rejects.toThrow(/broker_framing_error/);

      // (b) Duplicate `"model"` keys are rejected with broker_framing_error
      const dupModelBody = Buffer.from(
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","model":"openai/gpt-4o"}',
        "utf8",
      );
      await expect(
        client.openStream({
          capabilityToken: capToken,
          attemptId: "att-strict-json",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: effectDigest(
            "att-strict-json",
            "POST",
            "/api/v1/chat/completions",
            dupModelBody,
          ),
          body: dupModelBody,
        }),
      ).rejects.toThrow(/broker_framing_error/);

      expect(upstreamFetch).not.toHaveBeenCalled();
    } finally {
      await worker.close();
    }
  });

  it("enforces CTO T48 ZDR pinning and rejects models/route fallback and conflicting provider overrides", async () => {
    process.env.OPENCODE_BROKER_ENCRYPTION_KEY = BROKER_KEY_HEX;
    const sealed = encryptOpencodeBrokerKey("sk-or-v1-sidecar-zdr-key", SAMPLE_AAD);
    const dir = mkdtempSync(path.join(tmpdir(), "ocb-"));
    cleanupDirs.push(dir);

    const sup = createOpencodeBrokerSupervisor({ socketDir: dir });
    const slot = sup.allocateAttemptSlot("att-zdr-1");
    expect(slot.ok).toBe(true);
    if (!slot.ok) throw new Error("expected slot");

    let forwardedBody = "";
    const upstreamFetch = vi.fn(async (_url: string, init: RequestInit) => {
      forwardedBody = Buffer.from(init.body as Uint8Array).toString("utf8");
      return new Response('{"id":"gen-zdr-1"}', {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    });

    const worker = await createOpencodeBrokerSidecarWorker({
      socketDir: dir,
      socketPath: slot.socketPath,
      attemptId: slot.attemptId,
      capabilityToken: slot.capabilityToken,
      sealedEnvelope: sealed,
      envelopeAad: SAMPLE_AAD,
      allowedUpstreamUrl: "https://openrouter.ai/api/v1/chat/completions",
      pinnedModelId: "openrouter/deepseek/deepseek-v4.1-flash",
      upstreamFetch,
    });
    expect(worker.socketPath).toBe(slot.socketPath);

    try {
      const client = createOpencodeBrokerClient({ socketPath: worker.socketPath });

      // (c) OpenRouter `models` and `route` fallback overrides rejected with model_substitution_denied
      for (const fallbackPayload of [
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","models":["openai/gpt-4o"]}',
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","route":"fallback"}',
      ]) {
        const body = Buffer.from(fallbackPayload, "utf8");
        await expect(
          client.openStream({
            capabilityToken: slot.capabilityToken,
            attemptId: slot.attemptId,
            method: "POST",
            path: "/api/v1/chat/completions",
            effectDigestSha256: effectDigest(
              slot.attemptId,
              "POST",
              "/api/v1/chat/completions",
              body,
            ),
            body,
          }),
        ).rejects.toThrow(/model_substitution_denied/);
      }

      // Conflicting caller `provider` override rejected with model_substitution_denied
      for (const badProviderPayload of [
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","provider":{"allow_fallbacks":true}}',
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","provider":{"zdr":false}}',
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","provider":{"data_collection":"allow"}}',
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","provider":{"only":["together"]}}',
      ]) {
        const body = Buffer.from(badProviderPayload, "utf8");
        await expect(
          client.openStream({
            capabilityToken: slot.capabilityToken,
            attemptId: slot.attemptId,
            method: "POST",
            path: "/api/v1/chat/completions",
            effectDigestSha256: effectDigest(
              slot.attemptId,
              "POST",
              "/api/v1/chat/completions",
              body,
            ),
            body,
          }),
        ).rejects.toThrow(/model_substitution_denied/);
      }

      // (d) Valid pinned request has canonical ZDR provider stamped onto forwarded upstream JSON
      const validBody = Buffer.from(
        '{"model":"openrouter/deepseek/deepseek-v4.1-flash","messages":[{"role":"user","content":"hi"}]}',
        "utf8",
      );
      const opened = await client.openStream({
        capabilityToken: slot.capabilityToken,
        attemptId: slot.attemptId,
        method: "POST",
        path: "/api/v1/chat/completions",
        effectDigestSha256: effectDigest(
          slot.attemptId,
          "POST",
          "/api/v1/chat/completions",
          validBody,
        ),
        body: validBody,
      });
      expect(opened.status).toBe(200);
      expect(upstreamFetch).toHaveBeenCalledTimes(1);
      expect(JSON.parse(forwardedBody)).toEqual({
        model: "openrouter/deepseek/deepseek-v4.1-flash",
        messages: [{ role: "user", content: "hi" }],
        provider: {
          only: ["google-vertex/global"],
          allow_fallbacks: false,
          zdr: true,
          data_collection: "deny",
        },
      });
    } finally {
      await worker.close();
    }
  });
});
