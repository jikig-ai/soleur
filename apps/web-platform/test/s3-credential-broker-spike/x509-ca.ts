/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Self-Contained Pure-Node P-256 ECDSA
 * X.509 v3 Certificate Minter with CRITICAL RFC 5280 Name Constraints (CTO T3, 2026-12-27).
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 * Zero production imports, zero external packages, zero `openssl` CLI dependency.
 */
import { createHash, generateKeyPairSync, randomBytes, sign, type KeyObject } from "node:crypto";
import type net from "node:net";
import tls from "node:tls";

function derLen(n: number): Buffer {
  if (n < 0x80) return Buffer.from([n]);
  const bytes: number[] = [];
  for (let v = n; v > 0; v >>= 8) bytes.unshift(v & 0xff);
  return Buffer.from([0x80 | bytes.length, ...bytes]);
}

const tlv = (tag: number, ...parts: Buffer[]): Buffer => {
  const val = Buffer.concat(parts);
  return Buffer.concat([Buffer.from([tag]), derLen(val.length), val]);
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

function derTime(d: Date): Buffer {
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
});

const extension = (id: string, critical: boolean, value: Buffer): Buffer =>
  seq(oid(id), ...(critical ? [bool(true)] : []), octets(value));
const dn = (cn: string): Buffer => seq(set(seq(oid(OID.commonName), utf8(cn))));
const dnsName = (host: string): Buffer => tlv(0x82, Buffer.from(host, "ascii"));
const ipAddressSan = (ipv4: readonly [number, number, number, number]): Buffer =>
  tlv(0x87, Buffer.from(ipv4));

const DNS_NAME_RE =
  /^(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/;

export interface MintedCert {
  readonly certPem: string;
  readonly keyPem: string;
  readonly key: KeyObject;
  readonly keyId: Buffer;
  readonly subject: string;
}

const VALIDITY_MS = 24 * 60 * 60 * 1000;
const NOT_BEFORE_SKEW_MS = 5 * 60 * 1000;

function toPem(label: string, der: Buffer): string {
  const b64 = der.toString("base64").replace(/(.{64})/g, "$1\n").replace(/\n$/, "");
  return `-----BEGIN ${label}-----\n${b64}\n-----END ${label}-----\n`;
}

function generateEcP256(): { key: KeyObject; spki: Buffer; keyId: Buffer; keyPem: string } {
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

function buildCert(spec: {
  subject: string;
  issuer: { subject: string; key: KeyObject; keyId: Buffer } | null;
  extensions: Buffer[];
  now: number;
}): MintedCert {
  const k = generateEcP256();
  const serial = randomBytes(16);
  serial[0] &= 0x7f;
  serial[0] |= 0x01;
  const sigAlg = seq(oid(OID.ecdsaWithSha256));
  const issuerSubject = spec.issuer?.subject ?? spec.subject;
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
    dn(issuerSubject),
    seq(derTime(new Date(spec.now - NOT_BEFORE_SKEW_MS)), derTime(new Date(spec.now + VALIDITY_MS))),
    dn(spec.subject),
    k.spki,
    tlv(0xa3, seq(...exts)),
  );
  const sig = sign("sha256", tbs, issuerKey);
  const cert = seq(tbs, sigAlg, bitString(sig));
  return {
    certPem: toPem("CERTIFICATE", cert),
    keyPem: k.keyPem,
    key: k.key,
    keyId: k.keyId,
    subject: spec.subject,
  };
}

const KEY_USAGE_CA = bitString(Buffer.from([0x06]), 1); // keyCertSign | cRLSign
const KEY_USAGE_LEAF = bitString(Buffer.from([0x80]), 7); // digitalSignature

/**
 * Mints a per-session P-256 ECDSA MITM CA with `CA:TRUE, pathlen 0` and CRITICAL
 * RFC 5280 Name Constraints permitting ONLY `permittedHosts` DNS subtrees and excluding
 * all IPv4 (`0.0.0.0/0`) and IPv6 (`::/0`) addresses.
 */
export function mintNameConstrainedSessionCa(
  subject: string,
  permittedHosts: readonly string[],
  now: number = Date.now(),
): MintedCert {
  if (permittedHosts.length === 0) {
    throw new Error("x509-ca: permittedHosts must be non-empty");
  }
  for (const h of permittedHosts) {
    if (!DNS_NAME_RE.test(h)) {
      throw new Error(`x509-ca: invalid DNS host in permittedHosts: ${h}`);
    }
  }
  const permitted = tlv(0xa0, ...permittedHosts.map((h) => seq(dnsName(h))));
  // Excluded IP subtrees: 8 zero bytes = 0.0.0.0/0 (IPv4), 32 zero bytes = ::/0 (IPv6).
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

/**
 * Mints a serverAuth leaf certificate signed by `issuer` for the given DNS names
 * and/or IPv4 literal SANs (used both for legitimate inject hosts and negative Name-Constraints probes).
 */
export function mintServerLeaf(
  issuer: MintedCert,
  subject: string,
  opts: {
    readonly dnsNames?: readonly string[];
    readonly ipv4Sans?: readonly (readonly [number, number, number, number])[];
    readonly now?: number;
  },
): MintedCert {
  const sanEntries: Buffer[] = [];
  for (const h of opts.dnsNames ?? []) {
    if (!DNS_NAME_RE.test(h)) {
      throw new Error(`x509-ca: invalid leaf DNS name: ${h}`);
    }
    sanEntries.push(dnsName(h));
  }
  for (const ip of opts.ipv4Sans ?? []) {
    sanEntries.push(ipAddressSan(ip));
  }
  return buildCert({
    subject,
    issuer: { subject: issuer.subject, key: issuer.key, keyId: issuer.keyId },
    now: opts.now ?? Date.now(),
    extensions: [
      extension(OID.basicConstraints, true, seq()),
      extension(OID.keyUsage, true, KEY_USAGE_LEAF),
      extension(OID.extKeyUsage, false, seq(oid(OID.serverAuth))),
      ...(sanEntries.length > 0 ? [extension(OID.subjectAltName, false, seq(...sanEntries))] : []),
    ],
  });
}

/**
 * Verifies a minted TLS server leaf against `caCertPem` using a real local Node TLS
 * handshake (tracking & tearing down server-side sockets cleanly so `srv.close()` never hangs).
 */
export async function verifyLeafAgainstCa(
  leaf: { readonly keyPem: string; readonly certPem: string },
  caCertPem: string,
  servername?: string,
): Promise<boolean> {
  const sockets = new Set<net.Socket>();
  const srv = tls.createServer({ key: leaf.keyPem, cert: leaf.certPem }, (s) => {
    sockets.add(s);
    s.on("close", () => sockets.delete(s));
    s.on("error", () => s.destroy());
    s.end("ok");
  });
  srv.on("tlsClientError", (_err, s) => s.destroy());
  srv.on("error", () => {});
  await new Promise<void>((resolve, reject) => {
    srv.once("error", reject);
    srv.listen(0, "127.0.0.1", () => {
      srv.off("error", reject);
      resolve();
    });
  });
  const port = (srv.address() as net.AddressInfo).port;
  try {
    await new Promise<void>((resolve, reject) => {
      const cli = tls.connect(
        {
          host: "127.0.0.1",
          port,
          ca: caCertPem,
          rejectUnauthorized: true,
          ...(servername ? { servername } : {}),
        },
        () => {
          cli.end();
          resolve();
        },
      );
      cli.on("error", (err) => {
        cli.destroy();
        reject(err);
      });
    });
    return true;
  } catch {
    return false;
  } finally {
    for (const s of sockets) s.destroy();
    await new Promise<void>((resolve) => srv.close(() => resolve()));
  }
}
