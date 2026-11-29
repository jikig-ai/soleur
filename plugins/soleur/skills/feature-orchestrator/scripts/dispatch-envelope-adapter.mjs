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

function skillArgsText(envelope) {
  const args = envelope.harness_invoke?.args;
  if (!Array.isArray(args) || args.some((item) => typeof item !== "string")) throw new Error("envelope harness_invoke.args must be a string array");
  return args.join(" ");
}

function ack(controller, envelope, session, hash) {
  const result = spawnSync(process.execPath, [controller, "record-dispatch-ack", "--run", envelope.run_id, "--node", envelope.node_id, "--dispatch-id", envelope.dispatch_id, "--session", session, "--envelope-sha256", hash], { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) throw new Error(`dispatch acknowledgment failed: ${(result.stderr || result.stdout || "controller failed").trim()}`);
  return result.stdout.trim();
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
  const prompt = `/soleur:one-shot ${skillArgsText(envelope)}`;
  const command = ["claude", ["--session-id", session, "-p", prompt]];
  if (args.harness === "print-command") {
    process.stdout.write(`${JSON.stringify({ ok: true, kind: "dispatch-adapter-plan", schema_version: 1, harness: args.harness, session, envelope_sha256: envelopeHash, command: { executable: command[0], args: command[1] } })}\n`);
    return;
  }
  const child = spawn(command[0], command[1], { detached: true, stdio: "ignore" });
  child.on("error", (error) => {
    process.stderr.write(`${error.stack || error.message}\n`);
    process.exit(1);
  });
  await new Promise((resolve, reject) => {
    child.once("spawn", resolve);
    child.once("error", reject);
  });
  child.unref();
  const ackOutput = ack(args.controller, envelope, session, envelopeHash);
  process.stdout.write(`${JSON.stringify({ ok: true, kind: "dispatch-adapter-acceptance", schema_version: 1, harness: args.harness, session, pid: child.pid, envelope_sha256: envelopeHash, ack: JSON.parse(ackOutput) })}\n`);
}

main().catch((error) => {
  process.stderr.write(`${error.stack || error.message}\n`);
  process.exit(1);
});
