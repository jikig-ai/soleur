#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { verifyScopeContainment, canonicalGraphBytes, graphHash as graphHashPure } from "../lib/feature-graph.mjs";

function parseArgs(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i += 1) {
    if (!argv[i].startsWith("--")) {
      args._.push(argv[i]);
      continue;
    }
    const key = argv[i].slice(2).replaceAll("-", "_");
    if (i + 1 < argv.length && !argv[i + 1].startsWith("--")) {
      args[key] = argv[i + 1];
      i += 1;
    } else {
      args[key] = true;
    }
  }
  return args;
}

function readMetadata(file) {
  let value;
  try {
    value = JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    throw new Error("orchestrated-child metadata is missing or malformed");
  }
  if (!value || value.schema_version !== 1) throw new Error("orchestrated-child metadata must be schema_version 1");
  for (const key of ["orchestrator_run_id", "orchestrator_node_id", "orchestrator_dispatch_id", "orchestrator_envelope_sha256", "orchestrator_graph_hash", "orchestrator_branch", "orchestrator_file_hints", "orchestrator_exclusions"]) {
    if (value[key] === undefined || value[key] === null) throw new Error(`orchestrated-child metadata missing ${key}`);
  }
  if (!/^[a-f0-9]{64}$/.test(value.orchestrator_graph_hash)) throw new Error("orchestrated-child graph hash is malformed");
  if (!/^[a-f0-9]{64}$/.test(value.orchestrator_envelope_sha256)) throw new Error("orchestrated-child envelope hash is malformed");
  if (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/.test(String(value.orchestrator_run_id))) throw new Error("orchestrated-child run id is malformed");
  if (!/^[a-z0-9][a-z0-9._-]{0,63}$/.test(String(value.orchestrator_node_id))) throw new Error("orchestrated-child node id is malformed");
  for (const key of ["orchestrator_file_hints", "orchestrator_exclusions"]) {
    if (!Array.isArray(value[key]) || value[key].some((item) => typeof item !== "string" || item.length === 0)) throw new Error(`${key} must be an array of non-empty strings`);
  }
  return value;
}

function gitStdout(args, failure) {
  const result = spawnSync("git", args, { encoding: "utf8", timeout: 10000 });
  if (result.status !== 0) throw new Error(`${failure}: ${(result.stderr || result.stdout || "git failed").trim()}`);
  return result.stdout;
}


function authoritativeScope(metadata) {
  if (process.env.FEATURE_ORCHESTRATOR_SCOPE_FIXTURE === "1") {
    return { file_hints: metadata.orchestrator_file_hints, exclusions: metadata.orchestrator_exclusions, branch: metadata.orchestrator_branch, source: "fixture-metadata" };
  }
  const commonDir = gitStdout(["rev-parse", "--path-format=absolute", "--git-common-dir"], "git common-dir resolution failed").trim();
  const journalFile = path.join(commonDir, "soleur-session-state", "feature-orchestrator", metadata.orchestrator_run_id, "journal.json");
  let journal;
  try {
    journal = JSON.parse(fs.readFileSync(journalFile, "utf8"));
  } catch {
    throw new Error(`authoritative orchestrator journal is missing or malformed at ${journalFile}`);
  }
  if (journal.graph_hash !== metadata.orchestrator_graph_hash) throw new Error("authoritative journal graph hash does not match orchestrated-child metadata");
  const journaledNode = journal.nodes?.[metadata.orchestrator_node_id];
  if (!journaledNode) throw new Error("authoritative journal lacks this orchestrated node");
  if (journaledNode.branch !== metadata.orchestrator_branch) throw new Error("authoritative journal branch does not match orchestrated-child metadata");
  if (journaledNode.dispatch_id !== metadata.orchestrator_dispatch_id) throw new Error("authoritative journal dispatch generation does not match orchestrated-child metadata");
  if (journaledNode.dispatch_envelope_sha256 !== metadata.orchestrator_envelope_sha256) throw new Error("authoritative journal envelope generation does not match orchestrated-child metadata");
  const approvedGraphFile = path.join(commonDir, "soleur-session-state", "feature-orchestrator", metadata.orchestrator_run_id, "approved-graph.json");
  let approvedGraphBytes;
  let graph;
  try {
    approvedGraphBytes = fs.readFileSync(approvedGraphFile, "utf8");
    graph = JSON.parse(approvedGraphBytes);
  } catch {
    throw new Error(`approved graph artifact is missing or malformed at ${approvedGraphFile}`);
  }
  if (graphHashPure(graph) !== metadata.orchestrator_graph_hash) throw new Error("approved graph bytes do not hash to the orchestrated-child graph hash");
  if (canonicalGraphBytes(graph) !== approvedGraphBytes) throw new Error("approved graph artifact is not canonical approved graph bytes");
  const graphNode = (graph.nodes ?? []).find((node) => node.id === metadata.orchestrator_node_id);
  if (!graphNode) throw new Error("approved graph lacks this orchestrated node");
  const canonicalArray = (value) => JSON.stringify([...(value ?? [])].sort());
  for (const [key, metadataKey] of [["file_hints", "orchestrator_file_hints"], ["exclusions", "orchestrator_exclusions"]]) {
    if (canonicalArray(graphNode[key]) !== canonicalArray(metadata[metadataKey])) throw new Error(`approved graph ${key} do not match orchestrated-child metadata`);
  }
  return { file_hints: graphNode.file_hints ?? [], exclusions: graphNode.exclusions ?? [], branch: journaledNode.branch, source: "authoritative-journal" };
}

function changedPathsFromGit() {
  const raw = gitStdout(["diff", "--name-only", "-z", "--no-renames", "--ignore-submodules=none", "origin/main...HEAD"], "changed-path extraction failed");
  return raw.split("\0").filter(Boolean);
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.metadata_file) throw new Error("requires --metadata-file <.soleur/orchestrated-child.json>");
  if (!args.from_git && !(args.fixture_paths_file && process.env.FEATURE_ORCHESTRATOR_SCOPE_FIXTURE === "1")) {
    throw new Error("requires --from-git for production verification; --fixture-paths-file is fixture-only and requires FEATURE_ORCHESTRATOR_SCOPE_FIXTURE=1");
  }
  const metadata = readMetadata(args.metadata_file);
  const headSha = gitStdout(["rev-parse", "HEAD"], "head-sha resolution failed").trim();
  if (!/^[a-f0-9]{40}$/.test(headSha)) throw new Error("head-sha resolution returned malformed output");
  const fixtureMode = process.env.FEATURE_ORCHESTRATOR_SCOPE_FIXTURE === "1";
  const observedBranch = fixtureMode ? metadata.orchestrator_branch : gitStdout(["branch", "--show-current"], "branch resolution failed").trim();
  if (!observedBranch) throw new Error("detached HEAD cannot satisfy orchestrated branch binding");
  if (observedBranch !== metadata.orchestrator_branch) throw new Error(`branch mismatch: metadata expects ${metadata.orchestrator_branch}, observed ${observedBranch}`);
  const remoteHead = fixtureMode ? headSha : gitStdout(["rev-parse", `origin/${observedBranch}`], "remote branch head resolution failed").trim();
  if (remoteHead !== headSha) throw new Error(`remote branch head mismatch: origin/${observedBranch} is ${remoteHead}, local HEAD is ${headSha}`);
  const changedPaths = args.from_git
    ? changedPathsFromGit()
    : fs.readFileSync(args.fixture_paths_file, "utf8").split("\n").map((line) => line.trim()).filter(Boolean);
  if (changedPaths.length === 0) throw new Error("changed-path extraction produced an empty list; treat helper failure or an empty evidence file as fail-closed, not as a vacuous scope pass");
  const authoritative = authoritativeScope(metadata);
  const node = { file_hints: authoritative.file_hints, exclusions: authoritative.exclusions };
  const result = verifyScopeContainment(changedPaths, node);
  const payload = {
    ok: result.ok,
    schema_version: 1,
    kind: "orchestrated-scope-verification",
    run_id: metadata.orchestrator_run_id,
    node_id: metadata.orchestrator_node_id,
    graph_hash: metadata.orchestrator_graph_hash,
    dispatch_id: metadata.orchestrator_dispatch_id,
    envelope_sha256: metadata.orchestrator_envelope_sha256,
    branch: metadata.orchestrator_branch,
    observed_branch: observedBranch,
    remote_head_sha: remoteHead,
    head_sha: headSha,
    verified_at: new Date().toISOString(),
    violations: result.violations,
    changed_paths: changedPaths,
    scope_source: authoritative.source
  };
  const serialized = `${JSON.stringify(payload)}\n`;
  if (args.out) {
    const outDir = args.out.split("/").slice(0, -1).join("/") || ".";
    fs.mkdirSync(outDir, { recursive: true });
    const tmp = `${args.out}.${process.pid}.tmp`;
    fs.writeFileSync(tmp, serialized);
    fs.renameSync(tmp, args.out);
  }
  process.stdout.write(serialized);
  if (!result.ok) process.exit(1);
}

try {
  main();
} catch (error) {
  process.stderr.write(`${error.stack || error.message}\n`);
  process.exit(2);
}
