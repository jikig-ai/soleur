import { createHash } from "node:crypto";

/**
 * Closed canonicalization profile identifier for hosted OpenCode records
 * (binding envelopes, customer authorization payloads/receipts, cap ledger
 * digests, usage projections, and broker tuple AAD).
 *
 * Implements RFC 8785 (JSON Canonicalization Scheme, JCS) with strict
 * non-coercing validation, lone-surrogate refusal, duplicate-key refusal on
 * raw JSON inputs, and domain-separated lowercase SHA-256 hashing.
 */
export const OPENCODE_CANONICAL_PROFILE_VERSION = "rfc8785-sha256-v1" as const;

export type OpencodeCanonicalDomain =
  | "opencode.binding.v1"
  | "opencode.authorization.v1"
  | "opencode.receipt.v1"
  | "opencode.usage.v1"
  | "opencode.residency.v1"
  | "opencode.budget.v1"
  | "opencode.aad.v1"
  | "opencode.broker.v1"
  | "opencode.outbox.v1"
  | "opencode.offboarding.v1";

const MAX_NESTING_DEPTH = 64;
const MAX_RAW_JSON_BYTES = 1_048_576; // 1 MiB fail-closed ceiling

export class OpencodeCanonicalizationError extends Error {
  readonly code:
    | "duplicate_key"
    | "malformed_json"
    | "unsupported_type"
    | "non_finite_number"
    | "lone_surrogate"
    | "depth_exceeded"
    | "circular_reference"
    | "payload_too_large";

  constructor(
    code: OpencodeCanonicalizationError["code"],
    message: string,
  ) {
    super(message);
    this.name = "OpencodeCanonicalizationError";
    this.code = code;
  }
}

export interface OpencodeCanonicalDigest {
  readonly profileVersion: typeof OPENCODE_CANONICAL_PROFILE_VERSION;
  readonly domain: OpencodeCanonicalDomain;
  readonly canonicalJson: string;
  readonly sha256Hex: string;
}

function assertNoLoneSurrogates(str: string): void {
  for (let i = 0; i < str.length; i++) {
    const code = str.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff) {
      if (i + 1 >= str.length) {
        throw new OpencodeCanonicalizationError(
          "lone_surrogate",
          "Canonical string contains trailing high surrogate",
        );
      }
      const next = str.charCodeAt(i + 1);
      if (next < 0xdc00 || next > 0xdfff) {
        throw new OpencodeCanonicalizationError(
          "lone_surrogate",
          "Canonical string contains unpaired high surrogate",
        );
      }
      i++;
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      throw new OpencodeCanonicalizationError(
        "lone_surrogate",
        "Canonical string contains unpaired low surrogate",
      );
    }
  }
}

function escapeCanonicalString(str: string): string {
  assertNoLoneSurrogates(str);
  // RFC 8785 §3.2.2.2: control chars U+0000..U+001F, quote, backslash escaped
  // using JSON minimal escapes (\b, \f, \n, \r, \t, \", \\, or lowercase \u00xx).
  let out = '"';
  for (let i = 0; i < str.length; i++) {
    const code = str.charCodeAt(i);
    if (code === 0x22) {
      out += '\\"';
    } else if (code === 0x5c) {
      out += "\\\\";
    } else if (code === 0x08) {
      out += "\\b";
    } else if (code === 0x0c) {
      out += "\\f";
    } else if (code === 0x0a) {
      out += "\\n";
    } else if (code === 0x0d) {
      out += "\\r";
    } else if (code === 0x09) {
      out += "\\t";
    } else if (code < 0x20) {
      out += "\\u" + code.toString(16).padStart(4, "0");
    } else {
      out += str[i];
    }
  }
  out += '"';
  return out;
}

/**
 * RFC 8785 §3.2.3 UTF-16 code unit lexicographical comparison.
 */
function compareUtf16CodeUnits(a: string, b: string): number {
  const len = Math.min(a.length, b.length);
  for (let i = 0; i < len; i++) {
    const diff = a.charCodeAt(i) - b.charCodeAt(i);
    if (diff !== 0) return diff;
  }
  return a.length - b.length;
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function serializeValue(
  value: unknown,
  depth: number,
  seen: Set<object>,
): string {
  if (depth > MAX_NESTING_DEPTH) {
    throw new OpencodeCanonicalizationError(
      "depth_exceeded",
      `Canonical value exceeds maximum nesting depth (${MAX_NESTING_DEPTH})`,
    );
  }

  if (value === null) return "null";

  const t = typeof value;
  if (t === "boolean") return value ? "true" : "false";
  if (t === "string") return escapeCanonicalString(value as string);
  if (t === "number") {
    const n = value as number;
    if (!Number.isFinite(n)) {
      throw new OpencodeCanonicalizationError(
        "non_finite_number",
        "Non-finite numbers (NaN/Infinity) are forbidden in canonical JSON",
      );
    }
    // RFC 8785 §3.2.2.3: ES2015+ Number.prototype.toString / JSON.stringify
    // serializes IEEE-754 doubles identically to JCS (including -0 -> "0").
    return Object.is(n, -0) ? "0" : JSON.stringify(n);
  }
  if (t === "undefined" || t === "bigint" || t === "function" || t === "symbol") {
    throw new OpencodeCanonicalizationError(
      "unsupported_type",
      `Unsupported value type '${t}' in canonical JSON`,
    );
  }

  if (Array.isArray(value)) {
    if (seen.has(value)) {
      throw new OpencodeCanonicalizationError(
        "circular_reference",
        "Circular array reference in canonical JSON",
      );
    }
    seen.add(value);
    try {
      const parts: string[] = [];
      for (let i = 0; i < value.length; i++) {
        parts.push(serializeValue(value[i], depth + 1, seen));
      }
      return "[" + parts.join(",") + "]";
    } finally {
      seen.delete(value);
    }
  }

  if (!isPlainObject(value)) {
    throw new OpencodeCanonicalizationError(
      "unsupported_type",
      "Non-plain object instances are forbidden in canonical JSON",
    );
  }

  if (seen.has(value)) {
    throw new OpencodeCanonicalizationError(
      "circular_reference",
      "Circular object reference in canonical JSON",
    );
  }
  seen.add(value);
  try {
    const keys = Object.keys(value).sort(compareUtf16CodeUnits);
    const parts: string[] = [];
    for (const k of keys) {
      parts.push(
        escapeCanonicalString(k) + ":" + serializeValue(value[k], depth + 1, seen),
      );
    }
    return "{" + parts.join(",") + "}";
  } finally {
    seen.delete(value);
  }
}

/**
 * Serialize a validated JSON value to RFC 8785 canonical JSON text.
 */
export function canonicalizeOpencodeValue(value: unknown): string {
  return serializeValue(value, 0, new Set<object>());
}

/**
 * Compute a domain-separated SHA-256 digest over RFC 8785 canonical JSON bytes.
 */
export function hashOpencodeCanonicalPayload(
  domain: OpencodeCanonicalDomain,
  value: unknown,
): OpencodeCanonicalDigest {
  const canonicalJson = canonicalizeOpencodeValue(value);
  const sha256Hex = createHash("sha256")
    .update(`${OPENCODE_CANONICAL_PROFILE_VERSION}\0${domain}\0`, "utf8")
    .update(canonicalJson, "utf8")
    .digest("hex");
  return Object.freeze({
    profileVersion: OPENCODE_CANONICAL_PROFILE_VERSION,
    domain,
    canonicalJson,
    sha256Hex,
  });
}

// ============================================================================
// Strict recursive-descent JSON parser rejecting duplicate object keys
// (including Unicode-escape collisions such as "\u0061" vs "a").
// ============================================================================

class StrictJsonParser {
  private pos = 0;
  private readonly len: number;

  constructor(private readonly src: string) {
    this.len = src.length;
  }

  parse(): unknown {
    this.skipWhitespace();
    if (this.pos >= this.len) {
      throw new OpencodeCanonicalizationError(
        "malformed_json",
        "Empty JSON input",
      );
    }
    const val = this.parseValue(0);
    this.skipWhitespace();
    if (this.pos !== this.len) {
      throw new OpencodeCanonicalizationError(
        "malformed_json",
        "Trailing characters after JSON document",
      );
    }
    return val;
  }

  private skipWhitespace(): void {
    while (this.pos < this.len) {
      const ch = this.src.charCodeAt(this.pos);
      if (ch === 0x20 || ch === 0x09 || ch === 0x0a || ch === 0x0d) {
        this.pos++;
      } else {
        break;
      }
    }
  }

  private parseValue(depth: number): unknown {
    if (depth > MAX_NESTING_DEPTH) {
      throw new OpencodeCanonicalizationError(
        "depth_exceeded",
        `JSON nesting depth exceeds maximum (${MAX_NESTING_DEPTH})`,
      );
    }
    this.skipWhitespace();
    if (this.pos >= this.len) {
      throw new OpencodeCanonicalizationError(
        "malformed_json",
        "Unexpected end of JSON input",
      );
    }
    const ch = this.src.charCodeAt(this.pos);
    if (ch === 0x7b) return this.parseObject(depth + 1); // '{'
    if (ch === 0x5b) return this.parseArray(depth + 1); // '['
    if (ch === 0x22) return this.parseString(); // '"'
    if (ch === 0x74) return this.parseLiteral("true", true);
    if (ch === 0x66) return this.parseLiteral("false", false);
    if (ch === 0x6e) return this.parseLiteral("null", null);
    if (ch === 0x2d || (ch >= 0x30 && ch <= 0x39)) return this.parseNumber();
    throw new OpencodeCanonicalizationError(
      "malformed_json",
      `Unexpected token at position ${this.pos}`,
    );
  }

  private parseLiteral<T>(literal: string, result: T): T {
    if (this.src.startsWith(literal, this.pos)) {
      this.pos += literal.length;
      return result;
    }
    throw new OpencodeCanonicalizationError(
      "malformed_json",
      `Invalid literal at position ${this.pos}`,
    );
  }

  private parseString(): string {
    if (this.src.charCodeAt(this.pos) !== 0x22) {
      throw new OpencodeCanonicalizationError(
        "malformed_json",
        `Expected string at position ${this.pos}`,
      );
    }
    const start = this.pos;
    this.pos++;
    while (this.pos < this.len) {
      const ch = this.src.charCodeAt(this.pos);
      if (ch === 0x22) {
        this.pos++;
        const rawSlice = this.src.slice(start, this.pos);
        let decoded: string;
        try {
          decoded = JSON.parse(rawSlice) as string;
        } catch {
          throw new OpencodeCanonicalizationError(
            "malformed_json",
            `Invalid string literal at position ${start}`,
          );
        }
        assertNoLoneSurrogates(decoded);
        return decoded;
      }
      if (ch === 0x5c) {
        this.pos += 2;
        continue;
      }
      if (ch < 0x20) {
        throw new OpencodeCanonicalizationError(
          "malformed_json",
          `Unescaped control character in string at position ${this.pos}`,
        );
      }
      this.pos++;
    }
    throw new OpencodeCanonicalizationError(
      "malformed_json",
      "Unterminated JSON string",
    );
  }

  private parseNumber(): number {
    const start = this.pos;
    if (this.src.charCodeAt(this.pos) === 0x2d) this.pos++;
    if (this.pos >= this.len) {
      throw new OpencodeCanonicalizationError(
        "malformed_json",
        "Invalid number",
      );
    }
    if (this.src.charCodeAt(this.pos) === 0x30) {
      this.pos++;
    } else if (
      this.src.charCodeAt(this.pos) >= 0x31 &&
      this.src.charCodeAt(this.pos) <= 0x39
    ) {
      while (
        this.pos < this.len &&
        this.src.charCodeAt(this.pos) >= 0x30 &&
        this.src.charCodeAt(this.pos) <= 0x39
      ) {
        this.pos++;
      }
    } else {
      throw new OpencodeCanonicalizationError(
        "malformed_json",
        `Invalid number at position ${start}`,
      );
    }
    if (this.pos < this.len && this.src.charCodeAt(this.pos) === 0x2e) {
      this.pos++;
      const fracStart = this.pos;
      while (
        this.pos < this.len &&
        this.src.charCodeAt(this.pos) >= 0x30 &&
        this.src.charCodeAt(this.pos) <= 0x39
      ) {
        this.pos++;
      }
      if (this.pos === fracStart) {
        throw new OpencodeCanonicalizationError(
          "malformed_json",
          `Invalid fractional number at position ${start}`,
        );
      }
    }
    if (
      this.pos < this.len &&
      (this.src.charCodeAt(this.pos) === 0x65 ||
        this.src.charCodeAt(this.pos) === 0x45)
    ) {
      this.pos++;
      if (
        this.pos < this.len &&
        (this.src.charCodeAt(this.pos) === 0x2b ||
          this.src.charCodeAt(this.pos) === 0x2d)
      ) {
        this.pos++;
      }
      const expStart = this.pos;
      while (
        this.pos < this.len &&
        this.src.charCodeAt(this.pos) >= 0x30 &&
        this.src.charCodeAt(this.pos) <= 0x39
      ) {
        this.pos++;
      }
      if (this.pos === expStart) {
        throw new OpencodeCanonicalizationError(
          "malformed_json",
          `Invalid exponent at position ${start}`,
        );
      }
    }
    const num = Number(this.src.slice(start, this.pos));
    if (!Number.isFinite(num)) {
      throw new OpencodeCanonicalizationError(
        "non_finite_number",
        `Number out of IEEE-754 finite range at position ${start}`,
      );
    }
    return num;
  }

  private parseArray(depth: number): unknown[] {
    if (depth > MAX_NESTING_DEPTH) {
      throw new OpencodeCanonicalizationError(
        "depth_exceeded",
        `JSON nesting depth exceeds maximum (${MAX_NESTING_DEPTH})`,
      );
    }
    this.pos++; // '['
    const arr: unknown[] = [];
    this.skipWhitespace();
    if (this.pos < this.len && this.src.charCodeAt(this.pos) === 0x5d) {
      this.pos++;
      return arr;
    }
    while (this.pos < this.len) {
      arr.push(this.parseValue(depth));
      this.skipWhitespace();
      if (this.pos >= this.len) break;
      const ch = this.src.charCodeAt(this.pos);
      if (ch === 0x5d) {
        this.pos++;
        return arr;
      }
      if (ch !== 0x2c) {
        throw new OpencodeCanonicalizationError(
          "malformed_json",
          `Expected ',' or ']' at position ${this.pos}`,
        );
      }
      this.pos++;
    }
    throw new OpencodeCanonicalizationError(
      "malformed_json",
      "Unterminated JSON array",
    );
  }

  private parseObject(depth: number): Record<string, unknown> {
    if (depth > MAX_NESTING_DEPTH) {
      throw new OpencodeCanonicalizationError(
        "depth_exceeded",
        `JSON nesting depth exceeds maximum (${MAX_NESTING_DEPTH})`,
      );
    }
    this.pos++; // '{'
    const obj: Record<string, unknown> = Object.create(null);
    const seenKeys = new Set<string>();
    this.skipWhitespace();
    if (this.pos < this.len && this.src.charCodeAt(this.pos) === 0x7d) {
      this.pos++;
      return obj;
    }
    while (this.pos < this.len) {
      this.skipWhitespace();
      const key = this.parseString();
      if (seenKeys.has(key)) {
        throw new OpencodeCanonicalizationError(
          "duplicate_key",
          `Duplicate JSON object key '${key}' rejected`,
        );
      }
      seenKeys.add(key);
      this.skipWhitespace();
      if (this.pos >= this.len || this.src.charCodeAt(this.pos) !== 0x3a) {
        throw new OpencodeCanonicalizationError(
          "malformed_json",
          `Expected ':' after key at position ${this.pos}`,
        );
      }
      this.pos++;
      const val = this.parseValue(depth);
      Object.defineProperty(obj, key, {
        value: val,
        writable: true,
        enumerable: true,
        configurable: true,
      });
      this.skipWhitespace();
      if (this.pos >= this.len) break;
      const ch = this.src.charCodeAt(this.pos);
      if (ch === 0x7d) {
        this.pos++;
        return obj;
      }
      if (ch !== 0x2c) {
        throw new OpencodeCanonicalizationError(
          "malformed_json",
          `Expected ',' or '}' at position ${this.pos}`,
        );
      }
      this.pos++;
    }
    throw new OpencodeCanonicalizationError(
      "malformed_json",
      "Unterminated JSON object",
    );
  }
}

/**
 * Parse raw JSON text while rejecting duplicate keys (including escaped Unicode
 * key collisions), trailing garbage, lone surrogates, and non-finite numbers.
 */
export function parseStrictJsonNoDuplicateKeys(rawJson: string): unknown {
  if (typeof rawJson !== "string") {
    throw new OpencodeCanonicalizationError(
      "malformed_json",
      "Raw JSON input must be a string",
    );
  }
  if (Buffer.byteLength(rawJson, "utf8") > MAX_RAW_JSON_BYTES) {
    throw new OpencodeCanonicalizationError(
      "payload_too_large",
      `Raw JSON payload exceeds ${MAX_RAW_JSON_BYTES} bytes`,
    );
  }
  return new StrictJsonParser(rawJson).parse();
}

/**
 * Parse raw JSON rejecting duplicate keys, canonicalize per RFC 8785, and
 * compute the domain-separated SHA-256 digest.
 */
export function canonicalizeAndHashRawJson(
  domain: OpencodeCanonicalDomain,
  rawJson: string,
): OpencodeCanonicalDigest {
  const parsed = parseStrictJsonNoDuplicateKeys(rawJson);
  return hashOpencodeCanonicalPayload(domain, parsed);
}
