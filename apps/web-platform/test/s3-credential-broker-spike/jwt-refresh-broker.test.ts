/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Offline Unit & Integration Tests
 * for Offline `600 s` Tenant JWT Refresh (`S3-4`, CTO T1 & T4).
 */
import { describe, expect, it } from "vitest";
import {
  createOfflineGoTrueMintStub,
  decodeJwtPayloadUnsafe,
  decodeLengthPrefixedFrame,
  JwtRefreshFrameSchema,
  mapS3RuntimeAuthCauseToErrorCode,
  OfflineTenantJwtBroker,
  S3RuntimeAuthError,
  TENANT_JWT_AUDIENCE,
  TENANT_JWT_DEFAULT_TTL_SEC,
} from "./jwt-refresh-broker";

const TENANT_A_UUID = "11111111-1111-4111-8111-111111111111";
const TENANT_B_UUID = "22222222-2222-4222-8222-222222222222";

describe("S3 Offline 600s Tenant JWT Refresh Broker (S3-4)", () => {
  it("mints 600s JWT offline (zero WS), remints at exact TTL/4 (150s elapsed / 450s remaining), and leaks zero service/OTP secrets", async () => {
    let clockMs = 1_900_000_000_000;
    const rawFrames: Buffer[] = [];
    const stub = createOfflineGoTrueMintStub();

    const broker = new OfflineTenantJwtBroker({
      userId: TENANT_A_UUID,
      mintStub: stub,
      now: () => clockMs,
      onFrame: (buf) => rawFrames.push(buf),
    });

    // Initial offline mint (no user WS or browser session required).
    const f1 = await broker.ensureFreshJwt();
    expect(stub.mintCount()).toBe(1);
    expect(f1.epoch).toBe(1);
    const c1 = decodeJwtPayloadUnsafe(f1.jwt);
    expect(c1.sub).toBe(TENANT_A_UUID);
    expect(c1.aud).toBe(TENANT_JWT_AUDIENCE);
    expect(c1.exp - c1.iat).toBe(TENANT_JWT_DEFAULT_TTL_SEC);

    // At 149.999 s elapsed (< TTL/4), cache hit — zero new mints.
    clockMs += 149_999;
    const cached = await broker.ensureFreshJwt();
    expect(stub.mintCount()).toBe(1);
    expect(cached.jti).toBe(f1.jti);

    // At 150.000 s elapsed (== TTL/4, 450 s remaining, matching tenant.ts:957), proactive remint!
    clockMs += 1;
    const f2 = await broker.ensureFreshJwt();
    expect(stub.mintCount()).toBe(2);
    expect(f2.epoch).toBe(2);
    expect(f2.jti).not.toBe(f1.jti);

    // Verify 4-byte uint32BE length-prefixed framing & strict schema on emitted wire frames.
    expect(rawFrames.length).toBe(2);
    const decodedFrame2 = decodeLengthPrefixedFrame(rawFrames[1]);
    expect(decodedFrame2.type).toBe("jwt_refresh");
    if (decodedFrame2.type === "jwt_refresh") {
      expect(decodedFrame2.epoch).toBe(2);
      expect(decodedFrame2.jti).toBe(f2.jti);
    }

    // Verify zero internal OTP hash or service-role key ever appears on the wire.
    const wireText = rawFrames.map((b) => b.subarray(4).toString("utf8")).join("\n");
    expect(wireText).not.toContain("s3-internal-otp-hash");
    expect(wireText).not.toContain("SERVICE_ROLE");

    // Cross-tenant sub mismatch is rejected fail-closed.
    expect(() => OfflineTenantJwtBroker.assertTenantSubMatch(f2.jwt, TENANT_B_UUID)).toThrow(
      S3RuntimeAuthError,
    );

    // Strict schema rejects unknown/extra fields (e.g. accidental serviceRoleKey injection).
    expect(() =>
      JwtRefreshFrameSchema.parse({
        ...f2,
        serviceRoleKey: "never-allowed",
      }),
    ).toThrow();
  });

  it("coalesces concurrent refresh requests into a single mint (singleflight)", async () => {
    const rawFrames: Buffer[] = [];
    const stub = createOfflineGoTrueMintStub({ mintDelayMs: 15 });
    const broker = new OfflineTenantJwtBroker({
      userId: TENANT_A_UUID,
      mintStub: stub,
      now: () => 1_900_000_000_000,
      onFrame: (buf) => rawFrames.push(buf),
    });

    const results = await Promise.all([
      broker.ensureFreshJwt(),
      broker.ensureFreshJwt(),
      broker.ensureFreshJwt(),
      broker.ensureFreshJwt(),
    ]);

    expect(stub.mintCount()).toBe(1);
    expect(new Set(results.map((r) => r.jti)).size).toBe(1);
    expect(rawFrames.length).toBe(1);
  });

  it("propagates confirmed denied_jti fail-closed in <= 100 ms with fatal runtime_auth_denied_jti frame", async () => {
    const rawFrames: Buffer[] = [];
    const stub = createOfflineGoTrueMintStub();
    const broker = new OfflineTenantJwtBroker({
      userId: TENANT_A_UUID,
      mintStub: stub,
      now: () => 1_900_000_000_000,
      onFrame: (buf) => rawFrames.push(buf),
    });

    const f1 = await broker.ensureFreshJwt();
    stub.denyJti(f1.jti);

    const rev = await broker.checkRevocationNow();
    expect(rev.revoked).toBe(true);
    expect(rev.latencyMs).toBeLessThanOrEqual(100);

    const lastFrame = decodeLengthPrefixedFrame(rawFrames[rawFrames.length - 1]);
    expect(lastFrame.type).toBe("fatal");
    if (lastFrame.type === "fatal") {
      expect(lastFrame.code).toBe("runtime_auth_denied_jti");
    }

    // Subsequent ensureFreshJwt refuses fail-closed with cause="denied_jti".
    let err: unknown;
    try {
      await broker.ensureFreshJwt();
    } catch (e) {
      err = e;
    }
    expect(err).toBeInstanceOf(S3RuntimeAuthError);
    expect((err as S3RuntimeAuthError).cause).toBe("denied_jti");
    expect(mapS3RuntimeAuthCauseToErrorCode("denied_jti")).toBe("session_revoked");
  });

  it("maps 60/hr precheck ceiling to S3RuntimeAuthError('rotation') -> auth_throttled", async () => {
    let clockMs = 1_900_000_000_000;
    const stub = createOfflineGoTrueMintStub({ hourlyCeiling: 2 });
    const broker = new OfflineTenantJwtBroker({
      userId: TENANT_A_UUID,
      mintStub: stub,
      now: () => clockMs,
      onFrame: () => {},
    });

    await broker.ensureFreshJwt();
    clockMs += 150_000;
    await broker.ensureFreshJwt();
    clockMs += 150_000;

    let err: unknown;
    try {
      await broker.ensureFreshJwt();
    } catch (e) {
      err = e;
    }
    expect(err).toBeInstanceOf(S3RuntimeAuthError);
    expect((err as S3RuntimeAuthError).cause).toBe("rotation");
    expect(mapS3RuntimeAuthCauseToErrorCode("rotation")).toBe("auth_throttled");
    expect(mapS3RuntimeAuthCauseToErrorCode("jwt_mint")).toBe("auth_unavailable");
  });
});
