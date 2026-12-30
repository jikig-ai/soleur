#!/usr/bin/env node
// Per-dispatch egress forwarder (#9534). Spawned by the dispatch layer for an
// entitled session; bound to the session's lifetime.
//
// The env proxy URL carries the token end-to-end (spec TR7: `httpProxyPort`
// cannot carry creds; the in-process fetch honors env too). This shim listens
// on 127.0.0.1:<bind-0 port>, requires the per-session token inbound, strips
// whatever Proxy-Authorization the client sent, injects
// `workspaceId:sessionToken` outbound, and pipes the tunnel to the gateway.
// The session token is also the gateway credential — the app-side file write
// to the shared token dir is what makes it valid.
//
// Env (all set by the dispatcher, never ambient):
//   EGRESS_GW_HOST        gateway IP on soleur-egress0 (default 172.31.100.2)
//   EGRESS_GW_PORT        gateway port (default 8443)
//   EGRESS_SESSION_TOKEN  per-session token (required)
//   EGRESS_WORKSPACE_ID   attribution username (required)
// Prints the bound port on stdout (the dispatcher reads it back).
//
// Chain mode (credential broker PR-3b2, #11637; CTO R1, R18, R19, R21, R22, Q4 and the 2026-12-11 Phase 4 forks A-D): set
// only by the dispatcher spawning with stdin `pipe` and one more env var, never ambient:
//   EGRESS_INJECT_HOSTS   the broker's inject hosts, comma-joined, from server/credential-broker/inject-hosts.ts
// Without it this file behaves exactly as before (the `legacyConnection` handler below is unchanged and stdin is never read).
// With it: one JSON arm line on stdin `{routerCredential, upstreamCredential, tunnelPath, injectHosts, deadText}` is
// accepted once and acknowledged with `egress-forwarder-armed` on stdout; any other line, or a second one, is refused with
// `egress-forwarder-arm-refused` and never echoed or logged. See `chainConnection` for the routes. The credentials arrive
// only on stdin, never in argv or env, and are never written to a reply or a log line.
import { createHash, timingSafeEqual } from "node:crypto";
import net from "node:net";

const GW_HOST = process.env.EGRESS_GW_HOST ?? "172.31.100.2";
const GW_PORT = Number(process.env.EGRESS_GW_PORT ?? 8443);
const TOKEN = process.env.EGRESS_SESSION_TOKEN;
const WORKSPACE = process.env.EGRESS_WORKSPACE_ID;
if (!TOKEN || !WORKSPACE) {
  console.error("egress-forwarder: EGRESS_SESSION_TOKEN and EGRESS_WORKSPACE_ID required");
  process.exit(1);
}

const INJECT = `Proxy-Authorization: Basic ${Buffer.from(`${WORKSPACE}:${TOKEN}`).toString("base64")}\r\n`;
const HEADER_END = Buffer.from("\r\n\r\n");

const legacyConnection = (client) => {
  // Incremental delimiter search: concat once at detection, not per chunk —
  // per-chunk concat of the whole buffer is a bounded O(n²) on a slow-drip
  // header. `tail` carries the last ≤3 bytes so a delimiter straddling the
  // chunk boundary is still found.
  const chunks = [];
  let bufLen = 0;
  let tail = Buffer.alloc(0);
  const onData = (chunk) => {
    chunks.push(chunk);
    bufLen += chunk.length;
    const win = tail.length ? Buffer.concat([tail, chunk]) : chunk;
    if (win.indexOf(HEADER_END) === -1) {
      if (bufLen > 16 * 1024) { client.destroy(); return; }
      tail = win.length > 3 ? win.subarray(win.length - 3) : win;
      return;
    }
    client.off("data", onData);
    const buf = Buffer.concat(chunks);
    const end = buf.indexOf(HEADER_END);
    const head = buf.subarray(0, end).toString("latin1");
    // `end` is the START of the 4-byte delimiter — the delimiter is ours to
    // re-emit after INJECT. Skipping it here keeps the tunneled bytes free of
    // a stray leading \r\n (Squid ends header parsing at the first blank line
    // and pipes the remainder upstream; a leftover CRLF would corrupt the
    // client's TLS ClientHello).
    const rest = buf.subarray(end + HEADER_END.length);

    // Inbound auth: the per-session token must be the proxy password.
    const authLine = head.match(/^proxy-authorization:[ \t]*basic[ \t]+(\S+)/im);
    const presented = authLine ? Buffer.from(authLine[1], "base64").toString("latin1") : "";
    if (presented !== `${WORKSPACE}:${TOKEN}`) {
      client.end("HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=soleur\r\nContent-Length: 0\r\n\r\n");
      return;
    }

    // Strip client Proxy-Authorization lines, inject ours.
    const rewritten = head
      .split("\r\n")
      .filter((l) => !/^proxy-authorization:/i.test(l))
      .join("\r\n");

    const gw = net.connect(GW_PORT, GW_HOST, () => {
      gw.write(rewritten + "\r\n" + INJECT + "\r\n" + rest.toString("latin1"));
      client.pipe(gw);
      gw.pipe(client);
    });
    gw.on("error", () => client.destroy());
    client.on("error", () => gw.destroy());
  };
  client.on("data", onData);
};

// ---------------------------------------------------------------------------------------------------------------------------
// Chain mode (#11637 PR-3b2)
// ---------------------------------------------------------------------------------------------------------------------------

const CHAIN = process.env.EGRESS_INJECT_HOSTS !== undefined;
/** A lower-case DNS name with at least one dot. */
const DNS_NAME = /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$/;
/** The inject set, fixed at spawn (CTO fork A): exactly four distinct lower-case names, else the forwarder does not start. */
const INJECT_HOSTS = (() => {
  if (!CHAIN) return null;
  const hosts = process.env.EGRESS_INJECT_HOSTS.split(",");
  if (hosts.length !== 4 || new Set(hosts).size !== 4 || !hosts.every((h) => DNS_NAME.test(h))) {
    console.error("egress-forwarder: EGRESS_INJECT_HOSTS malformed");
    process.exit(1);
  }
  return new Set(hosts);
})();

/** One closed-set event per line on stderr: the dispatcher logs it with the session. Never a host, a name or a credential. */
const event = (op) => process.stderr.write(`egress-forwarder-event ${op}\n`);

const reply = (status) => {
  switch (status) {
    case 400: return "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
    case 403: return "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
    case 405: return "HTTP/1.1 405 Method Not Allowed\r\nAllow: CONNECT\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
    // The same bytes the legacy handler sends.
    default: return "HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=soleur\r\nContent-Length: 0\r\n\r\n";
  }
};

/** Constant-time string equality (over sha256 digests, so unequal lengths compare in constant time too). */
const sameSecret = (a, b) =>
  timingSafeEqual(createHash("sha256").update(a, "latin1").digest(), createHash("sha256").update(b, "latin1").digest());

/** The arm, once accepted. `latched` never goes back to false: there is no unlatch and no re-arm (CTO fork D). */
const chain = { armed: null, latched: false };

const ARM_LINE_MAX = 8 * 1024;
const CREDENTIAL = /^[A-Za-z0-9_-]{22,128}$/;
const ARM_KEYS = "deadText,injectHosts,routerCredential,tunnelPath,upstreamCredential";

/** The arm line, validated in full, or null. Nothing of a refused line is kept, echoed or logged (CLO L19). */
function parseArm(line) {
  let o;
  try {
    o = JSON.parse(line);
  } catch {
    return null;
  }
  if (o === null || typeof o !== "object" || Array.isArray(o)) return null;
  if (Object.keys(o).sort().join(",") !== ARM_KEYS) return null;
  const { routerCredential, upstreamCredential, tunnelPath, injectHosts, deadText } = o;
  if (typeof routerCredential !== "string" || !CREDENTIAL.test(routerCredential)) return null;
  if (typeof upstreamCredential !== "string" || !CREDENTIAL.test(upstreamCredential)) return null;
  if (routerCredential === upstreamCredential) return null;
  // tunnel_listen is a TCP loopback listener (Phase 1.5: the binary refuses a unix socket; CLO L20: bound to 127.0.0.1).
  const t = typeof tunnelPath === "string" ? /^127\.0\.0\.1:([0-9]{1,5})$/.exec(tunnelPath) : null;
  const tunnelPort = t ? Number(t[1]) : 0;
  if (tunnelPort < 1 || tunnelPort > 65535) return null;
  // The arm's host set must equal the spawn's, order aside (Guard 6: one inject set).
  if (!Array.isArray(injectHosts) || injectHosts.length !== INJECT_HOSTS.size) return null;
  if (new Set(injectHosts).size !== injectHosts.length || !injectHosts.every((h) => typeof h === "string" && INJECT_HOSTS.has(h))) return null;
  if (typeof deadText !== "string" || deadText === "" || deadText.includes("\r") || !deadText.isWellFormed()) return null;
  if (Buffer.byteLength(deadText, "utf8") > 1024) return null;
  return {
    // Exactly the value the hook's CONNECT gate hashes (server/egress-chain/protocol.ts routerProxyAuthorizationValue).
    routerAuthorization: `Basic ${Buffer.from(`router:${routerCredential}`, "utf8").toString("base64")}`,
    // What a client presenting the upstream-only credential sends, decoded (the injector's upstream_proxy URL userinfo).
    upstreamUserinfo: `upstream:${upstreamCredential}`,
    tunnelPort,
    deadReply: Buffer.concat([
      Buffer.from(
        `HTTP/1.1 503 Service Unavailable\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: ${Buffer.byteLength(deadText, "utf8")}\r\nConnection: close\r\n\r\n`,
        "latin1",
      ),
      Buffer.from(deadText, "utf8"),
    ]),
  };
}

if (CHAIN) {
  // Exactly one line is ever read as an arm line; every later line is refused, whatever the first one was.
  let first = true;
  let pending = "";
  const refuse = () => {
    process.stdout.write("egress-forwarder-arm-refused\n");
    event("arm-refused");
  };
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (d) => {
    if (!first) {
      for (const c of d) if (c === "\n") refuse();
      return;
    }
    pending += d;
    const nl = pending.indexOf("\n");
    if (nl === -1) {
      if (pending.length > ARM_LINE_MAX) {
        first = false;
        pending = "";
        refuse();
      }
      return;
    }
    const line = pending.slice(0, nl);
    const after = pending.slice(nl + 1);
    first = false;
    pending = "";
    const armed = line.length <= ARM_LINE_MAX ? parseArm(line) : null;
    if (armed) {
      chain.armed = armed;
      process.stdout.write("egress-forwarder-armed\n");
    } else refuse();
    for (const c of after) if (c === "\n") refuse();
  });
  process.stdin.on("error", () => {});
}

/**
 * A CONNECT target, or null (400). `host` is lowercased with one trailing dot stripped (R21); `injectSpelling` is a name
 * that is an inject host only once MORE trailing dots go (403, CTO fork C).
 */
function parseTarget(raw) {
  // The port is decimal with no leading zero: `:0443` is not read as 443 (the core reads it as a host spelling too).
  const v6 = /^\[([0-9A-Fa-f:.]+)\]:([1-9][0-9]{0,4})$/.exec(raw);
  const hp = v6 ?? /^([A-Za-z0-9._-]+):([1-9][0-9]{0,4})$/.exec(raw);
  if (!hp) return null;
  if (v6 && !net.isIPv6(v6[1])) return null;
  const port = Number(hp[2]);
  if (port > 65535) return null;
  const lower = hp[1].toLowerCase();
  const host = lower.endsWith(".") ? lower.slice(0, -1) : lower;
  const inject = !v6 && INJECT_HOSTS.has(host);
  const injectSpelling = !v6 && !inject && INJECT_HOSTS.has(lower.replace(/\.+$/, ""));
  return { host, port, inject, injectSpelling };
}

// --- The SNI check on non-inject CONNECTs (CTO Q4, fork C) -----------------------------------------------------------------

const SNI_HOLD_MAX = 16 * 1024;
const SNI_HOLD_MS = 5_000;

/** The server_name of a complete ClientHello body: "pass" | "inject" | "malformed". */
function helloVerdict(b) {
  let p = 0;
  const has = (n) => p + n <= b.length;
  if (!has(34)) return "malformed";
  p += 34; // legacy_version, random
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
  if (p === b.length) return "pass"; // no extensions: no SNI (recorded residual, ADR-325)
  if (!has(2)) return "malformed";
  const extLen = b.readUInt16BE(p);
  p += 2;
  if (p + extLen !== b.length) return "malformed";
  let name = null;
  while (p < b.length) {
    if (!has(4)) return "malformed";
    const type = b.readUInt16BE(p);
    const len = b.readUInt16BE(p + 2);
    p += 4;
    if (!has(len)) return "malformed";
    if (type === 0) {
      if (name !== null) return "malformed"; // a second server_name extension
      const d = b.subarray(p, p + len);
      // Exactly one entry: list length, name_type 0 (host_name), name length, name.
      if (d.length < 5 || d.readUInt16BE(0) !== d.length - 2 || d[2] !== 0 || d.readUInt16BE(3) !== d.length - 5) return "malformed";
      name = d.subarray(5).toString("latin1");
    }
    p += len;
  }
  if (name === null) return "pass";
  if (!/^[A-Za-z0-9._-]+$/.test(name)) return "malformed"; // fullwidth, UTF-8, controls, '/', ':', '@' ...
  const n = name.toLowerCase().replace(/\.+$/, "");
  if (n === "") return "malformed";
  return INJECT_HOSTS.has(n) ? "inject" : "pass";
}

/** The held client bytes: "more" until the first ClientHello is whole (across TCP chunks and TLS records), then a verdict. */
function firstFlightVerdict(buf) {
  const hs = [];
  let off = 0;
  for (;;) {
    if (buf.length - off < 5) return "more";
    if (buf[off] !== 0x16) return "malformed"; // a non-handshake record before the ClientHello is whole
    const len = buf.readUInt16BE(off + 3);
    if (len === 0 || len > 16384) return "malformed";
    if (buf.length - off - 5 < len) return "more";
    hs.push(buf.subarray(off + 5, off + 5 + len));
    off += 5 + len;
    const h = Buffer.concat(hs);
    if (h.length < 4) continue;
    if (h[0] !== 0x01) return "malformed"; // not a ClientHello
    const bodyLen = h.readUIntBE(1, 3);
    if (h.length >= 4 + bodyLen) return helloVerdict(h.subarray(4, 4 + bodyLen));
  }
}

/**
 * Holds client-to-gateway bytes until the first record decides (gateway-to-client already flows): a first byte that is not
 * a TLS handshake passes at once; a ClientHello whose SNI names an inject host, a malformed one, or one not whole within
 * 16 KiB / 5 s closes both sides. The 5 s clock starts at the first client byte, so a server-first protocol is untouched.
 */
function inspectFirstFlight(client, gw, rest) {
  const held = [];
  let heldLen = 0;
  let timer = null;
  let done = false;
  const finish = (op) => {
    if (done) return;
    done = true;
    clearTimeout(timer);
    client.off("data", onData);
    client.off("end", onEnd);
    if (op) {
      event(op);
      client.destroy();
      gw.destroy();
      return;
    }
    for (const b of held) gw.write(b);
    client.pipe(gw);
  };
  const onData = (chunk) => {
    held.push(chunk);
    heldLen += chunk.length;
    const buf = held.length === 1 ? chunk : Buffer.concat(held);
    if (buf[0] !== 0x16) return finish(null);
    timer ??= setTimeout(() => finish("sni-incomplete"), SNI_HOLD_MS);
    const v = firstFlightVerdict(buf);
    if (v === "more") {
      if (heldLen > SNI_HOLD_MAX) finish("sni-incomplete");
      return;
    }
    if (v === "malformed") return finish("sni-malformed");
    if (v === "inject") return finish("sni-inject-host");
    finish(null);
  };
  const onEnd = () => {
    if (heldLen === 0) {
      finish(null);
      gw.end();
    } else finish("sni-incomplete");
  };
  client.on("data", onData);
  client.once("end", onEnd);
  if (rest.length) onData(rest);
  client.resume();
}

// --- The routes ----------------------------------------------------------------------------------------------------------

/** Today's gateway leg: the head without any Proxy-Authorization line, ours injected. `inspect` adds the SNI check. */
function toGateway(client, head, rest, inspect) {
  const rewritten = head
    .split("\r\n")
    .filter((l) => !/^proxy-authorization:/i.test(l))
    .join("\r\n");
  const gw = net.connect(GW_PORT, GW_HOST, () => {
    gw.write(rewritten + "\r\n" + INJECT + "\r\n");
    gw.pipe(client);
    if (inspect) return inspectFirstFlight(client, gw, rest);
    if (rest.length) gw.write(rest);
    client.pipe(gw);
    client.resume();
  });
  gw.on("error", () => client.destroy());
  client.on("error", () => gw.destroy());
}

const TUNNEL_CONNECT_MS = 5_000;

/** The inject route: a fresh canonical head to tunnel_listen carrying only the router-only credential (CTO fork B). */
function toInjector(client, host, rest) {
  const armed = chain.armed;
  let connected = false;
  let failed = false;
  const tunnel = net.connect({ host: "127.0.0.1", port: armed.tunnelPort });
  // Any connect error or a connect timeout latches the route dead, and this client gets the dead text too (R21, fork D).
  const fail = () => {
    if (failed || connected) return;
    failed = true;
    clearTimeout(timer);
    tunnel.destroy();
    if (!chain.latched) {
      chain.latched = true;
      event("inject-route-latched");
    }
    client.end(armed.deadReply);
  };
  const timer = setTimeout(fail, TUNNEL_CONNECT_MS);
  tunnel.once("connect", () => {
    if (failed) return;
    connected = true;
    clearTimeout(timer);
    tunnel.write(`CONNECT ${host}:443 HTTP/1.1\r\nHost: ${host}:443\r\nProxy-Authorization: ${armed.routerAuthorization}\r\n\r\n`);
    if (rest.length) tunnel.write(rest);
    tunnel.pipe(client);
    client.pipe(tunnel);
    client.resume();
  });
  // After the tunnel is up an error is not a connect error: it ends this tunnel and latches nothing.
  tunnel.on("error", () => (connected ? client.destroy() : fail()));
  client.on("error", () => tunnel.destroy());
}

/**
 * Chain mode (armed or not): 400/405 for a head that is not `CONNECT <host>:<port>` before the 407 check (F105); then
 *  - the session credential: an inject host (lowercased, one trailing dot stripped) on :443 goes to tunnel_listen once
 *    armed, gets 403 unarmed or on another port, and 503 with the dead text once the route latched; every other host goes
 *    to the gateway as before, with the SNI check;
 *  - the upstream-only credential (armed only): always the gateway, never tunnel_listen (R18); a non-inject target is
 *    SNI-checked too;
 *  - anything else, the router-only credential included, two Proxy-Authorization lines included: 407.
 * There is no route from an inject host with the session credential to the gateway (Guard 7 rows 3, 3f).
 */
function routeChain(client, head, rest) {
  const lines = head.split("\r\n");
  const m = /^([A-Za-z]+) (\S+) HTTP\/1\.[01]$/.exec(lines[0]);
  if (!m) return client.end(reply(400));
  if (m[1] !== "CONNECT") return client.end(reply(405));
  const target = parseTarget(m[2]);
  if (!target) return client.end(reply(400));

  const auth = lines.slice(1).filter((l) => /^proxy-authorization:/i.test(l));
  const basic = auth.length === 1 ? /^proxy-authorization:[ \t]*basic[ \t]+(\S+)[ \t]*$/i.exec(auth[0]) : null;
  const presented = basic ? Buffer.from(basic[1], "base64").toString("latin1") : null;
  let credential = null;
  if (presented !== null && sameSecret(presented, `${WORKSPACE}:${TOKEN}`)) credential = "session";
  else if (presented !== null && chain.armed && sameSecret(presented, chain.armed.upstreamUserinfo)) credential = "upstream";
  if (credential === null) return client.end(reply(407));

  if (target.injectSpelling) return client.end(reply(403));
  if (credential === "upstream") return toGateway(client, head, rest, !target.inject);
  if (!target.inject) return toGateway(client, head, rest, true);
  if (target.port !== 443 || !chain.armed) return client.end(reply(403));
  // The latch is read before any dial (Guard 7 row 3b).
  if (chain.latched) return client.end(chain.armed.deadReply);
  toInjector(client, target.host, rest);
}

const chainConnection = (client) => {
  const chunks = [];
  let bufLen = 0;
  let tail = Buffer.alloc(0);
  const onData = (chunk) => {
    chunks.push(chunk);
    bufLen += chunk.length;
    const win = tail.length ? Buffer.concat([tail, chunk]) : chunk;
    if (win.indexOf(HEADER_END) === -1) {
      if (bufLen > 16 * 1024) { client.destroy(); return; }
      tail = win.length > 3 ? win.subarray(win.length - 3) : win;
      return;
    }
    client.off("data", onData);
    client.pause();
    const buf = Buffer.concat(chunks);
    const end = buf.indexOf(HEADER_END);
    routeChain(client, buf.subarray(0, end).toString("latin1"), buf.subarray(end + HEADER_END.length));
  };
  client.on("data", onData);
  client.on("error", () => {});
};

const server = net.createServer(CHAIN ? chainConnection : legacyConnection);

// ppid watchdog: the dispatcher is our parent; if it dies, so do we.
setInterval(() => {
  try { process.kill(process.ppid, 0); } catch { process.exit(0); }
}, 5000).unref();

server.listen(0, "127.0.0.1", () => {
  const { port } = server.address();
  console.log(`egress-forwarder-listening ${port}`);
});
