import { describe, expect, it } from "vitest";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import path from "node:path";
import {
  OPENCODE_CANONICAL_PROFILE_VERSION,
  canonicalizeOpencodeValue,
  hashOpencodeCanonicalPayload,
  parseStrictJsonNoDuplicateKeys,
  canonicalizeAndHashRawJson,
  OpencodeCanonicalizationError,
  type OpencodeCanonicalDomain,
} from "../server/opencode-canonicalization";

interface SynthesizedVector {
  id: string;
  domain: OpencodeCanonicalDomain;
  input: unknown;
  expectedCanonical: string;
}

interface VectorFixture {
  schemaVersion: string;
  synthesized: boolean;
  vectors: SynthesizedVector[];
  duplicateKeyRawPayloads: string[];
  malformedRawPayloads: string[];
}

const FIXTURE_PATH = path.join(
  __dirname,
  "fixtures/opencode-canonicalization/vectors.json",
);
const fixture = JSON.parse(readFileSync(FIXTURE_PATH, "utf8")) as VectorFixture;

describe("opencode-canonicalization (RFC 8785 + domain-separated SHA-256 + duplicate-key refusal)", () => {
  it("loads synthesized canonicalization vectors and exposes frozen profile version", () => {
    expect(fixture.synthesized).toBe(true);
    expect(fixture.vectors.length).toBeGreaterThanOrEqual(4);
    expect(OPENCODE_CANONICAL_PROFILE_VERSION).toBe("rfc8785-sha256-v1");
  });

  for (const vec of fixture.vectors) {
    it(`canonicalizes synthesized vector '${vec.id}' identically to RFC 8785`, () => {
      const canonical = canonicalizeOpencodeValue(vec.input);
      expect(canonical).toBe(vec.expectedCanonical);

      const expectedDigest = createHash("sha256")
        .update(`${OPENCODE_CANONICAL_PROFILE_VERSION}\0${vec.domain}\0`, "utf8")
        .update(vec.expectedCanonical, "utf8")
        .digest("hex");

      const result = hashOpencodeCanonicalPayload(vec.domain, vec.input);
      expect(result.profileVersion).toBe(OPENCODE_CANONICAL_PROFILE_VERSION);
      expect(result.domain).toBe(vec.domain);
      expect(result.canonicalJson).toBe(vec.expectedCanonical);
      expect(result.sha256Hex).toBe(expectedDigest);
      expect(result.sha256Hex).toMatch(/^[0-9a-f]{64}$/);
    });
  }

  it("produces distinct digests across domains for identical payloads (domain separation)", () => {
    const payload = { workspaceId: "ws-1", credentialVersion: 1 };
    const binding = hashOpencodeCanonicalPayload("opencode.binding.v1", payload);
    const auth = hashOpencodeCanonicalPayload("opencode.authorization.v1", payload);
    const receipt = hashOpencodeCanonicalPayload("opencode.receipt.v1", payload);
    const usage = hashOpencodeCanonicalPayload("opencode.usage.v1", payload);
    const aad = hashOpencodeCanonicalPayload("opencode.aad.v1", payload);
    const digests = new Set([
      binding.sha256Hex,
      auth.sha256Hex,
      receipt.sha256Hex,
      usage.sha256Hex,
      aad.sha256Hex,
    ]);
    expect(digests.size).toBe(5);
  });

  it("sorts object keys by UTF-16 code units (RFC 8785 §3.2.3), not UTF-8 bytes", () => {
    // U+FB33 (0xFB33) sorts AFTER U+1D11E (surrogate pair 0xD834 0xDD1E) in UTF-16,
    // whereas in UTF-8 / code-point order U+FB33 comes BEFORE U+1D11E.
    const out = canonicalizeOpencodeValue({
      "\ufb33": 2,
      "\ud834\udd1e": 1,
    });
    expect(out).toBe('{"\ud834\udd1e":1,"\ufb33":2}');
  });

  it("rejects non-finite numbers, bigint, undefined values, functions, symbols, and lone surrogates", () => {
    expect(() => canonicalizeOpencodeValue({ n: Number.NaN })).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue({ n: Number.POSITIVE_INFINITY })).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue({ n: Number.NEGATIVE_INFINITY })).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue({ u: undefined })).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue([undefined])).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue({ b: BigInt(1) })).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue({ s: "\ud800" })).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue({ "\udfff": "bad-key" })).toThrow(
      OpencodeCanonicalizationError,
    );
  });

  it("rejects circular object references and excessive nesting depth", () => {
    const cyclic: Record<string, unknown> = {};
    cyclic.self = cyclic;
    expect(() => canonicalizeOpencodeValue(cyclic)).toThrow(
      OpencodeCanonicalizationError,
    );

    let deep: unknown = 1;
    for (let i = 0; i < 80; i++) {
      deep = { child: deep };
    }
    expect(() => canonicalizeOpencodeValue(deep)).toThrow(
      OpencodeCanonicalizationError,
    );
  });

  it("rejects raw JSON payloads containing duplicate keys (including escaped-unicode collisions)", () => {
    for (const raw of fixture.duplicateKeyRawPayloads) {
      expect(() => parseStrictJsonNoDuplicateKeys(raw)).toThrow(
        OpencodeCanonicalizationError,
      );
      expect(() =>
        canonicalizeAndHashRawJson("opencode.binding.v1", raw),
      ).toThrow(OpencodeCanonicalizationError);
    }
  });

  it("rejects malformed raw JSON payloads fail-closed", () => {
    for (const raw of fixture.malformedRawPayloads) {
      expect(() => parseStrictJsonNoDuplicateKeys(raw)).toThrow(
        OpencodeCanonicalizationError,
      );
    }
  });

  it("parses and canonicalizes valid raw JSON without duplicate keys", () => {
    const raw = '{"b": 2, "a": [1, {"d": false, "c": true}]}';
    const res = canonicalizeAndHashRawJson("opencode.binding.v1", raw);
    expect(res.canonicalJson).toBe('{"a":[1,{"c":true,"d":false}],"b":2}');
    expect(res.sha256Hex).toMatch(/^[0-9a-f]{64}$/);
  });

  it("rejects non-plain objects (Date, Map, Set, class instances) instead of coercing", () => {
    expect(() => canonicalizeOpencodeValue({ d: new Date() })).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue(new Map())).toThrow(
      OpencodeCanonicalizationError,
    );
    expect(() => canonicalizeOpencodeValue(new Set())).toThrow(
      OpencodeCanonicalizationError,
    );
  });
});
