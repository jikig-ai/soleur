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
  return args.slice(separator + 1).join(" ");
}

function controlFileFor(bytes, hash) {
  const file = `/tmp/soleur-orchestrated-envelope-${hash}.json`;
  writeAtomic(file, bytes);
  return file;
}

function ack(controller, envelope, session, hash) {
  const result = spawnSync(process.execPath, [controller, "record-dispatch-ack", "--run", envelope.run_id, "--node", envelope.node_id, "--dispatch-id", envelope.dispatch_id, "--session", session, "--envelope-sha256", hash], { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) throw new Error(`dispatch acknowledgment failed: ${(result.stderr || result.stdout || "controller failed").trim()}`);
  return result.stdout.trim();
}

function preflightController(controller, envelope) {
  const result = spawnSync(process.execPath, [controller, "status", "--run", envelope.run_id, "--json"], { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) throw new Error(`controller preflight failed before child spawn: ${(result.stderr || result.stdout || "controller failed").trim()}`);
}

function terminateChild(child) {
  if (!child.pid) return;
  try { process.kill(-child.pid, "SIGTERM"); } catch { try { child.kill("SIGTERM"); } catch { /* already exited */ } }
}

async function waitForSessionEvidence(child, logFile, session, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  const needle = `"session_id":"${session}"`;
  while (Date.now() < deadline) {
    if (fs.existsSync(logFile) && fs.readFileSync(logFile, "utf8").includes(needle)) return;
    if (child.exitCode !== null) throw new Error(`claude exited before session evidence appeared (exit ${child.exitCode}); inspect ${logFile}`);
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  throw new Error(`timed out waiting for Claude session evidence in ${logFile}`);
}

function failurePayload(kind, envelope, session, pid, logFile, error) {
  return { ok: false, kind, schema_version: 1, run_id: envelope.run_id, node_id: envelope.node_id, dispatch_id: envelope.dispatch_id, session, pid, claude_log: logFile, error: String(error.message || error) };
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
  const prompt = `/soleur:one-shot --orchestrated-child --orchestrator-envelope-file ${controlFile} -- ${briefText(envelope)}`;
  const command = ["claude", ["--session-id", session, "--output-format", "stream-json", "-p", prompt]];
  if (args.harness === "print-command") {
    process.stdout.write(`${JSON.stringify({ ok: true, kind: "dispatch-adapter-plan", schema_version: 1, harness: args.harness, session, envelope_sha256: envelopeHash, control_file: controlFile, command: { executable: command[0], args: command[1] } })}\n`);
    return;
  }

  preflightController(args.controller, envelope);
  const logFile = `${args.envelope}.claude-stream.jsonl`;
  const outFd = fs.openSync(logFile, "w");
  const child = spawn(command[0], command[1], { detached: true, stdio: ["ignore", outFd, outFd] });
  fs.closeSync(outFd);
  child.on("error", () => { /* waitForSessionEvidence classifies startup failure below */ });
  await new Promise((resolve, reject) => {
    child.once("spawn", resolve);
    child.once("error", reject);
  });
  try {
    await waitForSessionEvidence(child, logFile, session);
  } catch (error) {
    terminateChild(child);
    process.stdout.write(`${JSON.stringify(failurePayload("dispatch-adapter-startup-failure", envelope, session, child.pid, logFile, error))}\n`);
    process.exit(1);
  }
  try {
    const startupGraceMs = Number(process.env.FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS ?? "1500");
    await new Promise((resolve) => setTimeout(resolve, Number.isFinite(startupGraceMs) ? Math.max(0, startupGraceMs) : 1500));
    if (child.exitCode !== null) throw new Error(`claude exited before dispatch acknowledgment (exit ${child.exitCode}); inspect ${logFile}`);
    const ackOutput = ack(args.controller, envelope, session, envelopeHash);
    child.unref();
    process.stdout.write(`${JSON.stringify({ ok: true, kind: "dispatch-adapter-acceptance", schema_version: 1, harness: args.harness, session, pid: child.pid, envelope_sha256: envelopeHash, control_file: controlFile, claude_log: logFile, ack: JSON.parse(ackOutput) })}\n`);
  } catch (error) {
    terminateChild(child);
    process.stdout.write(`${JSON.stringify(failurePayload("dispatch-adapter-ack-failure", envelope, session, child.pid, logFile, error))}\n`);
    process.exit(1);
  }
}

main().catch((error) => {
  process.stderr.write(`${error.stack || error.message}\n`);
  process.exit(1);
});
