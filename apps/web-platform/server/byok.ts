import {
  createCipheriv,
  createDecipheriv,
  hkdfSync,
  randomBytes,
} from "node:crypto";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";

const ALGORITHM = "aes-256-gcm";
const IV_LENGTH = 12;

/**
 * 4-byte ASCII magic prefix identifying a versioned Soleur BYOK binary envelope.
 */
export const BYOK_ENVELOPE_MAGIC = "SBYK" as const;

/**
 * Fixed byte length of the authenticated BYOK binary envelope header:
 * `[magic: 4B "SBYK" | version: 1B | algId: 1B | reserved: 2B (0x0000)]`.
 */
export const BYOK_ENVELOPE_HEADER_LENGTH = 8;

/**
 * Current supported BYOK binary envelope format version.
 */
export const BYOK_ENVELOPE_VERSION = 1;

/**
 * Registered BYOK envelope algorithm identifiers.
 */
export const BYOK_ENVELOPE_ALGORITHMS = Object.freeze({
  1: "aes-256-gcm-hkdf-sha256",
} as const);

/**
 * Numeric algorithm identifier stored in byte 5 of a versioned BYOK header.
 */
export type ByokEnvelopeAlgorithmId = keyof typeof BYOK_ENVELOPE_ALGORITHMS;

/**
 * Canonical algorithm name corresponding to a {@link ByokEnvelopeAlgorithmId}.
 */
export type ByokEnvelopeAlgorithm =
  (typeof BYOK_ENVELOPE_ALGORITHMS)[ByokEnvelopeAlgorithmId];

/**
 * Parsed metadata from a versioned BYOK binary envelope header.
 */
export interface ByokEnvelopeMetadata {
  readonly version: number;
  readonly algorithmId: ByokEnvelopeAlgorithmId;
  readonly algorithm: ByokEnvelopeAlgorithm;
}

const BYOK_ENVELOPE_MAGIC_BYTES = Buffer.from(BYOK_ENVELOPE_MAGIC, "ascii");
const BYOK_ENVELOPE_MAGIC_U32 = BYOK_ENVELOPE_MAGIC_BYTES.readUInt32BE(0);
const BYOK_ENVELOPE_DEFAULT_ALG_ID: ByokEnvelopeAlgorithmId = 1;

function hasByokEnvelopeMagic(encrypted: Buffer): boolean {
  return (
    encrypted.length >= BYOK_ENVELOPE_MAGIC_BYTES.length &&
    encrypted.readUInt32BE(0) === BYOK_ENVELOPE_MAGIC_U32
  );
}

function isByokEnvelopeAlgorithmId(id: number): id is ByokEnvelopeAlgorithmId {
  return Object.hasOwn(BYOK_ENVELOPE_ALGORITHMS, id);
}

function buildByokEnvelopeHeader(
  algorithmId: ByokEnvelopeAlgorithmId,
): Buffer {
  const header = Buffer.alloc(BYOK_ENVELOPE_HEADER_LENGTH);
  BYOK_ENVELOPE_MAGIC_BYTES.copy(header, 0);
  header.writeUInt8(BYOK_ENVELOPE_VERSION, 4);
  header.writeUInt8(algorithmId, 5);
  // Bytes 6..7 remain 0x0000 (reserved for future envelope extensions).
  return header;
}

const BYOK_ENVELOPE_V1_ALG1_HEADER = buildByokEnvelopeHeader(
  BYOK_ENVELOPE_DEFAULT_ALG_ID,
);

/**
 * Inspect an encrypted BYOK payload for a versioned `"SBYK"` binary header.
 *
 * @param encrypted - Raw encrypted payload bytes as stored in `api_keys.encrypted_key`.
 * @returns Parsed {@link ByokEnvelopeMetadata} when a valid `"SBYK"` header is present,
 * or `null` for legacy unprefixed ciphertexts.
 * @throws When the payload begins with `"SBYK"` but is truncated, uses an
 * unsupported version or algorithm ID, or has non-zero reserved bytes.
 * @remarks A legacy unprefixed ciphertext whose first 4 random AES-GCM bytes equal
 * `0x53 0x42 0x59 0x4b` (`"SBYK"`) occurs with probability `2^-32` (~2.3e-10 per row)
 * and is intentionally rejected fail-closed rather than adding an unsafe silent fallback.
 */
export function inspectByokEnvelope(
  encrypted: Buffer,
): ByokEnvelopeMetadata | null {
  if (!hasByokEnvelopeMagic(encrypted)) {
    return null;
  }

  if (encrypted.length < BYOK_ENVELOPE_HEADER_LENGTH) {
    throw new Error("Malformed BYOK envelope: truncated header");
  }

  const version = encrypted.readUInt8(4);
  if (version !== BYOK_ENVELOPE_VERSION) {
    throw new Error("Unsupported BYOK envelope version");
  }

  const algorithmId = encrypted.readUInt8(5);
  if (!isByokEnvelopeAlgorithmId(algorithmId)) {
    throw new Error("Unsupported BYOK envelope algorithm");
  }

  const reserved = encrypted.readUInt16BE(6);
  if (reserved !== 0) {
    throw new Error("Malformed BYOK envelope: non-zero reserved bytes");
  }

  return {
    version,
    algorithmId,
    algorithm: BYOK_ENVELOPE_ALGORITHMS[algorithmId],
  };
}

function getEncryptionKey(): Buffer {
  const raw = process.env.BYOK_ENCRYPTION_KEY;
  if (raw) {
    const buf = Buffer.from(raw, "hex");
    if (buf.length !== 32) {
      throw new Error(
        "BYOK_ENCRYPTION_KEY must be a 64-character hex string (32 bytes)",
      );
    }
    return buf;
  }

  if (process.env.NODE_ENV === "production") {
    throw new Error("BYOK_ENCRYPTION_KEY is required in production");
  }

  // Deterministic dev-only fallback so encrypted values survive restarts
  return Buffer.from(
    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    "hex",
  );
}

function deriveUserKey(masterKey: Buffer, userId: string): Buffer {
  // RFC 5869: salt empty (IKM is high-entropy), userId in info (domain separation)
  try {
    return Buffer.from(
      hkdfSync("sha256", masterKey, Buffer.alloc(0), "soleur:byok:" + userId, 32),
    );
  } finally {
    zeroize(masterKey);
  }
}

/**
 * Encrypt a plaintext user API key under an HKDF-SHA256 per-user key using AES-256-GCM.
 *
 * Unconditionally prepends the 8-byte `"SBYK"` v1 envelope header and binds it as
 * AES-GCM additional authenticated data (`setAAD`).
 *
 * @param plaintext - Secret API key string to encrypt.
 * @param userId - Owning user ID bound via HKDF domain separation.
 * @returns Ciphertext buffer prefixed with the 8-byte `"SBYK"` header, 12-byte IV, and 16-byte auth tag.
 * @throws When `BYOK_ENCRYPTION_KEY` is missing in production or not a 64-character hex string.
 */
export function encryptKey(
  plaintext: string,
  userId: string,
): {
  encrypted: Buffer;
  iv: Buffer;
  tag: Buffer;
} {
  const key = deriveUserKey(getEncryptionKey(), userId);
  try {
    const iv = randomBytes(IV_LENGTH);
    // CWE-310: pin authTagLength=16 (128-bit tag). Without it, an
    // attacker who can substitute the auth tag could downgrade to a
    // shorter tag (4..15 bytes) and cut forgery cost. Per #3244 review.
    const cipher = createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 });
    const header = BYOK_ENVELOPE_V1_ALG1_HEADER;
    cipher.setAAD(header);
    const encrypted = Buffer.concat([
      header,
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    return { encrypted, iv, tag };
  } finally {
    zeroize(key);
  }
}

/**
 * Decrypt a BYOK envelope and return the plaintext key as a `Buffer`.
 *
 * Unconditionally detects and verifies `"SBYK"` versioned envelopes (binding the 8-byte
 * header as AES-GCM AAD without falling back to unprefixed decryption), while remaining
 * backward-compatible with existing unprefixed v2 rows.
 *
 * Buffer-shaped state is wipeable in place via `zeroize` — this is the
 * load-bearing primitive for the PR-B BYOK lease (#3244 §1.4). The
 * caller MUST eventually call `zeroize(returnedBuffer)` to wipe the
 * plaintext from memory. The boundary where the buffer is converted to
 * a string for the Anthropic SDK reintroduces V8 string-internment;
 * that surface is documented as a residual in the §3.6 ADR and is NOT
 * mitigated here.
 *
 * Plan: 2026-05-05-feat-soleur-server-side-agentic-runtime-plan.md §1.2 / §1.4.
 *
 * @param encrypted - Stored ciphertext bytes (unprefixed v2 or `"SBYK"`-prefixed envelope).
 * @param iv - AES-GCM initialization vector (must be 12 bytes for `"SBYK"` v1 envelopes).
 * @param tag - 16-byte AES-GCM authentication tag.
 * @param userId - Owning user ID bound via HKDF domain separation.
 * @returns Plaintext key bytes as a wipeable `Buffer`.
 * @throws On malformed/unsupported `"SBYK"` header, non-12-byte IV on `"SBYK"` v1, invalid master key, or GCM auth failure.
 */
export function decryptKey(
  encrypted: Buffer,
  iv: Buffer,
  tag: Buffer,
  userId: string,
): Buffer {
  const metadata = inspectByokEnvelope(encrypted);

  if (metadata !== null) {
    if (iv.length !== IV_LENGTH) {
      throw new Error("Malformed BYOK envelope: invalid IV length");
    }

    switch (metadata.algorithmId) {
      case 1: {
        const key = deriveUserKey(getEncryptionKey(), userId);
        try {
          const header = encrypted.subarray(0, BYOK_ENVELOPE_HEADER_LENGTH);
          const ciphertext = encrypted.subarray(BYOK_ENVELOPE_HEADER_LENGTH);
          // CWE-310: pin authTagLength=16 to enforce 128-bit tag at verify time.
          const decipher = createDecipheriv(ALGORITHM, key, iv, {
            authTagLength: 16,
          });
          decipher.setAAD(header);
          decipher.setAuthTag(tag);
          return Buffer.concat([decipher.update(ciphertext), decipher.final()]);
        } finally {
          zeroize(key);
        }
      }
      default: {
        const _exhaustive: never = metadata.algorithmId;
        void _exhaustive;
        throw new Error("Unsupported BYOK envelope algorithm");
      }
    }
  }

  const key = deriveUserKey(getEncryptionKey(), userId);
  try {
    // CWE-310: pin authTagLength=16 to enforce 128-bit tag at verify time.
    const decipher = createDecipheriv(ALGORITHM, key, iv, { authTagLength: 16 });
    decipher.setAuthTag(tag);

    return Buffer.concat([decipher.update(encrypted), decipher.final()]);
  } finally {
    zeroize(key);
  }
}

/**
 * Legacy (v1, pre-HKDF) decryption path. Returns Buffer for symmetry
 * with `decryptKey` and to keep zeroize-on-finally consistent across
 * both decryption paths.
 *
 * @param encrypted - Raw unprefixed legacy v1 ciphertext.
 * @param iv - AES-GCM initialization vector.
 * @param tag - 16-byte AES-GCM authentication tag.
 * @returns Plaintext key bytes as a wipeable `Buffer`.
 * @throws When passed a `"SBYK"`-versioned envelope, invalid master key, or when GCM auth fails.
 */
export function decryptKeyLegacy(
  encrypted: Buffer,
  iv: Buffer,
  tag: Buffer,
): Buffer {
  if (hasByokEnvelopeMagic(encrypted)) {
    throw new Error(
      "BYOK versioned envelope cannot be decrypted with legacy v1 key",
    );
  }
  const key = getEncryptionKey();
  try {
    // CWE-310: pin authTagLength=16 to enforce 128-bit tag at verify time.
    const decipher = createDecipheriv(ALGORITHM, key, iv, { authTagLength: 16 });
    decipher.setAuthTag(tag);

    return Buffer.concat([decipher.update(encrypted), decipher.final()]);
  } finally {
    zeroize(key);
  }
}

/**
 * Wipe a Buffer's contents in place. Used by the BYOK lease's `finally`
 * block to bound the in-Soleur-heap exposure window of decrypted keys.
 *
 * `Buffer.fill(0)` mutates the underlying ArrayBuffer bytes — any other
 * view (e.g., a `string` produced via `toString`) is a separate copy
 * and is NOT affected. The lease holds the Buffer as the sole owning
 * reference; downstream consumers receive copies through controlled
 * APIs.
 *
 * @param buf - Buffer to overwrite with zero bytes in place.
 */
export function zeroize(buf: Buffer): void {
  if (buf.length === 0) return;
  buf.fill(0);
}

/**
 * Canonical identity tuple bound as AES-256-GCM AAD for OpenCode broker
 * `api_key_versions` ciphertext (CTO T43/T44, Security REG-4).
 *
 * Every field is non-empty and immutable for a given `api_key_versions` row;
 * swapping ciphertext across organizations, workspaces, owners, logical
 * credentials, versions, purposes, providers, or content scopes fails GCM auth.
 */
export interface OpencodeBrokerEnvelopeAad {
  readonly organizationId: string;
  readonly workspaceId: string;
  readonly credentialOwnerUserId: string;
  readonly credentialId: string;
  readonly credentialVersion: number;
  readonly keyPurpose: "byok_inference" | "credential_validation" | "managed_model1";
  readonly provider: "openrouter";
  readonly contentScopeId: string;
  readonly encryptionEnvelopeVersion: number;
}

function getOpencodeBrokerEncryptionKey(): Buffer {
  const raw = process.env.OPENCODE_BROKER_ENCRYPTION_KEY;
  if (!raw) {
    throw new Error(
      "OPENCODE_BROKER_ENCRYPTION_KEY is required for OpenCode broker envelope operations",
    );
  }
  if (!/^[0-9a-fA-F]{64}$/.test(raw)) {
    throw new Error(
      "OPENCODE_BROKER_ENCRYPTION_KEY must be a 64-character hex string (32 bytes)",
    );
  }
  return Buffer.from(raw, "hex");
}

function buildOpencodeBrokerAadBytes(
  header: Buffer,
  aad: OpencodeBrokerEnvelopeAad,
): Buffer {
  if (
    !aad.organizationId ||
    !aad.workspaceId ||
    !aad.credentialOwnerUserId ||
    !aad.credentialId ||
    !aad.contentScopeId ||
    !Number.isInteger(aad.credentialVersion) ||
    aad.credentialVersion < 1 ||
    !Number.isInteger(aad.encryptionEnvelopeVersion) ||
    aad.encryptionEnvelopeVersion !== BYOK_ENVELOPE_VERSION
  ) {
    throw new Error("Invalid OpenCode broker envelope AAD tuple");
  }
  const digest = hashOpencodeCanonicalPayload("opencode.aad.v1", {
    organizationId: aad.organizationId,
    workspaceId: aad.workspaceId,
    credentialOwnerUserId: aad.credentialOwnerUserId,
    credentialId: aad.credentialId,
    credentialVersion: aad.credentialVersion,
    keyPurpose: aad.keyPurpose,
    provider: aad.provider,
    contentScopeId: aad.contentScopeId,
    encryptionEnvelopeVersion: aad.encryptionEnvelopeVersion,
  });
  return Buffer.concat([header, Buffer.from(digest.sha256Hex, "ascii")]);
}

function deriveOpencodeBrokerRowKey(
  masterKey: Buffer,
  aad: OpencodeBrokerEnvelopeAad,
): Buffer {
  const info = `soleur:opencode-broker:v1:${aad.organizationId}:${aad.workspaceId}:${aad.credentialOwnerUserId}:${aad.credentialId}:v${aad.credentialVersion}`;
  try {
    return Buffer.from(hkdfSync("sha256", masterKey, Buffer.alloc(0), info, 32));
  } finally {
    zeroize(masterKey);
  }
}

/**
 * Encrypt an OpenRouter credential under the sibling-broker-exclusive
 * `OPENCODE_BROKER_ENCRYPTION_KEY` using unconditional `"SBYK"` v1 framing,
 * per-row HKDF-SHA256 derivation, AES-256-GCM with pinned `authTagLength: 16`,
 * and canonical tuple AAD (CTO T43/T44, Security REG-4).
 */
export function encryptOpencodeBrokerKey(
  plaintext: string,
  aad: OpencodeBrokerEnvelopeAad,
): {
  encrypted: Buffer;
  iv: Buffer;
  tag: Buffer;
  envelopeVersion: number;
} {
  const header = BYOK_ENVELOPE_V1_ALG1_HEADER;
  const aadBytes = buildOpencodeBrokerAadBytes(header, aad);
  const key = deriveOpencodeBrokerRowKey(getOpencodeBrokerEncryptionKey(), aad);
  try {
    const iv = randomBytes(IV_LENGTH);
    const cipher = createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 });
    cipher.setAAD(aadBytes);
    const encrypted = Buffer.concat([
      header,
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();
    return {
      encrypted,
      iv,
      tag,
      envelopeVersion: BYOK_ENVELOPE_VERSION,
    };
  } finally {
    zeroize(key);
  }
}

/**
 * Decrypt an OpenCode broker `"SBYK"` v1 envelope using the exclusive
 * `OPENCODE_BROKER_ENCRYPTION_KEY` and canonical tuple AAD. Fails closed on
 * unprefixed ciphertext, non-12-byte IV, non-16-byte tag, or any tuple mismatch.
 */
export function decryptOpencodeBrokerKey(
  encrypted: Buffer,
  iv: Buffer,
  tag: Buffer,
  aad: OpencodeBrokerEnvelopeAad,
): Buffer {
  const metadata = inspectByokEnvelope(encrypted);
  if (metadata === null) {
    throw new Error(
      "OpenCode broker ciphertext must carry an SBYK versioned envelope header",
    );
  }
  if (iv.length !== IV_LENGTH) {
    throw new Error("Malformed OpenCode broker envelope: invalid IV length");
  }
  if (tag.length !== 16) {
    throw new Error("Malformed OpenCode broker envelope: invalid auth tag length");
  }
  const header = encrypted.subarray(0, BYOK_ENVELOPE_HEADER_LENGTH);
  const ciphertext = encrypted.subarray(BYOK_ENVELOPE_HEADER_LENGTH);
  const aadBytes = buildOpencodeBrokerAadBytes(header, aad);
  const key = deriveOpencodeBrokerRowKey(getOpencodeBrokerEncryptionKey(), aad);
  try {
    const decipher = createDecipheriv(ALGORITHM, key, iv, {
      authTagLength: 16,
    });
    decipher.setAAD(aadBytes);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(ciphertext), decipher.final()]);
  } finally {
    zeroize(key);
  }
}

