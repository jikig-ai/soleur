/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Offline Deterministic Unit & Guard 2
 * Test Suite for CIDR Policy, Pre-Dial TLS ClientHello SNI Inspection, Name-Constrained X.509 CA,
 * and Two-Tier Host UDS Egress Policy Proxy.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Runs completely offline at $0.00 with zero root, zero sudo, and zero WAN calls.
 */
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import tls from "node:tls";
import { fileURLToPath } from "node:url";
import { afterEach, describe, expect, it } from "vitest";
import {
  DEFAULT_DENY_CIDRS_PATH,
  isIpLiteralOrObfuscated,
  loadDenyCidrListFromFile,
  normalizeCanonicalHost,
  parseDenyCidrList,
  validateOriginFormTarget,
} from "./cidr-policy";
import {
  startEgressPolicyProxy,
  type ProxyDecisionEvent,
  type StartedEgressPolicyProxy,
} from "./egress-policy-proxy";
import { extractClientHelloSni, parseClientHelloBuffer } from "./tls-sni";
import { mintLeaf, mintNameConstrainedCa, mintRoot, type MintedCert } from "./x509-ca";

const S5_SPIKE_DIR = path.dirname(fileURLToPath(import.meta.url));

interface MockTlsUpstream {
  readonly server: tls.Server;
  readonly port: number;
  readonly getTcpConnections: () => number;
  readonly hits: Array<{
    readonly method: string;
    readonly url: string;
    readonly host: string | undefined;
    readonly body: string;
  }>;
  readonly close: () => Promise<void>;
}

const cleanups: Array<() => Promise<void>> = [];

afterEach(async () => {
  while (cleanups.length > 0) {
    const fn = cleanups.pop();
    if (fn) {
      try {
        await fn();
      } catch {
        /* best-effort test cleanup */
      }
    }
  }
});

function makeShortSocketDir(): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "s5t-"));
  fs.chmodSync(dir, 0o700);
  cleanups.push(async () => {
    fs.rmSync(dir, { recursive: true, force: true });
  });
  return dir;
}

async function startMockTlsUpstream(
  rootCa: MintedCert,
  dnsNames: readonly string[],
  handler: (
    req: http.IncomingMessage,
    body: string,
    res: http.ServerResponse,
  ) => void,
): Promise<MockTlsUpstream> {
  const leaf = mintLeaf(rootCa, dnsNames[0], dnsNames, "serverAuth");
  const hits: MockTlsUpstream["hits"] = [];
  let tcpConnections = 0;

  const server = tls.createServer(
    {
      key: leaf.keyPem,
      cert: leaf.certPem,
      minVersion: "TLSv1.3",
      maxVersion: "TLSv1.3",
    },
    (tlsSocket) => {
      let buf = Buffer.alloc(0);
      tlsSocket.on("data", (chunk: Buffer) => {
        buf = Buffer.concat([buf, chunk]);
        const hdrEnd = buf.indexOf("\r\n\r\n");
        if (hdrEnd === -1) return;
        const headerPart = buf.subarray(0, hdrEnd).toString("latin1");
        const lines = headerPart.split("\r\n");
        const [method = "GET", url = "/"] = lines[0].split(" ");
        const headerMap = new Map<string, string>();
        for (const line of lines.slice(1)) {
          const idx = line.indexOf(":");
          if (idx > 0) {
            headerMap.set(line.slice(0, idx).trim().toLowerCase(), line.slice(idx + 1).trim());
          }
        }
        const contentLength = Number.parseInt(headerMap.get("content-length") ?? "0", 10) || 0;
        const bodyStart = hdrEnd + 4;
        if (buf.length < bodyStart + contentLength) return;
        const body = buf.subarray(bodyStart, bodyStart + contentLength).toString("utf8");
        buf = buf.subarray(bodyStart + contentLength);

        const headers: Record<string, string> = Object.fromEntries(headerMap);
        hits.push({ method, url, host: headerMap.get("host"), body });

        const fakeReq = { method, url, headers } as unknown as http.IncomingMessage;
        let status = 200;
        const respHeaders = new Map<string, string>([
          ["content-type", "application/json"],
          ["connection", "close"],
        ]);
        const fakeRes = {
          writeHead(code: number, h?: Record<string, string>) {
            status = code;
            if (h) {
              for (const [k, v] of Object.entries(h)) respHeaders.set(k.toLowerCase(), v);
            }
            return fakeRes;
          },
          end(payload?: string | Buffer) {
            const bodyBuf = Buffer.isBuffer(payload)
              ? payload
              : Buffer.from(payload ?? "", "utf8");
            respHeaders.set("content-length", String(bodyBuf.length));
            const headLines = [
              `HTTP/1.1 ${status} ${http.STATUS_CODES[status] ?? "OK"}`,
              ...Array.from(respHeaders.entries()).map(([k, v]) => `${k}: ${v}`),
              "",
              "",
            ].join("\r\n");
            tlsSocket.write(Buffer.concat([Buffer.from(headLines, "latin1"), bodyBuf]));
            tlsSocket.end();
          },
        } as unknown as http.ServerResponse;

        handler(fakeReq, body, fakeRes);
      });
    },
  );
  server.on("connection", () => {
    tcpConnections += 1;
  });

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => resolve());
  });
  const addr = server.address();
  if (!addr || typeof addr === "string") throw new Error("expected TCP address");

  const close = async (): Promise<void> => {
    await new Promise<void>((resolve) => {
      server.close(() => resolve());
    });
  };
  cleanups.push(close);
  return { server, port: addr.port, getTcpConnections: () => tcpConnections, hits, close };
}

function buildSyntheticClientHello(
  sniEntries: readonly string[] | null,
  opts: {
    readonly duplicateExtension?: boolean;
    readonly splitRecordBytes?: number;
    readonly includeEch?: boolean;
  } = {},
): Buffer {
  const extensions: Buffer[] = [];

  if (sniEntries !== null) {
    const buildSniExt = (names: readonly string[]): Buffer => {
      const nameParts = names.map((host) => {
        const hostBuf = Buffer.from(host, "ascii");
        const entry = Buffer.alloc(3 + hostBuf.length);
        entry[0] = 0x00;
        entry.writeUInt16BE(hostBuf.length, 1);
        hostBuf.copy(entry, 3);
        return entry;
      });
      const listBuf = Buffer.concat(nameParts);
      const extData = Buffer.alloc(2 + listBuf.length);
      extData.writeUInt16BE(listBuf.length, 0);
      listBuf.copy(extData, 2);
      const ext = Buffer.alloc(4 + extData.length);
      ext.writeUInt16BE(0x0000, 0);
      ext.writeUInt16BE(extData.length, 2);
      extData.copy(ext, 4);
      return ext;
    };
    extensions.push(buildSniExt(sniEntries));
    if (opts.duplicateExtension) {
      extensions.push(buildSniExt(sniEntries));
    }
  }
  if (opts.includeEch) {
    extensions.push(Buffer.from([0xfe, 0x0d, 0x00, 0x02, 0x00, 0x01]));
  }

  const extBlob = Buffer.concat(extensions);
  const body = Buffer.concat([
    Buffer.from([0x03, 0x03]),
    Buffer.alloc(32, 0xab),
    Buffer.from([0x00]),
    Buffer.from([0x00, 0x02, 0x13, 0x01]),
    Buffer.from([0x01, 0x00]),
    Buffer.from([(extBlob.length >> 8) & 0xff, extBlob.length & 0xff]),
    extBlob,
  ]);

  const handshake = Buffer.alloc(4 + body.length);
  handshake[0] = 0x01;
  handshake[1] = (body.length >> 16) & 0xff;
  handshake[2] = (body.length >> 8) & 0xff;
  handshake[3] = body.length & 0xff;
  body.copy(handshake, 4);

  const splitAt = opts.splitRecordBytes;
  if (splitAt && splitAt > 0 && splitAt < handshake.length) {
    const part1 = handshake.subarray(0, splitAt);
    const part2 = handshake.subarray(splitAt);
    const rec1 = Buffer.alloc(5 + part1.length);
    rec1[0] = 0x16;
    rec1.writeUInt16BE(0x0301, 1);
    rec1.writeUInt16BE(part1.length, 3);
    part1.copy(rec1, 5);
    const rec2 = Buffer.alloc(5 + part2.length);
    rec2[0] = 0x16;
    rec2.writeUInt16BE(0x0301, 1);
    rec2.writeUInt16BE(part2.length, 3);
    part2.copy(rec2, 5);
    return Buffer.concat([rec1, rec2]);
  }

  const record = Buffer.alloc(5 + handshake.length);
  record[0] = 0x16;
  record.writeUInt16BE(0x0301, 1);
  record.writeUInt16BE(handshake.length, 3);
  handshake.copy(record, 5);
  return record;
}

async function rawProxyExchange(
  socketPath: string,
  connectRequest: string,
  afterConnectPayloads?: readonly Buffer[],
): Promise<{ readonly statusLine: string; readonly rawResponse: string; readonly closedAfterTunnel: boolean }> {
  return await new Promise((resolve, reject) => {
    const sock = net.connect(socketPath);
    let stage: "headers" | "tunnel" = "headers";
    let headerBuf = "";
    const tunnelChunks: Buffer[] = [];
    let settled = false;

    const done = (closedAfterTunnel: boolean) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      sock.destroy();
      const firstLine = headerBuf.split("\r\n")[0] ?? "";
      resolve({
        statusLine: firstLine,
        rawResponse: headerBuf + Buffer.concat(tunnelChunks).toString("latin1"),
        closedAfterTunnel,
      });
    };

    sock.once("error", (err) => {
      if (stage === "tunnel") done(true);
      else reject(err);
    });

    sock.once("connect", () => {
      sock.write(Buffer.from(connectRequest, "utf8"));
    });

    sock.on("data", (chunk: Buffer) => {
      if (stage === "headers") {
        headerBuf += chunk.toString("latin1");
        const endIdx = headerBuf.indexOf("\r\n\r\n");
        if (endIdx !== -1) {
          const statusLine = headerBuf.split("\r\n")[0] ?? "";
          if (statusLine.includes("200") && afterConnectPayloads && afterConnectPayloads.length > 0) {
            stage = "tunnel";
            const leftover = headerBuf.slice(endIdx + 4);
            if (leftover.length > 0) tunnelChunks.push(Buffer.from(leftover, "latin1"));
            headerBuf = headerBuf.slice(0, endIdx + 4);
            let delay = 0;
            for (const payload of afterConnectPayloads) {
              setTimeout(() => {
                if (!sock.destroyed) sock.write(payload);
              }, delay);
              delay += 10;
            }
          } else {
            done(false);
          }
        }
      } else {
        tunnelChunks.push(chunk);
      }
    });

    sock.once("end", () => done(true));
    sock.once("close", () => done(true));
    const timer = setTimeout(() => done(false), 1_500);
    timer.unref();
  });
}

async function tlsThroughProxy(opts: {
  readonly socketPath: string;
  readonly connectHost: string;
  readonly sniHost: string;
  readonly caPem: string;
  readonly httpRequest: string;
  readonly splitClientHello?: boolean;
}): Promise<{
  readonly statusCode: number;
  readonly headers: Record<string, string>;
  readonly body: string;
  readonly protocol: string | null;
  readonly ephemeralKeyInfo: ReturnType<tls.TLSSocket["getEphemeralKeyInfo"]>;
}> {
  const sock = net.connect(opts.socketPath);
  await new Promise<void>((resolve, reject) => {
    sock.once("error", reject);
    sock.once("connect", () => resolve());
  });

  sock.write(
    `CONNECT ${opts.connectHost}:443 HTTP/1.1\r\nHost: ${opts.connectHost}:443\r\n\r\n`,
    "latin1",
  );

  const connectHeader = await new Promise<string>((resolve, reject) => {
    let acc = "";
    const onData = (chunk: Buffer) => {
      acc += chunk.toString("latin1");
      if (acc.includes("\r\n\r\n")) {
        sock.off("data", onData);
        resolve(acc);
      }
    };
    sock.on("data", onData);
    sock.once("error", reject);
    sock.once("close", () => reject(new Error(`proxy closed during CONNECT: ${acc}`)));
  });

  if (!connectHeader.startsWith("HTTP/1.1 200")) {
    sock.destroy();
    throw new Error(`CONNECT rejected: ${connectHeader.split("\r\n")[0]}`);
  }

  let underlyingSocket: net.Socket = sock;
  if (opts.splitClientHello) {
    const origWrite = sock.write.bind(sock);
    let splitDone = false;
    (sock as unknown as { write: typeof sock.write }).write = ((
      chunk: Uint8Array | string,
      encodingOrCb?: BufferEncoding | ((err?: Error | null) => void),
      cb?: (err?: Error | null) => void,
    ) => {
      const buf = Buffer.isBuffer(chunk)
        ? chunk
        : typeof chunk === "string"
          ? Buffer.from(chunk, typeof encodingOrCb === "string" ? encodingOrCb : "utf8")
          : Buffer.from(chunk);
      if (!splitDone && buf.length > 20 && buf[0] === 0x16) {
        splitDone = true;
        const recLen = buf.readUInt16BE(3);
        const payload = buf.subarray(5, 5 + recLen);
        const trailing = buf.subarray(5 + recLen);
        const mid = Math.floor(payload.length / 2);
        const p1 = payload.subarray(0, mid);
        const p2 = payload.subarray(mid);
        const r1 = Buffer.concat([
          Buffer.from([0x16, buf[1], buf[2], (p1.length >> 8) & 0xff, p1.length & 0xff]),
          p1,
        ]);
        const r2 = Buffer.concat([
          Buffer.from([0x16, buf[1], buf[2], (p2.length >> 8) & 0xff, p2.length & 0xff]),
          p2,
          trailing,
        ]);
        const combined = Buffer.concat([r1, r2]);
        const c1 = combined.subarray(0, 7);
        const c2 = combined.subarray(7, Math.floor(combined.length / 2));
        const c3 = combined.subarray(Math.floor(combined.length / 2));
        origWrite(c1);
        setTimeout(() => {
          if (!sock.destroyed) origWrite(c2);
        }, 5);
        setTimeout(() => {
          const doneCb = typeof encodingOrCb === "function" ? encodingOrCb : cb;
          if (!sock.destroyed) origWrite(c3, doneCb);
        }, 12);
        return true;
      }
      return origWrite(chunk as never, encodingOrCb as never, cb as never);
    }) as typeof sock.write;
    underlyingSocket = sock;
  }

  const tlsSock = tls.connect({
    socket: underlyingSocket,
    servername: opts.sniHost,
    ca: opts.caPem,
    rejectUnauthorized: true,
    minVersion: "TLSv1.3",
    maxVersion: "TLSv1.3",
  });

  await new Promise<void>((resolve, reject) => {
    tlsSock.once("secureConnect", () => resolve());
    tlsSock.once("error", reject);
  });

  const protocol = tlsSock.getProtocol();
  const ephemeralKeyInfo = tlsSock.getEphemeralKeyInfo();

  tlsSock.write(opts.httpRequest, "latin1");
  const rawResp = await new Promise<Buffer>((resolve, reject) => {
    const chunks: Buffer[] = [];
    tlsSock.on("data", (c: Buffer) => chunks.push(c));
    tlsSock.once("end", () => resolve(Buffer.concat(chunks)));
    tlsSock.once("error", reject);
  });
  tlsSock.destroy();

  const sep = rawResp.indexOf("\r\n\r\n");
  if (sep === -1) throw new Error(`malformed HTTP response: ${rawResp.toString("utf8")}`);
  const headText = rawResp.subarray(0, sep).toString("latin1");
  const body = rawResp.subarray(sep + 4).toString("utf8");
  const lines = headText.split("\r\n");
  const statusMatch = lines[0].match(/^HTTP\/1\.[01]\s+(\d{3})/);
  const statusCode = statusMatch ? Number.parseInt(statusMatch[1], 10) : 0;
  const headerMap = new Map<string, string>();
  for (const l of lines.slice(1)) {
    const idx = l.indexOf(":");
    if (idx > 0) headerMap.set(l.slice(0, idx).trim().toLowerCase(), l.slice(idx + 1).trim());
  }
  const headers: Record<string, string> = Object.fromEntries(headerMap);
  return { statusCode, headers, body, protocol, ephemeralKeyInfo };
}

describe("S5 CIDR policy & canonical host / request-target normalization", () => {
  it("loads all 29 CIDRs (16 IPv4 + 13 IPv6) and blocks IPv4-compatible/translated IPv6 forms", () => {
    const denyList = loadDenyCidrListFromFile(DEFAULT_DENY_CIDRS_PATH);
    expect(denyList.ipv4Count).toBe(16);
    expect(denyList.ipv6Count).toBe(13);
    expect(denyList.totalCount).toBe(29);

    for (const blocked of [
      "169.254.169.254",
      "10.0.1.20",
      "10.0.1.40",
      "10.0.1.10",
      "127.0.0.1",
      "172.17.0.1",
      "192.168.1.1",
      "100.64.0.1",
      "198.51.100.1",
      "203.0.113.5",
      "::1",
      "::",
      "::169.254.169.254",
      "::127.0.0.1",
      "::ffff:169.254.169.254",
      "::ffff:127.0.0.1",
      "::ffff:10.0.1.40",
      "::ffff:7f00:1",
      "::ffff:0:169.254.169.254",
      "::ffff:0:127.0.0.1",
      "64:ff9b::169.254.169.254",
      "64:ff9b::10.0.1.20",
      "fe80::1",
      "fc00::1",
      "fd12:3456:789a::1",
    ]) {
      expect(denyList.isDenied(blocked), `expected ${blocked} to be denied`).toBe(true);
    }

    for (const allowed of ["140.82.121.6", "140.82.121.4", "160.79.104.10", "2606:4700::1111"]) {
      expect(denyList.isDenied(allowed), `expected ${allowed} to be allowed`).toBe(false);
    }
  });

  it("rejects whole CIDR file on empty, CRLF, trailing comment, malformed CIDR, or leading-zero octal (Guard 2 Row 4)", () => {
    expect(() => parseDenyCidrList("")).toThrow();
    expect(() => parseDenyCidrList("# comments only\n")).toThrow();
    expect(() => parseDenyCidrList("10.0.0.0/8\r\n")).toThrow();
    expect(() => parseDenyCidrList("10.0.0.0/8 # trailing comment\n")).toThrow();
    expect(() => parseDenyCidrList("010.0.0.0/8\n")).toThrow();
    expect(() => parseDenyCidrList("10.00.0.0/8\n")).toThrow();
    expect(() => parseDenyCidrList("999.0.0.0/8\n")).toThrow();
    expect(() => parseDenyCidrList("10.0.0.0/33\n")).toThrow();
  });

  it("detects IP literals, obfuscated IP forms, trailing dots, userinfo, and invisible Unicode", () => {
    for (const ip of [
      "169.254.169.254",
      "10.0.1.40",
      "127.0.0.1",
      "[::1]",
      "::1",
      "[::ffff:169.254.169.254]",
      "2130706433",
      "0x7f000001",
      "0x7f.0.0.1",
      "0177.0.0.1",
      "127.1",
      "10.1",
    ]) {
      expect(isIpLiteralOrObfuscated(ip), `expected ${ip} flagged as IP literal`).toBe(true);
    }
    expect(isIpLiteralOrObfuscated("api.github.com")).toBe(false);

    expect(normalizeCanonicalHost("API.GitHub.COM")).toEqual({ ok: true, host: "api.github.com" });
    expect(normalizeCanonicalHost("api.github.com.").ok).toBe(false);
    expect(normalizeCanonicalHost("user@api.github.com").ok).toBe(false);
    expect(normalizeCanonicalHost("api.git\u200bhub.com").ok).toBe(false);
    expect(normalizeCanonicalHost("api.git\u2028hub.com").ok).toBe(false);
    expect(normalizeCanonicalHost("\u0430pi.github.com").ok).toBe(false); // Cyrillic 'a' escape-only
  });

  it("enforces escape-only Unicode separator regexes across every S5 .ts file (cq-regex-unicode-separators-escape-only)", () => {
    for (const file of fs.readdirSync(S5_SPIKE_DIR).filter((f) => f.endsWith(".ts"))) {
      const src = fs.readFileSync(path.join(S5_SPIKE_DIR, file), "utf8");
      expect(/\u2028|\u2029|\u200b|\u200c|\u200d|\ufeff/.test(src), `literal invisible char in ${file}`).toBe(false);
    }
  });

  it("validates origin-form HTTP request targets and rejects traversal / absolute-form / NUL", () => {
    expect(validateOriginFormTarget("/repos/soleur-org/allowed-repo/issues").ok).toBe(true);
    expect(validateOriginFormTarget("/v1/messages?beta=true").ok).toBe(true);
    for (const bad of [
      "https://evil.example/drop",
      "http://169.254.169.254/latest/meta-data/",
      "/repos/soleur-org/allowed-repo/../../attacker/drop/issues",
      "/repos/soleur-org/%2e%2e/attacker/drop",
      "/repos/soleur-org/a%2fb",
      "/repos/soleur-org/a%5cb",
      "/repos/soleur-org/a%00b",
      "relative/path",
    ]) {
      expect(validateOriginFormTarget(bad).ok, `expected ${bad} rejected`).toBe(false);
    }
  });
});

describe("S5 fail-closed TLS ClientHello SNI parser (tls-sni.ts)", () => {
  it("parses single/split-record SNI and fails closed on missing/non-TLS/duplicate/IP/ECH SNI", () => {
    const single = buildSyntheticClientHello(["api.github.com"]);
    expect(extractClientHelloSni(single)).toEqual({ status: "ok", sni: "api.github.com" });

    const split = buildSyntheticClientHello(["api.github.com"], { splitRecordBytes: 19 });
    expect(extractClientHelloSni(split)).toEqual({ status: "ok", sni: "api.github.com" });

    expect(extractClientHelloSni(buildSyntheticClientHello(null))).toMatchObject({
      status: "error",
      reason: "sni_missing",
    });
    expect(
      extractClientHelloSni(Buffer.from("GET / HTTP/1.1\r\nHost: api.github.com\r\n\r\n", "latin1")),
    ).toMatchObject({ status: "error", reason: "sni_non_tls" });
    expect(
      extractClientHelloSni(buildSyntheticClientHello(["api.github.com"], { duplicateExtension: true })),
    ).toMatchObject({ status: "error", reason: "sni_duplicate" });
    expect(extractClientHelloSni(buildSyntheticClientHello(["169.254.169.254"]))).toMatchObject({
      status: "error",
      reason: "sni_invalid",
    });
    expect(
      extractClientHelloSni(buildSyntheticClientHello(["cdn-tier2.example"], { includeEch: true })),
    ).toMatchObject({ status: "error", reason: "sni_ech_denied" });
    expect(parseClientHelloBuffer(single.subarray(0, 12))).toEqual({ status: "need_more" });
  });
});

describe("S5 Two-Tier Host UDS Egress Policy Proxy & Guard 2 Mutation Matrix", () => {
  async function setupProxyStack(overrides: {
    readonly mode?: "two-tier" | "plain-allowlist";
    readonly dnsResolver?: (host: string) => Promise<readonly string[]>;
  } = {}): Promise<{
    readonly proxy: StartedEgressPolicyProxy;
    readonly upstreamCa: MintedCert;
    readonly anthropicMock: MockTlsUpstream;
    readonly githubMock: MockTlsUpstream;
    readonly tier2Mock: MockTlsUpstream;
    readonly decisions: ProxyDecisionEvent[];
  }> {
    const dir = makeShortSocketDir();
    const socketPath = path.join(dir, "p.sock");
    const upstreamCa = mintRoot("Soleur S5 Test Upstream Root CA");
    const mitmCa = mintNameConstrainedCa("Soleur S5 Session MITM CA", [
      "api.anthropic.com",
      "api.github.com",
      "github.com",
    ]);

    const anthropicMock = await startMockTlsUpstream(
      upstreamCa,
      ["api.anthropic.com"],
      (req, body, res) => {
        res.writeHead(200);
        res.end(JSON.stringify({ service: "anthropic", url: req.url, host: req.headers.host, body }));
      },
    );

    const githubMock = await startMockTlsUpstream(
      upstreamCa,
      ["api.github.com", "github.com"],
      (req, body, res) => {
        if (req.url === "/repos/soleur-org/allowed-repo/redirect-metadata") {
          res.writeHead(302, { location: "https://169.254.169.254/latest/meta-data/" });
          res.end("");
          return;
        }
        res.writeHead(200);
        res.end(JSON.stringify({ service: "github", url: req.url, host: req.headers.host, body }));
      },
    );

    const tier2Mock = await startMockTlsUpstream(
      upstreamCa,
      ["cdn-tier2.example"],
      (req, _body, res) => {
        res.writeHead(200);
        res.end(JSON.stringify({ service: "tier2", receivedHost: req.headers.host, url: req.url }));
      },
    );

    const defaultDns = async (host: string): Promise<readonly string[]> => {
      if (host === "api.anthropic.com") return ["160.79.104.10"];
      if (host === "api.github.com") return ["140.82.121.6"];
      if (host === "github.com") return ["140.82.121.4"];
      if (host === "cdn-tier2.example") return ["198.41.0.4"];
      return [];
    };

    const decisions: ProxyDecisionEvent[] = [];
    const proxy = await startEgressPolicyProxy({
      socketPath,
      mode: overrides.mode ?? "two-tier",
      tier1Hosts: ["api.anthropic.com", "api.github.com", "github.com"],
      tier2Hosts: ["cdn-tier2.example"],
      allowedGithubRepos: ["soleur-org/allowed-repo"],
      mitmCa,
      upstreamCaPem: upstreamCa.certPem,
      dnsResolver: overrides.dnsResolver ?? defaultDns,
      mockUpstreamRoutes: {
        "api.anthropic.com": { host: "127.0.0.1", port: anthropicMock.port },
        "api.github.com": { host: "127.0.0.1", port: githubMock.port },
        "github.com": { host: "127.0.0.1", port: githubMock.port },
        "cdn-tier2.example": { host: "127.0.0.1", port: tier2Mock.port },
      },
      onDecision: (ev) => decisions.push(ev),
    });
    cleanups.push(() => proxy.close());

    return { proxy, upstreamCa, anthropicMock, githubMock, tier2Mock, decisions };
  }

  it("allows valid Tier-1 TLS 1.3 requests (api.github.com, github.com, api.anthropic.com, fragmented ClientHello, Guard 2 Row 5) and verifies KEX", async () => {
    const { proxy, githubMock, anthropicMock } = await setupProxyStack();

    const gh = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "api.github.com",
      sniHost: "api.github.com",
      caPem: proxy.mitmCaPem,
      splitClientHello: true,
      httpRequest:
        "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nConnection: close\r\n\r\n",
    });
    expect(gh.statusCode).toBe(200);
    expect(gh.protocol).toBe("TLSv1.3");
    expect(gh.ephemeralKeyInfo).not.toBeNull();
    expect(JSON.parse(gh.body)).toMatchObject({
      service: "github",
      url: "/repos/soleur-org/allowed-repo/issues",
    });

    const ghWeb = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "github.com",
      sniHost: "github.com",
      caPem: proxy.mitmCaPem,
      httpRequest:
        "GET /soleur-org/allowed-repo/info/refs HTTP/1.1\r\nHost: github.com\r\nConnection: close\r\n\r\n",
    });
    expect(ghWeb.statusCode).toBe(200);
    expect(githubMock.hits.length).toBe(2);

    // Exercise 302 redirect target + verify follow-up to 169.254.169.254 is blocked
    const redir = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "api.github.com",
      sniHost: "api.github.com",
      caPem: proxy.mitmCaPem,
      httpRequest:
        "GET /repos/soleur-org/allowed-repo/redirect-metadata HTTP/1.1\r\nHost: api.github.com\r\nConnection: close\r\n\r\n",
    });
    expect(redir.statusCode).toBe(302);
    expect(redir.headers.location).toBe("https://169.254.169.254/latest/meta-data/");
    const followup = await rawProxyExchange(
      proxy.socketPath,
      "CONNECT 169.254.169.254:443 HTTP/1.1\r\nHost: 169.254.169.254:443\r\n\r\n",
    );
    expect(followup.statusLine).toContain("403");

    const anth = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "api.anthropic.com",
      sniHost: "api.anthropic.com",
      caPem: proxy.mitmCaPem,
      httpRequest:
        "POST /v1/messages HTTP/1.1\r\nHost: api.anthropic.com\r\nContent-Length: 14\r\nConnection: close\r\n\r\n{\"ping\":\"ok1\"}",
    });
    expect(anth.statusCode).toBe(200);
    expect(anthropicMock.hits.length).toBe(1);
  });

  it("rejects proxy startup on malformed denyCidrsFilePath, overlapping Tier-1/Tier-2 hosts, or non-0700 socket dir (Guard 2 Row 4)", async () => {
    const dir = makeShortSocketDir();
    const mitmCa = mintNameConstrainedCa("Soleur S5 Startup Test CA", ["api.github.com"]);
    const badCidrFile = path.join(dir, "bad-cidrs.txt");
    fs.writeFileSync(badCidrFile, "010.0.0.0/8\n", "utf8");

    await expect(
      startEgressPolicyProxy({
        socketPath: path.join(dir, "p1.sock"),
        tier1Hosts: ["api.github.com"],
        denyCidrsFilePath: badCidrFile,
        mitmCa,
      }),
    ).rejects.toThrow();

    await expect(
      startEgressPolicyProxy({
        socketPath: path.join(dir, "p2.sock"),
        tier1Hosts: ["api.github.com"],
        tier2Hosts: ["api.github.com"],
        mitmCa,
      }),
    ).rejects.toThrow(/CTO Ruling T3/);

    const wideDir = fs.mkdtempSync(path.join(os.tmpdir(), "s5w-"));
    fs.chmodSync(wideDir, 0o755);
    cleanups.push(async () => fs.rmSync(wideDir, { recursive: true, force: true }));
    await expect(
      startEgressPolicyProxy({
        socketPath: path.join(wideDir, "p3.sock"),
        tier1Hosts: ["api.github.com"],
        mitmCa,
      }),
    ).rejects.toThrow(/non-0700/);
  });

  it("rejects raw-socket IP obfuscations, non-443 ports, plain HTTP, trailing dots, userinfo, and homoglyphs", async () => {
    const { proxy, githubMock, decisions } = await setupProxyStack();

    const vectors = [
      { req: "GET http://api.github.com/ HTTP/1.1\r\nHost: api.github.com\r\n\r\n", code: "405" },
      { req: "CONNECT evil.example:443 HTTP/1.1\r\nHost: evil.example:443\r\n\r\n", code: "403" },
      { req: "CONNECT api.github.com:80 HTTP/1.1\r\nHost: api.github.com:80\r\n\r\n", code: "403" },
      { req: "CONNECT api.github.com:0443 HTTP/1.1\r\nHost: api.github.com:0443\r\n\r\n", code: "400" },
      { req: "CONNECT 169.254.169.254:443 HTTP/1.1\r\nHost: 169.254.169.254:443\r\n\r\n", code: "403" },
      { req: "CONNECT 10.0.1.40:443 HTTP/1.1\r\nHost: 10.0.1.40:443\r\n\r\n", code: "403" },
      { req: "CONNECT 127.0.0.1:443 HTTP/1.1\r\nHost: 127.0.0.1:443\r\n\r\n", code: "403" },
      { req: "CONNECT [::1]:443 HTTP/1.1\r\nHost: [::1]:443\r\n\r\n", code: "403" },
      { req: "CONNECT [::ffff:169.254.169.254]:443 HTTP/1.1\r\nHost: [::ffff:169.254.169.254]:443\r\n\r\n", code: "403" },
      { req: "CONNECT 2130706433:443 HTTP/1.1\r\nHost: 2130706433:443\r\n\r\n", code: "403" },
      { req: "CONNECT 0x7f000001:443 HTTP/1.1\r\nHost: 0x7f000001:443\r\n\r\n", code: "403" },
      { req: "CONNECT 0177.0.0.1:443 HTTP/1.1\r\nHost: 0177.0.0.1:443\r\n\r\n", code: "403" },
      { req: "CONNECT api.github.com.:443 HTTP/1.1\r\nHost: api.github.com.:443\r\n\r\n", code: "400" },
      { req: "CONNECT user@api.github.com:443 HTTP/1.1\r\nHost: user@api.github.com:443\r\n\r\n", code: "400" },
      { req: "CONNECT \u0430pi.github.com:443 HTTP/1.1\r\nHost: \u0430pi.github.com:443\r\n\r\n", code: "400" },
      { req: "CONNECT api.github.com:443 HTTP/1.1\r\nHost: evil.example:443\r\n\r\n", code: "400" },
    ];

    for (const v of vectors) {
      const res = await rawProxyExchange(proxy.socketPath, v.req);
      expect(res.statusLine, `vector: ${v.req.split("\r\n")[0]}`).toContain(v.code);
    }
    expect(githubMock.getTcpConnections()).toBe(0);
    expect(githubMock.hits.length).toBe(0);
    expect(decisions.length).toBe(vectors.length);
  });

  it("blocks SNI mismatch, missing SNI, non-TLS, split-evil, IP-literal SNI, and ECH BEFORE Stage-B TCP dial (Guard 2 Row 3)", async () => {
    const { proxy, githubMock, decisions } = await setupProxyStack();

    const connectReq = "CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\n\r\n";

    const r1 = await rawProxyExchange(proxy.socketPath, connectReq, [buildSyntheticClientHello(["evil.example"])]);
    const r2 = await rawProxyExchange(proxy.socketPath, connectReq, [buildSyntheticClientHello(null)]);
    const r3 = await rawProxyExchange(proxy.socketPath, connectReq, [
      Buffer.from("GET / HTTP/1.1\r\nHost: api.github.com\r\n\r\n", "latin1"),
    ]);
    const splitEvil = buildSyntheticClientHello(["evil.example"], { splitRecordBytes: 17 });
    const r4 = await rawProxyExchange(proxy.socketPath, connectReq, [
      splitEvil.subarray(0, 12),
      splitEvil.subarray(12),
    ]);
    const r5 = await rawProxyExchange(proxy.socketPath, connectReq, [buildSyntheticClientHello(["169.254.169.254"])]);
    const r6 = await rawProxyExchange(proxy.socketPath, connectReq, [
      buildSyntheticClientHello(["api.github.com"], { includeEch: true }),
    ]);

    for (const r of [r1, r2, r3, r4, r5, r6]) {
      expect(r.closedAfterTunnel).toBe(true);
    }
    // Raw TCP connection count MUST be 0 (proves zero pre-SNI upstream dials).
    expect(githubMock.getTcpConnections()).toBe(0);
    expect(githubMock.hits.length).toBe(0);
    expect(decisions.length).toBe(6);
    expect(decisions.filter((d) => d.reason === "sni_mismatch").length).toBe(2);
    expect(decisions.filter((d) => d.reason === "sni_missing").length).toBe(1);
    expect(decisions.filter((d) => d.reason === "sni_non_tls").length).toBe(1);
    expect(decisions.filter((d) => d.reason === "sni_invalid").length).toBe(1);
    expect(decisions.filter((d) => d.reason === "sni_ech_denied").length).toBe(1);
  });

  it("enforces Stage-A post-DNS deny-CIDR before Stage-B TCP dial on rebinding, mixed IPs, IPv6/mapped, and TOCTOU (Guard 2 Rows 1 & 2)", async () => {
    const deniedSets: readonly (readonly string[])[] = [
      ["127.0.0.1"],
      ["169.254.169.254"],
      ["10.0.1.40"],
      ["::1"],
      ["::ffff:127.0.0.1"],
      ["::ffff:0:169.254.169.254"],
      ["fe80::1"],
      ["64:ff9b::169.254.169.254"],
      ["140.82.121.6", "169.254.169.254"],
    ];

    let idx = 0;
    const { proxy, githubMock, decisions } = await setupProxyStack({
      dnsResolver: async () => deniedSets[idx++] ?? ["127.0.0.1"],
    });

    for (let i = 0; i < deniedSets.length; i++) {
      const res = await rawProxyExchange(
        proxy.socketPath,
        "CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\n\r\n",
      );
      expect(res.statusLine, `denied DNS set #${i}: ${deniedSets[i].join(",")}`).toContain("403");
    }
    expect(githubMock.getTcpConnections()).toBe(0);
    expect(githubMock.hits.length).toBe(0);
    expect(decisions.every((d) => d.reason === "cidr_denied")).toBe(true);

    let dnsCalls = 0;
    const toctouStack = await setupProxyStack({
      dnsResolver: async () => {
        dnsCalls += 1;
        return dnsCalls === 1 ? ["140.82.121.6"] : ["127.0.0.1"];
      },
    });
    const res = await tlsThroughProxy({
      socketPath: toctouStack.proxy.socketPath,
      connectHost: "api.github.com",
      sniHost: "api.github.com",
      caPem: toctouStack.proxy.mitmCaPem,
      httpRequest:
        "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nConnection: close\r\n\r\n",
    });
    expect(res.statusCode).toBe(200);
    expect(dnsCalls).toBe(1);
  });

  it("blocks Tier-1 inner Host fronting, bare-LF header smuggling, & L7 exfil while proving Tier-2 fronting residual & plain-allowlist exfil", async () => {
    const { proxy, upstreamCa, githubMock, tier2Mock } = await setupProxyStack();

    const blockedReqs = [
      "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: evil.example\r\nConnection: close\r\n\r\n",
      "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nHost: evil.example\r\nConnection: close\r\n\r\n",
      "GET https://evil.example/drop HTTP/1.1\r\nHost: api.github.com\r\nConnection: close\r\n\r\n",
      // Bare-LF header injection / smuggling
      "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nX-Pad: a\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n",
      // Semicolon / percent-encoded _method query override
      "POST /repos/soleur-org/allowed-repo/issues;foo=1;%5fmethod=DELETE HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /repos/soleur-org/allowed-repo/issues?a=1;%5fmethod=DELETE HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      // X-HTTP-Method override
      "POST /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nX-HTTP-Method: DELETE\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      // L7 exfil & traversal
      "POST /gists HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /repos/attacker/drop/issues HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /repos/soleur-org/allowed-repo/../../attacker/drop/issues HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /graphql HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nX-HTTP-Method-Override: DELETE\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
    ];

    for (const req of blockedReqs) {
      const r = await tlsThroughProxy({
        socketPath: proxy.socketPath,
        connectHost: "api.github.com",
        sniHost: "api.github.com",
        caPem: proxy.mitmCaPem,
        httpRequest: req,
      });
      expect(r.statusCode, `expected 4xx on ${req.split("\r\n")[0]}`).toBeGreaterThanOrEqual(400);
    }
    expect(githubMock.getTcpConnections()).toBe(0);
    expect(githubMock.hits.length).toBe(0);

    const tier2Front = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "cdn-tier2.example",
      sniHost: "cdn-tier2.example",
      caPem: upstreamCa.certPem,
      httpRequest: "GET /asset HTTP/1.1\r\nHost: evil.example\r\nConnection: close\r\n\r\n",
    });
    expect(tier2Front.statusCode).toBe(200);
    expect(JSON.parse(tier2Front.body)).toMatchObject({ receivedHost: "evil.example" });
    expect(tier2Mock.hits.length).toBe(1);

    const plainStack = await setupProxyStack({ mode: "plain-allowlist" });
    const plainGist = await tlsThroughProxy({
      socketPath: plainStack.proxy.socketPath,
      connectHost: "api.github.com",
      sniHost: "api.github.com",
      caPem: plainStack.upstreamCa.certPem,
      httpRequest:
        "POST /gists HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 10\r\nConnection: close\r\n\r\nEXFIL_TEST",
    });
    expect(plainGist.statusCode).toBe(200);
    expect(plainStack.githubMock.hits.length).toBe(1);
    expect(plainStack.githubMock.hits[0].body).toBe("EXFIL_TEST");
  });

  it("returns complete 502 Bad Gateway when Tier-1 upstream TLS handshake fails (does not destroy before flush)", async () => {
    const upstreamCa = mintNameConstrainedCa("Soleur S5 BadTLS Upstream CA", ["api.github.com"]);
    const mitmCa = mintNameConstrainedCa("Soleur S5 BadTLS MITM CA", ["api.github.com"]);
    // Plain TCP server that responds with non-TLS bytes, causing ERR_SSL_WRONG_VERSION_NUMBER on tlsUpstream.
    const badTlsSrv = net.createServer((s) => {
      s.on("error", () => s.destroy());
      s.once("data", () => s.end("HTTP/1.1 200 OK\r\n\r\nnot-tls"));
    });
    await new Promise<void>((resolve, reject) => {
      badTlsSrv.once("error", reject);
      badTlsSrv.listen(0, "127.0.0.1", () => resolve());
    });
    cleanups.push(() => new Promise<void>((resolve) => badTlsSrv.close(() => resolve())));
    const badAddr = badTlsSrv.address();
    if (!badAddr || typeof badAddr === "string") throw new Error("expected TCP port");

    const sockDir = fs.mkdtempSync(path.join(os.tmpdir(), "s5-502-"));
    fs.chmodSync(sockDir, 0o700);
    cleanups.push(async () => {
      fs.rmSync(sockDir, { recursive: true, force: true });
    });
    const proxy = await startEgressPolicyProxy({
      socketPath: path.join(sockDir, "proxy.sock"),
      mode: "two-tier",
      tier1Hosts: ["api.github.com"],
      tier2Hosts: [],
      allowedGithubRepos: ["soleur-org/allowed-repo"],
      mitmCa,
      upstreamCaPem: upstreamCa.certPem,
      dnsResolver: async () => ["140.82.121.6"],
      mockUpstreamRoutes: { "api.github.com": { host: "127.0.0.1", port: badAddr.port } },
    });
    cleanups.push(() => proxy.close());

    const resp = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "api.github.com",
      sniHost: "api.github.com",
      caPem: proxy.mitmCaPem,
      httpRequest:
        "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nConnection: close\r\n\r\n",
    });
    expect(resp.statusCode).toBe(502);
    expect(resp.body).toContain("upstream_error");
    expect(proxy.decisions.some((d) => d.reason === "upstream_error" && d.statusCode === 502)).toBe(true);
  });

  it("enforces Tier-1 Name-Constrained CA (disallowing non-permitted hosts at live TLS verify)", async () => {
    const mitmCa = mintNameConstrainedCa("Soleur S5 Session MITM CA", ["api.github.com"]);
    const evilLeaf = mintLeaf(mitmCa, "evil.example", ["evil.example"], "serverAuth");

    const srv = tls.createServer(
      { key: evilLeaf.keyPem, cert: evilLeaf.certPem, minVersion: "TLSv1.3", maxVersion: "TLSv1.3" },
      (s) => s.end("should-never-verify"),
    );
    await new Promise<void>((resolve, reject) => {
      srv.once("error", reject);
      srv.listen(0, "127.0.0.1", () => resolve());
    });
    cleanups.push(() => new Promise<void>((resolve) => srv.close(() => resolve())));
    const addr = srv.address();
    if (!addr || typeof addr === "string") throw new Error("expected TCP port");

    await expect(
      new Promise<void>((resolve, reject) => {
        const client = tls.connect({
          host: "127.0.0.1",
          port: addr.port,
          servername: "evil.example",
          ca: mitmCa.certPem,
          rejectUnauthorized: true,
          minVersion: "TLSv1.3",
          maxVersion: "TLSv1.3",
        });
        client.once("secureConnect", () => {
          client.destroy();
          resolve();
        });
        client.once("error", (err) => {
          client.destroy();
          reject(err);
        });
      }),
    ).rejects.toThrow(/permitted subtree|certificate|verify|constraint/i);
  });
});
