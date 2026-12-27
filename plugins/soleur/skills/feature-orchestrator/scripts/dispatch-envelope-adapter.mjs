#!/usr/bin/env node
import fs from "node:fs";
import crypto from "node:crypto";
import path from "node:path";
import { spawn, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 1) {
    if (!argv[i].startsWith("--")) throw new Error(`unexpected positional argument ${argv[i]}`);
    const key = argv[i].slice(2).replaceAll("-", "_");
    if (i + 1 < argv.length && !argv[i + 1].startsWith("--")) {
      args[key] = argv[i + 1];
      i += 1;
    } else args[key] = true;
  }
  return args;
}

function sha256(text) {
  return crypto.createHash("sha256").update(text).digest("hex");
}

function writeAtomic(file, bytes) {
  const tmp = `${file}.${process.pid}.tmp`;
  const fd = fs.openSync(tmp, "w", 0o600);
  try {
    fs.writeFileSync(fd, bytes);
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
  fs.renameSync(tmp, file);
  const dirFd = fs.openSync(path.dirname(file), "r");
  try { fs.fsyncSync(dirFd); } finally { fs.closeSync(dirFd); }
}

function writeMachineLine(payload) {
  fs.writeSync(1, `${JSON.stringify(payload)}\n`);
}

function briefText(envelope) {
  const args = envelope.harness_invoke?.args;
  if (!Array.isArray(args) || args.some((item) => typeof item !== "string")) throw new Error("envelope harness_invoke.args must be a string array");
  const separator = args.indexOf("--");
  if (separator < 0 || separator === args.length - 1) throw new Error("envelope harness args lack a nonempty brief after --");
  const brief = args.slice(separator + 1);
  if (brief.length !== 1) throw new Error("envelope harness args must carry exactly one brief string after --");
  return brief[0];
}

function controlFileFor(bytes, hash, envelope, session) {
  const dir = path.join(path.dirname(envelope.receipt_path), "adapter-control");
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, `${hash}.${session}.json`);
  writeAtomic(file, bytes);
  return file;
}

function processGroupAlive(pid) {
  if (!pid) return false;
  try {
    process.kill(-pid, 0);
    return true;
  } catch (error) {
    if (error.code === "ESRCH") return false;
    return true;
  }
}

function processStartToken(pid) {
  try {
    const stat = fs.readFileSync(`/proc/${pid}/stat`, "utf8");
    const rest = stat.slice(stat.lastIndexOf(")") + 2).trim().split(/\s+/);
    return rest[19] ?? null;
  } catch {
    return null;
  }
}

async function waitForProcessGroupExit(pid, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (!processGroupAlive(pid)) return true;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  return !processGroupAlive(pid);
}

async function killProcessGroupAndWait(pid, timeoutMs = 3000) {
  if (!pid) return true;
  if (processGroupAlive(pid)) {
    try { process.kill(-pid, "SIGTERM"); } catch { /* already gone */ }
    if (await waitForProcessGroupExit(pid, Math.floor(timeoutMs / 2))) return true;
    try { process.kill(-pid, "SIGKILL"); } catch { /* already gone */ }
  }
  return waitForProcessGroupExit(pid, Math.ceil(timeoutMs / 2));
}

async function controllerCall(controller, argv, timeout = 45000, controlSecret = null) {
  const env = controlSecret ? { ...process.env, FEATURE_ORCHESTRATOR_CONTROL_SECRET: controlSecret } : process.env;
  const child = spawn(process.execPath, [controller, ...argv], { detached: true, stdio: ["ignore", "pipe", "pipe"], env });
  let stdout = "";
  let stderr = "";
  let timedOut = false;
  child.stdout.on("data", (chunk) => { stdout += chunk; });
  child.stderr.on("data", (chunk) => { stderr += chunk; });
  const exitPromise = new Promise((resolve, reject) => {
    child.once("error", reject);
    child.once("close", (code, signal) => resolve({ code, signal }));
  });
  const timer = setTimeout(() => {
    timedOut = true;
    void killProcessGroupAndWait(child.pid);
  }, timeout);
  const result = await exitPromise.finally(() => clearTimeout(timer));
  if (timedOut) {
    await killProcessGroupAndWait(child.pid);
    throw new Error(`${argv[0]} timed out after ${timeout}ms; controller process group termination was requested`);
  }
  if (result.code !== 0) throw new Error(`${argv[0]} failed: ${(stderr || stdout || "controller failed").trim()}`);
  return stdout.trim();
}

async function controllerCallBestEffort(controller, argv, timeout = 45000, controlSecret = null) {
  try {
    await controllerCall(controller, argv, timeout, controlSecret);
    return true;
  } catch {
    return false;
  }
}

async function beginExecution(controller, envelope, session, hash, controlSecret) {
  return controllerCall(controller, [
    "begin-dispatch-execution",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--envelope-sha256", hash,
    "--adapter-pid", String(process.pid),
    "--control-secret-sha256", sha256(controlSecret)
  ]);
}

async function recordExecutionFailure(controller, envelope, session, controlSecret, processGroupEmpty, detail) {
  return controllerCallBestEffort(controller, [
    "record-dispatch-execution-failure",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--process-group-empty", processGroupEmpty ? "true" : "false",
    "--detail", detail
  ], 45000, controlSecret);
}

async function ack(controller, envelope, session, hash, controlSecret, childPid, childPidStart, artifactPaths) {
  return controllerCall(controller, [
    "record-dispatch-ack",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--envelope-sha256", hash,
    "--child-pid", String(childPid),
    "--child-pgid", String(childPid),
    "--child-pid-start", String(childPidStart ?? ""),
    "--supervision-contract", "adapter-v1",
    "--child-log", artifactPaths.childLog,
    "--child-stderr", artifactPaths.childStderr,
    "--control-file", artifactPaths.controlFile,
    "--ingestion-file", artifactPaths.ingestionFile
  ], 45000, controlSecret);
}

async function inspectExecution(controller, envelope, session, controlSecret) {
  try {
    const stdout = await controllerCall(controller, [
      "inspect-dispatch-execution",
      "--run", envelope.run_id,
      "--node", envelope.node_id,
      "--dispatch-id", envelope.dispatch_id,
      "--session", session
    ], 45000, controlSecret);
    return JSON.parse(stdout.trim().split(/\r?\n/).at(-1));
  } catch {
    return null;
  }
}

async function inspectExecutionWithRetry(controller, envelope, session, controlSecret, attempts = 3) {
  for (let attempt = 0; attempt < attempts; attempt += 1) {
    const inspection = await inspectExecution(controller, envelope, session, controlSecret);
    if (inspection) return inspection;
    if (attempt + 1 < attempts) await new Promise((resolve) => setTimeout(resolve, 250));
  }
  return null;
}

async function heartbeat(controller, envelope, session, controlSecret, streamOffset) {
  return controllerCallBestEffort(controller, [
    "record-heartbeat",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--stream-offset", String(streamOffset)
  ], 45000, controlSecret);
}

async function recordChildExit(controller, envelope, session, controlSecret, exitCode, signal, processGroupEmpty) {
  const argv = [
    "record-dispatch-child-exit",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--process-group-empty", processGroupEmpty ? "true" : "false"
  ];
  if (exitCode !== null && exitCode !== undefined) argv.push("--exit-code", String(exitCode));
  if (signal) argv.push("--signal", String(signal));
  for (let attempt = 0; attempt < 3; attempt += 1) {
    if (await controllerCallBestEffort(controller, argv, 45000, controlSecret)) return true;
    if (attempt + 1 < 3) await new Promise((resolve) => setTimeout(resolve, 250 * (attempt + 1)));
  }
  return false;
}

function adapterScriptDir() {
  return path.dirname(fileURLToPath(import.meta.url));
}

function seatLivenessScript() {
  return path.join(adapterScriptDir(), "..", "..", "..", "scripts", "seat-liveness.sh");
}

function seatLiveness(argv) {
  const result = spawnSync("bash", [seatLivenessScript(), ...argv], { encoding: "utf8", timeout: 10000 });
  return result.status === 0;
}

function seatContextFor(envelope, deadlineAt) {
  const seat = `orc-${sha256(`${envelope.run_id}:${envelope.node_id}:${envelope.dispatch_id}`).slice(0, 32)}`;
  const runDir = path.join(path.dirname(envelope.receipt_path), "adapter-liveness");
  const deadlineMs = deadlineAt ? Math.max(1, new Date(deadlineAt).getTime() - Date.now()) : 21600000;
  const initialized = seatLiveness([
    "init",
    "--run-dir", runDir,
    "--seat", seat,
    "--harness", "claude",
    "--role", "orchestrated-child",
    "--writable", "true",
    "--side-effecting", "true",
    "--idle-timeout-ms", "1800000",
    "--deadline-ms", String(deadlineMs),
    "--artifact-path", envelope.receipt_path
  ]);
  return { seat, runDir, initialized };
}

const streamOffsetCache = new Map();

function streamOffset(logFile, session = null) {
  const cached = streamOffsetCache.get(logFile) ?? { offset: 0, validOffset: 0 };
  let bytes;
  let fd = null;
  try {
    fd = fs.openSync(logFile, "r");
    const size = fs.fstatSync(fd).size;
    if (size < cached.offset) Object.assign(cached, { offset: 0, validOffset: 0 });
    const buffer = Buffer.alloc(Math.max(0, size - cached.offset));
    const bytesRead = fs.readSync(fd, buffer, 0, buffer.length, cached.offset);
    bytes = buffer.subarray(0, bytesRead);
    fs.closeSync(fd);
    fd = null;
  } catch {
    if (fd !== null) {
      try { fs.closeSync(fd); } catch { /* already closed */ }
    }
    return cached.validOffset;
  }
  let lineStart = 0;
  while (lineStart < bytes.length) {
    const newline = bytes.indexOf(10, lineStart);
    if (newline < 0) break;
    const line = bytes.subarray(lineStart, newline).toString("utf8");
    const absoluteEnd = cached.offset + newline + 1;
    if (line.trim()) {
      try {
        const event = JSON.parse(line);
        if (event && typeof event === "object" && typeof event.type === "string" && (session === null || event.session_id === undefined || event.session_id === session)) {
          cached.validOffset = absoluteEnd;
        }
      } catch { /* noise is not heartbeat evidence */ }
    }
    lineStart = newline + 1;
  }
  cached.offset += lineStart;
  streamOffsetCache.set(logFile, cached);
  return cached.validOffset;
}

function signalChildGroup(child, signal) {
  if (!child.pid) return;
  try { process.kill(-child.pid, signal); } catch {
    try { child.kill(signal); } catch { /* already exited */ }
  }
}

function childExited(child) {
  return child.exitCode !== null || child.signalCode !== null;
}

async function terminateChildAndVerify(child, timeoutMs = 3000) {
  const pgid = child.pid;
  if (!pgid) return true;
  const directAndGroupExited = () => childExited(child) && !processGroupAlive(pgid);
  if (directAndGroupExited()) return true;
  signalChildGroup(child, "SIGTERM");
  const termDeadline = Date.now() + Math.floor(timeoutMs / 2);
  while (Date.now() < termDeadline) {
    if (directAndGroupExited()) return true;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  if (directAndGroupExited()) return true;
  signalChildGroup(child, "SIGKILL");
  const killDeadline = Date.now() + Math.ceil(timeoutMs / 2);
  while (Date.now() < killDeadline) {
    if (directAndGroupExited()) return true;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  return directAndGroupExited();
}

function sessionEvidenceInLog(logFile, session) {
  if (!fs.existsSync(logFile)) return false;
  for (const line of fs.readFileSync(logFile, "utf8").split(/\r?\n/)) {
    if (!line.trim()) continue;
    try {
      const event = JSON.parse(line);
      if (event.type === "system" && event.subtype === "init" && event.session_id === session) return true;
    } catch {
      // Non-JSON output is startup noise; only an exact stream-json init event is evidence.
    }
  }
  return false;
}

function ingestionEvidenceInFile(file, envelope, session, envelopeHash) {
  try {
    const proof = JSON.parse(fs.readFileSync(file, "utf8"));
    return proof.schema_version === 1
      && proof.kind === "orchestrated-child-ingestion"
      && proof.run_id === envelope.run_id
      && proof.node_id === envelope.node_id
      && proof.dispatch_id === envelope.dispatch_id
      && proof.envelope_sha256 === envelopeHash
      && proof.adapter_session === session
      && typeof proof.started_at === "string"
      && !Number.isNaN(Date.parse(proof.started_at));
  } catch {
    return false;
  }
}

async function waitForIngestionEvidence(child, file, envelope, session, envelopeHash, timeoutMs = 120000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (ingestionEvidenceInFile(file, envelope, session, envelopeHash)) return;
    if (childExited(child)) throw new Error(`claude exited before one-shot ingestion evidence appeared (exit ${child.exitCode}); inspect ${file}`);
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  throw new Error(`timed out waiting for exact one-shot ingestion evidence in ${file}`);
}

async function waitForSessionEvidence(child, logFile, session, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (sessionEvidenceInLog(logFile, session)) return;
    if (childExited(child)) throw new Error(`claude exited before session evidence appeared (exit ${child.exitCode}); inspect ${logFile}`);
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  throw new Error(`timed out waiting for exact Claude stream-json init evidence in ${logFile}`);
}

function failurePayload(kind, envelope, session, pid, logFile, error, extra = {}) {
  return { ok: false, kind, schema_version: 1, run_id: envelope.run_id, node_id: envelope.node_id, dispatch_id: envelope.dispatch_id, session, pid, claude_log: logFile, error: String(error.message || error), ...extra };
}

async function superviseChild(child, controller, envelope, session, controlSecret, logFile, deadlineAt = null, seat = null) {
  const heartbeatMs = Number(process.env.FEATURE_ORCHESTRATOR_ADAPTER_HEARTBEAT_MS ?? "60000");
  const interval = Number.isFinite(heartbeatMs) ? Math.max(1000, heartbeatMs) : 60000;
  let lastHeartbeat = Date.now();
  let lastHeartbeatOffset = streamOffset(logFile, session);
  let deadlineTerminated = false;
  let deadlineProcessGroupEmpty = true;
  let heartbeatTransportFailures = 0;
  while (!childExited(child)) {
    await new Promise((resolve) => setTimeout(resolve, 1000));
    if (deadlineAt && Date.now() > new Date(deadlineAt).getTime()) {
      deadlineTerminated = true;
      deadlineProcessGroupEmpty = await terminateChildAndVerify(child, 5000);
      break;
    }
    const currentOffset = streamOffset(logFile, session);
    if (Date.now() - lastHeartbeat >= interval && currentOffset > lastHeartbeatOffset) {
      if (seat?.initialized) seatLiveness(["heartbeat", "--run-dir", seat.runDir, "--seat", seat.seat]);
      const recorded = await heartbeat(controller, envelope, session, controlSecret, currentOffset);
      if (recorded) {
        lastHeartbeat = Date.now();
        lastHeartbeatOffset = currentOffset;
      } else heartbeatTransportFailures += 1;
    }
  }
  const exitCode = child.exitCode;
  const signal = child.signalCode ?? null;
  const normalProcessGroupEmpty = deadlineTerminated ? null : await waitForProcessGroupExit(child.pid, 250);
  const processGroupEmpty = deadlineTerminated ? deadlineProcessGroupEmpty : normalProcessGroupEmpty;
  const terminationKnown = !deadlineTerminated || deadlineProcessGroupEmpty;
  if (seat?.initialized && terminationKnown) seatLiveness(["sweep", "--run-dir", seat.runDir, "--seat", seat.seat, "--exited", "true", "--exit-code", String(exitCode ?? 1)]);
  const exitRecorded = terminationKnown ? await recordChildExit(controller, envelope, session, controlSecret, exitCode, signal, processGroupEmpty) : false;
  return {
    exit_code: exitCode,
    signal,
    deadline_terminated: deadlineTerminated,
    process_group_empty: processGroupEmpty,
    heartbeat_transport_failures: heartbeatTransportFailures,
    seat_liveness_initialized: Boolean(seat?.initialized),
    child_exit_recorded: exitRecorded
  };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.envelope || !args.controller || !args.harness) throw new Error("requires --envelope, --controller, and --harness");
  if (!["claude-code", "print-command"].includes(args.harness)) throw new Error("harness must be claude-code or print-command");
  const bytes = fs.readFileSync(args.envelope, "utf8");
  const envelopeHash = sha256(bytes);
  if (args.expected_sha256 && args.expected_sha256 !== envelopeHash) throw new Error(`envelope hash mismatch: expected ${args.expected_sha256}, actual ${envelopeHash}`);
  const envelope = JSON.parse(bytes);
  if (envelope.kind !== "dispatch-envelope" || envelope.schema_version !== 1) throw new Error("not a schema v1 dispatch envelope");
  if (envelope.harness_invoke?.skill !== "soleur:one-shot") throw new Error("envelope does not invoke soleur:one-shot");
  const session = crypto.randomUUID();
  const controlSecret = crypto.randomBytes(32).toString("hex");
  const controlFile = controlFileFor(bytes, envelopeHash, envelope, session);
  const ingestionFile = `${envelope.receipt_path}.ingestion.json`;
  const prompt = `/soleur:one-shot --orchestrated-child --orchestrator-adapter-env-contract soleur-orchestrator-env-v1 -- ${briefText(envelope)}`;
  const command = ["claude", ["--session-id", session, "--output-format", "stream-json", "--verbose", "-p", prompt]];
  if (args.harness === "print-command") {
    writeMachineLine({ ok: true, kind: "dispatch-adapter-plan", schema_version: 1, harness: args.harness, session, envelope_sha256: envelopeHash, control_file: controlFile, ingestion_file: ingestionFile, command: { executable: command[0], args: command[1] } });
    return;
  }

  try {
    await beginExecution(args.controller, envelope, session, envelopeHash, controlSecret);
  } catch (error) {
    const inspection = await inspectExecutionWithRetry(args.controller, envelope, session, controlSecret);
    const lease = inspection?.lease;
    const recovered = Boolean(inspection?.correlated)
      && lease?.state === "starting"
      && lease?.dispatch_id === envelope.dispatch_id
      && lease?.session === session
      && lease?.envelope_sha256 === envelopeHash
      && lease?.adapter_pid === process.pid
      && lease?.control_secret_sha256 === sha256(controlSecret);
    if (!recovered) {
      writeMachineLine(failurePayload("dispatch-adapter-lease-failure", envelope, session, null, null, error, { inspection }));
      process.exit(1);
    }
  }

  const preSpawnInspection = await inspectExecution(args.controller, envelope, session, controlSecret);
  const preSpawnLease = preSpawnInspection?.lease;
  if (!preSpawnInspection?.correlated || preSpawnLease?.state !== "starting" || preSpawnLease?.adapter_pid !== process.pid || preSpawnLease?.control_secret_sha256 !== sha256(controlSecret)) {
    writeMachineLine(failurePayload("dispatch-adapter-lease-fencing-failure", envelope, session, null, null, new Error("lease changed before child spawn"), { inspection: preSpawnInspection }));
    process.exit(1);
  }

  const logFile = `${args.envelope}.claude-stream.jsonl`;
  const stderrFile = `${args.envelope}.claude-stderr.log`;
  const outFd = fs.openSync(logFile, "w", 0o600);
  const errFd = fs.openSync(stderrFile, "w", 0o600);
  const child = spawn(command[0], command[1], { detached: true, stdio: ["ignore", outFd, errFd], env: { ...process.env, SOLEUR_ORCHESTRATOR_INGESTION_PATH: ingestionFile, SOLEUR_ORCHESTRATOR_ADAPTER_SESSION: session, SOLEUR_ORCHESTRATOR_ENVELOPE_FILE: controlFile, SOLEUR_ORCHESTRATOR_ENVELOPE_SHA256: envelopeHash } });
  fs.closeSync(outFd);
  fs.closeSync(errFd);
  child.on("error", () => { /* waitForSessionEvidence classifies startup failure below */ });
  try {
    await new Promise((resolve, reject) => {
      child.once("spawn", resolve);
      child.once("error", reject);
    });
  } catch (error) {
    await recordExecutionFailure(args.controller, envelope, session, controlSecret, true, String(error.message || error));
    writeMachineLine(failurePayload("dispatch-adapter-startup-failure", envelope, session, child.pid ?? null, logFile, error, { process_group_empty: true, claude_stderr: stderrFile }));
    process.exit(1);
  }
  const childPidStart = processStartToken(child.pid);
  try {
    await waitForSessionEvidence(child, logFile, session);
    const ingestionTimeoutMs = Number(process.env.FEATURE_ORCHESTRATOR_ADAPTER_INGESTION_TIMEOUT_MS ?? "120000");
    await waitForIngestionEvidence(child, ingestionFile, envelope, session, envelopeHash, Number.isFinite(ingestionTimeoutMs) ? Math.max(1, ingestionTimeoutMs) : 120000);
  } catch (error) {
    const processGroupEmpty = await terminateChildAndVerify(child);
    await recordExecutionFailure(args.controller, envelope, session, controlSecret, processGroupEmpty, String(error.message || error));
    writeMachineLine(failurePayload("dispatch-adapter-startup-failure", envelope, session, child.pid, logFile, error, { process_group_empty: processGroupEmpty, claude_stderr: stderrFile }));
    process.exit(1);
  }
  let acceptedAck = null;
  try {
    const startupGraceMs = Number(process.env.FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS ?? "1500");
    await new Promise((resolve) => setTimeout(resolve, Number.isFinite(startupGraceMs) ? Math.max(0, startupGraceMs) : 1500));
    const ackOutput = await ack(args.controller, envelope, session, envelopeHash, controlSecret, child.pid, childPidStart, { childLog: logFile, childStderr: stderrFile, controlFile, ingestionFile });
    acceptedAck = JSON.parse(ackOutput);
    writeMachineLine({ ok: true, kind: "dispatch-adapter-acceptance", schema_version: 1, harness: args.harness, session, pid: child.pid, envelope_sha256: envelopeHash, control_file: controlFile, ingestion_file: ingestionFile, claude_log: logFile, claude_stderr: stderrFile, ack: acceptedAck });
  } catch (error) {
    const inspection = await inspectExecutionWithRetry(args.controller, envelope, session, controlSecret);
    if (inspection?.correlated && inspection?.dispatch_ack?.dispatch_id === envelope.dispatch_id && inspection?.dispatch_ack?.session === session && inspection?.node_state === "active") {
      acceptedAck = { ...inspection.dispatch_ack, deadline_at: inspection.deadline_at };
      writeMachineLine({ ok: true, kind: "dispatch-adapter-acceptance", schema_version: 1, harness: args.harness, session, pid: child.pid, envelope_sha256: envelopeHash, control_file: controlFile, ingestion_file: ingestionFile, claude_log: logFile, claude_stderr: stderrFile, ack: acceptedAck, recovered_after_ambiguous_ack: true });
    } else {
      const processGroupEmpty = await terminateChildAndVerify(child);
      await recordExecutionFailure(args.controller, envelope, session, controlSecret, processGroupEmpty, String(error.message || error));
      writeMachineLine(failurePayload("dispatch-adapter-ack-failure", envelope, session, child.pid, logFile, error, { process_group_empty: processGroupEmpty, claude_stderr: stderrFile, inspection }));
      process.exit(1);
    }
  }
  const seat = seatContextFor(envelope, acceptedAck?.deadline_at ?? null);
  const exitEvidence = await superviseChild(child, args.controller, envelope, session, controlSecret, logFile, acceptedAck?.deadline_at ?? null, seat);
  if (exitEvidence.deadline_terminated && !exitEvidence.process_group_empty) {
    writeMachineLine({ ok: false, kind: "dispatch-adapter-termination-unverified", schema_version: 1, run_id: envelope.run_id, node_id: envelope.node_id, dispatch_id: envelope.dispatch_id, session, pid: child.pid, claude_log: logFile, claude_stderr: stderrFile, ...exitEvidence });
    process.exit(1);
  }
  if (!exitEvidence.child_exit_recorded) {
    writeMachineLine({ ok: false, kind: "dispatch-adapter-child-exit-journal-failure", schema_version: 1, run_id: envelope.run_id, node_id: envelope.node_id, dispatch_id: envelope.dispatch_id, session, pid: child.pid, claude_log: logFile, claude_stderr: stderrFile, ...exitEvidence });
    process.exit(1);
  }
  writeMachineLine({ ok: true, kind: "dispatch-adapter-child-exit", schema_version: 1, run_id: envelope.run_id, node_id: envelope.node_id, dispatch_id: envelope.dispatch_id, session, pid: child.pid, claude_log: logFile, claude_stderr: stderrFile, ...exitEvidence });
}

main().catch((error) => {
  process.stderr.write(`${error.stack || error.message}\n`);
  process.exit(1);
});
