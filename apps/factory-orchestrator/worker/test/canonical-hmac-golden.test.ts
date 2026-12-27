import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { createHash, createHmac } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { UTF8_ENCODER } from "../../contract/bytes.ts";
import * as canonicalHmacModule from "../../contract/canonical-hmac.ts";
import {
  BoundedNonceStore,
  createCanonicalHmacHeader,
  verifyCanonicalHmacHeader,
  type HmacDirection,
} from "../../contract/canonical-hmac.ts";
import { MIN_RUNNER_SECRET_BYTES } from "../../contract/runner-wire.ts";

/**
 * Guard 4 (plan "Canonical HMAC golden vectors"; ADR-352 Guard 5): the shared contract's
 * 9-field canonical HMAC equals a committed, language-neutral fixture whose `expectedHex`
 * was produced by openssl outside repo code, and the fixture's `canonicalInput` equals a
 * reference assembled HERE from the documented field order (independent of
 * `contract/canonical-hmac.ts`). The runner suite reads the same fixture.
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

const FIXTURE_PATH = join(import.meta.dir, "..", "..", "contract", "fixtures", "canonical-hmac-golden-vectors.json");
/** The committed vector ids (Guard 5 row 2): adding, removing or swapping a vector changes this in the same diff. */
const VECTOR_IDS: ReadonlyArray<string> = [
  "w2r-01", "w2r-02", "r2w-01", "r2w-02", "w2d-01", "w2d-02",
  "c2w-01", "c2w-02", "cg-w2r-01", "cg-r2w-01", "cg-w2d-01", "cg-c2w-01",
  "cg-r2wr-01", "r2wr-01", "r2wr-02", "purge-req-01", "purge-200-01", "privacy-erase-01",
];
/** ADR-352 D4 credential-path minimum: the runner refuses any secret shorter than this. */
const CREDENTIAL_GRADE_MIN_BYTES = MIN_RUNNER_SECRET_BYTES;
const fixture = JSON.parse(readFileSync(FIXTURE_PATH, "utf8")) as {
  readonly _provenance: Record<string, unknown>;
  readonly vectors: ReadonlyArray<GoldenVector>;
};
const DOCUMENTED_DEFAULT_DOMAIN = "soleur-factory/v1";
const DOCUMENTED_PRIVACY_DOMAIN = "soleur-factory/v1/privacy";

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
    expect(fixture.vectors.map((v) => v.id)).toEqual([...VECTOR_IDS]);
    expect(new Set(VECTOR_IDS).size).toBe(VECTOR_IDS.length);
    for (const v of fixture.vectors) {
      // Closed set of domains: one privacy vector, everything else on the default domain.
      expect(v.domain).toBe(v.id === "privacy-erase-01" ? DOCUMENTED_PRIVACY_DOMAIN : DOCUMENTED_DEFAULT_DOMAIN);
      expect(v.timestampSec).toMatch(/^\d{9,12}$/);
      expect(v.expectedHex).toMatch(/^[0-9a-f]{64}$/);
      expect(typeof v.credentialGrade).toBe("boolean");
      const materialBytes = UTF8_ENCODER.encode(v.hmacMaterial).byteLength;
      if (v.credentialGrade) {
        // ADR-352 D4: credential-path vectors carry synthesized material at or above the runner minimum.
        expect(materialBytes).toBeGreaterThanOrEqual(CREDENTIAL_GRADE_MIN_BYTES);
      } else {
        // Low-entropy synthesized material, below the 32-byte runner credential minimum.
        expect(materialBytes).toBeLessThan(CREDENTIAL_GRADE_MIN_BYTES);
      }
      const fields = canonicalFields(v);
      expect(fields.length).toBe(9);
      expect(new Set(fields).size).toBe(9);
    }
    expect(fixture.vectors.some((v) => v.method !== v.method.toUpperCase())).toBe(true);
    expect(fixture.vectors.some((v) => v.body === "")).toBe(true);
    expect(fixture.vectors.filter((v) => v.domain === DOCUMENTED_PRIVACY_DOMAIN).map((v) => v.id)).toEqual(["privacy-erase-01"]);
  });

  test("(d)/H1 direction coverage equals exported HMAC_DIRECTIONS, and each direction has an omit-domain vector", () => {
    const fixtureDirections = new Set(fixture.vectors.map((v) => v.direction));
    // Namespace read so a missing export fails this assertion, not module linking.
    const exported = new Set(Object.keys(canonicalHmacModule.HMAC_DIRECTIONS ?? {}));
    expect(exported.size).toBe(5);
    expect([...fixtureDirections].sort()).toEqual([...exported].sort());
    for (const direction of exported) {
      expect(
        fixture.vectors.some((v) => v.direction === direction && v.omitDomainInCall),
      ).toBe(true);
      expect(
        fixture.vectors.some((v) => v.direction === direction && !v.omitDomainInCall),
      ).toBe(true);
      // ADR-352 D4 / FR-3: every direction has at least one credential-grade vector.
      expect(fixture.vectors.some((v) => v.direction === direction && v.credentialGrade)).toBe(true);
    }
  });

  test("ADR-352 D5 / FR-3: signed 202, signed 409, purge request and signed purge 200 vectors are present", () => {
    const responses = fixture.vectors.filter((v) => v.direction === "runner-to-worker-response");
    const bodyOf = (v: GoldenVector): Record<string, unknown> => {
      const parsed: unknown = JSON.parse(v.body);
      if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) throw new Error(`${v.id}: body not a record`);
      return Object.fromEntries(Object.entries(parsed));
    };
    // Every response body binds the numeric status and the request's opKey (T5).
    for (const v of responses) {
      const body = bodyOf(v);
      expect(typeof body["status"]).toBe("number");
      expect(body["opKey"]).toBe(v.opKey);
    }
    expect(responses.some((v) => v.path === "/v1/dispatch" && bodyOf(v)["status"] === 202)).toBe(true);
    expect(
      responses.some(
        (v) => v.path === "/v1/dispatch" && bodyOf(v)["status"] === 409 && typeof bodyOf(v)["code"] === "string",
      ),
    ).toBe(true);
    const purgeRequest = fixture.vectors.find(
      (v) => v.direction === "worker-to-runner" && v.path === "/v1/purge",
    );
    expect(purgeRequest).toBeDefined();
    expect(purgeRequest!.credentialGrade).toBe(true);
    expect(purgeRequest!.executionEpoch).toBe("0");
    const purgeHash = bodyOf(purgeRequest!)["tenantIdHash"];
    expect(typeof purgeHash).toBe("string");
    expect(String(purgeHash)).toMatch(/^[0-9a-f]{64}$/);
    expect(purgeRequest!.opKey).toBe(`purge:${String(purgeHash)}`);
    const purge200 = responses.find((v) => v.path === "/v1/purge" && bodyOf(v)["status"] === 200);
    expect(purge200).toBeDefined();
    expect(purge200!.credentialGrade).toBe(true);
    // The response echoes the request's nonce, opKey and executionEpoch.
    expect(purge200!.nonce).toBe(purgeRequest!.nonce);
    expect(purge200!.opKey).toBe(purgeRequest!.opKey);
    expect(purge200!.executionEpoch).toBe("0");
    expect(bodyOf(purge200!)["tenantIdHash"]).toBe(purgeHash);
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
    // fixture each show their own red row (Guard 4 anchor: editing both contract/canonical-hmac.ts and the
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
