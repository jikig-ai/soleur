/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Per-Session `egress.sock` CONNECT Router,
 * Pure-Node TLS-Terminating Hop-Side GitHub Injector (RFC 5280 Name-Constrained CA),
 * & Hermetic HTTPS GitHub Stub (`S3-5`–`S3-8`, CTO T2 & T3).
 *
 * Wire-contract parity with `apps/web-platform/infra/egress-forwarder.mjs:214-377`:
 * - Standard `CONNECT <host>:443 HTTP/1.1` with single `Proxy-Authorization: Basic`
 * - `407` missing/wrong/duplicate Proxy-Authorization
 * - `405` non-CONNECT method, `400` malformed target
 * - `403` non-443 port, deny-CIDRs (loopback IPv4/IPv6 `::1`, `localhost`, `169.254.169.254`,
 *   RFC1918 `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, link-local/ULA IPv6),
 *   multi-trailing-dot inject spellings (`api.github.com..`), non-allowlisted hosts
 * - ClientHello SNI pre-inspection on non-inject tunnels rejecting inject-host SNI mismatches
 * - Plain-HTTP-inside-443-tunnel refusal (non-TLS first byte closed fail-closed)
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 * Zero production imports, zero cross-spike imports, zero real credentials.
 */
import { createHash } from "node:crypto";
import fs from "node:fs";
import https from "node:https";
import net, { type AddressInfo, type Server, type Socket } from "node:net";
import path from "node:path";
import tls from "node:tls";
import zlib from "node:zlib";
import { constantTimeEquals } from "./model-broker";
import { mintNameConstrainedSessionCa, mintServerLeaf, type MintedCert } from "./x509-ca";

/** Matches canonical `apps/web-platform/server/credential-broker/inject-hosts.ts` (`GITHUB_INJECT_HOSTS`). */
export const S3_INJECT_HOSTS: ReadonlySet<string> = new Set([
  "github.com",
  "api.github.com",
  "uploads.github.com",
  "codeload.github.com",
]);

export interface EgressLogEntry {
  readonly event: string;
  readonly sessionId: string;
  readonly host?: string;
  readonly status?: number;
  readonly reason?: string;
}

export interface ParsedConnectTarget {
  readonly host: string;
  readonly port: number;
  readonly isIpv6: boolean;
  readonly isInjectHost: boolean;
  readonly isMultiDotInjectSpelling: boolean;
}

/**
 * Matches `egress-forwarder.mjs:219-231` (`parseTarget`).
 * Rejects leading-zero ports (`:0443`), invalid IPv6, and flags multi-trailing-dot inject spellings.
 */
export function parseConnectTarget(raw: string): ParsedConnectTarget | null {
  const v6 = /^\[([0-9A-Fa-f:.]+)\]:([1-9][0-9]{0,4})$/.exec(raw);
  const hp = v6 ?? /^([A-Za-z0-9._-]+):([1-9][0-9]{0,4})$/.exec(raw);
  if (!hp) return null;
  if (v6 && !net.isIPv6(v6[1])) return null;
  const port = Number(hp[2]);
  if (port > 65535) return null;
  const lower = hp[1].toLowerCase();
  const host = lower.endsWith(".") ? lower.slice(0, -1) : lower;
  const isInjectHost = !v6 && S3_INJECT_HOSTS.has(host);
  const isMultiDotInjectSpelling =
    !v6 && !isInjectHost && S3_INJECT_HOSTS.has(lower.replace(/\.+$/, ""));
  return {
    host,
    port,
    isIpv6: Boolean(v6),
    isInjectHost,
    isMultiDotInjectSpelling,
  };
}

function parseIpv4Bytes(h: string): readonly [number, number, number, number] | null {
  if (!net.isIPv4(h)) return null;
  const parts = h.split(".").map(Number);
  if (parts.length !== 4 || parts.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return null;
  return [parts[0], parts[1], parts[2], parts[3]];
}

function isDeniedIpv4Bytes(a: number, b: number): boolean {
  if (a === 0 || a === 10 || a === 127) return true;
  if (a === 169 && b === 254) return true; // cloud metadata / link-local
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 168) return true;
  if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT
  if (a >= 224) return true; // multicast / reserved
  return false;
}

/** Expands any valid IPv6 literal (including `::` and dotted-IPv4 tails) into 8×16-bit groups. */
function expandIpv6Groups(raw: string): readonly number[] | null {
  if (!net.isIPv6(raw)) return null;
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
        const v4 = parseIpv4Bytes(tok);
        if (!v4) return null;
        groups.push((v4[0] << 8) | v4[1], (v4[2] << 8) | v4[3]);
      } else {
        if (!/^[0-9a-f]{1,4}$/.test(tok)) return null;
        groups.push(Number.parseInt(tok, 16));
      }
    }
    return groups;
  };

  if (doubleColonParts.length === 1) {
    const g = parseSide(doubleColonParts[0]);
    return g && g.length === 8 ? g : null;
  }
  const left = parseSide(doubleColonParts[0]);
  const right = parseSide(doubleColonParts[1]);
  if (!left || !right || left.length + right.length > 8) return null;
  const missing = 8 - left.length - right.length;
  return [...left, ...Array<number>(missing).fill(0), ...right];
}

/**
 * Returns true if `host` is a denied private/loopback/metadata IP or localhost spelling,
 * canonicalizing all IPv6 compressed, expanded, IPv4-mapped (`::ffff:0:0/96`), IPv4-compatible
 * (`::/96`), and NAT64 (`64:ff9b::/96`) encodings numerically.
 */
export function isDeniedTargetHost(host: string): boolean {
  const h = host.toLowerCase().replace(/\.+$/, "");
  if (h === "" || h === "localhost" || h.endsWith(".localhost")) return true;
  const v4 = parseIpv4Bytes(h);
  if (v4) {
    return isDeniedIpv4Bytes(v4[0], v4[1]);
  }
  const v6 = expandIpv6Groups(h);
  if (v6) {
    const [g0, g1, g2, g3, g4, g5, g6, g7] = v6;
    const allZeroPrefix = g0 === 0 && g1 === 0 && g2 === 0 && g3 === 0 && g4 === 0;
    // :: (unspecified) and ::1 (loopback)
    if (allZeroPrefix && g5 === 0 && g6 === 0 && (g7 === 0 || g7 === 1)) return true;
    // ::ffff:0:0/96 (IPv4-mapped) or ::/96 (IPv4-compatible) or 64:ff9b::/96 (NAT64)
    const isMapped = allZeroPrefix && (g5 === 0xffff || g5 === 0);
    const isNat64 = g0 === 0x0064 && g1 === 0xff9b && g2 === 0 && g3 === 0 && g4 === 0 && g5 === 0;
    if (isMapped || isNat64) {
      const a = (g6 >> 8) & 0xff;
      const b = g6 & 0xff;
      return isDeniedIpv4Bytes(a, b);
    }
    // fe80::/10 (link-local), fc00::/7 (ULA), ff00::/8 (multicast)
    if ((g0 & 0xffc0) === 0xfe80) return true;
    if ((g0 & 0xfe00) === 0xfc00) return true;
    if ((g0 & 0xff00) === 0xff00) return true;
    return false;
  }
  return false;
}

/**
 * Matches `egress-forwarder.mjs:238-297` (`helloVerdict` / `firstFlightVerdict`).
 * Inspects a TLS ClientHello for SNI matching any inject host on a non-inject tunnel.
 */
export function inspectClientHelloSni(buf: Buffer): "more" | "pass" | "inject" | "malformed" {
  const hs: Buffer[] = [];
  let off = 0;
  for (;;) {
    if (buf.length - off < 5) return "more";
    if (buf[off] !== 0x16) return "malformed";
    const recLen = buf.readUInt16BE(off + 3);
    if (recLen === 0 || recLen > 16384) return "malformed";
    if (buf.length - off - 5 < recLen) return "more";
    hs.push(buf.subarray(off + 5, off + 5 + recLen));
    off += 5 + recLen;
    const h = Buffer.concat(hs);
    if (h.length < 4) continue;
    if (h[0] !== 0x01) return "malformed";
    const bodyLen = h.readUIntBE(1, 3);
    if (h.length < 4 + bodyLen) continue;
    return parseClientHelloBodySni(h.subarray(4, 4 + bodyLen));
  }
}

function parseClientHelloBodySni(b: Buffer): "pass" | "inject" | "malformed" {
  let p = 0;
  const has = (n: number) => p + n <= b.length;
  if (!has(34)) return "malformed";
  p += 34;
  if (!has(1)) return "malformed";
  const sid = b[p++];
  if (sid > 32 || !has(sid)) return "malformed";
  p += sid;
  if (!has(2)) return "malformed";
  const suites = b.readUInt16BE(p);
  p += 2;
  if (suites < 2 || suites % 2 !== 0 || !has(suites)) return "malformed";
  p += suites;
  if (!has(1)) return "malformed";
  const comp = b[p++];
  if (comp < 1 || !has(comp)) return "malformed";
  p += comp;
  if (p === b.length) return "pass";
  if (!has(2)) return "malformed";
  const extLen = b.readUInt16BE(p);
  p += 2;
  if (p + extLen !== b.length) return "malformed";

  let sni: string | null = null;
  while (p < b.length) {
    if (!has(4)) return "malformed";
    const extType = b.readUInt16BE(p);
    const len = b.readUInt16BE(p + 2);
    p += 4;
    if (!has(len)) return "malformed";
    if (extType === 0) {
      if (sni !== null) return "malformed";
      const d = b.subarray(p, p + len);
      if (d.length < 5 || d.readUInt16BE(0) !== d.length - 2 || d[2] !== 0 || d.readUInt16BE(3) !== d.length - 5) {
        return "malformed";
      }
      sni = d.subarray(5).toString("latin1");
    }
    p += len;
  }
  if (sni === null) return "pass";
  if (!/^[A-Za-z0-9._-]+$/.test(sni)) return "malformed";
  const norm = sni.toLowerCase().replace(/\.+$/, "");
  if (norm === "") return "malformed";
  return S3_INJECT_HOSTS.has(norm) ? "inject" : "pass";
}

/**
 * Builds a minimal valid TLS 1.2 ClientHello carrying the given SNI hostname (shared by
 * offline unit tests and live `run-s3-live.ts` SNI-mismatch probes).
 */
export function buildMinimalClientHelloWithSni(sniHost: string): Buffer {
  const hostBuf = Buffer.from(sniHost, "ascii");
  const sniList = Buffer.alloc(3 + hostBuf.length);
  sniList[0] = 0;
  sniList.writeUInt16BE(hostBuf.length, 1);
  hostBuf.copy(sniList, 3);
  const sniPayload = Buffer.alloc(2 + sniList.length);
  sniPayload.writeUInt16BE(sniList.length, 0);
  sniList.copy(sniPayload, 2);

  const ext = Buffer.alloc(4 + sniPayload.length);
  ext.writeUInt16BE(0x0000, 0);
  ext.writeUInt16BE(sniPayload.length, 2);
  sniPayload.copy(ext, 4);

  const body = Buffer.concat([
    Buffer.from([0x03, 0x03]),
    Buffer.alloc(32, 0xab),
    Buffer.from([0x00]),
    Buffer.from([0x00, 0x02, 0x13, 0x01]),
    Buffer.from([0x01, 0x00]),
    Buffer.from([(ext.length >> 8) & 0xff, ext.length & 0xff]),
    ext,
  ]);
  const hs = Buffer.concat([
    Buffer.from([0x01, (body.length >> 16) & 0xff, (body.length >> 8) & 0xff, body.length & 0xff]),
    body,
  ]);
  return Buffer.concat([
    Buffer.from([0x16, 0x03, 0x01, (hs.length >> 8) & 0xff, hs.length & 0xff]),
    hs,
  ]);
}

// ---------------------------------------------------------------------------
// Hermetic HTTPS GitHub Stub (verifies hop-injected real decoy GitHub token)
// ---------------------------------------------------------------------------

export interface GithubStubRequestRecord {
  readonly method: string;
  readonly hostHeader: string;
  readonly path: string;
  readonly authorization: string | null;
  readonly authValid: boolean;
  readonly statusReturned: number;
}

export interface HermeticGithubStubHandle {
  readonly port: number;
  readonly caCertPem: string;
  readonly getRequests: () => readonly GithubStubRequestRecord[];
  readonly close: () => Promise<void>;
}

/**
 * Builds a minimal valid git smart-HTTP pkt-line response for `git ls-remote` / `git clone` / `git push`
 * verification without needing external internet access.
 */
function pktLine(line: string): Buffer {
  const payload = Buffer.from(line, "utf8");
  const lenHex = (payload.length + 4).toString(16).padStart(4, "0");
  return Buffer.concat([Buffer.from(lenHex, "ascii"), payload]);
}

const PKT_FLUSH = Buffer.from("0000", "ascii");

function encodeGitPackObject(typeNum: 1 | 2 | 3, data: Buffer): Buffer {
  const headerBytes: number[] = [];
  let size = data.length;
  let first = ((typeNum & 0x07) << 4) | (size & 0x0f);
  size >>>= 4;
  if (size > 0) first |= 0x80;
  headerBytes.push(first);
  while (size > 0) {
    let b = size & 0x7f;
    size >>>= 7;
    if (size > 0) b |= 0x80;
    headerBytes.push(b);
  }
  return Buffer.concat([Buffer.from(headerBytes), zlib.deflateSync(data)]);
}

function buildMinimalGitRepoPack(): { readonly commitHex: string; readonly pack: Buffer } {
  const blobData = Buffer.from("s3-clone-ok\n", "utf8");
  const blobShaRaw = createHash("sha1")
    .update(`blob ${blobData.length}\0`)
    .update(blobData)
    .digest();

  const treeData = Buffer.concat([Buffer.from("100644 README.md\0", "utf8"), blobShaRaw]);
  const treeShaHex = createHash("sha1")
    .update(`tree ${treeData.length}\0`)
    .update(treeData)
    .digest("hex");

  const commitData = Buffer.from(
    `tree ${treeShaHex}\nauthor S3 Spike <s3@soleur.test> 1700000000 +0000\ncommitter S3 Spike <s3@soleur.test> 1700000000 +0000\n\ns3 clone fixture\n`,
    "utf8",
  );
  const commitHex = createHash("sha1")
    .update(`commit ${commitData.length}\0`)
    .update(commitData)
    .digest("hex");

  const packHead = Buffer.alloc(12);
  packHead.write("PACK", 0, "ascii");
  packHead.writeUInt32BE(2, 4);
  packHead.writeUInt32BE(3, 8);

  const packBody = Buffer.concat([
    packHead,
    encodeGitPackObject(1, commitData),
    encodeGitPackObject(2, treeData),
    encodeGitPackObject(3, blobData),
  ]);
  const checksum = createHash("sha1").update(packBody).digest();
  return { commitHex, pack: Buffer.concat([packBody, checksum]) };
}

export async function startHermeticGithubStub(opts: {
  readonly expectedRealGithubToken: string;
  readonly repoPath?: string;
}): Promise<HermeticGithubStubHandle> {
  const ca = mintNameConstrainedSessionCa("s3-github-stub-root", [...S3_INJECT_HOSTS]);
  const leaf = mintServerLeaf(ca, "api.github.com", { dnsNames: [...S3_INJECT_HOSTS] });
  const expectedBearer = `Bearer ${opts.expectedRealGithubToken}`;
  const expectedBasic = `Basic ${Buffer.from(`x-access-token:${opts.expectedRealGithubToken}`, "utf8").toString("base64")}`;
  const expectedRepo = opts.repoPath ?? "/spike/alpha.git";
  const repoPack = buildMinimalGitRepoPack();
  const records: GithubStubRequestRecord[] = [];

  const server = https.createServer(
    {
      key: leaf.keyPem,
      cert: leaf.certPem,
    },
    (req, res) => {
      const chunks: Buffer[] = [];
      req.on("data", (c: Buffer) => chunks.push(c));
      req.on("end", () => {
        const auth = typeof req.headers.authorization === "string" ? req.headers.authorization : null;
        const authValid = auth === expectedBearer || auth === expectedBasic;
        const rawUrl = req.url ?? "/";
        const hostHeader = String(req.headers.host ?? "");

        if (!authValid) {
          records.push({
            method: req.method ?? "GET",
            hostHeader,
            path: rawUrl,
            authorization: auth,
            authValid: false,
            statusReturned: 401,
          });
          res.writeHead(401, { "content-type": "application/json" });
          res.end(JSON.stringify({ message: "Bad credentials (S3 hermetic stub)" }));
          return;
        }

        // Git smart-HTTP discovery (`git ls-remote` / `git clone` / `git push`).
        if (rawUrl.startsWith(`${expectedRepo}/info/refs?service=git-upload-pack`)) {
          const body = Buffer.concat([
            pktLine("# service=git-upload-pack\n"),
            PKT_FLUSH,
            pktLine(
              `${repoPack.commitHex} HEAD\0multi_ack_detailed thin-pack side-band side-band-64k symref=HEAD:refs/heads/main agent=s3-stub/1.0\n`,
            ),
            pktLine(`${repoPack.commitHex} refs/heads/main\n`),
            PKT_FLUSH,
          ]);
          records.push({
            method: req.method ?? "GET",
            hostHeader,
            path: rawUrl,
            authorization: auth,
            authValid: true,
            statusReturned: 200,
          });
          res.writeHead(200, {
            "content-type": "application/x-git-upload-pack-advertisement",
            "content-length": body.length,
          });
          res.end(body);
          return;
        }

        if (rawUrl === `${expectedRepo}/git-upload-pack` && req.method === "POST") {
          const sideband = Buffer.concat([Buffer.from([0x01]), repoPack.pack]);
          const body = Buffer.concat([
            pktLine("NAK\n"),
            Buffer.from((sideband.length + 4).toString(16).padStart(4, "0"), "ascii"),
            sideband,
            PKT_FLUSH,
          ]);
          records.push({
            method: "POST",
            hostHeader,
            path: rawUrl,
            authorization: auth,
            authValid: true,
            statusReturned: 200,
          });
          res.writeHead(200, {
            "content-type": "application/x-git-upload-pack-result",
            "content-length": body.length,
          });
          res.end(body);
          return;
        }

        if (rawUrl.startsWith(`${expectedRepo}/info/refs?service=git-receive-pack`)) {
          const body = Buffer.concat([
            pktLine("# service=git-receive-pack\n"),
            PKT_FLUSH,
            pktLine(
              "0000000000000000000000000000000000000000 capabilities^{}\0report-status delete-refs side-band-64k agent=s3-stub/1.0\n",
            ),
            PKT_FLUSH,
          ]);
          records.push({
            method: req.method ?? "GET",
            hostHeader,
            path: rawUrl,
            authorization: auth,
            authValid: true,
            statusReturned: 200,
          });
          res.writeHead(200, {
            "content-type": "application/x-git-receive-pack-advertisement",
            "content-length": body.length,
          });
          res.end(body);
          return;
        }

        if (rawUrl === `${expectedRepo}/git-receive-pack` && req.method === "POST") {
          const innerStatus = Buffer.concat([
            pktLine("unpack ok\n"),
            pktLine("ok refs/heads/main\n"),
            PKT_FLUSH,
          ]);
          const sideband = Buffer.concat([Buffer.from([0x01]), innerStatus]);
          const body = Buffer.concat([
            Buffer.from((sideband.length + 4).toString(16).padStart(4, "0"), "ascii"),
            sideband,
            PKT_FLUSH,
          ]);
          records.push({
            method: "POST",
            hostHeader,
            path: rawUrl,
            authorization: auth,
            authValid: true,
            statusReturned: 200,
          });
          res.writeHead(200, {
            "content-type": "application/x-git-receive-pack-result",
            "content-length": body.length,
          });
          res.end(body);
          return;
        }

        // REST API response.
        const body = JSON.stringify({
          ok: true,
          repo: "spike/alpha",
          path: rawUrl,
          host: hostHeader,
          authenticated: true,
        });
        records.push({
          method: req.method ?? "GET",
          hostHeader,
          path: rawUrl,
          authorization: auth,
          authValid: true,
          statusReturned: 200,
        });
        res.writeHead(200, {
          "content-type": "application/json",
          "content-length": Buffer.byteLength(body),
        });
        res.end(body);
      });
    },
  );

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      server.off("error", reject);
      server.on("error", () => {});
      resolve();
    });
  });

  return {
    port: (server.address() as AddressInfo).port,
    caCertPem: ca.certPem,
    getRequests: () => [...records],
    close: async () => {
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
        server.closeAllConnections();
      });
    },
  };
}

// ---------------------------------------------------------------------------
// Per-Session `egress.sock` CONNECT Router + TLS-Terminating Hop-Side Injector
// ---------------------------------------------------------------------------

export interface EgressBrokerConfig {
  readonly sessionId: string;
  /** Per-session sandbox-facing proxy username:password (`EGRESS_SESSION_TOKEN` equivalent). */
  readonly proxyAuthUserPass: string;
  /**
   * Optional host-only internal router-to-injector credential (mirrors `egress-forwarder.mjs`
   * `routerCredential` separation; held strictly in host broker memory, NEVER passed to sandbox).
   */
  readonly internalRouterSecret?: string;
  /** Real synthetic GitHub decoy token held EXCLUSIVELY in host broker memory. */
  readonly realGithubDecoyToken: string;
  /** Local hermetic HTTPS GitHub stub port and root CA PEM. */
  readonly githubStubPort: number;
  readonly githubStubCaPem: string;
  /** Optional non-inject passthrough test server port (for SNI mismatch testing). */
  readonly nonInjectAllowlistedHosts?: ReadonlySet<string>;
  readonly nonInjectPassthroughPort?: number;
  /** Listen on UDS path (`egress.sock`) or loopback TCP if omitted. */
  readonly unixSocketPath?: string;
}

export interface EgressBrokerHandle {
  readonly sessionCaCertPem: string;
  /** Private CA key stays in host memory (exposed ONLY for negative-test leaf minting in tests). */
  readonly sessionCa: MintedCert;
  readonly port: number | null;
  readonly unixSocketPath: string | null;
  readonly getLogs: () => readonly EgressLogEntry[];
  readonly getStats: () => {
    readonly totalConnections: number;
    readonly injectedRequests: number;
    readonly authRefusals: number;
    readonly policyRefusals: number;
    readonly sniRefusals: number;
    readonly plainHttpIn443Refusals: number;
  };
  readonly close: () => Promise<void>;
}

const MAX_CONNECT_HEAD_BYTES = 16 * 1024;
const SNI_HOLD_MAX_BYTES = 16 * 1024;
const HOLD_TIMEOUT_MS = 5_000;
const MAX_INJECT_HEAD_BYTES = 32 * 1024;
const MAX_INJECT_BODY_BYTES = 4 * 1024 * 1024;
const RFC9110_HEADER_NAME_RE = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/;
const INJECT_HOP_BY_HOP = new Set<string>([
  "authorization",
  "proxy-authorization",
  "connection",
  "host",
  "keep-alive",
  "proxy-authenticate",
  "proxy-connection",
  "te",
  "trailer",
  "transfer-encoding",
  "upgrade",
]);

function writeHttpStatus(sock: Socket, status: number, text: string, extraHeaders = ""): void {
  if (sock.destroyed) return;
  sock.end(
    `HTTP/1.1 ${status} ${text}\r\nConnection: close\r\nContent-Length: 0\r\n${extraHeaders}\r\n`,
  );
}

/**
 * Starts the per-session `egress.sock` CONNECT router + pure-Node TLS-terminating injector.
 * - Mints one ephemeral P-256 ECDSA CA per session with CRITICAL RFC 5280 Name Constraints
 *   permitting ONLY `S3_INJECT_HOSTS` and excluding all IPv4/IPv6 ranges.
 * - Enforces `egress-forwarder.mjs` CONNECT validation (`400` target before `407` auth),
 *   single `Proxy-Authorization: Basic`, deny-CIDR/IPv6/port-80/multi-trailing-dot/non-allowlisted
 *   refusals, ClientHello SNI checks on non-inject tunnels, and plain-HTTP-in-443 refusal.
 * - Terminates TLS ONLY for `S3_INJECT_HOSTS`, strips any sandbox `Authorization`, injects the
 *   real session GitHub decoy (`Basic x-access-token:<real>` for `github.com` git smart-HTTP,
 *   `Bearer <real>` for `api.github.com` / `uploads.github.com` / `codeload.github.com`), and
 *   forwards over verified TLS to the hermetic HTTPS stub.
 */
export async function startEgressCredentialBroker(
  cfg: EgressBrokerConfig,
): Promise<EgressBrokerHandle> {
  const sessionCa = mintNameConstrainedSessionCa(
    `soleur-s3-session-ca-${cfg.sessionId}`,
    [...S3_INJECT_HOSTS],
  );
  // Hold host-only internal router secret exclusively inside broker closure (never serialized/logged).
  const internalRouterSecret = cfg.internalRouterSecret ?? `s3-internal-router-${cfg.sessionId}`;
  const leafCache = new Map<string, MintedCert>();
  const getLeafForHost = (host: string): MintedCert => {
    let leaf = leafCache.get(host);
    if (!leaf) {
      leaf = mintServerLeaf(sessionCa, host, { dnsNames: [host] });
      leafCache.set(host, leaf);
    }
    return leaf;
  };

  const expectedBasicToken = Buffer.from(cfg.proxyAuthUserPass, "utf8").toString("base64");
  const logs: EgressLogEntry[] = [];
  let totalConnections = 0;
  let injectedRequests = 0;
  let authRefusals = 0;
  let policyRefusals = 0;
  let sniRefusals = 0;
  let plainHttpIn443Refusals = 0;

  const activeSockets = new Set<Socket>();

  const handleInjectTunnel = (client: Socket, host: string, initialRest: Buffer): void => {
    // Reject plain HTTP inside a 443 tunnel (first byte must be TLS record 0x16 Handshake).
    let firstByteHandled = false;
    const firstByteTimer = setTimeout(() => {
      if (firstByteHandled) return;
      firstByteHandled = true;
      client.off("data", inspectFirstByte);
      client.off("end", onFirstByteEnd);
      client.destroy();
    }, HOLD_TIMEOUT_MS);
    firstByteTimer.unref();

    const onFirstByteEnd = (): void => {
      if (firstByteHandled) return;
      firstByteHandled = true;
      clearTimeout(firstByteTimer);
      client.destroy();
    };

    const inspectFirstByte = (firstBuf: Buffer): void => {
      if (firstByteHandled) return;
      firstByteHandled = true;
      clearTimeout(firstByteTimer);
      client.off("end", onFirstByteEnd);
      if (firstBuf.length === 0) return;
      if (firstBuf[0] !== 0x16) {
        plainHttpIn443Refusals += 1;
        logs.push({
          event: "egress_plain_http_in_443_refused",
          sessionId: cfg.sessionId,
          host,
          reason: "no_tls_client_hello",
        });
        client.destroy();
        return;
      }

      // Ensure host-only internal router secret is populated in broker memory (never exposed to sandbox).
      if (internalRouterSecret.length === 0) {
        client.destroy();
        return;
      }

      const leaf = getLeafForHost(host);
      client.pause();
      client.unshift(firstBuf);
      const tlsSocket = new tls.TLSSocket(client, {
        isServer: true,
        key: leaf.keyPem,
        cert: leaf.certPem,
        minVersion: "TLSv1.2",
      });
      activeSockets.add(tlsSocket);
      tlsSocket.on("close", () => activeSockets.delete(tlsSocket));
      tlsSocket.on("error", () => tlsSocket.destroy());

      // Parse HTTP/1.1 requests over the terminated TLS stream and forward credentialed to stub.
      let reqBuf = Buffer.alloc(0);
      let processing = false;

      const drainRequests = async (): Promise<void> => {
        if (processing) return;
        processing = true;
        try {
          for (;;) {
            if (tlsSocket.destroyed || tlsSocket.writableEnded) break;
            const headEnd = reqBuf.indexOf("\r\n\r\n");
            if (headEnd < 0) {
              if (reqBuf.length > MAX_INJECT_HEAD_BYTES) {
                tlsSocket.destroy();
              }
              break;
            }
            if (headEnd > MAX_INJECT_HEAD_BYTES) {
              tlsSocket.destroy();
              break;
            }
            const headStr = reqBuf.subarray(0, headEnd).toString("latin1");
            const lines = headStr.split("\r\n");
            const reqLine = /^([A-Z]+)\s+(\S+)\s+HTTP\/1\.[01]$/.exec(lines[0] ?? "");
            if (!reqLine || !reqLine[2].startsWith("/")) {
              tlsSocket.destroy();
              break;
            }
            const method = reqLine[1];
            const reqPath = reqLine[2];
            const headers = new Map<string, string>();
            let contentLengthCount = 0;
            let invalidHeader = false;
            for (const line of lines.slice(1)) {
              const colon = line.indexOf(":");
              if (colon <= 0) {
                invalidHeader = true;
                break;
              }
              const name = line.slice(0, colon).trim().toLowerCase();
              const val = line.slice(colon + 1).trim();
              if (!RFC9110_HEADER_NAME_RE.test(name) || /[\r\n\0]/.test(val)) {
                invalidHeader = true;
                break;
              }
              if (name === "content-length") contentLengthCount += 1;
              if (name === "transfer-encoding") {
                // Reject chunked/TE requests fail-closed to prevent CL.TE smuggling.
                invalidHeader = true;
                break;
              }
              if (name === "connection") {
                const prev = headers.get("connection");
                headers.set("connection", prev ? `${prev}, ${val}` : val);
              } else {
                headers.set(name, val);
              }
            }
            if (invalidHeader || contentLengthCount > 1) {
              tlsSocket.destroy();
              break;
            }
            let contentLen = 0;
            const rawContentLen = headers.get("content-length");
            if (rawContentLen !== undefined) {
              if (!/^\d+$/.test(rawContentLen)) {
                tlsSocket.destroy();
                break;
              }
              contentLen = Number(rawContentLen);
              if (!Number.isSafeInteger(contentLen) || contentLen < 0 || contentLen > MAX_INJECT_BODY_BYTES) {
                tlsSocket.destroy();
                break;
              }
            }
            const bodyStart = headEnd + 4;
            if (reqBuf.length < bodyStart + contentLen) break;
            const reqBody = reqBuf.subarray(bodyStart, bodyStart + contentLen);
            reqBuf = reqBuf.subarray(bodyStart + contentLen);

            // Strip client authorization and all hop-by-hop / Connection-nominated / prototype keys.
            const connNominated = new Set(
              (headers.get("connection") ?? "")
                .split(",")
                .map((s) => s.trim().toLowerCase())
                .filter(Boolean),
            );
            const fwdHeaders: Record<string, string> = Object.fromEntries(
              [...headers.entries()].filter(
                ([k]) =>
                  k !== "__proto__" &&
                  k !== "constructor" &&
                  k !== "prototype" &&
                  !INJECT_HOP_BY_HOP.has(k) &&
                  !connNominated.has(k),
              ),
            );
            fwdHeaders.host = host;
            fwdHeaders.authorization =
              host === "github.com"
                ? `Basic ${Buffer.from(`x-access-token:${cfg.realGithubDecoyToken}`, "utf8").toString("base64")}`
                : `Bearer ${cfg.realGithubDecoyToken}`;

            injectedRequests += 1;

            await new Promise<void>((resolve) => {
              let settled = false;
              let up: ReturnType<typeof https.request> | null = null;
              const onClientClose = (): void => {
                up?.destroy();
                finish(502);
              };
              const finish = (loggedStatus: number): void => {
                if (settled) return;
                settled = true;
                tlsSocket.off("close", onClientClose);
                logs.push({
                  event: "egress_injected_request",
                  sessionId: cfg.sessionId,
                  host,
                  status: loggedStatus,
                });
                resolve();
              };

              tlsSocket.once("close", onClientClose);
              try {
                up = https.request(
                  {
                    host: "127.0.0.1",
                    port: cfg.githubStubPort,
                    servername: host,
                    ca: cfg.githubStubCaPem,
                    rejectUnauthorized: true,
                    method,
                    path: reqPath,
                    headers: fwdHeaders,
                  },
                  (upRes) => {
                    const resChunks: Buffer[] = [];
                    upRes.on("data", (c: Buffer) => resChunks.push(c));
                    upRes.on("error", () => {
                      if (!tlsSocket.destroyed) {
                        tlsSocket.end("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                      }
                      finish(502);
                    });
                    upRes.on("close", () => {
                      if (!settled) {
                        if (!tlsSocket.destroyed) tlsSocket.destroy();
                        finish(502);
                      }
                    });
                    upRes.on("end", () => {
                      const status = upRes.statusCode ?? 502;
                      const resBody = Buffer.concat(resChunks);
                      const statusLine = `HTTP/1.1 ${status} ${upRes.statusMessage ?? "OK"}\r\n`;
                      const ct = String(upRes.headers["content-type"] ?? "application/octet-stream");
                      const rawResp = Buffer.concat([
                        Buffer.from(
                          `${statusLine}Content-Type: ${ct}\r\nContent-Length: ${resBody.length}\r\nConnection: close\r\n\r\n`,
                          "latin1",
                        ),
                        resBody,
                      ]);
                      if (!tlsSocket.destroyed) {
                        tlsSocket.end(rawResp);
                      }
                      finish(status);
                    });
                  },
                );
                up.on("error", () => {
                  if (!tlsSocket.destroyed) {
                    tlsSocket.end("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                  }
                  finish(502);
                });
                if (reqBody.length > 0) up.write(reqBody);
                up.end();
              } catch {
                if (!tlsSocket.destroyed) tlsSocket.destroy();
                finish(400);
              }
            });
            // Response always sets Connection: close; stop processing pipelined bytes.
            break;
          }
        } finally {
          processing = false;
        }
      };

      tlsSocket.on("data", (chunk: Buffer) => {
        if (reqBuf.length + chunk.length > MAX_INJECT_HEAD_BYTES + MAX_INJECT_BODY_BYTES) {
          tlsSocket.destroy();
          return;
        }
        reqBuf = Buffer.concat([reqBuf, chunk]);
        void drainRequests().catch(() => tlsSocket.destroy());
      });
    };

    if (initialRest.length > 0) {
      inspectFirstByte(initialRest);
    } else {
      client.once("data", inspectFirstByte);
      client.once("end", onFirstByteEnd);
    }
  };

  const handleNonInjectTunnel = (client: Socket, host: string, initialRest: Buffer): void => {
    // Hold ClientHello bytes and reject if SNI normalizes to an inject host (CTO Q4 / egress-forwarder.mjs).
    const held: Buffer[] = [];
    let heldLen = 0;
    let settled = false;

    const holdTimer = setTimeout(() => {
      finish(false, "sni_timeout");
    }, HOLD_TIMEOUT_MS);
    holdTimer.unref();

    const finish = (allow: boolean, reason?: string): void => {
      if (settled) return;
      settled = true;
      clearTimeout(holdTimer);
      client.off("data", onData);
      client.off("end", onEnd);
      if (!allow) {
        sniRefusals += 1;
        logs.push({
          event: "egress_sni_refused",
          sessionId: cfg.sessionId,
          host,
          reason: reason ?? "sni_rejected",
        });
        client.destroy();
        return;
      }
      if (!cfg.nonInjectPassthroughPort) {
        client.destroy();
        return;
      }
      const upstream = net.connect({ host: "127.0.0.1", port: cfg.nonInjectPassthroughPort }, () => {
        for (const b of held) upstream.write(b);
        client.pipe(upstream);
        upstream.pipe(client);
      });
      activeSockets.add(upstream);
      upstream.on("close", () => {
        activeSockets.delete(upstream);
        client.destroy();
      });
      client.on("close", () => upstream.destroy());
      upstream.on("error", () => client.destroy());
      client.on("error", () => upstream.destroy());
    };

    const onEnd = (): void => {
      if (heldLen > 0) finish(false, "sni_incomplete");
      else {
        settled = true;
        clearTimeout(holdTimer);
        client.destroy();
      }
    };

    const onData = (chunk: Buffer): void => {
      held.push(chunk);
      heldLen += chunk.length;
      const combined = held.length === 1 ? chunk : Buffer.concat(held);
      if (combined[0] !== 0x16) {
        finish(false, "plain_http_on_non_inject_443");
        return;
      }
      const verdict = inspectClientHelloSni(combined);
      if (verdict === "more") {
        if (heldLen > SNI_HOLD_MAX_BYTES) finish(false, "sni_incomplete");
        return;
      }
      if (verdict === "inject" || verdict === "malformed") {
        finish(false, verdict === "inject" ? "sni_inject_host" : "sni_malformed");
        return;
      }
      finish(true);
    };

    client.on("data", onData);
    client.once("end", onEnd);
    if (initialRest.length > 0) onData(initialRest);
  };

  const server: Server = net.createServer((client: Socket) => {
    totalConnections += 1;
    activeSockets.add(client);
    client.on("close", () => activeSockets.delete(client));
    client.on("error", () => client.destroy());

    let headBuf = Buffer.alloc(0);
    let headDone = false;
    const headTimer = setTimeout(() => {
      if (headDone) return;
      headDone = true;
      client.off("data", onHeadData);
      client.destroy();
    }, HOLD_TIMEOUT_MS);
    headTimer.unref();

    const onHeadData = (chunk: Buffer): void => {
      if (headDone) return;
      headBuf = Buffer.concat([headBuf, chunk]);
      const endIdx = headBuf.indexOf("\r\n\r\n");
      if (endIdx < 0) {
        if (headBuf.length > MAX_CONNECT_HEAD_BYTES) {
          headDone = true;
          clearTimeout(headTimer);
          client.off("data", onHeadData);
          policyRefusals += 1;
          writeHttpStatus(client, 400, "Bad Request");
          client.destroy();
        }
        return;
      }

      headDone = true;
      clearTimeout(headTimer);
      client.off("data", onHeadData);
      const headStr = headBuf.subarray(0, endIdx).toString("latin1");
      const rest = headBuf.subarray(endIdx + 4);
      const lines = headStr.split("\r\n");
      const reqParts = /^([A-Z]+)\s+(\S+)\s+HTTP\/1\.[01]$/.exec(lines[0] ?? "");
      if (!reqParts) {
        policyRefusals += 1;
        logs.push({ event: "egress_malformed_request", sessionId: cfg.sessionId, status: 400 });
        writeHttpStatus(client, 400, "Bad Request");
        return;
      }

      const method = reqParts[1];
      const rawTarget = reqParts[2];

      if (method !== "CONNECT") {
        policyRefusals += 1;
        logs.push({ event: "egress_method_refused", sessionId: cfg.sessionId, status: 405 });
        writeHttpStatus(client, 405, "Method Not Allowed");
        return;
      }

      // Match egress-forwarder.mjs F105 order: parseTarget (400) BEFORE Proxy-Authorization (407).
      const target = parseConnectTarget(rawTarget);
      if (!target) {
        policyRefusals += 1;
        logs.push({ event: "egress_malformed_target", sessionId: cfg.sessionId, status: 400 });
        writeHttpStatus(client, 400, "Bad Request");
        return;
      }

      // Single Proxy-Authorization: Basic header required (case-insensitive scheme, [ \t]+ space).
      const proxyAuthHeaders = lines
        .slice(1)
        .filter((l) => /^proxy-authorization:/i.test(l))
        .map((l) => l.slice(l.indexOf(":") + 1).trim());

      const authMatch =
        proxyAuthHeaders.length === 1 ? /^basic[ \t]+(\S+)$/i.exec(proxyAuthHeaders[0]) : null;

      if (!authMatch || !constantTimeEquals(authMatch[1], expectedBasicToken)) {
        authRefusals += 1;
        logs.push({
          event: "egress_proxy_auth_refused",
          sessionId: cfg.sessionId,
          status: 407,
          reason: proxyAuthHeaders.length === 0 ? "missing" : proxyAuthHeaders.length > 1 ? "duplicate" : "mismatch",
        });
        writeHttpStatus(client, 407, "Proxy Authentication Required", 'Proxy-Authenticate: Basic realm="soleur-s3"\r\n');
        return;
      }

      if (target.port !== 443) {
        policyRefusals += 1;
        logs.push({
          event: "egress_non_443_refused",
          sessionId: cfg.sessionId,
          host: target.host,
          status: 403,
          reason: "port_not_443",
        });
        writeHttpStatus(client, 403, "Forbidden");
        return;
      }

      if (target.isMultiDotInjectSpelling) {
        policyRefusals += 1;
        logs.push({
          event: "egress_multidot_spelling_refused",
          sessionId: cfg.sessionId,
          host: target.host,
          status: 403,
          reason: "multi_trailing_dot_inject_spelling",
        });
        writeHttpStatus(client, 403, "Forbidden");
        return;
      }

      if (isDeniedTargetHost(target.host)) {
        policyRefusals += 1;
        logs.push({
          event: "egress_deny_cidr_refused",
          sessionId: cfg.sessionId,
          host: target.host,
          status: 403,
          reason: "denied_host_or_cidr",
        });
        writeHttpStatus(client, 403, "Forbidden");
        return;
      }

      if (target.isInjectHost) {
        client.write("HTTP/1.1 200 Connection Established\r\n\r\n");
        handleInjectTunnel(client, target.host, rest);
        return;
      }

      if (cfg.nonInjectAllowlistedHosts?.has(target.host)) {
        client.write("HTTP/1.1 200 Connection Established\r\n\r\n");
        handleNonInjectTunnel(client, target.host, rest);
        return;
      }

      policyRefusals += 1;
      logs.push({
        event: "egress_unallowlisted_host_refused",
        sessionId: cfg.sessionId,
        host: target.host,
        status: 403,
        reason: "host_not_allowlisted",
      });
      writeHttpStatus(client, 403, "Forbidden");
    };

    client.on("data", onHeadData);
  });

  let port: number | null = null;
  let unixSocketPath: string | null = null;

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    if (cfg.unixSocketPath) {
      const resolvedSock = path.resolve(cfg.unixSocketPath);
      unixSocketPath = resolvedSock;
      fs.mkdirSync(path.dirname(resolvedSock), { recursive: true, mode: 0o700 });
      try {
        fs.unlinkSync(resolvedSock);
      } catch {
        /* absent */
      }
      server.listen(resolvedSock, () => {
        server.off("error", reject);
        server.on("error", () => {});
        try {
          fs.chmodSync(resolvedSock, 0o600);
          resolve();
        } catch (err) {
          server.close();
          reject(err);
        }
      });
    } else {
      server.listen(0, "127.0.0.1", () => {
        server.off("error", reject);
        server.on("error", () => {});
        port = (server.address() as AddressInfo).port;
        resolve();
      });
    }
  });

  return {
    sessionCaCertPem: sessionCa.certPem,
    sessionCa,
    port,
    unixSocketPath,
    getLogs: () => [...logs],
    getStats: () => ({
      totalConnections,
      injectedRequests,
      authRefusals,
      policyRefusals,
      sniRefusals,
      plainHttpIn443Refusals,
    }),
    close: async () => {
      for (const s of activeSockets) s.destroy();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      if (unixSocketPath) {
        try {
          fs.unlinkSync(unixSocketPath);
        } catch {
          /* already removed */
        }
      }
    },
  };
}
