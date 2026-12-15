/**
 * Per-chain certificate minting for the egress chain (#11637 PR-3b2, Phase 5; CLO memo section 15 items 1 and 2, B-10).
 * Dispatcher side only: the hook bundle never imports this file (Guard 10 keys its closure by path).
 *
 * The runner image has no `openssl` binary and the app has no X.509 library, so this is a minimal DER encoder over
 * `node:crypto` (P-256 keys, ECDSA-SHA256 signatures). It mints exactly three shapes:
 * - the session MITM CA the injector signs its leaves with: `CA:TRUE, pathlen 0`, `keyCertSign | cRLSign`, and a CRITICAL
 *   name constraint whose permitted subtrees are the inject hosts and whose excluded subtrees are every IPv4 and IPv6
 *   address, so a client that trusts it can be shown no other name (Guard 6: the hosts come from `inject-hosts.ts`);
 * - a plain root (the hook-server and hook-client roots of the mTLS pair, item 1: separate from the session CA);
 * - a leaf signed by one of them, with its DNS names and one extended key usage.
 *
 * Keys are exported as SEC1 PEM (`EC PRIVATE KEY`), the form the premise probe fed the pinned injector and grpc-js.
 */
import { createHash, generateKeyPairSync, randomBytes, sign, type KeyObject } from "node:crypto";

// ---------------------------------------------------------------------------------------------------------------------------
// DER
// ---------------------------------------------------------------------------------------------------------------------------

function len(n: number): Buffer {
  if (n < 0x80) return Buffer.from([n]);
  const bytes: number[] = [];
  for (let v = n; v > 0; v >>= 8) bytes.unshift(v & 0xff);
  return Buffer.from([0x80 | bytes.length, ...bytes]);
}

const tlv = (tag: number, ...parts: Buffer[]): Buffer => {
  const value = Buffer.concat(parts);
  return Buffer.concat([Buffer.from([tag]), len(value.length), value]);
};
const seq = (...parts: Buffer[]): Buffer => tlv(0x30, ...parts);
const set = (...parts: Buffer[]): Buffer => tlv(0x31, ...parts);
const octets = (b: Buffer): Buffer => tlv(0x04, b);
const bool = (v: boolean): Buffer => tlv(0x01, Buffer.from([v ? 0xff : 0x00]));
const bitString = (b: Buffer, unusedBits = 0): Buffer => tlv(0x03, Buffer.from([unusedBits]), b);
const utf8 = (s: string): Buffer => tlv(0x0c, Buffer.from(s, "utf8"));

function integer(b: Buffer): Buffer {
  let v = b;
  while (v.length > 1 && v[0] === 0x00 && (v[1] & 0x80) === 0) v = v.subarray(1);
  if ((v[0] & 0x80) !== 0) v = Buffer.concat([Buffer.from([0x00]), v]);
  return tlv(0x02, v);
}
const smallInt = (n: number): Buffer => integer(Buffer.from([n]));

function oid(dotted: string): Buffer {
  const parts = dotted.split(".").map(Number);
  const out: number[] = [40 * parts[0] + parts[1]];
  for (const p of parts.slice(2)) {
    const stack: number[] = [p & 0x7f];
    for (let v = p >>> 7; v > 0; v >>>= 7) stack.unshift((v & 0x7f) | 0x80);
    out.push(...stack);
  }
  return tlv(0x06, Buffer.from(out));
}

/** UTCTime for years before 2050, GeneralizedTime after (RFC 5280 4.1.2.5). */
function time(d: Date): Buffer {
  const p = (n: number) => String(n).padStart(2, "0");
  const body = `${p(d.getUTCMonth() + 1)}${p(d.getUTCDate())}${p(d.getUTCHours())}${p(d.getUTCMinutes())}${p(d.getUTCSeconds())}Z`;
  const y = d.getUTCFullYear();
  return y < 2050 ? tlv(0x17, Buffer.from(`${p(y % 100)}${body}`, "ascii")) : tlv(0x18, Buffer.from(`${y}${body}`, "ascii"));
}

const OID = Object.freeze({
  ecdsaWithSha256: "1.2.840.10045.4.3.2",
  commonName: "2.5.4.3",
  subjectKeyIdentifier: "2.5.29.14",
  keyUsage: "2.5.29.15",
  subjectAltName: "2.5.29.17",
  basicConstraints: "2.5.29.19",
  nameConstraints: "2.5.29.30",
  authorityKeyIdentifier: "2.5.29.35",
  extKeyUsage: "2.5.29.37",
  serverAuth: "1.3.6.1.5.5.7.3.1",
  clientAuth: "1.3.6.1.5.5.7.3.2",
});

const extension = (id: string, critical: boolean, value: Buffer): Buffer => seq(oid(id), ...(critical ? [bool(true)] : []), octets(value));
const name = (cn: string): Buffer => seq(set(seq(oid(OID.commonName), utf8(cn))));
const dnsName = (host: string): Buffer => tlv(0x82, Buffer.from(host, "ascii"));

/** A DNS name the encoder accepts: lower-case LDH labels only (the inject hosts, `localhost`). */
const DNS_NAME = /^(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/;

// ---------------------------------------------------------------------------------------------------------------------------
// Certificates
// ---------------------------------------------------------------------------------------------------------------------------

export interface MintedCert {
  /** PEM `CERTIFICATE`. */
  certPem: string;
  /** PEM `EC PRIVATE KEY` (SEC1). */
  keyPem: string;
  /** For signing children; never written anywhere by this module. */
  readonly key: KeyObject;
  /** The subject key identifier (SHA-1 of the public key bits), for the child's authority key identifier. */
  readonly keyId: Buffer;
  readonly subject: string;
}

/** How long every minted certificate is valid. A chain lives at most as long as its token (about 1 hour); the injector's own leaves are rendered with `leaf_cert_expiry_hours: 24`. */
export const CHAIN_CERT_VALIDITY_MS = 25 * 60 * 60 * 1000;
/** Back-dating against small clock skew between the dispatcher and the clients that verify. */
const NOT_BEFORE_SKEW_MS = 5 * 60 * 1000;

function pem(label: string, der: Buffer): string {
  const b64 = der.toString("base64").replace(/(.{64})/g, "$1\n").replace(/\n$/, "");
  return `-----BEGIN ${label}-----\n${b64}\n-----END ${label}-----\n`;
}

function newKey(): { key: KeyObject; spki: Buffer; keyId: Buffer; keyPem: string } {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const spki = publicKey.export({ type: "spki", format: "der" });
  // The subjectPublicKey BIT STRING is the tail of the SPKI: for P-256 an uncompressed point, 65 bytes.
  const keyId = createHash("sha1").update(spki.subarray(spki.length - 65)).digest();
  return { key: privateKey, spki, keyId, keyPem: privateKey.export({ type: "sec1", format: "pem" }).toString() };
}

interface CertSpec {
  subject: string;
  issuer: { subject: string; key: KeyObject; keyId: Buffer } | null;
  extensions: Buffer[];
  now: number;
}

function build(spec: CertSpec): MintedCert {
  const k = newKey();
  const serial = randomBytes(16);
  serial[0] &= 0x7f;
  serial[0] |= 0x01; // positive and never a leading zero run
  const sigAlg = seq(oid(OID.ecdsaWithSha256));
  const issuerName = spec.issuer?.subject ?? spec.subject;
  const issuerKey = spec.issuer?.key ?? k.key;
  const exts = [
    ...spec.extensions,
    extension(OID.subjectKeyIdentifier, false, octets(k.keyId)),
    ...(spec.issuer ? [extension(OID.authorityKeyIdentifier, false, seq(tlv(0x80, spec.issuer.keyId)))] : []),
  ];
  const tbs = seq(
    tlv(0xa0, smallInt(2)),
    integer(serial),
    sigAlg,
    name(issuerName),
    seq(time(new Date(spec.now - NOT_BEFORE_SKEW_MS)), time(new Date(spec.now + CHAIN_CERT_VALIDITY_MS))),
    name(spec.subject),
    k.spki,
    tlv(0xa3, seq(...exts)),
  );
  const signature = sign("sha256", tbs, issuerKey); // DER-encoded ECDSA signature (node's default dsaEncoding)
  const cert = seq(tbs, sigAlg, bitString(signature));
  return { certPem: pem("CERTIFICATE", cert), keyPem: k.keyPem, key: k.key, keyId: k.keyId, subject: spec.subject };
}

const KEY_USAGE_CA = bitString(Buffer.from([0x06]), 1); // keyCertSign (5) | cRLSign (6)
const KEY_USAGE_LEAF = bitString(Buffer.from([0x80]), 7); // digitalSignature (0)

/** A root for one side of the hook's mTLS pair (`CA:TRUE, pathlen 0`, no name constraint). */
export function mintRoot(subject: string, now: number = Date.now()): MintedCert {
  return build({
    subject,
    issuer: null,
    now,
    extensions: [extension(OID.basicConstraints, true, seq(bool(true), smallInt(0))), extension(OID.keyUsage, true, KEY_USAGE_CA)],
  });
}

/**
 * The session MITM CA: a root whose CRITICAL name constraint permits exactly `permittedHosts` (and their subdomains, per RFC
 * 5280 dNSName semantics) and excludes every IP address. Throws on an empty host set or a name that is not lower-case LDH.
 */
export function mintNameConstrainedCa(subject: string, permittedHosts: readonly string[], now: number = Date.now()): MintedCert {
  if (permittedHosts.length === 0) throw new Error("x509: a name-constrained CA needs at least one permitted host");
  for (const h of permittedHosts) if (!DNS_NAME.test(h)) throw new Error("x509: a permitted host is not a lower-case DNS name");
  const permitted = tlv(0xa0, ...permittedHosts.map((h) => seq(dnsName(h))));
  const excluded = tlv(0xa1, seq(tlv(0x87, Buffer.alloc(8))), seq(tlv(0x87, Buffer.alloc(32))));
  return build({
    subject,
    issuer: null,
    now,
    extensions: [
      extension(OID.basicConstraints, true, seq(bool(true), smallInt(0))),
      extension(OID.keyUsage, true, KEY_USAGE_CA),
      extension(OID.nameConstraints, true, seq(permitted, excluded)),
    ],
  });
}

/** A leaf signed by `issuer`, valid for `dnsNames`, with one extended key usage. */
export function mintLeaf(issuer: MintedCert, subject: string, dnsNames: readonly string[], usage: "serverAuth" | "clientAuth", now: number = Date.now()): MintedCert {
  for (const h of dnsNames) if (!DNS_NAME.test(h)) throw new Error("x509: a leaf name is not a lower-case DNS name");
  return build({
    subject,
    issuer: { subject: issuer.subject, key: issuer.key, keyId: issuer.keyId },
    now,
    extensions: [
      extension(OID.basicConstraints, true, seq()),
      extension(OID.keyUsage, true, KEY_USAGE_LEAF),
      extension(OID.extKeyUsage, false, seq(oid(usage === "serverAuth" ? OID.serverAuth : OID.clientAuth))),
      ...(dnsNames.length > 0 ? [extension(OID.subjectAltName, false, seq(...dnsNames.map(dnsName)))] : []),
    ],
  });
}
