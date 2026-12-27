import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { createCipheriv, hkdfSync } from "node:crypto";
import {
  BYOK_ENVELOPE_ALGORITHMS,
  BYOK_ENVELOPE_HEADER_LENGTH,
  BYOK_ENVELOPE_MAGIC,
  BYOK_ENVELOPE_VERSION,
  decryptKey,
  decryptKeyLegacy,
  decryptOpencodeBrokerKey,
  encryptKey,
  encryptOpencodeBrokerKey,
  inspectByokEnvelope,
  zeroize,
  type OpencodeBrokerEnvelopeAad,
} from "../server/byok";

const TEST_USER_A = "550e8400-e29b-41d4-a716-446655440000";
const TEST_USER_B = "660e8400-e29b-41d4-a716-446655440001";
const DEV_MASTER_KEY_HEX =
  "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const DEV_MASTER_KEY = Buffer.from(DEV_MASTER_KEY_HEX, "hex");
const FIXED_IV_12 = Buffer.from("000102030405060708090a0b", "hex");
const FIXED_IV_12_ALT = Buffer.from("101112131415161718191a1b", "hex");
const FIXED_IV_16 = Buffer.from("000102030405060708090a0b0c0d0e0f", "hex");
const FIXED_TAG_16 = Buffer.from("a0a1a2a3a4a5a6a7a8a9aaabacadaeaf", "hex");
const SBYK_V1_ALG1_HEADER = Buffer.from([
  0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x00, 0x00,
]);

function deriveTestUserKey(userId: string): Buffer {
  return Buffer.from(
    hkdfSync(
      "sha256",
      DEV_MASTER_KEY,
      Buffer.alloc(0),
      "soleur:byok:" + userId,
      32,
    ),
  );
}

let origByokEncryptionKey: string | undefined;

beforeEach(() => {
  origByokEncryptionKey = process.env.BYOK_ENCRYPTION_KEY;
  process.env.BYOK_ENCRYPTION_KEY = DEV_MASTER_KEY_HEX;
});

afterEach(() => {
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
    const plaintext = "sk-ant-api03-legacy-key";
    const cipher = createCipheriv("aes-256-gcm", DEV_MASTER_KEY, FIXED_IV_12);
    const encrypted = Buffer.concat([
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    const decrypted = decryptKeyLegacy(encrypted, FIXED_IV_12, tag);
    expect(decrypted.toString("utf8")).toBe(plaintext);
  });

  test("v1 legacy key cannot be decrypted with HKDF-derived key", () => {
    const plaintext = "sk-ant-api03-legacy-key";
    const cipher = createCipheriv("aes-256-gcm", DEV_MASTER_KEY, FIXED_IV_12);
    const encrypted = Buffer.concat([
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    // HKDF-derived key should NOT decrypt a v1 row
    expect(() => decryptKey(encrypted, FIXED_IV_12, tag, TEST_USER_A)).toThrow();
  });

  test("decryptKeyLegacy rejects SBYK-versioned envelopes fail-closed", () => {
    const { encrypted, iv, tag } = encryptKey(
      "sk-ant-api03-versioned-secret",
      TEST_USER_A,
    );
    expect(() => decryptKeyLegacy(encrypted, iv, tag)).toThrow(
      "BYOK versioned envelope cannot be decrypted with legacy v1 key",
    );
  });

  test("decryptKeyLegacy rejects truncated SBYK magic prefix fail-closed", () => {
    expect(() =>
      decryptKeyLegacy(Buffer.from("SBYK", "ascii"), FIXED_IV_12, FIXED_TAG_16),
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

  test("encryptKey writes SBYK 8-byte AAD-bound v1 header by default and decryptKey round-trips", () => {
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
    expect(decryptKey(encrypted, iv, tag, TEST_USER_A).toString("utf8")).toBe(
      plaintext,
    );
  });

  test.each([
    ["empty string", ""],
    ["1-byte payload", "x"],
    ["multi-byte UTF-8", "sk-ant-key-\u00e9-\ud83d\udd11-\u65e5\u672c\u8a9e"],
    ["4 KiB payload", "k".repeat(4096)],
  ])("round-trips %s with SBYK header and cross-user isolation", (_label, plaintext) => {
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
  });

  test("pre-envelope v2 raw HKDF ciphertext continues to decrypt identically", () => {
    const plaintext = "sk-ant-api03-pre-envelope-v2-key";
    const derivedKey = deriveTestUserKey(TEST_USER_A);
    const cipher = createCipheriv("aes-256-gcm", derivedKey, FIXED_IV_12, {
      authTagLength: 16,
    });
    const encrypted = Buffer.concat([
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    expect(inspectByokEnvelope(encrypted)).toBeNull();
    expect(decryptKey(encrypted, FIXED_IV_12, tag, TEST_USER_A).toString("utf8")).toBe(
      plaintext,
    );
  });

  test("SBYK base64 DB round-trip and zeroize isolation (non-empty and empty plaintext)", () => {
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

  test("decrypts independent 8-byte AAD wire-contract payload", () => {
    const derivedKey = deriveTestUserKey(TEST_USER_A);
    const plaintext = "sk-ant-api03-wire-contract-secret";
    const c8 = createCipheriv("aes-256-gcm", derivedKey, FIXED_IV_12, {
      authTagLength: 16,
    });
    c8.setAAD(SBYK_V1_ALG1_HEADER);
    const ct8 = Buffer.concat([
      SBYK_V1_ALG1_HEADER,
      c8.update(plaintext, "utf8"),
      c8.final(),
    ]);
    const tag8 = c8.getAuthTag();

    expect(decryptKey(ct8, FIXED_IV_12, tag8, TEST_USER_A).toString("utf8")).toBe(
      plaintext,
    );
  });

  test("rejects 4-byte AAD (pins all 8 header bytes in AAD)", () => {
    const derivedKey = deriveTestUserKey(TEST_USER_A);
    const plaintext = "sk-ant-api03-wire-contract-secret";
    const c4 = createCipheriv("aes-256-gcm", derivedKey, FIXED_IV_12, {
      authTagLength: 16,
    });
    c4.setAAD(Buffer.from("SBYK", "ascii"));
    const ct4 = Buffer.concat([
      SBYK_V1_ALG1_HEADER,
      c4.update(plaintext, "utf8"),
      c4.final(),
    ]);
    const tag4 = c4.getAuthTag();

    expect(() => decryptKey(ct4, FIXED_IV_12, tag4, TEST_USER_A)).toThrow();
  });

  test("rejects 16-byte IV on SBYK v1 payload with explicit IV-length error", () => {
    const derivedKey = deriveTestUserKey(TEST_USER_A);
    const plaintext = "sk-ant-api03-wire-contract-secret";
    const cBadIv = createCipheriv("aes-256-gcm", derivedKey, FIXED_IV_16, {
      authTagLength: 16,
    });
    cBadIv.setAAD(SBYK_V1_ALG1_HEADER);
    const ctBadIv = Buffer.concat([
      SBYK_V1_ALG1_HEADER,
      cBadIv.update(plaintext, "utf8"),
      cBadIv.final(),
    ]);
    const tagBadIv = cBadIv.getAuthTag();

    expect(() =>
      decryptKey(ctBadIv, FIXED_IV_16, tagBadIv, TEST_USER_A),
    ).toThrow("Malformed BYOK envelope: invalid IV length");
  });

  test("rejects truncated auth tag (<16 bytes) on SBYK v1 payload", () => {
    const derivedKey = deriveTestUserKey(TEST_USER_A);
    const plaintext = "sk-ant-api03-wire-contract-secret";
    const c8 = createCipheriv("aes-256-gcm", derivedKey, FIXED_IV_12, {
      authTagLength: 16,
    });
    c8.setAAD(SBYK_V1_ALG1_HEADER);
    const ct8 = Buffer.concat([
      SBYK_V1_ALG1_HEADER,
      c8.update(plaintext, "utf8"),
      c8.final(),
    ]);
    const tag8 = c8.getAuthTag();

    expect(() =>
      decryptKey(ct8, FIXED_IV_12, tag8.subarray(0, 12), TEST_USER_A),
    ).toThrow();
  });

  test("prepending SBYK v1 header onto valid unprefixed v2 ciphertext fails GCM AAD verification", () => {
    const derivedKey = deriveTestUserKey(TEST_USER_A);
    const plaintext = "sk-ant-api03-wire-contract-secret";
    const cUnprefixed = createCipheriv("aes-256-gcm", derivedKey, FIXED_IV_12_ALT, {
      authTagLength: 16,
    });
    const unprefixedEncrypted = Buffer.concat([
      cUnprefixed.update(plaintext, "utf8"),
      cUnprefixed.final(),
    ]);
    const unprefixedTag = cUnprefixed.getAuthTag();

    // Positive control: raw fixture is valid unprefixed v2 ciphertext before header forgery
    expect(inspectByokEnvelope(unprefixedEncrypted)).toBeNull();
    expect(
      decryptKey(
        unprefixedEncrypted,
        FIXED_IV_12_ALT,
        unprefixedTag,
        TEST_USER_A,
      ).toString("utf8"),
    ).toBe(plaintext);

    const forged = Buffer.concat([SBYK_V1_ALG1_HEADER, unprefixedEncrypted]);
    expect(() =>
      decryptKey(forged, FIXED_IV_12_ALT, unprefixedTag, TEST_USER_A),
    ).toThrow();
  });

  test.each([0, 1, 2, 3, 4, 5, 6, 7])(
    "flipping AAD-bound header byte offset %d fails closed",
    (offset) => {
      const { encrypted, iv, tag } = encryptKey(
        "sk-ant-api03-aad-bound-secret",
        TEST_USER_A,
      );
      const tampered = Buffer.from(encrypted);
      tampered[offset] = (tampered[offset] ?? 0) ^ 0x01;
      expect(() => decryptKey(tampered, iv, tag, TEST_USER_A)).toThrow();
    },
  );

  test("stripping the 8-byte SBYK header fails GCM verification without silent fallback", () => {
    const { encrypted, iv, tag } = encryptKey(
      "sk-ant-api03-aad-bound-secret",
      TEST_USER_A,
    );
    const stripped = encrypted.subarray(BYOK_ENVELOPE_HEADER_LENGTH);
    expect(() => decryptKey(stripped, iv, tag, TEST_USER_A)).toThrow();
  });

  const secretSentinel = "SECRET_SENTINEL_DO_NOT_LEAK";
  const secretTail = Buffer.from(secretSentinel, "utf8");

  test.each([
    [
      "truncated 4B magic",
      Buffer.from("SBYK", "ascii"),
      "Malformed BYOK envelope: truncated header",
    ],
    [
      "truncated 5B header",
      Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01]),
      "Malformed BYOK envelope: truncated header",
    ],
    [
      "truncated 7B header",
      Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x00]),
      "Malformed BYOK envelope: truncated header",
    ],
    [
      "unknown version 0x02",
      Buffer.concat([
        Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x02, 0x01, 0x00, 0x00]),
        secretTail,
      ]),
      "Unsupported BYOK envelope version",
    ],
    [
      "unknown algorithm ID 0x02",
      Buffer.concat([
        Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x02, 0x00, 0x00]),
        secretTail,
      ]),
      "Unsupported BYOK envelope algorithm",
    ],
    [
      "prototype-key algorithm ID 0x00",
      Buffer.concat([
        Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x00, 0x00, 0x00]),
        secretTail,
      ]),
      "Unsupported BYOK envelope algorithm",
    ],
    [
      "non-zero reserved 0x0001",
      Buffer.concat([
        Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x00, 0x01]),
        secretTail,
      ]),
      "Malformed BYOK envelope: non-zero reserved bytes",
    ],
    [
      "non-zero reserved 0x0100",
      Buffer.concat([
        Buffer.from([0x53, 0x42, 0x59, 0x4b, 0x01, 0x01, 0x01, 0x00]),
        secretTail,
      ]),
      "Malformed BYOK envelope: non-zero reserved bytes",
    ],
  ])(
    "malformed/unknown SBYK header (%s) throws exact static error without leaking ciphertext or keys",
    (_label, buf, expectedMsg) => {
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
      expect(inspectErr.message).not.toContain(DEV_MASTER_KEY_HEX.slice(0, 16));

      let decryptErr: unknown;
      try {
        decryptKey(buf, FIXED_IV_12, FIXED_TAG_16, TEST_USER_A);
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
      expect(decryptErr.message).not.toContain(DEV_MASTER_KEY_HEX.slice(0, 16));
    },
  );
});

describe("OpenCode broker SBYK envelope with canonical tuple AAD (T43/T44/REG-4)", () => {
  const BROKER_KEY_HEX =
    "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";
  const BASE_AAD: OpencodeBrokerEnvelopeAad = {
    organizationId: "11111111-1111-4111-8111-111111111111",
    workspaceId: "22222222-2222-4222-8222-222222222222",
    credentialOwnerUserId: TEST_USER_A,
    credentialId: "33333333-3333-4333-8333-333333333333",
    credentialVersion: 1,
    keyPurpose: "byok_inference",
    provider: "openrouter",
    contentScopeId: "scope:repo:org/repo",
    encryptionEnvelopeVersion: 1,
  };

  let origBrokerKey: string | undefined;

  beforeEach(() => {
    origBrokerKey = process.env.OPENCODE_BROKER_ENCRYPTION_KEY;
    process.env.OPENCODE_BROKER_ENCRYPTION_KEY = BROKER_KEY_HEX;
  });

  afterEach(() => {
    if (origBrokerKey === undefined) {
      delete process.env.OPENCODE_BROKER_ENCRYPTION_KEY;
    } else {
      process.env.OPENCODE_BROKER_ENCRYPTION_KEY = origBrokerKey;
    }
  });

  test("round-trips under OPENCODE_BROKER_ENCRYPTION_KEY with unconditional SBYK v1 header and canonical tuple AAD", () => {
    const plaintext = "sk-or-v1-synthesized-test-token-not-real";
    const { encrypted, iv, tag, envelopeVersion } = encryptOpencodeBrokerKey(
      plaintext,
      BASE_AAD,
    );
    expect(envelopeVersion).toBe(BYOK_ENVELOPE_VERSION);
    expect(encrypted.subarray(0, 4).toString("ascii")).toBe("SBYK");
    expect(inspectByokEnvelope(encrypted)).toEqual({
      version: 1,
      algorithmId: 1,
      algorithm: "aes-256-gcm-hkdf-sha256",
    });

    const decrypted = decryptOpencodeBrokerKey(encrypted, iv, tag, BASE_AAD);
    expect(decrypted.toString("utf8")).toBe(plaintext);
    zeroize(decrypted);
    expect(decrypted.every((b) => b === 0)).toBe(true);
  });

  test("fails closed when OPENCODE_BROKER_ENCRYPTION_KEY is absent even if BYOK_ENCRYPTION_KEY is set", () => {
    delete process.env.OPENCODE_BROKER_ENCRYPTION_KEY;
    expect(() => encryptOpencodeBrokerKey("sk-or-v1-test", BASE_AAD)).toThrow(
      /OPENCODE_BROKER_ENCRYPTION_KEY/,
    );
  });

  test("cannot be decrypted with legacy BYOK_ENCRYPTION_KEY / decryptKey", () => {
    const { encrypted, iv, tag } = encryptOpencodeBrokerKey(
      "sk-or-v1-synthesized-secret",
      BASE_AAD,
    );
    expect(() => decryptKey(encrypted, iv, tag, TEST_USER_A)).toThrow();
  });

  test.each([
    ["organizationId", { ...BASE_AAD, organizationId: "99999999-9999-4999-8999-999999999999" }],
    ["workspaceId", { ...BASE_AAD, workspaceId: "99999999-9999-4999-8999-999999999999" }],
    ["credentialOwnerUserId", { ...BASE_AAD, credentialOwnerUserId: TEST_USER_B }],
    ["credentialId", { ...BASE_AAD, credentialId: "99999999-9999-4999-8999-999999999999" }],
    ["credentialVersion", { ...BASE_AAD, credentialVersion: 2 }],
    ["keyPurpose", { ...BASE_AAD, keyPurpose: "credential_validation" as const }],
    ["contentScopeId", { ...BASE_AAD, contentScopeId: "scope:repo:org/other" }],
  ])("row-swap negative: mutating %s in tuple AAD rejects decryption", (_field, tamperedAad) => {
    const { encrypted, iv, tag } = encryptOpencodeBrokerKey(
      "sk-or-v1-synthesized-swap-test",
      BASE_AAD,
    );
    expect(() =>
      decryptOpencodeBrokerKey(encrypted, iv, tag, tamperedAad),
    ).toThrow();
  });

  test("rejects unprefixed ciphertext fail-closed (no legacy fallback on broker envelope)", () => {
    const unprefixed = Buffer.from("0123456789abcdef0123456789abcdef", "utf8");
    expect(() =>
      decryptOpencodeBrokerKey(unprefixed, FIXED_IV_12, FIXED_TAG_16, BASE_AAD),
    ).toThrow(/SBYK/);
  });

  test("rejects truncated auth tag (<16 bytes) fail-closed (CWE-310)", () => {
    const { encrypted, iv, tag } = encryptOpencodeBrokerKey(
      "sk-or-v1-synthesized-tag-check",
      BASE_AAD,
    );
    expect(() =>
      decryptOpencodeBrokerKey(encrypted, iv, tag.subarray(0, 12), BASE_AAD),
    ).toThrow();
  });
});
