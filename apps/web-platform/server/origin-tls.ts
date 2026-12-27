// origin-tls.ts — the Cloudflare-to-origin TLS listener (#10479, epic #10205).
//
// WHY. Cloudflare reached the web hosts over plain HTTP while the zone carried an enabled
// `flexible` rule for app.soleur.ai (apps/web-platform/infra/seo-config-rules.tf); since the ADR-321
// item 13 cleanup (#10479) that adopted rule is `strict`. The Cloudflare `strict` mode needs the
// origin to answer TLS on :443 with a certificate Cloudflare verifies (a Cloudflare Origin CA
// certificate). This module is that listener: a SECOND server inside the
// same Node process, on container port 3443 (published as host :443 by ci-deploy.sh /
// cloud-init.yml), that hands every request and every WebSocket upgrade to the SAME handlers as
// the plain-HTTP server. It is a transport, not a second app: no route, auth or session logic
// lives here, so the two listeners cannot drift apart.
//
// INERT BY DEFAULT. With no ORIGIN_TLS_* material in the environment nothing starts (dev, CI, e2e
// and every host before the certificate is minted). With material that does not validate, nothing
// starts either, the reason is mirrored to Sentry, and the plain-HTTP listener keeps serving: a
// bad certificate must never take the :80 path down (it served every edge request while the app host
// was `flexible`; with the host `strict`, REQUIRED MODE below is what keeps bad material from shipping).
//
// REQUIRED MODE. With ORIGIN_TLS_REQUIRED=1 (an owner write to Doppler `prd`, act 1 of the ADR-321 item 10
// flip order; read at container start, so it applies from the next restart) "inert" is no longer
// allowed: absent or invalid material, a TLS context that cannot be built, or a listener error BEFORE
// the bind completes is reported and then FATAL, so the canary container (same env-file) exits, its
// health gate fails and the old container keeps serving. Without it a deploy with bad material would
// pass the canary and Cloudflare, in `strict`, would answer 525/526 to every user.
// AFTER the bind (ADR-321 decision 6, ruling of 2026-11-08): an unexpected 'close' of the https server
// is also fatal under REQUIRED (the one in-process signal of a dead listener; the container's
// `--restart unless-stopped` then brings it back), while a server 'error' is reported to Sentry at
// most once a minute and the process keeps serving, because Node leaves the listener open after it.
// What this does NOT detect: a dead :443 that raises neither event (docker-proxy or iptables
// failure, a rejected certificate). The Better Stack monitors and the https LB monitor are the
// detectors for those, and recovery is a redeploy.
//
// MATERIAL. ORIGIN_TLS_KEY_B64 and ORIGIN_TLS_CERT_B64 are base64 of the PEM files, delivered
// through Doppler `prd` into the container's env-file. Base64 because the docker env-file format
// is line-oriented (precedent: INNGEST_TLS_CA in infra/inngest-tls.tf). The key is minted
// OUTSIDE Terraform (ADR-320: a key in Tier-A-readable state is not allowed) by the mint script
// named in the plan; this module only reads it. The key and the PEM bodies are never logged and
// never put in an error message or a Sentry extra.
//
// PROOF OF TRANSPORT. Every /health response served through this listener carries
// `x-origin-transport: <negotiated TLS version>`. The plain-HTTP listener never sets it, so a
// probe through Cloudflare that sees the header has proven the Cloudflare-to-origin hop used TLS.
// It proves that Cloudflare ACCEPTED the certificate only when the app host is in `strict` for that
// request (the adopted rule in seo-config-rules.tf, since the ADR-321 item 13 cleanup): under `full`,
// Cloudflare dials TLS without validating the certificate, so the header appears with any certificate.
// The probe's pass/fail text says which it measured.
//
// SCOPE. No client-certificate check (Authenticated Origin Pulls) here: ruled out for this
// change in the plan (knowledge-base/project/plans/archive/20261105-200240-2026-11-05-feat-origin-tls-listener-plan.md).

// Every Sentry report in this file tags `feature: "origin_tls"` as an INLINE literal on purpose: the alert rule
// `sentry_alert.origin_tls_event` (apps/web-platform/infra/sentry/issue-alerts.tf) filters on that tag alone, and
// test/sentry-origin-tls-alert-op-contract.test.ts derives the literal from these call sites. Hoisting it into a constant or
// reporting through another helper hides it from that contract and silently un-pages the events.
import { X509Certificate, createPrivateKey } from "node:crypto";
import { createServer as createHttpsServer, type Server as HttpsServer } from "node:https";
import type { Server as HttpServer, IncomingMessage } from "node:http";
import { connect as tlsConnect, type TLSSocket } from "node:tls";
import { performance } from "node:perf_hooks";
import * as Sentry from "@sentry/nextjs";
import { createChildLogger } from "./logger";
import { reportSilentFallback, warnSilentFallback } from "./observability";
import { formatTlsKexSummary } from "./proxy-tls";
import {
  CLOUDFLARE_ORIGIN_CA_ROOTS,
  claimOriginTlsKexGeneration,
  clearOriginTlsKexCapability,
  setOriginTlsKexCapability,
} from "./origin-tls-kex-state";

const log = createChildLogger("origin-tls");

/** The only hostname Cloudflare asks the origin for. The certificate must cover it. */
export const ORIGIN_TLS_HOSTNAME = "app.soleur.ai";
/** Container-side port. ci-deploy.sh and cloud-init.yml publish it as host :443. */
export const ORIGIN_TLS_DEFAULT_PORT = 3443;
export const ORIGIN_TLS_KEY_ENV = "ORIGIN_TLS_KEY_B64";
export const ORIGIN_TLS_CERT_ENV = "ORIGIN_TLS_CERT_B64";
export const ORIGIN_TRANSPORT_HEADER = "x-origin-transport";
/** A client that connects and never sends a ClientHello must not hold a socket for Node's 120 s. */
export const ORIGIN_TLS_HANDSHAKE_TIMEOUT_MS = 10_000;
/**
 * Idle keep-alive must outlast Cloudflare's reuse of pooled origin connections (~900 s,
 * unverified): Node's 5 s default closes them first and Cloudflare then reuses a dead socket
 * (intermittent 502/520) or re-handshakes constantly. The plain :80 server in index.ts uses the
 * same constant.
 */
export const ORIGIN_TLS_KEEPALIVE_TIMEOUT_MS = 905_000;
/**
 * `1` makes absent/invalid material or a startup listener failure fatal, and an unexpected close of the
 * listener fatal afterwards (an owner Doppler write; see REQUIRED MODE above).
 */
export const ORIGIN_TLS_REQUIRED_ENV = "ORIGIN_TLS_REQUIRED";
/** Below this many days to notAfter the startup line is also a Sentry warning. */
export const ORIGIN_TLS_EXPIRY_WARN_DAYS = 90;

/** process.env, or a plain object in tests (NodeJS.ProcessEnv demands NODE_ENV). */
export type OriginTlsEnv = Readonly<Record<string, string | undefined>>;

export type OriginTlsInvalidReason =
  | "half-configured"
  | "not-base64-pem"
  | "key-unparseable"
  | "cert-unparseable"
  | "key-cert-mismatch"
  | "ca-certificate"
  | "not-yet-valid"
  | "expired"
  | "hostname-mismatch";

export interface OriginCertInfo {
  subject: string;
  issuer: string;
  subjectAltName: string;
  notBefore: string;
  notAfter: string;
  daysLeft: number;
  fingerprint256: string;
}

export type OriginTlsLoad =
  | { status: "absent" }
  | { status: "invalid"; reason: OriginTlsInvalidReason }
  | { status: "ready"; key: string; cert: string; info: OriginCertInfo };

const PEM_CERT_BLOCK = /-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----/g;

/** Every certificate block in a chain must parse; `new X509Certificate` only reads the first. */
function chainParses(pem: string): boolean {
  const blocks = pem.match(PEM_CERT_BLOCK);
  if (!blocks) return false;
  try {
    for (const block of blocks) new X509Certificate(block);
  } catch {
    return false;
  }
  return true;
}

function decodePem(raw: string): string | null {
  const text = Buffer.from(raw.trim(), "base64").toString("utf8").trim();
  return text.startsWith("-----BEGIN ") ? text : null;
}

const oneLine = (s: string): string => s.replace(/\s*\n\s*/g, ", ");

/**
 * Read and validate the origin TLS material. Pure apart from the clock: no I/O, no logging, so the
 * tests can drive every branch. A `ready` result means the key parses, the certificate parses, the
 * pair matches, the certificate is a leaf, inside its validity window and covers
 * {@link ORIGIN_TLS_HOSTNAME}.
 */
export function loadOriginTlsMaterial(
  env: OriginTlsEnv = process.env,
  now: number = Date.now(),
): OriginTlsLoad {
  const rawKey = env[ORIGIN_TLS_KEY_ENV]?.trim();
  const rawCert = env[ORIGIN_TLS_CERT_ENV]?.trim();
  if (!rawKey && !rawCert) return { status: "absent" };
  if (!rawKey || !rawCert) return { status: "invalid", reason: "half-configured" };

  const key = decodePem(rawKey);
  const cert = decodePem(rawCert);
  if (!key || !cert) return { status: "invalid", reason: "not-base64-pem" };

  let privateKey;
  try {
    privateKey = createPrivateKey(key);
  } catch {
    return { status: "invalid", reason: "key-unparseable" };
  }
  let x509: X509Certificate;
  try {
    x509 = new X509Certificate(cert);
  } catch {
    return { status: "invalid", reason: "cert-unparseable" };
  }

  // The leaf must come first (X509Certificate reads the first block); the rest are intermediates.
  if (!chainParses(cert)) return { status: "invalid", reason: "cert-unparseable" };
  if (!x509.checkPrivateKey(privateKey)) return { status: "invalid", reason: "key-cert-mismatch" };
  if (x509.ca) return { status: "invalid", reason: "ca-certificate" };
  const notBefore = new Date(x509.validFrom).getTime();
  const notAfter = new Date(x509.validTo).getTime();
  if (Number.isNaN(notBefore) || Number.isNaN(notAfter)) {
    return { status: "invalid", reason: "cert-unparseable" };
  }
  if (now < notBefore) return { status: "invalid", reason: "not-yet-valid" };
  if (now >= notAfter) return { status: "invalid", reason: "expired" };
  if (!x509.checkHost(ORIGIN_TLS_HOSTNAME)) return { status: "invalid", reason: "hostname-mismatch" };

  return {
    status: "ready",
    key,
    cert,
    info: {
      subject: oneLine(x509.subject),
      issuer: oneLine(x509.issuer),
      subjectAltName: x509.subjectAltName ?? "",
      notBefore: new Date(notBefore).toISOString(),
      notAfter: new Date(notAfter).toISOString(),
      daysLeft: Math.floor((notAfter - now) / 86_400_000),
      fingerprint256: x509.fingerprint256,
    },
  };
}

export interface OriginTlsListener {
  server: HttpsServer;
  /** Stops accepting connections and drops idle ones (called from the SIGTERM path). */
  close(): void;
  /** Drops every connection, including active ones (the forced-exit path). */
  closeAllConnections(): void;
}

const isHealthPath = (url: string | undefined): boolean =>
  url === "/health" || (url?.startsWith("/health?") ?? false);

/** One line per minute at most: a scanner hitting :443 must not become a log flood. */
const TLS_CLIENT_ERROR_LOG_INTERVAL_MS = 60_000;
/** Post-bind server 'error' reports: one a minute, with a suppressed count (same pattern as the client-error log). */
const RUNTIME_ERROR_REPORT_INTERVAL_MS = 60_000;

/** Bound on the one-shot loopback TLS 1.3 capability self-probe (#13769). */
const ORIGIN_TLS_KEX_PROBE_TIMEOUT_MS = 2_000;

/** Bound on the Sentry flush before a REQUIRED-mode exit (the same 2 s as crash-handlers FATAL_FLUSH_MS). */
export const EXIT_FLUSH_MS = 2_000;
/** Hard stop: exit even if the flush neither resolves nor rejects, so a wedged transport cannot keep a dead listener alive. */
const EXIT_HARD_TIMER_MS = EXIT_FLUSH_MS + 250;

/**
 * Builds an exit that first gives the Sentry SDK up to EXIT_FLUSH_MS to send what the report just queued (the SDK sends
 * asynchronously, so a bare process.exit can drop the very event the origin_tls alert rule exists for). It always exits:
 * on resolve, on reject, on a synchronous throw, on a non-promise return, or when the hard timer fires first. Idempotent per
 * returned function, so a second fatal during the flush window neither re-flushes nor exits twice. The pino error line
 * (shipped to Better Stack) is the second sink if the hard timer wins.
 */
export function createExitAfterFlush(
  deps: { flush?: (timeoutMs: number) => unknown; exit?: (code: number) => void } = {},
): (code: number) => void {
  const flush = deps.flush ?? ((ms: number) => Sentry.flush(ms));
  const exit = deps.exit ?? ((code: number) => process.exit(code));
  let exiting = false;
  return (code: number): void => {
    if (exiting) return;
    exiting = true;
    let done = false;
    // `finish` is declared right after `timer` and before the try block, so every path that can call it (timer, flush callbacks, the sync-throw catch) sees both.
    const timer = setTimeout(() => finish(), EXIT_HARD_TIMER_MS);
    const finish = (): void => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      try {
        exit(code);
      } catch {
        // process.exit does not return; an injected exit that throws must not become an unhandled rejection or a crash loop
      }
    };
    try {
      Promise.resolve(flush(EXIT_FLUSH_MS)).then(finish, finish);
    } catch {
      finish();
    }
  };
}

/**
 * Start the origin TLS listener next to `httpServer`, or return null when it must not run (no
 * material, invalid material, or the port could not be bound). Never throws: the plain-HTTP
 * server is the one that must keep serving.
 */
export function startOriginTlsListener(params: {
  httpServer: HttpServer;
  env?: OriginTlsEnv;
  /** 0 asks the OS for a free port (tests). */
  port?: number;
  onListening?: (port: number) => void;
  /** Optional test hook fired synchronously after the loopback TLS probe socket is created. */
  onKexProbeStart?: () => void;
  /** Optional callback fired when the non-fatal loopback TLS 1.3 capability probe settles. */
  onKexProbeDone?: (result: { tlsProtocol: string; kexGroup: string }) => void;
  /** Injected in tests; defaults to a Sentry flush (bounded) then process.exit. Only called in REQUIRED mode. */
  exit?: (code: number) => void;
}): OriginTlsListener | null {
  clearOriginTlsKexCapability(claimOriginTlsKexGeneration());
  const env = params.env ?? process.env;
  const required = env[ORIGIN_TLS_REQUIRED_ENV] === "1";
  // The default exit first stops the plain :80 server accepting (the flush below can take up to 2.25 s, and a dying REQUIRED
  // start must not look healthy to the deploy canary in that window), then flushes Sentry, then exits.
  const flushThenExit = createExitAfterFlush();
  const exit =
    params.exit ??
    ((code: number): void => {
      try {
        params.httpServer.close();
        params.httpServer.closeIdleConnections?.();
      } catch (err) {
        // a server that cannot close must not stop the exit
        log.warn({ err }, "origin-tls: could not close the plain HTTP server before the REQUIRED-mode exit");
      }
      flushThenExit(code);
    });
  const failClosed = (): null => {
    if (required) exit(1);
    return null;
  };
  const loaded = loadOriginTlsMaterial(env);

  if (loaded.status === "absent") {
    if (required) {
      reportSilentFallback(null, {
        feature: "origin_tls",
        op: "load",
        tags: { reason: "absent-but-required" },
        message: "origin-tls: material absent but ORIGIN_TLS_REQUIRED=1",
      });
      return failClosed();
    }
    log.info("origin-tls: no ORIGIN_TLS material configured, origin TLS listener disabled");
    return null;
  }
  if (loaded.status === "invalid") {
    // Error argument is null on purpose: an Error here is mirrored to Sentry by the pino logger
    // first and the tagged capture is then deduplicated away, leaving a `pino-mirror` event with
    // no origin_tls tags. A null error takes the captureMessage path and keeps feature/op/reason.
    reportSilentFallback(null, {
      feature: "origin_tls",
      op: "load",
      tags: { reason: loaded.reason },
      message: `origin-tls: material rejected (${loaded.reason})`,
    });
    return failClosed();
  }

  const port = params.port ?? ORIGIN_TLS_DEFAULT_PORT;
  let httpsServer: HttpsServer;
  try {
    httpsServer = createHttpsServer({
      key: loaded.key,
      cert: loaded.cert,
      minVersion: "TLSv1.2",
      handshakeTimeout: ORIGIN_TLS_HANDSHAKE_TIMEOUT_MS,
    });
  } catch (err) {
    // The TLS secure context is built separately from the validation above and can still throw
    // (a key/cert pair OpenSSL parses but the TLS stack rejects). This runs inside the boot chain
    // that exits on an unhandled rejection, so it must never escape.
    reportSilentFallback(null, {
      feature: "origin_tls",
      op: "create",
      tags: { reason: "tls-context-rejected" },
      message: "origin-tls: TLS context could not be created, listener disabled",
      extra: { errName: err instanceof Error ? err.name : typeof err },
    });
    return failClosed();
  }
  // The secure context is built; the base64 key is not needed again, and every child process the
  // server spawns with `...process.env` (git, cron helpers) would otherwise inherit it. Only the
  // real process environment is scrubbed; a plain-object env (tests) is left alone.
  if (env === process.env) {
    delete process.env[ORIGIN_TLS_KEY_ENV];
    delete process.env[ORIGIN_TLS_CERT_ENV];
  }
  httpsServer.keepAliveTimeout = ORIGIN_TLS_KEEPALIVE_TIMEOUT_MS;

  // The same handlers as the plain-HTTP server, by re-emitting its events: the request handler and
  // the WebSocket upgrade listener (ws-handler.ts) are registered on `httpServer`, and ws accepts
  // any duplex socket, so a TLS socket upgrades like a plain one. Server-level options (timeouts,
  // maxHeaderSize) are per server instance and are NOT shared. This listener sets keepAliveTimeout and
  // leaves headersTimeout and requestTimeout at Node's defaults (60 s / 300 s) on purpose. The plain :80
  // server in index.ts states the same two numbers explicitly through ./http-timeouts (ADR-321 item 12),
  // so both listeners cut a stalled client at the same bound; assigning either property here would risk
  // LOOSENING it for no demonstrated need (an idle keep-alive socket was measured open at 75 s with the
  // default). Any OTHER option later set on the plain server in index.ts must be applied here too, deliberately.
  httpsServer.on("request", (req, res) => {
    if (isHealthPath(req.url)) {
      res.setHeader(ORIGIN_TRANSPORT_HEADER, negotiatedProtocol(req));
    }
    params.httpServer.emit("request", req, res);
  });
  httpsServer.on("upgrade", (req, socket, head) => {
    params.httpServer.emit("upgrade", req, socket, head);
  });

  let lastClientErrorLog = -Infinity;
  const suppressed = new Map<string, number>();
  httpsServer.on("tlsClientError", (err) => {
    const code = (err as NodeJS.ErrnoException).code ?? "unknown";
    const t = performance.now();
    if (t - lastClientErrorLog < TLS_CLIENT_ERROR_LOG_INTERVAL_MS) {
      if (suppressed.size < 8 || suppressed.has(code)) suppressed.set(code, (suppressed.get(code) ?? 0) + 1);
      return;
    }
    lastClientErrorLog = t;
    const dropped = Object.fromEntries(suppressed);
    suppressed.clear();
    log.warn(
      { code, suppressed: dropped },
      "origin-tls: a client failed the TLS handshake (rate-limited to one line per minute)",
    );
  });

  // Phases (ADR-321 decision 6, ruling of 2026-11-08). `listening` is set when the bind completes.
  // BEFORE it, a server 'error' is a startup failure (EADDRINUSE, EACCES): under REQUIRED it is fatal so
  // the candidate container fails its health gate and the old one keeps serving.
  // AFTER it, a server 'error' (an accept failure; Node's net layer emits it from its connection handler
  // and leaves the listener open, and whether libuv surfaces EMFILE there is unverified) is a runtime
  // event: exit(1) would drop every WebSocket on the plain listener for a transient condition, so it is
  // reported (`tags.phase = runtime`) at most once a minute with a suppressed count, and the process
  // continues. The signal that :443 is actually DEAD is the server 'close' event below.
  let listening = false;
  let closing = false; // set by our own close(): an intentional close must not look like a dead listener
  let probeCancelled = false;
  let probeSocket: TLSSocket | null = null;
  let probeTimer: NodeJS.Timeout | null = null;
  // Claim a fresh generation and mark capability "pending" BEFORE httpsServer.listen()
  // so a fast /internal/metrics poll during startup retries instead of breaking on "inactive".
  const probeGen = claimOriginTlsKexGeneration();
  const cancelProbe = (): void => {
    probeCancelled = true;
    clearOriginTlsKexCapability(probeGen);
    if (probeTimer) {
      clearTimeout(probeTimer);
      probeTimer = null;
    }
    if (probeSocket) {
      try {
        probeSocket.destroy();
      } catch {
        /* best-effort */
      }
      probeSocket = null;
    }
  };
  let lastRuntimeErrorReport = -Infinity;
  let suppressedRuntimeErrors = 0;
  httpsServer.on("error", (err) => {
    const reason = (err as NodeJS.ErrnoException).code ?? "unknown";
    if (listening) {
      const t = performance.now();
      if (t - lastRuntimeErrorReport < RUNTIME_ERROR_REPORT_INTERVAL_MS) {
        suppressedRuntimeErrors++;
        return;
      }
      lastRuntimeErrorReport = t;
      const suppressed = suppressedRuntimeErrors;
      suppressedRuntimeErrors = 0;
      reportSilentFallback(null, {
        feature: "origin_tls",
        op: "listen",
        tags: { reason, phase: "runtime" },
        message: "origin-tls: listener error after bind (process continues)",
        extra: { errName: err.name, suppressed },
      });
      return;
    }
    clearOriginTlsKexCapability(probeGen);
    reportSilentFallback(null, {
      feature: "origin_tls",
      op: "listen",
      tags: { reason, phase: "startup" },
      message: "origin-tls: listener error",
      extra: { errName: err.name },
    });
    if (required) exit(1);
  });
  // The https server closing when nobody asked it to is the one in-process sign of a dead :443 listener.
  // Under REQUIRED it is fatal, so `--restart unless-stopped` restarts the container; otherwise it is reported.
  httpsServer.on("close", () => {
    cancelProbe();
    if (closing || !listening) return;
    reportSilentFallback(null, {
      feature: "origin_tls",
      op: "listen",
      tags: { reason: "unexpected-close", phase: "runtime" },
      message: "origin-tls: listener closed unexpectedly",
      extra: { required },
    });
    if (required) exit(1);
  });

  httpsServer.listen(port, () => {
    listening = true;
    const address = httpsServer.address();
    const boundPort = typeof address === "object" && address ? address.port : port;
    // warn, not info: Vector's app_container_warn_filter drops INFO before Better Stack, and this
    // once-per-start line is the positive evidence (per host, by host_name) that the listener bound
    // with this certificate. Precedent: logGitDataHostKeyPinAtStartup.
    // `required` is a boolean (the mode this process started in), never a value from the key or certificate. It is
    // written AFTER the certificate facts because the later key wins in an object spread, so nothing in them can
    // override it. It makes "ORIGIN_TLS_REQUIRED is live on this host" a direct per-host read (PR #12388).
    log.warn(
      { port: boundPort, ...loaded.info, required },
      "origin-tls: listening (Cloudflare strict-mode origin), certificate loaded",
    );
    if (loaded.info.daysLeft < ORIGIN_TLS_EXPIRY_WARN_DAYS) {
      warnSilentFallback(new Error("origin-tls: certificate expires soon"), {
        feature: "origin_tls",
        op: "cert_expiry",
        extra: { notAfter: loaded.info.notAfter, daysLeft: loaded.info.daysLeft },
      });
    }
    params.onListening?.(boundPort);

    // One-shot non-fatal loopback TLS 1.3 capability self-probe (#13769, CTO T2).
    // Node's TLSSocket.getEphemeralKeyInfo() always returns null on server sockets, so we
    // verify local X25519MLKEM768 capability from a loopback client socket with strict
    // certificate verification (`rejectUnauthorized: true`, leaf + bundled Cloudflare Origin
    // CA roots) and leaf `fingerprint256` equality. Bounded, unref'd, and strictly non-fatal
    // (never exits even under ORIGIN_TLS_REQUIRED=1, never reports to Sentry).
    if (probeCancelled || !httpsServer.listening) return;
    let probeSettled = false;
    const settleProbe = (tlsProtocol: string, kexGroup: string): void => {
      if (probeSettled || probeCancelled || !httpsServer.listening) return;
      probeSettled = true;
      if (probeTimer) {
        clearTimeout(probeTimer);
        probeTimer = null;
      }
      setOriginTlsKexCapability(kexGroup, probeGen);
      log.warn(
        { port: boundPort, tlsProtocol, kexGroup, openssl: process.versions.openssl },
        "origin-tls: loopback KEX capability probe",
      );
      params.onKexProbeDone?.({ tlsProtocol, kexGroup });
    };
    try {
      const sock = tlsConnect({
        host: "127.0.0.1",
        port: boundPort,
        servername: ORIGIN_TLS_HOSTNAME,
        minVersion: "TLSv1.3",
        ca: [loaded.cert, ...CLOUDFLARE_ORIGIN_CA_ROOTS],
        rejectUnauthorized: true,
      });
      probeSocket = sock;
      sock.unref();
      probeTimer = setTimeout(() => {
        if (probeSocket === sock) probeSocket = null;
        try {
          sock.destroy();
        } catch {
          /* best-effort */
        }
        settleProbe("unknown", "probe_error");
      }, ORIGIN_TLS_KEX_PROBE_TIMEOUT_MS);
      probeTimer.unref();
      sock.once("secureConnect", () => {
        if (probeSocket === sock) probeSocket = null;
        if (probeSettled || probeCancelled || !httpsServer.listening) {
          try {
            sock.end();
          } catch {
            /* best-effort */
          }
          return;
        }
        const peer = sock.getPeerCertificate();
        if (!peer || peer.fingerprint256 !== loaded.info.fingerprint256) {
          try {
            sock.destroy();
          } catch {
            /* best-effort */
          }
          settleProbe("unknown", "probe_error");
          return;
        }
        const { tlsProtocol, kexGroup } = formatTlsKexSummary(sock);
        // Clean TLS close_notify (never destroy on success) so tlsClientError's 60s window stays unpoisoned.
        sock.end();
        settleProbe(tlsProtocol, kexGroup);
      });
      sock.once("error", () => {
        if (probeSocket === sock) probeSocket = null;
        settleProbe("unknown", "probe_error");
      });
      params.onKexProbeStart?.();
    } catch {
      settleProbe("unknown", "probe_error");
    }
  });

  return {
    server: httpsServer,
    close() {
      closing = true;
      cancelProbe();
      httpsServer.close();
      httpsServer.closeIdleConnections();
    },
    closeAllConnections() {
      cancelProbe();
      httpsServer.closeAllConnections();
    },
  };
}

function negotiatedProtocol(req: IncomingMessage): string {
  return (req.socket as TLSSocket).getProtocol?.() ?? "unknown";
}
