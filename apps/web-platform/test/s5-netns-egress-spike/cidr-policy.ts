/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Fail-Closed IPv4/IPv6 Deny-CIDR Policy,
 * IP-Obfuscation Detector, Canonical LDH Host Normalizer, & Origin-Form Target Validator.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Reads `apps/web-platform/infra/egress-deny-cidrs.txt` read-only with reject-whole-file
 * semantics matching `cron-egress-nftables.sh`, while enforcing BOTH IPv4 and IPv6 CIDRs
 * (including `::ffff:0:0/96`, `::ffff:0:0:0/96`, `::/96`, and `64:ff9b::/96`).
 */
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";

const MODULE_DIR = path.dirname(fileURLToPath(import.meta.url));

/** Canonical unmodified deny-CIDR source shared with `cron-egress-nftables.sh` and Squid. */
export const DEFAULT_DENY_CIDRS_PATH = path.resolve(MODULE_DIR, "../../infra/egress-deny-cidrs.txt");

interface Ipv4Cidr {
  readonly raw: string;
  readonly network: bigint;
  readonly mask: bigint;
}

interface Ipv6Cidr {
  readonly raw: string;
  readonly network: bigint;
  readonly mask: bigint;
}

export interface DenyCidrList {
  readonly ipv4Count: number;
  readonly ipv6Count: number;
  readonly totalCount: number;
  readonly isDenied: (ip: string) => boolean;
}

const STRICT_IPV4_OCTET_RE = /^(?:0|[1-9][0-9]{0,2})$/;
const STRICT_CIDR_PREFIX_RE = /^(?:0|[1-9][0-9]{0,2})$/;
const DECIMAL_INT_RE = /^[0-9]+$/;
const HEX_INT_RE = /^0[xX][0-9a-fA-F]+$/;
const OCTAL_INT_RE = /^0[0-7]+$/;
const LDH_DOMAIN_RE =
  /^(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$/;

// Escape-only check for ASCII non-printable/whitespace and all non-ASCII code points
// (covers U+200B, U+2028, U+2029, U+FEFF, Cyrillic homoglyphs, etc. without literal Unicode chars).
const NON_PRINTABLE_ASCII_RE = /[^\x21-\x7e]/;

/** Parses a strict canonical dotted-decimal IPv4 string (no leading-zero octal octets) to 32-bit bigint. */
export function parseStrictIpv4(raw: string): bigint | null {
  const parts = raw.split(".");
  if (parts.length !== 4) return null;
  let value = 0n;
  for (const part of parts) {
    if (!STRICT_IPV4_OCTET_RE.test(part)) return null;
    const n = Number.parseInt(part, 10);
    if (!Number.isInteger(n) || n < 0 || n > 255) return null;
    value = (value << 8n) | BigInt(n);
  }
  return value;
}

/** Parses an IPv6 string (including `::` compression and IPv4-embedded tails) to 128-bit bigint. */
export function parseStrictIpv6(raw: string): bigint | null {
  if (!raw || raw.includes("%") || /\s/.test(raw)) return null;
  if (net.isIPv6(raw) === false) return null;

  const lower = raw.toLowerCase();
  const doubleColonParts = lower.split("::");
  if (doubleColonParts.length > 2) return null;

  const parseSide = (side: string): number[] | null => {
    if (side === "") return [];
    const tokens = side.split(":");
    const groups: number[] = [];
    for (let i = 0; i < tokens.length; i += 1) {
      const tok = tokens[i];
      if (tok.includes(".")) {
        if (i !== tokens.length - 1) return null;
        const v4 = parseStrictIpv4(tok);
        if (v4 === null) return null;
        groups.push(Number((v4 >> 16n) & 0xffffn), Number(v4 & 0xffffn));
      } else {
        if (!/^[0-9a-f]{1,4}$/.test(tok)) return null;
        groups.push(Number.parseInt(tok, 16));
      }
    }
    return groups;
  };

  let groups: number[];
  if (doubleColonParts.length === 2) {
    const left = parseSide(doubleColonParts[0]);
    const right = parseSide(doubleColonParts[1]);
    if (left === null || right === null) return null;
    const missing = 8 - (left.length + right.length);
    if (missing < 1) return null;
    groups = [...left, ...Array<number>(missing).fill(0), ...right];
  } else {
    const all = parseSide(lower);
    if (all === null || all.length !== 8) return null;
    groups = all;
  }

  let value = 0n;
  for (const g of groups) {
    value = (value << 16n) | BigInt(g);
  }
  return value;
}

function makeMask(bits: number, prefix: number): bigint {
  if (prefix === 0) return 0n;
  const full = (1n << BigInt(bits)) - 1n;
  const shift = BigInt(bits - prefix);
  return (full << shift) & full;
}

/**
 * Parses `egress-deny-cidrs.txt` with reject-whole-file semantics matching `cron-egress-nftables.sh`:
 * - LF-only line endings (CRLF `\r` rejected fail-closed as trailing whitespace).
 * - Comments allowed ONLY on their own lines (`#...`).
 * - Trailing comments or whitespace on CIDR lines throw.
 * - Leading-zero octal IPv4 octets (`010.0.0.0/8`) throw.
 * - Empty CIDR files throw.
 */
export function parseDenyCidrList(content: string): DenyCidrList {
  const ipv4Cidrs: Ipv4Cidr[] = [];
  const ipv6Cidrs: Ipv6Cidr[] = [];

  const lines = content.split("\n");
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    if (line === "" || line.startsWith("#")) continue;
    if (/\s/.test(line) || line.includes("#")) {
      throw new Error(`egress-deny-cidrs.txt line ${i + 1}: whitespace, CR, or trailing comment forbidden: "${line}"`);
    }
    const slashIdx = line.indexOf("/");
    if (slashIdx <= 0 || slashIdx !== line.lastIndexOf("/")) {
      throw new Error(`egress-deny-cidrs.txt line ${i + 1}: invalid CIDR syntax: "${line}"`);
    }
    const addrStr = line.slice(0, slashIdx);
    const prefixStr = line.slice(slashIdx + 1);
    if (!STRICT_CIDR_PREFIX_RE.test(prefixStr)) {
      throw new Error(`egress-deny-cidrs.txt line ${i + 1}: invalid CIDR prefix: "${line}"`);
    }
    const prefix = Number.parseInt(prefixStr, 10);

    if (addrStr.includes(":")) {
      if (prefix < 0 || prefix > 128) {
        throw new Error(`egress-deny-cidrs.txt line ${i + 1}: IPv6 prefix out of range: "${line}"`);
      }
      const v6 = parseStrictIpv6(addrStr);
      if (v6 === null) {
        throw new Error(`egress-deny-cidrs.txt line ${i + 1}: invalid IPv6 address: "${line}"`);
      }
      const mask = makeMask(128, prefix);
      ipv6Cidrs.push({ raw: line, network: v6 & mask, mask });
    } else {
      if (prefix < 0 || prefix > 32) {
        throw new Error(`egress-deny-cidrs.txt line ${i + 1}: IPv4 prefix out of range: "${line}"`);
      }
      const v4 = parseStrictIpv4(addrStr);
      if (v4 === null) {
        throw new Error(`egress-deny-cidrs.txt line ${i + 1}: invalid IPv4 address (octal/malformed): "${line}"`);
      }
      const mask = makeMask(32, prefix);
      ipv4Cidrs.push({ raw: line, network: v4 & mask, mask });
    }
  }

  if (ipv4Cidrs.length === 0 && ipv6Cidrs.length === 0) {
    throw new Error("egress-deny-cidrs.txt: empty deny list rejected fail-closed");
  }

  const matchesIpv4 = (v4: bigint): boolean => {
    for (const c of ipv4Cidrs) {
      if ((v4 & c.mask) === c.network) return true;
    }
    return false;
  };

  const isDenied = (rawIp: string): boolean => {
    const trimmed = rawIp.trim();
    if (!trimmed) return true; // fail closed

    if (!trimmed.includes(":")) {
      const v4 = parseStrictIpv4(trimmed);
      if (v4 === null) return true; // fail closed on non-canonical IPv4
      return matchesIpv4(v4);
    }

    const v6 = parseStrictIpv6(trimmed);
    if (v6 === null) return true; // fail closed on unparseable IPv6
    for (const c of ipv6Cidrs) {
      if ((v6 & c.mask) === c.network) return true;
    }
    // Belt-and-braces: deny reserved IPv4-compatible (`::/96`), IPv4-mapped (`::ffff:0:0/96`),
    // and RFC 2765 SIIT IPv4-translated (`::ffff:0:0:0/96`) prefixes unconditionally / via v4 unwrap.
    const high96 = v6 >> 32n;
    if (high96 === 0n || high96 === 0xffffn || high96 === 0xffff0000n) {
      return true;
    }
    return false;
  };

  return {
    ipv4Count: ipv4Cidrs.length,
    ipv6Count: ipv6Cidrs.length,
    totalCount: ipv4Cidrs.length + ipv6Cidrs.length,
    isDenied,
  };
}

export function loadDenyCidrListFromFile(filePath: string = DEFAULT_DENY_CIDRS_PATH): DenyCidrList {
  const raw = fs.readFileSync(filePath, "utf8");
  return parseDenyCidrList(raw);
}

/**
 * Returns true if `rawHost` is an IPv4/IPv6 literal OR an obfuscated numeric IP representation
 * (decimal integer `2130706433`, hex `0x7f000001`, octal `0177.0.0.1`, shorthand `127.1`).
 */
export function isIpLiteralOrObfuscated(rawHost: string): boolean {
  const host = rawHost.trim();
  if (!host) return false;
  const unbracketed = host.startsWith("[") && host.endsWith("]") ? host.slice(1, -1) : host;
  if (net.isIP(unbracketed) !== 0) return true;
  if (unbracketed.includes(":")) return true;
  if (DECIMAL_INT_RE.test(unbracketed) || HEX_INT_RE.test(unbracketed) || OCTAL_INT_RE.test(unbracketed)) {
    return true;
  }
  const labels = unbracketed.split(".");
  if (labels.length >= 2 && labels.length <= 4) {
    const allNumeric = labels.every(
      (l) => DECIMAL_INT_RE.test(l) || HEX_INT_RE.test(l) || OCTAL_INT_RE.test(l),
    );
    if (allNumeric) return true;
  }
  return false;
}

export type HostNormalizeResult =
  | { readonly ok: true; readonly host: string }
  | { readonly ok: false; readonly reason: "ip_literal_denied" | "invalid_host" };

/**
 * Strictly canonicalizes a CONNECT / SNI / Host hostname:
 * - Rejects non-printable ASCII, whitespace, invisible/Unicode characters, homoglyphs, `@`, trailing dots.
 * - Rejects IPv4/IPv6/decimal/hex/octal/shorthand IP literals.
 * - Enforces lowercase LDH multi-label DNS syntax.
 */
export function normalizeCanonicalHost(rawHost: string): HostNormalizeResult {
  if (!rawHost || rawHost.length > 253) {
    return { ok: false, reason: "invalid_host" };
  }
  if (NON_PRINTABLE_ASCII_RE.test(rawHost)) {
    return { ok: false, reason: "invalid_host" };
  }
  if (rawHost.includes("@") || rawHost.endsWith(".") || rawHost.startsWith(".")) {
    return { ok: false, reason: "invalid_host" };
  }
  if (isIpLiteralOrObfuscated(rawHost)) {
    return { ok: false, reason: "ip_literal_denied" };
  }
  const lower = rawHost.toLowerCase();
  if (!LDH_DOMAIN_RE.test(lower)) {
    return { ok: false, reason: "invalid_host" };
  }
  return { ok: true, host: lower };
}

export type RequestTargetValidationResult =
  | { readonly ok: true; readonly pathname: string; readonly query: string }
  | { readonly ok: false; readonly reason: string };

/**
 * Validates an HTTP/1.1 origin-form request target (`/...`), rejecting absolute-form URLs,
 * scheme-relative targets (`//...`), backslashes, NUL bytes, path traversal (`..`, `.`),
 * and percent-encoded traversal/separator smuggling (`%2e`, `%2f`, `%5c`, `%00`).
 */
export function validateOriginFormTarget(rawTarget: string): RequestTargetValidationResult {
  if (!rawTarget || !rawTarget.startsWith("/") || rawTarget.startsWith("//")) {
    return { ok: false, reason: "request_target_not_origin_form" };
  }
  if (NON_PRINTABLE_ASCII_RE.test(rawTarget)) {
    return { ok: false, reason: "request_target_invalid_chars" };
  }
  if (rawTarget.includes("\\")) {
    return { ok: false, reason: "request_target_backslash" };
  }
  const lower = rawTarget.toLowerCase();
  if (
    lower.includes("%00") ||
    lower.includes("%2e") ||
    lower.includes("%2f") ||
    lower.includes("%5c")
  ) {
    return { ok: false, reason: "request_target_encoded_traversal" };
  }

  const qIdx = rawTarget.indexOf("?");
  const pathname = qIdx === -1 ? rawTarget : rawTarget.slice(0, qIdx);
  const query = qIdx === -1 ? "" : rawTarget.slice(qIdx + 1);

  if (pathname.includes(";") || pathname.toLowerCase().includes("%3b")) {
    return { ok: false, reason: "request_target_matrix_param" };
  }

  const segments = pathname.split("/");
  for (const seg of segments) {
    if (seg === "." || seg === "..") {
      return { ok: false, reason: "request_target_dot_segment" };
    }
  }
  return { ok: true, pathname, query };
}
