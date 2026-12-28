/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Per-Sandbox Host UDS Two-Tier Egress Policy Proxy.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Architecture (CTO Rulings T2 & T3, 2026-12-27):
 *   - Listens on a single per-session host Unix domain socket (`< 100` bytes for `SUN_LEN = 108`)
 *     inside a verified `0o700` session-owned parent directory (default socket mode `0o600`).
 *   - Stage A (ALWAYS runs identically in prod & test BEFORE Stage B dialing):
 *       1. Strict `CONNECT <host>:443` parsing (rejects non-CONNECT, non-443, leading-zero `:0443`,
 *          IPv4/IPv6/decimal/hex/octal/shorthand literals, trailing dots, userinfo `@`, Unicode/homoglyphs,
 *          bare CR/LF header injection, and missing/duplicate/mismatched CONNECT `Host:` headers).
 *       2. Exact canonical allowlist matching (Tier-1 and Tier-2 sets strictly disjoint).
 *       3. Single DNS lookup + unmodified `egress-deny-cidrs.txt` IPv4+IPv6 check (rejects if ANY
 *          resolved IP is denied, including `::ffff:0:0/96`, `::ffff:0:0:0/96`, `::/96`, `64:ff9b::/96`).
 *       4. Pre-dial TLS ClientHello reassembly & strict `CONNECT === SNI` check (fails closed on
 *          non-`0x16` bytes, missing/duplicate/IP-literal/ECH SNI, oversized/timeout).
 *   - Tier-1 (`two-tier` mode, credentialed/high-value allowlisted hosts):
 *       Terminates TLS 1.3 locally with ephemeral RFC 5280 Name-Constrained CA, enforces
 *       `CONNECT === SNI === inner HTTP Host`, strict RFC 9110 header syntax (no bare CR/LF/CTL,
 *       no hop-by-hop headers, no CL+TE smuggling), no method overrides, origin-form targets, and L7 repo/path policy.
 *   - Tier-2 (`two-tier` mode, opt-in non-credentialed hosts) & `plain-allowlist` control mode:
 *       Transparently forwards validated ClientHello bytes to pinned Stage-B socket.
 *   - Stage B (Transport Dialer Seam):
 *       Production dials `net.connect(pinnedIp, 443)` (zero second DNS lookup).
 *       Offline `$0.00` tests inject fail-closed `mockUpstreamRoutes` (never dialing WAN).
 */
import dns from "node:dns";
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import tls from "node:tls";
import {
  DEFAULT_DENY_CIDRS_PATH,
  isIpLiteralOrObfuscated,
  loadDenyCidrListFromFile,
  normalizeCanonicalHost,
  validateOriginFormTarget,
  type DenyCidrList,
} from "./cidr-policy";
import {
  DEFAULT_MAX_CLIENT_HELLO_BYTES,
  parseClientHelloBuffer,
} from "./tls-sni";
import { mintLeaf, type MintedCert } from "./x509-ca";

export type ProxyMode = "two-tier" | "plain-allowlist";

export type ProxyDecisionReason =
  | "allowed"
  | "method_not_allowed"
  | "invalid_connect"
  | "port_denied"
  | "ip_literal_denied"
  | "invalid_host"
  | "connect_host_mismatch"
  | "domain_denied"
  | "dns_failed"
  | "cidr_denied"
  | "sni_non_tls"
  | "sni_non_client_hello"
  | "sni_missing"
  | "sni_duplicate"
  | "sni_invalid"
  | "sni_ech_denied"
  | "sni_malformed"
  | "sni_oversized"
  | "sni_timeout"
  | "sni_mismatch"
  | "host_header_invalid"
  | "host_header_mismatch"
  | "request_target_invalid"
  | "request_smuggling_denied"
  | "method_override_denied"
  | "l7_path_denied"
  | "upstream_dial_denied"
  | "upstream_error";

export interface ProxyDecisionEvent {
  readonly timestamp: string;
  readonly host: string;
  readonly tier: "tier1" | "tier2" | "plain" | "none";
  readonly action: "allow" | "deny";
  readonly statusCode: number;
  readonly reason: ProxyDecisionReason;
  readonly pinnedIp?: string;
  readonly sni?: string;
  readonly method?: string;
  readonly pathname?: string;
}

export interface MockUpstreamTarget {
  readonly host: string;
  readonly port: number;
}

export interface EgressPolicyProxyOptions {
  readonly socketPath: string;
  readonly socketMode?: number;
  readonly mode?: ProxyMode;
  readonly tier1Hosts: readonly string[];
  readonly tier2Hosts?: readonly string[];
  readonly allowedGithubRepos?: readonly string[];
  readonly denyCidrList?: DenyCidrList;
  readonly denyCidrsFilePath?: string;
  readonly mitmCa: MintedCert;
  readonly upstreamCaPem?: string;
  readonly dnsResolver?: (host: string) => Promise<readonly string[]>;
  readonly mockUpstreamRoutes?: Readonly<Record<string, MockUpstreamTarget>>;
  readonly clientHelloTimeoutMs?: number;
  readonly idleTimeoutMs?: number;
  readonly maxDecisions?: number;
  readonly maxConnections?: number;
  readonly onDecision?: (event: ProxyDecisionEvent) => void;
}

export interface StartedEgressPolicyProxy {
  readonly socketPath: string;
  readonly mitmCaPem: string;
  readonly decisions: readonly ProxyDecisionEvent[];
  readonly close: () => Promise<void>;
}

const MAX_HEADER_BYTES = 8_192;
const MAX_INNER_HTTP_BYTES = 65_536;
const STRICT_PORT_443_RE = /^443$/;
const STRICT_DIGITS_RE = /^[0-9]+$/;
const RFC9110_HEADER_NAME_RE = /^[!#$%&'*+\-.^_`|~0-9a-zA-Z]+$/;
const RFC9110_HEADER_VALUE_RE = /^[\t\x20-\x7e]*$/;

const HOP_BY_HOP_HEADERS = new Set<string>([
  "connection",
  "proxy-connection",
  "keep-alive",
  "upgrade",
  "te",
  "trailer",
  "proxy-authorization",
  "proxy-authenticate",
]);

const METHOD_OVERRIDE_HEADERS = new Set<string>([
  "x-http-method-override",
  "x-method-override",
  "x-http-method",
]);

async function defaultDnsResolver(host: string): Promise<readonly string[]> {
  const results = await dns.promises.lookup(host, { all: true, verbatim: true });
  return results.map((r) => r.address);
}

function sendHttpError(sock: net.Socket | tls.TLSSocket, statusCode: number, statusText: string, reason: string): void {
  if (sock.destroyed) return;
  const body = JSON.stringify({ error: reason });
  const resp =
    `HTTP/1.1 ${statusCode} ${statusText}\r\n` +
    `Content-Type: application/json\r\n` +
    `Content-Length: ${Buffer.byteLength(body)}\r\n` +
    `Connection: close\r\n\r\n${body}`;
  try {
    sock.end(resp, "utf8");
  } catch {
    sock.destroy();
  }
}

function hasQueryMethodOverride(query: string): boolean {
  if (!query) return false;
  for (const pair of query.split(/[&;]/)) {
    const eq = pair.indexOf("=");
    const rawKey = eq === -1 ? pair : pair.slice(0, eq);
    let decoded = rawKey;
    try {
      decoded = decodeURIComponent(rawKey);
    } catch {
      return true; // fail closed on malformed percent encoding in query key
    }
    if (decoded.trim().toLowerCase() === "_method") {
      return true;
    }
  }
  return false;
}

interface ParsedConnectRequest {
  readonly ok: true;
  readonly host: string;
  readonly leftover: Buffer;
}

type ParseConnectOutcome =
  | ParsedConnectRequest
  | {
      readonly ok: false;
      readonly host: string;
      readonly statusCode: number;
      readonly statusText: string;
      readonly reason: ProxyDecisionReason;
    };

function parseConnectHeaders(rawHead: string, leftover: Buffer): ParseConnectOutcome {
  const lines = rawHead.split("\r\n");
  if (lines.length === 0) {
    return { ok: false, host: "", statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
  }
  for (const line of lines) {
    if (line.includes("\r") || line.includes("\n") || line.includes("\0")) {
      return { ok: false, host: "", statusCode: 400, statusText: "Bad Request", reason: "request_smuggling_denied" };
    }
  }
  const reqParts = lines[0].split(" ");
  if (reqParts.length !== 3) {
    return { ok: false, host: "", statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
  }
  const [method, authority, version] = reqParts;
  if (version !== "HTTP/1.1" && version !== "HTTP/1.0") {
    return { ok: false, host: "", statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
  }
  if (method !== "CONNECT") {
    return { ok: false, host: authority, statusCode: 405, statusText: "Method Not Allowed", reason: "method_not_allowed" };
  }

  let rawHost = "";
  let rawPort = "";
  if (authority.startsWith("[")) {
    const closeBracket = authority.indexOf("]");
    if (closeBracket === -1 || authority[closeBracket + 1] !== ":") {
      return { ok: false, host: authority, statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
    }
    rawHost = authority.slice(0, closeBracket + 1);
    rawPort = authority.slice(closeBracket + 2);
  } else {
    const lastColon = authority.lastIndexOf(":");
    if (lastColon <= 0 || authority.indexOf(":") !== lastColon) {
      return { ok: false, host: authority, statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
    }
    rawHost = authority.slice(0, lastColon);
    rawPort = authority.slice(lastColon + 1);
  }

  if (!STRICT_DIGITS_RE.test(rawPort) || (rawPort.length > 1 && rawPort.startsWith("0"))) {
    return { ok: false, host: rawHost, statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
  }
  if (!STRICT_PORT_443_RE.test(rawPort)) {
    return { ok: false, host: rawHost, statusCode: 403, statusText: "Forbidden", reason: "port_denied" };
  }

  if (rawHost.includes("@") || rawHost.endsWith(".") || rawHost.startsWith(".")) {
    return { ok: false, host: rawHost, statusCode: 400, statusText: "Bad Request", reason: "invalid_host" };
  }
  if (isIpLiteralOrObfuscated(rawHost)) {
    return { ok: false, host: rawHost, statusCode: 403, statusText: "Forbidden", reason: "ip_literal_denied" };
  }
  const norm = normalizeCanonicalHost(rawHost);
  if (!norm.ok) {
    return {
      ok: false,
      host: rawHost,
      statusCode: norm.reason === "ip_literal_denied" ? 403 : 400,
      statusText: norm.reason === "ip_literal_denied" ? "Forbidden" : "Bad Request",
      reason: norm.reason,
    };
  }

  const hostHeaders: string[] = [];
  for (const line of lines.slice(1)) {
    if (!line) continue;
    const colon = line.indexOf(":");
    if (colon <= 0) {
      return { ok: false, host: norm.host, statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
    }
    const rawName = line.slice(0, colon);
    const hdrVal = line.slice(colon + 1).trim();
    if (!RFC9110_HEADER_NAME_RE.test(rawName) || !RFC9110_HEADER_VALUE_RE.test(hdrVal)) {
      return { ok: false, host: norm.host, statusCode: 400, statusText: "Bad Request", reason: "request_smuggling_denied" };
    }
    if (rawName.toLowerCase() === "host") hostHeaders.push(hdrVal);
  }
  if (hostHeaders.length !== 1) {
    return { ok: false, host: norm.host, statusCode: 400, statusText: "Bad Request", reason: "connect_host_mismatch" };
  }
  const expectedHost = norm.host;
  const actualHostHdr = hostHeaders[0].toLowerCase();
  if (actualHostHdr !== expectedHost && actualHostHdr !== `${expectedHost}:443`) {
    return { ok: false, host: norm.host, statusCode: 400, statusText: "Bad Request", reason: "connect_host_mismatch" };
  }

  return { ok: true, host: norm.host, leftover };
}

function evaluateTier1PathPolicy(
  host: string,
  method: string,
  pathname: string,
  allowedGithubRepos: readonly string[],
): { readonly ok: true } | { readonly ok: false; readonly reason: "l7_path_denied" } {
  const upperMethod = method.toUpperCase();
  if (host === "api.anthropic.com") {
    if (
      (pathname === "/v1/messages" && upperMethod === "POST") ||
      (pathname === "/v1/models" && upperMethod === "GET")
    ) {
      return { ok: true };
    }
    return { ok: false, reason: "l7_path_denied" };
  }

  if (host === "api.github.com" || host === "github.com") {
    const lowerPath = pathname.toLowerCase();
    if (lowerPath === "/gists" || lowerPath.startsWith("/gists/")) {
      return { ok: false, reason: "l7_path_denied" };
    }
    if (lowerPath === "/graphql" || lowerPath.startsWith("/graphql/")) {
      return { ok: false, reason: "l7_path_denied" };
    }
    for (const repo of allowedGithubRepos) {
      const cleanRepo = repo.toLowerCase().replace(/^\/+|\/+$/g, "");
      if (
        lowerPath === `/repos/${cleanRepo}` ||
        lowerPath.startsWith(`/repos/${cleanRepo}/`) ||
        lowerPath === `/${cleanRepo}` ||
        lowerPath.startsWith(`/${cleanRepo}/`)
      ) {
        return { ok: true };
      }
    }
    return { ok: false, reason: "l7_path_denied" };
  }

  return { ok: false, reason: "l7_path_denied" };
}

interface ParsedInnerHttpRequest {
  readonly method: string;
  readonly rawTarget: string;
  readonly pathname: string;
  readonly query: string;
  readonly headers: ReadonlyArray<readonly [string, string]>;
  readonly body: Buffer;
}

function parseInnerHttpRequest(
  rawBuf: Buffer,
  expectedHost: string,
):
  | { readonly status: "need_more" }
  | { readonly status: "ok"; readonly request: ParsedInnerHttpRequest }
  | { readonly status: "error"; readonly statusCode: number; readonly statusText: string; readonly reason: ProxyDecisionReason } {
  if (rawBuf.length > MAX_INNER_HTTP_BYTES) {
    return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_target_invalid" };
  }
  const sep = rawBuf.indexOf("\r\n\r\n");
  if (sep === -1) return { status: "need_more" };

  const headText = rawBuf.subarray(0, sep).toString("latin1");
  const lines = headText.split("\r\n");
  for (const line of lines) {
    if (line.includes("\r") || line.includes("\n") || line.includes("\0")) {
      return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_smuggling_denied" };
    }
  }
  const firstParts = lines[0].split(" ");
  if (firstParts.length !== 3) {
    return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_target_invalid" };
  }
  const [method, rawTarget, version] = firstParts;
  if (!/^[A-Z]+$/.test(method) || (version !== "HTTP/1.1" && version !== "HTTP/1.0")) {
    return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_target_invalid" };
  }

  const targetCheck = validateOriginFormTarget(rawTarget);
  if (!targetCheck.ok) {
    return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_target_invalid" };
  }
  if (hasQueryMethodOverride(targetCheck.query)) {
    return { status: "error", statusCode: 403, statusText: "Forbidden", reason: "method_override_denied" };
  }

  const headers: Array<[string, string]> = [];
  const hostValues: string[] = [];
  let hasContentLength = false;
  let contentLength = 0;
  let hasTransferEncoding = false;

  for (const line of lines.slice(1)) {
    if (!line) continue;
    const colon = line.indexOf(":");
    if (colon <= 0) {
      return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "host_header_invalid" };
    }
    const rawName = line.slice(0, colon);
    const val = line.slice(colon + 1).trim();
    if (!RFC9110_HEADER_NAME_RE.test(rawName) || !RFC9110_HEADER_VALUE_RE.test(val)) {
      return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_smuggling_denied" };
    }
    const name = rawName.toLowerCase();
    if (name === "host") {
      hostValues.push(val);
    } else if (name === "content-length") {
      if (hasContentLength || !STRICT_DIGITS_RE.test(val)) {
        return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_smuggling_denied" };
      }
      hasContentLength = true;
      contentLength = Number.parseInt(val, 10);
      if (contentLength > MAX_INNER_HTTP_BYTES) {
        return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_smuggling_denied" };
      }
    } else if (name === "transfer-encoding") {
      hasTransferEncoding = true;
    } else if (METHOD_OVERRIDE_HEADERS.has(name)) {
      return { status: "error", statusCode: 403, statusText: "Forbidden", reason: "method_override_denied" };
    }
    headers.push([name, val]);
  }

  if (hasTransferEncoding) {
    return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "request_smuggling_denied" };
  }
  if (hostValues.length !== 1) {
    return { status: "error", statusCode: 400, statusText: "Bad Request", reason: "host_header_invalid" };
  }

  const rawInnerHost = hostValues[0];
  let innerHostNoPort = rawInnerHost;
  const colonIdx = rawInnerHost.lastIndexOf(":");
  if (colonIdx > 0 && !rawInnerHost.includes("]")) {
    const portPart = rawInnerHost.slice(colonIdx + 1);
    if (!STRICT_PORT_443_RE.test(portPart)) {
      return { status: "error", statusCode: 403, statusText: "Forbidden", reason: "host_header_mismatch" };
    }
    innerHostNoPort = rawInnerHost.slice(0, colonIdx);
  }
  const innerNorm = normalizeCanonicalHost(innerHostNoPort);
  if (!innerNorm.ok || innerNorm.host !== expectedHost) {
    return { status: "error", statusCode: 403, statusText: "Forbidden", reason: "host_header_mismatch" };
  }

  const bodyStart = sep + 4;
  if (rawBuf.length < bodyStart + contentLength) {
    return { status: "need_more" };
  }
  const body = rawBuf.subarray(bodyStart, bodyStart + contentLength);
  return {
    status: "ok",
    request: {
      method,
      rawTarget,
      pathname: targetCheck.pathname,
      query: targetCheck.query,
      headers,
      body,
    },
  };
}

/**
 * Starts the Stage-0 S5 per-sandbox Host UDS Egress Policy Proxy.
 * Enforces `0o700` parent directory isolation and Stage A strictly BEFORE Stage B dialing.
 */
export async function startEgressPolicyProxy(
  opts: EgressPolicyProxyOptions,
): Promise<StartedEgressPolicyProxy> {
  if (Buffer.byteLength(opts.socketPath, "utf8") >= 100) {
    throw new Error(`UDS socketPath exceeds safe < 100 byte budget (SUN_LEN=108): ${opts.socketPath}`);
  }
  const parentDir = path.dirname(opts.socketPath);
  const parentStat = fs.statSync(parentDir);
  if ((parentStat.mode & 0o077) !== 0) {
    throw new Error(
      `Refusing to bind host UDS proxy inside non-0700 directory (${(parentStat.mode & 0o777).toString(8)}): ${parentDir}`,
    );
  }

  const mode: ProxyMode = opts.mode ?? "two-tier";
  const denyList =
    opts.denyCidrList ?? loadDenyCidrListFromFile(opts.denyCidrsFilePath ?? DEFAULT_DENY_CIDRS_PATH);
  const dnsResolver = opts.dnsResolver ?? defaultDnsResolver;
  const allowedGithubRepos = opts.allowedGithubRepos ?? ["soleur-org/allowed-repo"];
  const clientHelloTimeoutMs = opts.clientHelloTimeoutMs ?? 3_000;
  const idleTimeoutMs = opts.idleTimeoutMs ?? 10_000;
  const maxDecisions = opts.maxDecisions ?? 10_000;

  const tier1Set = new Set<string>();
  for (const h of opts.tier1Hosts) {
    const norm = normalizeCanonicalHost(h);
    if (!norm.ok) throw new Error(`Invalid tier1 host in policy: ${h}`);
    tier1Set.add(norm.host);
  }
  const tier2Set = new Set<string>();
  for (const h of opts.tier2Hosts ?? []) {
    const norm = normalizeCanonicalHost(h);
    if (!norm.ok) throw new Error(`Invalid tier2 host in policy: ${h}`);
    if (tier1Set.has(norm.host)) {
      throw new Error(`CTO Ruling T3 violation: Tier-1 host "${norm.host}" cannot also appear in Tier-2`);
    }
    tier2Set.add(norm.host);
  }

  const leafCache = new Map<string, MintedCert>();
  const getTier1Leaf = (host: string): MintedCert => {
    let leaf = leafCache.get(host);
    if (!leaf) {
      leaf = mintLeaf(opts.mitmCa, host, [host], "serverAuth");
      leafCache.set(host, leaf);
    }
    return leaf;
  };

  const decisions: ProxyDecisionEvent[] = [];
  const emitDecision = (ev: Omit<ProxyDecisionEvent, "timestamp">): void => {
    const full: ProxyDecisionEvent = { timestamp: new Date().toISOString(), ...ev };
    if (decisions.length >= maxDecisions) {
      decisions.shift();
    }
    decisions.push(full);
    opts.onDecision?.(full);
  };

  const activeSockets = new Set<net.Socket>();
  const trackSocket = (sock: net.Socket): void => {
    activeSockets.add(sock);
    sock.once("close", () => activeSockets.delete(sock));
  };

  // Stage B transport dialer seam: invoked ONLY after Stage A verified non-denied pinnedIp + SNI.
  const stageBDialPinned = (canonicalHost: string, pinnedIp: string): net.Socket => {
    if (denyList.isDenied(pinnedIp)) {
      throw new Error(`Stage B invariant violation: attempted dial to denied IP ${pinnedIp}`);
    }
    let upstream: net.Socket;
    if (opts.mockUpstreamRoutes) {
      const target = opts.mockUpstreamRoutes[canonicalHost];
      if (!target) {
        throw new Error(`Stage B fail-closed: no mockUpstreamRoutes entry for ${canonicalHost}`);
      }
      upstream = net.connect({ host: target.host, port: target.port });
    } else {
      upstream = net.connect({ host: pinnedIp, port: 443 });
    }
    upstream.setTimeout(idleTimeoutMs, () => upstream.destroy());
    trackSocket(upstream);
    return upstream;
  };

  const handleClientSocket = (clientSocket: net.Socket): void => {
    trackSocket(clientSocket);
    clientSocket.setTimeout(idleTimeoutMs, () => clientSocket.destroy());

    const headerChunks: Buffer[] = [];
    let headerBytes = 0;

    const onConnectData = (chunk: Buffer): void => {
      if (headerBytes + chunk.length > MAX_HEADER_BYTES) {
        clientSocket.off("data", onConnectData);
        headerChunks.length = 0;
        emitDecision({ host: "", tier: "none", action: "deny", statusCode: 400, reason: "invalid_connect" });
        sendHttpError(clientSocket, 400, "Bad Request", "invalid_connect");
        return;
      }
      headerChunks.push(chunk);
      headerBytes += chunk.length;
      const joined = headerChunks.length === 1 ? headerChunks[0] : Buffer.concat(headerChunks, headerBytes);
      const sep = joined.indexOf("\r\n\r\n");
      if (sep === -1) return;

      clientSocket.off("data", onConnectData);
      headerChunks.length = 0;
      const rawHead = joined.subarray(0, sep).toString("latin1");
      const leftover = joined.subarray(sep + 4);
      stageAVerifyConnectAndSni(clientSocket, rawHead, leftover).catch(() => {
        clientSocket.destroy();
      });
    };

    clientSocket.on("data", onConnectData);
    clientSocket.on("error", () => clientSocket.destroy());
  };

  const stageAVerifyConnectAndSni = async (
    clientSocket: net.Socket,
    rawHead: string,
    leftover: Buffer,
  ): Promise<void> => {
    const parsed = parseConnectHeaders(rawHead, leftover);
    if (!parsed.ok) {
      emitDecision({
        host: parsed.host,
        tier: "none",
        action: "deny",
        statusCode: parsed.statusCode,
        reason: parsed.reason,
      });
      sendHttpError(clientSocket, parsed.statusCode, parsed.statusText, parsed.reason);
      return;
    }

    const host = parsed.host;
    const isTier1 = tier1Set.has(host);
    const isTier2 = tier2Set.has(host);
    if (!isTier1 && !isTier2) {
      emitDecision({ host, tier: "none", action: "deny", statusCode: 403, reason: "domain_denied" });
      sendHttpError(clientSocket, 403, "Forbidden", "domain_denied");
      return;
    }
    const tier: ProxyDecisionEvent["tier"] =
      mode === "plain-allowlist" ? "plain" : isTier1 ? "tier1" : "tier2";

    let resolvedIps: readonly string[];
    try {
      resolvedIps = await dnsResolver(host);
    } catch {
      emitDecision({ host, tier, action: "deny", statusCode: 502, reason: "dns_failed" });
      sendHttpError(clientSocket, 502, "Bad Gateway", "dns_failed");
      return;
    }
    if (clientSocket.destroyed || clientSocket.readableEnded) return;
    if (!resolvedIps || resolvedIps.length === 0) {
      emitDecision({ host, tier, action: "deny", statusCode: 502, reason: "dns_failed" });
      sendHttpError(clientSocket, 502, "Bad Gateway", "dns_failed");
      return;
    }
    for (const ip of resolvedIps) {
      if (denyList.isDenied(ip)) {
        emitDecision({ host, tier, action: "deny", statusCode: 403, reason: "cidr_denied", pinnedIp: ip });
        sendHttpError(clientSocket, 403, "Forbidden", "cidr_denied");
        return;
      }
    }
    const pinnedIp = resolvedIps[0];

    clientSocket.write("HTTP/1.1 200 Connection Established\r\n\r\n", "latin1");

    const sniOutcome = await readAndVerifyClientHello(
      clientSocket,
      parsed.leftover,
      clientHelloTimeoutMs,
    );
    if (clientSocket.destroyed) return;
    if (!sniOutcome.ok) {
      emitDecision({
        host,
        tier,
        action: "deny",
        statusCode: 403,
        reason: sniOutcome.reason,
        pinnedIp,
      });
      clientSocket.destroy();
      return;
    }
    if (sniOutcome.sni !== host) {
      emitDecision({
        host,
        tier,
        action: "deny",
        statusCode: 403,
        reason: "sni_mismatch",
        pinnedIp,
        sni: sniOutcome.sni,
      });
      clientSocket.destroy();
      return;
    }

    if (mode === "two-tier" && isTier1) {
      handleTier1Mitm(clientSocket, host, pinnedIp, sniOutcome.sni, sniOutcome.bufferedBytes);
      return;
    }

    let upstream: net.Socket;
    try {
      upstream = stageBDialPinned(host, pinnedIp);
    } catch {
      emitDecision({
        host,
        tier,
        action: "deny",
        statusCode: 502,
        reason: "upstream_dial_denied",
        pinnedIp,
        sni: sniOutcome.sni,
      });
      clientSocket.destroy();
      return;
    }

    let upstreamConnected = false;
    upstream.once("connect", () => {
      if (clientSocket.destroyed) {
        upstream.destroy();
        return;
      }
      upstreamConnected = true;
      emitDecision({
        host,
        tier,
        action: "allow",
        statusCode: 200,
        reason: "allowed",
        pinnedIp,
        sni: sniOutcome.sni,
      });
      upstream.write(sniOutcome.bufferedBytes);
      clientSocket.pipe(upstream);
      upstream.pipe(clientSocket);
    });
    let upstreamErrored = false;
    upstream.on("error", () => {
      if (upstreamErrored) return;
      upstreamErrored = true;
      if (!upstreamConnected) {
        emitDecision({
          host,
          tier,
          action: "deny",
          statusCode: 502,
          reason: "upstream_error",
          pinnedIp,
          sni: sniOutcome.sni,
        });
      }
      clientSocket.destroy();
    });
    clientSocket.once("error", () => upstream.destroy());
    clientSocket.once("close", (hadError) => {
      if (hadError) upstream.destroy();
      else upstream.end();
    });
    upstream.once("close", (hadError) => {
      if (hadError) clientSocket.destroy();
      else clientSocket.end();
    });
  };

  const handleTier1Mitm = (
    clientSocket: net.Socket,
    host: string,
    pinnedIp: string,
    sni: string,
    bufferedClientHello: Buffer,
  ): void => {
    const leaf = getTier1Leaf(host);
    clientSocket.pause();
    clientSocket.unshift(bufferedClientHello);

    const tlsClient = new tls.TLSSocket(clientSocket, {
      isServer: true,
      key: leaf.keyPem,
      cert: leaf.certPem,
      minVersion: "TLSv1.3",
      maxVersion: "TLSv1.3",
    });
    tlsClient.setTimeout(idleTimeoutMs, () => tlsClient.destroy());

    const innerChunks: Buffer[] = [];
    let innerBytes = 0;
    let handled = false;

    tlsClient.on("error", () => tlsClient.destroy());

    const onInnerData = (chunk: Buffer): void => {
      if (handled) return;
      if (innerBytes + chunk.length > MAX_INNER_HTTP_BYTES) {
        handled = true;
        tlsClient.off("data", onInnerData);
        innerChunks.length = 0;
        emitDecision({
          host,
          tier: "tier1",
          action: "deny",
          statusCode: 400,
          reason: "request_target_invalid",
          pinnedIp,
          sni,
        });
        sendHttpError(tlsClient, 400, "Bad Request", "request_target_invalid");
        return;
      }
      innerChunks.push(chunk);
      innerBytes += chunk.length;
      const joined = innerChunks.length === 1 ? innerChunks[0] : Buffer.concat(innerChunks, innerBytes);
      const parsed = parseInnerHttpRequest(joined, host);
      if (parsed.status === "need_more") return;

      handled = true;
      tlsClient.off("data", onInnerData);
      innerChunks.length = 0;

      if (parsed.status === "error") {
        emitDecision({
          host,
          tier: "tier1",
          action: "deny",
          statusCode: parsed.statusCode,
          reason: parsed.reason,
          pinnedIp,
          sni,
        });
        sendHttpError(tlsClient, parsed.statusCode, parsed.statusText, parsed.reason);
        return;
      }

      const req = parsed.request;
      const pathCheck = evaluateTier1PathPolicy(host, req.method, req.pathname, allowedGithubRepos);
      if (!pathCheck.ok) {
        emitDecision({
          host,
          tier: "tier1",
          action: "deny",
          statusCode: 403,
          reason: pathCheck.reason,
          pinnedIp,
          sni,
          method: req.method,
          pathname: req.pathname,
        });
        sendHttpError(tlsClient, 403, "Forbidden", pathCheck.reason);
        return;
      }

      if (tlsClient.destroyed) return;
      let rawUpstream: net.Socket;
      try {
        rawUpstream = stageBDialPinned(host, pinnedIp);
      } catch {
        emitDecision({
          host,
          tier: "tier1",
          action: "deny",
          statusCode: 502,
          reason: "upstream_dial_denied",
          pinnedIp,
          sni,
          method: req.method,
          pathname: req.pathname,
        });
        sendHttpError(tlsClient, 502, "Bad Gateway", "upstream_dial_denied");
        return;
      }

      const tlsUpstream = tls.connect({
        socket: rawUpstream,
        servername: host,
        ca: opts.upstreamCaPem,
        rejectUnauthorized: true,
        minVersion: "TLSv1.3",
        maxVersion: "TLSv1.3",
      });
      tlsUpstream.setTimeout(idleTimeoutMs, () => tlsUpstream.destroy());

      let responseStarted = false;
      tlsUpstream.once("secureConnect", () => {
        if (tlsClient.destroyed) {
          tlsUpstream.destroy();
          return;
        }
        responseStarted = true;
        emitDecision({
          host,
          tier: "tier1",
          action: "allow",
          statusCode: 200,
          reason: "allowed",
          pinnedIp,
          sni,
          method: req.method,
          pathname: req.pathname,
        });

        const outHeaders: string[] = [
          `${req.method} ${req.rawTarget} HTTP/1.1`,
          `host: ${host}`,
          `connection: close`,
        ];
        for (const [k, v] of req.headers) {
          if (k === "host" || k === "content-length" || HOP_BY_HOP_HEADERS.has(k)) {
            continue;
          }
          outHeaders.push(`${k}: ${v}`);
        }
        if (req.body.length > 0) {
          outHeaders.push(`content-length: ${req.body.length}`);
        }
        const headBuf = Buffer.from(`${outHeaders.join("\r\n")}\r\n\r\n`, "latin1");
        tlsUpstream.write(req.body.length > 0 ? Buffer.concat([headBuf, req.body]) : headBuf);
        tlsUpstream.pipe(tlsClient);
      });

      let upstreamErrored = false;
      let errorSent = false;
      tlsUpstream.on("error", () => {
        if (upstreamErrored) return;
        upstreamErrored = true;
        if (!responseStarted) {
          errorSent = true;
          emitDecision({
            host,
            tier: "tier1",
            action: "deny",
            statusCode: 502,
            reason: "upstream_error",
            pinnedIp,
            sni,
            method: req.method,
            pathname: req.pathname,
          });
          sendHttpError(tlsClient, 502, "Bad Gateway", "upstream_error");
        } else {
          tlsClient.destroy();
        }
      });
      tlsClient.once("close", () => tlsUpstream.destroy());
      tlsUpstream.once("close", (hadError) => {
        if (hadError) {
          if (!errorSent) tlsClient.destroy();
        } else {
          tlsClient.end();
        }
      });
    };

    tlsClient.on("data", onInnerData);
  };

  try {
    fs.unlinkSync(opts.socketPath);
  } catch {
    /* socket absent */
  }

  const server = net.createServer(handleClientSocket);
  server.maxConnections = opts.maxConnections ?? 256;

  await new Promise<void>((resolve, reject) => {
    const onStartupErr = (err: Error) => reject(err);
    server.once("error", onStartupErr);
    server.listen(opts.socketPath, () => {
      server.off("error", onStartupErr);
      resolve();
    });
  });
  server.on("error", () => {
    /* post-listen errors handled per-socket */
  });
  fs.chmodSync(opts.socketPath, opts.socketMode ?? 0o600);

  const close = async (): Promise<void> => {
    const closeDone = new Promise<void>((resolve) => {
      server.close(() => resolve());
    });
    for (const s of activeSockets) {
      s.destroy();
    }
    await closeDone;
    try {
      fs.unlinkSync(opts.socketPath);
    } catch {
      /* already removed */
    }
  };

  return {
    socketPath: opts.socketPath,
    mitmCaPem: opts.mitmCa.certPem,
    decisions,
    close,
  };
}

async function readAndVerifyClientHello(
  clientSocket: net.Socket,
  initialBytes: Buffer,
  timeoutMs: number,
): Promise<
  | { readonly ok: true; readonly sni: string; readonly bufferedBytes: Buffer }
  | { readonly ok: false; readonly reason: ProxyDecisionReason }
> {
  if (clientSocket.destroyed || clientSocket.readableEnded) {
    return { ok: false, reason: "sni_malformed" };
  }

  return await new Promise((resolve) => {
    const chunks: Buffer[] = initialBytes.length > 0 ? [Buffer.from(initialBytes)] : [];
    let totalBytes = initialBytes.length;
    let settled = false;

    const finish = (
      result:
        | { readonly ok: true; readonly sni: string; readonly bufferedBytes: Buffer }
        | { readonly ok: false; readonly reason: ProxyDecisionReason },
    ): void => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      clientSocket.off("data", onData);
      clientSocket.off("end", onEnd);
      clientSocket.off("close", onEnd);
      clientSocket.off("error", onEnd);
      if (result.ok) {
        clientSocket.pause();
      }
      resolve(result);
    };

    const inspect = (): void => {
      if (totalBytes > DEFAULT_MAX_CLIENT_HELLO_BYTES) {
        finish({ ok: false, reason: "sni_oversized" });
        return;
      }
      const acc = chunks.length === 1 ? chunks[0] : Buffer.concat(chunks, totalBytes);
      const res = parseClientHelloBuffer(acc, DEFAULT_MAX_CLIENT_HELLO_BYTES);
      if (res.status === "ok") {
        finish({ ok: true, sni: res.sni, bufferedBytes: acc });
      } else if (res.status === "error") {
        finish({ ok: false, reason: res.reason });
      }
    };

    const onData = (chunk: Buffer): void => {
      if (totalBytes + chunk.length > DEFAULT_MAX_CLIENT_HELLO_BYTES) {
        finish({ ok: false, reason: "sni_oversized" });
        return;
      }
      chunks.push(chunk);
      totalBytes += chunk.length;
      inspect();
    };
    const onEnd = (): void => finish({ ok: false, reason: "sni_malformed" });

    const timer = setTimeout(() => {
      finish({ ok: false, reason: "sni_timeout" });
    }, timeoutMs);
    timer.unref();

    clientSocket.on("data", onData);
    clientSocket.once("end", onEnd);
    clientSocket.once("close", onEnd);
    clientSocket.once("error", onEnd);

    if (totalBytes > 0) {
      inspect();
    }
  });
}
