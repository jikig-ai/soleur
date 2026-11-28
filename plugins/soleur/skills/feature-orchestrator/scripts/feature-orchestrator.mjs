#!/usr/bin/env node
// Deterministic control-plane CLI for feature-orchestrator. It validates and
// journals state; harness-mediated child execution remains outside this script.

import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { spawnSync } from "node:child_process";
import {
  canonicalGraphBytes,
  classifyEvidence,
  classifyRun,
  graphHash,
  propagateStates,
  readyNodes,
  topologicalOrder,
  validateGraph,
  validatePolicy,
} from "../lib/feature-graph.mjs";

const EXIT = {
  INTERNAL: 1,
  SCHEMA: 2,
  POLICY: 3,
  SECRET: 4,
  APPROVAL: 5,
  LOCKED: 6,
  MISSING_APPROVAL: 7,
  USAGE: 64,
};

function sha256(text) {
  return crypto.createHash("sha256").update(text, "utf8").digest("hex");
}

function stable(value) {
  if (Array.isArray(value)) return value.map(stable);
  if (value && typeof value === "object") {
    const out = {};
    for (const key of Object.keys(value).sort()) out[key] = stable(value[key]);
    return out;
  }
  return value;
}

function compact(value) {
  return JSON.stringify(stable(value));
}

function print(value) {
  process.stdout.write(`${compact(value)}\n`);
}

function fail(exit, code, message, extra = {}) {
  print({ schema_version: 1, ok: false, error: { code, message, ...extra } });
  process.exit(exit);
}

function usage() {
  fail(EXIT.USAGE, "usage", "usage: feature-orchestrator.mjs <preview|approve|run|status|stop-scheduling|record-receipt> --graph <file> --run <id> [--yes] [--json]");
}

function parseArgs(argv) {
  const [verb, ...rest] = argv;
  const args = { verb, flags: new Set() };
  for (let i = 0; i < rest.length; i += 1) {
    const token = rest[i];
    if (!token.startsWith("--")) fail(EXIT.USAGE, "usage", `unexpected positional argument ${token}`);
    const key = token.slice(2).replace(/-/g, "_");
    if (["yes", "json", "write_issues", "deadline_exceeded"].includes(key)) {
      args.flags.add(key);
    } else {
      i += 1;
      if (i >= rest.length) fail(EXIT.USAGE, "usage", `missing value for --${key.replace(/_/g, "-")}`);
      args[key] = rest[i];
    }
  }
  return args;
}

function readJsonFile(file, code = "json-read") {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch (error) {
    fail(EXIT.SCHEMA, code, `cannot read JSON ${file}: ${error.message}`);
  }
}

function stateRoot() {
  return path.resolve(process.env.FEATURE_ORCHESTRATOR_STATE_ROOT ?? ".soleur/feature-orchestrator");
}

function runDir(runId) {
  if (!/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$/.test(runId ?? "")) fail(EXIT.USAGE, "unsafe-run-id", "run id must be shell- and path-safe");
  return path.join(stateRoot(), runId);
}

function atomicWrite(file, bytes) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
  fs.writeFileSync(tmp, bytes);
  fs.renameSync(tmp, file);
}

function writeJson(file, value) {
  atomicWrite(file, `${JSON.stringify(stable(value), null, 2)}\n`);
}

function readOptionalJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}

function loadGraph(args) {
  if (!args.graph) fail(EXIT.USAGE, "usage", "--graph is required");
  const graph = readJsonFile(args.graph, "graph-read");
  const schema = validateGraph(graph);
  if (!schema.ok) fail(EXIT.SCHEMA, "schema-validation", "graph failed schema validation", { errors: schema.errors });
  return graph;
}

function validatePolicyOrExit(graph, args) {
  const maxFeatures = args.max_features === undefined ? 5 : Number(args.max_features);
  const concurrency = args.concurrency === undefined ? 2 : Number(args.concurrency);
  const policy = validatePolicy(graph, { maxFeatures, concurrency });
  if (!policy.ok) fail(EXIT.POLICY, "policy-validation", "graph failed policy validation", { errors: policy.errors });
  return { maxFeatures, concurrency };
}

function branchFor(runId, nodeId) {
  return `feat-orc-${runId.replace(/[^a-zA-Z0-9._-]+/g, "-")}-${nodeId}`.slice(0, 90);
}

function publicWrites(graph, runId, hash) {
  const siblings = graph.nodes.map((node) => node.id).sort();
  return topologicalOrder(graph).map((id) => {
    const node = graph.nodes.find((candidate) => candidate.id === id);
    const branch = branchFor(runId, id);
    const receiptPath = path.join(runDir(runId), `${id}-receipt.json`);
    const body = [
      `feature-orchestrator run: ${runId}`,
      `node: ${id}`,
      `branch: ${branch}`,
      `graph sha256: ${hash}`,
      `approved sibling set: ${siblings.join(", ")}`,
      `receipt path: ${receiptPath}`,
      "",
      "## Scope",
      node.scope,
      "",
      "## Exclusions",
      ...(node.exclusions.length ? node.exclusions.map((x) => `- ${x}`) : ["- none"]),
      "",
      "## Acceptance",
      ...node.acceptance.map((x) => `- ${x}`),
      "",
      "## Return contract",
      "The child soleur:one-shot run must close this issue from its PR, write the terminal receipt at the receipt path, and surface the machine-readable postmerge verification artifact.",
    ].join("\n");
    return {
      kind: "github-issue",
      node_id: id,
      title: `[feature-orchestrator ${runId}] ${node.title}`,
      body,
      branch,
      receipt_path: receiptPath,
    };
  });
}

function publicWriteBytes(writes) {
  return writes.map((write) => `${write.kind}\n${write.node_id}\n${write.title}\n${write.body}\n`).join("\n---\n");
}

const SECRET_PATTERNS = [
  /sk-ant-[A-Za-z0-9_-]{20,}/,
  /sk-[A-Za-z0-9]{20,}/,
  /ghp_[A-Za-z0-9_]{20,}/,
  /github_pat_[A-Za-z0-9_]{20,}/,
  /AKIA[0-9A-Z]{16}/,
  /-----BEGIN [A-Z ]*PRIVATE KEY-----/,
];

function scanPublicBytes(bytes) {
  const hits = [];
  for (const pattern of SECRET_PATTERNS) {
    if (pattern.test(bytes)) hits.push(String(pattern));
  }
  return hits;
}

function previewPayload(graph, runId, policy) {
  const hash = graphHash(graph);
  const writes = publicWrites(graph, runId, hash);
  const bytes = publicWriteBytes(writes);
  return {
    schema_version: 1,
    ok: true,
    verb: "preview",
    run_id: runId,
    graph_hash: hash,
    canonical_bytes_sha256: sha256(canonicalGraphBytes(graph)),
    public_write_hash: sha256(bytes),
    public_write_bytes: Buffer.byteLength(bytes, "utf8"),
    concurrency: policy.concurrency,
    max_features: policy.maxFeatures,
    nodes: topologicalOrder(graph),
    edges: graph.nodes.flatMap((node) => node.depends_on.map((dep) => ({ from: dep, to: node.id }))),
    public_writes: writes,
    secret_scan: { status: scanPublicBytes(bytes).length ? "fail" : "pass" },
    cost_disclosure: "Each dispatched child is a full soleur:one-shot run and consumes Anthropic/API/CI budget independently; residual active children continue after stop-scheduling.",
  };
}

function journalPath(dir) {
  return path.join(dir, "journal.json");
}

function initialJournal(graph, runId, hash, policy) {
  const nodes = {};
  for (const id of topologicalOrder(graph)) {
    nodes[id] = {
      state: "pending",
      issue: null,
      branch: branchFor(runId, id),
      worktree: null,
      pr: null,
      merge_sha: null,
      receipt_path: path.join(runDir(runId), `${id}-receipt.json`),
      evidence_class: "missing-evidence",
      depends_on: Array.isArray((graph.nodes.find((candidate) => candidate.id === id) ?? {}).depends_on) ? [...(graph.nodes.find((candidate) => candidate.id === id)).depends_on] : [],
      attempts: 0,
    };
  }
  return {
    schema_version: 1,
    run_id: runId,
    graph_hash: hash,
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
    stop_scheduling: false,
    policy,
    nodes,
    ledger: { active_slots_reserved: 0, approved_dispatch_count: 0, retry_count: 0 },
    idempotency_keys: {},
  };
}

function loadJournal(dir) {
  return readOptionalJson(journalPath(dir));
}

function saveJournal(dir, journal) {
  journal.updated_at = new Date().toISOString();
  writeJson(journalPath(dir), journal);
}

function acquireLock(dir) {
  const lock = path.join(dir, "lock");
  try {
    fs.mkdirSync(lock);
  } catch {
    const owner = readOptionalJson(path.join(lock, "owner.json"));
    let alive = false;
    if (owner?.pid) {
      try { process.kill(owner.pid, 0); alive = true; } catch { alive = false; }
    }
    if (alive) fail(EXIT.LOCKED, "lock-busy", `another feature-orchestrator process owns ${lock}`);
    fs.rmSync(lock, { recursive: true, force: true });
    fs.mkdirSync(lock);
  }
  writeJson(path.join(lock, "owner.json"), { pid: process.pid, acquired_at: new Date().toISOString() });
  return () => {
    fs.rmSync(path.join(lock, "owner.json"), { force: true });
    fs.rmSync(lock, { recursive: true, force: true });
  };
}

function ensureApproval(args, graph) {
  if (!args.run) fail(EXIT.USAGE, "usage", "--run is required");
  const dir = runDir(args.run);
  const approval = readOptionalJson(path.join(dir, "approval.json"));
  if (!approval) fail(EXIT.MISSING_APPROVAL, "missing-approval", "no approval artifact exists for this run");
  const payload = previewPayload(graph, args.run, validatePolicyOrExit(graph, args));
  if (approval.graph_hash !== payload.graph_hash || approval.public_write_hash !== payload.public_write_hash) {
    fail(EXIT.APPROVAL, "approval-hash-mismatch", "graph or public-write bytes differ from the approved bytes; fresh validation, preview, hash, and approval are required", {
      approved_graph_hash: approval.graph_hash,
      actual_graph_hash: payload.graph_hash,
      approved_public_write_hash: approval.public_write_hash,
      actual_public_write_hash: payload.public_write_hash,
    });
  }
  return { dir, approval, payload };
}

function createGithubIssues(payload, journal, dir) {
  for (const write of payload.public_writes) {
    if (journal.nodes[write.node_id].issue) continue;
    const key = `issue-create:${payload.run_id}:${write.node_id}`;
    if (!journal.idempotency_keys[key]) {
      journal.idempotency_keys[key] = { node_id: write.node_id, phase: "issue-create", created_at: new Date().toISOString() };
      saveJournal(dir, journal);
    }
    const tmp = path.join(stateRoot(), `.issue-${process.pid}-${write.node_id}.md`);
    fs.writeFileSync(tmp, write.body);
    const result = spawnSync("gh", ["issue", "create", "--title", write.title, "--body-file", tmp], { encoding: "utf8" });
    fs.rmSync(tmp, { force: true });
    if (result.status !== 0) {
      fail(EXIT.INTERNAL, "github-issue-create", `gh issue create failed for ${write.node_id}: ${result.stderr.trim()}`);
    }
    journal.nodes[write.node_id].issue = result.stdout.trim();
    journal.idempotency_keys[key].issue = journal.nodes[write.node_id].issue;
    saveJournal(dir, journal);
  }
}

function dispatchEnvelope(payload, journal, nodeId) {
  const write = payload.public_writes.find((candidate) => candidate.node_id === nodeId);
  const node = journal.nodes[nodeId];
  return {
    schema_version: 1,
    kind: "dispatch-envelope",
    run_id: payload.run_id,
    node_id: nodeId,
    graph_hash: payload.graph_hash,
    issue: node.issue,
    branch: node.branch,
    receipt_path: node.receipt_path,
    harness_invoke: {
      skill: "soleur:one-shot",
      args: [
        "--orchestrated-child",
        "--orchestrator-run-id", payload.run_id,
        "--orchestrator-node-id", nodeId,
        "--orchestrator-graph-hash", payload.graph_hash,
        "--orchestrator-branch", node.branch,
        "--orchestrator-receipt-path", node.receipt_path,
        "--orchestrator-postmerge-path", node.receipt_path.replace(/-receipt\.json$/, "-postmerge.json"),
        "--orchestrator-issue", node.issue ?? "uncreated",
        "--",
        write.body,
      ],
    },
    merge_gate: {
      requires: ["child-pr-merged", "postmerge-verification-pass", "terminal-receipt-correlated"],
      scope_containment: "required-before-merge",
    },
  };
}

function commandPreview(args) {
  const graph = loadGraph(args);
  const policy = validatePolicyOrExit(graph, args);
  const runId = args.run ?? "preview";
  print(previewPayload(graph, runId, policy));
}

function commandApprove(args) {
  if (!args.flags.has("yes")) fail(EXIT.USAGE, "approval-required", "approve requires --yes after operator review of preview output");
  const graph = loadGraph(args);
  const policy = validatePolicyOrExit(graph, args);
  const runId = args.run;
  if (!runId) fail(EXIT.USAGE, "usage", "--run is required");
  const payload = previewPayload(graph, runId, policy);
  const hits = scanPublicBytes(publicWriteBytes(payload.public_writes));
  if (hits.length) fail(EXIT.SECRET, "secret-scan", "public-write bytes failed local secret scan; no approval or external write occurred", { hits: hits.length });
  const dir = runDir(runId);
  fs.mkdirSync(dir, { recursive: true });
  if (!readOptionalJson(journalPath(dir))) writeJson(journalPath(dir), initialJournal(graph, runId, payload.graph_hash, policy));
  writeJson(path.join(dir, "approval.json"), {
    schema_version: 1,
    run_id: runId,
    approved_at: new Date().toISOString(),
    graph_hash: payload.graph_hash,
    canonical_bytes_sha256: payload.canonical_bytes_sha256,
    public_write_hash: payload.public_write_hash,
    public_write_bytes: payload.public_write_bytes,
    max_features: payload.max_features,
    concurrency: payload.concurrency,
  });
  print({ schema_version: 1, ok: true, verb: "approve", run_id: runId, graph_hash: payload.graph_hash, public_write_hash: payload.public_write_hash });
}

function commandRun(args) {
  const graph = loadGraph(args);
  const { dir, payload } = ensureApproval(args, graph);
  const release = acquireLock(dir);
  try {
    const journal = loadJournal(dir) ?? initialJournal(graph, payload.run_id, payload.graph_hash, { concurrency: payload.concurrency, maxFeatures: payload.max_features });
    if (journal.graph_hash !== payload.graph_hash) fail(EXIT.APPROVAL, "approval-hash-mismatch", "journal graph hash differs; modified graphs cannot resume this run");
    if (journal.stop_scheduling) {
      print({ schema_version: 1, ok: true, verb: "run", run_id: payload.run_id, stopped: true, dispatch_envelopes: [], disclosure: "stop-scheduling is set; no new children are dispatched" });
      return;
    }
    if (args.flags.has("write_issues")) createGithubIssues(payload, journal, dir);

    const states = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
    const propagated = propagateStates(graph, states);
    for (const [id, state] of Object.entries(propagated)) {
      if (journal.nodes[id] && journal.nodes[id].state !== state) journal.nodes[id].state = state;
    }

    const statesNow = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
    const ready = readyNodes(graph, statesNow, { concurrency: payload.concurrency });
    const envelopes = [];
    for (const nodeId of ready) {
      const node = journal.nodes[nodeId];
      node.state = "active";
      node.attempts += 1;
      node.issue = node.issue ?? `dry-run:${payload.run_id}/${nodeId}`;
      const key = `${payload.run_id}:${nodeId}:${node.attempts}`;
      journal.idempotency_keys[key] = { node_id: nodeId, attempt: node.attempts, created_at: new Date().toISOString() };
      journal.ledger.approved_dispatch_count += 1;
      envelopes.push(dispatchEnvelope(payload, journal, nodeId));
    }
    journal.ledger.active_slots_reserved = Object.values(journal.nodes).filter((node) => node.state === "active").length;
    saveJournal(dir, journal);
    print({
      schema_version: 1,
      ok: true,
      verb: "run",
      run_id: payload.run_id,
      graph_hash: payload.graph_hash,
      dispatch_envelopes: envelopes,
      journal_path: journalPath(dir),
      ledger: journal.ledger,
      disclosure: "Envelopes are emitted for the harness; this controller did not invoke soleur:one-shot.",
    });
  } finally {
    release();
  }
}

function statusObject(dir, runId) {
  const journal = loadJournal(dir);
  if (!journal) fail(EXIT.MISSING_APPROVAL, "missing-journal", `no journal exists for run ${runId}`);
  const evidence = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.evidence_class]));
  const pseudoGraph = { schema_version: 1, nodes: Object.keys(journal.nodes).map((id) => ({ id })) };
  const states = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
  return {
    schema_version: 1,
    ok: true,
    verb: "status",
    run_id: runId,
    graph_hash: journal.graph_hash,
    stop_scheduling: journal.stop_scheduling === true,
    nodes: journal.nodes,
    ledger: journal.ledger,
    classification: classifyRun(pseudoGraph, states, evidence),
  };
}

function commandStatus(args) {
  if (!args.run) fail(EXIT.USAGE, "usage", "--run is required");
  const dir = runDir(args.run);
  const status = statusObject(dir, args.run);
  if (args.flags.has("json")) {
    print(status);
    return;
  }
  const ids = Object.keys(status.nodes).sort();
  process.stdout.write(`feature-orchestrator-status schema_version=1 run=${args.run} classification=${status.classification.status}\n`);
  ids.forEach((id, index) => {
    const node = status.nodes[id];
    const branch = index === ids.length - 1 ? "└─" : "├─";
    process.stdout.write(`${branch} ${id} [${node.state}] branch=${node.branch} issue=${node.issue ?? "none"} pr=${node.pr ?? "none"} evidence=${node.evidence_class}\n`);
  });
}

function commandStopScheduling(args) {
  if (!args.run) fail(EXIT.USAGE, "usage", "--run is required");
  const dir = runDir(args.run);
  const release = acquireLock(dir);
  try {
    const journal = loadJournal(dir);
    if (!journal) fail(EXIT.MISSING_APPROVAL, "missing-journal", `no journal exists for run ${args.run}`);
    journal.stop_scheduling = true;
    saveJournal(dir, journal);
    writeJson(path.join(dir, "stop-scheduling.json"), { schema_version: 1, run_id: args.run, stopped_at: new Date().toISOString() });
    const active = Object.entries(journal.nodes).filter(([, node]) => node.state === "active").map(([id]) => id);
    process.stdout.write(`stop_scheduling=true run=${args.run}\n`);
    process.stdout.write(`active_children=${active.length}${active.length ? ` (${active.join(",")})` : ""}\n`);
    process.stdout.write("residual_spend=active children may continue consuming API, CI, and compute budget until they terminate\n");
    process.stdout.write("cancellation_claimed=false\n");
  } finally {
    release();
  }
}

function commandRecordReceipt(args) {
  if (!args.run || !args.node) fail(EXIT.USAGE, "usage", "record-receipt requires --run and --node");
  const dir = runDir(args.run);
  const release = acquireLock(dir);
  try {
    const journal = loadJournal(dir);
    if (!journal) fail(EXIT.MISSING_APPROVAL, "missing-journal", `no journal exists for run ${args.run}`);
    const node = journal.nodes[args.node];
    if (!node) fail(EXIT.USAGE, "unknown-node", `run ${args.run} has no node ${args.node}`);
    const receipt = args.receipt && fs.existsSync(args.receipt) ? readJsonFile(args.receipt, "receipt-read") : null;
    const postmerge = args.postmerge_artifact && fs.existsSync(args.postmerge_artifact) ? readJsonFile(args.postmerge_artifact, "postmerge-read") : null;
    const evidence = classifyEvidence({
      transportOk: args.transport_error === undefined,
      prMerged: args.pr_merged === "true",
      postmergeArtifact: postmerge,
      receipt,
      expected: {
        run_id: args.run,
        node_id: args.node,
        branch: node.branch,
        pr: args.pr === undefined ? node.pr : Number(args.pr),
      },
      deadlineExceeded: args.flags.has("deadline_exceeded"),
    });
    node.evidence_class = evidence.class;
    if (args.pr !== undefined) node.pr = Number(args.pr);
    if (args.merge_sha) node.merge_sha = args.merge_sha;
    if (evidence.ok) {
      node.state = "complete";
    } else if (["transport-failure", "missing-evidence", "timeout"].includes(evidence.class)) {
      node.state = "unaccounted";
    } else {
      node.state = "failed-permanent";
    }
    const states = Object.fromEntries(Object.entries(journal.nodes).map(([id, value]) => [id, value.state]));
    const journalGraph = { schema_version: 1, nodes: Object.entries(journal.nodes).map(([id, value]) => ({ id, depends_on: value.depends_on ?? [] })) };
    const propagated = propagateStates(journalGraph, states);
    for (const [id, state] of Object.entries(propagated)) if (journal.nodes[id]) journal.nodes[id].state = state;
    journal.ledger.active_slots_reserved = Object.values(journal.nodes).filter((value) => value.state === "active").length;
    saveJournal(dir, journal);
    print({ schema_version: 1, ok: true, verb: "record-receipt", run_id: args.run, node_id: args.node, evidence });
  } finally {
    release();
  }
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.verb) usage();
  if (args.verb === "preview") commandPreview(args);
  else if (args.verb === "approve") commandApprove(args);
  else if (args.verb === "run") commandRun(args);
  else if (args.verb === "status") commandStatus(args);
  else if (args.verb === "stop-scheduling") commandStopScheduling(args);
  else if (args.verb === "record-receipt") commandRecordReceipt(args);
  else usage();
}

try {
  main();
} catch (error) {
  if (error && error.code === "cycle") fail(EXIT.SCHEMA, "cycle", error.message);
  fail(EXIT.INTERNAL, "internal", error?.stack ?? String(error));
}
