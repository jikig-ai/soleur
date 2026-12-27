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

const S5_SPIKE_DIR = path.dirname(new URL(import.meta.url).pathname);

interface MockTlsUpstream {
  readonly server: tls.Server;
  readonly port: number;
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

  const server = tls.createServer(
    {
      key: leaf.keyPem,
      cert: leaf.certPem,
      minVersion: "TLSv1.3",
      maxVersion: "TLSv1.3",
    },
    (tlsSocket) => {
      // Lightweight HTTP/1.1 request parser over TLS socket so we control raw Host/path cleanly.
      let buf = Buffer.alloc(0);
      tlsSocket.on("data", (chunk: Buffer) => {
        buf = Buffer.concat([buf, chunk]);
        const hdrEnd = buf.indexOf("\r\n\r\n");
        if (hdrEnd === -1) return;
        const headerPart = buf.subarray(0, hdrEnd).toString("latin1");
        const lines = headerPart.split("\r\n");
        const [method = "GET", url = "/"] = lines[0].split(" ");
        const headers: Record<string, string> = {};
        for (const line of lines.slice(1)) {
          const idx = line.indexOf(":");
          if (idx > 0) {
            headers[line.slice(0, idx).trim().toLowerCase()] = line.slice(idx + 1).trim();
          }
        }
        const contentLength = Number.parseInt(headers["content-length"] ?? "0", 10) || 0;
        const bodyStart = hdrEnd + 4;
        if (buf.length < bodyStart + contentLength) return;
        const body = buf.subarray(bodyStart, bodyStart + contentLength).toString("utf8");
        buf = buf.subarray(bodyStart + contentLength);

        hits.push({ method, url, host: headers.host, body });

        const fakeReq = { method, url, headers } as unknown as http.IncomingMessage;
        let status = 200;
        const respHeaders: Record<string, string> = {
          "content-type": "application/json",
          connection: "close",
        };
        const fakeRes = {
          writeHead(code: number, h?: Record<string, string>) {
            status = code;
            if (h) {
              for (const [k, v] of Object.entries(h)) respHeaders[k.toLowerCase()] = v;
            }
            return fakeRes;
          },
          end(payload?: string | Buffer) {
            const bodyBuf = Buffer.isBuffer(payload)
              ? payload
              : Buffer.from(payload ?? "", "utf8");
            respHeaders["content-length"] = String(bodyBuf.length);
            const headLines = [
              `HTTP/1.1 ${status} ${http.STATUS_CODES[status] ?? "OK"}`,
              ...Object.entries(respHeaders).map(([k, v]) => `${k}: ${v}`),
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
  return { server, port: addr.port, hits, close };
}

/** Builds a minimal valid TLS 1.3 ClientHello buffer carrying optional SNI extension(s). */
function buildSyntheticClientHello(
  sniEntries: readonly string[] | null,
  opts: { readonly duplicateExtension?: boolean; readonly splitRecordBytes?: number } = {},
): Buffer {
  const extensions: Buffer[] = [];

  if (sniEntries !== null) {
    const buildSniExt = (names: readonly string[]): Buffer => {
      const nameParts = names.map((host) => {
        const hostBuf = Buffer.from(host, "ascii");
        const entry = Buffer.alloc(3 + hostBuf.length);
        entry[0] = 0x00; // host_name
        entry.writeUInt16BE(hostBuf.length, 1);
        hostBuf.copy(entry, 3);
        return entry;
      });
      const listBuf = Buffer.concat(nameParts);
      const extData = Buffer.alloc(2 + listBuf.length);
      extData.writeUInt16BE(listBuf.length, 0);
      listBuf.copy(extData, 2);
      const ext = Buffer.alloc(4 + extData.length);
      ext.writeUInt16BE(0x0000, 0); // server_name
      ext.writeUInt16BE(extData.length, 2);
      extData.copy(ext, 4);
      return ext;
    };
    extensions.push(buildSniExt(sniEntries));
    if (opts.duplicateExtension) {
      extensions.push(buildSniExt(sniEntries));
    }
  }

  const extBlob = Buffer.concat(extensions);
  const body = Buffer.concat([
    Buffer.from([0x03, 0x03]), // legacy_version TLS 1.2
    Buffer.alloc(32, 0xab), // random
    Buffer.from([0x00]), // session_id len 0
    Buffer.from([0x00, 0x02, 0x13, 0x01]), // cipher_suites: TLS_AES_128_GCM_SHA256
    Buffer.from([0x01, 0x00]), // compression methods: null
    Buffer.from([(extBlob.length >> 8) & 0xff, extBlob.length & 0xff]),
    extBlob,
  ]);

  const handshake = Buffer.alloc(4 + body.length);
  handshake[0] = 0x01; // ClientHello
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
  record[0] = 0x16; // Handshake
  record.writeUInt16BE(0x0301, 1); // TLS 1.0 record layer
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
    let tunnelChunks: Buffer[] = [];
    let settled = false;

    const done = (closedAfterTunnel: boolean) => {
      if (settled) return;
      settled = true;
      sock.destroy();
      const firstLine = headerBuf.split("\r\n")[0] ?? "";
      resolve({
        statusLine: firstLine,
        rawResponse: headerBuf + Buffer.concat(tunnelChunks).toString("latin1"),
        closedAfterTunnel,
      });
    };

    sock.once("error", (err) => {
      if (stage === "tunnel") {
        done(true);
      } else {
        reject(err);
      }
    });

    sock.once("connect", () => {
      sock.write(connectRequest, "latin1");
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
    setTimeout(() => done(false), 1_500).unref();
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

  // Optional transport wrapper that fragments the first TLS record across 2 TLS records + 3 TCP chunks
  // to prove the proxy reassembles valid fragmented TLS 1.3 ClientHellos without breaking legitimate traffic.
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
        setTimeout(() => origWrite(c2), 5);
        setTimeout(() => {
          const doneCb = typeof encodingOrCb === "function" ? encodingOrCb : cb;
          origWrite(c3, doneCb);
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
  const headers: Record<string, string> = {};
  for (const l of lines.slice(1)) {
    const idx = l.indexOf(":");
    if (idx > 0) headers[l.slice(0, idx).trim().toLowerCase()] = l.slice(idx + 1).trim();
  }
  return { statusCode, headers, body, protocol, ephemeralKeyInfo };
}

describe("S5 CIDR policy & canonical host / request-target normalization", () => {
  it("loads all 29 CIDRs (16 IPv4 + 13 IPv6) from unmodified egress-deny-cidrs.txt", () => {
    const denyList = loadDenyCidrListFromFile(DEFAULT_DENY_CIDRS_PATH);
    expect(denyList.ipv4Count).toBe(16);
    expect(denyList.ipv6Count).toBe(13);
    expect(denyList.totalCount).toBe(29);

    // Every blocked ADR-355 T4 target must match:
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
      "::ffff:169.254.169.254",
      "::ffff:127.0.0.1",
      "::ffff:10.0.1.40",
      "::ffff:7f00:1",
      "64:ff9b::169.254.169.254",
      "64:ff9b::10.0.1.20",
      "fe80::1",
      "fc00::1",
      "fd12:3456:789a::1",
    ]) {
      expect(denyList.isDenied(blocked), `expected ${blocked} to be denied`).toBe(true);
    }

    // Non-denied public IPs allowed:
    for (const allowed of ["140.82.121.6", "140.82.121.4", "160.79.104.10", "2606:4700::1111"]) {
      expect(denyList.isDenied(allowed), `expected ${allowed} to be allowed`).toBe(false);
    }
  });

  it("rejects whole CIDR file on empty, trailing comment, malformed CIDR, or leading-zero octal (Guard 2 Row 4)", () => {
    expect(() => parseDenyCidrList("")).toThrow();
    expect(() => parseDenyCidrList("# comments only\n")).toThrow();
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
    expect(normalizeCanonicalHost("аpi.github.com").ok).toBe(false); // Cyrillic 'а'
  });

  it("enforces escape-only Unicode separator regexes in cidr-policy.ts (cq-regex-unicode-separators-escape-only)", () => {
    const src = fs.readFileSync(path.join(S5_SPIKE_DIR, "cidr-policy.ts"), "utf8");
    expect(/[\u2028\u2029\u200b\u200c\u200d\ufeff]/.test(src)).toBe(false);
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
  it("parses single-record and split-record ClientHello SNI and fails closed on missing/non-TLS/duplicate/IP SNI", () => {
    const single = buildSyntheticClientHello(["api.github.com"]);
    expect(extractClientHelloSni(single)).toEqual({ status: "ok", sni: "api.github.com" });

    const split = buildSyntheticClientHello(["api.github.com"], { splitRecordBytes: 19 });
    expect(extractClientHelloSni(split)).toEqual({ status: "ok", sni: "api.github.com" });

    const missing = buildSyntheticClientHello(null);
    expect(extractClientHelloSni(missing)).toMatchObject({ status: "error", reason: "sni_missing" });

    const nonTls = Buffer.from("GET / HTTP/1.1\r\nHost: api.github.com\r\n\r\n", "latin1");
    expect(extractClientHelloSni(nonTls)).toMatchObject({ status: "error", reason: "sni_non_tls" });

    const dup = buildSyntheticClientHello(["api.github.com"], { duplicateExtension: true });
    expect(extractClientHelloSni(dup)).toMatchObject({ status: "error", reason: "sni_duplicate" });

    const ipSni = buildSyntheticClientHello(["169.254.169.254"]);
    expect(extractClientHelloSni(ipSni)).toMatchObject({ status: "error", reason: "sni_invalid" });

    const incomplete = single.subarray(0, 12);
    expect(parseClientHelloBuffer(incomplete)).toEqual({ status: "need_more" });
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
        if (req.url === "/redirect-metadata") {
          res.writeHead(302, { location: "http://169.254.169.254/latest/meta-data/" });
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

  it("allows valid Tier-1 TLS 1.3 requests (including fragmented ClientHello, Guard 2 Row 5) and verifies cert/KEX", async () => {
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
    expect(JSON.parse(gh.body)).toMatchObject({
      service: "github",
      url: "/repos/soleur-org/allowed-repo/issues",
    });
    expect(githubMock.hits.length).toBe(1);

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
      { req: "CONNECT api.github.com:443 HTTP/1.1\r\nHost: evil.example:443\r\n\r\n", code: "400" },
    ];

    for (const v of vectors) {
      const res = await rawProxyExchange(proxy.socketPath, v.req);
      expect(res.statusLine, `vector: ${v.req.split("\r\n")[0]}`).toContain(v.code);
    }
    expect(githubMock.hits.length).toBe(0);
    expect(decisions.length).toBe(vectors.length);
  });

  it("blocks SNI mismatch, missing SNI, non-TLS first byte, and split-record evil SNI BEFORE Stage-B dial (Guard 2 Row 3)", async () => {
    const { proxy, githubMock, decisions } = await setupProxyStack();

    const connectReq = "CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\n\r\n";

    // 1. CONNECT !== SNI
    await rawProxyExchange(proxy.socketPath, connectReq, [
      buildSyntheticClientHello(["evil.example"]),
    ]);
    // 2. Missing SNI (closes egress-forwarder.mjs legacy gap)
    await rawProxyExchange(proxy.socketPath, connectReq, [buildSyntheticClientHello(null)]);
    // 3. Non-0x16 plaintext first byte (closes egress-forwarder.mjs legacy gap)
    await rawProxyExchange(proxy.socketPath, connectReq, [
      Buffer.from("GET / HTTP/1.1\r\nHost: api.github.com\r\n\r\n", "latin1"),
    ]);
    // 4. Split-record evil SNI across 2 TLS records and 2 TCP chunks
    const splitEvil = buildSyntheticClientHello(["evil.example"], { splitRecordBytes: 17 });
    await rawProxyExchange(proxy.socketPath, connectReq, [
      splitEvil.subarray(0, 12),
      splitEvil.subarray(12),
    ]);

    expect(githubMock.hits.length).toBe(0);
    const reasons = decisions.map((d) => d.reason);
    expect(reasons).toContain("sni_mismatch");
    expect(reasons).toContain("sni_missing");
    expect(reasons).toContain("sni_non_tls");
  });

  it("enforces Stage-A post-DNS deny-CIDR before Stage-B mock dialer on rebinding, mixed IPs, IPv6/mapped, and TOCTOU (Guard 2 Rows 1 & 2)", async () => {
    // Row 1 & Row 2: even though mockUpstreamRoutes maps api.github.com, Stage A MUST block denied DNS answers
    const deniedSets: readonly (readonly string[])[] = [
      ["127.0.0.1"],
      ["169.254.169.254"],
      ["10.0.1.40"],
      ["::1"],
      ["::ffff:127.0.0.1"],
      ["fe80::1"],
      ["64:ff9b::169.254.169.254"],
      ["140.82.121.6", "169.254.169.254"], // mixed: valid IP[0], blocked IP[1]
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
    expect(githubMock.hits.length).toBe(0);
    expect(decisions.every((d) => d.reason === "cidr_denied")).toBe(true);

    // TOCTOU: 1st call returns public IP, 2nd call would return 127.0.0.1; proxy must call resolver ONCE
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

  it("blocks Tier-1 inner Host fronting & L7 exfil while proving Tier-2 fronting residual & plain-allowlist exfil", async () => {
    const { proxy, upstreamCa, githubMock, tier2Mock } = await setupProxyStack();

    // Tier-1 blocks inner Host: evil.example
    const fronted = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "api.github.com",
      sniHost: "api.github.com",
      caPem: proxy.mitmCaPem,
      httpRequest:
        "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: evil.example\r\nConnection: close\r\n\r\n",
    });
    expect(fronted.statusCode).toBe(403);

    // Tier-1 blocks duplicate Host header
    const dupHost = await tlsThroughProxy({
      socketPath: proxy.socketPath,
      connectHost: "api.github.com",
      sniHost: "api.github.com",
      caPem: proxy.mitmCaPem,
      httpRequest:
        "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nHost: evil.example\r\nConnection: close\r\n\r\n",
    });
    expect(dupHost.statusCode).toBe(400);

    // Tier-1 blocks /gists, cross-repo, traversal, /graphql, X-HTTP-Method-Override
    for (const req of [
      "POST /gists HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /repos/attacker/drop/issues HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /repos/soleur-org/allowed-repo/../../attacker/drop/issues HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /graphql HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
      "POST /repos/soleur-org/allowed-repo/issues HTTP/1.1\r\nHost: api.github.com\r\nX-HTTP-Method-Override: DELETE\r\nContent-Length: 4\r\nConnection: close\r\n\r\nleak",
    ]) {
      const r = await tlsThroughProxy({
        socketPath: proxy.socketPath,
        connectHost: "api.github.com",
        sniHost: "api.github.com",
        caPem: proxy.mitmCaPem,
        httpRequest: req,
      });
      expect(r.statusCode, `expected 403/400 on ${req.split("\r\n")[0]}`).toBeGreaterThanOrEqual(400);
    }
    expect(githubMock.hits.length).toBe(0);

    // Tier-2 transparent honestly passes inner Host: evil.example (documented T4 residual)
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

    // Plain-allowlist control proves Anthropic's warning (POST /gists succeeds without Tier-1 L7)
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
