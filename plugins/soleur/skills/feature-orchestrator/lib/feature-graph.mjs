// Pure dependency-graph primitives for the feature orchestrator.
// This module intentionally performs no I/O and no process spawning.

import { createHash } from "node:crypto";

export const GRAPH_SCHEMA_VERSION = 1;

export const CONTROLLED_RESOURCES = new Set([
  "migration",
  "deploy",
  "ci-capacity",
  "test-lock",
  "terraform",
  "package-publish",
  "external-service",
]);

export const NODE_STATES = new Set([
  "pending",
  "ready",
  "active",
  "offered",
  "complete",
  "failed-permanent",
  "skipped-blocked",
  "unaccounted",
  "paused-budget-capped",
  "stalled",
  "stopped",
]);

const REQUIRED_NODE_FIELDS = [
  "id",
  "title",
  "scope",
  "exclusions",
  "depends_on",
  "file_hints",
  "acceptance",
  "shared_resources",
];

const SAFE_ID = /^[a-z0-9][a-z0-9._-]{0,63}$/;
const TOP_LEVEL_FIELDS = ["schema_version", "origin", "nodes"];
const ORIGIN_FIELDS = ["design_path", "design_sha256", "parent_issue"];


function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function err(code, message, node = undefined) {
  return { code, message, ...(node ? { node } : {}) };
}

function stableCopy(value) {
  if (Array.isArray(value)) {
    return value.map(stableCopy).sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)));
  }
  if (isObject(value)) {
    const out = {};
    for (const key of Object.keys(value).sort()) out[key] = stableCopy(value[key]);
    return out;
  }
  return value;
}

export function canonicalizeGraph(graph) {
  const copy = stableCopy(graph);
  if (isObject(copy) && Array.isArray(copy.nodes)) {
    copy.nodes.sort((a, b) => String(a?.id ?? "").localeCompare(String(b?.id ?? "")));
  }
  return copy;
}

export function canonicalGraphBytes(graph) {
  return `${JSON.stringify(canonicalizeGraph(graph))}\n`;
}

export function graphHash(graph) {
  return createHash("sha256").update(canonicalGraphBytes(graph), "utf8").digest("hex");
}

function validateStringArray(value, field, nodeId, errors, { allowEmpty = true } = {}) {
  if (!Array.isArray(value)) {
    errors.push(err("field-type", `${field} must be an array`, nodeId));
    return [];
  }
  if (!allowEmpty && value.length === 0) {
    errors.push(err("field-empty", `${field} must not be empty`, nodeId));
  }
  const out = [];
  for (const item of value) {
    if (typeof item !== "string" || item.length === 0) {
      errors.push(err("field-type", `${field} entries must be non-empty strings`, nodeId));
    } else {
      out.push(item);
    }
  }
  return out;
}

function validatePathHint(path, nodeId, errors) {
  if (path.startsWith("/") || path.includes("..") || /[\s;`$()|&<>]/.test(path)) {
    errors.push(err("unsafe-file-hint", `unsafe file hint ${JSON.stringify(path)}`, nodeId));
  }
}

function validateOrigin(origin, errors) {
  if (!isObject(origin)) {
    errors.push(err("missing-origin", "origin must be an object carrying design_path, design_sha256, and parent_issue"));
    return;
  }
  for (const field of ORIGIN_FIELDS) {
    if (!(field in origin)) errors.push(err("missing-field", `missing required origin field ${field}`));
  }
  for (const key of Object.keys(origin)) {
    if (!ORIGIN_FIELDS.includes(key)) errors.push(err("unknown-field", `unknown origin field ${key}`));
  }
  if (typeof origin.design_path !== "string" || origin.design_path.trim() === "") {
    errors.push(err("field-type", "origin.design_path must be a non-empty string"));
  } else if (origin.design_path.startsWith("/") || origin.design_path.includes("..") || /[\s;`$()|&<>]/.test(origin.design_path)) {
    errors.push(err("unsafe-design-path", `unsafe design path ${JSON.stringify(origin.design_path)}`));
  }
  if (typeof origin.design_sha256 !== "string" || !/^[a-f0-9]{64}$/.test(origin.design_sha256)) {
    errors.push(err("field-type", "origin.design_sha256 must be a lowercase SHA-256 hex digest"));
  }
  if (!(origin.parent_issue === null || Number.isSafeInteger(origin.parent_issue) && origin.parent_issue > 0)) {
    errors.push(err("field-type", "origin.parent_issue must be a positive integer or null"));
  }
}

export function validateGraph(graph) {
  const errors = [];
  if (!isObject(graph)) {
    return { ok: false, errors: [err("graph-type", "graph must be an object")] };
  }
  for (const key of Object.keys(graph)) {
    if (!TOP_LEVEL_FIELDS.includes(key)) errors.push(err("unknown-field", `unknown graph field ${key}`));
  }
  validateOrigin(graph.origin, errors);
  if (graph.schema_version !== GRAPH_SCHEMA_VERSION) {
    errors.push(err("schema-version", `schema_version must be integer ${GRAPH_SCHEMA_VERSION}`));
  }
  if (!Array.isArray(graph.nodes)) {
    errors.push(err("nodes-type", "nodes must be an array"));
    return { ok: false, errors };
  }
  if (graph.nodes.length === 0) errors.push(err("nodes-empty", "nodes must not be empty"));

  const ids = new Set();
  const nodeMap = new Map();
  for (const candidate of graph.nodes) {
    if (!isObject(candidate)) {
      errors.push(err("node-type", "each node must be an object"));
      continue;
    }
    const id = typeof candidate.id === "string" ? candidate.id : "<missing>";
    if (!SAFE_ID.test(id) || id.endsWith(".") || id.endsWith(".lock")) errors.push(err("unsafe-node-id", `unsafe node id ${JSON.stringify(id)}`, id));
    if (ids.has(id)) errors.push(err("duplicate-node-id", `duplicate node id ${id}`, id));
    ids.add(id);
    nodeMap.set(id, candidate);

    for (const field of REQUIRED_NODE_FIELDS) {
      if (!(field in candidate)) errors.push(err("missing-field", `missing required field ${field}`, id));
    }
    for (const key of Object.keys(candidate)) {
      if (!REQUIRED_NODE_FIELDS.includes(key)) errors.push(err("unknown-field", `unknown node field ${key}`, id));
    }
    for (const field of ["title", "scope"]) {
      if (typeof candidate[field] !== "string" || candidate[field].trim() === "") {
        errors.push(err("field-type", `${field} must be a non-empty string`, id));
      }
    }
    validateStringArray(candidate.exclusions, "exclusions", id, errors);
    validateStringArray(candidate.depends_on, "depends_on", id, errors);
    const hints = validateStringArray(candidate.file_hints, "file_hints", id, errors, { allowEmpty: false });
    validateStringArray(candidate.acceptance, "acceptance", id, errors, { allowEmpty: false });
    const resources = validateStringArray(candidate.shared_resources, "shared_resources", id, errors);
    for (const hint of hints) validatePathHint(hint, id, errors);
    for (const resource of resources) {
      if (!CONTROLLED_RESOURCES.has(resource)) {
        errors.push(err("unknown-controlled-resource", `unknown controlled resource ${resource}`, id));
      }
    }
  }

  for (const [id, candidate] of nodeMap) {
    for (const dep of Array.isArray(candidate.depends_on) ? candidate.depends_on : []) {
      if (!ids.has(dep)) errors.push(err("unknown-dependency", `${id} depends on unknown node ${dep}`, id));
      if (dep === id) errors.push(err("cycle", `${id} depends on itself`, id));
    }
  }

  if (!errors.some((e) => ["unsafe-node-id", "duplicate-node-id", "unknown-dependency", "cycle"].includes(e.code))) {
    try {
      topologicalOrder(graph);
    } catch (error) {
      if (error?.code === "cycle") errors.push(err("cycle", error.message));
    }
  }
  return { ok: errors.length === 0, errors };
}

function dependencyMap(graph) {
  const map = new Map();
  for (const node of graph.nodes ?? []) {
    map.set(node.id, Array.isArray(node.depends_on) ? [...node.depends_on] : []);
  }
  return map;
}

export function topologicalOrder(graph) {
  const deps = dependencyMap(graph);
  const remaining = new Set(deps.keys());
  const done = new Set();
  const order = [];
  while (remaining.size > 0) {
    const ready = [...remaining]
      .filter((id) => (deps.get(id) ?? []).every((dep) => done.has(dep)))
      .sort();
    if (ready.length === 0) {
      const error = new Error(`dependency cycle among: ${[...remaining].sort().join(",")}`);
      error.code = "cycle";
      throw error;
    }
    for (const id of ready) {
      remaining.delete(id);
      done.add(id);
      order.push(id);
    }
  }
  return order;
}

function hasDependencyPath(graph, from, to) {
  // True when `from` is ordered after `to` through depends_on edges.
  const deps = dependencyMap(graph);
  const seen = new Set();
  const stack = [...(deps.get(from) ?? [])];
  while (stack.length > 0) {
    const cur = stack.pop();
    if (cur === to) return true;
    if (seen.has(cur)) continue;
    seen.add(cur);
    stack.push(...(deps.get(cur) ?? []));
  }
  return false;
}

export function pathsOverlap(a, b) {
  if (a === b) return true;
  const dirA = a.endsWith("/") ? a : `${a}/`;
  const dirB = b.endsWith("/") ? b : `${b}/`;
  return a.startsWith(dirB) || b.startsWith(dirA);
}

export function validatePolicy(graph, options = {}) {
  const errors = [];
  const maxFeatures = options.maxFeatures ?? 5;
  const concurrency = options.concurrency ?? 2;
  const count = Array.isArray(graph?.nodes) ? graph.nodes.length : 0;
  if (!Number.isInteger(maxFeatures) || maxFeatures < 1) {
    errors.push(err("policy-max-features-shape", "maxFeatures must be a positive integer"));
  }
  if (!Number.isInteger(concurrency) || concurrency < 1) {
    errors.push(err("policy-concurrency-shape", "concurrency must be a positive integer"));
  }
  if (count > 10) errors.push(err("policy-hard-max-features", `feature count ${count} exceeds hard stop 10`));
  else if (count > maxFeatures) errors.push(err("policy-max-features", `feature count ${count} exceeds approved cap ${maxFeatures}`));
  if (concurrency > 3) errors.push(err("policy-hard-concurrency", `concurrency ${concurrency} exceeds hard cap 3`));

  if (!Array.isArray(graph?.nodes)) return { ok: errors.length === 0, errors };
  const nodes = graph.nodes.filter((n) => isObject(n) && typeof n.id === "string");
  for (let i = 0; i < nodes.length; i += 1) {
    for (let j = i + 1; j < nodes.length; j += 1) {
      const a = nodes[i];
      const b = nodes[j];
      const ordered = hasDependencyPath(graph, a.id, b.id) || hasDependencyPath(graph, b.id, a.id);
      if (ordered) continue;
      const overlap = (a.file_hints ?? []).some((left) => (b.file_hints ?? []).some((right) => pathsOverlap(left, right)));
      if (overlap) {
        errors.push(err("policy-overlap", `${a.id} and ${b.id} overlap file hints without an explicit dependency edge`));
      }
      const shared = (a.shared_resources ?? []).filter((resource) => (b.shared_resources ?? []).includes(resource));
      if (shared.length > 0) {
        errors.push(err("policy-shared-resource", `${a.id} and ${b.id} share controlled resource(s) ${shared.join(",")} without an explicit dependency edge`));
      }
    }
  }
  return { ok: errors.length === 0, errors };
}

export function propagateStates(graph, states) {
  const out = { ...(states ?? {}) };
  const deps = dependencyMap(graph);
  let changed = true;
  while (changed) {
    changed = false;
    for (const node of graph.nodes ?? []) {
      const blocked = (deps.get(node.id) ?? []).some((dep) => out[dep] === "failed-permanent" || out[dep] === "skipped-blocked");
      const current = out[node.id] ?? "pending";
      if (blocked && current === "pending") {
        out[node.id] = "skipped-blocked";
        changed = true;
      }
    }
  }
  return out;
}

export function readyNodes(graph, states, { concurrency = 2 } = {}) {
  const propagated = propagateStates(graph, states);
  const deps = dependencyMap(graph);
  const active = Object.values(propagated).filter((state) => ["active", "offered", "stalled", "unaccounted", "paused-budget-capped"].includes(state)).length;
  const slots = Math.max(0, concurrency - active);
  if (slots === 0) return [];
  return topologicalOrder(graph)
    .filter((id) => {
      const state = propagated[id] ?? "pending";
      return state === "pending" && (deps.get(id) ?? []).every((dep) => propagated[dep] === "complete");
    })
    .slice(0, slots);
}

export function classifyEvidence(input) {
  const value = input ?? {};
  const finish = (klass) => ({ class: klass, ok: klass === "success" });
  if (value.transportOk === false) return finish("transport-failure");
  if (value.prMerged === null || value.prMerged === undefined) return finish("missing-evidence");
  if (value.prMerged !== true) return finish("negative-state");
  if (value.postmergeArtifact === null || value.postmergeArtifact === undefined) return finish("missing-evidence");
  if (!isObject(value.postmergeArtifact) || value.postmergeArtifact.schema_version !== 1 || !["pass", "fail"].includes(value.postmergeArtifact.status)) {
    return finish("malformed-evidence");
  }
  const postmergeKeys = new Set(["schema_version", "pr", "branch", "merge_commit", "status", "ci_on_main", "production_health", "live_verification", "verified_at", "blocking_failures", "changed_paths"]);
  if (Object.keys(value.postmergeArtifact).some((key) => !postmergeKeys.has(key))) return finish("malformed-evidence");
  if (!Number.isInteger(value.postmergeArtifact.pr) || typeof value.postmergeArtifact.branch !== "string" || !/^[a-f0-9]{40}$/.test(String(value.postmergeArtifact.merge_commit ?? ""))) {
    return finish("malformed-evidence");
  }
  if (typeof value.postmergeArtifact.ci_on_main !== "string" || typeof value.postmergeArtifact.production_health !== "string" || typeof value.postmergeArtifact.live_verification !== "string" || typeof value.postmergeArtifact.verified_at !== "string" || !Array.isArray(value.postmergeArtifact.blocking_failures)) {
    return finish("malformed-evidence");
  }
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.test(value.postmergeArtifact.verified_at) || Number.isNaN(Date.parse(value.postmergeArtifact.verified_at))) return finish("malformed-evidence");
  if (value.postmergeArtifact.blocking_failures.some((item) => typeof item !== "string" || item.length === 0)) return finish("malformed-evidence");
  if (!Array.isArray(value.postmergeArtifact.changed_paths) || value.postmergeArtifact.changed_paths.some((item) => typeof item !== "string" || item.length === 0)) {
    return finish("malformed-evidence");
  }
  if (value.postmergeArtifact.scope_paths !== undefined) return finish("malformed-evidence");
  const verificationStates = [value.postmergeArtifact.ci_on_main, value.postmergeArtifact.production_health, value.postmergeArtifact.live_verification];
  const nonNegativeStates = ["pass", "skipped", "not-applicable"];
  const negativeStates = ["failed", "cant-run", "unverified"];
  if (verificationStates.some((state) => ![...nonNegativeStates, ...negativeStates].includes(state))) return finish("malformed-evidence");
  if (value.postmergeArtifact.blocking_failures.length > 0) return finish("uncorroborated-negative-testimony");
  if (negativeStates.includes(value.postmergeArtifact.ci_on_main)) return finish("uncorroborated-negative-testimony");
  if (negativeStates.includes(value.postmergeArtifact.production_health) || negativeStates.includes(value.postmergeArtifact.live_verification)) return finish("uncorroborated-negative-testimony");
  if (value.postmergeArtifact.ci_on_main !== "pass") return finish("uncorroborated-negative-testimony");
  if (value.postmergeArtifact.status !== "pass") return finish("uncorroborated-negative-testimony");
  if (value.receipt === null || value.receipt === undefined) return finish("missing-evidence");
  if (!isObject(value.receipt) || value.receipt.schema_version !== 1 || value.receipt.terminal_state !== "complete" || typeof value.receipt.finished_at !== "string") return finish("malformed-evidence");
  if (!Number.isInteger(value.receipt.pr) || value.receipt.pr !== value.postmergeArtifact.pr) return finish("malformed-evidence");
  if (typeof value.receipt.merge_sha !== "string" || value.receipt.merge_sha !== value.postmergeArtifact.merge_commit) return finish("malformed-evidence");
  const expected = value.expected ?? {};
  if (expected.branch !== undefined && value.postmergeArtifact.branch !== undefined && value.postmergeArtifact.branch !== expected.branch) {
    return finish("malformed-evidence");
  }
  if (expected.pr !== undefined && value.postmergeArtifact.pr !== undefined && value.postmergeArtifact.pr !== expected.pr) {
    return finish("malformed-evidence");
  }
  if (expected.merge_sha !== undefined && value.postmergeArtifact.merge_commit !== expected.merge_sha) {
    return finish("malformed-evidence");
  }
  if (Array.isArray(expected.changed_paths)) {
    const actual = [...value.postmergeArtifact.changed_paths].sort();
    const wanted = [...expected.changed_paths].sort();
    if (JSON.stringify(actual) !== JSON.stringify(wanted)) return finish("malformed-evidence");
  }
  if (expected.merged_at !== undefined) {
    const verifiedAt = Date.parse(value.postmergeArtifact.verified_at);
    const mergedAt = Date.parse(expected.merged_at);
    if (!Number.isFinite(verifiedAt) || !Number.isFinite(mergedAt) || verifiedAt < mergedAt) return finish("malformed-evidence");
  }
  if (value.receipt.merge_sha !== undefined && value.postmergeArtifact.merge_commit !== undefined && value.receipt.merge_sha !== value.postmergeArtifact.merge_commit) {
    return finish("malformed-evidence");
  }
  for (const key of ["run_id", "node_id", "branch", "pr"]) {
    if (expected[key] !== undefined && value.receipt[key] !== expected[key]) return finish("malformed-evidence");
  }
  return finish("success");
}

export function classifyRun(graph, states, evidence = {}) {
  const list = (graph?.nodes ?? []).map((node) => states?.[node.id] ?? "pending");
  const counts = {};
  for (const state of list) counts[state] = (counts[state] ?? 0) + 1;
  const complete = counts.complete ?? 0;
  if (list.length > 0 && complete === list.length) {
    const classes = (graph?.nodes ?? []).map((node) => evidence?.[node.id] ?? "missing-evidence");
    if (classes.every((klass) => klass === "success")) return { status: "success", counts };
    return { status: "incomplete-evidence", counts, evidence: classes };
  }
  const failed = (counts["failed-permanent"] ?? 0) + (counts["skipped-blocked"] ?? 0);
  if (failed > 0) return { status: complete > 0 ? "partial-failure" : "failed", counts };
  if ((counts.unaccounted ?? 0) > 0) return { status: "unaccounted", counts };
  if ((counts["paused-budget-capped"] ?? 0) > 0) return { status: "paused-budget-capped", counts };
  if ((counts.stopped ?? 0) > 0) return { status: "stopped", counts };
  if ((counts.stalled ?? 0) > 0) return { status: "stalled", counts };
  return { status: complete > 0 ? "in-progress" : "in-progress", counts };
}

function excluded(path, exclusions) {
  return exclusions.some((exclusion) => path === exclusion || (exclusion.endsWith("/") && path.startsWith(exclusion)) || path.startsWith(`${exclusion}/`));
}

function inScope(path, hints) {
  return hints.some((hint) => path === hint || (hint.endsWith("/") && path.startsWith(hint)) || (!hint.endsWith("/") && path.startsWith(`${hint}/`)));
}

export function verifyScopeContainment(diffFiles, node) {
  const violations = [];
  const hints = node?.file_hints ?? [];
  const exclusions = node?.exclusions ?? [];
  for (const path of diffFiles ?? []) {
    if (!inScope(path, hints) || excluded(path, exclusions)) violations.push(path);
  }
  return { ok: violations.length === 0, violations };
}
