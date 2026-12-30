#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import {
  propagateStates,
  canonicalGraphBytes,
  graphHash as graphHashPure,
  classifyEvidence,
  classifyRun,
  readyNodes,
  validateGraph,
  validatePolicy,
  verifyScopeContainment,
  NODE_STATES,
  pathsOverlap
} from "../lib/feature-graph.mjs";

const SECRET_PATTERN = /(?:sk-ant-api03-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{20,}|(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{20,}|gh[pousr]_[A-Za-z0-9._~+/=-]{20,}|github_pat_[A-Za-z0-9._~+/=-]{20,}|glpat-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|sbp_[A-Za-z0-9]{20,}|dp\.[a-z]{1,4}\.[A-Za-z0-9_-]{20,}|xox[baprsce]-[A-Za-z0-9-]{10,}|eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+|-----BEGIN [A-Z ]*PRIVATE KEY-----)/;
const TERMINAL_CLOSE_STATES = new Set(["complete", "failed-permanent", "skipped-blocked", "stopped"]);
const TERMINAL_OPEN_STATES = new Set(["unaccounted", "paused-budget-capped", "stalled"]);
const DEFAULT_CHILD_CAPS = { max_seats: 12, max_ci_cycles: 8, max_fix_rounds: 4, max_agent_rounds: 8 };

function usage() {
  console.error(`usage: feature-orchestrator.mjs <verb> [flags]

operator verbs:
  preview --graph <file>
  approve --graph <file> --run <id> --yes
  run --graph <file> --run <id> [--write-issues] [--offline-mock] [--reconcile-fixture <file>] [--now <iso>] [--resume]
  status --run <id> [--json] [--now <iso>]
  stop-scheduling --run <id>
  clear-issue-creation-uncertainty --run <id> --node <id> --yes

internal verbs:
  intake --design <file> [--parent-issue <n>]
  canonicalize --graph <file> --out <file>
  record-receipt --run <id> --node <id> --receipt <file> [--postmerge-artifact <file>] [--pr <n>]
  begin-dispatch-execution --run <id> --node <id> --dispatch-id <uuid> --envelope-sha256 <sha256> --session <id> --adapter-pid <pid> --control-secret-sha256 <sha256>
  record-dispatch-execution-failure --run <id> --node <id> --dispatch-id <uuid> --session <id> --process-group-empty <true|false> --detail <text>
  record-dispatch-child-exit --run <id> --node <id> --dispatch-id <uuid> --session <id> --process-group-empty <true|false> [--exit-code <n>] [--signal <name>]
  inspect-dispatch-execution --run <id> --node <id> --dispatch-id <uuid> --session <id>
  record-dispatch-ack --run <id> --node <id> --dispatch-id <uuid> --envelope-sha256 <sha256> --session <id> --child-pid <pid> --child-pgid <pgid> --child-pid-start <token>
  reset-dispatch --run <id> --node <id> --yes [--confirm-child-terminated]
  quarantine-node --run <id> --node <id> --yes
  release-design-claim --run <id> --yes
  record-heartbeat --run <id> --node <id> --dispatch-id <uuid> --session <id> --stream-offset <n> [--at <iso>]
  final-report --run <id> [--now <iso>]
  cleanup-issues --run <id> [--node <id>] [--dry-run]
  run-initial-internal --run <id> --graph <file>
  run-apply-internal --run <id> --graph <file> [--live-file <file>] [--write-issues] [--scheduling-pass <n>] [--creator-pid <pid>]
  run-finalize-issue-creation-internal --run <id> --graph <file> --creation-file <file> --creation-id <hex>
  clear-issue-creation-uncertainty-internal --run <id> --node <id> --yes --live-file <file>
  cleanup-issues-plan-internal --run <id> --token <hex> [--node <id>] [--dry-run]
  cleanup-issues-finalize-internal --run <id> --token <hex> --results <file>

exit codes: 0 success; 2 schema validation; 3 policy validation; 4 secret scan;
5 approval-hash mismatch; 6 lock busy; 7 missing approval; 1 internal error.`);
}

function parseArgs(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (token === "--yes" || token === "--write-issues" || token === "--offline-mock" || token === "--json" || token === "--dry-run" || token === "--resume" || token === "--confirm-child-terminated") {
      args[token.slice(2).replaceAll("-", "_")] = true;
    } else if (token.startsWith("--")) {
      const key = token.slice(2).replaceAll("-", "_");
      const value = argv[i + 1];
      if (value === undefined || value.startsWith("--")) throw new Error(`missing value for ${token}`);
      args[key] = value;
      i += 1;
    } else {
      args._.push(token);
    }
  }
  return args;
}

function dieInternal(error) {
  console.log(JSON.stringify({ ok: false, schema_version: 1, error_class: "internal-error", error: error.message }));
  process.exit(1);
}

function output(payload) {
  process.stdout.write(`${JSON.stringify(payload)}\n`);
}

function scanSecret(value, pathLabel, findings) {
  if (typeof value === "string") {
    if (SECRET_PATTERN.test(value)) findings.push({ path: pathLabel, class: "secret-like-token" });
  } else if (Array.isArray(value)) {
    value.forEach((item, index) => scanSecret(item, `${pathLabel}[${index}]`, findings));
  } else if (value && typeof value === "object") {
    for (const [key, item] of Object.entries(value)) {
      scanSecret(key, `${pathLabel}.<key>`, findings);
      scanSecret(item, `${pathLabel}.${key}`, findings);
    }
  }
}

function positiveInt(value, fallback, min = 1) {
  if (value === undefined) return fallback;
  if (!/^[0-9]+$/.test(String(value))) throw new Error(`positive integer required, got ${value}`);
  const parsed = Number(value);
  if (!Number.isSafeInteger(parsed) || parsed < min) throw new Error(`positive integer required, got ${value}`);
  return parsed;
}

function nowIso(args) {
  if (!args.now) return new Date().toISOString();
  const time = new Date(args.now);
  if (Number.isNaN(time.getTime())) throw new Error(`invalid --now timestamp: ${args.now}`);
  return time.toISOString();
}

function addMinutes(iso, minutes) {
  return new Date(new Date(iso).getTime() + minutes * 60_000).toISOString();
}

function minutesBetween(earlier, later) {
  return (new Date(later).getTime() - new Date(earlier).getTime()) / 60_000;
}

function canonicalBytes(graph) {
  return canonicalGraphBytes(graph);
}

function sha256(value) {
  return crypto.createHash("sha256").update(value).digest("hex");
}

function validateRunId(runId) {
  if (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/.test(String(runId ?? ""))) throw new Error("unsafe run id");
}

function branchName(runId, nodeId) {
  return `feat-orc-${runId}-${nodeId}`;
}

function pluginRoot() {
  return path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../..");
}

function validateInputs(graph, args) {
  if (args.run !== undefined) validateRunId(args.run);
  for (const node of graph?.nodes ?? []) {
    const branch = branchName(args.run ?? "run", node.id);
    if (!/^[A-Za-z0-9._/-]+$/.test(branch) || branch.includes("..")) throw new Error(`unsafe branch derived for ${node.id}`);
    for (const hint of node.file_hints) {
      if (hint.includes("..") || hint.includes(";") || hint.includes("\0")) throw new Error(`unsafe file hint in ${node.id}`);
    }
  }
}


function hasDependencyPath(graph, from, to) {
  const byId = new Map(graph.nodes.map((node) => [node.id, node]));
  const seen = new Set();
  const stack = [...(byId.get(from)?.depends_on ?? [])];
  while (stack.length) {
    const current = stack.pop();
    if (current === to) return true;
    if (seen.has(current)) continue;
    seen.add(current);
    stack.push(...(byId.get(current)?.depends_on ?? []));
  }
  return false;
}

function overlapFindings(graph) {
  const findings = [];
  for (let i = 0; i < graph.nodes.length; i += 1) {
    for (let j = i + 1; j < graph.nodes.length; j += 1) {
      const a = graph.nodes[i];
      const b = graph.nodes[j];
      const fileOverlap = a.file_hints.filter((hint) => b.file_hints.some((other) => pathsOverlap(hint, other)));
      const sharedResources = a.shared_resources.filter((hint) => b.shared_resources.includes(hint));
      if (fileOverlap.length === 0 && sharedResources.length === 0) continue;
      const ordered = hasDependencyPath(graph, a.id, b.id) || hasDependencyPath(graph, b.id, a.id);
      findings.push({ nodes: [a.id, b.id], ordered, file_overlap: fileOverlap, shared_resources: sharedResources });
    }
  }
  return findings;
}

function graphDepth(graph) {
  const byId = new Map(graph.nodes.map((node) => [node.id, node]));
  const memo = new Map();
  function depth(id) {
    if (memo.has(id)) return memo.get(id);
    const node = byId.get(id);
    const value = 1 + Math.max(0, ...node.depends_on.map((dep) => depth(dep)));
    memo.set(id, value);
    return value;
  }
  return Math.max(0, ...graph.nodes.map((node) => depth(node.id)));
}

function publicWritePreviews(graph, runId, graphHash) {
  const siblings = graph.nodes.map((node) => node.id).join(", ");
  return graph.nodes.map((node) => {
    const branch = branchName(runId, node.id);
    const brief = [
      `feature-orchestrator run: ${runId}`,
      `node: ${node.id}`,
      `branch: ${branch}`,
      `graph sha256: ${graphHash}`,
      `parent design: ${graph.origin.design_path}`,
      `design sha256: ${graph.origin.design_sha256}`,
      `parent issue: ${graph.origin.parent_issue === null ? "none" : `issue-${graph.origin.parent_issue}`}`,
      `approved sibling set: ${siblings}`,
      `receipt path: orchestrator-state://${runId}/${node.id}-receipt.json`,
      `postmerge verification path: orchestrator-state://${runId}/${node.id}-postmerge.json`,
      `orchestration_state: blocked-holding`,
      `holding_until: all prerequisite terminal evidence is present`,
      "",
      "## Scope",
      node.scope,
      "",
      "## Exclusions",
      ...(node.exclusions.length ? node.exclusions.map((item) => `- ${item}`) : ["- none"]),
      "",
      "## Acceptance",
      ...node.acceptance.map((item) => `- ${item}`),
      "",
      "## Return contract",
      "The child soleur:one-shot run must close this issue from its PR, write the terminal receipt at the receipt path, and surface the machine-readable postmerge verification artifact."
    ].join("\n");
    return {
      node_id: node.id,
      title: `[feature-orchestrator:${runId}] ${node.title}`,
      body: brief,
      brief,
      branch,
      blocked_state: "blocked-holding",
      approved_sibling_set: graph.nodes.map((item) => item.id)
    };
  });
}

function childCaps(args) {
  return {
    max_seats: positiveInt(args.child_max_seats, DEFAULT_CHILD_CAPS.max_seats),
    max_ci_cycles: positiveInt(args.child_max_ci_cycles, DEFAULT_CHILD_CAPS.max_ci_cycles),
    max_fix_rounds: positiveInt(args.child_max_fix_rounds, DEFAULT_CHILD_CAPS.max_fix_rounds),
    max_agent_rounds: positiveInt(args.child_max_agent_rounds, DEFAULT_CHILD_CAPS.max_agent_rounds)
  };
}

function dispatchBody(preview) {
  return preview.brief.replace("orchestration_state: blocked-holding\nholding_until: all prerequisite terminal evidence is present\n", "");
}

function dispatchEnvelope(graph, runId, node, preview, stateDir, caps, dispatchId) {
  const receiptPath = path.join(stateDir, `${node.id}-receipt.json`);
  const postmergePath = path.join(stateDir, `${node.id}-postmerge.json`);
  const graphHash = graphHashPure(graph);
  const brief = dispatchBody(preview)
    .replaceAll(`orchestrator-state://${runId}/${node.id}-receipt.json`, receiptPath)
    .replaceAll(`orchestrator-state://${runId}/${node.id}-postmerge.json`, postmergePath)
    .replace(
      "and surface the machine-readable postmerge verification artifact.",
      `and surface the machine-readable postmerge verification artifact at ${postmergePath}.`
    );
  return {
    kind: "dispatch-envelope",
    schema_version: 1,
    run_id: runId,
    node_id: node.id,
    dispatch_id: dispatchId,
    branch: preview.branch,
    issue: preview.issue ?? null,
    receipt_path: receiptPath,
    graph_hash: graphHash,
    approved_sibling_set: preview.approved_sibling_set,
    file_hints: [...node.file_hints],
    exclusions: [...node.exclusions],
    parent_linkage: {
      run_id: runId,
      node_id: node.id,
      graph_hash: graphHash,
      design_path: graph.origin.design_path,
      design_sha256: graph.origin.design_sha256,
      parent_issue: graph.origin.parent_issue,
      approved_sibling_set: preview.approved_sibling_set
    },
    child_caps: caps,
    merge_gate: {
      requires: ["child-pr-merged", "postmerge-verification-pass", "terminal-receipt-correlated"],
      scope_containment: "local-premerge-hook-verification; not server-side-enforced"
    },
    harness_invoke: {
      skill: "soleur:one-shot",
      args: [
        "--orchestrated-child",
        "--orchestrator-run-id", runId,
        "--orchestrator-node-id", node.id,
        "--orchestrator-dispatch-id", dispatchId,
        "--orchestrator-graph-hash", graphHash,
        "--orchestrator-branch", preview.branch,
        "--orchestrator-receipt-path", receiptPath,
        "--orchestrator-postmerge-path", postmergePath,
        "--orchestrator-issue", preview.issue ?? `dry-run:${runId}/${node.id}`,
        "--orchestrator-file-hints", JSON.stringify(node.file_hints),
        "--orchestrator-exclusions", JSON.stringify(node.exclusions),
        "--orchestrator-approved-sibling-set", JSON.stringify(preview.approved_sibling_set),
        "--max-seats", String(caps.max_seats),
        "--max-ci-cycles", String(caps.max_ci_cycles),
        "--max-fix-rounds", String(caps.max_fix_rounds),
        "--max-agent-rounds", String(caps.max_agent_rounds),
        "--",
        brief
      ]
    }
  };
}

let cachedSharedStateRoot = null;
function stateRoot() {
  if (process.env.FEATURE_ORCHESTRATOR_STATE_ROOT) return process.env.FEATURE_ORCHESTRATOR_STATE_ROOT;
  if (cachedSharedStateRoot) return cachedSharedStateRoot;
  const probe = spawnSync("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { encoding: "utf8", timeout: 10000 });
  const commonDir = probe.status === 0 ? probe.stdout.trim() : "";
  cachedSharedStateRoot = commonDir
    ? path.join(commonDir, "soleur-session-state", "feature-orchestrator")
    : path.join(process.cwd(), ".feature-orchestrator");
  return cachedSharedStateRoot;
}

function runDir(runId) {
  validateRunId(runId);
  const root = path.resolve(stateRoot());
  const dir = path.resolve(root, runId);
  if (path.dirname(dir) !== root) throw new Error("unsafe run id escapes state root");
  return dir;
}

function journalPath(runId) {
  return path.join(runDir(runId), "journal.json");
}

function approvalPath(runId) {
  return path.join(runDir(runId), "approval.json");
}

function readJson(file) {
  return JSON.parse(fs.readFileSync(file, "utf8"));
}

function readJsonOrNull(file) {
  try {
    return readJson(file);
  } catch {
    return null;
  }
}

function writeFileAtomic(file, bytes) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString("hex")}.tmp`;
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

function writeJson(file, value) {
  writeFileAtomic(file, `${JSON.stringify(value)}\n`);
}

function issueCreationAttemptedNodeIds(runId, marker) {
  const allNodeIds = Array.isArray(marker?.node_ids) ? marker.node_ids : [];
  if (!marker?.creation_id || !marker?.progress_file) return allNodeIds;
  const expected = `issue-creation-progress.${marker.creation_id}.json`;
  if (marker.progress_file !== expected) return allNodeIds;
  const progressPath = path.join(runDir(runId), expected);
  const progress = readJsonOrNull(progressPath);
  if (progress?.schema_version !== 1 || progress.run_id !== runId || progress.creation_id !== marker.creation_id || !Array.isArray(progress.attempted)) return allNodeIds;
  const known = new Set(allNodeIds);
  if (progress.attempted.some((nodeId) => typeof nodeId !== "string" || !known.has(nodeId))) return allNodeIds;
  return [...new Set(progress.attempted)];
}

function initialNode(graph, runId, node, previews) {
  const preview = previews.find((item) => item.node_id === node.id);
  return {
    id: node.id,
    state: "pending",
    branch: preview.branch,
    issue: null,
    pr: null,
    pr_number: null,
    dispatch_id: null,
    dispatch_ack: null,
    dispatch_envelope_path: null,
    dispatch_envelope_sha256: null,
    worktree: null,
    attempts: 0,
    retryable: false,
    evidence_class: "missing",
    terminal_receipt: null,
    postmerge_artifact: null,
    heartbeat_at: null,
    started_at: null,
    deadline_at: null,
    foreign_collision: false,
    blocker: null,
    next_action: "dispatch",
    tally_snapshot: null,
    cleanup: []
  };
}

function buildJournal(graph, runId, approval, previews) {
  return {
    schema_version: 1,
    run_id: runId,
    graph_hash: approval.graph_hash,
    design_path: graph.origin.design_path,
    design_sha256: graph.origin.design_sha256,
    parent_issue: graph.origin.parent_issue,
    graph_path: approval.graph_path ?? null,
    nodes: Object.fromEntries(graph.nodes.map((node) => [node.id, initialNode(graph, runId, node, previews)])),
    ledger: { active_slots_reserved: 0, approved_dispatch_count: 0, retry_count: 0 },
    terminal_receipts: [],
    stop_requested: false,
    child_telemetry_note: "Child counters are read through pipeline-tally.sh show --branch and recorded as snapshots; parent totals never double-count child units.",
    reconciliation_events: [],
    transitions: []
  };
}

function loadApproval(runId) {
  const file = approvalPath(runId);
  if (!fs.existsSync(file)) {
    output({ ok: false, error_class: "missing-approval", message: `no approval artifact for run ${runId}` });
    process.exit(7);
  }
  return readJson(file);
}

function ensureApproval(graph, args) {
  const approval = loadApproval(args.run);
  const graphHash = graphHashPure(graph);
  if (approval.graph_hash !== graphHash) {
    output({ ok: false, error_class: "approval-hash-mismatch", expected: approval.graph_hash, actual: graphHash, field: "graph" });
    process.exit(5);
  }
  const previews = publicWritePreviews(graph, args.run, graphHash);
  const publicHash = sha256(JSON.stringify(previews));
  if (approval.public_write_hash !== publicHash) {
    output({ ok: false, error_class: "approval-hash-mismatch", expected: approval.public_write_hash, actual: publicHash, field: "public-writes" });
    process.exit(5);
  }
  return { approval, previews };
}

function validateJournalShape(journal, runId) {
  if (!journal || journal.schema_version !== 1 || journal.run_id !== runId || typeof journal.graph_hash !== "string" || !/^[a-f0-9]{64}$/.test(journal.graph_hash)) {
    throw new Error("journal schema/run/graph-hash validation failed");
  }
  if (!journal.nodes || typeof journal.nodes !== "object" || Array.isArray(journal.nodes)) throw new Error("journal nodes must be an object");
  if (!journal.ledger || !Number.isSafeInteger(journal.ledger.active_slots_reserved) || !Number.isSafeInteger(journal.ledger.approved_dispatch_count)) throw new Error("journal ledger shape invalid");
  if (!Array.isArray(journal.reconciliation_events) || !Array.isArray(journal.terminal_receipts)) throw new Error("journal event ledgers shape invalid");
  if (!Array.isArray(journal.transitions)) journal.transitions = [];
  for (const [id, node] of Object.entries(journal.nodes)) {
    if (!node || node.id !== id || !NODE_STATES.has(node.state)) throw new Error(`journal node ${id} failed schema validation`);
  }
}

function transitiveDependencies(graph, nodeId) {
  const byId = new Map(graph.nodes.map((node) => [node.id, node]));
  const out = new Set();
  const visit = (id) => {
    for (const dep of byId.get(id)?.depends_on ?? []) {
      if (out.has(dep)) continue;
      out.add(dep);
      visit(dep);
    }
  };
  visit(nodeId);
  return out;
}

function validateJournalAgainstGraph(journal, graph) {
  const expected = new Set(graph.nodes.map((node) => node.id));
  const actual = Object.keys(journal.nodes ?? {});
  if (actual.length !== expected.size || actual.some((id) => !expected.has(id))) throw new Error("journal node set does not match approved graph");
  for (const node of graph.nodes) {
    if (journal.nodes[node.id].branch !== branchName(journal.run_id, node.id)) throw new Error(`journal branch mismatch for node ${node.id}`);
    const failedAncestor = [...transitiveDependencies(graph, node.id)].find((dep) => ["failed-permanent", "skipped-blocked"].includes(journal.nodes[dep]?.state));
    if (failedAncestor && !["pending", "skipped-blocked"].includes(journal.nodes[node.id].state)) {
      throw new Error(`journal corruption: node ${node.id} is ${journal.nodes[node.id].state} after prerequisite ${failedAncestor} failed; reconcile or reset explicitly instead of rewriting active/terminal evidence`);
    }
  }
}

function loadJournal(runId) {
  const file = journalPath(runId);
  if (!fs.existsSync(file)) {
    output({ ok: false, error_class: "missing-journal", message: `no journal for run ${runId}` });
    process.exit(7);
  }
  const journal = readJson(file);
  validateJournalShape(journal, runId);
  return journal;
}

function setNodeState(journal, node, state, at, reason) {
  if (!NODE_STATES.has(state)) throw new Error(`unknown node state ${state}`);
  if (node.state !== state) journal.transitions.push({ at, node_id: node.id, from: node.state, to: state, reason });
  node.state = state;
}

function propagate(graph, journal) {
  const states = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
  const next = propagateStates(graph, states);
  for (const [id, state] of Object.entries(next)) {
    setNodeState(journal, journal.nodes[id], state, new Date().toISOString(), "dependency-propagation");
    if (state === "skipped-blocked") {
      journal.nodes[id].blocker = "failed-permanent-prerequisite";
      journal.nodes[id].next_action = "no-retry; close as skipped after explaining permanent prerequisite failure";
    }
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

function processStateToken(pid) {
  try {
    const stat = fs.readFileSync(`/proc/${pid}/stat`, "utf8");
    return stat.slice(stat.lastIndexOf(")") + 2).trim().split(/\s+/)[0] ?? null;
  } catch {
    return null;
  }
}

function adapterProcessAlive(pid, expectedStartToken) {
  if (!Number.isSafeInteger(pid) || pid <= 0) return false;
  try { process.kill(pid, 0); } catch { return false; }
  if (process.platform === "linux") {
    if (processStateToken(pid) === "Z") return false;
    if (!expectedStartToken) return false;
    return processStartToken(pid) === expectedStartToken;
  }
  return true;
}

function processGroupIdToken(pid) {
  try {
    const stat = fs.readFileSync(`/proc/${pid}/stat`, "utf8");
    return stat.slice(stat.lastIndexOf(")") + 2).trim().split(/\s+/)[2] ?? null;
  } catch {
    return null;
  }
}

function processGroupAlive(pgid) {
  if (!Number.isSafeInteger(pgid) || pgid <= 0) return false;
  try {
    process.kill(-pgid, 0);
    return true;
  } catch (error) {
    if (error.code === "ESRCH") return false;
    return true;
  }
}

function childProcessExactLive(ack) {
  const pid = Number(ack?.child_pid ?? 0);
  if (!Number.isSafeInteger(pid) || pid <= 0) return false;
  try { process.kill(pid, 0); } catch { return false; }
  if (process.platform === "linux") {
    if (processStateToken(pid) === "Z") return false;
    if (!ack.child_pid_start || processStartToken(pid) !== String(ack.child_pid_start)) return false;
    const pgid = Number(ack.child_pgid ?? 0);
    if (Number.isSafeInteger(pgid) && pgid > 0 && Number(processGroupIdToken(pid)) !== pgid) return false;
  }
  return true;
}

function supervisedStreamOffset(file, session, startOffset = 0) {
  if (typeof file !== "string" || !file || typeof session !== "string" || !session) return null;
  let fd = null;
  try {
    fd = fs.openSync(file, "r");
    const size = fs.fstatSync(fd).size;
    const offset = Number.isSafeInteger(startOffset) && startOffset >= 0 && startOffset <= size ? startOffset : 0;
    const length = Math.min(Math.max(0, size - offset), 262144);
    const buffer = Buffer.alloc(length);
    const bytesRead = fs.readSync(fd, buffer, 0, length, offset);
    fs.closeSync(fd);
    fd = null;
    const bytes = buffer.subarray(0, bytesRead);
    let validOffset = null;
    let lineStart = 0;
    while (lineStart < bytes.length) {
      const newline = bytes.indexOf(10, lineStart);
      if (newline < 0) break;
      const line = bytes.subarray(lineStart, newline).toString("utf8");
      const absoluteEnd = offset + newline + 1;
      if (line.trim()) {
        try {
          const event = JSON.parse(line);
          if (event && typeof event === "object" && typeof event.type === "string" && (event.session_id === undefined || event.session_id === session)) validOffset = absoluteEnd;
        } catch { /* noise is not stream-json liveness evidence */ }
      }
      lineStart = newline + 1;
    }
    return validOffset;
  } catch {
    if (fd !== null) {
      try { fs.closeSync(fd); } catch { /* already closed */ }
    }
    return null;
  }
}

function reconcileOrphanedSupervision(journal, node, now) {
  if (!["active", "stalled"].includes(node.state) || node.child_exit) return;
  const ack = node.dispatch_ack;
  if (ack?.supervision_contract !== "adapter-v1") return;
  const lease = node.dispatch_execution;
  if (adapterProcessAlive(lease?.adapter_pid, lease?.adapter_pid_start)) return;
  const childAlive = childProcessExactLive(ack);
  if (childAlive) {
    if (node.child_supervision_owner !== "controller-readopted") {
      node.child_supervision_owner = "controller-readopted";
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "adapter-orphan-readopted", dispatch_id: ack.dispatch_id, session: ack.session, child_pid: ack.child_pid });
    }
    const streamOffset = supervisedStreamOffset(ack.child_log, ack.session, Number.isSafeInteger(node.last_stream_offset) ? node.last_stream_offset : 0);
    const priorOffset = Number.isSafeInteger(node.last_stream_offset) ? node.last_stream_offset : -1;
    if (streamOffset !== null && streamOffset > priorOffset) {
      node.last_stream_offset = streamOffset;
      node.heartbeat_at = now;
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "readopted-child-stream-progress", dispatch_id: ack.dispatch_id, session: ack.session, stream_offset: streamOffset });
      if (node.state === "stalled") {
        setNodeState(journal, node, "active", now, "readopted-fresh-stream-progress");
        node.blocker = null;
        node.next_action = "await-terminal-receipt-and-postmerge-evidence";
      }
    }
    return;
  }
  const pgid = Number(ack.child_pgid ?? 0);
  const processGroupEmpty = Number.isSafeInteger(pgid) && pgid > 0 ? !processGroupAlive(pgid) : false;
  if (processGroupEmpty) {
    node.child_exit = { at: now, exit_code: null, signal: null, process_group_empty: true, exit_code_known: false, observation: "controller-orphan-readoption-process-absent" };
    node.child_supervision_owner = "controller-readopted";
    journal.reconciliation_events.push({ at: now, node_id: node.id, event: "orphan-child-exit-observed", dispatch_id: ack.dispatch_id, session: ack.session, child_pid: ack.child_pid, exit_code_known: false, process_group_empty: true });
  } else if (node.child_supervision_owner !== "operator-reconciliation") {
    node.child_supervision_owner = "operator-reconciliation";
    journal.reconciliation_events.push({ at: now, node_id: node.id, event: "orphan-child-requires-operator-reconciliation", dispatch_id: ack.dispatch_id, session: ack.session, child_pid: ack.child_pid, process_group_empty: false });
  }
}

function updateStalls(graph, journal, now = new Date().toISOString()) {
  const stallMinutes = positiveInt(journal.stall_after_minutes, 30);
  for (const node of Object.values(journal.nodes)) {
    if (node.state === "offered" && !node.offer_acceptance_deadline_at) {
      const offerTransition = [...(journal.transitions ?? [])].reverse().find((transition) => transition.node_id === node.id && transition.to === "offered");
      node.offered_at = node.offered_at ?? offerTransition?.at ?? now;
      node.offer_acceptance_deadline_at = offerTransition?.at ? addMinutes(offerTransition.at, 5) : now;
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "legacy-offer-deadline-backfilled", deadline_at: node.offer_acceptance_deadline_at });
    }
    if (node.state === "offered" && node.dispatch_execution?.state === "starting" && !node.dispatch_execution.acceptance_deadline_at) {
      node.dispatch_execution.acceptance_deadline_at = node.dispatch_execution.lease_started_at ? addMinutes(node.dispatch_execution.lease_started_at, 5) : now;
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "legacy-acceptance-deadline-backfilled", dispatch_id: node.dispatch_id, deadline_at: node.dispatch_execution.acceptance_deadline_at });
    }
    if (node.state === "offered" && !node.dispatch_execution && node.offer_acceptance_deadline_at && new Date(now) > new Date(node.offer_acceptance_deadline_at)) {
      setNodeState(journal, node, "unaccounted", now, "adapter-lease-not-acquired");
      node.evidence_class = "missing";
      node.blocker = "adapter-lease-not-acquired";
      node.next_action = "inspect whether any harness process or artifacts exist, then use operator-confirmed reset; never auto-redispatch";
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "adapter-lease-not-acquired", dispatch_id: node.dispatch_id });
      continue;
    }
    if (node.state === "offered" && node.dispatch_execution?.state === "starting" && node.dispatch_execution.acceptance_deadline_at && new Date(now) > new Date(node.dispatch_execution.acceptance_deadline_at)) {
      setNodeState(journal, node, "unaccounted", now, "adapter-acceptance-timeout");
      node.evidence_class = "missing";
      node.blocker = "adapter-acceptance-timeout";
      node.next_action = "inspect whether any child process or artifacts exist, then use operator-confirmed reset; never auto-redispatch";
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "adapter-acceptance-timeout", dispatch_id: node.dispatch_id, session: node.dispatch_execution.session, adapter_pid: node.dispatch_execution.adapter_pid });
      continue;
    }
    if (node.state === "offered" && node.dispatch_execution?.state === "starting" && !adapterProcessAlive(node.dispatch_execution.adapter_pid, node.dispatch_execution.adapter_pid_start)) {
      setNodeState(journal, node, "unaccounted", now, "adapter-lost-before-acceptance");
      node.evidence_class = "missing";
      node.blocker = "adapter-lost-before-acceptance";
      node.next_action = "inspect whether any child process or artifacts exist, then use operator-confirmed reset; never auto-redispatch";
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "adapter-lost-before-acceptance", dispatch_id: node.dispatch_id, session: node.dispatch_execution.session, adapter_pid: node.dispatch_execution.adapter_pid });
      continue;
    }
    if (!["active", "stalled"].includes(node.state)) continue;
    reconcileOrphanedSupervision(journal, node, now);
    if (node.deadline_at && new Date(now) > new Date(node.deadline_at)) {
      setNodeState(journal, node, "unaccounted", now, "deadline-exceeded");
      node.evidence_class = "timeout";
      node.blocker = "deadline-exceeded";
      node.next_action = "reconcile-child-artifacts; do not retry until the child outcome is accounted";
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "deadline-exceeded" });
    } else if (node.state === "active" && (!node.heartbeat_at || minutesBetween(node.heartbeat_at, now) > stallMinutes)) {
      setNodeState(journal, node, "stalled", now, "heartbeat-stale");
      node.blocker = "heartbeat-stale";
      node.next_action = "probe-child-heartbeat; if no progress by deadline classify unaccounted";
      journal.reconciliation_events.push({ at: now, node_id: node.id, event: "heartbeat-stale" });
    }
  }
  propagate(graph, journal);
}

const PREFETCH_BASENAME_RE = /^\.record-receipt-prefetch\.\d+\.[a-f0-9]{12}\.json$/;

function isInsideRunLock(runId) {
  const lockPath = path.join(runDir(runId), "lock");
  if (!/^[a-f0-9]{64}$/.test(process.env.FEATURE_ORCHESTRATOR_FLOCK_TOKEN ?? "")) return false;
  try {
    const fdStat = fs.fstatSync(3);
    const pathStat = fs.statSync(lockPath);
    return fdStat.dev === pathStat.dev && fdStat.ino === pathStat.ino;
  } catch {
    return false;
  }
}

function withRunLock(runId, fn, prepareExtraEnv = null) {
  const dir = runDir(runId);
  fs.mkdirSync(dir, { recursive: true });
  const lockPath = path.join(dir, "lock");
  const insideLock = isInsideRunLock(runId);
  if (!insideLock) {
    const lockWaitSeconds = process.env.FEATURE_ORCHESTRATOR_LOCK_WAIT_SECONDS ?? "30";
    const token = crypto.randomBytes(32).toString("hex");
    const childEnv = { ...process.env, FEATURE_ORCHESTRATOR_FLOCK_TOKEN: token };
    delete childEnv.FEATURE_ORCHESTRATOR_RECEIPT_PREFETCH_PATH;
    const extraEnv = typeof prepareExtraEnv === "function" ? prepareExtraEnv(token) : prepareExtraEnv;
    if (extraEnv && typeof extraEnv === "object") Object.assign(childEnv, extraEnv);
    let result;
    try {
      result = spawnSync(flockHelperPath(), [lockPath, lockWaitSeconds, process.execPath, ...process.argv.slice(1)], {
        stdio: "inherit",
        env: childEnv
      });
    } finally {
      const cleanupPath = extraEnv?.FEATURE_ORCHESTRATOR_RECEIPT_PREFETCH_PATH;
      if (typeof cleanupPath === "string" && PREFETCH_BASENAME_RE.test(path.basename(cleanupPath)) && path.dirname(path.resolve(cleanupPath)) === path.resolve(dir)) {
        try { fs.rmSync(cleanupPath, { force: true }); } catch {}
      }
    }
    if (result.error || result.status === null) {
      output({ ok: false, error_class: "lock-unavailable", run_id: runId, message: "flock is required for feature-orchestrator run mutual exclusion" });
      process.exit(6);
    }
    if (result.status === 66) {
      output({ ok: false, error_class: "lock-busy", run_id: runId });
      process.exit(6);
    }
    process.exit(result.status);
  }
  return fn();
}

function correlationLine(body, key) {
  const prefix = `${key}:`;
  const lines = String(body ?? "").split(/\r?\n/).filter((item) => item.startsWith(prefix));
  if (lines.length !== 1) return null;
  return lines[0].slice(prefix.length).trim();
}

function exactIssueMatch(issue, runId, nodeId, graphHash, branch, expectedBody = null, expectedTitle = null, allowClosed = false) {
  const body = issue.body ?? "";
  if (!allowClosed && issue.state !== "OPEN") return false;
  if (expectedTitle !== null && issue.title !== expectedTitle) return false;
  if (expectedBody !== null && body !== expectedBody) return false;
  return correlationLine(body, "feature-orchestrator run") === runId
    && correlationLine(body, "node") === nodeId
    && correlationLine(body, "branch") === branch
    && correlationLine(body, "graph sha256") === graphHash;
}

function reconcileWithLiveState(graph, journal, live, at) {
  const events = [];
  const issues = live.issues ?? [];
  const pullRequests = live.pull_requests ?? [];
  const worktrees = live.worktrees ?? [];
  const expectedPreviews = publicWritePreviews(graph, journal.run_id, journal.graph_hash);
  for (const graphNode of graph.nodes) {
    const node = journal.nodes[graphNode.id];
    const expectedPreview = expectedPreviews.find((preview) => preview.node_id === node.id);
    const expectedBody = expectedPreview?.body ?? null;
    const exactIssues = issues
      .filter((issue) => exactIssueMatch(issue, journal.run_id, node.id, journal.graph_hash, node.branch, expectedBody, expectedPreview?.title ?? null, Boolean(node.issue || node.attempts > 0 || node.dispatch_id)))
      .sort((left, right) => (Number(left.number ?? normalizeIssueNumber(left.url)) || Number.MAX_SAFE_INTEGER) - (Number(right.number ?? normalizeIssueNumber(right.url)) || Number.MAX_SAFE_INTEGER) || String(left.url).localeCompare(String(right.url)));
    const journaledExactIssue = node.issue ? exactIssues.find((issue) => issue.url === node.issue || (normalizeIssueNumber(issue.url) !== null && normalizeIssueNumber(issue.url) === normalizeIssueNumber(node.issue))) : null;
    const exactIssue = journaledExactIssue ?? exactIssues[0] ?? null;
    const duplicateIssues = exactIssues.filter((issue) => issue !== exactIssue).map((issue) => issue.url).filter(Boolean);
    if (duplicateIssues.length) {
      const known = new Set(Array.isArray(node.duplicate_issues) ? node.duplicate_issues : []);
      const newlyObserved = duplicateIssues.filter((duplicate) => !known.has(duplicate));
      for (const duplicate of newlyObserved) known.add(duplicate);
      node.duplicate_issues = [...known];
      if (newlyObserved.length) events.push({ at, node_id: node.id, event: "duplicate-exact-issue", adopted: exactIssue?.url ?? null, duplicates: newlyObserved });
    }
    const journaledIssue = node.issue ? issues.find((issue) => issue.url === node.issue || (normalizeIssueNumber(issue.url) !== null && normalizeIssueNumber(issue.url) === normalizeIssueNumber(node.issue))) : null;
    const closedBeforeExecution = Boolean(journaledIssue && journaledIssue.state !== "OPEN" && !(node.attempts > 0 || node.dispatch_id));
    const journaledIssueInvalid = Boolean(node.issue && !TERMINAL_CLOSE_STATES.has(node.state) && live.journaledIssueLookupComplete && (!journaledIssue || closedBeforeExecution || journaledIssue.title !== expectedPreview?.title || journaledIssue.body !== expectedBody));
    if (!node.issue && exactIssue) {
      node.issue = exactIssue.url;
      if (node.issue_creation_uncertain) {
        delete node.issue_creation_uncertain;
        events.push({ at, node_id: node.id, event: "ambiguous-issue-write-resolved", issue: exactIssue.url });
      }
      events.push({ at, node_id: node.id, event: "adopted-issue", issue: exactIssue.url });
    }
    const conflictingIssue = issues.find((issue) => {
      const body = issue.body ?? "";
      return body.includes(`node: ${node.id}`) && (body.includes("feature-orchestrator run:") || body.includes(`branch: ${node.branch}`)) && !exactIssueMatch(issue, journal.run_id, node.id, journal.graph_hash, node.branch, expectedBody, expectedPreview?.title ?? null, Boolean(node.issue || node.attempts > 0 || node.dispatch_id));
    });
    const prsForBranch = pullRequests.filter((pr) => pr.branch === node.branch || pr.head_branch === node.branch);
    const explicitlyCorrelated = (pr) => pr.run_id === journal.run_id && pr.node_id === node.id && pr.graph_hash === journal.graph_hash;
    const explicitlyForeign = (pr) => (pr.run_id && pr.run_id !== journal.run_id) || (pr.node_id && pr.node_id !== node.id) || (pr.graph_hash && pr.graph_hash !== journal.graph_hash);
    const correlatedPrs = prsForBranch.filter((pr) => explicitlyCorrelated(pr));
    const ambiguousPrs = prsForBranch.filter((pr) => !explicitlyCorrelated(pr));
    const exactPr = correlatedPrs.length === 1 ? correlatedPrs[0] : null;
    const foreignPr = correlatedPrs.length > 1 ? correlatedPrs[1] : ambiguousPrs[0];
    const branchArtifact = (live.branches ?? []).find((branch) => branch.name === node.branch && !exactPr);
    const worktreeArtifact = worktrees.find((item) => item.branch === node.branch && !exactPr);
    const priorWindowArtifact = Boolean(node.prior_unaccepted_execution) && Boolean(exactPr || branchArtifact || worktreeArtifact);
    if (node.prior_unaccepted_execution && !priorWindowArtifact && !node.prior_unaccepted_execution.absence_verified_at) {
      node.prior_unaccepted_execution.absence_verified_at = at;
      events.push({ at, node_id: node.id, event: "reset-artifact-absence-verified", dispatch_id: node.prior_unaccepted_execution.dispatch_id });
    }
    const ownershipUnknown = node.attempts === 0 || priorWindowArtifact;
    const foreignBranch = ownershipUnknown ? branchArtifact : null;
    const foreignWorktree = ownershipUnknown ? worktreeArtifact : null;
    const effectiveForeignPr = priorWindowArtifact && exactPr ? exactPr : foreignPr;
    if (!node.pr && exactPr && !priorWindowArtifact) {
      node.pr = exactPr.url ?? (exactPr.number ? `https://github.com/pull/${exactPr.number}` : null);
      node.pr_number = exactPr.number ?? normalizePrNumber(node.pr);
      if (node.state === "pending" && node.attempts === 0) {
        setNodeState(journal, node, "unaccounted", at, "existing-pr-without-terminal-evidence");
        node.blocker = "existing-pr-without-terminal-evidence";
        node.next_action = "reconcile-existing-child-pr; do not dispatch a duplicate while terminal evidence is absent";
      }
      events.push({ at, node_id: node.id, event: "adopted-pr", pr: node.pr });
    }
    if (journaledIssueInvalid || conflictingIssue || effectiveForeignPr || foreignBranch || foreignWorktree) {
      const collision = { at, node_id: node.id, issue: conflictingIssue?.url ?? null, pr: effectiveForeignPr?.url ?? null, branch: foreignBranch?.name ?? null, worktree: foreignWorktree?.path ?? null };
      if (TERMINAL_CLOSE_STATES.has(node.state)) {
        events.push({ ...collision, event: "post-terminal-foreign-collision-observed", terminal_state: node.state });
      } else if (!(node.foreign_collision && node.state === "unaccounted" && node.blocker === "foreign-collision")) {
        node.foreign_collision = true;
        setNodeState(journal, node, "unaccounted", at, "foreign-collision");
        node.blocker = "foreign-collision";
        node.next_action = "triage-foreign-artifact; do not retry or duplicate while ownership is unresolved";
        events.push({ ...collision, event: "foreign-collision" });
      }
    }
    const worktree = worktrees.find((item) => item.branch === node.branch);
    if (!node.worktree && worktree && !foreignBranch && !foreignWorktree) {
      node.worktree = worktree.path;
      events.push({ at, node_id: node.id, event: "adopted-worktree", path: worktree.path });
    }
  }
  const recoveryNodeIds = journal.issue_creation_recovery?.node_ids ?? [];
  if (journal.issue_creation_recovery && recoveryNodeIds.every((nodeId) => journal.nodes[nodeId]?.issue)) {
    events.push({ at, node_id: null, event: "issue-creation-recovery-complete", creation_id: journal.issue_creation_recovery.creation_id ?? null, reason: journal.issue_creation_recovery.reason ?? null });
    delete journal.issue_creation_recovery;
  }
  journal.reconciliation_events.push(...events);
  return events;
}


function repositoryKey() {
  const remote = spawnSync("git", ["remote", "get-url", "origin"], { encoding: "utf8", timeout: 10000 });
  if (remote.status === 0 && remote.stdout.trim()) return remote.stdout.trim();
  const common = spawnSync("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { encoding: "utf8", timeout: 10000 });
  return common.status === 0 && common.stdout.trim() ? common.stdout.trim() : process.cwd();
}

function designRunIsActive(runId) {
  try {
    const claimedJournal = readJson(journalPath(runId));
    const nodes = Object.values(claimedJournal.nodes ?? {});
    return nodes.length > 0 && !nodes.every((node) => TERMINAL_CLOSE_STATES.has(node.state));
  } catch {
    return true;
  }
}

function designClaimKey(journal) {
  return sha256(`${repositoryKey()}\n${journal.design_sha256}`);
}

function designClaimPaths(key) {
  const dir = path.join(stateRoot(), "design-claims");
  return {
    dir,
    lockFile: path.join(dir, `${key}.flock`),
    claimFile: path.join(dir, key, "claim.json")
  };
}

function writeDesignClaim(claimFile, journal) {
  writeJson(claimFile, { schema_version: 1, run_id: journal.run_id, design_sha256: journal.design_sha256, repository: repositoryKey(), claimed_at: new Date().toISOString(), released: false });
}

function claimActiveDesignUnlocked(journal) {
  const key = designClaimKey(journal);
  const { claimFile } = designClaimPaths(key);
  const claim = readJsonOrNull(claimFile);
  if (claim?.run_id === journal.run_id && claim?.released !== true) return { reclaimed: false, prior_run_id: null };
  if (!claim || claim.released === true || !claim.run_id || !designRunIsActive(claim.run_id)) {
    writeDesignClaim(claimFile, journal);
    return { reclaimed: Boolean(claim?.run_id && claim.released !== true), prior_run_id: claim?.run_id ?? null };
  }
  return {
    collision: true,
    run_id: journal.run_id,
    active_run_id: claim.run_id,
    design_sha256: journal.design_sha256
  };
}

function controllerPath() {
  return fileURLToPath(import.meta.url);
}

function flockHelperPath() {
  return path.join(path.dirname(controllerPath()), "with-flock.sh");
}

function runDesignClaimCriticalSection(key, verb, runId, extraArgs = []) {
  const { dir, lockFile } = designClaimPaths(key);
  fs.mkdirSync(dir, { recursive: true });
  const result = spawnSync(flockHelperPath(), [lockFile, "5", process.execPath, controllerPath(), verb, "--run", runId, ...extraArgs], { encoding: "utf8", timeout: 10000 });
  if (result.error || result.status === null || result.status === 65 || result.status === 66) {
    throw new Error("flock is required for feature-orchestrator design mutual exclusion");
  }
  let payload = null;
  try { payload = JSON.parse(result.stdout.trim().split(/\r?\n/).at(-1)); } catch { /* classified below */ }
  if (!payload) throw new Error(`design-claim critical section returned malformed output: ${(result.stderr || result.stdout).trim()}`);
  return { status: result.status, payload };
}

function claimActiveDesign(journal) {
  const key = designClaimKey(journal);
  const { status, payload } = runDesignClaimCriticalSection(key, "claim-design-internal", journal.run_id);
  if (status !== 0 || payload.error_class === "active-design-run-collision") {
    output({
      ok: false,
      error_class: "active-design-run-collision",
      run_id: journal.run_id,
      active_run_id: payload.active_run_id,
      design_sha256: journal.design_sha256,
      message: "this repository already has an active feature-orchestrator run for the same canonical design; resume that run id or explicitly release/reconcile it before choosing another run id"
    });
    process.exit(1);
  }
  if (!payload.ok) throw new Error(payload.message || "design claim critical section failed");
  if (payload.reclaimed) journal.reconciliation_events.push({ at: new Date().toISOString(), node_id: null, event: "reclaimed-inactive-design-claim", prior_run_id: payload.prior_run_id ?? null });
}

function insideDesignClaimLock(key) {
  try {
    const { lockFile } = designClaimPaths(key);
    const fdStat = fs.fstatSync(3);
    const pathStat = fs.statSync(lockFile);
    return fdStat.dev === pathStat.dev && fdStat.ino === pathStat.ino;
  } catch {
    return false;
  }
}

function commandClaimDesignInternal(args) {
  if (!args.run) throw new Error("claim-design-internal requires --run");
  const journal = loadJournal(args.run);
  if (!insideDesignClaimLock(designClaimKey(journal))) throw new Error("claim-design-internal is only valid inside the design-claim flock critical section");
  const result = claimActiveDesignUnlocked(journal);
  if (result.collision) {
    output({ ok: false, error_class: "active-design-run-collision", run_id: result.run_id, active_run_id: result.active_run_id, design_sha256: result.design_sha256 });
    process.exit(1);
  }
  output({ ok: true, kind: "claim-design-internal", reclaimed: result.reclaimed, prior_run_id: result.prior_run_id, run_id: journal.run_id });
}

function commandReleaseDesignClaimInternal(args) {
  if (!args.run) throw new Error("release-design-claim-internal requires --run");
  const journal = loadJournal(args.run);
  const key = designClaimKey(journal);
  if (!insideDesignClaimLock(key)) throw new Error("release-design-claim-internal is only valid inside the design-claim flock critical section");
  const { claimFile } = designClaimPaths(key);
  const claim = readJsonOrNull(claimFile);
  if (claim?.run_id !== journal.run_id) {
    output({ ok: false, error_class: "design-claim-mismatch", run_id: journal.run_id, claim_run_id: claim?.run_id ?? null });
    process.exit(1);
  }
  claim.released = true;
  claim.released_at = new Date().toISOString();
  writeJson(claimFile, claim);
  output({ ok: true, kind: "release-design-claim-internal", run_id: journal.run_id });
}

function commandReleaseDesignClaim(args) {
  if (!args.run || !args.yes) throw new Error("release-design-claim requires --run and explicit --yes after reconciling the prior run");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const nodes = Object.values(journal.nodes ?? {});
    const allTerminal = nodes.every((node) => TERMINAL_CLOSE_STATES.has(node.state));
    const hasExecutionEvidence = nodes.some((node) => node.issue || node.attempts > 0 || node.dispatch_id || node.dispatch_ack || node.pr || node.pr_number || node.worktree || node.terminal_receipt || node.postmerge_artifact);
    if (!allTerminal && hasExecutionEvidence) {
      output({ ok: false, error_class: "design-release-refused", run_id: args.run, message: "refusing to release a design claim with nonterminal execution evidence; reconcile or terminalize the existing run first" });
      process.exit(1);
    }
    const key = designClaimKey(journal);
    const { status, payload } = runDesignClaimCriticalSection(key, "release-design-claim-internal", args.run);
    if (status !== 0 || !payload.ok) {
      output({ ok: false, error_class: payload.error_class ?? "design-release-failed", run_id: args.run, message: payload.message ?? "design release critical section failed" });
      process.exit(1);
    }
    journal.reconciliation_events.push({ at: nowIso(args), node_id: null, event: "operator-design-claim-release" });
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "release-design-claim", schema_version: 1, run_id: args.run });
  });
}

function normalizeLiveIssueRecord(issue) {
  if (!issue || typeof issue !== "object" || Array.isArray(issue)) return null;
  const number = positiveInt(issue.number, 0);
  if (!number) return null;
  return {
    number,
    title: String(issue.title ?? ""),
    body: String(issue.body ?? ""),
    url: String(issue.html_url ?? issue.url ?? ""),
    state: String(issue.state ?? "").toUpperCase()
  };
}

function repositoryFullName() {
  const repoQuery = queryGhJson(["repos/:owner/:repo"], "repository-query-failed");
  if (!repoQuery.ok) return repoQuery;
  const fullName = repoQuery.value?.full_name;
  if (typeof fullName !== "string" || !/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(fullName)) {
    return { ok: false, error: "repository-full-name-malformed", value: null };
  }
  return { ok: true, value: fullName, error: null };
}

function querySearchIssuesPaginated(query, errorLabel) {
  const endpoint = `search/issues?q=${encodeURIComponent(query)}&per_page=100`;
  const result = queryGhJson([endpoint, "--paginate", "--slurp"], errorLabel);
  if (!result.ok) return { ok: false, error: result.error, issues: [] };
  const pages = Array.isArray(result.value) ? result.value : [result.value];
  if (!pages.every((page) => page && typeof page === "object" && !Array.isArray(page) && Array.isArray(page.items))) {
    return { ok: false, error: `${errorLabel}: malformed search page`, issues: [] };
  }
  const items = [];
  let incomplete = false;
  let totalCount = null;
  for (const page of pages) {
    if (page.incomplete_results === true) incomplete = true;
    if (!Number.isSafeInteger(page.total_count) || page.total_count < 0) return { ok: false, error: `${errorLabel}: malformed total_count`, issues: [] };
    if (totalCount !== null && page.total_count !== totalCount) return { ok: false, error: `${errorLabel}: inconsistent paged total_count`, issues: [] };
    totalCount = page.total_count;
    items.push(...page.items);
  }
  if (incomplete) return { ok: false, error: `${errorLabel}: incomplete search results`, issues: [] };
  if (totalCount !== items.length) return { ok: false, error: `${errorLabel}: pagination incomplete (${items.length}/${totalCount})`, issues: [] };
  return { ok: true, error: null, issues: items.map(normalizeLiveIssueRecord).filter(Boolean) };
}

function queryCreatorIssuesPaginated(login, errorLabel) {
  if (!/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$/.test(String(login ?? ""))) return { ok: false, error: `${errorLabel}: malformed user login`, issues: [] };
  const endpoint = `repos/:owner/:repo/issues?creator=${encodeURIComponent(login)}&state=all&per_page=100`;
  const result = queryGhJson([endpoint, "--paginate", "--slurp"], errorLabel);
  if (!result.ok) return { ok: false, error: result.error, issues: [] };
  let pages = null;
  if (Array.isArray(result.value) && result.value.every((page) => Array.isArray(page))) pages = result.value;
  else if (Array.isArray(result.value) && result.value.every((item) => item && typeof item === "object" && !Array.isArray(item))) pages = [result.value];
  if (!pages) return { ok: false, error: `${errorLabel}: malformed issue page`, issues: [] };
  const items = pages.flat().filter((issue) => issue && typeof issue === "object" && !issue.pull_request);
  return { ok: true, error: null, issues: items.map(normalizeLiveIssueRecord).filter(Boolean) };
}

function collectLiveState(graph, journal, options = {}) {
  const live = { issues: [], pull_requests: [], worktrees: [], errors: [] };
  const gh = ghBin();
  const repo = repositoryFullName();
  if (!repo.ok) {
    live.errors.push(repo.error);
  } else {
    const exactQuery = `repo:${repo.value} is:issue "feature-orchestrator run: ${journal.run_id}" in:body`;
    const exactIssues = querySearchIssuesPaginated(exactQuery, "exact-issue-search");
    if (!exactIssues.ok) live.errors.push(exactIssues.error);
    for (const issue of exactIssues.issues) {
      if (!live.issues.some((item) => item.url === issue.url || Number(item.number) === Number(issue.number))) live.issues.push(issue);
    }
    if (journal.issue_creation?.pid || journal.issue_creation_recovery || options.authorFallback) {
      const user = queryGhJson(["user"], "author-user-query-failed");
      const login = user.ok ? user.value?.login : null;
      if (!user.ok) live.errors.push(user.error);
      else {
        const authored = queryCreatorIssuesPaginated(login, "author-issue-fallback");
        if (!authored.ok) live.errors.push(authored.error);
        for (const issue of authored.issues) {
          if (!live.issues.some((item) => item.url === issue.url || Number(item.number) === Number(issue.number))) live.issues.push(issue);
        }
      }
    }
  }

  for (const graphNode of graph.nodes) {
    const node = journal.nodes[graphNode.id];
    const issueNumber = normalizeIssueNumber(node?.issue);
    if (issueNumber) {
      const issueView = spawnSync(gh, ["issue", "view", String(issueNumber), "--json", "number,title,body,url,state"], { encoding: "utf8", timeout: 10000 });
      if (issueView.status === 0) {
        try {
          const issue = JSON.parse(issueView.stdout);
          if (!live.issues.some((item) => item.url === issue.url || Number(item.number) === Number(issue.number))) live.issues.push(issue);
          live.journaledIssueLookupComplete = true;
        } catch { live.errors.push(`issue-view-json:${issueNumber}`); }
      } else live.errors.push(`issue-view:${issueNumber}:${(issueView.stderr || issueView.stdout).trim()}`);
    }
  }
  for (const graphNode of graph.nodes) {
    const branch = branchName(journal.run_id, graphNode.id);
    const prSearch = spawnSync(gh, ["pr", "list", "--state", "all", "--limit", "10", "--head", branch, "--json", "number,title,body,url,state,headRefName"], { encoding: "utf8", timeout: 10000 });
    if (prSearch.status === 0) {
      try {
        for (const pr of JSON.parse(prSearch.stdout)) {
          live.pull_requests.push({
            number: pr.number,
            url: pr.url,
            state: pr.state,
            branch: pr.headRefName ?? branch,
            run_id: (pr.body ?? "").match(/feature-orchestrator run: ([^\s]+)/)?.[1],
            node_id: (pr.body ?? "").match(/(?:^|\n)node: ([^\s]+)/)?.[1],
            graph_hash: (pr.body ?? "").match(/graph sha256: ([a-f0-9]{64})/)?.[1]
          });
        }
      } catch { live.errors.push(`pr-list-json:${branch}`); }
    } else live.errors.push(`pr-list:${branch}:${(prSearch.stderr || prSearch.stdout).trim()}`);
  }
  live.branches = [];
  const branchNames = graph.nodes.map((graphNode) => branchName(journal.run_id, graphNode.id));
  if (branchNames.length) {
    const remote = spawnSync("git", ["ls-remote", "--heads", "origin", ...branchNames], { encoding: "utf8", timeout: 10000 });
    if (remote.status === 0) {
      const found = new Set(remote.stdout.split(/\r?\n/).map((line) => line.match(/refs\/heads\/(.+)$/)?.[1]).filter(Boolean));
      for (const branch of branchNames) if (found.has(branch)) live.branches.push({ name: branch, remote: true });
    } else live.errors.push(`branch-probe-batch:${(remote.stderr || remote.stdout).trim()}`);
  }
  const worktrees = spawnSync("git", ["worktree", "list", "--porcelain"], { encoding: "utf8", timeout: 10000 });
  if (worktrees.status === 0) {
    let current = null;
    for (const line of worktrees.stdout.split("\n")) {
      if (line.startsWith("worktree ")) current = { path: line.slice(9), branch: null };
      else if (line.startsWith("branch refs/heads/") && current) {
        current.branch = line.slice("branch refs/heads/".length);
        live.worktrees.push(current);
        current = null;
      }
    }
  } else live.errors.push(`worktree-list:${(worktrees.stderr || worktrees.stdout).trim()}`);
  return live;
}

function readReconcileFixture(args) {
  if (!args.reconcile_fixture) return null;
  const fixture = readJson(args.reconcile_fixture);
  if (!fixture || fixture.schema_version !== 1) throw new Error("reconcile fixture must be schema_version 1");
  for (const key of ["issues", "pull_requests", "branches", "worktrees", "errors"]) {
    if (fixture[key] !== undefined && !Array.isArray(fixture[key])) throw new Error(`reconcile fixture ${key} must be an array`);
    if (Array.isArray(fixture[key]) && key !== "errors" && fixture[key].some((item) => !item || typeof item !== "object" || Array.isArray(item))) throw new Error(`reconcile fixture ${key} entries must be objects`);
  }
  return fixture;
}

function normalizePrNumber(value) {
  if (Number.isSafeInteger(Number(value)) && Number(value) > 0) return Number(value);
  const match = String(value ?? "").match(/\/pull\/(\d+)(?:[/?#]|$)/);
  return match ? Number(match[1]) : null;
}

function normalizeIssueNumber(value) {
  const match = String(value ?? "").match(/\/issues\/(\d+)(?:[/?#]|$)/);
  return match ? Number(match[1]) : null;
}

function queryExternalPr(prNumber) {
  const result = spawnSync(ghBin(), ["pr", "view", String(prNumber), "--json", "number,url,state,mergedAt,mergeCommit,headRefName,headRefOid,baseRefName,body,changedFiles,isCrossRepository,files"], { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) return { ok: false, error: (result.stderr || result.stdout || "gh pr view failed").trim() };
  try {
    const pr = JSON.parse(result.stdout);
    const changedPaths = Array.isArray(pr.files) ? pr.files.map((file) => file?.path).filter((item) => typeof item === "string" && item.length > 0) : [];
    return { ok: true, pr, changedPaths };
  } catch {
    return { ok: false, error: "gh-pr-view-json" };
  }
}

function queryExternalPrClosingIssues(prNumber) {
  const result = spawnSync(ghBin(), ["pr", "view", String(prNumber), "--json", "closingIssuesReferences"], { encoding: "utf8", timeout: 10000 });
  if (result.error || result.status !== 0) {
    return { ok: false, transportIncomplete: true, error: (result.stderr || result.stdout || result.error?.message || "gh pr view closingIssuesReferences failed").trim(), closing: null };
  }
  try {
    const parsed = JSON.parse(result.stdout);
    const validItem = (item) => {
      if (!item || typeof item !== "object" || Array.isArray(item)) return false;
      if (item.url !== undefined && (typeof item.url !== "string" || item.url.length === 0)) return false;
      if (item.number !== undefined && !Number.isSafeInteger(item.number)) return false;
      return item.url !== undefined || item.number !== undefined;
    };
    if (
      !parsed || typeof parsed !== "object" || Array.isArray(parsed) ||
      !Array.isArray(parsed.closingIssuesReferences) ||
      parsed.closingIssuesReferences.some((item) => !validItem(item))
    ) {
      return { ok: false, transportIncomplete: true, error: "gh-pr-closing-issues-shape", closing: null };
    }
    return { ok: true, transportIncomplete: false, error: null, closing: parsed.closingIssuesReferences };
  } catch {
    return { ok: false, transportIncomplete: true, error: "gh-pr-closing-issues-json", closing: null };
  }
}

function normalizeGithubIssueRef(value) {
  const match = String(value ?? "").match(/^https:\/\/github\.com\/([A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9._-]{1,100})\/issues\/([1-9][0-9]*)\/?(?:[?#]|$)/);
  if (!match) return null;
  const num = Number(match[2]);
  return Number.isSafeInteger(num) ? { repo: match[1].toLowerCase(), number: num } : null;
}

function closingIssueMatchesTarget(issue, targetIssueUrl, targetIssueNumber) {
  const targetRef = normalizeGithubIssueRef(targetIssueUrl);
  if (targetRef) {
    if (typeof issue.url === "string") {
      const candidateRef = normalizeGithubIssueRef(issue.url);
      if (!candidateRef || candidateRef.repo !== targetRef.repo || candidateRef.number !== targetRef.number) return false;
      return issue.number === undefined || (Number.isSafeInteger(issue.number) && issue.number === targetRef.number);
    }
    const repoFull = typeof issue.repository?.nameWithOwner === "string"
      ? issue.repository.nameWithOwner
      : (typeof issue.repository?.owner?.login === "string" && typeof issue.repository?.name === "string"
        ? `${issue.repository.owner.login}/${issue.repository.name}`
        : null);
    return repoFull !== null && repoFull.toLowerCase() === targetRef.repo && Number.isSafeInteger(issue.number) && issue.number === targetRef.number;
  }
  if (typeof issue.url === "string") return normalizeIssueNumber(issue.url) === targetIssueNumber;
  return Number.isSafeInteger(issue.number) && issue.number === targetIssueNumber;
}

function queryGhJson(argv, errorLabel) {
  const result = spawnSync(ghBin(), ["api", ...argv], { encoding: "utf8", timeout: 15000 });
  if (result.status !== 0) return { ok: false, error: `${errorLabel}: ${(result.stderr || result.stdout || "gh api failed").trim()}`, value: null };
  try {
    return { ok: true, value: JSON.parse(result.stdout), error: null };
  } catch {
    return { ok: false, error: `${errorLabel}: malformed JSON`, value: null };
  }
}

function numericId(value) {
  const number = Number(value ?? 0);
  return Number.isSafeInteger(number) ? number : 0;
}

function latestCheckAttempt(rows) {
  return [...rows].sort((a, b) => {
    const byId = numericId(a.id) - numericId(b.id);
    if (byId) return byId;
    return String(a.started_at ?? "").localeCompare(String(b.started_at ?? ""));
  }).at(-1) ?? null;
}

function evaluateRequiredChecks(required, runs, mergeSha) {
  const problems = [];
  const shaRuns = runs.filter((run) => run.head_sha === mergeSha);
  const latestRows = new Map();
  for (const run of shaRuns) {
    const key = `${run.name}\u0000${run.app?.id ?? "none"}\u0000${run.check_suite?.id ?? "none"}`;
    latestRows.set(key, latestCheckAttempt([latestRows.get(key), run].filter(Boolean)));
  }
  for (const requirement of required) {
    const latestCandidates = [...latestRows.values()].filter((run) => run.name === requirement.context && (requirement.integration_id === null || run.app?.id === requirement.integration_id));
    if (!latestCandidates.length) {
      problems.push(`required-check-absent:${requirement.context}`);
      continue;
    }
    for (const latest of latestCandidates) {
      if (latest.status !== "completed") {
        problems.push(`required-check-pending:${requirement.context}`);
        continue;
      }
      if (latest.conclusion === "success") continue;
      if (["neutral", "skipped"].includes(latest.conclusion)) {
        const suiteId = latest.check_suite?.id;
        if (!suiteId) {
          problems.push(`required-check-not-passing:${requirement.context}:${latest.conclusion}-without-suite`);
          continue;
        }
        const suiteRows = [...latestRows.values()].filter((run) => run.check_suite?.id === suiteId);
        if (suiteRows.some((run) => run.status !== "completed")) {
          problems.push(`required-check-pending:${requirement.context}:${latest.conclusion}-while-suite-running`);
        } else if (suiteRows.some((run) => !["success", "neutral", "skipped"].includes(run.conclusion))) {
          problems.push(`required-check-not-passing:${requirement.context}:${latest.conclusion}-after-suite-failure`);
        }
        continue;
      }
      problems.push(`required-check-not-passing:${requirement.context}:${latest.conclusion ?? "null"}`);
    }
  }
  return problems;
}

function greenConclusion(run) {
  return run?.status === "completed" && ["success", "skipped", "neutral"].includes(run.conclusion);
}

function pagedCollection(payload, key, errorLabel) {
  const pages = Array.isArray(payload) ? payload : [payload];
  if (!pages.every((page) => page && typeof page === "object" && !Array.isArray(page) && Array.isArray(page[key]))) {
    return { ok: false, error: `${errorLabel}: malformed page`, items: [] };
  }
  const items = [];
  const seenIds = new Set();
  let totalCount = null;
  for (const page of pages) {
    if (!Number.isSafeInteger(page.total_count) || page.total_count < 0) return { ok: false, error: `${errorLabel}: malformed total_count`, items: [] };
    if (totalCount !== null && page.total_count !== totalCount) return { ok: false, error: `${errorLabel}: inconsistent paged total_count`, items: [] };
    totalCount = page.total_count;
    for (const item of page[key]) {
      if (!item || typeof item !== "object" || Array.isArray(item) || !Number.isSafeInteger(item.id) || item.id <= 0) return { ok: false, error: `${errorLabel}-malformed-row-id`, items: [] };
      if (seenIds.has(item.id)) return { ok: false, error: `${errorLabel}-duplicate-row-id:${item.id}`, items: [] };
      seenIds.add(item.id);
      items.push(item);
    }
  }
  if (totalCount !== items.length) return { ok: false, error: `${errorLabel}: pagination incomplete (${items.length}/${totalCount})`, items: [] };
  if (seenIds.size !== totalCount) return { ok: false, error: `${errorLabel}: pagination drift (${seenIds.size}/${totalCount})`, items: [] };
  return { ok: true, error: null, items };
}

function evaluateRequiredChecksAtMerge(required, runs, headSha, mergedAt) {
  const problems = [];
  const mergeTime = Date.parse(mergedAt);
  if (!Number.isFinite(mergeTime)) return ["missing-merge-timestamp"];
  const shaRuns = runs.filter((run) => run.head_sha === headSha);
  for (const requirement of required) {
    const candidates = shaRuns
      .filter((run) => run.name === requirement.context && run.app?.id === requirement.integration_id)
      .filter((run) => run.started_at && Date.parse(run.started_at) <= mergeTime)
      .sort((a, b) => numericId(a.id) - numericId(b.id));
    const atMerge = candidates.at(-1) ?? null;
    if (!atMerge) {
      problems.push(`required-check-absent-at-merge:${requirement.context}`);
      continue;
    }
    if (atMerge.status !== "completed") {
      problems.push(`required-check-pending-at-merge:${requirement.context}`);
      continue;
    }
    if (!atMerge.completed_at || Date.parse(atMerge.completed_at) > mergeTime) {
      problems.push(`required-check-completed-after-merge:${requirement.context}`);
      continue;
    }
    if (!greenConclusion(atMerge)) {
      problems.push(`required-check-not-green-at-merge:${requirement.context}:${atMerge.conclusion ?? "null"}`);
      continue;
    }
    if (["skipped", "neutral"].includes(atMerge.conclusion) && atMerge.check_suite?.id) {
      const suiteRows = shaRuns.filter((run) => run.check_suite?.id === atMerge.check_suite.id && run.started_at && Date.parse(run.started_at) <= mergeTime);
      if (suiteRows.some((run) => run.status === "completed" && run.completed_at && Date.parse(run.completed_at) <= mergeTime && !greenConclusion(run))) {
        problems.push(`required-check-suite-failed-at-merge:${requirement.context}`);
      }
    }
  }
  return problems;
}

function queryCommitChecks(mergeSha, pr) {
  if (!/^[a-f0-9]{40}$/.test(String(mergeSha ?? ""))) return { ok: false, error: "missing-merge-sha-for-check-query", problems: ["missing-merge-sha-for-check-query"], transportIncomplete: false };
  if (!/^[a-f0-9]{40}$/.test(String(pr?.headRefOid ?? ""))) return { ok: false, error: "missing-pr-head-sha-for-check-query", problems: ["missing-pr-head-sha-for-check-query"], transportIncomplete: false };
  if (!pr?.mergedAt) return { ok: false, error: "missing-merge-timestamp", problems: ["missing-merge-timestamp"], transportIncomplete: false };
  const repoQuery = queryGhJson(["repos/:owner/:repo"], "repository-query-failed");
  if (!repoQuery.ok) return { ok: false, error: repoQuery.error, problems: ["repository-transport-failure"], transportIncomplete: true };
  const branch = repoQuery.value?.default_branch;
  if (typeof branch !== "string" || !/^[A-Za-z0-9._/-]+$/.test(branch) || branch.startsWith("-")) return { ok: false, error: "default-branch-malformed", problems: ["default-branch-malformed"], transportIncomplete: false };
  const encodedBranch = encodeURIComponent(branch);
  const rulesQuery = queryGhJson([`repos/:owner/:repo/rules/branches/${encodedBranch}`, "--paginate", "--slurp"], "branch-rules-query-failed");
  if (!rulesQuery.ok) return { ok: false, error: rulesQuery.error, problems: ["ci-required-rules-transport-failure"], transportIncomplete: true, default_branch: branch };
  if (!Array.isArray(rulesQuery.value) || rulesQuery.value.some((page) => !Array.isArray(page))) return { ok: false, error: "branch-rules-json-shape", problems: ["ci-required-rules-malformed"], transportIncomplete: false, default_branch: branch };
  const rules = rulesQuery.value.flat();
  const knownRuleTypes = new Set(["deletion", "non_fast_forward", "creation", "update", "required_linear_history", "required_signatures", "required_status_checks", "merge_queue"]);
  const unknownRuleTypes = [...new Set(rules.map((rule) => rule?.type).filter((type) => type && !knownRuleTypes.has(type)))];
  if (unknownRuleTypes.length) return { ok: false, error: `unsupported branch rule type(s): ${unknownRuleTypes.join(",")}`, problems: ["ci-required-rules-unsupported"], transportIncomplete: false, default_branch: branch };
  const required = [];
  for (const rule of rules) {
    if (rule?.type !== "required_status_checks") continue;
    for (const check of rule.parameters?.required_status_checks ?? []) {
      if (!required.some((item) => item.context === check.context && item.integration_id === check.integration_id)) {
        required.push({ context: check.context, integration_id: check.integration_id ?? null });
      }
    }
  }
  if (!required.length) return { ok: false, error: "required-check-set-empty", problems: ["ci-required-contexts-missing"], transportIncomplete: false, default_branch: branch };
  if (required.some((check) => check.integration_id === null)) return { ok: false, error: "required-check-context-unpinned", problems: ["ci-required-context-unpinned"], transportIncomplete: false, default_branch: branch };
  const problems = [];
  let transportIncomplete = false;
  const compareQuery = queryGhJson([`repos/:owner/:repo/compare/${mergeSha}...${encodedBranch}`], "merge-containment-query-failed");
  if (!compareQuery.ok) {
    problems.push("postmerge-merge-containment-transport-failure");
    transportIncomplete = true;
  } else if (!["ahead", "identical"].includes(compareQuery.value?.status)) {
    problems.push(`postmerge-merge-commit-not-contained:${compareQuery.value?.status ?? "unknown"}`);
  }
  const pushRunsQuery = queryGhJson([`repos/:owner/:repo/actions/runs?event=push&head_sha=${mergeSha}&branch=${encodedBranch}&per_page=100`, "--paginate", "--slurp"], "postmerge-push-runs-query-failed");
  let pushRuns = [];
  if (!pushRunsQuery.ok) {
    problems.push("postmerge-ci-push-runs-transport-failure");
    transportIncomplete = true;
  } else {
    const pagedPushRuns = pagedCollection(pushRunsQuery.value, "workflow_runs", "postmerge-push-runs");
    if (!pagedPushRuns.ok) {
      problems.push(`postmerge-ci-push-runs-malformed:${pagedPushRuns.error}`);
    } else {
      const mergedTime = Date.parse(pr.mergedAt);
      pushRuns = pagedPushRuns.items.filter((run) => run.event === "push" && run.head_branch === branch && run.head_sha === mergeSha && Number.isFinite(mergedTime) && Date.parse(run.created_at ?? "") >= mergedTime);
      if (!pushRuns.length) problems.push("postmerge-ci-main-push-runs-missing");
      for (const run of pushRuns) {
        if (run.status !== "completed") {
          problems.push(`postmerge-ci-main-push-run-pending:${run.id ?? "unknown"}`);
        } else if (run.conclusion !== "success") {
          problems.push(`postmerge-ci-main-push-run-not-passing:${run.id ?? "unknown"}:${run.conclusion ?? "null"}`);
        }
      }
    }
  }
  const runsQuery = queryGhJson([`repos/:owner/:repo/commits/${pr.headRefOid}/check-runs?per_page=100&filter=all`, "--paginate", "--slurp"], "check-runs-query-failed");
  if (!runsQuery.ok) return { ok: false, error: runsQuery.error, problems: [...problems, "ci-check-runs-transport-failure"], transportIncomplete: true, default_branch: branch };
  const pagedCheckRuns = pagedCollection(runsQuery.value, "check_runs", "check-runs");
  if (!pagedCheckRuns.ok) return { ok: false, error: "check-runs-json-shape", problems: [...problems, `ci-check-runs-malformed:${pagedCheckRuns.error}`], transportIncomplete, default_branch: branch };
  const runs = pagedCheckRuns.items;
  if (!runs.length) return { ok: false, error: "check-runs-empty", problems: [...problems, "ci-check-runs-missing"], transportIncomplete, default_branch: branch };
  problems.push(...evaluateRequiredChecksAtMerge(required, runs, pr.headRefOid, pr.mergedAt));
  return { ok: problems.length === 0, error: problems.length ? problems.join(",") : null, problems, checks: runs, required, authority: "pr-head-at-merge-and-default-branch-push-postmerge", transportIncomplete, default_branch: branch };
}

function verifyExternalPrEvidence(node, receipt, postmerge, args, journal, prefetchedQuery = null) {
  const prNumber = normalizePrNumber(args.pr ?? receipt?.pr ?? postmerge?.pr ?? node.pr_number ?? node.pr);
  if (!prNumber) return { transportOk: true, prMerged: null, prNumber: null, mergeSha: undefined, changedPaths: undefined, problems: ["missing-pr-number"] };
  const query = prefetchedQuery ?? queryExternalPr(prNumber);
  if (!query.ok) return { transportOk: false, prMerged: false, prNumber, problems: ["pr-transport-failure", query.error] };
  const pr = query.pr;
  const merged = pr.state === "MERGED" || Boolean(pr.mergedAt);
  const mergeSha = pr.mergeCommit?.oid;
  const problems = [];
  if (normalizePrNumber(pr.number) !== prNumber) problems.push("pr-number-mismatch");
  if (pr.headRefName !== node.branch) problems.push("pr-branch-mismatch");
  if (pr.isCrossRepository === true) problems.push("pr-cross-repository-head");
  if (!/^[a-f0-9]{40}$/.test(String(pr.headRefOid ?? ""))) problems.push("missing-pr-head-oid");
  if (correlationLine(pr.body, "feature-orchestrator run") !== args.run) problems.push("pr-run-correlation-mismatch");
  if (correlationLine(pr.body, "node") !== node.id) problems.push("pr-node-correlation-mismatch");
  if (correlationLine(pr.body, "graph sha256") !== journal.graph_hash) problems.push("pr-graph-correlation-mismatch");
  if (!Number.isSafeInteger(pr.changedFiles) || !Array.isArray(pr.files) || pr.changedFiles !== pr.files.length) problems.push("pr-file-list-incomplete");
  if (Array.isArray(pr.files) && pr.files.length === 0) problems.push("empty-pr-file-list");
  if (Array.isArray(pr.files) && pr.files.some((file) => typeof file?.path === "string" && (file.path.startsWith(".github/workflows/") || file.path.startsWith(".github/actions/")))) problems.push("untrusted-ci-workflow-editing-pr");
  if (!merged) problems.push("pr-not-merged");
  if (!/^[a-f0-9]{40}$/.test(String(mergeSha ?? ""))) problems.push("missing-merge-commit");
  let checkQuery = null;
  if (merged && /^[a-f0-9]{40}$/.test(String(mergeSha ?? ""))) {
    checkQuery = queryCommitChecks(mergeSha, pr);
    problems.push(...checkQuery.problems);
    if (checkQuery.default_branch && pr.baseRefName !== checkQuery.default_branch) problems.push("pr-base-branch-mismatch");
  }
  let closingTransportIncomplete = false;
  const issueNumber = normalizeIssueNumber(node.issue);
  if (merged && issueNumber) {
    const closingQuery = queryExternalPrClosingIssues(prNumber);
    if (!closingQuery.ok) {
      closingTransportIncomplete = Boolean(closingQuery.transportIncomplete);
      problems.push("pr-closing-issues-unverified");
    } else if (!closingQuery.closing.some((issue) => closingIssueMatchesTarget(issue, node.issue, issueNumber))) {
      problems.push("pr-does-not-close-child-issue");
    }
  }
  if (receipt?.merge_sha && mergeSha && receipt.merge_sha !== mergeSha) problems.push("receipt-merge-sha-mismatch");
  if (postmerge?.merge_commit && mergeSha && postmerge.merge_commit !== mergeSha) problems.push("postmerge-merge-sha-mismatch");
  if (node.pr && normalizePrNumber(node.pr) !== null && normalizePrNumber(node.pr) !== prNumber) problems.push("journaled-pr-mismatch");
  return {
    transportOk: !(checkQuery?.transportIncomplete) && !closingTransportIncomplete,
    prMerged: merged,
    prNumber,
    mergeSha,
    mergedAt: pr.mergedAt,
    changedPaths: query.changedPaths,
    externalUrl: pr.url,
    problems
  };
}

function tallyScript() {
  return process.env.FEATURE_ORCHESTRATOR_TALLY_SCRIPT ?? path.join(pluginRoot(), "scripts", "pipeline-tally.sh");
}

function snapshotTally(journal, node) {
  const script = tallyScript();
  if (!fs.existsSync(script) && !process.env.FEATURE_ORCHESTRATOR_TALLY_SCRIPT) return null;
  const result = spawnSync("bash", [script, "show", "--branch", node.branch], { encoding: "utf8", timeout: 10000 });
  const raw = `${result.stdout ?? ""}${result.stderr ?? ""}`.trim();
  const match = raw.match(/tally: seats=(\d+) ci_cycles=(\d+) fix_rounds=(\d+) agent_rounds=(\d+) ci_wall_s=(\S+)/);
  const snapshot = {
    command: `bash ${script} show --branch ${node.branch}`,
    raw,
    recorded_at: new Date().toISOString(),
    counts: match ? {
      seats: Number(match[1]),
      ci_cycles: Number(match[2]),
      fix_rounds: Number(match[3]),
      agent_rounds: Number(match[4]),
      ci_wall_s: match[5] === "unmeasured" ? null : Number(match[5])
    } : null
  };
  node.tally_snapshot = snapshot;
  return snapshot;
}

function budgetResumeArtifact(journal, runId, nodeId) {
  return {
    node_id: nodeId,
    artifact: journalPath(runId),
    resume_command: `node ${shellQuote(fileURLToPath(import.meta.url))} run --graph ${shellQuote(journal.graph_path ?? "<approved-graph.json>")} --run ${shellQuote(runId)} --resume`,
    disclosure: "Parent scheduling is paused because a correlated child receipt reported paused-budget-capped. Resume is explicit operator intent; the capped child itself resumes through its own session artifact and is never silently redispatched."
  };
}

function releaseSlotIfTerminal(journal, node, beforeState, terminalState) {
  const wasReserved = ["active", "offered", "stalled", "unaccounted", "paused-budget-capped"].includes(beforeState);
  const isTerminal = ["complete", "failed-permanent", "stopped"].includes(terminalState);
  if (wasReserved && isTerminal) journal.ledger.active_slots_reserved = Math.max(0, journal.ledger.active_slots_reserved - 1);
}

function shellQuote(value) {
  return `'${String(value).replaceAll("'", `'\''`)}'`;
}

function childEvidencePaths(node) {
  try {
    const envelope = node.dispatch_envelope_path && fs.existsSync(node.dispatch_envelope_path) ? JSON.parse(fs.readFileSync(node.dispatch_envelope_path, "utf8")) : null;
    const args = envelope?.harness_invoke?.args ?? [];
    const postmergeIndex = args.indexOf("--orchestrator-postmerge-path");
    return {
      receipt: node.terminal_receipt ?? envelope?.receipt_path ?? null,
      postmerge: node.postmerge_artifact ?? (postmergeIndex >= 0 ? args[postmergeIndex + 1] : null)
    };
  } catch {
    return { receipt: node.terminal_receipt ?? null, postmerge: node.postmerge_artifact ?? null };
  }
}

function nextActionSpec(kind, journal, node, context = {}) {
  const controller = fileURLToPath(import.meta.url);
  const adapter = path.join(path.dirname(controller), "dispatch-envelope-adapter.mjs");
  const runArgv = [controller, "run", "--graph", journal.graph_path, "--run", journal.run_id];
  const base = (executionMode, extra = {}) => ({ schema_version: 1, kind, execution_mode: executionMode, executable: null, argv: [], ...extra });
  const autonomous = (argv, extra = {}) => base("autonomous", { executable: process.execPath, argv, ...extra });
  if (kind === "dispatch") return autonomous([...runArgv, "--write-issues"], { action: "run-controller", idempotency_key: `${journal.run_id}/${node.id}/issue-and-dispatch` });
  if (kind === "execute-dispatch") {
    if (context.sequentialBlocked) {
      return base("passive", {
        reason: "degraded sequential mode permits exactly one autonomous offered-child execution at a time",
        execution_group: `${journal.run_id}/degraded-sequential`,
        blocked_by: context.sequentialBlockedBy ?? null
      });
    }
    return autonomous([adapter, "--envelope", node.dispatch_envelope_path, "--expected-sha256", node.dispatch_envelope_sha256, "--controller", controller, "--harness", "claude-code"], {
      action: "execute-dispatch-adapter",
      idempotency_key: `${journal.run_id}/${node.id}/${node.dispatch_id ?? "no-dispatch"}/adapter-execution`,
      env_contract: "adapter-generated-control-secret; no child-visible control authority"
    });
  }
  if (kind === "ingest-child-evidence") {
    const paths = childEvidencePaths(node);
    const argv = [controller, "record-receipt", "--run", journal.run_id, "--node", node.id, "--receipt", paths.receipt ?? "<missing-receipt>"];
    if (paths.postmerge) argv.push("--postmerge-artifact", paths.postmerge);
    return autonomous(argv, { action: "run-controller", idempotency_key: `${journal.run_id}/${node.id}/${node.dispatch_id ?? "no-dispatch"}/terminal-evidence` });
  }
  if (kind === "operator-resume") return base("operator-only", { reason: "clears the explicit operator stop latch; never execute autonomously", operator_command: [process.execPath, ...runArgv, "--resume"] });
  if (kind === "wait") {
    const incomplete = Array.isArray(context.incomplete) ? context.incomplete : [];
    const waitOn = incomplete.length ? "dependencies" : (!node.dispatch_ack && node.dispatch_execution ? "adapter-acceptance" : "accepted-child");
    const reason = waitOn === "dependencies"
      ? "prerequisite nodes are incomplete"
      : (waitOn === "adapter-acceptance" ? "adapter execution lease is awaiting acceptance or terminal classification" : "accepted child is inside its heartbeat/deadline window");
    return base("passive", {
      reason,
      wait_on: waitOn,
      dependency_ids: incomplete,
      session: node.dispatch_ack?.session ?? node.dispatch_execution?.session ?? null,
      deadline_at: node.deadline_at ?? node.dispatch_execution?.acceptance_deadline_at ?? null
    });
  }
  if (kind === "none") return base("passive", { reason: "node requires no further action" });
  if (kind === "probe") return base("operator-only", { reason: "heartbeat is stale; inspect adapter/session liveness before reconciliation", session: node.dispatch_ack?.session ?? null, dispatch_id: node.dispatch_id, heartbeat_at: node.heartbeat_at, deadline_at: node.deadline_at });
  if (kind === "resume-child") return base("operator-only", { reason: "budget-capped child resumes from its own session artifact; parent never silently redispatches", session: node.dispatch_ack?.session ?? null, dispatch_id: node.dispatch_id, branch: node.branch });
  if (kind === "reconcile") {
    return base("operator-only", {
      reason: "automatic advancement is unsafe; inspect the named child artifacts/session before reconciliation",
      run_id: journal.run_id,
      node_id: node.id,
      dispatch_id: node.dispatch_id,
      session: node.dispatch_ack?.session ?? node.dispatch_execution?.session ?? null,
      envelope_path: node.dispatch_envelope_path,
      controller,
      journal_path: journalPath(journal.run_id),
      dispatch_execution: node.dispatch_execution ? {
        state: node.dispatch_execution.state ?? null,
        adapter_pid: node.dispatch_execution.adapter_pid ?? null,
        adapter_pid_start: node.dispatch_execution.adapter_pid_start ?? null,
        failure: node.dispatch_execution.failure ?? null
      } : null,
      inspect_command: (node.dispatch_ack?.session ?? node.dispatch_execution?.session) ? [process.execPath, controller, "inspect-dispatch-execution", "--run", journal.run_id, "--node", node.id, "--dispatch-id", node.dispatch_id ?? "", "--session", node.dispatch_ack?.session ?? node.dispatch_execution?.session] : null,
      operator_command: [process.execPath, ...runArgv],
      operator_command_side_effects: { schedules_work: true, may_create_issues: true, may_emit_dispatches: true },
      receipt_paths: childEvidencePaths(node),
      child_process: node.dispatch_ack ? {
        child_pid: node.dispatch_ack.child_pid ?? null,
        child_pgid: node.dispatch_ack.child_pgid ?? null,
        child_pid_start: node.dispatch_ack.child_pid_start ?? null,
        supervision_contract: node.dispatch_ack.supervision_contract ?? null
      } : null,
      termination: node.dispatch_ack ? {
        required: node.blocker === "deadline-exceeded",
        execution_mode: "operator-only",
        reason: "after post-ack adapter death the controller owns observation and reconciliation, not autonomous process termination; verify the pid start token and pgid before terminating the exact process group",
        inspect_process_command: ["cat", `/proc/${node.dispatch_ack.child_pid}/stat`],
        terminate_process_group_command: ["kill", "-TERM", `-${node.dispatch_ack.child_pgid}`],
        verify_process_group_empty_command: ["ps", "-o", "pid=", "-g", String(node.dispatch_ack.child_pgid)]
      } : null
    });
  }
  throw new Error(`unknown machine action kind ${kind}`);
}

function statusNodes(graph, journal) {
  const resumeGraph = journal.graph_path ?? "<approved-graph.json>";
  const resume = `node ${shellQuote(fileURLToPath(import.meta.url))} run --graph ${shellQuote(resumeGraph)} --run ${shellQuote(journal.run_id)}${journal.stop_requested ? " --resume" : ""}`;
  const nonterminalExecutionOwner = graph.nodes
    .map((graphNode) => journal.nodes[graphNode.id])
    .find((node) => ["active", "stalled", "paused-budget-capped", "unaccounted"].includes(node.state) || (node.state === "offered" && node.dispatch_execution));
  let sequentialExecutionAvailable = !nonterminalExecutionOwner;
  let sequentialExecutionOwner = nonterminalExecutionOwner?.id ?? null;
  return graph.nodes.map((graphNode) => {
    const node = journal.nodes[graphNode.id];
    const incomplete = graphNode.depends_on.filter((dep) => journal.nodes[dep]?.state !== "complete");
    let blocker = node.blocker;
    let nextAction = node.next_action;
    let nextActionKind = "reconcile";
    if (node.state === "pending" && incomplete.length) {
      blocker = `waiting-on:${incomplete.join(",")}`;
      nextAction = `await-prerequisite:${incomplete.join(",")}`;
      nextActionKind = "wait";
    } else if (node.state === "pending") {
      blocker = journal.stop_requested ? "stop-scheduling-requested" : null;
      nextAction = journal.stop_requested ? "operator-resume-required" : "dispatch";
      nextActionKind = journal.stop_requested ? "operator-resume" : "dispatch";
    } else if (node.state === "offered") {
      blocker = blocker ?? "awaiting-harness-acceptance";
      if (!node.dispatch_execution) {
        nextAction = nextAction ?? "execute-dispatch-adapter-or-operator-reset";
        nextActionKind = "execute-dispatch";
      } else if (node.dispatch_execution.state === "starting") {
        nextAction = nextAction ?? "await-adapter-acceptance-or-deadline";
        nextActionKind = "wait";
      } else {
        nextAction = nextAction ?? "reconcile-failed-pre-acceptance-lease";
        nextActionKind = "reconcile";
      }
    } else if (node.state === "active") {
      blocker = null;
      if (node.child_exit) {
        nextAction = "child-process-exited; ingest receipt/postmerge evidence or reconcile missing evidence";
        nextActionKind = "ingest-child-evidence";
      } else {
        nextAction = "await-terminal-receipt-and-postmerge-evidence";
        nextActionKind = "wait";
      }
    } else if (node.state === "stalled") {
      blocker = blocker ?? "heartbeat-stale";
      nextAction = nextAction ?? "probe-child-heartbeat";
      nextActionKind = "probe";
    } else if (node.state === "unaccounted") {
      blocker = blocker ?? "missing-or-ambiguous-terminal-evidence";
      nextAction = nextAction ?? "reconcile-child-artifacts";
      nextActionKind = "reconcile";
    } else if (node.state === "paused-budget-capped") {
      blocker = blocker ?? "budget-capped";
      nextAction = nextAction ?? "resume-child-from-its-session-artifact; then record terminal evidence";
      nextActionKind = "resume-child";
    } else if (TERMINAL_CLOSE_STATES.has(node.state)) {
      blocker = null;
      nextAction = "none";
      nextActionKind = "none";
    }
    const sequentialBlocked = nextActionKind === "execute-dispatch" && !sequentialExecutionAvailable;
    if (nextActionKind === "execute-dispatch" && sequentialExecutionAvailable) {
      sequentialExecutionAvailable = false;
      sequentialExecutionOwner = node.id;
    }
    return {
      id: node.id,
      state: node.state,
      evidence_class: node.evidence_class,
      evidence: {
        class: node.evidence_class,
        receipt: node.terminal_receipt,
        postmerge_artifact: node.postmerge_artifact,
        heartbeat_at: node.heartbeat_at,
        deadline_at: node.deadline_at
      },
      blocker,
      next_action: nextAction,
      next_action_kind: nextActionKind,
      next_action_spec: nextActionSpec(nextActionKind, journal, node, { incomplete, sequentialBlocked, sequentialBlockedBy: sequentialExecutionOwner }),
      links: { issue: node.issue, pr: node.pr, worktree: node.worktree, branch: node.branch },
      foreign_collision: Boolean(node.foreign_collision),
      tally_snapshot: node.tally_snapshot,
      resume_command: resume
    };
  });
}

function statusTree(graph, journal) {
  const lines = [`run=${journal.run_id}`];
  for (const node of statusNodes(graph, journal)) {
    const links = [`branch=${node.links.branch}`];
    if (node.links.issue) links.push(`issue=${node.links.issue}`);
    if (node.links.pr) links.push(`pr=${node.links.pr}`);
    lines.push(`- ${node.id} state=${node.state} evidence=${node.evidence.class} blocker=${node.blocker ?? "none"} next_action=${node.next_action} ${links.join(" ")} resume_command=${node.resume_command}`);
  }
  return lines.join("\n");
}

function readGraph(args) {
  if (!args.graph) throw new Error("preview/approve/run/canonicalize require --graph <file>");
  const graph = readJson(args.graph);
  const validation = validateGraph(graph);
  if (!validation.ok) {
    output({ ok: false, error_class: "schema-validation", errors: validation.errors });
    process.exit(2);
  }
  validateInputs(graph, args);
  return graph;
}

function runPreviewLike(args, includeWrites = true) {
  const graph = readGraph(args);
  const policy = validatePolicy(graph, { maxFeatures: positiveInt(args.max_features, 5), concurrency: positiveInt(args.max_concurrency, 2) });
  if (!policy.ok) {
    output({ ok: false, error_class: "policy-validation", errors: policy.errors });
    process.exit(3);
  }
  const bytes = canonicalBytes(graph);
  const graphHash = sha256(bytes);
  const runId = args.run ?? "preview";
  const previews = publicWritePreviews(graph, runId, graphHash);
  const findings = [];
  scanSecret(previews, "public_writes", findings);
  if (findings.length && includeWrites) {
    output({ ok: false, error_class: "secret-scan", findings });
    process.exit(4);
  }
  return { graph, bytes, graphHash, previews, runId };
}

function ghBin() {
  const override = process.env.FEATURE_ORCHESTRATOR_GH_BIN;
  if (override) {
    if (!process.env.FEATURE_ORCHESTRATOR_STATE_ROOT) {
      throw new Error("FEATURE_ORCHESTRATOR_GH_BIN is a fixture-only override and requires an isolated FEATURE_ORCHESTRATOR_STATE_ROOT");
    }
    return override;
  }
  return "gh";
}

function createGithubIssue(preview) {
  const result = spawnSync(ghBin(), ["issue", "create", "--title", preview.title, "--body", preview.body], { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) throw new Error(`gh issue create failed for ${preview.node_id}: ${result.stderr || result.stdout}`);
  const url = result.stdout.trim().split(/\s+/).find((token) => token.startsWith("http"));
  if (!url) throw new Error(`gh issue create did not return a URL for ${preview.node_id}`);
  return { node_id: preview.node_id, issue: url };
}

function issueCleanupAction(node) {
  const base = `feature-orchestrator terminal reconciliation\nrun: ${node.run_id}\nnode: ${node.id}\nstate: ${node.state}\nevidence: ${node.evidence_class}\n`;
  if (TERMINAL_CLOSE_STATES.has(node.state)) {
    return { close: true, label: "orchestrator-terminal", body: `${base}action: closing this immutable child issue because the node reached a terminal state.` };
  }
  if (TERMINAL_OPEN_STATES.has(node.state)) {
    return { close: false, label: "orchestrator-blocked", body: `${base}action: leaving this child issue open and visibly blocked pending reconciliation.` };
  }
  return null;
}

function commandPreview(args) {
  const { graph, bytes, graphHash, previews, runId } = runPreviewLike(args);
  const states = Object.fromEntries(graph.nodes.map((node) => [node.id, "pending"]));
  const ready = readyNodes(graph, states);
  output({
    ok: true,
    kind: "preview",
    schema_version: 1,
    canonical_bytes_sha256: graphHash,
    graph_hash: graphHash,
    bytes_canonical: true,
    graph: {
      nodes: graph.nodes.map((node) => ({
        id: node.id,
        title: node.title,
        depends_on: node.depends_on,
        file_hints: node.file_hints,
        shared_resources: node.shared_resources
      })),
      edges: graph.nodes.flatMap((node) => node.depends_on.map((dep) => ({ from: dep, to: node.id }))),
      depth: graphDepth(graph),
      independent_frontier: ready,
      overlap_findings: overlapFindings(graph),
      resource_findings: overlapFindings(graph).filter((finding) => finding.shared_resources.length > 0)
    },
    concurrency: { max_concurrent: positiveInt(args.max_concurrency, 2), mode: "harness-mediated-prototype", parallel_evidence_required: true, sequential_fallback: true },
    cost_multiplication: { multiplier: graph.nodes.length, unit: "soleur:one-shot-child", shape: "linear-in-approved-features; concurrency affects wall time, not total child count", child_caps: childCaps(args) },
    public_writes: includeRedactedWrites(previews, runId, graphHash),
    public_write_hash: sha256(JSON.stringify(previews)),
    public_writes_sha256: sha256(JSON.stringify(previews)),
    decision_disclosure: "Approval signs the exact canonical graph bytes and exact public-write previews. Mutation after approval refuses dispatch.",
    bytes_length: Buffer.byteLength(bytes)
  });
}

function includeRedactedWrites(previews, runId, graphHash) {
  return previews.map((preview) => ({ ...preview, issue: preview.issue ?? `dry-run:${runId}/${preview.node_id}`, graph_hash: graphHash }));
}

function commandCanonicalize(args) {
  if (!args.out) throw new Error("canonicalize requires --out <file>");
  const { graph, bytes, graphHash } = runPreviewLike(args, false);
  fs.mkdirSync(path.dirname(path.resolve(args.out)), { recursive: true });
  fs.writeFileSync(args.out, bytes);
  output({ ok: true, kind: "canonicalize", canonical_bytes_sha256: graphHash, out: path.resolve(args.out), bytes_length: Buffer.byteLength(bytes) });
}

function commandIntake(args) {
  if (!args.design) throw new Error("intake requires --design <file>");
  if (path.isAbsolute(args.design) || args.design.includes("..") || /[\s;`$()|&<>]/.test(args.design)) {
    throw new Error("intake requires a repository-relative design path without whitespace, parent traversal, or shell metacharacters");
  }
  const bytes = fs.readFileSync(args.design);
  output({
    ok: true,
    kind: "decomposition-intake",
    schema_version: 1,
    design_path: args.design,
    design_sha256: sha256(bytes),
    parent_issue: args.parent_issue ? positiveInt(args.parent_issue, 0) : null,
    origin: {
      design_path: args.design,
      design_sha256: sha256(bytes),
      parent_issue: args.parent_issue ? positiveInt(args.parent_issue, 0) : null
    },
    graph_contract: "plugins/soleur/skills/feature-orchestrator/references/graph-schema.md",
    instructions: [
      "Read the design and relevant repository context before proposing boundaries.",
      "Author one independent node per feature, explicit depends_on edges, file_hints, exclusions, acceptance evidence, and controlled shared_resources.",
      "Copy the emitted origin object verbatim into the candidate graph top level; it is the durable design/parent lineage signed by approval.",
      "Write the candidate graph as JSON, canonicalize it, inspect preview public writes, then approve only after operator confirmation."
    ]
  });
}

function commandApprove(args) {
  if (!args.run) throw new Error("approve requires --run <id>");
  if (!args.yes) throw new Error("approve requires --yes after exact preview inspection");
  const { graph, bytes, graphHash, previews } = runPreviewLike(args);
  return withRunLock(args.run, () => {
    const approvalExists = fs.existsSync(approvalPath(args.run));
    const journalExists = fs.existsSync(journalPath(args.run));
    if (approvalExists && journalExists) {
      output({ ok: false, error_class: "run-id-collision", run_id: args.run, message: "run id already has approval/journal state; choose a fresh run id rather than overwriting durable orchestration state" });
      process.exit(1);
    }
    if ((approvalExists || journalExists) && !(approvalExists && journalExists)) {
      let recoverable = false;
      try {
        if (approvalExists) recoverable = readJson(approvalPath(args.run))?.graph_hash === graphHash;
        if (journalExists) {
          const prior = readJson(journalPath(args.run));
          recoverable = prior?.graph_hash === graphHash && Object.values(prior.nodes ?? {}).every((node) => node.state === "pending" && node.attempts === 0 && !node.issue && !node.pr);
        }
      } catch {
        recoverable = false;
      }
      if (!recoverable) {
        output({ ok: false, error_class: "run-id-collision", run_id: args.run, message: "run id has incomplete or divergent approval/journal state; reconcile it explicitly rather than overwriting durable orchestration state" });
        process.exit(1);
      }
    }
    fs.mkdirSync(runDir(args.run), { recursive: true });
    const approvedGraphPath = path.join(runDir(args.run), "approved-graph.json");
    writeFileAtomic(approvedGraphPath, bytes);
    const approval = {
      schema_version: 1,
      run_id: args.run,
      graph_hash: graphHash,
      public_write_hash: sha256(JSON.stringify(previews)),
      graph_path: approvedGraphPath,
      design_path: graph.origin.design_path,
      design_sha256: graph.origin.design_sha256,
      parent_issue: graph.origin.parent_issue,
      max_concurrency: positiveInt(args.max_concurrency, 2),
      max_features: positiveInt(args.max_features, 5),
      child_caps: childCaps(args),
      source_graph_path: path.resolve(args.graph),
      approved_at: new Date().toISOString(),
      approved_bytes: "canonical graph bytes, exact public-write previews, child caps, and the deterministic dispatch-envelope v1 transformation"
    };
    writeJson(approvalPath(args.run), approval);
    const journal = buildJournal(graph, args.run, approval, previews);
    journal.child_caps = childCaps(args);
    journal.max_concurrency = positiveInt(args.max_concurrency, 2);
    journal.max_features = positiveInt(args.max_features, 5);
    journal.stall_after_minutes = positiveInt(args.stall_minutes, 30);
    journal.deadline_minutes = positiveInt(args.deadline_minutes, 360);
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "approval", schema_version: 1, run_id: args.run, approval_path: approvalPath(args.run), graph_hash: graphHash, public_write_hash: approval.public_write_hash });
  });
}

function runVerbArgs(args, verb) {
  const argv = [verb, "--run", args.run, "--graph", args.graph];
  for (const key of ["child_max_seats", "child_max_ci_cycles", "child_max_fix_rounds", "child_max_agent_rounds", "stall_minutes", "deadline_minutes", "now"]) {
    if (args[key] !== undefined) argv.push(`--${key.replaceAll("_", "-")}`, String(args[key]));
  }
  if (args.offline_mock) argv.push("--offline-mock");
  if (args.resume) argv.push("--resume");
  return argv;
}

function invokeControllerJson(argv, errorClass) {
  const call = callControllerVerb(argv, 60000);
  if (call.status !== 0) {
    process.stdout.write(call.stdout);
    process.stderr.write(call.stderr);
    process.exit(call.status ?? 1);
  }
  const payload = lastJsonLine(call.stdout);
  if (!payload?.ok) {
    output({ ok: false, error_class: errorClass, message: "internal controller verb returned malformed success output" });
    process.exit(1);
  }
  return payload;
}

function commandRunInitialInternal(args) {
  const graph = readGraph(args);
  const result = withRunLock(args.run, () => {
    const { approval, previews } = ensureApproval(graph, args);
    const journal = loadJournal(args.run);
    if (journal.graph_hash !== graphHashPure(graph)) throw new Error("journal graph hash does not match approved graph");
    validateJournalAgainstGraph(journal, graph);
    journal.graph_path = journal.graph_path ?? path.resolve(args.graph);
    journal.child_caps = journal.child_caps ?? childCaps(args);
    if (JSON.stringify(journal.child_caps) !== JSON.stringify(approval.child_caps)) throw new Error("child caps diverge from approval");
    journal.stall_after_minutes = journal.stall_after_minutes ?? positiveInt(args.stall_minutes, 30);
    journal.deadline_minutes = journal.deadline_minutes ?? positiveInt(args.deadline_minutes, 360);
    if (!args.offline_mock) claimActiveDesign(journal);
    const at = nowIso(args);
    if (journal.stop_requested && args.resume) {
      journal.stop_requested = false;
      journal.reconciliation_events.push({ at, node_id: null, event: "operator-resume" });
    }
    const passiveBudgetHold = Object.values(journal.nodes).find((node) => node.state === "paused-budget-capped");
    if ((journal.stop_requested || (passiveBudgetHold && !args.resume))) {
      updateStalls(graph, journal, at);
      if (journal.stop_requested) {
        writeJson(journalPath(args.run), journal);
        return { payload: { ok: true, kind: "run", run_id: args.run, graph_hash: journal.graph_hash, stop_requested: true, dispatch_envelopes: [], reconciliation_events: [], ledger: journal.ledger, journal_path: journalPath(args.run) } };
      }
      journal.budget_capped = true;
      journal.budget_resume = budgetResumeArtifact(journal, args.run, passiveBudgetHold.id);
      writeJson(journalPath(args.run), journal);
      return { payload: { ok: true, kind: "run", run_id: args.run, graph_hash: journal.graph_hash, budget_capped: true, budget_resume: journal.budget_resume, dispatch_envelopes: [], reconciliation_events: [], ledger: journal.ledger, journal_path: journalPath(args.run) } };
    }
    let staleIssueCreationRecovery = null;
    if (journal.issue_creation?.pid) {
      if (adapterProcessAlive(journal.issue_creation.pid, journal.issue_creation.pid_start)) {
        return { issueCreationBusy: true, node_ids: journal.issue_creation.node_ids ?? [] };
      }
      const attemptedNodeIds = issueCreationAttemptedNodeIds(args.run, journal.issue_creation);
      staleIssueCreationRecovery = { pid: journal.issue_creation.pid, node_ids: attemptedNodeIds, started_at: journal.issue_creation.started_at ?? null };
      journal.issue_creation_recovery = { recovered_from_pid: journal.issue_creation.pid, creation_id: journal.issue_creation.creation_id ?? null, node_ids: attemptedNodeIds, started_at: journal.issue_creation.started_at ?? null, detected_at: at, reason: "crashed-or-uncertain-issue-creation" };
      journal.reconciliation_events.push({ at, node_id: null, event: "stale-issue-creation-marker-cleared", pid: journal.issue_creation.pid });
      delete journal.issue_creation;
    }
    writeJson(journalPath(args.run), journal);
    return { previews, staleIssueCreationRecovery };
  });
  output({ ok: true, kind: "run-initial-internal", schema_version: 1, run_id: args.run, result });
}

function commandRunApplyInternal(args) {
  const graph = readGraph(args);
  const schedulingPass = positiveInt(args.scheduling_pass, 0, 0);
  const result = withRunLock(args.run, () => {
    const { previews } = ensureApproval(graph, args);
    const journal = loadJournal(args.run);
    if (journal.graph_hash !== graphHashPure(graph)) throw new Error("journal graph hash does not match approved graph");
    validateJournalAgainstGraph(journal, graph);
    const live = args.live_file ? readJson(args.live_file) : null;
    const at = nowIso(args);
    const reconciliationEvents = live ? reconcileWithLiveState(graph, journal, live, at) : [];
    updateStalls(graph, journal, at);
    if (args.write_issues && schedulingPass === 0) {
      if (journal.issue_creation?.pid) {
        return { issueCreationBusy: true, node_ids: journal.issue_creation.node_ids ?? [], creation_id: journal.issue_creation.creation_id ?? null };
      }
      const recoveryNodeIds = new Set(journal.issue_creation_recovery?.node_ids ?? []);
      const uncertain = previews.filter((preview) => (journal.nodes[preview.node_id].issue_creation_uncertain || recoveryNodeIds.has(preview.node_id)) && !journal.nodes[preview.node_id].issue);
      if (uncertain.length) {
        return { ambiguousIssueCreation: uncertain.map((preview) => ({ node_id: preview.node_id, ...journal.nodes[preview.node_id].issue_creation_uncertain })) };
      }
      const missing = previews.filter((preview) => !journal.nodes[preview.node_id].issue && !journal.nodes[preview.node_id].foreign_collision && journal.nodes[preview.node_id].state === "pending");
      if (missing.length) {
        const pid = positiveInt(args.creator_pid, 0);
        const creationId = crypto.randomBytes(16).toString("hex");
        journal.issue_creation = { creation_id: creationId, pid, pid_start: processStartToken(pid), node_ids: missing.map((preview) => preview.node_id), started_at: at, progress_file: `issue-creation-progress.${creationId}.json` };
        writeJson(journalPath(args.run), journal);
        return { needsIssueCreation: missing, creationId, reconciliationEvents };
      }
    }

    const states = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
    const maxConcurrency = positiveInt(journal.max_concurrency, 2);
    const schedulingConcurrency = args.offline_mock ? maxConcurrency : 1;
    const ready = readyNodes(graph, states, { concurrency: schedulingConcurrency });
    const missingIssue = ready.filter((nodeId) => !journal.nodes[nodeId].issue && !args.offline_mock);
    if (missingIssue.length) {
      writeJson(journalPath(args.run), journal);
      return { missingIssue };
    }
    const envelopes = [];
    const budgetPerNode = graph.nodes.length;
    const availableSlots = Math.max(0, schedulingConcurrency - journal.ledger.active_slots_reserved);
    for (const nodeId of ready) {
      if (envelopes.length >= Math.min(schedulingConcurrency, availableSlots)) break;
      if (journal.ledger.approved_dispatch_count >= budgetPerNode) break;
      const node = journal.nodes[nodeId];
      if (node.foreign_collision || node.prior_unaccepted_execution) continue;
      const graphNode = graph.nodes.find((item) => item.id === nodeId);
      const preview = previews.find((item) => item.node_id === nodeId);
      if (node.issue) preview.issue = node.issue;
      else preview.issue = `dry-run:${args.run}/${nodeId}`;
      const dispatchId = crypto.randomUUID();
      const envelope = dispatchEnvelope(graph, args.run, graphNode, preview, runDir(args.run), journal.child_caps, dispatchId);
      const envelopePath = path.join(runDir(args.run), "dispatches", `${nodeId}-${dispatchId}.json`);
      envelope.envelope_path = envelopePath;
      writeJson(envelopePath, envelope);
      envelope.envelope_sha256 = sha256(fs.readFileSync(envelopePath, "utf8"));
      envelopes.push(envelope);
      const before = node.state;
      setNodeState(journal, node, "offered", at, "dispatch-offered");
      node.attempts += 1;
      node.dispatch_id = dispatchId;
      node.dispatch_ack = null;
      node.dispatch_envelope_path = envelopePath;
      node.dispatch_envelope_sha256 = envelope.envelope_sha256;
      node.started_at = null;
      node.heartbeat_at = null;
      node.deadline_at = null;
      node.offered_at = at;
      node.offer_acceptance_deadline_at = addMinutes(at, 5);
      node.evidence_class = "missing";
      node.blocker = null;
      node.next_action = "await-harness-dispatch-ack";
      journal.ledger.active_slots_reserved += 1;
      journal.reconciliation_events.push({ at, node_id: nodeId, event: "dispatch-offered", before, dispatch_id: dispatchId, envelope_sha256: envelope.envelope_sha256 });
    }
    writeJson(journalPath(args.run), journal);
    return {
      payload: {
        ok: true,
        kind: "run",
        schema_version: 1,
        run_id: args.run,
        graph_hash: journal.graph_hash,
        disclosure: "Envelopes are emitted for the harness; this controller did not invoke soleur:one-shot.",
        dispatch_envelopes: envelopes,
        reconciliation_events: reconciliationEvents,
        ledger: journal.ledger,
        parallelism: args.offline_mock ? "prototype-parallel" : "degraded-sequential",
        journal_path: journalPath(args.run)
      }
    };
  });
  output({ ok: true, kind: "run-apply-internal", schema_version: 1, run_id: args.run, result });
}

function commandRunFinalizeIssueCreationInternal(args) {
  if (!args.creation_file || !args.creation_id) throw new Error("run-finalize-issue-creation-internal requires --creation-file and --creation-id");
  const graph = readGraph(args);
  const result = withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    if (journal.graph_hash !== graphHashPure(graph)) throw new Error("journal graph hash does not match approved graph");
    validateJournalAgainstGraph(journal, graph);
    const payload = readJson(args.creation_file);
    if (payload?.schema_version !== 1 || payload.run_id !== args.run || payload.creation_id !== args.creation_id || !Array.isArray(payload.created) || (payload.uncertain !== undefined && !Array.isArray(payload.uncertain)) || (payload.unattempted_nodes !== undefined && (!Array.isArray(payload.unattempted_nodes) || payload.unattempted_nodes.some((nodeId) => typeof nodeId !== "string")))) throw new Error("issue-creation-finalize-payload-malformed");
    if (journal.issue_creation?.creation_id !== args.creation_id) throw new Error("issue-creation-finalize-stale-or-token-mismatch");
    const at = nowIso(args);
    for (const item of payload.created) {
      const node = journal.nodes[item.node_id];
      if (node && !node.issue && node.state === "pending") {
        node.issue = item.issue;
        journal.reconciliation_events.push({ at, node_id: item.node_id, event: "created-issue", issue: item.issue });
      }
    }
    const uncertain = payload.uncertain ?? [];
    for (const item of uncertain) {
      const node = journal.nodes[item.node_id];
      if (!node) throw new Error("issue-creation-finalize-payload-malformed");
      node.issue_creation_uncertain = { at, creation_id: args.creation_id, error: String(item.error ?? "ambiguous issue create result") };
      journal.reconciliation_events.push({ at, node_id: item.node_id, event: "ambiguous-issue-write", creation_id: args.creation_id });
    }
    if (uncertain.length) {
      journal.issue_creation_recovery = { recovered_from_pid: journal.issue_creation?.pid ?? null, creation_id: args.creation_id, node_ids: uncertain.map((item) => item.node_id), started_at: journal.issue_creation?.started_at ?? null, detected_at: at, reason: "ambiguous-issue-write" };
    }
    delete journal.issue_creation;
    writeJson(journalPath(args.run), journal);
    return { finalized: payload.created.length };
  });
  output({ ok: true, kind: "run-finalize-issue-creation-internal", schema_version: 1, run_id: args.run, result });
}

function commandClearIssueCreationUncertainty(args) {
  if (!args.run || !args.node || !args.yes) throw new Error("clear-issue-creation-uncertainty requires --run, --node, and explicit --yes after independent absence inspection");
  const journal = loadJournal(args.run);
  const graph = graphForJournal(journal);
  const node = journal.nodes[args.node];
  if (!node) {
    output({ ok: false, error_class: "node-not-found", run_id: args.run, node_id: args.node });
    process.exit(1);
  }
  const recoveryNodeIds = new Set(journal.issue_creation_recovery?.node_ids ?? []);
  if (!node.issue_creation_uncertain && !recoveryNodeIds.has(node.id) && !node.issue) {
    output({ ok: false, error_class: "issue-creation-uncertainty-absent", run_id: args.run, node_id: args.node, message: "no ambiguous issue-creation uncertainty is journaled for this node" });
    process.exit(1);
  }
  const live = collectLiveState(graph, journal, { authorFallback: true });
  if (live.errors.length) {
    output({ ok: false, error_class: "reconciliation-transport-failure", run_id: args.run, node_id: args.node, errors: live.errors, message: "absence proof requires a complete exact-key search and live-author fallback; retry after transport recovery" });
    process.exit(1);
  }
  live.issue_absence_proof = { run_id: args.run, node_id: args.node, author_fallback: true, collected_at: nowIso(args) };
  const liveFile = path.join(runDir(args.run), `issue-clearance-live.${process.pid}.${crypto.randomBytes(8).toString("hex")}.json`);
  writeJson(liveFile, live);
  const finalize = callControllerVerb(["clear-issue-creation-uncertainty-internal", "--run", args.run, "--node", args.node, "--yes", "--live-file", liveFile]);
  process.stdout.write(finalize.stdout);
  process.stderr.write(finalize.stderr);
  process.exit(finalize.status ?? 1);
}

function commandClearIssueCreationUncertaintyInternal(args) {
  if (!args.run || !args.node || !args.yes || !args.live_file) throw new Error("clear-issue-creation-uncertainty-internal requires --run, --node, --yes, and --live-file");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const graph = graphForJournal(journal);
    const node = journal.nodes[args.node];
    if (!node) {
      output({ ok: false, error_class: "node-not-found", run_id: args.run, node_id: args.node });
      process.exit(1);
    }
    if (journal.issue_creation?.pid) {
      output({ ok: false, error_class: "issue-creation-in-progress", run_id: args.run, node_id: args.node, nodes: journal.issue_creation.node_ids ?? [], message: "refusing to clear issue-creation uncertainty while any issue-creation ownership marker is present; reconcile the marker first" });
      process.exit(1);
    }
    const live = readJson(args.live_file);
    const proof = live?.issue_absence_proof;
    if (!live || !Array.isArray(live.errors) || live.errors.length || proof?.run_id !== args.run || proof?.node_id !== args.node || proof.author_fallback !== true) {
      output({ ok: false, error_class: "issue-creation-absence-proof-missing", run_id: args.run, node_id: args.node, message: "refusing to clear issue-creation uncertainty without a fresh complete exact-key plus live-author absence proof" });
      process.exit(1);
    }
    const uncertainBefore = node.issue_creation_uncertain ?? null;
    const recoveryBefore = journal.issue_creation_recovery ?? null;
    const recoveryNodeIds = new Set(recoveryBefore?.node_ids ?? []);
    const wasUncertain = Boolean(uncertainBefore) || recoveryNodeIds.has(node.id);
    const at = nowIso(args);
    reconcileWithLiveState(graph, journal, live, at);
    if (node.foreign_collision || node.blocker === "foreign-collision") {
      writeJson(journalPath(args.run), journal);
      output({ ok: false, error_class: "issue-creation-absence-proof-inconclusive", run_id: args.run, node_id: args.node, message: "a correlated but non-exact issue or ownership collision was observed; absence proof is inconclusive and no replacement write is authorized" });
      process.exit(1);
    }
    if (node.issue) {
      writeJson(journalPath(args.run), journal);
      output({ ok: true, kind: "clear-issue-creation-uncertainty", schema_version: 1, run_id: args.run, node_id: args.node, cleared: false, adopted_issue: node.issue, absence_proof: true, message: "exact-key reconciliation adopted the issue; no operator uncertainty clearance was needed" });
      return;
    }
    if (!wasUncertain) {
      writeJson(journalPath(args.run), journal);
      output({ ok: false, error_class: "issue-creation-uncertainty-absent", run_id: args.run, node_id: args.node, message: "no ambiguous issue-creation uncertainty is journaled for this node" });
      process.exit(1);
    }
    delete node.issue_creation_uncertain;
    node.issue_creation_absence_proof = { at, run_id: args.run, node_id: node.id, exact_key_search: true, live_author_fallback: true };
    if (journal.issue_creation_recovery) {
      journal.issue_creation_recovery.node_ids = (journal.issue_creation_recovery.node_ids ?? []).filter((nodeId) => nodeId !== node.id);
      if (!journal.issue_creation_recovery.node_ids.length) delete journal.issue_creation_recovery;
    }
    journal.reconciliation_events.push({ at, node_id: node.id, event: "ambiguous-issue-write-cleared-after-absence-proof", creation_id: uncertainBefore?.creation_id ?? recoveryBefore?.creation_id ?? null });
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "clear-issue-creation-uncertainty", schema_version: 1, run_id: args.run, node_id: args.node, cleared: true, absence_proof: true });
  });
}

function commandRun(args, schedulingPass = 0) {
  if (!args.run) throw new Error("run requires --run <id>");
  if (args.offline_mock && args.write_issues) throw new Error("--offline-mock cannot be combined with --write-issues");
  if (args.reconcile_fixture && !args.offline_mock && !process.env.FEATURE_ORCHESTRATOR_STATE_ROOT) throw new Error("--reconcile-fixture requires explicit --offline-mock fixture validation or an isolated FEATURE_ORCHESTRATOR_STATE_ROOT");
  const graph = readGraph(args);

  const initial = invokeControllerJson(runVerbArgs(args, "run-initial-internal"), "run-initial-malformed").result;
  if (initial.payload) {
    output(initial.payload);
    return;
  }
  if (initial.issueCreationBusy) {
    output({ ok: false, error_class: "issue-creation-in-progress", run_id: args.run, nodes: initial.node_ids, message: "another live controller process is creating child issues outside the journal lock; retry after it exits or reconcile after clearing the stale marker" });
    process.exit(1);
  }

  let live = readReconcileFixture(args);
  if (!live && !args.offline_mock) live = collectLiveState(graph, loadJournal(args.run), { authorFallback: Boolean(initial.staleIssueCreationRecovery) });
  if (live?.errors?.length) {
    output({ ok: false, error_class: "reconciliation-transport-failure", errors: live.errors, run_id: args.run });
    process.exit(1);
  }
  let liveFile = null;
  if (live) {
    liveFile = path.join(runDir(args.run), `reconcile-live.${process.pid}.${schedulingPass}.json`);
    writeJson(liveFile, live);
  }

  const applyArgv = runVerbArgs(args, "run-apply-internal");
  if (args.write_issues) applyArgv.push("--write-issues");
  applyArgv.push("--scheduling-pass", String(schedulingPass), "--creator-pid", String(process.pid));
  if (liveFile) applyArgv.push("--live-file", liveFile);
  const applied = invokeControllerJson(applyArgv, "run-apply-malformed").result;

  if (applied.issueCreationBusy) {
    output({ ok: false, error_class: "issue-creation-in-progress", run_id: args.run, nodes: applied.node_ids, message: "another controller process owns issue creation outside the journal lock; retry after it exits or reconcile after clearing the stale marker" });
    process.exit(1);
  }
  if (applied.ambiguousIssueCreation) {
    output({ ok: false, error_class: "ambiguous-issue-creation", run_id: args.run, nodes: applied.ambiguousIssueCreation, message: "an issue-create write had an ambiguous result; exact-key reconciliation must adopt it or an operator must clear the uncertainty before any replacement is created" });
    process.exit(1);
  }

  if (applied.missingIssue) {
    output({ ok: false, error_class: "missing-child-issue", run_id: args.run, nodes: applied.missingIssue, message: "production dispatch requires an immutable child issue; rerun with --write-issues for initial creation or use --offline-mock only for fixture validation" });
    process.exit(1);
  }

  if (applied.needsIssueCreation) {
    const created = [];
    const uncertain = [];
    const progressFile = path.join(runDir(args.run), `issue-creation-progress.${applied.creationId}.json`);
    const progress = { schema_version: 1, run_id: args.run, creation_id: applied.creationId, attempted: [], created: [], uncertain: [] };
    writeJson(progressFile, progress);
    let creationError = null;
    for (const preview of applied.needsIssueCreation) {
      progress.attempted.push(preview.node_id);
      writeJson(progressFile, progress);
      try {
        const item = createGithubIssue(preview);
        created.push(item);
        progress.created.push(item);
        writeJson(progressFile, progress);
      } catch (error) {
        uncertain.push({ node_id: preview.node_id, error: error.message });
        progress.uncertain.push({ node_id: preview.node_id, error: error.message });
        writeJson(progressFile, progress);
        creationError = error;
        break;
      }
    }
    const attemptedNodeIds = new Set([...created.map((item) => item.node_id), ...uncertain.map((item) => item.node_id)]);
    const unattemptedNodes = applied.needsIssueCreation.filter((preview) => !attemptedNodeIds.has(preview.node_id)).map((preview) => preview.node_id);
    const creationFile = path.join(runDir(args.run), `issue-creation.${process.pid}.${schedulingPass}.json`);
    writeJson(creationFile, { schema_version: 1, run_id: args.run, creation_id: applied.creationId, created, uncertain, unattempted_nodes: unattemptedNodes });
    invokeControllerJson([...runVerbArgs(args, "run-finalize-issue-creation-internal"), "--creation-file", creationFile, "--creation-id", applied.creationId], "run-issue-creation-finalize-malformed");
    if (creationError) {
      output({ ok: false, error_class: "ambiguous-issue-creation", run_id: args.run, creation_id: applied.creationId, nodes: uncertain, created, unattempted_nodes: unattemptedNodes, message: "an issue-create write had an ambiguous result on its first failure; exact-key reconciliation must adopt it or an operator must clear the uncertainty after absence proof before any replacement is created" });
      process.exit(1);
    }
    return commandRun(args, schedulingPass + 1);
  }

  output(applied.payload);
}

function revalidateEvidenceCopies(journal, at) {
  const problems = [];
  let changed = false;
  for (const node of Object.values(journal.nodes ?? {})) {
    for (const spec of [
      { label: "terminal-receipt", pathValue: node.terminal_receipt, hashField: "terminal_receipt_sha256" },
      { label: "postmerge-artifact", pathValue: node.postmerge_artifact, hashField: "postmerge_artifact_sha256" }
    ]) {
      if (!spec.pathValue) continue;
      const evidenceRead = readEvidenceFile(spec.pathValue, spec.label);
      if (evidenceRead.problem || !evidenceRead.bytes) {
        problems.push({ node_id: node.id, artifact: spec.label, problem: "controller-owned-evidence-copy-missing-or-unreadable", detail: evidenceRead.problem ?? "missing", path: spec.pathValue });
        continue;
      }
      const bytes = evidenceRead.bytes;
      const actual = sha256(bytes);
      const recorded = node[spec.hashField];
      if (!recorded) {
        node[spec.hashField] = actual;
        journal.reconciliation_events.push({ at, node_id: node.id, event: "legacy-evidence-hash-backfilled", artifact: spec.label, sha256: actual, authority: "migration-only; original ingestion bytes were not independently recoverable" });
        changed = true;
      } else if (recorded !== actual) {
        problems.push({ node_id: node.id, artifact: spec.label, problem: "controller-owned-evidence-copy-hash-mismatch", expected: recorded, actual, path: spec.pathValue });
      }
    }
  }
  return { ok: problems.length === 0, problems, changed };
}

function commandStatus(args) {
  if (!args.run) throw new Error("status requires --run <id>");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const graph = graphForJournal(journal);
    const before = JSON.stringify(journal);
    const at = nowIso(args);
    updateStalls(graph, journal, at);
    const evidenceIntegrity = revalidateEvidenceCopies(journal, at);
    if (evidenceIntegrity.changed || JSON.stringify(journal) !== before) writeJson(journalPath(args.run), journal);
    const nodes = statusNodes(graph, journal);
    if (args.json) output({ ok: evidenceIntegrity.ok, kind: "status", schema_version: 1, run_id: args.run, graph_hash: journal.graph_hash, nodes, ledger: journal.ledger, stop_requested: journal.stop_requested, evidence_integrity: evidenceIntegrity });
    else process.stdout.write(`${statusTree(graph, journal)}\n`);
  });
}

function commandStop(args) {
  if (!args.run) throw new Error("stop-scheduling requires --run <id>");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    journal.stop_requested = true;
    writeJson(journalPath(args.run), journal);
    const active = Object.values(journal.nodes).filter((node) => ["active", "stalled", "unaccounted", "paused-budget-capped"].includes(node.state)).map((node) => ({ id: node.id, state: node.state, branch: node.branch, issue: node.issue, pr: node.pr }));
    output({ ok: true, kind: "stop-scheduling", schema_version: 1, run_id: args.run, active_children: active, cancellation_claimed: false, cancellation_disclosure: "No child cancellation was performed. Active children are disclosed and must finish or be reconciled before their slots are released." });
  });
}

function validateSessionId(value) {
  if (!/^[A-Za-z0-9][A-Za-z0-9._:-]{7,127}$/.test(String(value ?? ""))) throw new Error("session id is malformed");
}

function controlSecretMatches(lease) {
  const secret = process.env.FEATURE_ORCHESTRATOR_CONTROL_SECRET;
  return typeof secret === "string" && secret.length > 0 && typeof lease?.control_secret_sha256 === "string" && sha256(secret) === lease.control_secret_sha256;
}

function requireControlAuthority(lease, args, verb) {
  if (!controlSecretMatches(lease)) {
    output({ ok: false, error_class: "control-authorization-failed", verb, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id ?? null });
    process.exit(1);
  }
}

function dispatchOfferMatches(node, args) {
  return node.state === "offered"
    && node.dispatch_id === args.dispatch_id
    && node.dispatch_envelope_sha256 === args.envelope_sha256;
}

function commandBeginDispatchExecution(args) {
  if (!args.run || !args.node || !args.dispatch_id || !args.session || !args.envelope_sha256 || !args.adapter_pid) {
    throw new Error("begin-dispatch-execution requires --run, --node, --dispatch-id, --session, --envelope-sha256, --adapter-pid, and --control-secret-sha256");
  }
  validateSessionId(args.session);
  if (!/^[a-f0-9]{64}$/.test(String(args.control_secret_sha256 ?? ""))) throw new Error("control secret sha256 is malformed");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    const envelopePath = node.dispatch_envelope_path;
    const fileHash = envelopePath && fs.existsSync(envelopePath) ? sha256(fs.readFileSync(envelopePath, "utf8")) : null;
    if (!dispatchOfferMatches(node, args) || fileHash !== node.dispatch_envelope_sha256) {
      output({ ok: false, error_class: "dispatch-execution-lease-refused", run_id: args.run, node_id: args.node, state: node.state, dispatch_id: node.dispatch_id, envelope_sha256: node.dispatch_envelope_sha256, file_sha256: fileHash });
      process.exit(1);
    }
    if (node.dispatch_execution) {
      const lease = node.dispatch_execution;
      const exactReplay = lease.session === args.session
        && lease.dispatch_id === args.dispatch_id
        && lease.envelope_sha256 === args.envelope_sha256
        && lease.adapter_pid === positiveInt(args.adapter_pid, 0)
        && lease.control_secret_sha256 === args.control_secret_sha256
        && lease.state === "starting";
      if (!exactReplay) {
        output({ ok: false, error_class: "dispatch-execution-lease-conflict", run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, active_session: lease.session });
        process.exit(1);
      }
    }
    const at = nowIso(args);
    if (!node.dispatch_execution) {
      node.dispatch_execution = {
        session: args.session,
        adapter_pid: positiveInt(args.adapter_pid, 0),
        adapter_pid_start: processStartToken(positiveInt(args.adapter_pid, 0)),
        dispatch_id: args.dispatch_id,
        envelope_sha256: args.envelope_sha256,
        lease_started_at: at,
        acceptance_deadline_at: addMinutes(at, 5),
        control_secret_sha256: args.control_secret_sha256,
        state: "starting",
        failure: null
      };
      journal.reconciliation_events.push({ at, node_id: node.id, event: "dispatch-execution-lease-acquired", dispatch_id: args.dispatch_id, session: args.session });
      writeJson(journalPath(args.run), journal);
    }
    output({ ok: true, kind: "begin-dispatch-execution", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, session: args.session, lease: node.dispatch_execution });
  });
}

function commandRecordDispatchExecutionFailure(args) {
  if (!args.run || !args.node || !args.dispatch_id || !args.session || args.process_group_empty === undefined) {
    throw new Error("record-dispatch-execution-failure requires --run, --node, --dispatch-id, --session, and --process-group-empty");
  }
  validateSessionId(args.session);
  const processGroupEmpty = String(args.process_group_empty) === "true";
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    const lease = node.dispatch_execution;
    if (!lease || lease.dispatch_id !== args.dispatch_id || lease.session !== args.session) {
      output({ ok: false, error_class: "dispatch-execution-failure-mismatch", run_id: args.run, node_id: args.node, dispatch_id: node.dispatch_id });
      process.exit(1);
    }
    requireControlAuthority(lease, args, "record-dispatch-execution-failure");
    if (lease.state === "accepted") {
      output({ ok: false, error_class: "dispatch-execution-already-accepted", run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, session: args.session, message: "accepted dispatch evidence is immutable; an ambiguous client timeout must re-query this state instead of overwriting it" });
      process.exit(1);
    }
    const at = nowIso(args);
    const incomingFailure = {
      process_group_empty: processGroupEmpty,
      detail: String(args.detail ?? "").slice(0, 500)
    };
    const alreadyFailed = Boolean(lease.state === "failed-before-acceptance" && lease.failure);
    if (alreadyFailed) {
      const sameFailure = lease.failure.process_group_empty === incomingFailure.process_group_empty && String(lease.failure.detail ?? "") === incomingFailure.detail;
      output({ ok: sameFailure, error_class: sameFailure ? undefined : "dispatch-execution-failure-immutable", kind: "record-dispatch-execution-failure", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, state: node.state, process_group_empty: lease.failure.process_group_empty, idempotent_replay: sameFailure });
      process.exit(sameFailure ? 0 : 1);
    }
    lease.state = "failed-before-acceptance";
    lease.failure = { at, ...incomingFailure };
    journal.reconciliation_events.push({ at, node_id: node.id, event: "dispatch-execution-failed-before-acceptance", dispatch_id: args.dispatch_id, session: args.session, process_group_empty: processGroupEmpty });
    if (node.state === "offered") {
      setNodeState(journal, node, "unaccounted", at, "adapter-reported-failure-before-acceptance");
      node.evidence_class = "missing";
      node.blocker = "adapter-reported-failure-before-acceptance";
      node.next_action = "inspect whether any child process or artifacts exist, then use operator-confirmed reset; never auto-redispatch";
    }
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-dispatch-execution-failure", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, state: node.state, process_group_empty: lease.failure.process_group_empty, idempotent_replay: false });
  });
}

function commandInspectDispatchExecution(args) {
  if (!args.run || !args.node || !args.dispatch_id || !args.session) throw new Error("inspect-dispatch-execution requires --run, --node, --dispatch-id, and --session");
  validateSessionId(args.session);
  const journal = loadJournal(args.run);
  const node = journal.nodes[args.node];
  if (!node) throw new Error(`unknown node ${args.node}`);
  const lease = node.dispatch_execution ?? null;
  const correlated = node.dispatch_id === args.dispatch_id && (!lease || lease.session === args.session);
  output({
    ok: true,
    kind: "inspect-dispatch-execution",
    schema_version: 1,
    run_id: args.run,
    node_id: args.node,
    dispatch_id: args.dispatch_id,
    correlated,
    node_state: node.state,
    lease,
    dispatch_ack: node.dispatch_ack ?? null,
    child_exit: node.child_exit ?? null,
    deadline_at: node.deadline_at ?? null
  });
}

function commandRecordDispatchAck(args) {
  if (!args.run || !args.node || !args.dispatch_id || !args.session || !args.envelope_sha256 || !args.child_pid || !args.child_pgid || args.child_pid_start === undefined) throw new Error("record-dispatch-ack requires --run, --node, --dispatch-id, --session, --envelope-sha256, --child-pid, --child-pgid, and --child-pid-start");
  const childPid = positiveInt(args.child_pid, 0);
  const childPgid = positiveInt(args.child_pgid, 0);
  if (childPid !== childPgid) throw new Error("child pid and pgid must match for the detached adapter child");
  if (args.supervision_contract !== undefined && args.supervision_contract !== "adapter-v1") throw new Error("supervision contract is unsupported");
  if (args.supervision_contract === "adapter-v1" && (!args.child_log || !args.child_stderr || !args.control_file || !args.ingestion_file)) throw new Error("adapter-v1 supervision requires durable child log, stderr, control, and ingestion paths");
  if (process.platform === "linux") {
    const observedChildPidStart = processStartToken(childPid);
    if (observedChildPidStart && String(args.child_pid_start) !== observedChildPidStart) throw new Error("child pid start token does not match the live child process");
    if (!observedChildPidStart && String(args.child_pid_start) !== "" && !/^[0-9]+$/.test(String(args.child_pid_start))) throw new Error("child pid start token is malformed");
  }
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    if (node.dispatch_ack && node.dispatch_id === args.dispatch_id) {
      const prior = node.dispatch_ack;
      const envelopePath = node.dispatch_envelope_path;
      const authoritativeHash = node.dispatch_envelope_sha256;
      const fileHash = envelopePath && fs.existsSync(envelopePath) ? sha256(fs.readFileSync(envelopePath, "utf8")) : null;
      validateSessionId(args.session);
      requireControlAuthority(node.dispatch_execution, args, "record-dispatch-ack");
      const exactReplay = fileHash === authoritativeHash
        && args.envelope_sha256 === authoritativeHash
        && prior.session === args.session
        && prior.envelope_sha256 === args.envelope_sha256
        && prior.child_pid === childPid
        && prior.child_pgid === childPgid
        && prior.child_pid_start === String(args.child_pid_start)
        && (prior.supervision_contract ?? null) === (args.supervision_contract ?? null)
        && (prior.child_log ?? null) === (args.child_log ? path.resolve(args.child_log) : null)
        && (prior.child_stderr ?? null) === (args.child_stderr ? path.resolve(args.child_stderr) : null)
        && (prior.control_file ?? null) === (args.control_file ? path.resolve(args.control_file) : null)
        && (prior.ingestion_file ?? null) === (args.ingestion_file ? path.resolve(args.ingestion_file) : null);
      if (exactReplay) {
        output({ ok: true, kind: "record-dispatch-ack", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, state: node.state, deadline_at: node.deadline_at, idempotent_replay: true, applied: false });
        process.exit(0);
      }
      output({ ok: false, error_class: "dispatch-ack-immutable", run_id: args.run, node_id: args.node, state: node.state, dispatch_id: args.dispatch_id });
      process.exit(1);
    }
    if (node.state !== "offered" || node.dispatch_id !== args.dispatch_id) {
      output({ ok: false, error_class: "dispatch-ack-mismatch", run_id: args.run, node_id: args.node, state: node.state, expected_dispatch_id: node.dispatch_id });
      process.exit(1);
    }
    const envelopePath = node.dispatch_envelope_path;
    const authoritativeHash = node.dispatch_envelope_sha256;
    const fileHash = envelopePath && fs.existsSync(envelopePath) ? sha256(fs.readFileSync(envelopePath, "utf8")) : null;
    if (!authoritativeHash || fileHash !== authoritativeHash || args.envelope_sha256 !== authoritativeHash) {
      output({ ok: false, error_class: "dispatch-envelope-hash-mismatch", run_id: args.run, node_id: node.id, expected: authoritativeHash, file_sha256: fileHash, actual: args.envelope_sha256 });
      process.exit(1);
    }
    validateSessionId(args.session);
    const lease = node.dispatch_execution;
    requireControlAuthority(lease, args, "record-dispatch-ack");
    if (!lease || lease.dispatch_id !== args.dispatch_id || lease.session !== args.session || lease.envelope_sha256 !== args.envelope_sha256 || lease.state === "failed-before-acceptance") {
      output({ ok: false, error_class: "dispatch-execution-lease-mismatch", run_id: args.run, node_id: node.id, dispatch_id: args.dispatch_id });
      process.exit(1);
    }
    const at = nowIso(args);
    lease.state = "accepted";
    lease.accepted_at = at;
    setNodeState(journal, node, "active", at, "harness-dispatch-accepted");
    node.dispatch_ack = {
      at,
      session: args.session,
      dispatch_id: args.dispatch_id,
      envelope_sha256: args.envelope_sha256,
      child_pid: childPid,
      child_pgid: childPgid,
      child_pid_start: String(args.child_pid_start),
      supervision_contract: args.supervision_contract ?? null,
      child_log: args.child_log ? path.resolve(args.child_log) : null,
      child_stderr: args.child_stderr ? path.resolve(args.child_stderr) : null,
      control_file: args.control_file ? path.resolve(args.control_file) : null,
      ingestion_file: args.ingestion_file ? path.resolve(args.ingestion_file) : null
    };
    node.started_at = at;
    node.heartbeat_at = at;
    node.deadline_at = addMinutes(at, journal.deadline_minutes);
    node.next_action = "await-terminal-receipt-and-postmerge-evidence";
    journal.ledger.approved_dispatch_count += 1;
    journal.reconciliation_events.push({ at, node_id: node.id, event: "dispatch-accepted", dispatch_id: args.dispatch_id, session: args.session });
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-dispatch-ack", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, state: node.state, deadline_at: node.deadline_at });
  });
}

function commandResetDispatch(args) {
  if (!args.run || !args.node || !args.yes) throw new Error("reset-dispatch requires --run, --node, and explicit --yes after reconciliation");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    if (node.state === "pending" && node.prior_unaccepted_execution) {
      if (node.foreign_collision) {
        output({ ok: false, error_class: "dispatch-reset-refused-foreign-artifact", run_id: args.run, node_id: args.node, state: node.state, message: "a late artifact appeared inside the post-reset ownership window; quarantine or reconcile it rather than clearing the fence" });
        process.exit(1);
      }
      if (args.confirm_child_terminated !== true) {
        output({ ok: false, error_class: "dispatch-reset-artifact-watch-clearance-refused", run_id: args.run, node_id: args.node, state: node.state, message: "clearing the post-reset artifact watch requires explicit operator --confirm-child-terminated after independent artifact/process inspection" });
        process.exit(1);
      }
      const watch = node.prior_unaccepted_execution;
      delete node.prior_unaccepted_execution;
      const clearanceAt = nowIso(args);
      journal.reconciliation_events.push({ at: clearanceAt, node_id: node.id, event: "reset-artifact-watch-cleared", dispatch_id: watch.dispatch_id });
      writeJson(journalPath(args.run), journal);
      output({ ok: true, kind: "reset-dispatch", schema_version: 1, run_id: args.run, node_id: node.id, state: node.state, artifact_watch_cleared: true, dispatch_id: watch.dispatch_id });
      return;
    }
    if (!["offered", "unaccounted", "stalled"].includes(node.state)) {
      output({ ok: false, error_class: "dispatch-reset-refused", run_id: args.run, node_id: args.node, state: node.state });
      process.exit(1);
    }
    const lease = node.dispatch_execution;
    if (lease && adapterProcessAlive(lease.adapter_pid, lease.adapter_pid_start)) {
      output({ ok: false, error_class: "dispatch-reset-refused-live-adapter", run_id: args.run, node_id: args.node, state: node.state, adapter_pid: lease.adapter_pid, message: "the recorded pre-acceptance adapter is still live; terminate and verify it before reset so it cannot spawn the original envelope" });
      process.exit(1);
    }
    if (lease && lease.state !== "accepted" && args.confirm_child_terminated !== true) {
      output({ ok: false, error_class: "dispatch-reset-refused-unverified-child-termination", run_id: args.run, node_id: args.node, state: node.state, lease_state: lease.state, message: "process-group emptiness is not termination proof; reset requires explicit operator --confirm-child-terminated after independent artifact/process inspection" });
      process.exit(1);
    }
    if (node.dispatch_ack || node.pr || node.pr_number || node.worktree || node.terminal_receipt || node.postmerge_artifact) {
      output({ ok: false, error_class: "dispatch-reset-refused-side-effects", run_id: args.run, node_id: args.node, state: node.state, message: "reset is limited to offers never accepted by the harness with no journaled child artifacts; accepted or externally visible children require reconciliation or a fresh operator approval" });
      process.exit(1);
    }
    const at = nowIso(args);
    if (node.attempts > 0 || node.dispatch_id || node.dispatch_ack) journal.ledger.active_slots_reserved = Math.max(0, journal.ledger.active_slots_reserved - 1);
    setNodeState(journal, node, "pending", at, "operator-dispatch-reset");
    node.dispatch_id = null;
    node.dispatch_ack = null;
    node.dispatch_envelope_path = null;
    node.dispatch_envelope_sha256 = null;
    if (lease) node.prior_unaccepted_execution = { dispatch_id: lease.dispatch_id, session: lease.session, reset_at: at };
    node.dispatch_execution = null;
    node.foreign_collision = false;
    node.started_at = null;
    node.heartbeat_at = null;
    node.deadline_at = null;
    node.offered_at = null;
    node.offer_acceptance_deadline_at = null;
    node.blocker = null;
    node.next_action = "dispatch";
    journal.ledger.retry_count += 1;
    journal.reconciliation_events.push({ at, node_id: node.id, event: "operator-dispatch-reset" });
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "reset-dispatch", schema_version: 1, run_id: args.run, node_id: args.node, state: node.state, retry_count: journal.ledger.retry_count });
  });
}

function commandQuarantineNode(args) {
  if (!args.run || !args.node || !args.yes) throw new Error("quarantine-node requires --run, --node, and explicit --yes after foreign-artifact triage");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    if (node.state !== "unaccounted" || !node.foreign_collision) {
      output({ ok: false, error_class: "quarantine-refused", run_id: args.run, node_id: args.node, state: node.state, foreign_collision: Boolean(node.foreign_collision), message: "quarantine is only valid for an unaccounted node whose blocker is a persistent foreign collision" });
      process.exit(1);
    }
    const at = nowIso(args);
    if (["active", "offered", "stalled", "unaccounted", "paused-budget-capped"].includes(node.state)) journal.ledger.active_slots_reserved = Math.max(0, journal.ledger.active_slots_reserved - 1);
    setNodeState(journal, node, "skipped-blocked", at, "foreign-collision-quarantined");
    node.blocker = "foreign-collision-quarantined";
    node.next_action = "none";
    journal.reconciliation_events.push({ at, node_id: node.id, event: "foreign-collision-quarantined" });
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "quarantine-node", schema_version: 1, run_id: args.run, node_id: args.node, state: node.state });
  });
}

function commandRecordDispatchChildExit(args) {
  if (!args.run || !args.node || !args.dispatch_id || !args.session) throw new Error("record-dispatch-child-exit requires --run, --node, --dispatch-id, and --session");
  validateSessionId(args.session);
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    requireControlAuthority(node.dispatch_execution, args, "record-dispatch-child-exit");
    if (!node.dispatch_ack || node.dispatch_ack.dispatch_id !== args.dispatch_id || node.dispatch_ack.session !== args.session) {
      output({ ok: false, error_class: "child-exit-correlation-mismatch", run_id: args.run, node_id: args.node });
      process.exit(1);
    }
    const at = nowIso(args);
    const exitCode = args.exit_code === undefined ? null : Number(args.exit_code);
    if (exitCode !== null && !Number.isSafeInteger(exitCode)) throw new Error("exit code must be an integer");
    if (!["true", "false"].includes(String(args.process_group_empty ?? ""))) throw new Error("record-dispatch-child-exit requires --process-group-empty <true|false>");
    const processGroupEmpty = String(args.process_group_empty) === "true";
    const nextExit = { at, exit_code: exitCode, signal: args.signal ? String(args.signal).slice(0, 32) : null, process_group_empty: processGroupEmpty };
    if (node.child_exit) {
      const same = node.child_exit.exit_code === nextExit.exit_code && node.child_exit.signal === nextExit.signal && node.child_exit.process_group_empty === nextExit.process_group_empty;
      output({ ok: same, error_class: same ? undefined : "child-exit-immutable", kind: "record-dispatch-child-exit", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, child_exit: node.child_exit, idempotent_replay: same });
      process.exit(same ? 0 : 1);
    }
    node.child_exit = nextExit;
    journal.reconciliation_events.push({ at, node_id: node.id, event: "dispatch-child-exited", dispatch_id: args.dispatch_id, session: args.session, exit_code: exitCode, signal: node.child_exit.signal });
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-dispatch-child-exit", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, child_exit: node.child_exit });
  });
}

function commandHeartbeat(args) {
  if (!args.run || !args.node || !args.dispatch_id || !args.session || args.stream_offset === undefined) throw new Error("record-heartbeat requires --run, --node, --dispatch-id, --session, and --stream-offset");
  if (args.at && !process.env.FEATURE_ORCHESTRATOR_STATE_ROOT) throw new Error("--at is a fixture timestamp seam and requires isolated FEATURE_ORCHESTRATOR_STATE_ROOT");
  validateSessionId(args.session);
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    requireControlAuthority(node.dispatch_execution, args, "record-heartbeat");
    if (!node.dispatch_ack || node.dispatch_ack.dispatch_id !== args.dispatch_id || node.dispatch_ack.session !== args.session) {
      output({ ok: false, error_class: "heartbeat-correlation-mismatch", run_id: args.run, node_id: args.node });
      process.exit(1);
    }
    const at = args.at ? new Date(args.at).toISOString() : new Date().toISOString();
    const streamOffset = args.stream_offset === undefined ? null : positiveInt(args.stream_offset, -1, 0);
    if (streamOffset !== null && streamOffset < 0) throw new Error("stream offset must be a nonnegative integer");
    const priorOffset = Number.isSafeInteger(node.last_stream_offset) ? node.last_stream_offset : -1;
    const freshProgress = streamOffset === null || streamOffset > priorOffset;
    if (!freshProgress) {
      if (streamOffset !== null && streamOffset === priorOffset) {
        output({ ok: true, kind: "record-heartbeat", schema_version: 1, run_id: args.run, node_id: args.node, state: node.state, stream_offset: streamOffset, last_stream_offset: node.last_stream_offset ?? null, idempotent_replay: true, applied: false });
        process.exit(0);
      }
      output({ ok: false, error_class: "heartbeat-progress-stale", run_id: args.run, node_id: args.node, stream_offset: streamOffset, last_stream_offset: node.last_stream_offset ?? null });
      process.exit(1);
    }
    node.heartbeat_at = at;
    if (streamOffset !== null) node.last_stream_offset = streamOffset;
    if (node.state === "stalled" && streamOffset !== null) {
      setNodeState(journal, node, "active", at, "fresh-stream-progress");
      node.blocker = null;
      node.next_action = "await-terminal-receipt-and-postmerge-evidence";
    }
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-heartbeat", schema_version: 1, run_id: args.run, node_id: args.node, heartbeat_at: at, state: node.state });
  });
}

function terminalReceiptReplay(journal, node, nodeId, receiptSha256, postmergeSha256, explicitPr = null) {
  if (!TERMINAL_CLOSE_STATES.has(node?.state)) return null;
  const priorReceipt = [...(journal.terminal_receipts ?? [])].reverse().find((entry) => entry.node_id === nodeId);
  const recordedReceiptSha256 = node.terminal_receipt_sha256 ?? priorReceipt?.receipt_sha256 ?? null;
  const recordedPostmergeSha256 = node.postmerge_artifact_sha256 ?? priorReceipt?.postmerge_sha256 ?? null;
  if (!receiptSha256 || receiptSha256 !== recordedReceiptSha256 || postmergeSha256 !== recordedPostmergeSha256) return null;
  if (explicitPr !== null && explicitPr !== undefined) {
    const recordedPr = priorReceipt?.pr ?? null;
    if (!Number.isSafeInteger(recordedPr) || recordedPr !== explicitPr) return null;
  }
  return priorReceipt ?? { evidence: { class: node.evidence_class, ok: node.state === "complete" } };
}

function jsonDepthWithin(text, maxDepth = 64) {
  let depth = 0;
  let inString = false;
  let escaped = false;
  for (const char of text) {
    if (inString) {
      if (escaped) escaped = false;
      else if (char === "\\") escaped = true;
      else if (char === '"') inString = false;
      continue;
    }
    if (char === '"') inString = true;
    else if (char === "{" || char === "[") {
      depth += 1;
      if (depth > maxDepth) return false;
    } else if (char === "}" || char === "]") depth -= 1;
  }
  return true;
}

function readEvidenceFile(file, label, maxBytes = 262144) {
  if (!file) return { bytes: null, problem: null };
  let fd = null;
  try {
    const noFollow = fs.constants.O_NOFOLLOW ?? 0;
    fd = fs.openSync(file, fs.constants.O_RDONLY | noFollow);
    const stat = fs.fstatSync(fd);
    if (!stat.isFile()) return { bytes: null, problem: `${label}-not-regular-file` };
    if (stat.size > maxBytes) return { bytes: null, problem: `${label}-exceeds-byte-cap` };
    const bytes = fs.readFileSync(fd);
    if (bytes.length > maxBytes) return { bytes: null, problem: `${label}-exceeds-byte-cap` };
    if (!jsonDepthWithin(bytes.toString("utf8"))) return { bytes: null, problem: `${label}-json-depth-cap` };
    return { bytes, problem: null };
  } catch (error) {
    if (["ENOENT", "ENOTDIR"].includes(error?.code)) return { bytes: null, problem: null };
    return { bytes: null, problem: `${label}-unreadable-or-nonregular` };
  } finally {
    if (fd !== null) try { fs.closeSync(fd); } catch { /* already closed */ }
  }
}

function storeEvidenceCopy(runId, label, bytes, sha256Hex) {
  if (!bytes || !/^[a-f0-9]{64}$/.test(String(sha256Hex ?? ""))) return null;
  const file = path.join(runDir(runId), "evidence", `${label}-${sha256Hex}.json`);
  if (!fs.existsSync(file)) writeFileAtomic(file, bytes);
  return file;
}

function commandRecordReceipt(args) {
  if (!args.run || !args.node || !args.receipt) throw new Error("record-receipt requires --run, --node, and --receipt");
  if (args.pr_merged !== undefined) throw new Error("--pr-merged is not authoritative evidence and is no longer accepted; merge state is verified through GitHub");
  const prefetchJournal = loadJournal(args.run);
  const prefetchNode = prefetchJournal.nodes[args.node];
  if (!prefetchNode) throw new Error(`unknown node ${args.node}`);
  const receiptRead = readEvidenceFile(args.receipt, "receipt");
  const postmergeRead = readEvidenceFile(args.postmerge_artifact, "postmerge-artifact");
  const receiptBytes = receiptRead.bytes;
  const postmergeBytes = postmergeRead.bytes;
  const parseEvidenceBytes = (bytes) => {
    if (!bytes) return null;
    try { return JSON.parse(bytes.toString("utf8")); } catch { return null; }
  };
  const receipt = parseEvidenceBytes(receiptBytes);
  const postmerge = parseEvidenceBytes(postmergeBytes);
  const receiptSha256 = receiptBytes ? sha256(receiptBytes) : null;
  const postmergeSha256 = postmergeBytes ? sha256(postmergeBytes) : null;
  const preflightReplay = terminalReceiptReplay(prefetchJournal, prefetchNode, args.node, receiptSha256, postmergeSha256, args.pr === undefined ? null : Number(args.pr));
  if (preflightReplay) {
    output({ ok: true, kind: "record-receipt", schema_version: 1, run_id: args.run, node_id: args.node, state: prefetchNode.state, idempotent_replay: true, evidence: preflightReplay.evidence, scope_containment: preflightReplay.scope_containment, tally_snapshot: prefetchNode.tally_snapshot, ledger: prefetchJournal.ledger });
    process.exit(0);
  }
  let external = null;
  let prefetchedTally = null;
  let prepareLockEnv = null;
  const insideLock = isInsideRunLock(args.run);
  const prefetchPath = insideLock ? process.env.FEATURE_ORCHESTRATOR_RECEIPT_PREFETCH_PATH : null;
  const resolvedPrefetchPath = typeof prefetchPath === "string" && prefetchPath.length > 0 ? path.resolve(prefetchPath) : null;
  if (
    resolvedPrefetchPath &&
    PREFETCH_BASENAME_RE.test(path.basename(resolvedPrefetchPath)) &&
    path.dirname(resolvedPrefetchPath) === path.resolve(runDir(args.run))
  ) {
    let fd = null;
    try {
      const flags = fs.constants.O_RDONLY | (fs.constants.O_NOFOLLOW ?? 0);
      fd = fs.openSync(resolvedPrefetchPath, flags);
      const st = fs.fstatSync(fd);
      if (st.isFile() && st.size <= 1024 * 1024) {
        const loaded = JSON.parse(fs.readFileSync(fd, "utf8"));
        const expectedTokenHash = sha256(process.env.FEATURE_ORCHESTRATOR_FLOCK_TOKEN ?? "");
        const ext = loaded?.external;
        const extValid = Boolean(
          ext && typeof ext === "object" && !Array.isArray(ext) &&
          typeof ext.transportOk === "boolean" && Array.isArray(ext.problems)
        );
        if (
          extValid &&
          loaded?.schema_version === 1 &&
          loaded.flock_token_sha256 === expectedTokenHash &&
          loaded.run_id === args.run &&
          loaded.node_id === args.node &&
          loaded.receipt_sha256 === receiptSha256 &&
          loaded.postmerge_sha256 === postmergeSha256 &&
          loaded.pr === (args.pr ?? null) &&
          loaded.branch === prefetchNode.branch &&
          loaded.dispatch_id === prefetchNode.dispatch_id &&
          loaded.issue === prefetchNode.issue
        ) {
          external = ext;
          prefetchedTally = loaded.prefetched_tally;
        }
      }
    } catch {} finally {
      if (fd !== null) {
        try { fs.closeSync(fd); } catch {}
      }
      try { fs.rmSync(resolvedPrefetchPath, { force: true }); } catch {}
    }
  }
  if (!external) {
    external = verifyExternalPrEvidence(prefetchNode, receipt, postmerge, args, prefetchJournal);
    const tallyNodeCopy = { ...prefetchNode };
    prefetchedTally = snapshotTally(prefetchJournal, tallyNodeCopy);
    if (!insideLock) {
      prepareLockEnv = (flockToken) => {
        const dir = runDir(args.run);
        fs.mkdirSync(dir, { recursive: true });
        const file = path.join(dir, `.record-receipt-prefetch.${process.pid}.${crypto.randomBytes(6).toString("hex")}.json`);
        writeFileAtomic(file, JSON.stringify({
          schema_version: 1,
          flock_token_sha256: sha256(flockToken),
          run_id: args.run,
          node_id: args.node,
          receipt_sha256: receiptSha256,
          postmerge_sha256: postmergeSha256,
          pr: args.pr ?? null,
          branch: prefetchNode.branch,
          dispatch_id: prefetchNode.dispatch_id,
          issue: prefetchNode.issue,
          external,
          prefetched_tally: prefetchedTally
        }));
        return { FEATURE_ORCHESTRATOR_RECEIPT_PREFETCH_PATH: file };
      };
    }
  }
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    if (node.branch !== prefetchNode.branch || node.dispatch_id !== prefetchNode.dispatch_id || node.issue !== prefetchNode.issue) {
      output({ ok: false, error_class: "receipt-evidence-correlation-stale", run_id: args.run, node_id: args.node, message: "external evidence was verified against an older node correlation; re-run record-receipt after reconciliation" });
      process.exit(1);
    }
    if (TERMINAL_CLOSE_STATES.has(node.state)) {
      const replay = terminalReceiptReplay(journal, node, args.node, receiptSha256, postmergeSha256, args.pr === undefined ? null : Number(args.pr));
      if (replay) {
        output({ ok: true, kind: "record-receipt", schema_version: 1, run_id: args.run, node_id: args.node, state: node.state, idempotent_replay: true, evidence: replay.evidence, scope_containment: replay.scope_containment, tally_snapshot: node.tally_snapshot, ledger: journal.ledger });
        process.exit(0);
      }
      output({ ok: false, error_class: "terminal-state-immutable", run_id: args.run, node_id: args.node, state: node.state, message: "terminal states are immutable; reconcile or explicitly reset through a new operator approval before recording contradictory evidence" });
      process.exit(1);
    }
    const evidenceSecretFindings = [];
    const evidenceInputProblems = [receiptRead.problem, postmergeRead.problem].filter(Boolean);
    const dispatchCorrelationMismatch = Boolean(node.dispatch_ack && receipt?.dispatch_id !== node.dispatch_id);
    scanSecret(receipt, "receipt", evidenceSecretFindings);
    scanSecret(postmerge, "postmerge_artifact", evidenceSecretFindings);
    const evidence = (evidenceSecretFindings.length || dispatchCorrelationMismatch || evidenceInputProblems.length) ? {
      class: "malformed-evidence",
      ok: false,
      reasons: [...evidenceInputProblems, ...(evidenceSecretFindings.length ? ["secret-bearing-evidence"] : []), ...(dispatchCorrelationMismatch ? ["dispatch-correlation-mismatch"] : [])],
      findings: evidenceSecretFindings
    } : classifyEvidence({
      receipt,
      postmergeArtifact: postmerge,
      expected: {
        run_id: args.run,
        node_id: args.node,
        branch: node.branch,
        pr: external.prNumber ?? undefined,
        merge_sha: external.mergeSha,
        merged_at: external.mergedAt,
        changed_paths: external.changedPaths
      },
      prMerged: external.prMerged,
      transportOk: external.transportOk,
      deadlineExceeded: node.deadline_at && new Date() > new Date(node.deadline_at)
    });
    if (evidence.ok && external.problems.length) {
      evidence.class = "malformed-evidence";
      evidence.ok = false;
    }
    if (evidence.ok && !node.dispatch_ack && !node.pr && !node.pr_number) {
      evidence.class = "malformed-evidence";
      evidence.ok = false;
      external.problems.push("success-without-accepted-dispatch-or-adoption");
    }
    const childExitTerminal = Boolean(node.child_exit) && node.child_exit.process_group_empty === true;
    if (!childExitTerminal) {
      if (evidence.ok) {
        evidence.class = "malformed-evidence";
        evidence.ok = false;
      }
      external.problems.push(node.child_exit ? "child-process-group-not-verified-empty" : "terminal-evidence-before-correlated-child-exit");
    }
    evidence.reasons = evidence.reasons ?? (evidence.ok ? [] : [evidence.class]);
    if (external.problems.length) evidence.reasons.push(...external.problems.filter((problem) => !evidence.reasons.includes(problem)));
    const beforeState = node.state;
    const receiptCopy = storeEvidenceCopy(args.run, "terminal-receipt", receiptBytes, receiptSha256);
    const postmergeCopy = storeEvidenceCopy(args.run, "postmerge-artifact", postmergeBytes, postmergeSha256);
    node.evidence_class = evidence.class;
    node.terminal_receipt = receiptCopy ?? (receiptBytes ? path.resolve(args.receipt) : null);
    node.terminal_receipt_source = path.resolve(args.receipt);
    node.terminal_receipt_sha256 = receiptSha256;
    if (args.postmerge_artifact) node.postmerge_artifact = postmergeCopy ?? (postmergeBytes ? path.resolve(args.postmerge_artifact) : null);
    if (args.postmerge_artifact) node.postmerge_artifact_source = path.resolve(args.postmerge_artifact);
    node.postmerge_artifact_sha256 = postmergeSha256;
    const expectedPr = args.pr ? Number(args.pr) : receipt?.pr ?? undefined;
    const correlated = Boolean(receipt)
      && receipt.schema_version === 1
      && typeof receipt.finished_at === "string"
      && ["complete", "failed-permanent", "unaccounted", "paused-budget-capped"].includes(receipt.terminal_state)
      && receipt.run_id === args.run
      && receipt.node_id === args.node
      && receipt.branch === node.branch
      && typeof node.dispatch_id === "string"
      && receipt.dispatch_id === node.dispatch_id
      && (expectedPr === undefined || receipt.pr === expectedPr);
    if (evidence.ok && childExitTerminal) {
      setNodeState(journal, node, "complete", new Date().toISOString(), "terminal-evidence-success");
      node.blocker = null;
      node.next_action = "none";
    } else if (correlated && childExitTerminal && evidence.class === "negative-state" && ["failed-permanent", "unaccounted", "paused-budget-capped"].includes(receipt?.terminal_state)) {
      setNodeState(journal, node, receipt.terminal_state, new Date().toISOString(), "correlated-terminal-receipt");
      node.blocker = evidence.reasons.join(";") || "terminal-evidence-negative";
      node.next_action = node.state === "failed-permanent" ? "propagate-permanent-failure" : "reconcile-negative-evidence";
      if (node.state === "paused-budget-capped") {
        journal.budget_capped = true;
        journal.budget_resume = budgetResumeArtifact(journal, args.run, node.id);
        node.next_action = "resume-child-from-its-session-artifact; parent scheduling requires explicit resume";
      }
    } else {
      setNodeState(journal, node, "unaccounted", new Date().toISOString(), "terminal-evidence-unaccounted");
      node.blocker = evidence.reasons.join(";") || "unaccounted-terminal-evidence";
      node.next_action = "reconcile-child-artifacts";
    }
    const graph = graphForJournal(journal);
    const graphNode = graph.nodes.find((item) => item.id === args.node) ?? { file_hints: [], exclusions: [] };
    const scope = Array.isArray(external.changedPaths) && external.changedPaths.length > 0
      ? verifyScopeContainment(external.changedPaths, graphNode)
      : (evidence.ok
        ? { ok: false, violations: ["<empty-or-unavailable-external-path-list>"] }
        : { ok: true, violations: [] });
    if (!scope.ok) {
      setNodeState(journal, node, "failed-permanent", new Date().toISOString(), "scope-containment-violation");
      node.evidence_class = "negative-state";
      node.blocker = "scope-containment-violation";
      node.next_action = "do-not-propagate-as-complete; reconcile or remediate the out-of-scope merged diff";
      evidence.class = "negative-state";
      evidence.ok = false;
      evidence.reasons = ["scope-containment-violation"];
    }
    releaseSlotIfTerminal(journal, node, beforeState, node.state);
    const tally = prefetchedTally;
    node.tally_snapshot = tally;
    journal.terminal_receipts.push({ node_id: args.node, dispatch_id: node.dispatch_id ?? null, receipt: node.terminal_receipt, receipt_source: node.terminal_receipt_source, receipt_sha256: receiptSha256, postmerge_artifact: node.postmerge_artifact, postmerge_artifact_source: node.postmerge_artifact_source ?? null, postmerge_sha256: postmergeSha256, pr: external.prNumber ?? null, state: node.state, evidence, scope_containment: scope, recorded_at: new Date().toISOString() });
    propagate(graph, journal);
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-receipt", schema_version: 1, run_id: args.run, node_id: args.node, state: node.state, evidence, scope_containment: scope, tally_snapshot: tally, ledger: journal.ledger });
  }, prepareLockEnv);
}

function graphForJournal(journal) {
  const graph = journal.graph_path && fs.existsSync(journal.graph_path) ? readJson(journal.graph_path) : null;
  if (!graph) throw new Error("journal lacks readable approved graph artifact");
  const validation = validateGraph(graph);
  if (!validation.ok) throw new Error("approved graph artifact failed schema validation");
  const actualHash = graphHashPure(graph);
  if (actualHash !== journal.graph_hash) throw new Error(`approved graph artifact hash mismatch: expected ${journal.graph_hash}, got ${actualHash}`);
  validateJournalAgainstGraph(journal, graph);
  return graph;
}

function commandFinalReport(args) {
  if (!args.run) throw new Error("final-report requires --run <id>");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const graph = graphForJournal(journal);
    const at = nowIso(args);
    updateStalls(graph, journal, at);
    const evidenceIntegrity = revalidateEvidenceCopies(journal, at);
    const states = Object.values(journal.nodes).map((node) => node.state);
    const stateMap = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
    const evidenceMap = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.evidence_class === "missing" ? "missing-evidence" : node.evidence_class]));
    let classification = classifyRun(graph, stateMap, evidenceMap).status;
    if (classification === "success" && !evidenceIntegrity.ok) classification = "incomplete-evidence";
    const complete = classification === "success";
    const partial = states.some((state) => !["complete", "failed-permanent", "skipped-blocked", "stopped"].includes(state)) || !evidenceIntegrity.ok;
    const report = {
      schema_version: 1,
      kind: "feature-orchestrator-final-report",
      run_id: args.run,
      graph_hash: journal.graph_hash,
      generated_at: at,
      classification,
      partial,
      counts: Object.fromEntries(states.map((state) => [state, states.filter((item) => item === state).length]).filter(([state], index, arr) => arr.findIndex(([s]) => s === state) === index)),
      nodes: statusNodes(graph, journal),
      stop_requested: journal.stop_requested,
      ledger: journal.ledger,
      evidence_integrity: evidenceIntegrity,
      evidence_disclosure: "Success requires merged child PR evidence, independently verified ci_on_main evidence, intact controller-owned evidence copies, and correlated terminal receipts for every node; production_health and live_verification artifact fields are informational child testimony and are not parent completion authority. Child prose is never completion evidence."
    };
    const file = path.join(runDir(args.run), "final-report.json");
    writeJson(file, report);
    writeJson(journalPath(args.run), journal);
    output({ ...report, path: file });
  });
}

function controllerScriptPath() {
  return fileURLToPath(import.meta.url);
}

function callControllerVerb(argv, timeout = 30000) {
  const result = spawnSync(process.execPath, [controllerScriptPath(), ...argv], { encoding: "utf8", timeout });
  return { status: result.status, stdout: result.stdout ?? "", stderr: result.stderr ?? "", error: result.error ?? null };
}

function lastJsonLine(stdout) {
  const line = String(stdout ?? "").trim().split(/\r?\n/).filter(Boolean).at(-1);
  if (!line) return null;
  try { return JSON.parse(line); } catch { return null; }
}

function cleanupCommentPresence(issue, body) {
  const marker = String(body ?? "").match(/orchestrator-cleanup-key: [a-f0-9]{64}/)?.[0];
  if (!marker) return { error: "cleanup-comment-idempotency-key-missing" };
  const result = spawnSync(ghBin(), ["issue", "view", issue, "--json", "comments"], { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) return { error: `issue-view-comments: ${result.stderr || result.stdout}` };
  const text = String(result.stdout ?? "").trim();
  if (!text) return { present: false };
  let payload;
  try { payload = JSON.parse(text); } catch { return { error: "issue-view-comments-malformed" }; }
  if (!payload || !Array.isArray(payload.comments)) return { error: "issue-view-comments-schema-mismatch" };
  return { present: payload.comments.some((comment) => String(comment?.body ?? "").includes(marker)) };
}

function cleanupPlanItems(journal, args, reserveToken = null) {
  const at = nowIso(args);
  const planned = [];
  const skipped = [];
  journal.cleanup_claims = journal.cleanup_claims && typeof journal.cleanup_claims === "object" && !Array.isArray(journal.cleanup_claims) ? journal.cleanup_claims : {};
  for (const node of Object.values(journal.nodes)) {
    if (args.node && node.id !== args.node) continue;
    const issues = [...new Set([node.issue, ...(Array.isArray(node.duplicate_issues) ? node.duplicate_issues : [])].filter(Boolean))];
    if (!issues.length) continue;
    const action = issueCleanupAction({ ...node, run_id: args.run });
    if (!action) continue;
    for (const issue of issues) {
      const key = `${node.id}:${node.state}:${action.label}:${issue}`;
      const legacyKey = `${node.id}:${node.state}:${action.label}`;
      if (node.cleanup.includes(key) || (issue === node.issue && node.cleanup.includes(legacyKey))) continue;
      const existing = journal.cleanup_claims[key];
      if (!reserveToken && existing?.status === "claimed") continue;
      if (reserveToken && existing?.status === "claimed" && existing.token !== reserveToken && Date.parse(existing.expires_at ?? "") > Date.parse(at)) {
        skipped.push({ node_id: node.id, issue, key, reason: "cleanup-already-claimed" });
        continue;
      }
      if (reserveToken && ["completed", "stale-after-write"].includes(existing?.status)) continue;
      const keyedAction = { ...action, body: `${action.body}\n\n<!-- orchestrator-cleanup-key: ${sha256(key)} -->` };
      const commands = [["issue", "edit", issue, "--add-label", action.label]];
      if (action.close) commands.push(["issue", "edit", issue, "--remove-label", "orchestrator-blocked"], ["issue", "close", issue]);
      commands.push(["issue", "comment", issue, "--body", keyedAction.body]);
      const rendered = commands.map((command) => `gh ${command.map((part) => part.includes(" ") || part.includes("\n") ? JSON.stringify(part) : part).join(" ")}`);
      planned.push({ node_id: node.id, state: node.state, issue, key, action: keyedAction, commands, rendered });
      if (reserveToken) {
        journal.cleanup_claims[key] = { token: reserveToken, status: "claimed", node_id: node.id, issue, state: node.state, label: action.label, claimed_at: at, expires_at: addMinutes(at, 15) };
      }
    }
  }
  return { planned, skipped };
}

function commandCleanupIssuesPlanInternal(args) {
  if (!args.run || !args.token) throw new Error("cleanup-issues-plan-internal requires --run and --token");
  if (!/^[a-f0-9]{32}$/.test(String(args.token))) throw new Error("cleanup token is malformed");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const { planned, skipped } = cleanupPlanItems(journal, args, args.dry_run ? null : args.token);
    if (!args.dry_run) writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "cleanup-issues-plan", schema_version: 1, run_id: args.run, token: args.token, dry_run: Boolean(args.dry_run), planned, skipped });
  });
}

function commandCleanupIssuesFinalizeInternal(args) {
  if (!args.run || !args.token || !args.results) throw new Error("cleanup-issues-finalize-internal requires --run, --token, and --results");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    journal.cleanup_claims = journal.cleanup_claims && typeof journal.cleanup_claims === "object" && !Array.isArray(journal.cleanup_claims) ? journal.cleanup_claims : {};
    const payload = readJson(args.results);
    if (payload?.token !== args.token || !Array.isArray(payload.executions)) throw new Error("cleanup results payload is malformed or token-mismatched");
    const actions = [];
    const errors = [];
    for (const execution of payload.executions) {
      const node = journal.nodes[execution.node_id];
      const claim = journal.cleanup_claims[execution.key];
      if (!node) {
        errors.push({ node_id: execution.node_id, issue: execution.issue, error: "cleanup-correlation-stale" });
        continue;
      }
      const alreadyComplete = node.cleanup.includes(execution.key) || (execution.issue === node.issue && node.cleanup.includes(`${execution.node_id}:${execution.state}:${execution.action.label}`));
      if (alreadyComplete && !claim) {
        actions.push({ node_id: node.id, state: node.state, issue: execution.issue, dry_run: false, commands: execution.rendered, idempotent_replay: true });
        continue;
      }
      if (!claim || claim.token !== args.token) {
        errors.push({ node_id: execution.node_id, issue: execution.issue, error: "cleanup-claim-missing-or-token-mismatch" });
        continue;
      }
      if (execution.failed) {
        claim.status = "failed";
        claim.failed_at = nowIso(args);
        claim.error = execution.failed;
        claim.completed_steps = execution.completed_steps ?? 0;
        errors.push({ node_id: execution.node_id, issue: execution.issue, error: execution.failed, side_effect_steps_completed: execution.completed_steps ?? 0 });
        continue;
      }
      const correlated = node.issue === execution.issue || (Array.isArray(node.duplicate_issues) && node.duplicate_issues.includes(execution.issue));
      if (!correlated || node.state !== execution.state) {
        claim.status = "stale-after-write";
        claim.stale_at = nowIso(args);
        claim.observed_state = node.state;
        errors.push({ node_id: execution.node_id, issue: execution.issue, error: correlated ? `cleanup-state-stale:${node.state}` : "cleanup-correlation-stale", side_effects_applied: true });
        continue;
      }
      if (!node.cleanup.includes(execution.key)) node.cleanup.push(execution.key);
      delete journal.cleanup_claims[execution.key];
      actions.push({ node_id: node.id, state: node.state, issue: execution.issue, dry_run: false, commands: execution.rendered });
    }
    writeJson(journalPath(args.run), journal);
    output({ ok: errors.length === 0, kind: "cleanup-issues", schema_version: 1, run_id: args.run, actions, errors });
    if (errors.length) process.exit(1);
  });
}

function commandCleanupIssues(args) {
  if (!args.run) throw new Error("cleanup-issues requires --run <id>");
  const token = crypto.randomBytes(16).toString("hex");
  const planArgv = ["cleanup-issues-plan-internal", "--run", args.run, "--token", token];
  if (args.node) planArgv.push("--node", args.node);
  if (args.dry_run) planArgv.push("--dry-run");
  const planCall = callControllerVerb(planArgv);
  if (planCall.status !== 0) {
    process.stdout.write(planCall.stdout);
    process.stderr.write(planCall.stderr);
    process.exit(planCall.status ?? 1);
  }
  const plan = lastJsonLine(planCall.stdout);
  if (!plan?.ok) {
    output({ ok: false, error_class: "cleanup-plan-malformed", run_id: args.run });
    process.exit(1);
  }
  if (args.dry_run) {
    output({ ok: true, kind: "cleanup-issues", schema_version: 1, run_id: args.run, actions: plan.planned.map((item) => ({ node_id: item.node_id, state: item.state, issue: item.issue, dry_run: true, commands: item.rendered })), errors: [] });
    return;
  }
  if (plan.planned.length) {
    for (const label of ["orchestrator-terminal", "orchestrator-blocked"]) {
      spawnSync(ghBin(), ["label", "create", label, "--force"], { encoding: "utf8", timeout: 10000 });
    }
  }
  const executions = plan.planned.map((item) => {
    let failed = null;
    let completedSteps = 0;
    for (const command of item.commands) {
      if (command[0] === "issue" && command[1] === "comment") {
        const presence = cleanupCommentPresence(command[2], command[4]);
        if (presence.error) {
          failed = `issue-comment-idempotency-probe: ${presence.error}`;
          break;
        }
        if (presence.present) {
          completedSteps += 1;
          continue;
        }
      }
      const result = spawnSync(ghBin(), command, { encoding: "utf8", timeout: 10000 });
      if (result.status !== 0) {
        failed = `${command.join(" ")}: ${result.stderr || result.stdout}`;
        break;
      }
      completedSteps += 1;
    }
    return { ...item, failed, completed_steps: completedSteps };
  });
  const resultsFile = path.join(runDir(args.run), `cleanup-results.${token}.json`);
  writeJson(resultsFile, { schema_version: 1, token, run_id: args.run, executions });
  const finalize = callControllerVerb(["cleanup-issues-finalize-internal", "--run", args.run, "--token", token, "--results", resultsFile]);
  process.stdout.write(finalize.stdout);
  process.stderr.write(finalize.stderr);
  process.exit(finalize.status ?? 1);
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const verb = args._.shift();
  try {
    if (!verb || args.help) {
      usage();
      process.exit(verb ? 0 : 1);
    }
    if (args.run !== undefined) validateRunId(args.run);
    if (verb === "preview") return commandPreview(args);
    if (verb === "canonicalize") return commandCanonicalize(args);
    if (verb === "intake") return commandIntake(args);
    if (verb === "approve") return commandApprove(args);
    if (verb === "run") return commandRun(args);
    if (verb === "run-initial-internal") return commandRunInitialInternal(args);
    if (verb === "run-apply-internal") return commandRunApplyInternal(args);
    if (verb === "run-finalize-issue-creation-internal") return commandRunFinalizeIssueCreationInternal(args);
    if (verb === "status") return commandStatus(args);
    if (verb === "stop-scheduling") return commandStop(args);
    if (verb === "record-receipt") return commandRecordReceipt(args);
    if (verb === "begin-dispatch-execution") return commandBeginDispatchExecution(args);
    if (verb === "record-dispatch-execution-failure") return commandRecordDispatchExecutionFailure(args);
    if (verb === "record-dispatch-child-exit") return commandRecordDispatchChildExit(args);
    if (verb === "inspect-dispatch-execution") return commandInspectDispatchExecution(args);
    if (verb === "record-dispatch-ack") return commandRecordDispatchAck(args);
    if (verb === "reset-dispatch") return commandResetDispatch(args);
    if (verb === "clear-issue-creation-uncertainty") return commandClearIssueCreationUncertainty(args);
    if (verb === "clear-issue-creation-uncertainty-internal") return commandClearIssueCreationUncertaintyInternal(args);
    if (verb === "quarantine-node") return commandQuarantineNode(args);
    if (verb === "release-design-claim") return commandReleaseDesignClaim(args);
    if (verb === "claim-design-internal") return commandClaimDesignInternal(args);
    if (verb === "release-design-claim-internal") return commandReleaseDesignClaimInternal(args);
    if (verb === "record-heartbeat") return commandHeartbeat(args);
    if (verb === "final-report") return commandFinalReport(args);
    if (verb === "cleanup-issues") return commandCleanupIssues(args);
    if (verb === "cleanup-issues-plan-internal") return commandCleanupIssuesPlanInternal(args);
    if (verb === "cleanup-issues-finalize-internal") return commandCleanupIssuesFinalizeInternal(args);
    throw new Error(`unknown verb ${verb}`);
  } catch (error) {
    dieInternal(error);
  }
}

main();
