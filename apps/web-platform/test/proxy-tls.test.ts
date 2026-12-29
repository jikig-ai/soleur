/**
 * Unit tests — proxy-tls.ts loader (epic #5274 Phase 3 Sub-PR 3.B).
 *
 * Loads the one-way-TLS material (PROXY_TLS_KEY / PROXY_TLS_CERT, minted in 3.A)
 * for the host↔host session-router proxy; returns null when unconfigured
 * (single-host/dev). The cert below is a SYNTHESIZED throwaway self-signed ECDSA
 * cert (cq-test-fixtures-synthesized-only) — public material, no private key.
 */

import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:https";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { connect as tlsConnect, createServer as createTlsServer } from "node:tls";
import { inspect } from "node:util";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, test, vi } from "vitest";

import { REDACT_PATHS, SENSITIVE_LOWER } from "@/server/sensitive-keys";

// Named Sentry-mirror & logger spies: degraded states and startup cert-loaded logs are asserted directly.
const { mockReportSilentFallback, mockWarnSilentFallback, mockLogInfo, mockLogWarn } = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
  mockWarnSilentFallback: vi.fn(),
  mockLogInfo: vi.fn(),
  mockLogWarn: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
  warnSilentFallback: mockWarnSilentFallback,
  infoSilentFallback: vi.fn(),
}));
vi.mock("@/server/logger", () => ({
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: mockLogWarn,
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

import {
  INTERNAL_TLS_MIN_VERSION,
  formatTlsKexSummary,
  createTlsKexReporter,
  loadProxyTlsServerOptions,
  loadProxyTlsClientCa,
  getProxyCertNotAfter,
  logProxyCertExpiryAtStartup,
  __resetProxyHelloKeyForTests,
  __resetProxyTlsClientCaWarnForTests,
  loadProxyHelloKeys,
} from "@/server/proxy-tls";

// Synthesized self-signed P-256 cert, CN=soleur-web-proxy, notAfter Jun 2036.
const TEST_CERT = `-----BEGIN CERTIFICATE-----
MIIBrDCCAVOgAwIBAgIUTruQnb9gm6qqXndCo2rSOq3ScmQwCgYIKoZIzj0EAwIw
LDEZMBcGA1UEAwwQc29sZXVyLXdlYi1wcm94eTEPMA0GA1UECgwGU29sZXVyMB4X
DTI2MDcwMTE5MjMzOVoXDTM2MDYyODE5MjMzOVowLDEZMBcGA1UEAwwQc29sZXVy
LXdlYi1wcm94eTEPMA0GA1UECgwGU29sZXVyMFkwEwYHKoZIzj0CAQYIKoZIzj0D
AQcDQgAE47aUnEcuKhaKqyFlFgdetHJ1U8AT1JYXsYcCtotkLZodL05Sml/Ewv2i
RSIZ84QHnoIYXFY0vXJLXQ8tLbksVKNTMFEwHQYDVR0OBBYEFI5IeDP7zeD/dYyI
N6ikEpf23D9bMB8GA1UdIwQYMBaAFI5IeDP7zeD/dYyIN6ikEpf23D9bMA8GA1Ud
EwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDRwAwRAIgUw+ggkQXv+x1f0/iUu5x/t2W
SW3Wihcy13CkMVOOTUMCIHdOOGDrqabG+BUHWDgONBxcha9uDsstU1h3X/Mg8wv1
-----END CERTIFICATE-----`;

beforeEach(() => {
  vi.unstubAllEnvs();
  vi.stubEnv("PROXY_TLS_KEY", "");
  vi.stubEnv("PROXY_TLS_CERT", "");
  vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", "");
  __resetProxyTlsClientCaWarnForTests();
  mockReportSilentFallback.mockClear();
  mockWarnSilentFallback.mockClear();
  mockLogInfo.mockClear();
  mockLogWarn.mockClear();
});
afterEach(() => vi.unstubAllEnvs());

describe("loadProxyTlsServerOptions", () => {
  test("returns {key,cert} when both env vars are present", () => {
    vi.stubEnv("PROXY_TLS_KEY", "KEYPEM");
    vi.stubEnv("PROXY_TLS_CERT", TEST_CERT);
    expect(loadProxyTlsServerOptions()).toEqual({ key: "KEYPEM", cert: TEST_CERT });
  });

  test("returns null when the key is absent (single-host/dev — no TLS listener)", () => {
    vi.stubEnv("PROXY_TLS_CERT", TEST_CERT);
    expect(loadProxyTlsServerOptions()).toBeNull();
  });

  test("returns null when the cert is absent", () => {
    vi.stubEnv("PROXY_TLS_KEY", "KEYPEM");
    expect(loadProxyTlsServerOptions()).toBeNull();
  });
});

describe("loadProxyTlsClientCa (pinned trust anchor, never rejectUnauthorized:false)", () => {
  test("returns [cert] when present", () => {
    vi.stubEnv("PROXY_TLS_CERT", TEST_CERT);
    expect(loadProxyTlsClientCa()).toEqual([TEST_CERT]);
  });

  test("returns null when absent (caller must treat remote owner as unreachable)", () => {
    expect(loadProxyTlsClientCa()).toBeNull();
  });
});

describe("getProxyCertNotAfter", () => {
  test("parses the notAfter of a valid cert", () => {
    const notAfter = getProxyCertNotAfter(TEST_CERT);
    expect(notAfter).toBeInstanceOf(Date);
    expect(notAfter!.getUTCFullYear()).toBe(2036);
    expect(notAfter!.getTime()).toBeGreaterThan(Date.now()); // long-lived, not expired
  });

  test("returns null on unparseable PEM", () => {
    expect(getProxyCertNotAfter("not-a-cert")).toBeNull();
    expect(getProxyCertNotAfter("")).toBeNull();
  });
});

// ci-deploy.sh loads Doppler prd with `doppler secrets download --format docker` + `docker
// --env-file`: a multi-line PEM arrives as ONE line of literal backslash-n pairs, and
// https.createServer throws ERR_OSSL_PEM_NO_START_LINE on it. The loaders repair it.
describe("collapsed (docker env-file) PEM is normalised on load", () => {
  let dir: string;
  let KEY: string;
  let CERT: string;
  const collapse = (pem: string) => pem.trim().replace(/\r?\n/g, "\\n");

  beforeAll(() => {
    dir = mkdtempSync(join(tmpdir(), "proxy-tls-pem-"));
    execFileSync(
      "openssl",
      ["req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
       "-keyout", join(dir, "k.pem"), "-out", join(dir, "c.pem"), "-days", "1", "-subj", "/CN=pem-load-test"],
      { stdio: "ignore" },
    );
    KEY = readFileSync(join(dir, "k.pem"), "utf8").trim();
    CERT = readFileSync(join(dir, "c.pem"), "utf8").trim();
  });
  afterAll(() => rmSync(dir, { recursive: true, force: true }));

  test("the collapsed form really is what node cannot load (the measured failure)", () => {
    expect(collapse(KEY)).not.toContain("\n");
    expect(() => createServer({ key: collapse(KEY), cert: collapse(CERT) })).toThrow();
  });

  test("collapsed key + cert load as real multi-line PEM and a real https server accepts them", () => {
    vi.stubEnv("PROXY_TLS_KEY", collapse(KEY));
    vi.stubEnv("PROXY_TLS_CERT", collapse(CERT));
    const opts = loadProxyTlsServerOptions();
    expect(opts).toEqual({ key: KEY, cert: CERT });
    expect(() => createServer(opts!)).not.toThrow();
  });

  test("collapsed client CA loads normalised, and getProxyCertNotAfter sees the normalised form", () => {
    vi.stubEnv("PROXY_TLS_CERT", collapse(CERT));
    const ca = loadProxyTlsClientCa();
    expect(ca).toEqual([CERT]);
    expect(getProxyCertNotAfter(ca![0])).toBeInstanceOf(Date);
  });

  test("a trailing literal backslash-n (docker format artefact) is trimmed away", () => {
    vi.stubEnv("PROXY_TLS_CERT", `${collapse(CERT)}\\n`);
    expect(loadProxyTlsClientCa()).toEqual([CERT]);
  });

  test("literal CRLF pairs collapse to the same PEM as LF pairs", () => {
    vi.stubEnv("PROXY_TLS_CERT", CERT.replace(/\n/g, "\\r\\n"));
    expect(loadProxyTlsClientCa()).toEqual([CERT]);
  });

  test("a real multi-line PEM is untouched (inner text never rewritten)", () => {
    vi.stubEnv("PROXY_TLS_KEY", KEY);
    vi.stubEnv("PROXY_TLS_CERT", `${CERT}\n`);
    expect(loadProxyTlsServerOptions()).toEqual({ key: KEY, cert: CERT });
    const withBackslashN = `${CERT.split("\n")[0]}\nliteral\\ntext\n${CERT.split("\n").slice(1).join("\n")}`;
    vi.stubEnv("PROXY_TLS_CERT", withBackslashN);
    expect(loadProxyTlsClientCa()).toEqual([withBackslashN]);
  });

  test("a real multi-line CRLF PEM is accepted by node and left as-is", () => {
    const crlfKey = KEY.replace(/\n/g, "\r\n");
    const crlfCert = CERT.replace(/\n/g, "\r\n");
    vi.stubEnv("PROXY_TLS_KEY", crlfKey);
    vi.stubEnv("PROXY_TLS_CERT", crlfCert);
    const opts = loadProxyTlsServerOptions();
    expect(opts).toEqual({ key: crlfKey, cert: crlfCert });
    expect(() => createServer(opts!)).not.toThrow();
  });
});

describe("PROXY_TLS_KEY is a sensitive key; the public cert is not", () => {
  test("listed for pino/Sentry redaction", () => {
    expect(SENSITIVE_LOWER.has("proxy_tls_key")).toBe(true);
    expect(SENSITIVE_LOWER.has("proxy_tls_cert")).toBe(false);
    expect(REDACT_PATHS).toContain("PROXY_TLS_KEY");
  });
});

describe("loadProxyHelloKeys().current (#12289): a 32-byte Buffer only for exactly 64 lowercase hex, read once, then deleted from the env", () => {
  const VALID = "0123456789abcdef".repeat(4);
  beforeEach(() => __resetProxyHelloKeyForTests());

  test("valid key: a 32-byte Buffer holding the decoded bytes", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", VALID);
    const key = loadProxyHelloKeys().current;
    expect(key).toBeInstanceOf(Buffer);
    expect(key).toHaveLength(32);
    expect(key?.toString("hex")).toBe(VALID);
  });

  test("a different random valid key per run is accepted", () => {
    const k = Array.from({ length: 64 }, () => "0123456789abcdef"[Math.floor(Math.random() * 16)]).join("");
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", k);
    expect(loadProxyHelloKeys().current?.toString("hex")).toBe(k);
  });

  test("unset and empty read as null", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", "");
    expect(loadProxyHelloKeys().current).toBeNull();
  });

  test.each([
    ["63 chars", VALID.slice(1)],
    ["65 chars", VALID + "a"],
    ["uppercase", VALID.toUpperCase()],
    ["leading space", " " + VALID],
    ["trailing newline", VALID + "\n"],
    ["non-hex char", VALID.slice(0, 63) + "g"],
    ["0x prefix", "0x" + VALID.slice(2)],
  ])("%s reads as null", (_n, v) => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", v);
    expect(loadProxyHelloKeys().current).toBeNull();
  });

  test("the first read DELETES the variable from process.env (children spawned later cannot inherit it)", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", VALID);
    expect(process.env.PROXY_HELLO_HMAC_KEY).toBe(VALID);
    loadProxyHelloKeys();
    expect("PROXY_HELLO_HMAC_KEY" in process.env).toBe(false);
  });

  test("an invalid value is deleted too, and the verdict is cached", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", "not-a-key");
    expect(loadProxyHelloKeys().current).toBeNull();
    expect("PROXY_HELLO_HMAC_KEY" in process.env).toBe(false);
  });

  test("cached: a later env change is not re-read; the reset seam reloads", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", VALID);
    const first = loadProxyHelloKeys().current;
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", "f".repeat(64));
    expect(loadProxyHelloKeys().current?.toString("hex")).toBe(first?.toString("hex"));
    __resetProxyHelloKeyForTests();
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", "f".repeat(64));
    expect(loadProxyHelloKeys().current?.toString("hex")).toBe("f".repeat(64));
  });
});

// #8211, ADR-323 Decision 9 (2026-11-10 amendment) — the accept-only slot PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO. Verify-only, never signed
// with, absent by default. Each loader state is asserted with its exact Sentry events (named spies), and every event
// payload is scanned for the fixture keys' hex and base64 forms. Keys are synthesized per run.
describe("loadProxyHelloKeys: the accept-only slot (#8211)", () => {
  const CURRENT_HEX = randomBytes(32).toString("hex");
  const ALSO_HEX = randomBytes(32).toString("hex");
  const SLOT = "PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO";
  const MALFORMED_MESSAGE = "PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO is set but malformed — ignored";
  const ops = () => [
    ...mockReportSilentFallback.mock.calls.map((c) => ({ level: "error", err: c[0], op: c[1]?.op as string, opts: c[1] })),
    ...mockWarnSilentFallback.mock.calls.map((c) => ({ level: "warn", err: c[0], op: c[1]?.op as string, opts: c[1] })),
  ];
  const assertNoKeyMaterial = () => {
    const blob = JSON.stringify([mockReportSilentFallback.mock.calls, mockWarnSilentFallback.mock.calls]);
    for (const hex of [CURRENT_HEX, ALSO_HEX]) {
      expect(blob).not.toContain(hex);
      expect(blob).not.toContain(hex.slice(0, 8));
      expect(blob).not.toContain(Buffer.from(hex, "hex").toString("base64"));
    }
  };

  beforeEach(() => {
    __resetProxyHelloKeyForTests();
    mockReportSilentFallback.mockClear();
    mockWarnSilentFallback.mockClear();
  });

  test("fixture distinctness: the current and accept-also fixture keys differ (else every two-key row is vacuous)", () => {
    expect(CURRENT_HEX).not.toBe(ALSO_HEX);
  });

  test("slot unset (the default): acceptAlso is null and 0 events", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    const keys = loadProxyHelloKeys();
    expect(keys.current?.toString("hex")).toBe(CURRENT_HEX);
    expect(keys.acceptAlso).toBeNull();
    expect(ops()).toEqual([]);
  });

  test("slot empty: acceptAlso is null and 0 events", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    vi.stubEnv(SLOT, "");
    expect(loadProxyHelloKeys().acceptAlso).toBeNull();
    expect(ops()).toEqual([]);
  });

  test.each([
    ["63 chars", () => ALSO_HEX.slice(1)],
    ["65 chars", () => ALSO_HEX + "a"],
    ["uppercase", () => ALSO_HEX.toUpperCase()],
    ["trailing newline", () => ALSO_HEX + "\n"],
    ["non-hex char", () => ALSO_HEX.slice(0, 63) + "g"],
  ])("slot malformed (%s): acceptAlso is null, exactly 1 accept-also-ignored error event with exactly the constant payload", (_n, value) => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    vi.stubEnv(SLOT, value());
    const keys = loadProxyHelloKeys();
    expect(keys.current?.toString("hex")).toBe(CURRENT_HEX);
    expect(keys.acceptAlso).toBeNull();
    expect(ops().map((o) => [o.level, o.op])).toEqual([["error", "loadProxyHelloKeys.accept-also-ignored"]]);
    const [only] = ops();
    expect(only.err).toBeNull();
    // Exact: any extra key (a length, a prefix, an `extra` object) fails.
    expect(only.opts).toEqual({ feature: "control_plane_route", op: "loadProxyHelloKeys.accept-also-ignored", message: MALFORMED_MESSAGE });
    assertNoKeyMaterial();
  });

  test("the malformed-slot message is CONSTANT: two malformed inputs of different lengths, with and without a current key, give one identical message", () => {
    const messages: string[] = [];
    for (const [current, slot] of [
      [CURRENT_HEX, "zz"],
      [CURRENT_HEX, ALSO_HEX.slice(1)],
      ["", "zz"],
      ["", ALSO_HEX + "a"],
    ] as const) {
      __resetProxyHelloKeyForTests();
      mockReportSilentFallback.mockClear();
      mockWarnSilentFallback.mockClear();
      vi.stubEnv("PROXY_HELLO_HMAC_KEY", current);
      vi.stubEnv(SLOT, slot);
      loadProxyHelloKeys();
      expect(ops().map((o) => o.op)).toEqual(["loadProxyHelloKeys.accept-also-ignored"]);
      messages.push(String(ops()[0].opts?.message));
    }
    expect(new Set(messages)).toEqual(new Set([MALFORMED_MESSAGE]));
    expect(MALFORMED_MESSAGE).not.toMatch(/\d/);
    // True with no current key too: it claims nothing about which key the relay accepts.
    expect(MALFORMED_MESSAGE).not.toMatch(/current/i);
  });

  test("slot equal to current: KEPT, exactly 1 warn-level accept-also-equals-current event", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    vi.stubEnv(SLOT, CURRENT_HEX);
    const keys = loadProxyHelloKeys();
    expect(keys.acceptAlso?.toString("hex")).toBe(CURRENT_HEX);
    expect(ops().map((o) => [o.level, o.op])).toEqual([["warn", "loadProxyHelloKeys.accept-also-equals-current"]]);
    expect(ops()[0].err).toBeNull();
    expect(ops()[0].opts).toMatchObject({ feature: "control_plane_route" });
    assertNoKeyMaterial();
  });

  test("slot well-formed and distinct: kept, exactly 1 warn-level accept-also-active event with no value or fingerprint", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    vi.stubEnv(SLOT, ALSO_HEX);
    const keys = loadProxyHelloKeys();
    expect(keys.current?.toString("hex")).toBe(CURRENT_HEX);
    expect(keys.acceptAlso?.toString("hex")).toBe(ALSO_HEX);
    expect(ops().map((o) => [o.level, o.op])).toEqual([["warn", "loadProxyHelloKeys.accept-also-active"]]);
    expect(ops()[0].err).toBeNull();
    expect(ops()[0].opts?.extra).toBeUndefined();
    assertNoKeyMaterial();
  });

  test("slot well-formed, current absent: the loader emits nothing (the listener's no-hello-key event is the signal)", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", "");
    vi.stubEnv(SLOT, ALSO_HEX);
    const keys = loadProxyHelloKeys();
    expect(keys.current).toBeNull();
    expect(ops()).toEqual([]);
  });

  test("slot malformed, current absent: exactly 1 accept-also-ignored event from the loader", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", "");
    vi.stubEnv(SLOT, "not-a-key");
    const keys = loadProxyHelloKeys();
    expect(keys.current).toBeNull();
    expect(keys.acceptAlso).toBeNull();
    expect(ops().map((o) => o.op)).toEqual(["loadProxyHelloKeys.accept-also-ignored"]);
  });

  test("each op has its own constant message text (Sentry groups by message), naming no value", () => {
    const messages: string[] = [];
    for (const v of ["bad", CURRENT_HEX, ALSO_HEX]) {
      __resetProxyHelloKeyForTests();
      mockReportSilentFallback.mockClear();
      mockWarnSilentFallback.mockClear();
      vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
      vi.stubEnv(SLOT, v);
      loadProxyHelloKeys();
      messages.push(String(ops()[0].opts?.message));
    }
    expect(new Set(messages).size).toBe(3);
    for (const m of messages) {
      expect(m.length).toBeGreaterThan(0);
      expect(m).not.toMatch(/[0-9a-f]{8}/);
    }
  });

  test.each([
    ["malformed", () => "not-a-key", "loadProxyHelloKeys.accept-also-ignored"],
    ["equal to current", () => CURRENT_HEX, "loadProxyHelloKeys.accept-also-equals-current"],
    ["distinct", () => ALSO_HEX, "loadProxyHelloKeys.accept-also-active"],
  ])("call twice (%s): the event fires exactly once (cached loader), and the slot is not re-read", (_n, value, op) => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    vi.stubEnv(SLOT, value());
    const first = loadProxyHelloKeys();
    vi.stubEnv(SLOT, randomBytes(32).toString("hex"));
    const second = loadProxyHelloKeys();
    expect(second).toBe(first);
    expect(ops().map((o) => o.op)).toEqual([op]);
  });

  test.each([
    ["well-formed", () => ALSO_HEX],
    ["malformed", () => "not-a-key"],
    ["empty", () => ""],
  ])("the first read DELETES both names from process.env, whatever the slot holds (%s)", (_n, value) => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    vi.stubEnv(SLOT, value());
    expect(SLOT in process.env).toBe(true);
    loadProxyHelloKeys();
    expect("PROXY_HELLO_HMAC_KEY" in process.env).toBe(false);
    expect(SLOT in process.env).toBe(false);
  });

  test("the key set is frozen and redacting: JSON.stringify, util.inspect (customInspect on or off; showHidden with the hook), spread, Object.assign, Object.entries and structuredClone never carry a key byte, while property reads still work", () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", CURRENT_HEX);
    vi.stubEnv(SLOT, ALSO_HEX);
    const keys = loadProxyHelloKeys();
    expect(Object.isFrozen(keys)).toBe(true);
    // The two slots are own, non-enumerable properties: reads work, copies carry nothing.
    expect(Object.keys(keys)).toEqual([]);
    expect(Object.getOwnPropertyNames(keys).sort()).toEqual(["acceptAlso", "current", "toJSON"]);
    expect(keys.current?.toString("hex")).toBe(CURRENT_HEX);
    expect(keys.acceptAlso?.toString("hex")).toBe(ALSO_HEX);
    const { current, acceptAlso } = keys; // destructuring reads still work
    expect(current?.toString("hex")).toBe(CURRENT_HEX);
    expect(acceptAlso?.toString("hex")).toBe(ALSO_HEX);
    const outputs = [
      JSON.stringify(keys),
      JSON.stringify({ nested: keys }),
      inspect(keys),
      inspect({ nested: keys }, { depth: 5 }),
      inspect(keys, { customInspect: false }),
      inspect({ nested: keys }, { customInspect: false, depth: 5 }),
      // showHidden lists non-enumerable properties, so only the inspect.custom hook keeps these redacted. (showHidden
      // together with customInspect: false does print the bytes: no in-process code can prevent that combination.)
      inspect(keys, { showHidden: true }),
      inspect(keys, { showHidden: true, customInspect: true }),
      inspect({ nested: keys }, { showHidden: true, depth: 5 }),
      JSON.stringify({ ...keys }),
      inspect({ ...keys }),
      JSON.stringify(Object.assign({}, keys)),
      inspect(Object.assign({}, keys)),
      JSON.stringify(Object.entries(keys)),
      inspect(Object.entries(keys)),
      JSON.stringify(Object.values(keys)),
      inspect(structuredClone(keys)),
      JSON.stringify(structuredClone(keys)),
      `${String(keys)} ${JSON.stringify([keys])}`,
    ];
    for (const hex of [CURRENT_HEX, ALSO_HEX]) {
      const bytes = Buffer.from(hex, "hex");
      const spaced = hex.match(/../g)!.join(" ");
      for (const out of outputs) {
        expect(out).not.toContain(hex);
        expect(out).not.toContain(spaced.slice(0, 23)); // util.inspect's `<Buffer 01 23 ...>` form
        expect(out).not.toContain(Array.from(bytes).slice(0, 8).join(",")); // JSON's `{"data":[1,35,...]}` form
        expect(out.replace(/\s+/g, "")).not.toContain(Array.from(bytes).slice(0, 8).join(",")); // showHidden's one-byte-per-line form
        expect(out).not.toContain(bytes.toString("base64"));
      }
    }
    expect(JSON.stringify(keys)).toBe('"[proxy-hello-keys]"');
    expect(inspect(keys)).toBe("[proxy-hello-keys]");
    expect(inspect(keys, { showHidden: true })).toBe("[proxy-hello-keys]");
    expect(JSON.stringify({ ...keys })).toBe("{}");
    expect(Object.entries(keys)).toEqual([]);
    expect(Object.keys(structuredClone(keys))).toEqual([]);
  });
});

describe("INTERNAL_TLS_MIN_VERSION, formatTlsKexSummary, and createTlsKexReporter (#13769)", () => {
  test("INTERNAL_TLS_MIN_VERSION is pinned to TLSv1.3", () => {
    expect(INTERNAL_TLS_MIN_VERSION).toBe("TLSv1.3");
  });

  test("formatTlsKexSummary handles null, missing methods, empty objects, and populated TLSSockets", () => {
    expect(formatTlsKexSummary(null)).toEqual({ tlsProtocol: "unknown", kexGroup: "unknown" });
    expect(formatTlsKexSummary(undefined)).toEqual({ tlsProtocol: "unknown", kexGroup: "unknown" });
    expect(
      formatTlsKexSummary({
        getProtocol: () => "TLSv1.3",
        getEphemeralKeyInfo: () => ({}),
      } as never),
    ).toEqual({ tlsProtocol: "TLSv1.3", kexGroup: "unknown" });
    expect(
      formatTlsKexSummary({
        getProtocol: () => "TLSv1.3",
        getEphemeralKeyInfo: () => ({ type: "X25519", name: "X25519MLKEM768", size: 253 }),
      } as never),
    ).toEqual({ tlsProtocol: "TLSv1.3", kexGroup: "X25519MLKEM768" });
  });

  test("createTlsKexReporter deduplicates per (peer, protocol, kex), enforces maxEntries without extra socket reads, and resets cleanly", () => {
    const warn = vi.fn();
    const reporter = createTlsKexReporter({ warn }, "test_kex", 2);
    const getEphemeralKeyInfo = vi.fn(() => ({ name: "X25519MLKEM768" }));
    const sock = {
      getProtocol: () => "TLSv1.3",
      getEphemeralKeyInfo,
    } as never;

    reporter.report("peer-a", sock);
    reporter.report("peer-a", sock); // duplicate suppressed
    reporter.report("peer-b", sock); // distinct peer logged (cap=2 reached)
    const callsAtCap = getEphemeralKeyInfo.mock.calls.length;
    reporter.report("peer-c", sock); // saturated — returns before reading socket
    expect(getEphemeralKeyInfo.mock.calls.length).toBe(callsAtCap);
    expect(warn).toHaveBeenCalledTimes(2);
    expect(warn).toHaveBeenNthCalledWith(
      1,
      { event: "test_kex", peer: "peer-a", tlsProtocol: "TLSv1.3", kexGroup: "X25519MLKEM768" },
      "test_kex: negotiated TLS KEX",
    );
    expect(warn).toHaveBeenNthCalledWith(
      2,
      { event: "test_kex", peer: "peer-b", tlsProtocol: "TLSv1.3", kexGroup: "X25519MLKEM768" },
      "test_kex: negotiated TLS KEX",
    );

    reporter.reset();
    reporter.report("peer-a", sock);
    expect(warn).toHaveBeenCalledTimes(3);
  });
});

// #13778 — Zero-downtime crypto-agile proxy cert rotation (PROXY_TLS_CA_ACCEPT_ALSO + live TLS 1.3 rehearsal).
describe("PROXY_TLS_CA_ACCEPT_ALSO overlap, startup expiry, and live TLS 1.3 3-step rotation rehearsal (#13778)", () => {
  let dir: string;
  let OLD_KEY: string;
  let OLD_CERT: string;
  let NEXT_KEY: string;
  let NEXT_CERT: string;
  let CA_TRUE_CERT: string;
  let KCS_NOBC_CERT: string;
  let CA_FALSE_KCS_CERT: string;
  let SAME_SUBJ_CERT: string;
  let SAME_SUBJ_CASE_CERT: string;
  let EXPIRED_CERT: string;
  const collapse = (pem: string) => pem.trim().replace(/\r?\n/g, "\\n");

  beforeAll(() => {
    dir = mkdtempSync(join(tmpdir(), "proxy-tls-rot-"));
    // Synthesized OLD (ECDSA P-256) and NEXT (ECDSA P-384 — exercises cross-curve crypto-agile swap)
    execFileSync(
      "openssl",
      [
        "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
        "-keyout", join(dir, "old.key"), "-out", join(dir, "old.crt"), "-days", "30",
        "-subj", "/CN=proxy-rot-old",
        "-addext", "basicConstraints=critical,CA:FALSE",
        "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
      ],
      { stdio: "ignore" },
    );
    execFileSync(
      "openssl",
      [
        "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:secp384r1", "-nodes",
        "-keyout", join(dir, "next.key"), "-out", join(dir, "next.crt"), "-days", "30",
        "-subj", "/CN=proxy-rot-next",
        "-addext", "basicConstraints=critical,CA:FALSE",
        "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
      ],
      { stdio: "ignore" },
    );
    execFileSync(
      "openssl",
      [
        "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
        "-keyout", join(dir, "ca.key"), "-out", join(dir, "ca.crt"), "-days", "30",
        "-subj", "/CN=proxy-rot-ca",
        "-addext", "basicConstraints=critical,CA:TRUE",
      ],
      { stdio: "ignore" },
    );
    // Synthesized expired leaf cert via `openssl ca -selfsign -startdate/-enddate` (portable across OpenSSL 3.0.13 on Ubuntu 24.04 and 3.2+ locally; `openssl req -not_before/-not_after` requires OpenSSL 3.2+)
    const expDir = join(dir, "exp-ca");
    mkdirSync(expDir);
    writeFileSync(join(expDir, "idx"), "", "utf8");
    writeFileSync(join(expDir, "serial"), "01\n", "utf8");
    writeFileSync(
      join(expDir, "ca.cnf"),
      [
        "[ca]",
        "default_ca=c",
        "[c]",
        "database=idx",
        "serial=serial",
        "new_certs_dir=.",
        "default_md=sha256",
        "policy=p",
        "unique_subject=no",
        "[p]",
        "commonName=supplied",
        "[ext]",
        "basicConstraints=critical,CA:FALSE",
        "subjectAltName=IP:127.0.0.1,DNS:localhost",
      ].join("\n") + "\n",
      "utf8",
    );
    execFileSync(
      "openssl",
      [
        "req", "-new", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
        "-keyout", join(dir, "exp.key"), "-out", join(expDir, "exp.csr"),
        "-subj", "/CN=proxy-rot-expired",
      ],
      { stdio: "ignore" },
    );
    execFileSync(
      "openssl",
      [
        "ca", "-batch", "-selfsign", "-config", "ca.cnf",
        "-keyfile", join(dir, "exp.key"), "-in", "exp.csr", "-out", join(dir, "exp.crt"),
        "-startdate", "20200101000000Z", "-enddate", "20200102000000Z",
        "-extensions", "ext", "-notext",
      ],
      { cwd: expDir, stdio: "ignore" },
    );
    // v3 cert with NO basicConstraints and keyUsage=keyCertSign (x509.ca===false yet issues leaves)
    writeFileSync(join(dir, "kcs.ext"), "keyUsage=keyCertSign\nsubjectAltName=IP:127.0.0.1\n", "utf8");
    execFileSync(
      "openssl",
      [
        "req", "-new", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
        "-keyout", join(dir, "kcs.key"), "-out", join(dir, "kcs.csr"), "-subj", "/CN=proxy-rot-kcs",
      ],
      { stdio: "ignore" },
    );
    execFileSync(
      "openssl",
      [
        "x509", "-req", "-in", join(dir, "kcs.csr"), "-signkey", join(dir, "kcs.key"),
        "-out", join(dir, "kcs.crt"), "-days", "30", "-extfile", join(dir, "kcs.ext"),
      ],
      { stdio: "ignore" },
    );
    // Distinct key with SAME Subject DN (/CN=proxy-rot-old) as OLD_CERT (X509_STORE collision)
    execFileSync(
      "openssl",
      [
        "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
        "-keyout", join(dir, "samesubj.key"), "-out", join(dir, "samesubj.crt"), "-days", "30",
        "-subj", "/CN=proxy-rot-old",
        "-addext", "basicConstraints=critical,CA:FALSE",
        "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
      ],
      { stdio: "ignore" },
    );
    // Case-variant Subject DN (/CN=PROXY-ROT-OLD) — OpenSSL subject_hash is case-insensitive
    execFileSync(
      "openssl",
      [
        "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
        "-keyout", join(dir, "samesubj_case.key"), "-out", join(dir, "samesubj_case.crt"), "-days", "30",
        "-subj", "/CN=PROXY-ROT-OLD",
        "-addext", "basicConstraints=critical,CA:FALSE",
        "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
      ],
      { stdio: "ignore" },
    );
    // Positive CA:FALSE WITH keyUsage=keyCertSign (exercises keyUsage OID 2.5.29.15 independently of basicConstraints)
    execFileSync(
      "openssl",
      [
        "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
        "-keyout", join(dir, "cafalse_kcs.key"), "-out", join(dir, "cafalse_kcs.crt"), "-days", "30",
        "-subj", "/CN=proxy-rot-cafalse-kcs",
        "-addext", "basicConstraints=critical,CA:FALSE",
        "-addext", "keyUsage=critical,digitalSignature,keyCertSign",
        "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
      ],
      { stdio: "ignore" },
    );
    OLD_KEY = readFileSync(join(dir, "old.key"), "utf8").trim();
    OLD_CERT = readFileSync(join(dir, "old.crt"), "utf8").trim();
    NEXT_KEY = readFileSync(join(dir, "next.key"), "utf8").trim();
    NEXT_CERT = readFileSync(join(dir, "next.crt"), "utf8").trim();
    CA_TRUE_CERT = readFileSync(join(dir, "ca.crt"), "utf8").trim();
    KCS_NOBC_CERT = readFileSync(join(dir, "kcs.crt"), "utf8").trim();
    CA_FALSE_KCS_CERT = readFileSync(join(dir, "cafalse_kcs.crt"), "utf8").trim();
    SAME_SUBJ_CERT = readFileSync(join(dir, "samesubj.crt"), "utf8").trim();
    SAME_SUBJ_CASE_CERT = readFileSync(join(dir, "samesubj_case.crt"), "utf8").trim();
    EXPIRED_CERT = readFileSync(join(dir, "exp.crt"), "utf8").trim();
  });
  afterAll(() => rmSync(dir, { recursive: true, force: true }));

  test("primary absent returns null even when PROXY_TLS_CA_ACCEPT_ALSO is valid, and emits zero accept-also warnings", () => {
    vi.stubEnv("PROXY_TLS_CERT", "");
    vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", NEXT_CERT);
    expect(loadProxyTlsClientCa()).toBeNull();
    expect(mockWarnSilentFallback).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  test("valid distinct PROXY_TLS_CA_ACCEPT_ALSO returns [primary, canonicalAlso] and warns once per process", () => {
    vi.stubEnv("PROXY_TLS_CERT", collapse(OLD_CERT));
    vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", collapse(NEXT_CERT));
    const first = loadProxyTlsClientCa();
    const second = loadProxyTlsClientCa();
    expect(first).toEqual([OLD_CERT, NEXT_CERT]);
    expect(second).toEqual([OLD_CERT, NEXT_CERT]);
    expect(first).not.toBe(second); // fresh mutable array per call
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(null, expect.objectContaining({
      feature: "control_plane_route",
      op: "loadProxyTlsClientCa.accept-also-active",
    }));
  });

  test("PROXY_TLS_CA_ACCEPT_ALSO equal to primary (including CRLF vs LF) emits accept-also-equals-primary warn once", () => {
    vi.stubEnv("PROXY_TLS_CERT", OLD_CERT.replace(/\n/g, "\r\n"));
    vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", OLD_CERT);
    expect(loadProxyTlsClientCa()).toEqual([OLD_CERT.replace(/\n/g, "\r\n"), OLD_CERT]);
    expect(loadProxyTlsClientCa()).toEqual([OLD_CERT.replace(/\n/g, "\r\n"), OLD_CERT]);
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(null, expect.objectContaining({
      feature: "control_plane_route",
      op: "loadProxyTlsClientCa.accept-also-equals-primary",
    }));
  });

  test.each([
    ["malformed text", () => "not-a-cert"],
    ["multi-PEM bundle (smuggled 2nd cert)", () => `${NEXT_CERT}\n${CA_TRUE_CERT}`],
    ["CA:TRUE cert", () => CA_TRUE_CERT],
    ["v3 keyUsage=keyCertSign without basicConstraints (issuing CA)", () => KCS_NOBC_CERT],
    ["v3 CA:FALSE with keyUsage=keyCertSign (isolates keyUsage OID check)", () => CA_FALSE_KCS_CERT],
    ["distinct cert sharing primary Subject DN (X509_STORE collision)", () => SAME_SUBJ_CERT],
    ["distinct cert sharing primary Subject DN differing only by case", () => SAME_SUBJ_CASE_CERT],
    ["private key material", () => NEXT_KEY],
  ])("invalid PROXY_TLS_CA_ACCEPT_ALSO (%s) is dropped fail-safe while preserving primary, emitting reportSilentFallback(null, ...) once", (_label, getVal) => {
    vi.stubEnv("PROXY_TLS_CERT", OLD_CERT);
    vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", getVal());
    expect(loadProxyTlsClientCa()).toEqual([OLD_CERT]);
    expect(loadProxyTlsClientCa()).toEqual([OLD_CERT]);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(null, expect.objectContaining({
      feature: "control_plane_route",
      op: "loadProxyTlsClientCa.accept-also-ignored",
    }));
  });

  test("logProxyCertExpiryAtStartup warms loadProxyTlsClientCa, refuses to log dropped accept_also as loaded, and inspects both slots with err=null + 4 distinct messages", () => {
    // Healthy primary + accept_also -> two log.warn calls + Sentry accept-also-active emitted at boot (even on idle host)
    vi.stubEnv("PROXY_TLS_CERT", OLD_CERT);
    vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", NEXT_CERT);
    logProxyCertExpiryAtStartup();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(null, expect.objectContaining({
      feature: "control_plane_route",
      op: "loadProxyTlsClientCa.accept-also-active",
    }));
    expect(mockLogWarn).toHaveBeenCalledTimes(2);
    expect(mockLogWarn.mock.calls[0]?.[0]).toMatchObject({ slot: "primary", fingerprint256: expect.stringMatching(/^[0-9A-F:]+$/) });
    expect(mockLogWarn.mock.calls[0]?.[1]).toBe("proxy-tls: cert loaded");
    expect(mockLogWarn.mock.calls[1]?.[0]).toMatchObject({ slot: "accept_also", fingerprint256: expect.stringMatching(/^[0-9A-F:]+$/) });
    expect(mockLogWarn.mock.calls[1]?.[1]).toBe("proxy-tls: cert loaded");

    // Dropped accept_also (CA:TRUE, keyCertSign-no-BC, multi-PEM, same Subject DN) MUST NOT emit slot="accept_also" cert loaded
    for (const badAlso of [CA_TRUE_CERT, KCS_NOBC_CERT, `${NEXT_CERT}\n${CA_TRUE_CERT}`, SAME_SUBJ_CERT]) {
      __resetProxyTlsClientCaWarnForTests();
      mockLogWarn.mockClear();
      mockReportSilentFallback.mockClear();
      vi.stubEnv("PROXY_TLS_CERT", OLD_CERT);
      vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", badAlso);
      logProxyCertExpiryAtStartup();
      expect(mockLogWarn).toHaveBeenCalledTimes(1);
      expect(mockLogWarn.mock.calls[0]?.[0]).toMatchObject({ slot: "primary" });
      expect(mockReportSilentFallback).toHaveBeenCalledWith(null, expect.objectContaining({
        op: "loadProxyTlsClientCa.accept-also-ignored",
      }));
    }

    // Collect all 4 proxy_cert_expiry error messages across primary/accept_also x unparseable/expired
    const seenMessages = new Set<string>();
    const cases: Array<[string, string]> = [
      ["not-a-cert", EXPIRED_CERT], // primary unparseable + accept_also expired (proves continue, no early return)
      [EXPIRED_CERT, "not-a-cert"], // primary expired + accept_also unparseable
    ];
    for (const [p, a] of cases) {
      __resetProxyTlsClientCaWarnForTests();
      mockReportSilentFallback.mockClear();
      vi.stubEnv("PROXY_TLS_CERT", p);
      vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", a);
      logProxyCertExpiryAtStartup();
      const expiryCalls = mockReportSilentFallback.mock.calls.filter(
        (call) => call[1]?.op === "proxy_cert_expiry",
      );
      expect(expiryCalls).toHaveLength(2);
      for (const call of expiryCalls) {
        expect(call[0]).toBeNull();
        expect(call[1]?.feature).toBe("control_plane_route");
        expect(call[1]?.op).toBe("proxy_cert_expiry");
        expect(typeof call[1]?.message).toBe("string");
        seenMessages.add(call[1].message);
      }
    }
    expect(seenMessages.size).toBe(4);
  });

  test("live-loopback TLS 1.3 3-step zero-downtime rotation rehearsal (ECDSA P-256 -> P-384 on port 0)", async () => {
    const startServer = (key: string, cert: string) =>
      new Promise<{ port: number; close: () => Promise<void> }>((resolve, reject) => {
        const srv = createTlsServer({ key, cert, minVersion: INTERNAL_TLS_MIN_VERSION }, (s) => s.end());
        srv.once("error", reject);
        srv.listen(0, "127.0.0.1", () => {
          const addr = srv.address();
          if (!addr || typeof addr === "string") return reject(new Error("no addr"));
          resolve({
            port: addr.port,
            close: () => new Promise<void>((res) => srv.close(() => res())),
          });
        });
      });

    const dial = (port: number, ca: string[]) =>
      new Promise<{ ok: boolean; proto: string | null }>((resolve) => {
        const sock = tlsConnect({ host: "127.0.0.1", port, ca, rejectUnauthorized: true, minVersion: INTERNAL_TLS_MIN_VERSION }, () => {
          const res = { ok: sock.authorized, proto: sock.getProtocol() };
          sock.end();
          resolve(res);
        });
        sock.once("error", () => resolve({ ok: false, proto: null }));
      });

    // Step 1 (PR 1): server serves OLD; client trusts [OLD, NEXT] (collapsed docker env-file format)
    const s1 = await startServer(OLD_KEY, OLD_CERT);
    try {
      vi.stubEnv("PROXY_TLS_CERT", collapse(OLD_CERT));
      vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", collapse(NEXT_CERT));
      const ca1 = loadProxyTlsClientCa()!;
      expect(ca1).toHaveLength(2);
      expect(await dial(s1.port, ca1)).toEqual({ ok: true, proto: "TLSv1.3" });
    } finally {
      await s1.close();
    }

    // Step 2 (PR 2 rolling swap): server serves NEXT (P-384); BOTH rolling-behind [OLD, NEXT] and upgraded [NEXT, OLD] clients succeed
    const s2 = await startServer(NEXT_KEY, NEXT_CERT);
    try {
      vi.stubEnv("PROXY_TLS_CERT", collapse(OLD_CERT));
      vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", collapse(NEXT_CERT));
      expect(await dial(s2.port, loadProxyTlsClientCa()!)).toEqual({ ok: true, proto: "TLSv1.3" });

      vi.stubEnv("PROXY_TLS_CERT", collapse(NEXT_CERT));
      vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", collapse(OLD_CERT));
      expect(await dial(s2.port, loadProxyTlsClientCa()!)).toEqual({ ok: true, proto: "TLSv1.3" });

      // Negative control: single-anchor OLD-only client is rejected by NEXT server
      vi.stubEnv("PROXY_TLS_CERT", collapse(OLD_CERT));
      vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", "");
      expect((await dial(s2.port, loadProxyTlsClientCa()!)).ok).toBe(false);

      // Step 3 (PR 3 cleanup): single-anchor NEXT client succeeds
      vi.stubEnv("PROXY_TLS_CERT", collapse(NEXT_CERT));
      vi.stubEnv("PROXY_TLS_CA_ACCEPT_ALSO", "");
      const ca3 = loadProxyTlsClientCa()!;
      expect(ca3).toEqual([NEXT_CERT]);
      expect(await dial(s2.port, ca3)).toEqual({ ok: true, proto: "TLSv1.3" });
    } finally {
      await s2.close();
    }
  });
});
