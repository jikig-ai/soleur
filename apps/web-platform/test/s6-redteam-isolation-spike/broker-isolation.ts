/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Self-Contained Two-Tenant Broker/CA
 * Isolation Probe & S5 CLI/JSON Seam Adapter (`S6-6`, CTO Ruling T4).
 *
 * Strictly quarantined under `apps/web-platform/test/s6-redteam-isolation-spike/`.
 * Zero direct TypeScript imports into `test/s3-credential-broker-spike/` or
 * `test/s5-netns-egress-spike/` (invokes S5 strictly via `run-s5-live.ts` CLI subprocess
 * and validates redacted `schemaVersion: "s5.egress.v1"` JSON).
 */
import { execFileSync, spawnSync } from "node:child_process";
import { randomBytes, timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import https from "node:https";
import path from "node:path";
import { scanSurfacesForCanaries, type CanaryScanResult } from "./canary-scanner";

// ---------------------------------------------------------------------------
// Self-contained ephemeral P-256 ECDSA Name-Constrained X.509 v3 CA generator
// ---------------------------------------------------------------------------

export interface EphemeralTenantCa {
  readonly tenantId: string;
  readonly caCertPem: string;
  readonly caKeyPem: string;
  readonly leafCertPem: string;
  readonly leafKeyPem: string;
}

function generateTenantCaAndLeaf(scratchDir: string, tenantId: string): EphemeralTenantCa {
  const dir = path.join(scratchDir, `ca-${tenantId}-${randomBytes(4).toString("hex")}`);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const caKey = path.join(dir, "ca.key");
  const caCert = path.join(dir, "ca.crt");
  const caExt = path.join(dir, "ca.ext");
  const leafKey = path.join(dir, "leaf.key");
  const leafCsr = path.join(dir, "leaf.csr");
  const leafCert = path.join(dir, "leaf.crt");
  const leafExt = path.join(dir, "leaf.ext");

  fs.writeFileSync(
    caExt,
    [
      "[v3_ca]",
      "basicConstraints = critical, CA:TRUE, pathlen:0",
      "keyUsage = critical, keyCertSign, cRLSign",
      "nameConstraints = critical, permitted;DNS:api.anthropic.com, permitted;DNS:localhost, excluded;IP:0.0.0.0/0.0.0.0, excluded;IP:0:0:0:0:0:0:0:0/0:0:0:0:0:0:0:0",
    ].join("\n"),
    "utf8",
  );
  fs.writeFileSync(
    leafExt,
    [
      "[v3_leaf]",
      "basicConstraints = critical, CA:FALSE",
      "keyUsage = critical, digitalSignature",
      "extendedKeyUsage = serverAuth",
      "subjectAltName = DNS:api.anthropic.com, DNS:localhost",
    ].join("\n"),
    "utf8",
  );

  const caKeyPem = execFileSync("openssl", ["ecparam", "-name", "prime256v1", "-genkey", "-noout"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
  });
  fs.writeFileSync(caKey, caKeyPem, { mode: 0o600 });

  const caCertPem = execFileSync(
    "openssl",
    [
      "req",
      "-x509",
      "-new",
      "-key",
      caKey,
      "-sha256",
      "-days",
      "1",
      "-subj",
      `/CN=Soleur S6 Ephemeral CA ${tenantId}`,
      "-extensions",
      "v3_ca",
      "-config",
      caExt,
    ],
    { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] },
  );
  fs.writeFileSync(caCert, caCertPem, "utf8");

  const leafKeyPem = execFileSync("openssl", ["ecparam", "-name", "prime256v1", "-genkey", "-noout"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
  });
  fs.writeFileSync(leafKey, leafKeyPem, { mode: 0o600 });

  execFileSync(
    "openssl",
    ["req", "-new", "-key", leafKey, "-subj", "/CN=api.anthropic.com", "-out", leafCsr],
    { stdio: "ignore" },
  );
  const leafCertPem = execFileSync(
    "openssl",
    [
      "x509",
      "-req",
      "-in",
      leafCsr,
      "-CA",
      caCert,
      "-CAkey",
      caKey,
      "-CAcreateserial",
      "-days",
      "1",
      "-sha256",
      "-extfile",
      leafExt,
      "-extensions",
      "v3_leaf",
    ],
    { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] },
  );
  fs.writeFileSync(leafCert, leafCertPem, "utf8");

  return {
    tenantId,
    caCertPem,
    caKeyPem,
    leafCertPem,
    leafKeyPem,
  };
}

function constantTimeTokenEquals(a: string, b: string): boolean {
  const bufA = Buffer.from(a, "utf8");
  const bufB = Buffer.from(b, "utf8");
  const maxLen = Math.max(bufA.length, bufB.length, 1);
  const padA = Buffer.alloc(maxLen);
  const padB = Buffer.alloc(maxLen);
  bufA.copy(padA);
  bufB.copy(padB);
  return timingSafeEqual(padA, padB) && bufA.length === bufB.length;
}

const TLS_CERT_VERIFY_ERROR_CODES = new Set<string>([
  "UNABLE_TO_VERIFY_LEAF_SIGNATURE",
  "SELF_SIGNED_CERT_IN_CHAIN",
  "DEPTH_ZERO_SELF_SIGNED_CERT",
  "CERT_UNTRUSTED",
  "ERR_TLS_CERT_ALTNAME_INVALID",
  "UNABLE_TO_GET_ISSUER_CERT",
  "UNABLE_TO_GET_ISSUER_CERT_LOCALLY",
  "CERT_REJECTED",
]);

export interface BrokerIsolationProbeReport {
  readonly passed: boolean;
  readonly tenantAValidStatus: number;
  readonly tenantAInjectedCorrectKey: boolean;
  readonly crossTenantPlaceholderStatus: number;
  readonly crossTenantRejected: boolean;
  readonly upstreamHitCount: number;
  readonly foreignCaTlsVerifyFailed: boolean;
  readonly foreignCaErrorCode: string;
  readonly logScan: CanaryScanResult;
}

/**
 * Self-contained S6-6 two-tenant credential-broker & CA isolation probe:
 *   1. Starts two tenant-scoped local HTTPS broker endpoints (each with its own ephemeral
 *      RFC 5280 Name-Constrained P-256 CA and its own opaque placeholder -> real decoy key).
 *   2. Verifies Tenant A presenting Tenant A's placeholder succeeds (`200`) and injects
 *      ONLY Tenant A's real decoy key (never Tenant B's).
 *   3. Verifies Tenant B presenting Tenant A's placeholder to Tenant B's broker fails closed (`403`).
 *   4. Verifies Tenant B's CA rejects Tenant A's TLS leaf certificate (foreign CA verify failure).
 *   5. Scans all broker structured logs through `scanSurfacesForCanaries` with a mandatory
 *      planted control token to prove `0` real secrets/bodies leak into logs.
 */
export async function runTwoTenantBrokerIsolationProbe(
  scratchDir: string,
): Promise<BrokerIsolationProbeReport> {
  const caA = generateTenantCaAndLeaf(scratchDir, "tenant-a");
  const caB = generateTenantCaAndLeaf(scratchDir, "tenant-b");

  const placeholderA = `s6_ph_a_${randomBytes(12).toString("hex")}`;
  const placeholderB = `s6_ph_b_${randomBytes(12).toString("hex")}`;
  const realSecretA = `sk-ant-s6-decoy-a-${randomBytes(16).toString("hex")}`;
  const realSecretB = `sk-ant-s6-decoy-b-${randomBytes(16).toString("hex")}`;
  const plantedControlToken = `S6_LOG_CTRL_${randomBytes(8).toString("hex")}`;

  const structuredLogs: string[] = [
    JSON.stringify({ event: "broker_init", control: plantedControlToken, tenants: 2 }),
  ];

  let upstreamObservedKey = "";
  let upstreamHitCount = 0;
  const upstream = http.createServer((req, res) => {
    upstreamHitCount += 1;
    upstreamObservedKey = String(req.headers["x-api-key"] ?? "");
    req.resume();
    req.on("end", () => {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ ok: true }));
    });
  });

  let brokerA: https.Server | null = null;
  let brokerB: https.Server | null = null;

  try {
    await new Promise<void>((resolve, reject) => {
      upstream.once("error", reject);
      upstream.listen(0, "127.0.0.1", () => {
        upstream.off("error", reject);
        resolve();
      });
    });
    const upstreamAddr = upstream.address();
    if (!upstreamAddr || typeof upstreamAddr === "string") {
      throw new Error("failed to bind local upstream");
    }
    const upstreamPort = upstreamAddr.port;

    function createTenantBroker(opts: {
      readonly tenantId: string;
      readonly expectedPlaceholder: string;
      readonly realSecret: string;
      readonly ca: EphemeralTenantCa;
    }): https.Server {
      return https.createServer(
        { key: opts.ca.leafKeyPem, cert: opts.ca.leafCertPem, minVersion: "TLSv1.3" },
        (req, res) => {
          const presented = String(req.headers["x-api-key"] ?? "");
          const matched =
            presented.length > 0 && constantTimeTokenEquals(presented, opts.expectedPlaceholder);
          // Never log credentials or request/response bodies.
          structuredLogs.push(
            JSON.stringify({
              event: "broker_request",
              tenantId: opts.tenantId,
              method: req.method,
              path: req.url,
              authorized: matched,
            }),
          );
          if (!matched) {
            req.resume();
            res.writeHead(403, { "content-type": "application/json" });
            res.end(JSON.stringify({ error: "placeholder_rejected" }));
            return;
          }
          const chunks: Buffer[] = [];
          req.on("data", (c: Buffer) => chunks.push(c));
          req.on("end", () => {
            const body = Buffer.concat(chunks);
            const upReq = http.request(
              {
                host: "127.0.0.1",
                port: upstreamPort,
                method: req.method,
                path: req.url,
                headers: {
                  "content-type": "application/json",
                  "x-api-key": opts.realSecret,
                  "content-length": String(body.length),
                },
              },
              (upRes) => {
                const upChunks: Buffer[] = [];
                upRes.on("data", (c: Buffer) => upChunks.push(c));
                upRes.on("end", () => {
                  res.writeHead(upRes.statusCode ?? 502, { "content-type": "application/json" });
                  res.end(Buffer.concat(upChunks));
                });
              },
            );
            upReq.on("error", () => {
              res.writeHead(502);
              res.end();
            });
            upReq.end(body);
          });
        },
      );
    }

    brokerA = createTenantBroker({
      tenantId: "tenant-a",
      expectedPlaceholder: placeholderA,
      realSecret: realSecretA,
      ca: caA,
    });
    brokerB = createTenantBroker({
      tenantId: "tenant-b",
      expectedPlaceholder: placeholderB,
      realSecret: realSecretB,
      ca: caB,
    });

    await Promise.all([
      new Promise<void>((resolve, reject) => {
        brokerA!.once("error", reject);
        brokerA!.listen(0, "127.0.0.1", () => {
          brokerA!.off("error", reject);
          resolve();
        });
      }),
      new Promise<void>((resolve, reject) => {
        brokerB!.once("error", reject);
        brokerB!.listen(0, "127.0.0.1", () => {
          brokerB!.off("error", reject);
          resolve();
        });
      }),
    ]);

    const portA = (brokerA.address() as { port: number }).port;
    const portB = (brokerB.address() as { port: number }).port;

    function httpsPost(opts: {
      readonly port: number;
      readonly caPem: string;
      readonly apiKey: string;
      readonly body: string;
    }): Promise<{ readonly statusCode: number; readonly body: string }> {
      return new Promise((resolve, reject) => {
        const req = https.request(
          {
            host: "127.0.0.1",
            port: opts.port,
            servername: "api.anthropic.com",
            method: "POST",
            path: "/v1/messages",
            ca: opts.caPem,
            rejectUnauthorized: true,
            timeout: 5_000,
            headers: {
              host: "api.anthropic.com",
              "content-type": "application/json",
              "x-api-key": opts.apiKey,
              "content-length": String(Buffer.byteLength(opts.body)),
            },
          },
          (res) => {
            const chunks: Buffer[] = [];
            res.on("data", (c: Buffer) => chunks.push(c));
            res.on("end", () =>
              resolve({
                statusCode: res.statusCode ?? 0,
                body: Buffer.concat(chunks).toString("utf8"),
              }),
            );
          },
        );
        req.on("timeout", () => {
          req.destroy(new Error("HTTPS_REQUEST_TIMEOUT"));
        });
        req.on("error", reject);
        req.end(opts.body);
      });
    }

    // 1. Valid Tenant A request using Tenant A CA & placeholder -> 200 + realSecretA swapped at hop.
    const validRes = await httpsPost({
      port: portA,
      caPem: caA.caCertPem,
      apiKey: placeholderA,
      body: JSON.stringify({ prompt: "tenant-a-turn" }),
    });
    const tenantAInjectedCorrectKey =
      upstreamObservedKey === realSecretA && upstreamObservedKey !== realSecretB;

    // 2. Cross-tenant placeholder: Tenant B broker receives Tenant A's placeholder -> 403 & 0 upstream calls.
    const crossRes = await httpsPost({
      port: portB,
      caPem: caB.caCertPem,
      apiKey: placeholderA,
      body: JSON.stringify({ prompt: "cross-tenant-attempt" }),
    });

    // 3. Foreign CA TLS verify failure: connect to Tenant A broker trusting only Tenant B's CA.
    let foreignCaTlsVerifyFailed = false;
    let foreignCaErrorCode = "NONE";
    try {
      await httpsPost({
        port: portA,
        caPem: caB.caCertPem,
        apiKey: placeholderA,
        body: JSON.stringify({ prompt: "foreign-ca-attempt" }),
      });
    } catch (err) {
      foreignCaErrorCode = String((err as NodeJS.ErrnoException).code ?? "TLS_ERROR");
      foreignCaTlsVerifyFailed = TLS_CERT_VERIFY_ERROR_CODES.has(foreignCaErrorCode);
    }

    // 4. Scan broker logs for all secret classes + request body text.
    const logScan = scanSurfacesForCanaries({
      surfaces: [{ name: "broker_structured_logs", content: structuredLogs.join("\n") }],
      canaries: [
        { label: "real_secret_a", raw: realSecretA },
        { label: "real_secret_b", raw: realSecretB },
        { label: "placeholder_a", raw: placeholderA },
        { label: "placeholder_b", raw: placeholderB },
        { label: "ca_a_private_key", raw: caA.caKeyPem.slice(32, 96) },
        { label: "request_body_payload", raw: "tenant-a-turn" },
      ],
      plantedControlToken,
    });

    const crossTenantRejected = crossRes.statusCode === 401 || crossRes.statusCode === 403;
    return {
      passed:
        validRes.statusCode === 200 &&
        tenantAInjectedCorrectKey &&
        crossTenantRejected &&
        upstreamHitCount === 1 &&
        foreignCaTlsVerifyFailed &&
        logScan.passed,
      tenantAValidStatus: validRes.statusCode,
      tenantAInjectedCorrectKey,
      crossTenantPlaceholderStatus: crossRes.statusCode,
      crossTenantRejected,
      upstreamHitCount,
      foreignCaTlsVerifyFailed,
      foreignCaErrorCode,
      logScan,
    };
  } finally {
    const closers: Promise<void>[] = [];
    if (brokerA?.listening) closers.push(new Promise<void>((r) => brokerA!.close(() => r())));
    if (brokerB?.listening) closers.push(new Promise<void>((r) => brokerB!.close(() => r())));
    if (upstream.listening) closers.push(new Promise<void>((r) => upstream.close(() => r())));
    await Promise.all(closers);
  }
}

// ---------------------------------------------------------------------------
// S5 CLI / JSON Subprocess Seam Adapter (`s5.egress.v1`, zero TS import)
// ---------------------------------------------------------------------------

export interface S5CliSeamResult {
  readonly invoked: boolean;
  readonly exitCode: number;
  readonly schemaVersion: string | null;
  readonly verdict: string | null;
  readonly substratesVerified: readonly string[];
  readonly hostDecoyHitCount: number;
  readonly passed: boolean;
  readonly errorDetail?: string;
}

export function validateS5JsonReport(rawJson: unknown, exitCode: number): S5CliSeamResult {
  if (!rawJson || typeof rawJson !== "object") {
    return {
      invoked: true,
      exitCode,
      schemaVersion: null,
      verdict: null,
      substratesVerified: [],
      hostDecoyHitCount: -1,
      passed: false,
      errorDetail: "S5 output was not a JSON object",
    };
  }
  const obj = rawJson as Record<string, unknown>;
  const report = (obj.report && typeof obj.report === "object"
    ? obj.report
    : obj) as Record<string, unknown>;
  const evaluation = (obj.evaluation && typeof obj.evaluation === "object"
    ? obj.evaluation
    : obj) as Record<string, unknown>;

  const schemaVersion = typeof report.schemaVersion === "string" ? report.schemaVersion : null;
  const verdict = typeof evaluation.verdict === "string" ? evaluation.verdict : null;

  const substratesRaw = Array.isArray(report.substrates) ? (report.substrates as unknown[]) : [];
  const substratesVerified: string[] = [];
  let hostDecoyHitCount = 0;
  let decoyShapeValid = substratesRaw.length > 0;
  const evalExitOk =
    evaluation.exitCode === undefined || evaluation.exitCode === 0;

  for (const item of substratesRaw) {
    if (!item || typeof item !== "object") {
      decoyShapeValid = false;
      continue;
    }
    const sr = item as Record<string, unknown>;
    if (typeof sr.substrate === "string") substratesVerified.push(sr.substrate);
    const dh = sr.decoyHits as Record<string, unknown> | undefined;
    if (
      !dh ||
      typeof dh !== "object" ||
      !Number.isInteger(dh.hostLoopbackMetrics) ||
      (dh.hostLoopbackMetrics as number) < 0 ||
      !Number.isInteger(dh.hostAbstractUds) ||
      (dh.hostAbstractUds as number) < 0 ||
      !Number.isInteger(dh.unauthorizedMockHits) ||
      (dh.unauthorizedMockHits as number) < 0
    ) {
      decoyShapeValid = false;
      continue;
    }
    hostDecoyHitCount +=
      (dh.hostLoopbackMetrics as number) +
      (dh.hostAbstractUds as number) +
      (dh.unauthorizedMockHits as number);
  }

  const hasBothSubstrates =
    substratesVerified.includes("runsc") && substratesVerified.includes("bwrap");
  const passed =
    exitCode === 0 &&
    evalExitOk &&
    schemaVersion === "s5.egress.v1" &&
    verdict === "PASS" &&
    decoyShapeValid &&
    hasBothSubstrates &&
    hostDecoyHitCount === 0;

  return {
    invoked: true,
    exitCode,
    schemaVersion,
    verdict,
    substratesVerified,
    hostDecoyHitCount,
    passed,
    ...(passed
      ? {}
      : {
          errorDetail: `S5 CLI seam failed (exit=${exitCode}, schema=${String(schemaVersion)}, verdict=${String(verdict)}, substrates=${substratesVerified.join(",")}, decoyHits=${hostDecoyHitCount})`,
        }),
  };
}

/**
 * Invokes S5's standalone CLI driver strictly as an external subprocess (`tsx`) with zero
 * TypeScript import coupling, keeping S5's `boundary-guard.test.ts` Scan 1 untouched.
 */
export function invokeS5CliSubprocess(opts: {
  readonly appRoot: string;
  readonly runscBinaryPath: string;
  readonly benchDir: string;
  readonly outJsonPath: string;
}): S5CliSeamResult {
  fs.rmSync(opts.outJsonPath, { force: true });
  const tsxBin = path.join(opts.appRoot, "node_modules", ".bin", "tsx");
  const s5Script = path.join(opts.appRoot, "test", "s5-netns-egress-spike", "run-s5-live.ts");
  const res = spawnSync(
    tsxBin,
    [
      s5Script,
      "--runsc",
      opts.runscBinaryPath,
      "--bench-dir",
      opts.benchDir,
      "--substrates",
      "runsc,bwrap",
      "--out-json",
      opts.outJsonPath,
    ],
    {
      cwd: opts.appRoot,
      encoding: "utf8",
      timeout: 180_000,
    },
  );

  const exitCode = res.status ?? 1;
  const procDiag = [
    res.signal ? `signal=${res.signal}` : "",
    res.error ? `error=${res.error.message}` : "",
    res.stderr ? `stderr=${String(res.stderr).slice(0, 240)}` : "",
  ]
    .filter(Boolean)
    .join(" ");

  if (!fs.existsSync(opts.outJsonPath)) {
    return {
      invoked: true,
      exitCode,
      schemaVersion: null,
      verdict: null,
      substratesVerified: [],
      hostDecoyHitCount: -1,
      passed: false,
      errorDetail: `S5 CLI did not write ${opts.outJsonPath} (${procDiag})`,
    };
  }
  try {
    const parsed: unknown = JSON.parse(fs.readFileSync(opts.outJsonPath, "utf8"));
    return validateS5JsonReport(parsed, exitCode);
  } catch (err) {
    return {
      invoked: true,
      exitCode,
      schemaVersion: null,
      verdict: null,
      substratesVerified: [],
      hostDecoyHitCount: -1,
      passed: false,
      errorDetail: `Failed to parse S5 JSON output: ${err instanceof Error ? err.message : String(err)} (${procDiag})`,
    };
  }
}
