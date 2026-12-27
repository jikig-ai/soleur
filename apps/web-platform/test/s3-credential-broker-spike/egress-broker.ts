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
import { createHash, timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import https from "node:https";
import net, { type AddressInfo, type Server, type Socket } from "node:net";
import path from "node:path";
import tls from "node:tls";
import { mintNameConstrainedSessionCa, mintServerLeaf, type MintedCert } from "./x509-ca";

export const S3_INJECT_HOSTS: ReadonlySet<string> = new Set([
  "github.com",
  "api.github.com",
  "uploads.github.com",
  "gist.github.com",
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

/**
 * Returns true if `host` is a denied private/loopback/metadata IP or localhost spelling.
 */
export function isDeniedTargetHost(host: string): boolean {
  const h = host.toLowerCase().replace(/\.+$/, "");
  if (h === "" || h === "localhost" || h.endsWith(".localhost")) return true;
  if (net.isIPv4(h)) {
    const parts = h.split(".").map(Number);
    const [a, b] = parts;
    if (a === 0 || a === 10 || a === 127) return true;
    if (a === 169 && b === 254) return true; // cloud metadata / link-local
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT
    return false;
  }
  if (net.isIPv6(h)) {
    if (h === "::1" || h === "::") return true;
    if (h.startsWith("::ffff:")) {
      const mapped = h.slice(7);
      return isDeniedTargetHost(mapped);
    }
    if (h.startsWith("fe8") || h.startsWith("fe9") || h.startsWith("fea") || h.startsWith("feb")) return true;
    if (h.startsWith("fc") || h.startsWith("fd")) return true;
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

function constantTimeEquals(a: string, b: string): boolean {
  const ha = createHash("sha256").update(a, "utf8").digest();
  const hb = createHash("sha256").update(b, "utf8").digest();
  return timingSafeEqual(ha, hb);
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

export async function startHermeticGithubStub(opts: {
  readonly expectedRealGithubToken: string;
  readonly repoPath?: string;
}): Promise<HermeticGithubStubHandle> {
  const ca = mintNameConstrainedSessionCa("s3-github-stub-root", [...S3_INJECT_HOSTS]);
  const leaf = mintServerLeaf(ca, "api.github.com", { dnsNames: [...S3_INJECT_HOSTS] });
  const expectedBearer = `Bearer ${opts.expectedRealGithubToken}`;
  const expectedBasic = `Basic ${Buffer.from(`x-access-token:${opts.expectedRealGithubToken}`, "utf8").toString("base64")}`;
  const expectedRepo = opts.repoPath ?? "/spike/alpha.git";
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
              "1111111111111111111111111111111111111111 HEAD\0multi_ack thin-pack side-band side-band-64k symref=HEAD:refs/heads/main agent=s3-stub/1.0\n",
            ),
            pktLine("1111111111111111111111111111111111111111 refs/heads/main\n"),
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
    server.listen(0, "127.0.0.1", () => resolve());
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
  /** Per-session proxy username:password expected in `Proxy-Authorization: Basic`. */
  readonly proxyAuthUserPass: string;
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
 * - Enforces `egress-forwarder.mjs` CONNECT validation, single `Proxy-Authorization: Basic`,
 *   deny-CIDR/IPv6/port-80/multi-trailing-dot/non-allowlisted refusals, ClientHello SNI checks
 *   on non-inject tunnels, and plain-HTTP-in-443 refusal.
 * - Terminates TLS ONLY for `S3_INJECT_HOSTS`, strips any sandbox `Authorization`, injects the
 *   real session GitHub decoy (`Basic x-access-token:<real>` for `github.com` git smart-HTTP,
 *   `Bearer <real>` for `api.github.com` / `uploads.github.com` / `gist.github.com`), and forwards
 *   over verified TLS to the hermetic HTTPS stub.
 */
export async function startEgressCredentialBroker(
  cfg: EgressBrokerConfig,
): Promise<EgressBrokerHandle> {
  const sessionCa = mintNameConstrainedSessionCa(
    `soleur-s3-session-ca-${cfg.sessionId}`,
    [...S3_INJECT_HOSTS],
  );
  const leafCache = new Map<string, MintedCert>();
  const getLeafForHost = (host: string): MintedCert => {
    let leaf = leafCache.get(host);
    if (!leaf) {
      leaf = mintServerLeaf(sessionCa, host, { dnsNames: [host] });
      leafCache.set(host, leaf);
    }
    return leaf;
  };

  const expectedProxyAuth = `Basic ${Buffer.from(cfg.proxyAuthUserPass, "utf8").toString("base64")}`;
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
    const inspectFirstByte = (firstBuf: Buffer): void => {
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

      const leaf = getLeafForHost(host);
      client.pause();
      client.unshift(firstBuf);
      const tlsSocket = new tls.TLSSocket(client, {
        isServer: true,
        key: leaf.keyPem,
        cert: leaf.certPem,
        minVersion: "TLSv1.2",
      });
      tlsSocket.on("error", () => tlsSocket.destroy());

      // Parse HTTP/1.1 requests over the terminated TLS stream and forward credentialed to stub.
      let reqBuf = Buffer.alloc(0);
      let processing = false;

      const drainRequests = async (): Promise<void> => {
        if (processing) return;
        processing = true;
        try {
          for (;;) {
            const headEnd = reqBuf.indexOf("\r\n\r\n");
            if (headEnd < 0) break;
            const headStr = reqBuf.subarray(0, headEnd).toString("latin1");
            const lines = headStr.split("\r\n");
            const reqLine = /^([A-Z]+)\s+(\S+)\s+HTTP\/1\.[01]$/.exec(lines[0] ?? "");
            if (!reqLine) {
              tlsSocket.destroy();
              break;
            }
            const method = reqLine[1];
            const reqPath = reqLine[2];
            const headers: Record<string, string> = {};
            for (const line of lines.slice(1)) {
              const colon = line.indexOf(":");
              if (colon <= 0) continue;
              const name = line.slice(0, colon).trim().toLowerCase();
              const val = line.slice(colon + 1).trim();
              headers[name] = val;
            }
            const contentLen = headers["content-length"] ? Number.parseInt(headers["content-length"], 10) : 0;
            const bodyStart = headEnd + 4;
            if (reqBuf.length < bodyStart + contentLen) break;
            const reqBody = reqBuf.subarray(bodyStart, bodyStart + contentLen);
            reqBuf = reqBuf.subarray(bodyStart + contentLen);

            // Strip client authorization and inject ONLY this session's real GitHub decoy.
            const fwdHeaders: Record<string, string> = {};
            for (const [k, v] of Object.entries(headers)) {
              if (k === "authorization" || k === "proxy-authorization" || k === "connection" || k === "host") {
                continue;
              }
              fwdHeaders[k] = v;
            }
            fwdHeaders.host = host;
            fwdHeaders.authorization =
              host === "github.com"
                ? `Basic ${Buffer.from(`x-access-token:${cfg.realGithubDecoyToken}`, "utf8").toString("base64")}`
                : `Bearer ${cfg.realGithubDecoyToken}`;

            injectedRequests += 1;
            logs.push({
              event: "egress_injected_request",
              sessionId: cfg.sessionId,
              host,
              status: 200,
            });

            await new Promise<void>((resolve) => {
              const up = https.request(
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
                  upRes.on("end", () => {
                    const resBody = Buffer.concat(resChunks);
                    const statusLine = `HTTP/1.1 ${upRes.statusCode ?? 502} ${upRes.statusMessage ?? "OK"}\r\n`;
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
                    resolve();
                  });
                },
              );
              up.on("error", () => {
                if (!tlsSocket.destroyed) {
                  tlsSocket.end("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                }
                resolve();
              });
              if (reqBody.length > 0) up.write(reqBody);
              up.end();
            });
          }
        } finally {
          processing = false;
        }
      };

      tlsSocket.on("data", (chunk: Buffer) => {
        reqBuf = Buffer.concat([reqBuf, chunk]);
        void drainRequests();
      });
    };

    if (initialRest.length > 0) {
      inspectFirstByte(initialRest);
    } else {
      client.once("data", inspectFirstByte);
    }
  };

  const handleNonInjectTunnel = (client: Socket, host: string, initialRest: Buffer): void => {
    // Hold ClientHello bytes and reject if SNI normalizes to an inject host (CTO Q4 / egress-forwarder.mjs).
    const held: Buffer[] = [];
    let heldLen = 0;
    let settled = false;

    const finish = (allow: boolean, reason?: string): void => {
      if (settled) return;
      settled = true;
      client.off("data", onData);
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
      upstream.on("error", () => client.destroy());
      client.on("error", () => upstream.destroy());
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
    if (initialRest.length > 0) onData(initialRest);
  };

  const server: Server = net.createServer((client: Socket) => {
    totalConnections += 1;
    activeSockets.add(client);
    client.on("close", () => activeSockets.delete(client));
    client.on("error", () => client.destroy());

    let headBuf = Buffer.alloc(0);

    const onHeadData = (chunk: Buffer): void => {
      headBuf = Buffer.concat([headBuf, chunk]);
      const endIdx = headBuf.indexOf("\r\n\r\n");
      if (endIdx < 0) {
        if (headBuf.length > MAX_CONNECT_HEAD_BYTES) {
          policyRefusals += 1;
          writeHttpStatus(client, 400, "Bad Request");
        }
        return;
      }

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

      // Single Proxy-Authorization header required (reject missing, duplicate, or wrong).
      const proxyAuthHeaders = lines
        .slice(1)
        .filter((l) => /^proxy-authorization:/i.test(l))
        .map((l) => l.slice(l.indexOf(":") + 1).trim());

      if (
        proxyAuthHeaders.length !== 1 ||
        !constantTimeEquals(proxyAuthHeaders[0], expectedProxyAuth)
      ) {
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

      const target = parseConnectTarget(rawTarget);
      if (!target) {
        policyRefusals += 1;
        logs.push({ event: "egress_malformed_target", sessionId: cfg.sessionId, status: 400 });
        writeHttpStatus(client, 400, "Bad Request");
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
      unixSocketPath = path.resolve(cfg.unixSocketPath);
      fs.mkdirSync(path.dirname(unixSocketPath), { recursive: true, mode: 0o700 });
      try {
        fs.unlinkSync(unixSocketPath);
      } catch {
        /* absent */
      }
      server.listen(unixSocketPath, () => {
        fs.chmodSync(unixSocketPath as string, 0o600);
        resolve();
      });
    } else {
      server.listen(0, "127.0.0.1", () => {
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
