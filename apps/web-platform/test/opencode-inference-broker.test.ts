import { describe, expect, it, vi } from "vitest";
import { createOpencodeInferenceBroker } from "../server/opencode-inference-broker";

describe("opencode-inference-broker composition root (W08 / ARCH-04 / ARCH-05)", () => {
  it("exports the exact six broker functions and wires dependencies without independent retry logic", async () => {
    const validate = vi.fn(async () => ({ ok: true as const, keyFingerprintSha256: "a".repeat(64) }));
    const reserve = vi.fn(async () => ({ ok: true as const, reservationId: "res-1" }));
    const execute = vi.fn(async () => ({
      ok: true as const,
      attemptId: "att-1",
      responseModel: "openrouter/deepseek/deepseek-v4.1-flash",
      upstreamAttempts: 1,
    }));
    const settle = vi.fn(async () => ({ ok: true as const, status: "SETTLED" as const }));
    const readAttempt = vi.fn(async () => ({ ok: true as const, attemptId: "att-1", status: "SETTLED" as const }));
    const providerOp = vi.fn(async () => ({ ok: true as const, status: "confirmed" as const }));
    const authAcquire = vi.fn();

    const broker = createOpencodeInferenceBroker({
      validate,
      reserve,
      execute,
      settle,
      readAttempt,
      providerOp,
      onAuthAcquire: authAcquire,
    });

    expect(Object.keys(broker).sort()).toEqual([
      "executeOpencodeProviderOperation",
      "executeOpencodeRequest",
      "readOpencodeAttempt",
      "reserveOpencodeRequest",
      "settleOpencodeRequest",
      "validateOpencodeCredential",
    ]);

    const val = await broker.validateOpencodeCredential({
      rawKey: "sk-or-v1-synth",
      credentialId: "c1",
      credentialVersion: 1,
      grantId: "g1",
    });
    expect(val.ok).toBe(true);
    expect(validate).toHaveBeenCalledTimes(1);

    // ARCH-04: credential-bearing provider operations MUST fail with credential_lifecycle_required
    // BEFORE authAcquire, decryption, reservation, or provider I/O!
    const deniedOp = await broker.executeOpencodeProviderOperation({
      operation: "provider.key.revoke" as unknown as "attempt.read_local_status",
      attemptId: "att-1",
      credentialId: "c1",
      credentialVersion: 1,
    });
    expect(deniedOp.ok).toBe(false);
    if (deniedOp.ok) throw new Error("expected ARCH-04 refusal");
    expect(deniedOp.code).toBe("credential_lifecycle_required");
    expect(authAcquire).not.toHaveBeenCalled();
    expect(providerOp).not.toHaveBeenCalled();

    // Allowed local safe_lifecycle operation delegates cleanly
    const allowedOp = await broker.executeOpencodeProviderOperation({
      operation: "attempt.read_local_status",
      attemptId: "att-1",
      credentialId: "c1",
      credentialVersion: 1,
    });
    expect(allowedOp.ok).toBe(true);
    expect(providerOp).toHaveBeenCalledTimes(1);
  });

  it("rejects forbidden upstream retries (attempts > 1) as attempt_mismatch", async () => {
    const broker = createOpencodeInferenceBroker({
      validate: vi.fn(),
      reserve: vi.fn(),
      execute: vi.fn(async () => ({
        ok: true as const,
        attemptId: "att-bad",
        responseModel: "openrouter/deepseek/deepseek-v4.1-flash",
        upstreamAttempts: 2,
      })),
      settle: vi.fn(),
      readAttempt: vi.fn(),
      providerOp: vi.fn(),
    });

    const res = await broker.executeOpencodeRequest({
      attemptId: "att-bad",
      reservationId: "res-1",
      expectedModel: "openrouter/deepseek/deepseek-v4.1-flash",
      capabilityToken: "a".repeat(64),
    });
    expect(res.ok).toBe(false);
    if (res.ok) throw new Error("expected forbidden retry refusal");
    expect(res.code).toBe("forbidden_retry_attempt");
  });
});
