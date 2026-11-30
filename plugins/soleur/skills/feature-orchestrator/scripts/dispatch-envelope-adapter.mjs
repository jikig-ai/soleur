#!/usr/bin/env node
import fs from "node:fs";
import crypto from "node:crypto";
import { spawn, spawnSync } from "node:child_process";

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
  fs.writeFileSync(tmp, bytes);
  fs.renameSync(tmp, file);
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

function controlFileFor(bytes, hash) {
  const file = `/tmp/soleur-orchestrated-envelope-${hash}.json`;
  writeAtomic(file, bytes);
  return file;
}

function controllerCall(controller, argv, timeout = 45000) {
  const result = spawnSync(process.execPath, [controller, ...argv], { encoding: "utf8", timeout });
  if (result.status !== 0) throw new Error(`${argv[0]} failed: ${(result.stderr || result.stdout || "controller failed").trim()}`);
  return result.stdout.trim();
}

function controllerCallBestEffort(controller, argv) {
  try {
    controllerCall(controller, argv);
    return true;
  } catch {
    return false;
  }
}

function beginExecution(controller, envelope, session, hash) {
  return controllerCall(controller, [
    "begin-dispatch-execution",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--envelope-sha256", hash,
    "--adapter-pid", String(process.pid)
  ]);
}

function recordExecutionFailure(controller, envelope, session, terminationVerified, detail) {
  return controllerCallBestEffort(controller, [
    "record-dispatch-execution-failure",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--termination-verified", terminationVerified ? "true" : "false",
    "--detail", detail
  ]);
}

function ack(controller, envelope, session, hash) {
  return controllerCall(controller, [
    "record-dispatch-ack",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session,
    "--envelope-sha256", hash
  ]);
}

function heartbeat(controller, envelope, session) {
  return controllerCallBestEffort(controller, [
    "record-heartbeat",
    "--run", envelope.run_id,
    "--node", envelope.node_id,
    "--dispatch-id", envelope.dispatch_id,
    "--session", session
  ]);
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
  if (childExited(child)) return true;
  signalChildGroup(child, "SIGTERM");
  const termDeadline = Date.now() + Math.floor(timeoutMs / 2);
  while (Date.now() < termDeadline) {
    if (childExited(child)) return true;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  if (childExited(child)) return true;
  signalChildGroup(child, "SIGKILL");
  const killDeadline = Date.now() + Math.ceil(timeoutMs / 2);
  while (Date.now() < killDeadline) {
    if (childExited(child)) return true;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  return childExited(child);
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
      && proof.adapter_session === session;
  } catch {
    return false;
  }
}

async function waitForIngestionEvidence(child, file, envelope, session, envelopeHash, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (ingestionEvidenceInFile(file, envelope, session, envelopeHash)) return;
    if (childExited(child)) throw new Error(`claude exited before one-shot ingestion evidence appeared (exit ${child.exitCode}); inspect ${file}`);
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  throw new Error(`timed out waiting for exact one-shot ingestion evidence in ${file}`);
}

async function waitForSessionEvidence(child, logFile, session, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (sessionEvidenceInLog(logFile, session)) return;
    if (childExited(child)) throw new Error(`claude exited before session evidence appeared (exit ${child.exitCode}); inspect ${logFile}`);
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  throw new Error(`timed out waiting for exact Claude stream-json init evidence in ${logFile}`);
}

function failurePayload(kind, envelope, session, pid, logFile, error, extra = {}) {
  return { ok: false, kind, schema_version: 1, run_id: envelope.run_id, node_id: envelope.node_id, dispatch_id: envelope.dispatch_id, session, pid, claude_log: logFile, error: String(error.message || error), ...extra };
}

async function superviseChild(child, controller, envelope, session, logFile) {
  const heartbeatMs = Number(process.env.FEATURE_ORCHESTRATOR_ADAPTER_HEARTBEAT_MS ?? "60000");
  const interval = Number.isFinite(heartbeatMs) ? Math.max(1000, heartbeatMs) : 60000;
  let lastHeartbeat = Date.now();
  while (!childExited(child)) {
    await new Promise((resolve) => setTimeout(resolve, 100));
    if (Date.now() - lastHeartbeat >= interval) {
      heartbeat(controller, envelope, session);
      lastHeartbeat = Date.now();
    }
  }
  return {
    exit_code: child.exitCode,
    signal: child.signalCode ?? null,
    final_heartbeat_recorded: heartbeat(controller, envelope, session)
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
  const controlFile = controlFileFor(bytes, envelopeHash);
  const session = crypto.randomUUID();
  const ingestionFile = `${envelope.receipt_path}.ingestion.json`;
  const prompt = `/soleur:one-shot --orchestrated-child --orchestrator-envelope-file ${controlFile} --orchestrator-envelope-sha256 ${envelopeHash} --orchestrator-adapter-session ${session} --orchestrator-ingestion-path ${ingestionFile} -- ${briefText(envelope)}`;
  const command = ["claude", ["--session-id", session, "--output-format", "stream-json", "--verbose", "-p", prompt]];
  if (args.harness === "print-command") {
    process.stdout.write(`${JSON.stringify({ ok: true, kind: "dispatch-adapter-plan", schema_version: 1, harness: args.harness, session, envelope_sha256: envelopeHash, control_file: controlFile, ingestion_file: ingestionFile, command: { executable: command[0], args: command[1] } })}\n`);
    return;
  }

  try {
    beginExecution(args.controller, envelope, session, envelopeHash);
  } catch (error) {
    process.stdout.write(`${JSON.stringify(failurePayload("dispatch-adapter-lease-failure", envelope, session, null, null, error))}\n`);
    process.exit(1);
  }

  const logFile = `${args.envelope}.claude-stream.jsonl`;
  const outFd = fs.openSync(logFile, "w");
  const child = spawn(command[0], command[1], { detached: true, stdio: ["ignore", outFd, outFd], env: { ...process.env, SOLEUR_ORCHESTRATOR_INGESTION_PATH: ingestionFile, SOLEUR_ORCHESTRATOR_ADAPTER_SESSION: session, SOLEUR_ORCHESTRATOR_RUN_ID: envelope.run_id, SOLEUR_ORCHESTRATOR_NODE_ID: envelope.node_id, SOLEUR_ORCHESTRATOR_DISPATCH_ID: envelope.dispatch_id, SOLEUR_ORCHESTRATOR_ENVELOPE_SHA256: envelopeHash } });
  fs.closeSync(outFd);
  child.on("error", () => { /* waitForSessionEvidence classifies startup failure below */ });
  try {
    await new Promise((resolve, reject) => {
      child.once("spawn", resolve);
      child.once("error", reject);
    });
  } catch (error) {
    recordExecutionFailure(args.controller, envelope, session, true, String(error.message || error));
    process.stdout.write(`${JSON.stringify(failurePayload("dispatch-adapter-startup-failure", envelope, session, child.pid ?? null, logFile, error, { termination_verified: true }))}\n`);
    process.exit(1);
  }
  try {
    await waitForSessionEvidence(child, logFile, session);
    const ingestionTimeoutMs = Number(process.env.FEATURE_ORCHESTRATOR_ADAPTER_INGESTION_TIMEOUT_MS ?? "10000");
    await waitForIngestionEvidence(child, ingestionFile, envelope, session, envelopeHash, Number.isFinite(ingestionTimeoutMs) ? Math.max(1, ingestionTimeoutMs) : 10000);
  } catch (error) {
    const terminationVerified = await terminateChildAndVerify(child);
    recordExecutionFailure(args.controller, envelope, session, terminationVerified, String(error.message || error));
    process.stdout.write(`${JSON.stringify(failurePayload("dispatch-adapter-startup-failure", envelope, session, child.pid, logFile, error, { termination_verified: terminationVerified }))}\n`);
    process.exit(1);
  }
  try {
    const startupGraceMs = Number(process.env.FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS ?? "1500");
    await new Promise((resolve) => setTimeout(resolve, Number.isFinite(startupGraceMs) ? Math.max(0, startupGraceMs) : 1500));
    if (childExited(child)) throw new Error(`claude exited before dispatch acknowledgment (exit ${child.exitCode}); inspect ${logFile}`);
    const ackOutput = ack(args.controller, envelope, session, envelopeHash);
    process.stdout.write(`${JSON.stringify({ ok: true, kind: "dispatch-adapter-acceptance", schema_version: 1, harness: args.harness, session, pid: child.pid, envelope_sha256: envelopeHash, control_file: controlFile, ingestion_file: ingestionFile, claude_log: logFile, ack: JSON.parse(ackOutput) })}\n`);
  } catch (error) {
    const terminationVerified = await terminateChildAndVerify(child);
    recordExecutionFailure(args.controller, envelope, session, terminationVerified, String(error.message || error));
    process.stdout.write(`${JSON.stringify(failurePayload("dispatch-adapter-ack-failure", envelope, session, child.pid, logFile, error, { termination_verified: terminationVerified }))}\n`);
    process.exit(1);
  }
  const exitEvidence = await superviseChild(child, args.controller, envelope, session, logFile);
  process.stdout.write(`${JSON.stringify({ ok: true, kind: "dispatch-adapter-child-exit", schema_version: 1, run_id: envelope.run_id, node_id: envelope.node_id, dispatch_id: envelope.dispatch_id, session, pid: child.pid, claude_log: logFile, ...exitEvidence })}\n`);
}

main().catch((error) => {
  process.stderr.write(`${error.stack || error.message}\n`);
  process.exit(1);
});
