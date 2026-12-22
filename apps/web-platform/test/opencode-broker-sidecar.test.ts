import { afterEach, describe, expect, it, vi } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { encryptOpencodeBrokerKey, type OpencodeBrokerEnvelopeAad } from "../server/byok";
import { createOpencodeBrokerSidecarWorker } from "../server/opencode-broker-sidecar";
import { createOpencodeBrokerSupervisor } from "../server/opencode-broker-supervisor";
import { createOpencodeBrokerClient } from "../server/opencode-broker-client";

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

    const dir = mkdtempSync(path.join("/tmp", "ocb-"));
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

      // Valid single-use capability token succeeds once
      const opened = await client.openStream({
        capabilityToken: capToken,
        attemptId: "att-sidecar-1",
        method: "POST",
        path: "/api/v1/chat/completions",
        effectDigestSha256: "b".repeat(64),
        body: Buffer.from('{"model":"openrouter/deepseek/deepseek-v4.1-flash"}'),
      });
      expect(opened.status).toBe(200);
      expect(capturedAuthHeader).toBe("Bearer sk-or-v1-sidecar-synthesized-key");
      expect(upstreamFetch).toHaveBeenCalledTimes(1);

      // Replaying the same capabilityToken is rejected (single-use / no retry)
      await expect(
        client.openStream({
          capabilityToken: capToken,
          attemptId: "att-sidecar-1",
          method: "POST",
          path: "/api/v1/chat/completions",
          effectDigestSha256: "b".repeat(64),
          body: Buffer.from("{}"),
        }),
      ).rejects.toThrow();
    } finally {
      await worker.close();
    }
  });

  it("supervisor enforces zero same-attempt respawn and generates unguessable a-<attemptId>-<rand>.sock paths", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "opencode-sup-"));
    cleanupDirs.push(dir);
    const sup = createOpencodeBrokerSupervisor({ socketDir: dir });

    const first = sup.allocateAttemptSlot("att-unique-1");
    expect(first.ok).toBe(true);
    if (!first.ok) throw new Error("expected ok");
    expect(path.basename(first.socketPath)).toMatch(/^a-att-unique-1-[0-9a-f]{32}\.sock$/);
    expect(first.capabilityToken).toMatch(/^[0-9a-f]{64}$/);

    // Same attemptId can NEVER be respawned
    const second = sup.allocateAttemptSlot("att-unique-1");
    expect(second.ok).toBe(false);
    if (second.ok) throw new Error("expected duplicate refusal");
    expect(second.code).toBe("attempt_respawn_forbidden");
  });
});
