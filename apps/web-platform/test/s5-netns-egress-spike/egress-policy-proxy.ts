/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Per-Sandbox Host UDS Two-Tier Egress Policy Proxy.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Architecture (CTO Rulings T2 & T3, 2026-12-27):
 *   - Listens on a single per-session host Unix domain socket (`< 100` bytes for `SUN_LEN = 108`).
 *   - Stage A (ALWAYS runs identically in prod & test BEFORE Stage B dialing):
 *       1. Strict `CONNECT <host>:443` parsing (rejects non-CONNECT, non-443, leading-zero `:0443`,
 *          IPv4/IPv6/decimal/hex/octal/shorthand literals, trailing dots, userinfo `@`, Unicode/homoglyphs,
 *          and missing/duplicate/mismatched CONNECT `Host:` headers).
 *       2. Exact canonical allowlist matching (Tier-1 and Tier-2 sets strictly disjoint).
 *       3. Single DNS lookup + unmodified `egress-deny-cidrs.txt` IPv4+IPv6 check (rejects if ANY
 *          resolved IP is denied, including `::ffff:0:0/96` unwrap and `64:ff9b::/96` NAT64).
 *       4. Pre-dial TLS ClientHello reassembly & strict `CONNECT === SNI` check (fails closed on
 *          non-`0x16` bytes, missing SNI, duplicate/malformed/IP-literal SNI, oversized/timeout).
 *   - Tier-1 (`two-tier` mode, credentialed/high-value allowlisted hosts):
 *       Terminates TLS locally with ephemeral RFC 5280 Name-Constrained CA, enforces
 *       `CONNECT === SNI === inner HTTP Host`, rejects duplicate `Host:`, CL+TE smuggling,
 *       `X-HTTP-Method-Override`/`_method`, non-origin-form/traversal targets, and L7 repo/path policy.
 *   - Tier-2 (`two-tier` mode, opt-in non-credentialed hosts) & `plain-allowlist` control mode:
 *       Transparently forwards validated ClientHello bytes to pinned Stage-B socket.
 *   - Stage B (Transport Dialer Seam):
 *       Production dials `net.connect(pinnedIp, 443)` (zero second DNS lookup).
 *       Offline `$0.00` tests inject fail-closed `mockUpstreamRoutes` (never dialing WAN).
 */
import dns from "node:dns";
import fs from "node:fs";
import net from "node:net";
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
  readonly mode?: ProxyMode;
  readonly tier1Hosts: readonly string[];
  readonly tier2Hosts?: readonly string[];
  readonly allowedGithubRepos?: readonly string[];
  readonly denyCidrList?: DenyCidrList;
  readonly denyCidrsFilePath?: string;
  readonly mitmCa: MintedCert;
  readonly upstreamCaPem?: string;
  readonly dnsResolver?: (host: string) => Promise<readonly string[]>;
  /**
   * Optional fail-closed `$0.00` offline Stage-B mock route map.
   * Consumed EXCLUSIVELY after Stage A succeeds (`pinnedIp` verified non-denied).
   * When provided, any host missing from this map fails closed (`upstream_dial_denied`)
   * so tests can never accidentally dial the WAN.
   */
  readonly mockUpstreamRoutes?: Readonly<Record<string, MockUpstreamTarget>>;
  readonly clientHelloTimeoutMs?: number;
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

async function defaultDnsResolver(host: string): Promise<readonly string[]> {
  const results = await dns.promises.lookup(host, { all: true, verbatim: true });
  return results.map((r) => r.address);
}

function sendHttpError(sock: net.Socket | tls.TLSSocket, statusCode: number, statusText: string, reason: string): void {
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

  // Split authority into host and port (handling bracketed IPv6 so it gets classified as ip_literal_denied).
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

  // Port validation: reject leading zeros (e.g. :0443) as 400, other numeric ports as 403 port_denied.
  if (!STRICT_DIGITS_RE.test(rawPort) || (rawPort.length > 1 && rawPort.startsWith("0"))) {
    return { ok: false, host: rawHost, statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
  }
  if (!STRICT_PORT_443_RE.test(rawPort)) {
    return { ok: false, host: rawHost, statusCode: 403, statusText: "Forbidden", reason: "port_denied" };
  }

  // Check userinfo / trailing dot / invisible chars BEFORE IP detection vs after?
  // Reject userinfo `@` and trailing dot explicitly as invalid_host (400), IP literals as ip_literal_denied (403).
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

  // Validate CONNECT Host header (mandatory in HTTP/1.1, no duplicates, must match authority host).
  const hostHeaders: string[] = [];
  for (const line of lines.slice(1)) {
    if (!line) continue;
    const colon = line.indexOf(":");
    if (colon <= 0) {
      return { ok: false, host: norm.host, statusCode: 400, statusText: "Bad Request", reason: "invalid_connect" };
    }
    const hdrName = line.slice(0, colon).trim().toLowerCase();
    const hdrVal = line.slice(colon + 1).trim();
    if (hdrName === "host") hostHeaders.push(hdrVal);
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
      (pathname === "/v1/messages" && (upperMethod === "POST" || upperMethod === "GET")) ||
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
  if (/(?:^|&)_method=/i.test(targetCheck.query)) {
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
    const name = line.slice(0, colon).trim().toLowerCase();
    const val = line.slice(colon + 1).trim();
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
    } else if (name === "x-http-method-override" || name === "x-method-override") {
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
 * Enforces Stage A (CONNECT + allowlist + post-DNS deny-CIDR + pre-dial ClientHello SNI)
 * strictly BEFORE Stage B transport dialing.
 */
export async function startEgressPolicyProxy(
  opts: EgressPolicyProxyOptions,
): Promise<StartedEgressPolicyProxy> {
  if (Buffer.byteLength(opts.socketPath, "utf8") >= 100) {
    throw new Error(`UDS socketPath exceeds safe < 100 byte budget (SUN_LEN=108): ${opts.socketPath}`);
  }

  const mode: ProxyMode = opts.mode ?? "two-tier";
  const denyList =
    opts.denyCidrList ?? loadDenyCidrListFromFile(opts.denyCidrsFilePath ?? DEFAULT_DENY_CIDRS_PATH);
  const dnsResolver = opts.dnsResolver ?? defaultDnsResolver;
  const allowedGithubRepos = opts.allowedGithubRepos ?? ["soleur-org/allowed-repo"];
  const clientHelloTimeoutMs = opts.clientHelloTimeoutMs ?? 3_000;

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
    decisions.push(full);
    opts.onDecision?.(full);
  };

  // Stage B transport dialer seam: invoked ONLY after Stage A verified non-denied pinnedIp + SNI.
  const stageBDialPinned = (canonicalHost: string, pinnedIp: string): net.Socket => {
    if (denyList.isDenied(pinnedIp)) {
      throw new Error(`Stage B invariant violation: attempted dial to denied IP ${pinnedIp}`);
    }
    if (opts.mockUpstreamRoutes) {
      const target = opts.mockUpstreamRoutes[canonicalHost];
      if (!target) {
        throw new Error(`Stage B fail-closed: no mockUpstreamRoutes entry for ${canonicalHost}`);
      }
      return net.connect({ host: target.host, port: target.port });
    }
    return net.connect({ host: pinnedIp, port: 443 });
  };

  const activeSockets = new Set<net.Socket>();

  const handleClientSocket = (clientSocket: net.Socket): void => {
    activeSockets.add(clientSocket);
    clientSocket.once("close", () => activeSockets.delete(clientSocket));

    let headerBuf = Buffer.alloc(0);
    const onConnectData = (chunk: Buffer): void => {
      headerBuf = Buffer.concat([headerBuf, chunk]);
      if (headerBuf.length > MAX_HEADER_BYTES) {
        clientSocket.off("data", onConnectData);
        emitDecision({ host: "", tier: "none", action: "deny", statusCode: 400, reason: "invalid_connect" });
        sendHttpError(clientSocket, 400, "Bad Request", "invalid_connect");
        return;
      }
      const sep = headerBuf.indexOf("\r\n\r\n");
      if (sep === -1) return;

      clientSocket.off("data", onConnectData);
      const rawHead = headerBuf.subarray(0, sep).toString("latin1");
      const leftover = headerBuf.subarray(sep + 4);
      void stageAVerifyConnectAndSni(clientSocket, rawHead, leftover);
    };

    clientSocket.on("data", onConnectData);
    clientSocket.on("error", () => {
      clientSocket.destroy();
    });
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

    // Single DNS lookup + strict post-DNS IPv4/IPv6 deny-CIDR check (reject if ANY returned IP is denied).
    let resolvedIps: readonly string[];
    try {
      resolvedIps = await dnsResolver(host);
    } catch {
      emitDecision({ host, tier, action: "deny", statusCode: 502, reason: "dns_failed" });
      sendHttpError(clientSocket, 502, "Bad Gateway", "dns_failed");
      return;
    }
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

    // Establish tunnel header, then HOLD ClientHello BEFORE dialing Stage B!
    clientSocket.write("HTTP/1.1 200 Connection Established\r\n\r\n", "latin1");

    const sniOutcome = await readAndVerifyClientHello(
      clientSocket,
      parsed.leftover,
      clientHelloTimeoutMs,
    );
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

    // Stage A passed completely (strict CONNECT, allowlist, single-lookup post-DNS CIDR, pre-dial SNI === CONNECT).
    if (mode === "two-tier" && isTier1) {
      handleTier1Mitm(clientSocket, host, pinnedIp, sniOutcome.sni, sniOutcome.bufferedBytes);
      return;
    }

    // Tier-2 transparent or plain-allowlist control: dial Stage B now and forward buffered ClientHello verbatim.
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

    emitDecision({
      host,
      tier,
      action: "allow",
      statusCode: 200,
      reason: "allowed",
      pinnedIp,
      sni: sniOutcome.sni,
    });

    upstream.once("connect", () => {
      upstream.write(sniOutcome.bufferedBytes);
      clientSocket.pipe(upstream);
      upstream.pipe(clientSocket);
    });
    upstream.on("error", () => clientSocket.destroy());
    clientSocket.on("error", () => upstream.destroy());
    clientSocket.once("close", () => upstream.destroy());
    upstream.once("close", () => clientSocket.destroy());
  };

  const handleTier1Mitm = (
    clientSocket: net.Socket,
    host: string,
    pinnedIp: string,
    sni: string,
    bufferedClientHello: Buffer,
  ): void => {
    const leaf = getTier1Leaf(host);
    // Unshift buffered ClientHello bytes so Node's TLSSocket completes the TLS 1.3 handshake seamlessly.
    clientSocket.pause();
    clientSocket.unshift(bufferedClientHello);

    const tlsClient = new tls.TLSSocket(clientSocket, {
      isServer: true,
      key: leaf.keyPem,
      cert: leaf.certPem,
      minVersion: "TLSv1.3",
      maxVersion: "TLSv1.3",
    });

    let innerBuf = Buffer.alloc(0);
    let handled = false;

    tlsClient.on("error", () => {
      tlsClient.destroy();
    });

    tlsClient.on("data", (chunk: Buffer) => {
      if (handled) return;
      innerBuf = Buffer.concat([innerBuf, chunk]);
      const parsed = parseInnerHttpRequest(innerBuf, host);
      if (parsed.status === "need_more") return;
      handled = true;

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

      // L7 policy passed -> now dial Stage B pinned IP and perform TLS 1.3 upstream request.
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

      tlsUpstream.once("secureConnect", () => {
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

        // Reconstruct clean canonical HTTP/1.1 request (no hop-by-hop/smuggling headers).
        const outHeaders: string[] = [
          `${req.method} ${req.rawTarget} HTTP/1.1`,
          `host: ${host}`,
          `connection: close`,
        ];
        for (const [k, v] of req.headers) {
          if (k === "host" || k === "connection" || k === "proxy-connection" || k === "content-length") {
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

      tlsUpstream.on("error", () => {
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
      });
      tlsClient.once("close", () => tlsUpstream.destroy());
      tlsUpstream.once("close", () => tlsClient.end());
    });
  };

  try {
    fs.unlinkSync(opts.socketPath);
  } catch {
    /* socket absent */
  }

  const server = net.createServer(handleClientSocket);
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(opts.socketPath, () => resolve());
  });
  // Allow sandbox user (uid 0/1000 under userns) to connect to the bind-mounted socket
  // while the parent directory stays 0700 or session-scoped.
  fs.chmodSync(opts.socketPath, 0o666);

  const close = async (): Promise<void> => {
    for (const s of activeSockets) {
      s.destroy();
    }
    await new Promise<void>((resolve) => {
      server.close(() => resolve());
    });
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
  return await new Promise((resolve) => {
    let acc = initialBytes.length > 0 ? Buffer.from(initialBytes) : Buffer.alloc(0);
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
      clientSocket.off("error", onError);
      resolve(result);
    };

    const inspect = (): void => {
      const res = parseClientHelloBuffer(acc, DEFAULT_MAX_CLIENT_HELLO_BYTES);
      if (res.status === "ok") {
        finish({ ok: true, sni: res.sni, bufferedBytes: acc });
      } else if (res.status === "error") {
        finish({ ok: false, reason: res.reason });
      }
    };

    const onData = (chunk: Buffer): void => {
      acc = Buffer.concat([acc, chunk]);
      inspect();
    };
    const onEnd = (): void => finish({ ok: false, reason: "sni_malformed" });
    const onError = (): void => finish({ ok: false, reason: "sni_malformed" });

    const timer = setTimeout(() => {
      finish({ ok: false, reason: "sni_timeout" });
    }, timeoutMs);
    timer.unref();

    clientSocket.on("data", onData);
    clientSocket.once("end", onEnd);
    clientSocket.once("error", onError);

    if (acc.length > 0) {
      inspect();
    }
  });
}
