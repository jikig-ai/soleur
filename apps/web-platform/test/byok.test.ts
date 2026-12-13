import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { createCipheriv, hkdfSync, randomBytes } from "node:crypto";
import {
  BYOK_ENVELOPE_ALGORITHMS,
  BYOK_ENVELOPE_HEADER_LENGTH,
  BYOK_ENVELOPE_MAGIC,
  BYOK_ENVELOPE_VERSION,
  decryptKey,
  decryptKeyLegacy,
  encryptKey,
  inspectByokEnvelope,
  zeroize,
} from "../server/byok";

const TEST_USER_A = "550e8400-e29b-41d4-a716-446655440000";
const TEST_USER_B = "660e8400-e29b-41d4-a716-446655440001";
const DEV_MASTER_KEY = Buffer.from(
  "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  "hex",
);

let origByokEnvelopeV1: string | undefined;
let origByokEncryptionKey: string | undefined;

beforeEach(() => {
  origByokEnvelopeV1 = process.env.BYOK_ENVELOPE_V1;
  origByokEncryptionKey = process.env.BYOK_ENCRYPTION_KEY;
  delete process.env.BYOK_ENVELOPE_V1;
  delete process.env.BYOK_ENCRYPTION_KEY;
});

afterEach(() => {
  if (origByokEnvelopeV1 === undefined) {
    delete process.env.BYOK_ENVELOPE_V1;
  } else {
    process.env.BYOK_ENVELOPE_V1 = origByokEnvelopeV1;
  }
  if (origByokEncryptionKey === undefined) {
    delete process.env.BYOK_ENCRYPTION_KEY;
  } else {
    process.env.BYOK_ENCRYPTION_KEY = origByokEncryptionKey;
  }
});

describe("BYOK encryption round-trip", () => {
  test("encrypts and decrypts a key correctly with HKDF", () => {
    const plaintext = "sk-ant-api03-test-key-1234567890";
    const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);
    const decrypted = decryptKey(encrypted, iv, tag, TEST_USER_A);
    // PR-B §1.4.2: decryptKey returns Buffer; toString("utf8") is the
    // explicit boundary call.
    expect(decrypted.toString("utf8")).toBe(plaintext);
  });

  test("base64 round-trip matches app data flow", () => {
    const plaintext = "sk-ant-api03-another-key";
    const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);

    // Save path: Buffer -> base64 string (as stored in DB)
    const storedEncrypted = encrypted.toString("base64");
    const storedIv = iv.toString("base64");
    const storedTag = tag.toString("base64");

    // Read path: base64 string -> Buffer (as read from DB)
    const decrypted = decryptKey(
      Buffer.from(storedEncrypted, "base64"),
      Buffer.from(storedIv, "base64"),
      Buffer.from(storedTag, "base64"),
      TEST_USER_A,
    );
    expect(decrypted.toString("utf8")).toBe(plaintext);
  });
});

describe("HKDF per-user isolation", () => {
  test("different users produce different ciphertext for same plaintext", () => {
    const plaintext = "sk-ant-api03-shared-key";
    const resultA = encryptKey(plaintext, TEST_USER_A);
    const resultB = encryptKey(plaintext, TEST_USER_B);

    // Derived keys differ, so even if IVs happened to match, ciphertext would differ
    // But IVs are random too, so both encrypted outputs and IVs should differ
    expect(resultA.encrypted.equals(resultB.encrypted)).toBe(false);
  });

  test("decrypting with wrong user ID fails", () => {
    const plaintext = "sk-ant-api03-user-a-key";
    const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);

    expect(() => decryptKey(encrypted, iv, tag, TEST_USER_B)).toThrow();
  });

  test("HKDF derivation is deterministic", () => {
    const plaintext = "sk-ant-api03-determinism-test";
    // Encrypt twice with same user — derived key is the same,
    // but ciphertext differs (random IV). Both decrypt correctly.
    const result1 = encryptKey(plaintext, TEST_USER_A);
    const result2 = encryptKey(plaintext, TEST_USER_A);

    expect(decryptKey(result1.encrypted, result1.iv, result1.tag, TEST_USER_A).toString("utf8")).toBe(plaintext);
    expect(decryptKey(result2.encrypted, result2.iv, result2.tag, TEST_USER_A).toString("utf8")).toBe(plaintext);
  });
});

describe("legacy decryption (v1 migration path)", () => {
  test("decryptKeyLegacy decrypts without HKDF (raw master key)", () => {
    // Simulate a v1 row: encrypted with raw master key (no userId)
    const masterKey = Buffer.from(
      "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
      "hex",
    );
    const plaintext = "sk-ant-api03-legacy-key";
    const iv = randomBytes(12);
    const cipher = createCipheriv("aes-256-gcm", masterKey, iv);
    const encrypted = Buffer.concat([
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    const decrypted = decryptKeyLegacy(encrypted, iv, tag);
    expect(decrypted.toString("utf8")).toBe(plaintext);
  });

  test("v1 legacy key cannot be decrypted with HKDF-derived key", () => {
    const masterKey = Buffer.from(
      "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
      "hex",
    );
    const plaintext = "sk-ant-api03-legacy-key";
    const iv = randomBytes(12);
    const cipher = createCipheriv("aes-256-gcm", masterKey, iv);
    const encrypted = Buffer.concat([
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    // HKDF-derived key should NOT decrypt a v1 row
    expect(() => decryptKey(encrypted, iv, tag, TEST_USER_A)).toThrow();
  });

  test("decryptKeyLegacy rejects SBYK-versioned envelopes fail-closed", () => {
    process.env.BYOK_ENVELOPE_V1 = "1";
    const { encrypted, iv, tag } = encryptKey(
      "sk-ant-api03-versioned-secret",
      TEST_USER_A,
    );
    expect(() => decryptKeyLegacy(encrypted, iv, tag)).toThrow(
      "BYOK versioned envelope cannot be decrypted with legacy v1 key",
    );
  });

  test("decryptKeyLegacy rejects truncated SBYK magic prefix fail-closed", () => {
    const iv = randomBytes(12);
    const tag = randomBytes(16);
    expect(() =>
      decryptKeyLegacy(Buffer.from("SBYK", "ascii"), iv, tag),
    ).toThrow(
      "BYOK versioned envelope cannot be decrypted with legacy v1 key",
    );
  });
});

describe("BYOK versioned envelope (SBYK)", () => {
  test("exports immutable wire contract constants", () => {
    expect(BYOK_ENVELOPE_MAGIC).toBe("SBYK");
    expect(BYOK_ENVELOPE_HEADER_LENGTH).toBe(8);
    expect(BYOK_ENVELOPE_VERSION).toBe(1);
    expect(BYOK_ENVELOPE_ALGORITHMS[1]).toBe("aes-256-gcm-hkdf-sha256");
    expect(Object.isFrozen(BYOK_ENVELOPE_ALGORITHMS)).toBe(true);
  });

  test("expand-phase default (BYOK_ENVELOPE_V1 unset, '0', or 'true') emits unprefixed ciphertext", () => {
    for (const flagVal of [undefined, "0", "true"]) {
      if (flagVal === undefined) {
        delete process.env.BYOK_ENVELOPE_V1;
      } else {
        process.env.BYOK_ENVELOPE_V1 = flagVal;
      }
      const plaintext = "sk-ant-api03-default-expand-key";
      const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);

      expect(inspectByokEnvelope(encrypted)).toBeNull();
      expect(decryptKey(encrypted, iv, tag, TEST_USER_A).toString("utf8")).toBe(
        plaintext,
      );
    }
  });

  test("BYOK_ENVELOPE_V1=1 writes SBYK 8-byte header and decrypts unconditionally after flag is unset", () => {
    process.env.BYOK_ENVELOPE_V1 = "1";
    const plaintext = "sk-ant-api03-sbyk-roundtrip-key";
    const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);

    expect(encrypted.subarray(0, 4).toString("ascii")).toBe("SBYK");
    expect(encrypted.readUInt8(4)).toBe(1);
    expect(encrypted.readUInt8(5)).toBe(1);
    expect(encrypted.readUInt16BE(6)).toBe(0);
    expect(inspectByokEnvelope(encrypted)).toEqual({
      version: 1,
      algorithmId: 1,
      algorithm: "aes-256-gcm-hkdf-sha256",
    });

    // Reader is always-on even when writer flag is turned off (rollback safety)
    delete process.env.BYOK_ENVELOPE_V1;
    expect(decryptKey(encrypted, iv, tag, TEST_USER_A).toString("utf8")).toBe(
      plaintext,
    );
  });

  test("round-trips empty string, 1-byte, multi-byte UTF-8, and 4 KiB payloads with cross-user isolation", () => {
    process.env.BYOK_ENVELOPE_V1 = "1";
    const cases = ["", "x", "sk-ant-key-\u00e9-\ud83d\udd11-\u65e5\u672c\u8a9e", "k".repeat(4096)];

    for (const plaintext of cases) {
      const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);
      if (plaintext === "") {
        expect(encrypted.length).toBe(BYOK_ENVELOPE_HEADER_LENGTH);
      }
      expect(inspectByokEnvelope(encrypted)).toEqual({
        version: 1,
        algorithmId: 1,
        algorithm: "aes-256-gcm-hkdf-sha256",
      });
      expect(decryptKey(encrypted, iv, tag, TEST_USER_A).toString("utf8")).toBe(
        plaintext,
      );
      expect(() => decryptKey(encrypted, iv, tag, TEST_USER_B)).toThrow();
    }
  });

  test("pre-envelope v2 raw HKDF ciphertext continues to decrypt identically", () => {
    const plaintext = "sk-ant-api03-pre-envelope-v2-key";
    const derivedKey = Buffer.from(
      hkdfSync(
        "sha256",
        DEV_MASTER_KEY,
        Buffer.alloc(0),
        "soleur:byok:" + TEST_USER_A,
        32,
      ),
    );
    const iv = randomBytes(12);
    const cipher = createCipheriv("aes-256-gcm", derivedKey, iv, {
      authTagLength: 16,
    });
    const encrypted = Buffer.concat([
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    expect(inspectByokEnvelope(encrypted)).toBeNull();
    expect(decryptKey(encrypted, iv, tag, TEST_USER_A).toString("utf8")).toBe(
      plaintext,
    );
  });

  test("SBYK base64 DB round-trip and zeroize isolation (non-empty and empty plaintext)", () => {
    process.env.BYOK_ENVELOPE_V1 = "1";
    for (const plaintext of ["sk-ant-api03-sbyk-b64-key", ""]) {
      const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);
      const encoded = Buffer.from(encrypted.toString("base64"), "base64");
      const snapshot = Buffer.from(encoded);
      const decrypted = decryptKey(
        encoded,
        Buffer.from(iv.toString("base64"), "base64"),
        Buffer.from(tag.toString("base64"), "base64"),
        TEST_USER_A,
      );
      expect(decrypted.toString("utf8")).toBe(plaintext);
      zeroize(decrypted);
      expect(decrypted.every((b) => b === 0)).toBe(true);
      expect(encoded.equals(snapshot)).toBe(true);
    }
  });

  test("pins the full 8-byte AAD wire contract independently and rejects 16-byte IV / truncated tag / prepended header", () => {
    const derivedKey = Buffer.from(
      hkdfSync(
        "sha256",
        DEV_MASTER_KEY,
        Buffer.alloc(0),
        "soleur:byok:" + TEST_USER_A,
        32,
      ),
    );
    const header = Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x00, 0x00]);
    const plaintext = "sk-ant-api03-wire-contract-secret";

    // Independent 8-byte AAD encryption decrypts via decryptKey
    const iv12 = randomBytes(12);
    const c8 = createCipheriv("aes-256-gcm", derivedKey, iv12, {
      authTagLength: 16,
    });
    c8.setAAD(header);
    const ct8 = Buffer.concat([header, c8.update(plaintext, "utf8"), c8.final()]);
    const tag8 = c8.getAuthTag();
    expect(decryptKey(ct8, iv12, tag8, TEST_USER_A).toString("utf8")).toBe(
      plaintext,
    );

    // 4-byte AAD ("SBYK" only) MUST fail verification (pins all 8 header bytes in AAD)
    const c4 = createCipheriv("aes-256-gcm", derivedKey, iv12, {
      authTagLength: 16,
    });
    c4.setAAD(Buffer.from("SBYK", "ascii"));
    const ct4 = Buffer.concat([header, c4.update(plaintext, "utf8"), c4.final()]);
    const tag4 = c4.getAuthTag();
    expect(() => decryptKey(ct4, iv12, tag4, TEST_USER_A)).toThrow();

    // Validly encrypted 16-byte-IV SBYK v1 payload MUST be refused by explicit IV-length guard
    const badIv = randomBytes(16);
    const cBadIv = createCipheriv("aes-256-gcm", derivedKey, badIv, {
      authTagLength: 16,
    });
    cBadIv.setAAD(header);
    const ctBadIv = Buffer.concat([
      header,
      cBadIv.update(plaintext, "utf8"),
      cBadIv.final(),
    ]);
    const tagBadIv = cBadIv.getAuthTag();
    expect(() => decryptKey(ctBadIv, badIv, tagBadIv, TEST_USER_A)).toThrow(
      "Malformed BYOK envelope: invalid IV length",
    );

    // Truncated auth tag (<16 bytes) fails closed on SBYK v1
    expect(() =>
      decryptKey(ct8, iv12, tag8.subarray(0, 12), TEST_USER_A),
    ).toThrow();

    // Prepending SBYK v1 header onto an unprefixed v2 ciphertext fails GCM AAD verification
    delete process.env.BYOK_ENVELOPE_V1;
    const unprefixed = encryptKey(plaintext, TEST_USER_A);
    const forged = Buffer.concat([header, unprefixed.encrypted]);
    expect(() =>
      decryptKey(forged, unprefixed.iv, unprefixed.tag, TEST_USER_A),
    ).toThrow();
  });

  test("header bytes are AAD-bound and stripping or tampering fails closed without silent fallback", () => {
    process.env.BYOK_ENVELOPE_V1 = "1";
    const plaintext = "sk-ant-api03-aad-bound-secret";
    const { encrypted, iv, tag } = encryptKey(plaintext, TEST_USER_A);

    // Flip each byte of the header (magic, version, algId, reserved)
    for (let offset = 0; offset < BYOK_ENVELOPE_HEADER_LENGTH; offset++) {
      const tampered = Buffer.from(encrypted);
      tampered[offset] = (tampered[offset] ?? 0) ^ 0x01;
      expect(() => decryptKey(tampered, iv, tag, TEST_USER_A)).toThrow();
    }

    // Stripping the 8-byte header must fail GCM verification (AAD mismatch, never decrypt as unprefixed)
    const stripped = encrypted.subarray(BYOK_ENVELOPE_HEADER_LENGTH);
    expect(() => decryptKey(stripped, iv, tag, TEST_USER_A)).toThrow();
  });

  test("malformed or unknown SBYK headers throw exact static errors without leaking ciphertext or keys", () => {
    const iv = randomBytes(12);
    const tag = randomBytes(16);
    const secretSentinel = "SECRET_SENTINEL_DO_NOT_LEAK";
    const secretTail = Buffer.from(secretSentinel, "utf8");

    const malformedCases: readonly (readonly [Buffer, string])[] = [
      // Truncated (4..7 bytes)
      [
        Buffer.from("SBYK", "ascii"),
        "Malformed BYOK envelope: truncated header",
      ],
      [
        Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01]),
        "Malformed BYOK envelope: truncated header",
      ],
      [
        Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x00]),
        "Malformed BYOK envelope: truncated header",
      ],
      // Unknown version (0x02)
      [
        Buffer.concat([
          Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x02, 0x01, 0x00, 0x00]),
          secretTail,
        ]),
        "Unsupported BYOK envelope version",
      ],
      // Unknown algorithm ID (0x02)
      [
        Buffer.concat([
          Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x02, 0x00, 0x00]),
          secretTail,
        ]),
        "Unsupported BYOK envelope algorithm",
      ],
      // Prototype-key algorithm ID check (0x00)
      [
        Buffer.concat([
          Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x00, 0x00, 0x00]),
          secretTail,
        ]),
        "Unsupported BYOK envelope algorithm",
      ],
      // Non-zero reserved bytes (0x0001 and 0x0100)
      [
        Buffer.concat([
          Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x00, 0x01]),
          secretTail,
        ]),
        "Malformed BYOK envelope: non-zero reserved bytes",
      ],
      [
        Buffer.concat([
          Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x01, 0x00]),
          secretTail,
        ]),
        "Malformed BYOK envelope: non-zero reserved bytes",
      ],
    ];

    for (const [buf, expectedMsg] of malformedCases) {
      let inspectErr: unknown;
      try {
        inspectByokEnvelope(buf);
      } catch (err) {
        inspectErr = err;
      }
      expect(inspectErr).toBeInstanceOf(Error);
      expect(inspectErr).not.toBeInstanceOf(TypeError);
      if (!(inspectErr instanceof Error)) {
        throw new Error("Expected inspectByokEnvelope to throw an Error");
      }
      expect(inspectErr.message).toBe(expectedMsg);
      expect(inspectErr.message).not.toContain(secretSentinel);
      expect(inspectErr.message).not.toContain("0123456789abcdef");

      let decryptErr: unknown;
      try {
        decryptKey(buf, iv, tag, TEST_USER_A);
      } catch (err) {
        decryptErr = err;
      }
      expect(decryptErr).toBeInstanceOf(Error);
      expect(decryptErr).not.toBeInstanceOf(TypeError);
      if (!(decryptErr instanceof Error)) {
        throw new Error("Expected decryptKey to throw an Error");
      }
      expect(decryptErr.message).toBe(expectedMsg);
      expect(decryptErr.message).not.toContain(secretSentinel);
      expect(decryptErr.message).not.toContain("0123456789abcdef");
    }
  });
});
