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

internal verbs:
  intake --design <file> [--parent-issue <n>]
  canonicalize --graph <file> --out <file>
  record-receipt --run <id> --node <id> --receipt <file> [--postmerge-artifact <file>] [--pr <n>]
  record-dispatch-ack --run <id> --node <id> --dispatch-id <uuid> --envelope-sha256 <sha256> --session <id>
  reset-dispatch --run <id> --node <id> --yes
  quarantine-node --run <id> --node <id> --yes
  record-heartbeat --run <id> --node <id> [--at <iso>]
  final-report --run <id> [--now <iso>]
  cleanup-issues --run <id> [--node <id>] [--dry-run]

exit codes: 0 success; 2 schema validation; 3 policy validation; 4 secret scan;
5 approval-hash mismatch; 6 lock busy; 7 missing approval; 1 internal error.`);
}

function parseArgs(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (token === "--yes" || token === "--write-issues" || token === "--offline-mock" || token === "--json" || token === "--dry-run" || token === "--resume") {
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
  console.log(JSON.stringify({ ok: false, error: error.message }));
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
      scope_containment: "required-before-merge"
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

function writeJson(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString("hex")}.tmp`;
  fs.writeFileSync(tmp, `${JSON.stringify(value)}\n`);
  fs.renameSync(tmp, file);
}


function writeFileAtomic(file, bytes) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString("hex")}.tmp`;
  fs.writeFileSync(tmp, bytes);
  fs.renameSync(tmp, file);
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

function updateStalls(graph, journal, now = new Date().toISOString()) {
  const stallMinutes = positiveInt(journal.stall_after_minutes, 30);
  for (const node of Object.values(journal.nodes)) {
    if (!["active", "stalled"].includes(node.state)) continue;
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

function withRunLock(runId, fn) {
  const dir = runDir(runId);
  fs.mkdirSync(dir, { recursive: true });
  const lockPath = path.join(dir, "lock");
  let insideLock = /^[a-f0-9]{64}$/.test(process.env.FEATURE_ORCHESTRATOR_FLOCK_TOKEN ?? "");
  if (insideLock) {
    try {
      const fdStat = fs.fstatSync(3);
      const pathStat = fs.statSync(lockPath);
      insideLock = fdStat.dev === pathStat.dev && fdStat.ino === pathStat.ino;
    } catch {
      insideLock = false;
    }
  }
  if (!insideLock) {
    const lockWaitSeconds = process.env.FEATURE_ORCHESTRATOR_LOCK_WAIT_SECONDS ?? "30";
    const token = crypto.randomBytes(32).toString("hex");
    const result = spawnSync("bash", ["-c", 'exec 3<>"$1" || exit 65; flock -w "$2" -E 66 3 || exit $?; shift 2; exec "$@"', "feature-orchestrator-flock", lockPath, lockWaitSeconds, process.execPath, ...process.argv.slice(1)], {
      stdio: "inherit",
      env: { ...process.env, FEATURE_ORCHESTRATOR_FLOCK_TOKEN: token }
    });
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

function exactIssueMatch(issue, runId, nodeId, graphHash, branch, expectedBody = null, expectedTitle = null) {
  const body = issue.body ?? "";
  if (issue.state !== "OPEN") return false;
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
    const exactIssue = issues.find((issue) => exactIssueMatch(issue, journal.run_id, node.id, journal.graph_hash, node.branch, expectedBody, expectedPreview?.title ?? null));
    const journaledIssue = node.issue ? issues.find((issue) => issue.url === node.issue || (normalizeIssueNumber(issue.url) !== null && normalizeIssueNumber(issue.url) === normalizeIssueNumber(node.issue))) : null;
    const journaledIssueInvalid = Boolean(node.issue && !TERMINAL_CLOSE_STATES.has(node.state) && live.journaledIssueLookupComplete && (!journaledIssue || journaledIssue.state !== "OPEN" || journaledIssue.title !== expectedPreview?.title || journaledIssue.body !== expectedBody));
    if (!node.issue && exactIssue) {
      node.issue = exactIssue.url;
      events.push({ at, node_id: node.id, event: "adopted-issue", issue: exactIssue.url });
    }
    const conflictingIssue = issues.find((issue) => {
      const body = issue.body ?? "";
      return body.includes(`node: ${node.id}`) && (body.includes("feature-orchestrator run:") || body.includes(`branch: ${node.branch}`)) && !exactIssueMatch(issue, journal.run_id, node.id, journal.graph_hash, node.branch, expectedBody);
    });
    const prsForBranch = pullRequests.filter((pr) => pr.branch === node.branch || pr.head_branch === node.branch);
    const explicitlyCorrelated = (pr) => pr.run_id === journal.run_id && pr.node_id === node.id && pr.graph_hash === journal.graph_hash;
    const explicitlyForeign = (pr) => (pr.run_id && pr.run_id !== journal.run_id) || (pr.node_id && pr.node_id !== node.id) || (pr.graph_hash && pr.graph_hash !== journal.graph_hash);
    const correlatedPrs = prsForBranch.filter((pr) => explicitlyCorrelated(pr));
    const ambiguousPrs = prsForBranch.filter((pr) => !explicitlyCorrelated(pr));
    const exactPr = correlatedPrs.length === 1 ? correlatedPrs[0] : null;
    const foreignPr = correlatedPrs.length > 1 ? correlatedPrs[1] : ambiguousPrs[0];
    const foreignBranch = (live.branches ?? []).find((branch) => branch.name === node.branch && node.attempts === 0 && !exactPr);
    const foreignWorktree = worktrees.find((item) => item.branch === node.branch && node.attempts === 0 && !exactPr);
    if (!node.pr && exactPr) {
      node.pr = exactPr.url ?? (exactPr.number ? `https://github.com/pull/${exactPr.number}` : null);
      node.pr_number = exactPr.number ?? normalizePrNumber(node.pr);
      if (node.state === "pending" && node.attempts === 0) {
        setNodeState(journal, node, "unaccounted", at, "existing-pr-without-terminal-evidence");
        node.blocker = "existing-pr-without-terminal-evidence";
        node.next_action = "reconcile-existing-child-pr; do not dispatch a duplicate while terminal evidence is absent";
      }
      events.push({ at, node_id: node.id, event: "adopted-pr", pr: node.pr });
    }
    if (journaledIssueInvalid || conflictingIssue || foreignPr || foreignBranch || foreignWorktree) {
      node.foreign_collision = true;
      setNodeState(journal, node, "unaccounted", at, "foreign-collision");
      node.blocker = "foreign-collision";
      node.next_action = "triage-foreign-artifact; do not retry or duplicate while ownership is unresolved";
      events.push({ at, node_id: node.id, event: "foreign-collision", issue: conflictingIssue?.url ?? null, pr: foreignPr?.url ?? null, branch: foreignBranch?.name ?? null, worktree: foreignWorktree?.path ?? null });
    }
    const worktree = worktrees.find((item) => item.branch === node.branch);
    if (!node.worktree && worktree && !foreignBranch && !foreignWorktree) {
      node.worktree = worktree.path;
      events.push({ at, node_id: node.id, event: "adopted-worktree", path: worktree.path });
    }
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
    return Object.values(claimedJournal.nodes ?? {}).some((node) => node.attempts > 0 || node.state !== "pending" || node.issue || node.pr || node.worktree)
      && !Object.values(claimedJournal.nodes ?? {}).every((node) => TERMINAL_CLOSE_STATES.has(node.state));
  } catch {
    return false;
  }
}

function writeDesignClaim(claimFile, journal) {
  writeJson(claimFile, { schema_version: 1, run_id: journal.run_id, design_sha256: journal.design_sha256, repository: repositoryKey(), claimed_at: new Date().toISOString() });
}

function claimActiveDesignUnlocked(journal) {
  const key = sha256(`${repositoryKey()}\n${journal.design_sha256}`);
  const claimDir = path.join(stateRoot(), "design-claims", key);
  const claimFile = path.join(claimDir, "claim.json");
  try {
    fs.mkdirSync(path.dirname(claimDir), { recursive: true });
    fs.mkdirSync(claimDir, { recursive: false });
    writeDesignClaim(claimFile, journal);
    return;
  } catch (error) {
    if (error.code !== "EEXIST") throw error;
  }
  let claim = null;
  try { claim = readJson(claimFile); } catch { /* malformed claims are stale crash artifacts */ }
  if (claim?.run_id === journal.run_id) return;
  if (!claim?.run_id || !designRunIsActive(claim.run_id)) {
    writeDesignClaim(claimFile, journal);
    journal.reconciliation_events.push({ at: new Date().toISOString(), node_id: null, event: "reclaimed-inactive-design-claim", prior_run_id: claim?.run_id ?? null });
    return;
  }
  output({
    ok: false,
    error_class: "active-design-run-collision",
    run_id: journal.run_id,
    active_run_id: claim.run_id,
    design_sha256: journal.design_sha256,
    message: "this repository already has an active feature-orchestrator run for the same canonical design; resume that run id or reconcile it before choosing another run id"
  });
  process.exit(1);
}

function designClaimLock(key) {
  const lockDir = path.join(stateRoot(), "design-claims", `${key}.lock`);
  const ownerFile = path.join(lockDir, "owner.json");
  const deadline = Date.now() + 30000;
  for (;;) {
    try {
      fs.mkdirSync(path.dirname(lockDir), { recursive: true });
      fs.mkdirSync(lockDir, { recursive: false });
      fs.writeFileSync(ownerFile, JSON.stringify({ pid: process.pid, at: new Date().toISOString() }), "utf8");
      break;
    } catch (error) {
      if (error.code !== "EEXIST") throw error;
      try {
        const ageMs = Date.now() - fs.statSync(ownerFile).mtimeMs;
        if (ageMs > 5000) {
          try { fs.unlinkSync(ownerFile); } catch { /* contested or already removed */ }
          try { fs.rmdirSync(lockDir); } catch { /* contested or already removed */ }
        }
      } catch { /* owner file may not yet exist in a fresh mkdir race */ }
      if (Date.now() >= deadline) throw new Error("timed out waiting for the per-design claim lock");
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 10);
    }
  }
  return () => {
    try { fs.unlinkSync(ownerFile); } catch { /* lock already contested */ }
    try { fs.rmdirSync(lockDir); } catch { /* lock already contested */ }
  };
}

function claimActiveDesign(journal) {
  const key = sha256(`${repositoryKey()}
${journal.design_sha256}`);
  const release = designClaimLock(key);
  try {
    claimActiveDesignUnlocked(journal);
  } finally {
    release();
  }
}

function collectLiveState(graph, journal) {
  const live = { issues: [], pull_requests: [], worktrees: [], errors: [] };
  const gh = ghBin();
  const issueSearch = spawnSync(gh, ["issue", "list", "--state", "all", "--limit", "100", "--search", `feature-orchestrator run: ${journal.run_id}`, "--json", "number,title,body,url,state"], { encoding: "utf8", timeout: 10000 });
  if (issueSearch.status === 0) {
    try { live.issues.push(...JSON.parse(issueSearch.stdout)); } catch { live.errors.push("issue-list-json"); }
  } else live.errors.push(`issue-list:${(issueSearch.stderr || issueSearch.stdout).trim()}`);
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
  for (const graphNode of graph.nodes) {
    const branch = branchName(journal.run_id, graphNode.id);
    const remote = spawnSync("git", ["ls-remote", "--heads", "origin", branch], { encoding: "utf8", timeout: 10000 });
    if (remote.status === 0 && remote.stdout.trim()) live.branches.push({ name: branch, remote: true });
    else if (remote.status !== 0) live.errors.push(`branch-probe:${branch}:${(remote.stderr || remote.stdout).trim()}`);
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
  const result = spawnSync(ghBin(), ["pr", "view", String(prNumber), "--json", "number,url,state,mergedAt,mergeCommit,headRefName,headRefOid,baseRefName,body,changedFiles,closingIssuesReferences,isCrossRepository,files"], { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) return { ok: false, error: (result.stderr || result.stdout || "gh pr view failed").trim() };
  try {
    const pr = JSON.parse(result.stdout);
    const changedPaths = Array.isArray(pr.files) ? pr.files.map((file) => file?.path).filter((item) => typeof item === "string" && item.length > 0) : [];
    return { ok: true, pr, changedPaths };
  } catch {
    return { ok: false, error: "gh-pr-view-json" };
  }
}

function verifyExternalPrEvidence(node, receipt, postmerge, args, journal, prefetchedQuery = null) {
  const prNumber = normalizePrNumber(args.pr ?? receipt?.pr ?? postmerge?.pr ?? node.pr_number ?? node.pr);
  if (!prNumber) return { transportOk: true, prMerged: false, prNumber: null, mergeSha: undefined, changedPaths: undefined, problems: ["missing-pr-number"] };
  const query = prefetchedQuery ?? queryExternalPr(prNumber);
  if (!query.ok) return { transportOk: false, prMerged: false, prNumber, problems: ["pr-transport-failure", query.error] };
  const pr = query.pr;
  const merged = pr.state === "MERGED" || Boolean(pr.mergedAt);
  const mergeSha = pr.mergeCommit?.oid;
  const problems = [];
  if (normalizePrNumber(pr.number) !== prNumber) problems.push("pr-number-mismatch");
  if (pr.headRefName !== node.branch) problems.push("pr-branch-mismatch");
  if (pr.baseRefName !== "main") problems.push("pr-base-branch-mismatch");
  if (pr.isCrossRepository === true) problems.push("pr-cross-repository-head");
  if (!/^[a-f0-9]{40}$/.test(String(pr.headRefOid ?? ""))) problems.push("missing-pr-head-oid");
  if (correlationLine(pr.body, "feature-orchestrator run") !== args.run) problems.push("pr-run-correlation-mismatch");
  if (correlationLine(pr.body, "node") !== node.id) problems.push("pr-node-correlation-mismatch");
  if (correlationLine(pr.body, "graph sha256") !== journal.graph_hash) problems.push("pr-graph-correlation-mismatch");
  if (!Number.isSafeInteger(pr.changedFiles) || !Array.isArray(pr.files) || pr.changedFiles !== pr.files.length) problems.push("pr-file-list-incomplete");
  if (Array.isArray(pr.files) && pr.files.length === 0) problems.push("empty-pr-file-list");
  if (!merged) problems.push("pr-not-merged");
  if (!/^[a-f0-9]{40}$/.test(String(mergeSha ?? ""))) problems.push("missing-merge-commit");
  const issueNumber = normalizeIssueNumber(node.issue);
  if (issueNumber) {
    const closing = Array.isArray(pr.closingIssuesReferences) ? pr.closingIssuesReferences : [];
    if (!closing.some((issue) => normalizeIssueNumber(issue.url) === issueNumber || Number(issue.number) === issueNumber)) problems.push("pr-does-not-close-child-issue");
  }
  if (receipt?.merge_sha && mergeSha && receipt.merge_sha !== mergeSha) problems.push("receipt-merge-sha-mismatch");
  if (postmerge?.merge_commit && mergeSha && postmerge.merge_commit !== mergeSha) problems.push("postmerge-merge-sha-mismatch");
  if (node.pr && normalizePrNumber(node.pr) !== null && normalizePrNumber(node.pr) !== prNumber) problems.push("journaled-pr-mismatch");
  return {
    transportOk: true,
    prMerged: merged,
    prNumber,
    mergeSha,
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

function nextActionSpec(kind, journal, node) {
  const runArgv = ["run", "--graph", journal.graph_path, "--run", journal.run_id];
  if (kind === "dispatch") return { kind: "run-controller", argv: runArgv };
  if (kind === "operator-resume") return { kind: "run-controller", argv: [...runArgv, "--resume"] };
  if (kind === "wait") return { kind: "wait", reason: "accepted child is inside its heartbeat/deadline window" };
  if (kind === "none") return { kind: "none" };
  return {
    kind: "operator-hold",
    reason: "automatic advancement is unsafe; inspect the named child artifacts/session before reconciliation",
    run_id: journal.run_id,
    node_id: node.id,
    dispatch_id: node.dispatch_id,
    envelope_path: node.dispatch_envelope_path,
    receipt_paths: { receipt: node.terminal_receipt, postmerge: node.postmerge_artifact }
  };
}

function statusNodes(graph, journal) {
  const resumeGraph = journal.graph_path ?? "<approved-graph.json>";
  const resume = `node ${shellQuote(fileURLToPath(import.meta.url))} run --graph ${shellQuote(resumeGraph)} --run ${shellQuote(journal.run_id)}${journal.stop_requested ? " --resume" : ""}`;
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
      nextAction = nextAction ?? "record-dispatch-ack-or-operator-reset";
      nextActionKind = "operator-hold";
    } else if (node.state === "active") {
      blocker = null;
      nextAction = "await-terminal-receipt-and-postmerge-evidence";
      nextActionKind = "wait";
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
      next_action_spec: nextActionSpec(nextActionKind, journal, node),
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
  return process.env.FEATURE_ORCHESTRATOR_GH_BIN ?? "gh";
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

function commandRun(args) {
  if (!args.run) throw new Error("run requires --run <id>");
  if (args.offline_mock && args.write_issues) throw new Error("--offline-mock cannot be combined with --write-issues");
  if (args.reconcile_fixture && !args.offline_mock && !process.env.FEATURE_ORCHESTRATOR_STATE_ROOT) throw new Error("--reconcile-fixture requires explicit --offline-mock fixture validation or an isolated FEATURE_ORCHESTRATOR_STATE_ROOT");
  const graph = readGraph(args);
  let prefetchedLive = null;
  const prefetchPath = path.join(runDir(args.run), "prefetched-live.json");
  if (!args.offline_mock && !args.reconcile_fixture && fs.existsSync(journalPath(args.run))) {
    if (process.env.FEATURE_ORCHESTRATOR_FLOCK_TOKEN && fs.existsSync(prefetchPath)) {
      prefetchedLive = readJsonOrNull(prefetchPath);
    } else {
      const preflightJournal = loadJournal(args.run);
      claimActiveDesign(preflightJournal);
      prefetchedLive = collectLiveState(graph, preflightJournal);
      writeJson(prefetchPath, prefetchedLive);
    }
  }
  return withRunLock(args.run, () => {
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
    let live = readReconcileFixture(args);
    if (!live && !args.offline_mock) live = prefetchedLive;
    if (live?.errors?.length) {
      writeJson(journalPath(args.run), journal);
      output({ ok: false, error_class: "reconciliation-transport-failure", errors: live.errors, run_id: args.run });
      process.exit(1);
    }
    const reconciliationEvents = live ? reconcileWithLiveState(graph, journal, live, at) : [];
    updateStalls(graph, journal, at);
    if (journal.stop_requested && args.resume) {
      journal.stop_requested = false;
      journal.reconciliation_events.push({ at, node_id: null, event: "operator-resume" });
    }
    if (journal.stop_requested) {
      writeJson(journalPath(args.run), journal);
      output({ ok: true, kind: "run", run_id: args.run, graph_hash: journal.graph_hash, stop_requested: true, dispatch_envelopes: [], reconciliation_events: reconciliationEvents, ledger: journal.ledger, journal_path: journalPath(args.run) });
      return;
    }
    if (args.write_issues) {
      const missing = previews.filter((preview) => !journal.nodes[preview.node_id].issue && !journal.nodes[preview.node_id].foreign_collision && journal.nodes[preview.node_id].state === "pending");
      if (missing.length) {
        try {
          for (const preview of missing) {
            const item = createGithubIssue(preview);
            journal.nodes[item.node_id].issue = item.issue;
            journal.reconciliation_events.push({ at, node_id: item.node_id, event: "created-issue", issue: item.issue });
            writeJson(journalPath(args.run), journal);
          }
        } catch (error) {
          writeJson(journalPath(args.run), journal);
          throw error;
        }
      }
    }
    const budgetPaused = Object.values(journal.nodes).find((node) => node.state === "paused-budget-capped");
    if (budgetPaused && !args.resume) {
      journal.budget_capped = true;
      journal.budget_resume = budgetResumeArtifact(journal, args.run, budgetPaused.id);
      writeJson(journalPath(args.run), journal);
      output({ ok: true, kind: "run", run_id: args.run, graph_hash: journal.graph_hash, budget_capped: true, budget_resume: journal.budget_resume, dispatch_envelopes: [], reconciliation_events: reconciliationEvents, ledger: journal.ledger, journal_path: journalPath(args.run) });
      return;
    }
    const states = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
    const maxConcurrency = positiveInt(journal.max_concurrency, 2);
    const ready = readyNodes(graph, states, { concurrency: maxConcurrency });
    const missingIssue = ready.filter((nodeId) => !journal.nodes[nodeId].issue && !args.offline_mock);
    if (missingIssue.length) {
      writeJson(journalPath(args.run), journal);
      output({ ok: false, error_class: "missing-child-issue", run_id: args.run, nodes: missingIssue, message: "production dispatch requires an immutable child issue; rerun with --write-issues for initial creation or use --offline-mock only for fixture validation" });
      process.exit(1);
    }
    const envelopes = [];
    const budgetPerNode = graph.nodes.length;
    const availableSlots = Math.max(0, maxConcurrency - journal.ledger.active_slots_reserved);
    for (const nodeId of ready) {
      if (envelopes.length >= Math.min(maxConcurrency, availableSlots)) break;
      if (journal.ledger.approved_dispatch_count >= budgetPerNode) break;
      const node = journal.nodes[nodeId];
      if (node.foreign_collision) continue;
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
      node.evidence_class = "missing";
      node.blocker = null;
      node.next_action = "await-harness-dispatch-ack";
      journal.ledger.active_slots_reserved += 1;
      journal.reconciliation_events.push({ at, node_id: nodeId, event: "dispatch-offered", before, dispatch_id: dispatchId, envelope_sha256: envelope.envelope_sha256 });
    }
    writeJson(journalPath(args.run), journal);
    output({
      ok: true,
      kind: "run",
      schema_version: 1,
      run_id: args.run,
      graph_hash: journal.graph_hash,
      disclosure: "Envelopes are emitted for the harness; this controller did not invoke soleur:one-shot.",
      dispatch_envelopes: envelopes,
      reconciliation_events: reconciliationEvents,
      ledger: journal.ledger,
      journal_path: journalPath(args.run)
    });
  });
}

function commandStatus(args) {
  if (!args.run) throw new Error("status requires --run <id>");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const graph = graphForJournal(journal);
    updateStalls(graph, journal, nowIso(args));
    writeJson(journalPath(args.run), journal);
    const nodes = statusNodes(graph, journal);
    if (args.json) output({ ok: true, kind: "status", schema_version: 1, run_id: args.run, graph_hash: journal.graph_hash, nodes, ledger: journal.ledger, stop_requested: journal.stop_requested });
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

function commandRecordDispatchAck(args) {
  if (!args.run || !args.node || !args.dispatch_id || !args.session || !args.envelope_sha256) throw new Error("record-dispatch-ack requires --run, --node, --dispatch-id, --session, and --envelope-sha256");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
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
    const at = nowIso(args);
    setNodeState(journal, node, "active", at, "harness-dispatch-accepted");
    node.dispatch_ack = { at, session: args.session, dispatch_id: args.dispatch_id, envelope_sha256: args.envelope_sha256 };
    node.started_at = at;
    node.heartbeat_at = at;
    node.deadline_at = addMinutes(at, journal.deadline_minutes);
    node.next_action = "await-terminal-receipt-and-postmerge-evidence";
    journal.ledger.approved_dispatch_count += 1;
    journal.reconciliation_events.push({ at, node_id: node.id, event: "dispatch-accepted", dispatch_id: args.dispatch_id, session: args.session });
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-dispatch-ack", schema_version: 1, run_id: args.run, node_id: args.node, dispatch_id: args.dispatch_id, state: node.state });
  });
}

function commandResetDispatch(args) {
  if (!args.run || !args.node || !args.yes) throw new Error("reset-dispatch requires --run, --node, and explicit --yes after reconciliation");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    if (!["offered", "unaccounted", "stalled"].includes(node.state)) {
      output({ ok: false, error_class: "dispatch-reset-refused", run_id: args.run, node_id: args.node, state: node.state });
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
    node.foreign_collision = false;
    node.started_at = null;
    node.heartbeat_at = null;
    node.deadline_at = null;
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

function commandHeartbeat(args) {
  if (!args.run || !args.node) throw new Error("record-heartbeat requires --run and --node");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    const at = args.at ? new Date(args.at).toISOString() : new Date().toISOString();
    node.heartbeat_at = at;
    if (node.state === "stalled") {
      setNodeState(journal, node, "active", at, "heartbeat-resumed");
      node.blocker = null;
      node.next_action = "await-terminal-receipt-and-postmerge-evidence";
    }
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-heartbeat", schema_version: 1, run_id: args.run, node_id: args.node, heartbeat_at: at, state: node.state });
  });
}

function commandRecordReceipt(args) {
  if (!args.run || !args.node || !args.receipt) throw new Error("record-receipt requires --run, --node, and --receipt");
  if (args.pr_merged !== undefined) throw new Error("--pr-merged is not authoritative evidence and is no longer accepted; merge state is verified through GitHub");
  let prefetchedQuery = null;
  try {
    const preJournal = loadJournal(args.run);
    const preNode = preJournal.nodes[args.node];
    const preReceipt = fs.existsSync(args.receipt) ? readJsonOrNull(args.receipt) : null;
    const prePostmerge = args.postmerge_artifact && fs.existsSync(args.postmerge_artifact) ? readJsonOrNull(args.postmerge_artifact) : null;
    const prNumber = normalizePrNumber(args.pr ?? preReceipt?.pr ?? prePostmerge?.pr ?? preNode?.pr_number ?? preNode?.pr);
    if (prNumber) {
      const queryCachePath = path.join(runDir(args.run), `prefetched-pr-${prNumber}.json`);
      if (process.env.FEATURE_ORCHESTRATOR_FLOCK_TOKEN && fs.existsSync(queryCachePath)) {
        prefetchedQuery = readJsonOrNull(queryCachePath);
      } else {
        prefetchedQuery = queryExternalPr(prNumber);
        writeJson(queryCachePath, prefetchedQuery);
      }
    }
  } catch { /* the locked authoritative path below revalidates and classifies malformed state */ }
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const node = journal.nodes[args.node];
    if (!node) throw new Error(`unknown node ${args.node}`);
    if (TERMINAL_CLOSE_STATES.has(node.state)) {
      output({ ok: false, error_class: "terminal-state-immutable", run_id: args.run, node_id: args.node, state: node.state, message: "terminal states are immutable; reconcile or explicitly reset through a new operator approval before recording contradictory evidence" });
      process.exit(1);
    }
    const receipt = fs.existsSync(args.receipt) ? readJsonOrNull(args.receipt) : null;
    const postmerge = args.postmerge_artifact && fs.existsSync(args.postmerge_artifact) ? readJsonOrNull(args.postmerge_artifact) : null;
    const external = verifyExternalPrEvidence(node, receipt, postmerge, args, journal, prefetchedQuery);
    const evidenceSecretFindings = [];
    const dispatchCorrelationMismatch = Boolean(node.dispatch_ack && receipt?.dispatch_id !== node.dispatch_id);
    scanSecret(receipt, "receipt", evidenceSecretFindings);
    scanSecret(postmerge, "postmerge_artifact", evidenceSecretFindings);
    const evidence = (evidenceSecretFindings.length || dispatchCorrelationMismatch) ? {
      class: "malformed-evidence",
      ok: false,
      reasons: [...(evidenceSecretFindings.length ? ["secret-bearing-evidence"] : []), ...(dispatchCorrelationMismatch ? ["dispatch-correlation-mismatch"] : [])],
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
    evidence.reasons = evidence.reasons ?? (evidence.ok ? [] : [evidence.class]);
    if (external.problems.length) evidence.reasons.push(...external.problems.filter((problem) => !evidence.reasons.includes(problem)));
    const beforeState = node.state;
    node.evidence_class = evidence.class;
    node.terminal_receipt = path.resolve(args.receipt);
    if (args.postmerge_artifact) node.postmerge_artifact = path.resolve(args.postmerge_artifact);
    const expectedPr = args.pr ? Number(args.pr) : receipt?.pr ?? undefined;
    const correlated = Boolean(receipt)
      && receipt.schema_version === 1
      && typeof receipt.finished_at === "string"
      && ["complete", "failed-permanent", "unaccounted", "paused-budget-capped"].includes(receipt.terminal_state)
      && receipt.run_id === args.run
      && receipt.node_id === args.node
      && receipt.branch === node.branch
      && (!node.dispatch_id || receipt.dispatch_id === node.dispatch_id)
      && (expectedPr === undefined || receipt.pr === expectedPr);
    if (evidence.ok) {
      setNodeState(journal, node, "complete", new Date().toISOString(), "terminal-evidence-success");
      node.blocker = null;
      node.next_action = "none";
    } else if (correlated && evidence.class === "negative-state" && ["failed-permanent", "unaccounted", "paused-budget-capped"].includes(receipt?.terminal_state)) {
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
        ? { ok: false, violations: ["<empty-or-unavailable-external-changed-paths>"] }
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
    const tally = snapshotTally(journal, node);
    journal.terminal_receipts.push({ node_id: args.node, receipt: path.resolve(args.receipt), evidence, recorded_at: new Date().toISOString() });
    propagate(graph, journal);
    writeJson(journalPath(args.run), journal);
    output({ ok: true, kind: "record-receipt", schema_version: 1, run_id: args.run, node_id: args.node, state: node.state, evidence, scope_containment: scope, tally_snapshot: tally, ledger: journal.ledger });
  });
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
    const states = Object.values(journal.nodes).map((node) => node.state);
    const stateMap = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.state]));
    const evidenceMap = Object.fromEntries(Object.entries(journal.nodes).map(([id, node]) => [id, node.evidence_class === "missing" ? "missing-evidence" : node.evidence_class]));
    const classification = classifyRun(graph, stateMap, evidenceMap).status;
    const complete = classification === "success";
    const partial = states.some((state) => !["complete", "failed-permanent", "skipped-blocked", "stopped"].includes(state));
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
      evidence_disclosure: "Success requires merged child PR evidence, passing postmerge artifacts, and correlated terminal receipts for every node; child prose is never completion evidence."
    };
    const file = path.join(runDir(args.run), "final-report.json");
    writeJson(file, report);
    writeJson(journalPath(args.run), journal);
    output({ ...report, path: file });
  });
}

function commandCleanupIssues(args) {
  if (!args.run) throw new Error("cleanup-issues requires --run <id>");
  return withRunLock(args.run, () => {
    const journal = loadJournal(args.run);
    const actions = [];
    const errors = [];
    for (const node of Object.values(journal.nodes)) {
      if (args.node && node.id !== args.node) continue;
      if (!node.issue) continue;
      const action = issueCleanupAction({ ...node, run_id: args.run });
      if (!action) continue;
      const key = `${node.id}:${node.state}:${action.label}`;
      if (node.cleanup.includes(key)) continue;
      const commands = [
        ["issue", "comment", node.issue, "--body", action.body],
        ["issue", "edit", node.issue, "--add-label", action.label]
      ];
      if (action.close) commands.push(["issue", "edit", node.issue, "--remove-label", "orchestrator-blocked"], ["issue", "close", node.issue]);
      const rendered = commands.map((command) => `gh ${command.map((part) => part.includes(" ") || part.includes("\n") ? JSON.stringify(part) : part).join(" ")}`);
      if (args.dry_run) {
        actions.push({ node_id: node.id, state: node.state, issue: node.issue, dry_run: true, commands: rendered });
        continue;
      }
      let failed = null;
      for (const label of ["orchestrator-terminal", "orchestrator-blocked"]) {
        spawnSync(ghBin(), ["label", "create", label, "--force"], { encoding: "utf8", timeout: 10000 });
      }
      for (const command of commands) {
        const result = spawnSync(ghBin(), command, { encoding: "utf8", timeout: 10000 });
        if (result.status !== 0) {
          failed = `${command.join(" ")}: ${result.stderr || result.stdout}`;
          break;
        }
      }
      if (failed) errors.push({ node_id: node.id, error: failed });
      else {
        node.cleanup.push(key);
        actions.push({ node_id: node.id, state: node.state, issue: node.issue, dry_run: false, commands: rendered });
      }
    }
    writeJson(journalPath(args.run), journal);
    output({ ok: errors.length === 0, kind: "cleanup-issues", schema_version: 1, run_id: args.run, actions, errors });
    if (errors.length) process.exit(1);
  });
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
    if (verb === "status") return commandStatus(args);
    if (verb === "stop-scheduling") return commandStop(args);
    if (verb === "record-receipt") return commandRecordReceipt(args);
    if (verb === "record-dispatch-ack") return commandRecordDispatchAck(args);
    if (verb === "reset-dispatch") return commandResetDispatch(args);
    if (verb === "quarantine-node") return commandQuarantineNode(args);
    if (verb === "record-heartbeat") return commandHeartbeat(args);
    if (verb === "final-report") return commandFinalReport(args);
    if (verb === "cleanup-issues") return commandCleanupIssues(args);
    throw new Error(`unknown verb ${verb}`);
  } catch (error) {
    dieInternal(error);
  }
}

main();
