import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { createHash, createHmac } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { UTF8_ENCODER } from "../src/contracts.ts";
import * as workflowModule from "../src/workflow.ts";
import {
  BoundedNonceStore,
  createCanonicalHmacHeader,
  verifyCanonicalHmacHeader,
  type HmacDirection,
} from "../src/workflow.ts";

/**
 * Guard 4 (plan "Canonical HMAC golden vectors"): the Worker's 9-field canonical HMAC
 * equals a committed, language-neutral fixture whose `expectedHex` was produced by
 * openssl outside repo code, and the fixture's `canonicalInput` equals a reference
 * assembled HERE from the documented field order (independent of `workflow.ts`).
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
}

const FIXTURE_PATH = join(import.meta.dir, "fixtures", "canonical-hmac-golden-vectors.json");
const fixture = JSON.parse(readFileSync(FIXTURE_PATH, "utf8")) as {
  readonly _provenance: Record<string, unknown>;
  readonly vectors: ReadonlyArray<GoldenVector>;
};
const DOCUMENTED_DEFAULT_DOMAIN = "soleur-factory/v1";

/** Independent reference: documented field order, joined by "\n", no trailing newline. */
function referenceCanonicalInput(v: GoldenVector): string {
  const bodyDigest = createHash("sha256").update(v.body, "utf8").digest("hex");
  return [
    v.omitDomainInCall ? DOCUMENTED_DEFAULT_DOMAIN : v.domain,
    v.direction,
    v.method.toUpperCase(),
    v.path,
    v.timestampSec,
    v.nonce,
    v.opKey,
    v.executionEpoch,
    bodyDigest,
  ].join("\n");
}

function canonicalFields(v: GoldenVector): string[] {
  return referenceCanonicalInput(v).split("\n");
}

describe("Guard 4: canonical HMAC golden vectors (Test 13)", () => {
  test("fixture shape: provenance, >=1 vector, structural rules (timestamp, pairwise-distinct fields, domain recorded)", () => {
    expect(typeof fixture._provenance["expectedHexGenerator"]).toBe("string");
    expect(String(fixture._provenance["expectedHexGenerator"])).toContain("openssl dgst -sha256 -hmac");
    expect(fixture.vectors.length).toBeGreaterThanOrEqual(4);
    for (const v of fixture.vectors) {
      expect(v.domain).toBe(DOCUMENTED_DEFAULT_DOMAIN);
      expect(v.timestampSec).toMatch(/^\d{9,12}$/);
      expect(v.expectedHex).toMatch(/^[0-9a-f]{64}$/);
      // Low-entropy synthesized material, below the 32-byte runner credential minimum.
      expect(UTF8_ENCODER.encode(v.hmacMaterial).byteLength).toBeLessThan(32);
      const fields = canonicalFields(v);
      expect(fields.length).toBe(9);
      expect(new Set(fields).size).toBe(9);
    }
    expect(fixture.vectors.some((v) => v.method !== v.method.toUpperCase())).toBe(true);
    expect(fixture.vectors.some((v) => v.body === "")).toBe(true);
  });

  test("(d)/H1 direction coverage equals exported HMAC_DIRECTIONS, and each direction has an omit-domain vector", () => {
    const fixtureDirections = new Set(fixture.vectors.map((v) => v.direction));
    // Namespace read so a missing export fails this assertion, not module linking.
    const exported = new Set(Object.keys(workflowModule.HMAC_DIRECTIONS ?? {}));
    expect(exported.size).toBe(4);
    expect([...fixtureDirections].sort()).toEqual([...exported].sort());
    for (const direction of exported) {
      expect(
        fixture.vectors.some((v) => v.direction === direction && v.omitDomainInCall),
      ).toBe(true);
      expect(
        fixture.vectors.some((v) => v.direction === direction && !v.omitDomainInCall),
      ).toBe(true);
    }
  });

  for (const v of fixture.vectors) {
    const tags = `${v.direction}${v.omitDomainInCall ? ", default domain" : ""}${v.body === "" ? ", empty body" : ""}${v.method !== v.method.toUpperCase() ? ", lowercase method" : ""}`;
    const callFields = () => ({
      ...(v.omitDomainInCall ? {} : { domain: v.domain }),
      secret: v.hmacMaterial,
      direction: v.direction,
      method: v.method,
      path: v.path,
      timestampSec: v.timestampSec,
      nonce: v.nonce,
      opKey: v.opKey,
      executionEpoch: v.executionEpoch,
      bodyBytes: UTF8_ENCODER.encode(v.body),
    });

    // (a), (b) and (c) are separate tests so a mutation of the Worker and a mutation of the
    // fixture each show their own red row (Guard 4 anchor: editing both workflow.ts and the
    // fixture passes (a) but still fails (b)).
    test(`vector ${v.id} (${tags}): (a) Worker createCanonicalHmacHeader == fixture expectedHex`, async () => {
      expect(await createCanonicalHmacHeader(callFields())).toBe(v.expectedHex);
    });

    test(`vector ${v.id} (${tags}): (b) independent reference == fixture canonicalInput, node:crypto HMAC == fixture expectedHex`, () => {
      // (b1) reference pre-image assembled here from the documented field order.
      expect(referenceCanonicalInput(v)).toBe(v.canonicalInput);
      expect(createHash("sha256").update(v.body, "utf8").digest("hex")).toBe(v.bodySha256Hex);
      // (b2) node:crypto HMAC of the fixture pre-image.
      expect(createHmac("sha256", v.hmacMaterial).update(v.canonicalInput, "utf8").digest("hex")).toBe(
        v.expectedHex,
      );
    });

    test(`vector ${v.id} (${tags}): (c) verifyCanonicalHmacHeader accepts at the vector timestamp with a fresh nonce store`, async () => {
      const verified = await verifyCanonicalHmacHeader({
        ...callFields(),
        signatureHex: v.expectedHex,
        nowMs: Number(v.timestampSec) * 1000,
        nonceStore: new BoundedNonceStore(),
      });
      expect(verified).toEqual({ ok: true });
    });
  }
});
