#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { spawn } from "node:child_process";

function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 1) {
    if (!argv[i].startsWith("--")) continue;
    args[argv[i].slice(2).replaceAll("-", "_")] = argv[i + 1];
    i += 1;
  }
  return args;
}

function readControllerOutput(file) {
  const text = fs.readFileSync(file, "utf8").trim();
  const payload = JSON.parse(text.split("\n").at(-1));
  if (!Array.isArray(payload.dispatch_envelopes)) throw new Error("controller output has no dispatch envelopes");
  return payload.dispatch_envelopes;
}

function invokeChild(child, envelope, extraEnv = {}) {
  return new Promise((resolve, reject) => {
    const started = new Date();
    const proc = spawn(process.execPath, [child, ...envelope.harness_invoke.args], { stdio: ["ignore", "pipe", "pipe"], env: { ...process.env, ...extraEnv } });
    let stdout = "";
    let stderr = "";
    proc.stdout.on("data", (chunk) => { stdout += chunk; });
    proc.stderr.on("data", (chunk) => { stderr += chunk; });
    proc.on("error", reject);
    proc.on("close", (code) => {
      resolve({ node_id: envelope.node_id, pid: proc.pid, started_at: started.toISOString(), finished_at: new Date().toISOString(), exit_code: code, stdout: stdout.trim(), stderr: stderr.trim(), receipt_path: envelope.receipt_path });
    });
  });
}

function overlaps(a, b) {
  return new Date(a.started_at) < new Date(b.finished_at) && new Date(b.started_at) < new Date(a.finished_at);
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.controller_output || !args.child || !args.summary) throw new Error("requires --controller-output, --child, and --summary");
  const mode = args.mode ?? "sequential";
  if (!["sequential", "parallel"].includes(mode)) throw new Error("mode must be sequential or parallel");
  const envelopes = readControllerOutput(args.controller_output);
  const child = path.resolve(args.child);
  const runs = [];
  if (mode === "parallel") {
    const barrierEnv = args.barrier_dir ? { MOCK_BARRIER_DIR: path.resolve(args.barrier_dir) } : {};
    runs.push(...await Promise.all(envelopes.map((envelope) => invokeChild(child, envelope, barrierEnv))));
  } else {
    for (const envelope of envelopes) runs.push(await invokeChild(child, envelope));
  }
  const failures = runs.filter((run) => run.exit_code !== 0);
  const overlapObserved = runs.some((a, i) => runs.some((b, j) => i !== j && overlaps(a, b)));
  const parallelObserved = mode === "parallel" && overlapObserved;
  const summary = {
    schema_version: 1,
    kind: "feature-orchestrator-mock-harness-prototype",
    mode,
    parallel_observed: parallelObserved,
    overlap_observed: overlapObserved,
    parallel_unavailable_reason: mode === "parallel" && !parallelObserved ? "mock children did not overlap" : null,
    sequential_fallback: !parallelObserved,
    harness_direct_skill_invocation: false,
    envelope_count: envelopes.length,
    children: runs,
    occupancy: { reserved_before: envelopes.length, released_after_receipts_required: true },
    failures
  };
  fs.mkdirSync(path.dirname(path.resolve(args.summary)), { recursive: true });
  fs.writeFileSync(args.summary, `${JSON.stringify(summary)}\n`);
  process.stdout.write(`${JSON.stringify(summary)}\n`);
  if (failures.length) process.exit(1);
}

main().catch((error) => {
  console.error(error.stack || error.message);
  process.exit(1);
});
