import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

import { UTF8_ENCODER } from "../../factory-orchestrator/contract/bytes.ts";
import * as canonical from "../../factory-orchestrator/contract/canonical-hmac.ts";
import {
  buildCanonicalHmacInput,
  createCanonicalHmacHeader,
  signCanonicalHmacResponse,
  verifyCanonicalHmacResponse,
  verifyCanonicalHmacSignature,
  type HmacDirection,
} from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { MIN_RUNNER_SECRET_BYTES } from "../../factory-orchestrator/contract/runner-wire.ts";

/**
 * Guard 5 (ADR-352 D4): the runner produces and verifies every vector in the one shared
 * fixture, through the contract module itself (never a local copy).
 */

interface GoldenVector {
  readonly id: string;
  readonly omitDomainInCall: boolean;
  readonly domain: string;
  readonly direction: HmacDirection;
  readonly method: string;
  readonly path: string;
  readonly timestampSec: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  readonly body: string;
  readonly bodySha256Hex: string;
  readonly hmacMaterial: string;
  readonly canonicalInput: string;
  readonly expectedHex: string;
  readonly credentialGrade: boolean;
}

const CONTRACT_DIR = resolve(import.meta.dir, "..", "..", "factory-orchestrator", "contract");
const FIXTURE_PATH = join(CONTRACT_DIR, "fixtures", "canonical-hmac-golden-vectors.json");
/** Committed count floor (Guard 5 row 2); adding a vector raises it in the same diff. */
const VECTOR_COUNT_FLOOR = 18;
const fixture = JSON.parse(readFileSync(FIXTURE_PATH, "utf8")) as { readonly vectors: ReadonlyArray<GoldenVector> };

describe("Guard 5: golden-vector conformance on the runner side (FR-4)", () => {
  test("the contract module this suite imports resolves into apps/factory-orchestrator/contract/ (row 4)", () => {
    const source = readFileSync(join(import.meta.dir, "golden-vectors.test.ts"), "utf8");
    const specs = [...source.matchAll(/from\s+"([^"]+canonical-hmac\.ts)"/g)].map((m) => m[1] ?? "");
    expect(specs.length).toBeGreaterThan(0);
    for (const spec of specs) expect(dirname(resolve(import.meta.dir, spec))).toBe(CONTRACT_DIR);
  });

  test("count floor, direction set equal to HMAC_DIRECTIONS, and credentialGrade vectors for every direction", () => {
    expect(fixture.vectors.length).toBeGreaterThanOrEqual(VECTOR_COUNT_FLOOR);
    const directions = new Set(fixture.vectors.map((v) => v.direction));
    expect([...directions].sort()).toEqual(Object.keys(canonical.HMAC_DIRECTIONS).sort());
    for (const d of Object.keys(canonical.HMAC_DIRECTIONS)) {
      expect(fixture.vectors.some((v) => v.direction === d && v.credentialGrade) ? d : `${d} lacks a credentialGrade vector`).toBe(d);
    }
    for (const v of fixture.vectors) {
      const bytes = UTF8_ENCODER.encode(v.hmacMaterial).byteLength;
      if (v.credentialGrade) expect(bytes).toBeGreaterThanOrEqual(MIN_RUNNER_SECRET_BYTES);
    }
  });

  for (const v of fixture.vectors) {
    test(`${v.id}: canonical input, signature and verification match`, async () => {
      const bodyBytes = UTF8_ENCODER.encode(v.body);
      expect(createHash("sha256").update(v.body, "utf8").digest("hex")).toBe(v.bodySha256Hex);
      const fields = {
        direction: v.direction,
        method: v.method,
        path: v.path,
        timestampSec: v.timestampSec,
        nonce: v.nonce,
        opKey: v.opKey,
        executionEpoch: v.executionEpoch,
      };
      const domain = v.omitDomainInCall ? {} : { domain: v.domain };
      const pre = buildCanonicalHmacInput({ ...domain, ...fields, bodySha256Hex: v.bodySha256Hex });
      expect(new TextDecoder().decode(pre)).toBe(v.canonicalInput);
      const hex = await createCanonicalHmacHeader({ ...domain, ...fields, secret: v.hmacMaterial, bodyBytes });
      expect(hex).toBe(v.expectedHex);
      const nowMs = Number(v.timestampSec) * 1000;
      const ok = await verifyCanonicalHmacSignature({ ...domain, ...fields, secret: v.hmacMaterial, bodyBytes, signatureHex: v.expectedHex, nowMs });
      expect(ok).toEqual({ ok: true });
      const flipped = v.expectedHex.slice(0, -1) + (v.expectedHex.endsWith("0") ? "1" : "0");
      const bad = await verifyCanonicalHmacSignature({ ...domain, ...fields, secret: v.hmacMaterial, bodyBytes, signatureHex: flipped, nowMs });
      expect(bad.ok).toBe(false);
      if (v.direction === "runner-to-worker-response") {
        const status = (JSON.parse(v.body) as { status: number }).status;
        const request = { method: v.method, path: v.path, nonce: v.nonce, opKey: v.opKey, executionEpoch: v.executionEpoch };
        const signed = await signCanonicalHmacResponse({ ...domain, secret: v.hmacMaterial, request, timestampSec: v.timestampSec, bodyBytes });
        expect(signed).toBe(v.expectedHex);
        const verdict = await verifyCanonicalHmacResponse({
          ...domain,
          secret: v.hmacMaterial,
          request,
          status,
          timestampSec: v.timestampSec,
          signatureHex: v.expectedHex,
          bodyBytes,
          nowMs,
        });
        expect(verdict).toEqual({ ok: true });
      }
    });
  }
});
