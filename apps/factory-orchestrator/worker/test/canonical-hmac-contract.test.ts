import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";

import { UTF8_ENCODER } from "../../contract/bytes.ts";
import {
  BoundedNonceStore,
  DEFAULT_HMAC_DOMAIN,
  HMAC_DIRECTIONS,
  TIMESTAMP_SKEW_MS,
  buildCanonicalHmacInput,
  createCanonicalHmacHeader,
  projectIdHash,
  sha256Hex,
  signCanonicalHmacResponse,
  tenantIdHash,
  verifyCanonicalHmacHeader,
  verifyCanonicalHmacResponse,
  verifyCanonicalHmacSignature,
} from "../../contract/canonical-hmac.ts";
import {
  TOMBSTONE_PREFIX,
  buildErasedTenantTombstoneKey,
  sha256HexString,
} from "../src/compounding-pipeline.ts";

/**
 * ADR-352 D4/D5 shared contract (plan Phase 1): the nonce-free signature verifier, the
 * nonce-store wrapper, the T5 response verifier and the tenant hash that the tombstone key and
 * the runner share. Material is synthesized (cq-test-fixtures-synthesized-only).
 */

const SECRET = "synthetic-contract-secret-0000000000000000000000"; // 48 bytes, synthesized
const NOW_MS = 1_797_465_600_000;
const TS = String(NOW_MS / 1000);

const request = {
  method: "POST",
  path: "/v1/dispatch",
  nonce: "nonce-contract-0001",
  opKey: "run-contract-1:implement:1",
  executionEpoch: "4",
} as const;

async function signedRequest(overrides: Partial<{ timestampSec: string; body: string }> = {}) {
  const bodyBytes = UTF8_ENCODER.encode(overrides.body ?? '{"runId":"run-contract-1"}');
  const timestampSec = overrides.timestampSec ?? TS;
  const signatureHex = await createCanonicalHmacHeader({
    secret: SECRET,
    direction: "worker-to-runner",
    ...request,
    timestampSec,
    bodyBytes,
  });
  return {
    secret: SECRET,
    direction: "worker-to-runner" as const,
    ...request,
    timestampSec,
    bodyBytes,
    signatureHex,
  };
}

function responseBody(status: number, opKey: string, extra: Record<string, unknown> = {}): Uint8Array {
  return UTF8_ENCODER.encode(JSON.stringify({ status, opKey, ...extra }));
}

describe("canonical HMAC contract: directions and input layout", () => {
  test("HMAC_DIRECTIONS has exactly the five ADR-352 directions", () => {
    expect(Object.keys(HMAC_DIRECTIONS).sort()).toEqual(
      [
        "control-plane-to-worker",
        "runner-to-worker",
        "runner-to-worker-response",
        "worker-to-do",
        "worker-to-runner",
      ].sort(),
    );
    expect(DEFAULT_HMAC_DOMAIN).toBe("soleur-factory/v1");
    expect(TIMESTAMP_SKEW_MS).toBe(300_000);
  });

  test("buildCanonicalHmacInput joins the nine fields with LF, uppercases the method, defaults the domain", () => {
    const input = buildCanonicalHmacInput({
      direction: "runner-to-worker-response",
      method: "post",
      path: "/v1/purge",
      timestampSec: TS,
      nonce: "n-1",
      opKey: "purge:abc",
      executionEpoch: "0",
      bodySha256Hex: "f".repeat(64),
    });
    expect(new TextDecoder().decode(input)).toBe(
      ["soleur-factory/v1", "runner-to-worker-response", "POST", "/v1/purge", TS, "n-1", "purge:abc", "0", "f".repeat(64)].join(
        "\n",
      ),
    );
  });

  test("sha256Hex equals node:crypto over the same bytes", async () => {
    const bytes = UTF8_ENCODER.encode("synthetic-bytes");
    expect(await sha256Hex(bytes)).toBe(createHash("sha256").update("synthetic-bytes", "utf8").digest("hex"));
  });
});

describe("verifyCanonicalHmacSignature (nonce-free)", () => {
  test("accepts a valid signature at the signing time and at the skew edge", async () => {
    const req = await signedRequest();
    expect(await verifyCanonicalHmacSignature({ ...req, nowMs: NOW_MS })).toEqual({ ok: true });
    expect(await verifyCanonicalHmacSignature({ ...req, nowMs: NOW_MS + TIMESTAMP_SKEW_MS })).toEqual({ ok: true });
  });

  test("records nothing: the same signed request verifies twice", async () => {
    const req = await signedRequest();
    expect(await verifyCanonicalHmacSignature({ ...req, nowMs: NOW_MS })).toEqual({ ok: true });
    expect(await verifyCanonicalHmacSignature({ ...req, nowMs: NOW_MS })).toEqual({ ok: true });
  });

  test("refuses outside the skew window, a tampered body, a wrong direction and malformed headers", async () => {
    const req = await signedRequest();
    expect(await verifyCanonicalHmacSignature({ ...req, nowMs: NOW_MS + TIMESTAMP_SKEW_MS + 1000 })).toEqual({
      ok: false,
      reason: "timestamp_out_of_window",
    });
    expect(
      await verifyCanonicalHmacSignature({ ...req, bodyBytes: UTF8_ENCODER.encode("{}"), nowMs: NOW_MS }),
    ).toEqual({ ok: false, reason: "invalid_signature" });
    expect(
      await verifyCanonicalHmacSignature({ ...req, direction: "runner-to-worker-response", nowMs: NOW_MS }),
    ).toEqual({ ok: false, reason: "invalid_signature" });
    expect(await verifyCanonicalHmacSignature({ ...req, signatureHex: "zz", nowMs: NOW_MS })).toEqual({
      ok: false,
      reason: "invalid_signature",
    });
    expect(await verifyCanonicalHmacSignature({ ...req, timestampSec: "12x", nowMs: NOW_MS })).toEqual({
      ok: false,
      reason: "invalid_signature",
    });
    expect(await verifyCanonicalHmacSignature({ ...req, nonce: "a\nb", nowMs: NOW_MS })).toEqual({
      ok: false,
      reason: "invalid_signature",
    });
  });
});

describe("S-01: a control character or separator in method, path or domain is refused", () => {
  const separators = [
    ["LF", "\n"],
    ["NUL", "\u0000"],
    ["U+2028", "\u2028"],
  ] as const;
  const fields = ["method", "path", "domain"] as const;

  for (const field of fields) {
    test.each(separators)(`T22: ${field} with %s and a correct signature over it is invalid_signature, without a throw`, async (_name, sep) => {
      const clean = { domain: DEFAULT_HMAC_DOMAIN, method: "POST", path: "/v1/dispatch" };
      const signed = { ...(await signedRequest()), ...clean, [field]: `${clean[field]}${sep}x` };
      const signatureHex = await createCanonicalHmacHeader(signed);
      expect(await verifyCanonicalHmacSignature({ ...signed, signatureHex, nowMs: NOW_MS })).toEqual({
        ok: false,
        reason: "invalid_signature",
      });
    });
  }

  test("T22 control: the same call shape with clean fields verifies", async () => {
    const signed = { ...(await signedRequest()), domain: DEFAULT_HMAC_DOMAIN };
    const signatureHex = await createCanonicalHmacHeader(signed);
    expect(await verifyCanonicalHmacSignature({ ...signed, signatureHex, nowMs: NOW_MS })).toEqual({ ok: true });
  });
});

describe("verifyCanonicalHmacHeader (nonce-store wrapper, unchanged contract)", () => {
  test("records the nonce only after the signature verifies, and refuses a replay", async () => {
    const req = await signedRequest();
    const store = new BoundedNonceStore();
    const tampered = { ...req, bodyBytes: UTF8_ENCODER.encode("{}"), nowMs: NOW_MS, nonceStore: store };
    expect(await verifyCanonicalHmacHeader(tampered)).toEqual({ ok: false, reason: "invalid_signature" });
    expect(store.has(req.nonce, NOW_MS)).toBe(false);
    expect(await verifyCanonicalHmacHeader({ ...req, nowMs: NOW_MS, nonceStore: store })).toEqual({ ok: true });
    expect(store.has(req.nonce, NOW_MS)).toBe(true);
    expect(await verifyCanonicalHmacHeader({ ...req, nowMs: NOW_MS, nonceStore: store })).toEqual({
      ok: false,
      reason: "nonce_replay",
    });
  });
});

describe("verifyCanonicalHmacResponse (T5)", () => {
  async function signed(status: number, body: Uint8Array, req = request, timestampSec = TS) {
    const signatureHex = await signCanonicalHmacResponse({ secret: SECRET, request: req, timestampSec, bodyBytes: body });
    return { signatureHex, timestampSec };
  }

  test("accepts a signed body that binds the HTTP status and the request opKey", async () => {
    const body = responseBody(202, request.opKey);
    const { signatureHex, timestampSec } = await signed(202, body);
    expect(
      await verifyCanonicalHmacResponse({
        secret: SECRET,
        request,
        status: 202,
        timestampSec,
        signatureHex,
        bodyBytes: body,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: true });
  });

  test("signCanonicalHmacResponse equals createCanonicalHmacHeader with the response direction and request fields", async () => {
    const body = responseBody(409, request.opKey, { code: "duplicate_in_flight" });
    const viaHelper = await signCanonicalHmacResponse({ secret: SECRET, request, timestampSec: TS, bodyBytes: body });
    const direct = await createCanonicalHmacHeader({
      secret: SECRET,
      direction: "runner-to-worker-response",
      ...request,
      timestampSec: TS,
      bodyBytes: body,
    });
    expect(viaHelper).toBe(direct);
  });

  test("a missing signature or timestamp header is missing_signature", async () => {
    const body = responseBody(202, request.opKey);
    const base = { secret: SECRET, request, status: 202, bodyBytes: body, nowMs: NOW_MS };
    expect(await verifyCanonicalHmacResponse({ ...base, timestampSec: TS, signatureHex: null })).toEqual({
      ok: false,
      reason: "missing_signature",
    });
    expect(await verifyCanonicalHmacResponse({ ...base, timestampSec: null, signatureHex: "a".repeat(64) })).toEqual({
      ok: false,
      reason: "missing_signature",
    });
  });

  test("a signed body replayed under another HTTP status fails the binding", async () => {
    const body = responseBody(409, request.opKey, { code: "attempt_in_flight" });
    const { signatureHex, timestampSec } = await signed(409, body);
    expect(
      await verifyCanonicalHmacResponse({
        secret: SECRET,
        request,
        status: 202,
        timestampSec,
        signatureHex,
        bodyBytes: body,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: false, reason: "body_binding_mismatch" });
  });

  test("request A's signed response delivered against request B fails verification", async () => {
    const body = responseBody(202, request.opKey);
    const { signatureHex, timestampSec } = await signed(202, body);
    const requestB = { ...request, nonce: "nonce-contract-0002" };
    expect(
      await verifyCanonicalHmacResponse({
        secret: SECRET,
        request: requestB,
        status: 202,
        timestampSec,
        signatureHex,
        bodyBytes: body,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: false, reason: "invalid_signature" });
  });

  test("a body whose opKey differs from the request is refused even with a valid signature", async () => {
    const body = responseBody(202, "run-other:implement:1");
    const { signatureHex, timestampSec } = await signed(202, body);
    expect(
      await verifyCanonicalHmacResponse({
        secret: SECRET,
        request,
        status: 202,
        timestampSec,
        signatureHex,
        bodyBytes: body,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: false, reason: "body_binding_mismatch" });
  });

  test("a non-JSON signed body and a string status are binding mismatches; skew is enforced", async () => {
    const notJson = UTF8_ENCODER.encode("accepted");
    const s1 = await signed(202, notJson);
    expect(
      await verifyCanonicalHmacResponse({ secret: SECRET, request, status: 202, ...s1, bodyBytes: notJson, nowMs: NOW_MS }),
    ).toEqual({ ok: false, reason: "body_binding_mismatch" });
    const stringStatus = UTF8_ENCODER.encode(JSON.stringify({ status: "202", opKey: request.opKey }));
    const s2 = await signed(202, stringStatus);
    expect(
      await verifyCanonicalHmacResponse({ secret: SECRET, request, status: 202, ...s2, bodyBytes: stringStatus, nowMs: NOW_MS }),
    ).toEqual({ ok: false, reason: "body_binding_mismatch" });
    const body = responseBody(202, request.opKey);
    const s3 = await signed(202, body);
    expect(
      await verifyCanonicalHmacResponse({
        secret: SECRET,
        request,
        status: 202,
        ...s3,
        bodyBytes: body,
        nowMs: NOW_MS + TIMESTAMP_SKEW_MS + 1000,
      }),
    ).toEqual({ ok: false, reason: "timestamp_out_of_window" });
  });
});

describe("tenantIdHash: byte-for-byte parity with sha256HexString and the tombstone key", () => {
  test("pins the existing tombstone key for a synthesized tenant (live tombstones keep resolving)", async () => {
    const pinned = "0a96abb33b07ff0e8f48bcc4893e0e7346bff899dd316979517fa06509a49aff"; // printf %s tenant-1 | sha256sum
    expect(await tenantIdHash("tenant-1")).toBe(pinned);
    expect(await buildErasedTenantTombstoneKey("tenant-1")).toBe(`${TOMBSTONE_PREFIX}${pinned}.tombstone`);
    expect(`${TOMBSTONE_PREFIX}${await tenantIdHash("tenant-1")}.tombstone`).toBe(
      await buildErasedTenantTombstoneKey("tenant-1"),
    );
  });

  test("no normalisation: case and whitespace change the hash exactly as sha256HexString does", async () => {
    for (const input of ["tenant-1", "Tenant-1", " tenant-1", "tenant-staging-alpha", "", "ü-tenant"]) {
      expect(await tenantIdHash(input)).toBe(await sha256HexString(input));
    }
    expect(await tenantIdHash("Tenant-1")).not.toBe(await tenantIdHash("tenant-1"));
  });

  test("projectIdHash uses the same unsalted SHA-256 hex", async () => {
    expect(await projectIdHash("proj-1")).toBe(createHash("sha256").update("proj-1", "utf8").digest("hex"));
  });
});
