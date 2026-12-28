/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Self-Contained Zero-Dep ECDSA P-256
 * X.509 DER Certificate Minter (Name-Constrained Session MITM CA, Separate Upstream Root CA,
 * and SAN-Bound Leaf Certificates).
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Zero production imports; mirrors the RFC 5280 critical Name Constraints pattern in
 * `apps/web-platform/server/egress-chain/x509.ts › mintNameConstrainedCa()` without cross-importing.
 */
import { createHash, generateKeyPairSync, randomBytes, sign, type KeyObject } from "node:crypto";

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

function time(d: Date): Buffer {
  const p = (n: number) => String(n).padStart(2, "0");
  const body = `${p(d.getUTCMonth() + 1)}${p(d.getUTCDate())}${p(d.getUTCHours())}${p(d.getUTCMinutes())}${p(d.getUTCSeconds())}Z`;
  const y = d.getUTCFullYear();
  return y < 2050
    ? tlv(0x17, Buffer.from(`${p(y % 100)}${body}`, "ascii"))
    : tlv(0x18, Buffer.from(`${y}${body}`, "ascii"));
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

const extension = (id: string, critical: boolean, value: Buffer): Buffer =>
  seq(oid(id), ...(critical ? [bool(true)] : []), octets(value));
const name = (cn: string): Buffer => seq(set(seq(oid(OID.commonName), utf8(cn))));
const dnsName = (host: string): Buffer => tlv(0x82, Buffer.from(host, "ascii"));

const DNS_NAME =
  /^(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/;

export interface MintedCert {
  readonly certPem: string;
  readonly keyPem: string;
  readonly key: KeyObject;
  readonly keyId: Buffer;
  readonly subject: string;
}

const CERT_VALIDITY_MS = 24 * 60 * 60 * 1000;
const NOT_BEFORE_SKEW_MS = 5 * 60 * 1000;
const KEY_USAGE_CA = bitString(Buffer.from([0x06]), 1); // keyCertSign | cRLSign
const KEY_USAGE_LEAF = bitString(Buffer.from([0x80]), 7); // digitalSignature

function pem(label: string, der: Buffer): string {
  const b64 = der
    .toString("base64")
    .replace(/(.{64})/g, "$1\n")
    .replace(/\n$/, "");
  return `-----BEGIN ${label}-----\n${b64}\n-----END ${label}-----\n`;
}

function newKey(): { key: KeyObject; spki: Buffer; keyId: Buffer; keyPem: string } {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const spki = publicKey.export({ type: "spki", format: "der" });
  const keyId = createHash("sha1").update(spki.subarray(spki.length - 65)).digest();
  return {
    key: privateKey,
    spki,
    keyId,
    keyPem: privateKey.export({ type: "sec1", format: "pem" }).toString(),
  };
}

interface CertSpec {
  readonly subject: string;
  readonly issuer: { readonly subject: string; readonly key: KeyObject; readonly keyId: Buffer } | null;
  readonly extensions: readonly Buffer[];
  readonly now: number;
}

function buildCert(spec: CertSpec): MintedCert {
  const k = newKey();
  const serial = randomBytes(16);
  serial[0] &= 0x7f;
  serial[0] |= 0x01;
  const sigAlg = seq(oid(OID.ecdsaWithSha256));
  const issuerName = spec.issuer?.subject ?? spec.subject;
  const issuerKey = spec.issuer?.key ?? k.key;
  const exts = [
    ...spec.extensions,
    extension(OID.subjectKeyIdentifier, false, octets(k.keyId)),
    ...(spec.issuer
      ? [extension(OID.authorityKeyIdentifier, false, seq(tlv(0x80, spec.issuer.keyId)))]
      : []),
  ];
  const tbs = seq(
    tlv(0xa0, smallInt(2)),
    integer(serial),
    sigAlg,
    name(issuerName),
    seq(time(new Date(spec.now - NOT_BEFORE_SKEW_MS)), time(new Date(spec.now + CERT_VALIDITY_MS))),
    name(spec.subject),
    k.spki,
    tlv(0xa3, seq(...exts)),
  );
  const signature = sign("sha256", tbs, issuerKey);
  const cert = seq(tbs, sigAlg, bitString(signature));
  return {
    certPem: pem("CERTIFICATE", cert),
    keyPem: k.keyPem,
    key: k.key,
    keyId: k.keyId,
    subject: spec.subject,
  };
}

/** Mints an unconstrained mock upstream root CA (`CA:TRUE, pathlen 0`). */
export function mintRoot(subject: string, now: number = Date.now()): MintedCert {
  return buildCert({
    subject,
    issuer: null,
    now,
    extensions: [
      extension(OID.basicConstraints, true, seq(bool(true), smallInt(0))),
      extension(OID.keyUsage, true, KEY_USAGE_CA),
    ],
  });
}

/**
 * Mints an ephemeral per-session MITM CA carrying a CRITICAL RFC 5280 Name Constraints
 * extension permitting ONLY `permittedHosts` and excluding all IPv4 (`0.0.0.0/0`) and IPv6 (`::/0`).
 */
export function mintNameConstrainedCa(
  subject: string,
  permittedHosts: readonly string[],
  now: number = Date.now(),
): MintedCert {
  if (permittedHosts.length === 0) {
    throw new Error("x509: a name-constrained CA needs at least one permitted host");
  }
  for (const h of permittedHosts) {
    if (!DNS_NAME.test(h)) {
      throw new Error(`x509: permitted host is not lower-case LDH DNS: ${h}`);
    }
  }
  const permitted = tlv(0xa0, ...permittedHosts.map((h) => seq(dnsName(h))));
  const excluded = tlv(0xa1, seq(tlv(0x87, Buffer.alloc(8))), seq(tlv(0x87, Buffer.alloc(32))));
  return buildCert({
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

/** Mints a SAN-bound leaf certificate signed by `issuer`. */
export function mintLeaf(
  issuer: MintedCert,
  subject: string,
  dnsNames: readonly string[],
  usage: "serverAuth" | "clientAuth",
  now: number = Date.now(),
): MintedCert {
  for (const h of dnsNames) {
    if (!DNS_NAME.test(h)) {
      throw new Error(`x509: leaf DNS name is not lower-case LDH: ${h}`);
    }
  }
  return buildCert({
    subject,
    issuer: { subject: issuer.subject, key: issuer.key, keyId: issuer.keyId },
    now,
    extensions: [
      extension(OID.basicConstraints, true, seq()),
      extension(OID.keyUsage, true, KEY_USAGE_LEAF),
      extension(
        OID.extKeyUsage,
        false,
        seq(oid(usage === "serverAuth" ? OID.serverAuth : OID.clientAuth)),
      ),
      ...(dnsNames.length > 0 ? [extension(OID.subjectAltName, false, seq(...dnsNames.map(dnsName)))] : []),
    ],
  });
}
