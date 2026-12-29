// proxy-tls.ts — loader for the one-way-TLS material of the host↔host
// session-router proxy (epic #5274 Phase 3 Sub-PR 3.B, ADR-068 amendment
// 2026-07-01). The material itself (a single long-lived self-signed ECDSA server
// cert + key, SANs over every web host's private IP) is minted in
// infra/proxy-tls.tf (Sub-PR 3.A) and delivered to the container env via Doppler
// `prd` as PROXY_TLS_KEY / PROXY_TLS_CERT.
//
// One-way TLS (ADR-068 amendment, DHH/simplicity): the OWNING host runs an
// https/wss server presenting this cert; the PROXYING host (the non-owner an
// inbound session first lands on) dials it as a client pinning the SAME cert as
// its trust anchor (`ca: [cert], rejectUnauthorized: true` — NEVER false, which
// would be MITM-able). No client cert. A single 10-year cert ⇒ no rotation cron;
// this module logs `notAfter` at startup and a Better Stack monitor watches
// expiry (Observability §).

import { X509Certificate } from "node:crypto";
import type { TLSSocket } from "node:tls";
import { inspect } from "node:util";
import { createChildLogger } from "./logger";
import type { HelloVerifyKeys } from "./proxy-hello";
import { reportSilentFallback, warnSilentFallback } from "./observability";

const log = createChildLogger("proxy-tls");

/** Minimum TLS version enforced on all Soleur-to-Soleur internal peer links (:8443, :8445). */
export const INTERNAL_TLS_MIN_VERSION = "TLSv1.3" as const;

export interface TlsKexSummary {
  tlsProtocol: string;
  kexGroup: string;
}

/**
 * Extract negotiated TLS protocol and ephemeral KEX group from a client TLSSocket.
 * Note: Node's `TLSSocket.getEphemeralKeyInfo()` always returns `null` on server
 * sockets; call this on client-side sockets (`upgrade` / `secureConnect`).
 */
export function formatTlsKexSummary(socket: TLSSocket | null | undefined): TlsKexSummary {
  const tlsProtocol = socket?.getProtocol?.() || "unknown";
  const info = socket?.getEphemeralKeyInfo?.();
  const kexGroup =
    info &&
    typeof info === "object" &&
    "name" in info &&
    typeof info.name === "string" &&
    info.name.length > 0
      ? info.name
      : "unknown";
  return { tlsProtocol, kexGroup };
}

export interface TlsKexReporter {
  report(peer: string, socket: TLSSocket | null | undefined): void;
  reset(): void;
}

/**
 * Deduplicated, memory-bounded warn logger for negotiated client-side TLS KEX tuples.
 * Emits at `warn` so Vector's `app_container_warn_filter` ships the line to Better Stack.
 */
export function createTlsKexReporter(
  targetLog: { warn(obj: Record<string, unknown>, msg: string): void },
  event: string,
  maxEntries = 64,
): TlsKexReporter {
  const seen = new Set<string>();
  return {
    report(peer: string, socket: TLSSocket | null | undefined): void {
      if (seen.size >= maxEntries) return;
      const { tlsProtocol, kexGroup } = formatTlsKexSummary(socket);
      const key = `${peer}|${tlsProtocol}|${kexGroup}`;
      if (seen.has(key)) return;
      seen.add(key);
      targetLog.warn({ event, peer, tlsProtocol, kexGroup }, `${event}: negotiated TLS KEX`);
    },
    reset(): void {
      seen.clear();
    },
  };
}

/** TLS server options for the owning host's proxy listener. */
export interface ProxyTlsServerOptions {
  key: string;
  cert: string;
}

// Exactly space, tab, CR, LF (the same four characters normalizeGitDataKey trims).
const PEM_END_WS = /^[ \t\r\n]+|[ \t\r\n]+$/g;

/**
 * Repair a PEM as the container receives it. ci-deploy.sh loads Doppler prd with
 * `doppler secrets download --format docker` + `docker --env-file`, which collapses a
 * multi-line PEM into ONE line holding literal backslash-n pairs; node's
 * `https.createServer` then throws ERR_OSSL_PEM_NO_START_LINE. A value with NO real
 * newline that contains a literal `\n` (or `\r\n`) pair gets each pair expanded to a real
 * newline; a real multi-line value (LF or CRLF) is returned trimmed and otherwise
 * untouched. Same rule as `normalizeGitDataKey`. "" when unset or blank.
 */
function normalizeProxyPem(raw: string | undefined | null): string {
  const trimmed = (raw ?? "").replace(PEM_END_WS, "");
  if (!trimmed.includes("\n") && trimmed.includes("\\n")) {
    return trimmed.replace(/(?:\\r)?\\n/g, "\n").replace(PEM_END_WS, "");
  }
  return trimmed;
}

/**
 * Load the proxy TLS server key + cert from the container env, or `null` when
 * either is absent (dev / single-host before the 3.A material is delivered) — in
 * which case the router serves only local sessions and no https listener starts.
 * Both must be present to stand up the TLS proxy server.
 */
export function loadProxyTlsServerOptions(): ProxyTlsServerOptions | null {
  const key = normalizeProxyPem(process.env.PROXY_TLS_KEY);
  const cert = normalizeProxyPem(process.env.PROXY_TLS_CERT);
  if (!key || !cert) return null;
  return { key, cert };
}

const proxyTlsClientCaWarned = new Set<string>();
let proxyTlsClientCaCache: { rawPrimary: string | undefined; rawAlso: string | undefined; cas: readonly string[] | null } | null = null;

/** Test seam: clears the once-per-process Sentry/warn latch and cache for `loadProxyTlsClientCa`. */
export function __resetProxyTlsClientCaWarnForTests(): void {
  proxyTlsClientCaWarned.clear();
  proxyTlsClientCaCache = null;
}

function emitProxyTlsClientCaOnce(
  level: "error" | "warn",
  op: string,
  message: string,
): void {
  if (proxyTlsClientCaWarned.has(op)) return;
  proxyTlsClientCaWarned.add(op);
  if (level === "error") {
    reportSilentFallback(null, { feature: "control_plane_route", op, message });
  } else {
    warnSilentFallback(null, { feature: "control_plane_route", op, message });
  }
}

function readDerTlv(
  buf: Buffer,
  off: number,
  limit = buf.length,
): { tag: number; start: number; end: number } | null {
  if (off < 0 || off >= limit || limit > buf.length) return null;
  const tag = buf[off];
  let pos = off + 1;
  if (pos >= limit) return null;
  let len = buf[pos++];
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n === 0 || n > 4 || n > limit - pos) return null;
    len = 0;
    for (let i = 0; i < n; i++) len = len * 256 + buf[pos++];
  }
  if (len > limit - pos) return null;
  return { tag, start: pos, end: pos + len };
}

/**
 * Inspect X.509v3 DER extensions (`[3]`) directly: require positive `basicConstraints`
 * (`2.5.29.19`) with `CA:FALSE` and reject `keyUsage` (`2.5.29.15`) bit 5 (`keyCertSign`).
 * Closes the Node/OpenSSL gap where an extensionless v3 cert with `keyUsage=keyCertSign`
 * reports `x509.ca === false` yet acts as an issuing CA in `tls.connect({ ca })`.
 */
function hasPositiveCaFalseAndNoKeyCertSign(raw: Buffer): boolean {
  const cert = readDerTlv(raw, 0, raw.length);
  if (!cert || cert.tag !== 0x30) return false;
  const tbs = readDerTlv(raw, cert.start, cert.end);
  if (!tbs || tbs.tag !== 0x30) return false;
  let hasCaFalse = false;
  let pos = tbs.start;
  while (pos < tbs.end) {
    const field = readDerTlv(raw, pos, tbs.end);
    if (!field) return false;
    pos = field.end;
    if (field.tag !== 0xa3) continue;
    const extsSeq = readDerTlv(raw, field.start, field.end);
    if (!extsSeq || extsSeq.tag !== 0x30 || extsSeq.end !== field.end) return false;
    let ep = extsSeq.start;
    while (ep < extsSeq.end) {
      const ext = readDerTlv(raw, ep, extsSeq.end);
      if (!ext || ext.tag !== 0x30) return false;
      ep = ext.end;
      const oid = readDerTlv(raw, ext.start, ext.end);
      if (!oid || oid.tag !== 0x06) return false;
      let next = readDerTlv(raw, oid.end, ext.end);
      if (!next) return false;
      if (next.tag === 0x01) next = readDerTlv(raw, next.end, ext.end);
      if (!next || next.tag !== 0x04 || next.end !== ext.end) return false;
      const oidLen = oid.end - oid.start;
      if (oidLen === 3 && raw[oid.start] === 0x55 && raw[oid.start + 1] === 0x1d) {
        const arc = raw[oid.start + 2];
        if (arc === 0x13) {
          const bcSeq = readDerTlv(raw, next.start, next.end);
          if (!bcSeq || bcSeq.tag !== 0x30 || bcSeq.end !== next.end) return false;
          if (bcSeq.start === bcSeq.end) {
            hasCaFalse = true;
          } else {
            const first = readDerTlv(raw, bcSeq.start, bcSeq.end);
            if (!first || first.end !== bcSeq.end) return false;
            if (first.tag === 0x01 && first.end - first.start === 1 && raw[first.start] === 0x00) {
              hasCaFalse = true;
            } else {
              return false;
            }
          }
        } else if (arc === 0x0f) {
          const ku = readDerTlv(raw, next.start, next.end);
          if (!ku || ku.tag !== 0x03 || ku.end !== next.end) return false;
          const blen = ku.end - ku.start;
          if (blen < 1) return false;
          const unused = raw[ku.start];
          if (unused > 7) return false;
          if (blen >= 2) {
            const b0 = raw[ku.start + 1];
            if ((blen > 2 || unused <= 2) && (b0 & 0x04) !== 0) return false;
          }
        }
      }
    }
  }
  return hasCaFalse;
}

function canonicalizeSubjectDn(subject: string): string {
  return subject.trim().replace(/\s+/g, " ").toLowerCase();
}

interface ParsedOverlapCert {
  canonical: string;
  fingerprint256: string;
  subjectNorm: string;
}

function parseSingleNonCaCertPem(pem: string): ParsedOverlapCert | null {
  const certCount = pem.match(/-----BEGIN CERTIFICATE-----/g)?.length ?? 0;
  const anyBeginCount = pem.match(/-----BEGIN /g)?.length ?? 0;
  if (certCount !== 1 || anyBeginCount !== 1 || pem.includes("PRIVATE KEY")) {
    return null;
  }
  try {
    const x509 = new X509Certificate(pem);
    if (x509.ca) return null;
    if (!hasPositiveCaFalseAndNoKeyCertSign(x509.raw)) return null;
    return {
      canonical: x509.toString().trim(),
      fingerprint256: x509.fingerprint256,
      subjectNorm: canonicalizeSubjectDn(x509.subject),
    };
  } catch {
    return null;
  }
}

/**
 * Load the pinned trust anchor(s) for the PROXYING client (`PROXY_TLS_CERT`, plus
 * optional zero-downtime rotation overlap `PROXY_TLS_CA_ACCEPT_ALSO`).
 *
 * Returns a fresh mutable `string[]` or `null` when primary `PROXY_TLS_CERT` is
 * absent — the caller must then treat a remote owner as unreachable rather than
 * dialling with verification disabled (never `rejectUnauthorized: false`).
 *
 * `PROXY_TLS_CA_ACCEPT_ALSO` is validated as a single non-CA X.509 certificate
 * (positive `CA:FALSE`, no `keyCertSign`, distinct Subject DN when distinct from
 * primary to prevent OpenSSL `X509_STORE` `DEPTH_ZERO_SELF_SIGNED_CERT` collisions)
 * and re-emitted canonically via `X509Certificate.toString()`; invalid values are
 * dropped fail-safe while keeping primary trust intact and mirroring once per
 * process to Sentry. Results are cached per `(PROXY_TLS_CERT, PROXY_TLS_CA_ACCEPT_ALSO)`.
 */
export function loadProxyTlsClientCa(): string[] | null {
  const rawPrimaryEnv = process.env.PROXY_TLS_CERT;
  const rawAlsoEnv = process.env.PROXY_TLS_CA_ACCEPT_ALSO;
  if (
    proxyTlsClientCaCache &&
    proxyTlsClientCaCache.rawPrimary === rawPrimaryEnv &&
    proxyTlsClientCaCache.rawAlso === rawAlsoEnv
  ) {
    return proxyTlsClientCaCache.cas ? [...proxyTlsClientCaCache.cas] : null;
  }

  const primary = normalizeProxyPem(rawPrimaryEnv);
  if (!primary) {
    proxyTlsClientCaCache = { rawPrimary: rawPrimaryEnv, rawAlso: rawAlsoEnv, cas: null };
    return null;
  }

  const cas: string[] = [primary];
  const rawAlso = normalizeProxyPem(rawAlsoEnv);
  if (rawAlso) {
    const parsedAlso = parseSingleNonCaCertPem(rawAlso);
    if (!parsedAlso) {
      emitProxyTlsClientCaOnce(
        "error",
        "loadProxyTlsClientCa.accept-also-ignored",
        "PROXY_TLS_CA_ACCEPT_ALSO is set but invalid — ignored",
      );
      proxyTlsClientCaCache = { rawPrimary: rawPrimaryEnv, rawAlso: rawAlsoEnv, cas };
      return [...cas];
    }
    let equalsPrimary = parsedAlso.canonical === primary;
    let sameSubjectDistinctCert = false;
    if (!equalsPrimary) {
      try {
        const primaryX509 = new X509Certificate(primary);
        equalsPrimary = primaryX509.fingerprint256 === parsedAlso.fingerprint256;
        if (!equalsPrimary && canonicalizeSubjectDn(primaryX509.subject) === parsedAlso.subjectNorm) {
          sameSubjectDistinctCert = true;
        }
      } catch {
        // primary may be a non-X509 test fixture; fall back to string equality above
      }
    }
    if (sameSubjectDistinctCert) {
      emitProxyTlsClientCaOnce(
        "error",
        "loadProxyTlsClientCa.accept-also-ignored",
        "PROXY_TLS_CA_ACCEPT_ALSO shares Subject DN with distinct PROXY_TLS_CERT (X509_STORE collision) — ignored",
      );
      proxyTlsClientCaCache = { rawPrimary: rawPrimaryEnv, rawAlso: rawAlsoEnv, cas };
      return [...cas];
    }
    if (equalsPrimary) {
      emitProxyTlsClientCaOnce(
        "warn",
        "loadProxyTlsClientCa.accept-also-equals-primary",
        "PROXY_TLS_CA_ACCEPT_ALSO equals PROXY_TLS_CERT — kept, but it adds no second trust anchor",
      );
    } else {
      emitProxyTlsClientCaOnce(
        "warn",
        "loadProxyTlsClientCa.accept-also-active",
        "PROXY_TLS_CA_ACCEPT_ALSO is set — proxy clients also trust a second CA (expected only during a rotation)",
      );
    }
    cas.push(parsedAlso.canonical);
  }
  proxyTlsClientCaCache = { rawPrimary: rawPrimaryEnv, rawAlso: rawAlsoEnv, cas };
  return [...cas];
}

const HELLO_KEY_RE = /^[0-9a-f]{64}$/;

/**
 * The relay hello keys this process loaded. `current` signs and verifies; `acceptAlso` (PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO)
 * is verify-only (ADR-323 Decision 9). The object is frozen and redacting: `JSON.stringify` and `util.inspect` (default
 * options, `showHidden`, or `customInspect: false`) print no key, and both slots are non-enumerable, so a copy of the set
 * (spread, Object.assign, structuredClone) carries no key. Not covered: `util.inspect` with BOTH `showHidden: true` and
 * `customInspect: false` prints the bytes, and no in-process code can prevent that. A Buffer read out of the set
 * (`keys.current`) is a raw key: never log it.
 */
export type ProxyHelloKeys = Omit<HelloVerifyKeys, "current"> & { readonly current: Buffer | null };

const KEYS_PLACEHOLDER = "[proxy-hello-keys]";

function redactingKeySet(current: Buffer | null, acceptAlso: Buffer | null): ProxyHelloKeys {
  // Every property is non-enumerable: `keys.current` reads work, while a spread, Object.assign, Object.entries,
  // structuredClone or util.inspect({customInspect: false}) copy or print no key. The inspect.custom hook covers
  // util.inspect({showHidden: true}); showHidden together with customInspect: false bypasses both and prints the bytes.
  const set = Object.defineProperties({} as ProxyHelloKeys, {
    current: { value: current },
    acceptAlso: { value: acceptAlso },
    toJSON: { value: () => KEYS_PLACEHOLDER },
    [inspect.custom]: { value: () => KEYS_PLACEHOLDER },
  });
  return Object.freeze(set);
}

let helloKeys: ProxyHelloKeys | null = null;

/**
 * The relay hello keys, each a 32-byte Buffer or `null` unless its env value is exactly 64 lowercase hex characters
 * (the shape `random_bytes.proxy_hello_hmac` hex-encodes).
 *
 * Both variables are read ONCE, cached in module memory, and BOTH are DELETED from `process.env` on the first call,
 * whatever their values (CTO ruling, 2026-11-09, review of #12462; the precedent is `origin-tls.ts`): every child
 * process the server spawns with the default or a spread environment would otherwise inherit them. Call it at server
 * boot, before any child process can be spawned (index.ts does); a later caller just gets the cached value.
 * `/proc/<pid>/environ` keeps the original block either way (ADR-323 residual). The key is distinct from the TLS key
 * by construction: a leaked TLS key must not forge hellos. Any key change is a restart.
 *
 * The accept-only slot (absent by default, so it ships dark):
 * - unset or empty: `null`, silently;
 * - set but not 64 lowercase hex: `null`, plus one `loadProxyHelloKeys.accept-also-ignored` event, whether or not
 *   `current` is loaded;
 * - byte-equal to `current`: kept (accepting one key twice is harmless), plus one warn-level
 *   `loadProxyHelloKeys.accept-also-equals-current` event; `relay_hello_key_fp` then shows equal values;
 * - well-formed and distinct: kept, plus one warn-level `loadProxyHelloKeys.accept-also-active` event (a planted slot
 *   must not be silent);
 * - well-formed while `current` is null: no extra event (the listener refuses to start and reports no-hello-key).
 * Every event text is a constant: no value, length or prefix. Each fires once per process (cached).
 */
export function loadProxyHelloKeys(): ProxyHelloKeys {
  if (helloKeys === null) {
    const rawCurrent = process.env.PROXY_HELLO_HMAC_KEY;
    const rawAlso = process.env.PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO;
    delete process.env.PROXY_HELLO_HMAC_KEY;
    delete process.env.PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO;
    const current = rawCurrent !== undefined && HELLO_KEY_RE.test(rawCurrent) ? Buffer.from(rawCurrent, "hex") : null;
    let acceptAlso: Buffer | null = null;
    if (rawAlso !== undefined && rawAlso !== "") {
      if (!HELLO_KEY_RE.test(rawAlso)) {
        reportSilentFallback(null, {
          feature: "control_plane_route",
          op: "loadProxyHelloKeys.accept-also-ignored",
          message: "PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO is set but malformed — ignored",
        });
      } else {
        acceptAlso = Buffer.from(rawAlso, "hex");
        if (current !== null && acceptAlso.equals(current)) {
          warnSilentFallback(null, {
            feature: "control_plane_route",
            op: "loadProxyHelloKeys.accept-also-equals-current",
            message: "PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO equals the current hello key — kept, but it adds no second key",
          });
        } else if (current !== null) {
          warnSilentFallback(null, {
            feature: "control_plane_route",
            op: "loadProxyHelloKeys.accept-also-active",
            message: "PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO is set — the relay also accepts a second hello key (expected only during a rotation)",
          });
        }
      }
    }
    helloKeys = redactingKeySet(current, acceptAlso);
  }
  return helloKeys;
}

/** Test seam: the cache is module state. */
export function __resetProxyHelloKeyForTests(): void {
  helloKeys = null;
}

/**
 * Parse a PEM cert's `notAfter` expiry, or `null` when the PEM is
 * absent/unparseable. Pure helper exported for unit tests and tooling.
 */
export function getProxyCertNotAfter(certPem: string): Date | null {
  try {
    const parsed = new Date(new X509Certificate(certPem).validTo);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  } catch {
    return null;
  }
}

/**
 * Startup observability for the long-lived proxy cert(s): validates the client CA
 * overlap via `loadProxyTlsClientCa()` (so idle hosts emit Sentry
 * `loadProxyTlsClientCa.accept-also-*` telemetry at boot before PR 2) and inspects
 * `PROXY_TLS_CERT` (`slot: "primary"`) and, when set, `PROXY_TLS_CA_ACCEPT_ALSO`
 * (`slot: "accept_also"`) independently. Emits once-per-boot
 * `log.warn(..., "proxy-tls: cert loaded")` ONLY for slots accepted into the active
 * trust store (surviving `app_container_warn_filter` for no-SSH Better Stack
 * convergence checks), and mirrors expired/unparseable slots to Sentry with
 * `err=null` (#8629 tag retention) and pairwise-distinct static messages.
 */
export function logProxyCertExpiryAtStartup(): void {
  const activeCas = loadProxyTlsClientCa();
  if (!activeCas) {
    log.info(
      "proxy-tls: no PROXY_TLS_CERT configured — host↔host proxy TLS disabled (single-host/dev)",
    );
    return;
  }

  const now = Date.now();
  const primary = activeCas[0];
  const rawAlso = normalizeProxyPem(process.env.PROXY_TLS_CA_ACCEPT_ALSO);
  const activeAlso = activeCas.length > 1 ? activeCas[1] : null;

  const slots: Array<{ slot: "primary" | "accept_also"; pem: string; accepted: boolean }> = [
    { slot: "primary", pem: primary, accepted: true },
  ];
  if (rawAlso) {
    slots.push({
      slot: "accept_also",
      pem: activeAlso ?? rawAlso,
      accepted: activeAlso !== null,
    });
  }

  for (const { slot, pem, accepted } of slots) {
    let x509: X509Certificate;
    let notAfter: Date;
    try {
      x509 = new X509Certificate(pem);
      notAfter = new Date(x509.validTo);
      if (Number.isNaN(notAfter.getTime())) {
        throw new Error("invalid notAfter");
      }
    } catch {
      reportSilentFallback(null, {
        feature: "control_plane_route",
        op: "proxy_cert_expiry",
        message:
          slot === "primary"
            ? "PROXY_TLS_CERT present but unparseable — cannot determine expiry"
            : "PROXY_TLS_CA_ACCEPT_ALSO present but unparseable — cannot determine expiry",
        extra: { slot },
      });
      continue;
    }

    if (!accepted) {
      continue;
    }

    if (notAfter.getTime() <= now) {
      reportSilentFallback(null, {
        feature: "control_plane_route",
        op: "proxy_cert_expiry",
        message:
          slot === "primary"
            ? "proxy-tls primary cert is EXPIRED"
            : "proxy-tls accept-also cert is EXPIRED",
        extra: { slot, notAfter: notAfter.toISOString() },
      });
      continue;
    }

    const daysLeft = Math.floor((notAfter.getTime() - now) / 86_400_000);
    log.warn(
      {
        slot,
        notAfter: notAfter.toISOString(),
        daysLeft,
        fingerprint256: x509.fingerprint256,
      },
      "proxy-tls: cert loaded",
    );
  }
}
