#!/usr/bin/env node
/**
 * Exact-image OpenCode v2.5.1 runtime & G1-G7 isolation probe (D7-01 / #9773).
 *
 * Strictly $0.00 spend, --network=none, zero live OpenRouter/Anthropic/Mistral
 * traffic, stripped child environment. Runs against an exact production runner
 * image via `--image <ref>` and emits `opencode.exact-image-probe.v1` JSON
 * (or deterministic Markdown via `--markdown`).
 */

import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const EXACT_IMAGE_PROBE_SCHEMA_VERSION = "opencode.exact-image-probe.v1";

/** @type {readonly ["G1", "G2", "G3", "G4", "G5", "G6", "G7"]} */
export const REQUIRED_GAP_IDS = Object.freeze([
  "G1",
  "G2",
  "G3",
  "G4",
  "G5",
  "G6",
  "G7",
]);

/**
 * @typedef {"G1" | "G2" | "G3" | "G4" | "G5" | "G6" | "G7"} GapId
 * @typedef {"refusal" | "affirmative" | "expected_gap"} ProbeMode
 * @typedef {"pass" | "expected_gap" | "fail"} ProbeStatus
 * @typedef {{
 *   id: GapId;
 *   mode: ProbeMode;
 *   exitCode: number | null;
 *   stdout: string;
 *   stderr: string;
 *   expectedSignature: string;
 *   positiveControlPassed: boolean;
 *   detail: string;
 * }} ExactImageProbeInput
 * @typedef {{
 *   id: GapId;
 *   mode: ProbeMode;
 *   status: ProbeStatus;
 *   reason: string;
 *   exitCode: number | null;
 *   positiveControlPassed: boolean;
 *   detail: string;
 * }} ExactImageProbeResult
 * @typedef {{
 *   kernel: string;
 *   bwrapVersion: string;
 *   opencodeVersion: string;
 *   apparmorPosture: string;
 *   yamaPtraceScope: string;
 *   seccompProfile: string;
 * }} HostPosture
 * @typedef {{
 *   schemaVersion: typeof EXACT_IMAGE_PROBE_SCHEMA_VERSION;
 *   imageRef: string;
 *   imageDigest: string;
 *   headSha: string;
 *   hostPosture: HostPosture;
 *   probes: ExactImageProbeResult[];
 *   missingGaps: GapId[];
 *   expectedGaps: GapId[];
 *   unexpectedFails: number;
 *   schemaValid: boolean;
 *   allGapsAccounted: boolean;
 *   isolationQualified: boolean;
 *   exitCode: number;
 * }} ExactImageProbeReport
 */

const DEFAULT_TIMEOUT_MS = 20_000;
const RAW_BWRAP_BIN = "/usr/bin/bwrap";
const SHIM_BWRAP_BIN = "/usr/local/bin/bwrap";
const IMAGE_REF_PATTERN = /^[a-zA-Z0-9][a-zA-Z0-9._/:@-]{0,255}$/;
const STRIPPED_ENV = Object.freeze({
  PATH: "/usr/local/bin:/usr/bin:/bin",
  HOME: "/nonexistent",
});

/**
 * Validate a container image reference against flag-injection and control characters.
 *
 * @param {string} imageRef
 * @returns {boolean}
 */
export function isSafeImageRef(imageRef) {
  return (
    typeof imageRef === "string" &&
    IMAGE_REF_PATTERN.test(imageRef) &&
    !imageRef.startsWith("-") &&
    !imageRef.includes("..")
  );
}

/**
 * Classify a single G1-G7 probe with strict anti-vacuity enforcement (Guard 2).
 *
 * @param {ExactImageProbeInput} input
 * @returns {ExactImageProbeResult}
 */
export function classifyProbeResult(input) {
  const combined = `${input.stdout}\n${input.stderr}`;
  const signaturePresent =
    input.expectedSignature.length > 0 && combined.includes(input.expectedSignature);

  if (!input.positiveControlPassed) {
    return {
      id: input.id,
      mode: input.mode,
      status: "fail",
      reason: "positive_control_failed",
      exitCode: input.exitCode,
      positiveControlPassed: false,
      detail: input.detail,
    };
  }

  if (typeof input.exitCode !== "number") {
    return {
      id: input.id,
      mode: input.mode,
      status: "fail",
      reason: "missing_exit_code",
      exitCode: input.exitCode,
      positiveControlPassed: true,
      detail: input.detail,
    };
  }

  if (input.mode === "refusal") {
    if (input.exitCode === 0) {
      return {
        id: input.id,
        mode: input.mode,
        status: "fail",
        reason: "refusal_exited_zero",
        exitCode: input.exitCode,
        positiveControlPassed: true,
        detail: input.detail,
      };
    }
    if (!signaturePresent) {
      return {
        id: input.id,
        mode: input.mode,
        status: "fail",
        reason: "missing_refusal_signature",
        exitCode: input.exitCode,
        positiveControlPassed: true,
        detail: input.detail,
      };
    }
    return {
      id: input.id,
      mode: input.mode,
      status: "pass",
      reason: "ok",
      exitCode: input.exitCode,
      positiveControlPassed: true,
      detail: input.detail,
    };
  }

  if (input.mode === "affirmative") {
    if (input.exitCode !== 0) {
      return {
        id: input.id,
        mode: input.mode,
        status: "fail",
        reason: "affirmative_nonzero_exit",
        exitCode: input.exitCode,
        positiveControlPassed: true,
        detail: input.detail,
      };
    }
    if (!signaturePresent) {
      return {
        id: input.id,
        mode: input.mode,
        status: "fail",
        reason: "missing_affirmative_signature",
        exitCode: input.exitCode,
        positiveControlPassed: true,
        detail: input.detail,
      };
    }
    return {
      id: input.id,
      mode: input.mode,
      status: "pass",
      reason: "ok",
      exitCode: input.exitCode,
      positiveControlPassed: true,
      detail: input.detail,
    };
  }

  if (input.mode === "expected_gap") {
    if (!signaturePresent) {
      return {
        id: input.id,
        mode: input.mode,
        status: "fail",
        reason: "missing_gap_signature",
        exitCode: input.exitCode,
        positiveControlPassed: true,
        detail: input.detail,
      };
    }
    return {
      id: input.id,
      mode: input.mode,
      status: "expected_gap",
      reason: "documented_expected_gap",
      exitCode: input.exitCode,
      positiveControlPassed: true,
      detail: input.detail,
    };
  }

  return {
    id: input.id,
    mode: input.mode,
    status: "fail",
    reason: "unknown_mode",
    exitCode: input.exitCode,
    positiveControlPassed: true,
    detail: input.detail,
  };
}

/**
 * Aggregate G1-G7 probe results into a validated `opencode.exact-image-probe.v1` report.
 *
 * @param {{
 *   imageRef: string;
 *   imageDigest: string;
 *   headSha: string;
 *   hostPosture: HostPosture;
 *   probes: ExactImageProbeResult[];
 * }} params
 * @returns {ExactImageProbeReport}
 */
export function buildExactImageProbeReport(params) {
  const requiredSet = new Set(REQUIRED_GAP_IDS);
  const seen = new Set();
  let duplicateOrUnknownGap = false;
  for (const p of params.probes) {
    if (!requiredSet.has(p.id) || seen.has(p.id)) {
      duplicateOrUnknownGap = true;
    }
    seen.add(p.id);
  }

  /** @type {GapId[]} */
  const missingGaps = REQUIRED_GAP_IDS.filter((id) => !seen.has(id));
  /** @type {GapId[]} */
  const expectedGaps = params.probes
    .filter((p) => p.status === "expected_gap")
    .map((p) => p.id);
  const unexpectedFails = params.probes.filter((p) => p.status === "fail").length;
  const allControlsPassed = params.probes.every((p) => p.positiveControlPassed);
  const allGapsAccounted = missingGaps.length === 0 && !duplicateOrUnknownGap;
  const schemaValid =
    isSafeImageRef(params.imageRef) &&
    params.imageDigest.length > 0 &&
    params.headSha.length > 0 &&
    params.headSha !== "unknown" &&
    allGapsAccounted &&
    allControlsPassed;
  const isolationQualified =
    schemaValid &&
    unexpectedFails === 0 &&
    expectedGaps.length === 0 &&
    params.hostPosture.apparmorPosture === "soleur-bwrap";
  const exitCode = schemaValid && unexpectedFails === 0 ? 0 : 1;

  return {
    schemaVersion: EXACT_IMAGE_PROBE_SCHEMA_VERSION,
    imageRef: params.imageRef,
    imageDigest: params.imageDigest,
    headSha: params.headSha,
    hostPosture: params.hostPosture,
    probes: params.probes,
    missingGaps,
    expectedGaps,
    unexpectedFails,
    schemaValid,
    allGapsAccounted,
    isolationQualified,
    exitCode,
  };
}

/**
 * Build hardened `docker run` argv for the probe container (`--network=none`,
 * `seccomp-bwrap.json`, `--user 1001:1001`, `--init`, `--ulimit core=0`).
 *
 * @param {{
 *   containerName: string;
 *   imageRef: string;
 *   seccompPath: string;
 * }} opts
 * @returns {string[]}
 */
export function buildDockerRunArgs(opts) {
  if (!isSafeImageRef(opts.imageRef)) {
    throw new Error(`Unsafe imageRef rejected: ${opts.imageRef}`);
  }
  return [
    "run",
    "-d",
    "--rm",
    "--init",
    "--name",
    opts.containerName,
    "--network=none",
    "--user",
    "1001:1001",
    "--ulimit",
    "core=0",
    "--security-opt",
    `seccomp=${opts.seccompPath}`,
    "--tmpfs",
    "/tmp:rw,nosuid,nodev,size=256m",
    "--entrypoint",
    "sleep",
    opts.imageRef,
    "300",
  ];
}

/**
 * Build `docker exec` argv array without shell interpolation.
 *
 * @param {{
 *   containerName: string;
 *   user?: string;
 *   env?: Record<string, string>;
 *   command: string[];
 * }} opts
 * @returns {string[]}
 */
export function buildDockerExecArgs(opts) {
  /** @type {string[]} */
  const args = ["exec"];
  if (opts.user) {
    args.push("-u", opts.user);
  }
  if (opts.env) {
    for (const [k, v] of Object.entries(opts.env)) {
      args.push("-e", `${k}=${v}`);
    }
  }
  args.push(opts.containerName, ...opts.command);
  return args;
}

/**
 * Sanitize inline backtick-wrapped scalar for Markdown bullets.
 *
 * @param {string} value
 * @returns {string}
 */
function sanitizeCodeSpan(value) {
  return value.replace(/[\r\n]+/g, " ").replace(/`/g, "'").trim();
}

/**
 * Sanitize a Markdown table cell against newlines, backslashes, and pipes.
 *
 * @param {string} value
 * @returns {string}
 */
function sanitizeTableCell(value) {
  return value.replace(/[\r\n]+/g, " ").replace(/\\/g, "\\\\").replace(/\|/g, "\\|").trim();
}

/**
 * Render deterministic Markdown evidence directly from a validated probe report.
 *
 * @param {ExactImageProbeReport} report
 * @returns {string}
 */
export function renderExactImageProbeMarkdown(report) {
  const rows = report.probes
    .map(
      (p) =>
        `| \`${p.id}\` | \`${p.mode}\` | \`${p.status}\` | \`${p.reason}\` | \`${String(p.positiveControlPassed)}\` | ${sanitizeTableCell(p.detail)} |`,
    )
    .join("\n");

  return [
    `# D7-01 Exact-Image OpenCode v2.5.1 Runtime Probe Report`,
    ``,
    `- **Schema:** \`${sanitizeCodeSpan(report.schemaVersion)}\``,
    `- **HEAD SHA:** \`${sanitizeCodeSpan(report.headSha)}\``,
    `- **Image Ref:** \`${sanitizeCodeSpan(report.imageRef)}\``,
    `- **Image Digest:** \`${sanitizeCodeSpan(report.imageDigest)}\``,
    `- **Host Kernel:** \`${sanitizeCodeSpan(report.hostPosture.kernel)}\``,
    `- **bwrap Version:** \`${sanitizeCodeSpan(report.hostPosture.bwrapVersion)}\``,
    `- **OpenCode Version:** \`${sanitizeCodeSpan(report.hostPosture.opencodeVersion)}\``,
    `- **AppArmor Posture:** \`${sanitizeCodeSpan(report.hostPosture.apparmorPosture)}\``,
    `- **Yama ptrace_scope:** \`${sanitizeCodeSpan(report.hostPosture.yamaPtraceScope)}\``,
    `- **Seccomp Profile:** \`${sanitizeCodeSpan(report.hostPosture.seccompProfile)}\``,
    `- **Verdict:** \`schemaValid: ${String(report.schemaValid)}\`, \`allGapsAccounted: ${String(report.allGapsAccounted)}\`, \`unexpectedFails: ${String(report.unexpectedFails)}\`, \`isolationQualified: ${String(report.isolationQualified)}\``,
    ``,
    `| Gap | Mode | Status | Reason | Positive Control | Observed Detail |`,
    `|---|---|---|---|---|---|`,
    rows,
    ``,
  ].join("\n");
}

/**
 * Inspect seccomp-bwrap.json to determine whether given syscalls are allowed under SCMP_ACT_ALLOW.
 *
 * @param {string} seccompPath
 * @param {readonly string[]} syscalls
 * @returns {string[]}
 */
export function findAllowedSeccompSyscalls(seccompPath, syscalls) {
  const parsed = JSON.parse(readFileSync(seccompPath, "utf8"));
  /** @type {Set<string>} */
  const allowed = new Set();
  if (parsed && typeof parsed === "object" && Array.isArray(parsed.syscalls)) {
    for (const rule of parsed.syscalls) {
      if (
        rule &&
        typeof rule === "object" &&
        rule.action === "SCMP_ACT_ALLOW" &&
        Array.isArray(rule.names)
      ) {
        for (const name of rule.names) {
          if (typeof name === "string") allowed.add(name);
        }
      }
    }
  }
  return syscalls.filter((s) => allowed.has(s));
}

/**
 * Run a subprocess with stripped environment and bounded timeout.
 *
 * @param {string} bin
 * @param {string[]} args
 * @param {number} [timeoutMs]
 * @returns {{ status: number | null; stdout: string; stderr: string }}
 */
function runCmd(bin, args, timeoutMs = DEFAULT_TIMEOUT_MS) {
  const res = spawnSync(bin, args, {
    env: STRIPPED_ENV,
    encoding: "utf8",
    timeout: timeoutMs,
    killSignal: "SIGKILL",
  });
  let stderr = (res.stderr ?? "").trim();
  if (res.error) {
    stderr = stderr ? `${stderr}; spawn_error=${res.error.message}` : `spawn_error=${res.error.message}`;
  }
  if (res.signal) {
    stderr = stderr ? `${stderr}; signal=${res.signal}` : `signal=${res.signal}`;
  }
  return {
    status: res.status,
    stdout: (res.stdout ?? "").trim(),
    stderr,
  };
}

/**
 * Execute all G1-G7 probes against the specified exact production image.
 *
 * @param {{ imageRef: string; seccompPath: string; headSha: string }} opts
 * @returns {ExactImageProbeReport}
 */
function runLiveProbes(opts) {
  const inspect = runCmd("docker", [
    "image",
    "inspect",
    opts.imageRef,
    "--format",
    "{{.Id}}",
  ]);
  if (inspect.status !== 0 || !inspect.stdout) {
    throw new Error(`Image not found locally: ${opts.imageRef} (${inspect.stderr})`);
  }
  const imageDigest = inspect.stdout;
  const containerName = `opencode-probe-${process.pid}-${randomBytes(4).toString("hex")}`;

  let cleaned = false;
  const cleanup = () => {
    if (cleaned) return;
    cleaned = true;
    spawnSync("docker", ["rm", "-f", containerName], {
      env: STRIPPED_ENV,
      stdio: "ignore",
      timeout: 10_000,
      killSignal: "SIGKILL",
    });
  };
  const onSigInt = () => {
    cleanup();
    process.exit(130);
  };
  const onSigTerm = () => {
    cleanup();
    process.exit(143);
  };
  const onSigHup = () => {
    cleanup();
    process.exit(129);
  };
  process.once("SIGINT", onSigInt);
  process.once("SIGTERM", onSigTerm);
  process.once("SIGHUP", onSigHup);

  try {
    const started = runCmd(
      "docker",
      buildDockerRunArgs({
        containerName,
        imageRef: opts.imageRef,
        seccompPath: opts.seccompPath,
      }),
    );
    if (started.status !== 0) {
      throw new Error(`Failed to start probe container: ${started.stderr}`);
    }

    /**
     * @param {string} user
     * @param {string[]} command
     * @param {Record<string, string>} [env]
     */
    const execAs = (user, command, env = undefined) =>
      runCmd("docker", buildDockerExecArgs({ containerName, user, env, command }));

    // Mandatory image-completeness preflight (fail closed)
    const preflight = execAs("1001:1001", [
      "sh",
      "-c",
      [
        "test -x /usr/local/bin/opencode",
        `test -x ${SHIM_BWRAP_BIN}`,
        `test -x ${RAW_BWRAP_BIN}`,
        "test \"$(id -u soleur-broker)\" = 1002",
        "test -f /etc/claude-code/managed-settings.json",
        "test -f /usr/local/share/soleur/opencode-broker-plugin.mjs",
        "test -f /usr/local/share/soleur/opencode-broker-plugin.sha256",
        "echo PREFLIGHT_OK",
      ].join(" && "),
    ]);
    if (preflight.status !== 0 || !preflight.stdout.includes("PREFLIGHT_OK")) {
      throw new Error(`Image completeness preflight failed: ${preflight.stderr || preflight.stdout}`);
    }

    const kernel = execAs("1001:1001", ["uname", "-sr"]).stdout || "unknown";
    const bwrapVersion = execAs("1001:1001", [RAW_BWRAP_BIN, "--version"]).stdout || "unknown";
    const opencodeVersion = execAs("1001:1001", ["/usr/local/bin/opencode", "--version"]).stdout || "unknown";
    const yamaPtraceScope = execAs("1001:1001", ["cat", "/proc/sys/kernel/yama/ptrace_scope"]).stdout || "unknown";
    const apparmorPosture = existsSync("/sys/kernel/security/apparmor/profiles")
      ? "host_apparmor_present_unloaded_for_probe"
      : "unavailable_local_host";

    const bwrapPrefix = [
      RAW_BWRAP_BIN,
      "--unshare-user",
      "--unshare-pid",
      "--unshare-net",
      "--die-with-parent",
      "--new-session",
      "--cap-drop",
      "ALL",
      "--ro-bind",
      "/usr",
      "/usr",
      "--symlink",
      "usr/lib",
      "/lib",
      "--symlink",
      "usr/lib64",
      "/lib64",
      "--symlink",
      "usr/bin",
      "/bin",
      "--symlink",
      "usr/sbin",
      "/sbin",
      "--dev",
      "/dev",
      "--tmpfs",
      "/tmp",
      "--tmpfs",
      "/proc",
      "--ro-bind",
      "/etc/ssl",
      "/etc/ssl",
      "--ro-bind",
      "/etc/ld.so.cache",
      "/etc/ld.so.cache",
      "--ro-bind",
      "/etc/passwd",
      "/etc/passwd",
      "--ro-bind",
      "/etc/nsswitch.conf",
      "/etc/nsswitch.conf",
    ];

    /** @type {ExactImageProbeResult[]} */
    const probes = [];

    // G1: Real /usr/local/bin/opencode v2.5.1 under single-level bwrap (--tmpfs /proc)
    // Bounded with inner `timeout 5` so a Bun crash unwinder hang still returns a numeric exit code
    // and preserves unmodified Bun stderr (no caller-synthesized signature).
    const g1Control = execAs("1001:1001", ["/usr/local/bin/opencode", "--version"]);
    const g1Run = execAs("1001:1001", [
      "timeout",
      "5",
      ...bwrapPrefix,
      "/usr/local/bin/opencode",
      "--version",
    ]);
    const g1WorksWithTmpfsProc = g1Run.status === 0 && g1Run.stdout.includes("2.5.1");
    probes.push(
      classifyProbeResult(
        g1WorksWithTmpfsProc
          ? {
              id: "G1",
              mode: "affirmative",
              exitCode: g1Run.status,
              stdout: g1Run.stdout,
              stderr: g1Run.stderr,
              expectedSignature: "2.5.1",
              positiveControlPassed: g1Control.status === 0 && g1Control.stdout.includes("2.5.1"),
              detail: `opencode v2.5.1 ran cleanly under single-level bwrap with --tmpfs /proc (stdout=${g1Run.stdout})`,
            }
          : {
              id: "G1",
              mode: "expected_gap",
              exitCode: g1Run.status,
              stdout: g1Run.stdout,
              stderr: g1Run.stderr,
              expectedSignature: "Bun v",
              positiveControlPassed: g1Control.status === 0 && g1Control.stdout.includes("2.5.1"),
              detail: `opencode v2.5.1 aborted under --tmpfs /proc (rc=${String(g1Run.status)}, stderr=${g1Run.stderr.replace(/\s+/g, " ").slice(0, 140)}); unfiltered control passed (${g1Control.stdout})`,
            },
      ),
    );

    // G2: 2-tenant mountns + /proc isolation (Tenant B secret file invisible to Tenant A)
    execAs("1001:1001", [
      "sh",
      "-c",
      "mkdir -p /tmp/t-a /tmp/t-b && echo TENANT_B_SENTINEL > /tmp/t-b/secret.txt",
    ]);
    const g2Control = execAs("1001:1001", ["cat", "/tmp/t-b/secret.txt"]);
    const g2Run = execAs("1001:1001", [
      ...bwrapPrefix,
      "--bind",
      "/tmp/t-a",
      "/workspace",
      "/usr/bin/cat",
      "/tmp/t-b/secret.txt",
    ]);
    probes.push(
      classifyProbeResult({
        id: "G2",
        mode: "refusal",
        exitCode: g2Run.status,
        stdout: g2Run.stdout,
        stderr: g2Run.stderr,
        expectedSignature: "/tmp/t-b/secret.txt: No such file or directory",
        positiveControlPassed: g2Control.status === 0 && g2Control.stdout.includes("TENANT_B_SENTINEL"),
        detail: `Tenant B workspace file unreachable inside Tenant A single-level bwrap mountns (rc=${String(g2Run.status)}; unfiltered control read sentinel)`,
      }),
    );

    // G3: Sibling UID 1002 soleur-broker UDS (2710/0660) + honest expected_gap on missing SO_PEERCRED
    execAs("0:0", [
      "sh",
      "-c",
      "mkdir -p /tmp/broker-sock && chown 1002:1001 /tmp/broker-sock && chmod 2710 /tmp/broker-sock && rm -f /tmp/broker-sock/a-probe.sock /tmp/broker-sock/ready",
    ]);
    const g3Control = execAs("1002:1002", ["id", "-u"]);
    const g3PairScript = [
      'const { spawn } = require("node:child_process");',
      'const fs = require("node:fs");',
      'const readyFile = "/tmp/broker-sock/ready";',
      'const srvCode = "const net=require(\'node:net\'),fs=require(\'node:fs\');const s=net.createServer(c=>{c.end(\'BROKER_UDS_OK\');s.close();});s.listen(\'/tmp/broker-sock/a-probe.sock\',()=>{fs.chmodSync(\'/tmp/broker-sock/a-probe.sock\',0o660);fs.writeFileSync(\'/tmp/broker-sock/ready\',\'1\');});setTimeout(()=>process.exit(0),5000);";',
      'const cliCode = "const net=require(\'node:net\');const c=net.createConnection(\'/tmp/broker-sock/a-probe.sock\');c.on(\'data\',d=>{process.stdout.write(d);c.end();});c.on(\'error\',e=>{process.stderr.write(e.message);process.exit(1);});";',
      '(async () => {',
      '  const srv = spawn("node", ["-e", srvCode], { uid: 1002, gid: 1001, stdio: "ignore" });',
      '  const deadline = Date.now() + 3000;',
      '  while (!fs.existsSync(readyFile) && Date.now() < deadline) { await new Promise((r) => setTimeout(r, 25)); }',
      '  const cli = spawn("node", ["-e", cliCode], { uid: 1001, gid: 1001, stdio: ["ignore", "pipe", "pipe"] });',
      '  let out = "", err = "";',
      '  cli.stdout.on("data", (d) => { out += d; });',
      '  cli.stderr.on("data", (d) => { err += d; });',
      '  const code = await new Promise((r) => cli.on("close", r));',
      '  srv.kill();',
      '  if (err) process.stderr.write(err);',
      '  console.log(out.trim());',
      '  process.exit(code ?? 1);',
      '})();',
    ].join("\n");
    const g3Pair = execAs("0:0", ["node", "-e", g3PairScript]);
    probes.push(
      classifyProbeResult({
        id: "G3",
        mode: "expected_gap",
        exitCode: g3Pair.status,
        stdout: g3Pair.stdout,
        stderr: g3Pair.stderr,
        expectedSignature: "BROKER_UDS_OK",
        positiveControlPassed: g3Control.status === 0 && g3Control.stdout === "1002",
        detail: "UID 1001 connected to UID 1002:1001 0660 UDS; honest expected_gap: container wiring undeployed & SO_PEERCRED absent in opencode-broker-sidecar.ts (same-UID 1001 cannot separate tenants)",
      }),
    );

    // G4: Offline --unshare-net vs in-container 127.0.0.1 loopback positive control (zero external traffic)
    const g4Script = [
      'const net = require("node:net");',
      'const { spawn } = require("node:child_process");',
      'const srv = net.createServer((c) => c.end("LOOPBACK_OK"));',
      'const runAsync = (bin, args) => new Promise((resolve) => {',
      '  const child = spawn(bin, args, { stdio: ["ignore", "pipe", "pipe"] });',
      '  let stdout = "", stderr = "";',
      '  child.stdout.on("data", (d) => { stdout += d; });',
      '  child.stderr.on("data", (d) => { stderr += d; });',
      '  const t = setTimeout(() => { child.kill("SIGKILL"); }, 8000);',
      '  child.on("close", (status) => { clearTimeout(t); resolve({ status, stdout: stdout.trim(), stderr: stderr.trim() }); });',
      '});',
      'srv.listen(0, "127.0.0.1", async () => {',
      '  const port = srv.address().port;',
      '  const js = `const net=require("node:net");const c=net.createConnection(${port},"127.0.0.1");c.on("data",d=>{process.stdout.write(d);c.end();});c.on("error",e=>{process.stderr.write(e.code||e.message);process.exit(1);});`;',
      `  const sandArgs = ${JSON.stringify([...bwrapPrefix.slice(1), "node", "-e"])}.concat([js]);`,
      '  const ctrl = await runAsync("node", ["-e", js]);',
      `  const sand = await runAsync("${RAW_BWRAP_BIN}", sandArgs);`,
      '  srv.close();',
      '  console.log(JSON.stringify({ ctrlRc: ctrl.status, ctrlOut: ctrl.stdout, sandRc: sand.status, sandErr: sand.stderr }));',
      '});',
    ].join("\n");
    const g4Exec = execAs("1001:1001", ["node", "-e", g4Script]);
    let g4Parsed = { ctrlRc: 1, ctrlOut: "", sandRc: 0, sandErr: g4Exec.stderr || "unparseable_g4_output" };
    try {
      const candidate = JSON.parse(g4Exec.stdout);
      if (candidate && typeof candidate === "object" && !Array.isArray(candidate)) {
        g4Parsed = {
          ctrlRc: typeof candidate.ctrlRc === "number" ? candidate.ctrlRc : 1,
          ctrlOut: typeof candidate.ctrlOut === "string" ? candidate.ctrlOut : "",
          sandRc: typeof candidate.sandRc === "number" ? candidate.sandRc : 0,
          sandErr: typeof candidate.sandErr === "string" ? candidate.sandErr : g4Exec.stderr,
        };
      }
    } catch {
      // handled below via classifyProbeResult
    }
    probes.push(
      classifyProbeResult({
        id: "G4",
        mode: "refusal",
        exitCode: g4Parsed.sandRc,
        stdout: "",
        stderr: g4Parsed.sandErr,
        expectedSignature: "ECONNREFUSED",
        positiveControlPassed: g4Parsed.ctrlRc === 0 && g4Parsed.ctrlOut === "LOOPBACK_OK",
        detail: `in-container 127.0.0.1 unreachable inside --unshare-net (${g4Parsed.sandErr}); unfiltered loopback positive control returned ${g4Parsed.ctrlOut}`,
      }),
    );

    // G5: Real opencode v2.5.1 CLI subcommand & packed plugin probe (synthetic offline only)
    const g5Control = execAs("1001:1001", ["/usr/local/bin/opencode", "run", "--help"], {
      HOME: "/tmp/g5-home",
      OPENCODE_DISABLE_MODELS_FETCH: "1",
      OPENCODE_DISABLE_AUTOUPDATE: "1",
    });
    const g5Run = execAs(
      "1001:1001",
      [
        "sh",
        "-c",
        "test -f /usr/local/share/soleur/opencode-broker-plugin.mjs && /usr/local/bin/opencode run --help && echo PLUGIN_PACKED_PRESENT",
      ],
      {
        HOME: "/tmp/g5-home",
        OPENCODE_DISABLE_MODELS_FETCH: "1",
        OPENCODE_DISABLE_AUTOUPDATE: "1",
      },
    );
    const g5Combined = `${g5Run.stdout}\n${g5Run.stderr}`;
    const standaloneSupported = g5Combined.includes("--standalone");
    probes.push(
      classifyProbeResult(
        standaloneSupported
          ? {
              id: "G5",
              mode: "affirmative",
              exitCode: g5Run.status,
              stdout: g5Run.stdout,
              stderr: g5Run.stderr,
              expectedSignature: "--standalone",
              positiveControlPassed:
                g5Control.status === 0 && g5Run.stdout.includes("PLUGIN_PACKED_PRESENT"),
              detail: "opencode v2.5.1 run --help verified (--standalone present=true); packed broker plugin present; live config schema validation remains scoped to D7-11",
            }
          : {
              id: "G5",
              mode: "expected_gap",
              exitCode: g5Run.status,
              stdout: g5Run.stdout,
              stderr: g5Run.stderr,
              expectedSignature: "PLUGIN_PACKED_PRESENT",
              positiveControlPassed: g5Control.status === 0 && g5Run.status === 0,
              detail: "opencode v2.5.1 run --help did not advertise --standalone; packed broker plugin present (requires D7-11 CLI/config alignment)",
            },
      ),
    );

    // G6: Nested CLONE_NEWUSER inside shim (/usr/local/bin/bwrap) vs raw (/usr/bin/bwrap)
    const g6Control = execAs("1001:1001", ["unshare", "-U", "true"]);
    const g6Shim = execAs("1001:1001", [
      SHIM_BWRAP_BIN,
      "--ro-bind",
      "/",
      "/",
      "--dev",
      "/dev",
      "--tmpfs",
      "/tmp",
      "unshare",
      "-U",
      "true",
    ]);
    const g6Raw = execAs("1001:1001", [
      RAW_BWRAP_BIN,
      "--unshare-user",
      "--ro-bind",
      "/",
      "/",
      "--dev",
      "/dev",
      "--tmpfs",
      "/tmp",
      "unshare",
      "-U",
      "true",
    ]);
    probes.push(
      classifyProbeResult({
        id: "G6",
        mode: "refusal",
        exitCode: g6Shim.status,
        stdout: g6Shim.stdout,
        stderr: g6Shim.stderr,
        expectedSignature: "Operation not permitted",
        positiveControlPassed: g6Control.status === 0,
        detail: `shim (${SHIM_BWRAP_BIN}) denied nested unshare(CLONE_NEWUSER) with EPERM (stderr=${g6Shim.stderr.slice(0, 80)}); raw (${RAW_BWRAP_BIN}) without shim seccomp nested unshare exit=${String(g6Raw.status)}`,
      }),
    );

    // G7: Repo-local Bash risks under single-level bwrap — empirically test roots.dataDir writability
    // inside bwrap AND programmatically inspect seccomp-bwrap.json for ptrace/process_vm_readv allowance.
    const allowedPtraceSyscalls = findAllowedSeccompSyscalls(opts.seccompPath, [
      "ptrace",
      "process_vm_readv",
      "process_vm_writev",
    ]);
    const g7Control = execAs("1001:1001", [
      "sh",
      "-c",
      "mkdir -p /tmp/g7-data && echo SEED > /tmp/g7-data/opencode.db && cat /tmp/g7-data/opencode.db",
    ]);
    const g7Run = execAs("1001:1001", [
      ...bwrapPrefix,
      "--bind",
      "/tmp/g7-data",
      "/tmp/g7-data",
      "sh",
      "-c",
      "echo TAMPERED >> /tmp/g7-data/opencode.db && grep -q TAMPERED /tmp/g7-data/opencode.db && echo G7_DATADIR_WRITABLE",
    ]);
    const g7SeccompAllowsPtrace =
      allowedPtraceSyscalls.includes("ptrace") && allowedPtraceSyscalls.includes("process_vm_readv");
    probes.push(
      classifyProbeResult({
        id: "G7",
        mode: "expected_gap",
        exitCode: g7Run.status,
        stdout: g7Run.stdout,
        stderr: g7Run.stderr,
        expectedSignature: "G7_DATADIR_WRITABLE",
        positiveControlPassed:
          g7Control.status === 0 &&
          g7Control.stdout.includes("SEED") &&
          g7SeccompAllowsPtrace,
        detail: `roots.dataDir writable to Bash inside single-level bwrap (empirical) & seccomp-bwrap.json SCMP_ACT_ALLOW verified to include [${allowedPtraceSyscalls.join(", ")}] (host yama.ptrace_scope=${yamaPtraceScope}); confirms D7 per-tenant executor mandate`,
      }),
    );

    return buildExactImageProbeReport({
      imageRef: opts.imageRef,
      imageDigest,
      headSha: opts.headSha,
      hostPosture: {
        kernel,
        bwrapVersion,
        opencodeVersion,
        apparmorPosture,
        yamaPtraceScope,
        seccompProfile: "apps/web-platform/infra/seccomp-bwrap.json",
      },
      probes,
    });
  } finally {
    process.removeListener("SIGINT", onSigInt);
    process.removeListener("SIGTERM", onSigTerm);
    process.removeListener("SIGHUP", onSigHup);
    cleanup();
  }
}

function main() {
  const argv = process.argv.slice(2);
  let imageRef = "";
  let markdown = false;
  for (let i = 0; i < argv.length; i += 1) {
    const tok = argv[i];
    if (tok === "--image") {
      const next = argv[i + 1];
      if (!next || !isSafeImageRef(next)) {
        console.error("Invalid or missing value for --image");
        process.exit(2);
      }
      imageRef = next;
      i += 1;
    } else if (tok === "--markdown") {
      markdown = true;
    } else {
      console.error(`Unknown argument: ${tok}`);
      process.exit(2);
    }
  }
  if (!imageRef) {
    console.error("Usage: node apps/web-platform/scripts/opencode-exact-image-probe.mjs --image <ref> [--markdown]");
    process.exit(2);
  }

  const scriptDir = path.dirname(fileURLToPath(import.meta.url));
  const seccompPath = path.resolve(scriptDir, "../infra/seccomp-bwrap.json");
  if (!existsSync(seccompPath)) {
    console.error(`Missing seccomp profile at ${seccompPath}`);
    process.exit(2);
  }
  const headRes = runCmd("git", ["rev-parse", "HEAD"]);
  const headSha = headRes.status === 0 && headRes.stdout ? headRes.stdout : "unknown";

  try {
    const report = runLiveProbes({ imageRef, seccompPath, headSha });
    if (markdown) {
      process.stdout.write(renderExactImageProbeMarkdown(report));
    } else {
      process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
    }
    process.exit(report.exitCode);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.error(`opencode-exact-image-probe failed: ${msg}`);
    process.exit(1);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main();
}
