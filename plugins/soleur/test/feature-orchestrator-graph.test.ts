import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  CONTROLLED_RESOURCES,
  canonicalGraphBytes,
  classifyEvidence,
  classifyRun,
  graphHash,
  propagateStates,
  readyNodes,
  topologicalOrder,
  validateGraph,
  validatePolicy,
  verifyScopeContainment,
} from "../skills/feature-orchestrator/lib/feature-graph.mjs";

function node(id: string, extra: Record<string, unknown> = {}) {
  return {
    id,
    title: `Ship ${id}`,
    scope: `Implement ${id}`,
    exclusions: [],
    depends_on: [],
    file_hints: [`plugins/soleur/${id}.ts`],
    acceptance: [`${id} behaves correctly`],
    shared_resources: [],
    ...extra,
  };
}

function graph(nodes: unknown[], extra: Record<string, unknown> = {}) {
  return {
    schema_version: 1,
    origin: {
      design_path: "plugins/soleur/test/fixtures/feature-orchestrator/design.md",
      design_sha256: "175d5be0fedfc5eda4816b64eafc4607265eef1daae98755e5f4364f55a8ce2f",
      parent_issue: 12528,
    },
    nodes,
    ...extra,
  };
}

describe("feature graph schema validation", () => {
  test("accepts a valid DAG and canonicalizes byte-for-byte", () => {
    const g = graph([node("b", { depends_on: ["a"] }), node("a")]);
    expect(validateGraph(g)).toEqual({ ok: true, errors: [] });
    const reordered = graph([node("a"), node("b", { depends_on: ["a"] })]);
    expect(canonicalGraphBytes(g)).toBe(canonicalGraphBytes(reordered));
    expect(graphHash(g)).toMatch(/^[a-f0-9]{64}$/);
  });

  test("rejects malformed schema without throwing", () => {
    expect(validateGraph(null).ok).toBe(false);
    expect(validateGraph({ schema_version: 1, nodes: "x" }).ok).toBe(false);
    expect(validateGraph(graph([], { schema_version: 2 })).errors.map((e) => e.code)).toContain("schema-version");
    expect(validateGraph(graph([node("a"), node("a")])).errors.map((e) => e.code)).toContain("duplicate-node-id");
    expect(validateGraph(graph([node("a")], { origin: undefined })).errors.map((e) => e.code)).toContain("missing-origin");
    expect(validateGraph(graph([node("a")], { extra: true })).errors.map((e) => e.code)).toContain("unknown-field");
    expect(validateGraph(graph([node("a", { depends_on: ["missing"] })])).errors.map((e) => e.code)).toContain("unknown-dependency");
    expect(validateGraph(graph([node("a", { depends_on: ["a"] })])).errors.map((e) => e.code)).toContain("cycle");
    expect(validateGraph(graph([node("a", { depends_on: ["b"] }), node("b", { depends_on: ["a"] })])).errors.map((e) => e.code)).toContain("cycle");
  });

  test("rejects unsafe ids rather than normalizing them", () => {
    for (const id of ["A", "a b", "../x", "x;rm", "x$(y)", ".hidden", "x/child"]) {
      const result = validateGraph(graph([node(id)]));
      expect(result.ok).toBe(false);
      expect(result.errors.map((e) => e.code)).toContain("unsafe-node-id");
    }
  });

  test("rejects unknown controlled resource keys as a closed enum", () => {
    expect(CONTROLLED_RESOURCES.has("migration")).toBe(true);
    const result = validateGraph(graph([node("a", { shared_resources: ["not-a-controlled-key"] })]));
    expect(result.ok).toBe(false);
    expect(result.errors.map((e) => e.code)).toContain("unknown-controlled-resource");
  });
});

describe("feature graph policy validation", () => {
  test("cap violations are policy failures, not schema-validation failures", () => {
    const six = graph(Array.from({ length: 6 }, (_, i) => node(`f${i}`)));
    expect(validateGraph(six).ok).toBe(true);
    const result = validatePolicy(six, { maxFeatures: 5, concurrency: 2 });
    expect(result.ok).toBe(false);
    expect(result.errors.map((e) => e.code)).toContain("policy-max-features");
    const impossible = graph(Array.from({ length: 11 }, (_, i) => node(`f${i}`)));
    expect(validatePolicy(impossible, { maxFeatures: 10, concurrency: 2 }).errors.map((e) => e.code)).toContain("policy-hard-max-features");
    expect(validatePolicy(six, { maxFeatures: 5, concurrency: 4 }).errors.map((e) => e.code)).toContain("policy-hard-concurrency");
  });

  test("unordered file-hint overlap and shared controlled resources fail closed", () => {
    const overlap = graph([
      node("a", { file_hints: ["same/file.ts"] }),
      node("b", { file_hints: ["same/file.ts"] }),
    ]);
    expect(validatePolicy(overlap).errors.map((e) => e.code)).toContain("policy-overlap");
    const shared = graph([
      node("a", { shared_resources: ["migration"] }),
      node("b", { shared_resources: ["migration"] }),
    ]);
    expect(validatePolicy(shared).errors.map((e) => e.code)).toContain("policy-shared-resource");
  });

  test("an explicit dependency edge permits overlap because execution is ordered", () => {
    const ordered = graph([
      node("a", { file_hints: ["same/file.ts"], shared_resources: ["migration"] }),
      node("b", { file_hints: ["same/file.ts"], shared_resources: ["migration"], depends_on: ["a"] }),
    ]);
    expect(validatePolicy(ordered)).toEqual({ ok: true, errors: [] });
  });
});

describe("feature graph scheduling and state machine", () => {
  test("topological order is dependency-correct and deterministic", () => {
    const g = graph([node("z", { depends_on: ["a", "b"] }), node("b"), node("a")]);
    expect(topologicalOrder(g)).toEqual(["a", "b", "z"]);
  });

  test("ready nodes exclude blocked, active, failed, and terminal descendants", () => {
    const g = graph([
      node("a"),
      node("b", { depends_on: ["a"] }),
      node("c", { depends_on: ["b"] }),
      node("d"),
    ]);
    let states = { a: "complete", b: "pending", c: "pending", d: "active" };
    expect(readyNodes(g, states, { concurrency: 2 })).toEqual(["b"]);
    states = propagateStates(g, { a: "failed-permanent", b: "pending", c: "pending", d: "pending" });
    expect(states.b).toBe("skipped-blocked");
    expect(states.c).toBe("skipped-blocked");
    expect(readyNodes(g, states, { concurrency: 2 })).toEqual(["d"]);
  });

  test("permanent failure propagation is recursive independent of graph node order", () => {
    const unordered = graph([
      node("c", { depends_on: ["b"] }),
      node("b", { depends_on: ["a"] }),
      node("a"),
    ]);
    const states = propagateStates(unordered, { a: "failed-permanent", b: "pending", c: "pending" });
    expect(states.b).toBe("skipped-blocked");
    expect(states.c).toBe("skipped-blocked");
  });

  test("stalled and unaccounted children still occupy scheduler slots", () => {
    const g = graph([node("a"), node("b"), node("c")]);
    for (const state of ["active", "offered", "stalled", "unaccounted", "paused-budget-capped"]) {
      expect(readyNodes(g, { a: state, b: "pending", c: "pending" }, { concurrency: 2 })).toHaveLength(1);
    }
  });

  test("failure propagation never silently rewrites an active descendant", () => {
    const g = graph([node("a"), node("b", { depends_on: ["a"] })]);
    const states = propagateStates(g, { a: "failed-permanent", b: "active" });
    expect(states.b).toBe("active");
  });

  test("unaccounted and budget-paused prerequisites block descendants", () => {
    const g = graph([node("a"), node("b", { depends_on: ["a"] })]);
    for (const state of ["unaccounted", "paused-budget-capped", "stalled"]) {
      expect(readyNodes(g, { a: state, b: "pending" }, { concurrency: 2 })).toEqual([]);
    }
  });
});

describe("evidence and terminal classification", () => {
  const base = {
    transportOk: true,
    prMerged: true,
    postmergeArtifact: { schema_version: 1, pr: 12, branch: "feat-a", merge_commit: "0123456789abcdef0123456789abcdef01234567", status: "pass", ci_on_main: "pass", production_health: "skipped", live_verification: "skipped", verified_at: "2026-11-28T00:00:00Z", blocking_failures: [], changed_paths: ["src/a.ts"] },
    receipt: { schema_version: 1, terminal_state: "complete", run_id: "run", node_id: "a", branch: "feat-a", pr: 12, merge_sha: "0123456789abcdef0123456789abcdef01234567", finished_at: "2026-11-28T00:00:00Z" },
    expected: { run_id: "run", node_id: "a", branch: "feat-a", pr: 12 },
    deadlineExceeded: false,
  };

  test("distinguishes success, transport failure, negative state, malformed, missing, and timeout", () => {
    expect(classifyEvidence(base).class).toBe("success");
    expect(classifyEvidence({ ...base, transportOk: false }).class).toBe("transport-failure");
    expect(classifyEvidence({ ...base, prMerged: false }).class).toBe("negative-state");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, status: "fail" } }).class).toBe("uncorroborated-negative-testimony");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, live_verification: "unverified" } }).class).toBe("uncorroborated-negative-testimony");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, production_health: "cant-run" } }).class).toBe("uncorroborated-negative-testimony");
    for (const negative of ["failed", "cant-run", "unverified"] as const) {
      expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, ci_on_main: negative } }).class).toBe("uncorroborated-negative-testimony");
      for (const component of ["production_health", "live_verification"] as const) {
        expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, [component]: negative } }).class).toBe("uncorroborated-negative-testimony");
      }
    }
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, ci_on_main: "failed", production_health: "failed" } }).class).toBe("uncorroborated-negative-testimony");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, blocking_failures: ["production health probe failed"] } }).class).toBe("uncorroborated-negative-testimony");
    expect(classifyEvidence({ ...base, prMerged: null }).class).toBe("missing-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, production_health: "pass", live_verification: "pass" } }).class).toBe("success");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, ci_on_main: "skipped" } }).class).toBe("uncorroborated-negative-testimony");
    expect(classifyEvidence({ ...base, postmergeArtifact: "bad" }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, receipt: { ...base.receipt, schema_version: 2 } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, receipt: { ...base.receipt, pr: 13 } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, receipt: { ...base.receipt, merge_sha: undefined } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { schema_version: 1, status: "pass" } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, changed_paths: undefined } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, verified_at: "not-a-timestamp" } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, blocking_failures: [""] } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, blocking_failures: [1] } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { ...base.postmergeArtifact, unexpected_claim: true } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: null }).class).toBe("missing-evidence");
    expect(classifyEvidence({ ...base, receipt: null }).class).toBe("missing-evidence");
    expect(classifyEvidence({ ...base, deadlineExceeded: true }).class).toBe("success");
    expect(classifyEvidence({ ...base, receipt: { ...base.receipt, node_id: "wrong" } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { schema_version: 1, status: "pass", branch: "wrong", pr: 12 } }).class).toBe("malformed-evidence");
    expect(classifyEvidence({ ...base, postmergeArtifact: { schema_version: 1, status: "pass", branch: "feat-a", pr: 13 } }).class).toBe("malformed-evidence");
  });

  test("verified_at is bounded by the independently observed merge timestamp", () => {
    const mergedAt = "2026-11-28T00:00:00Z";
    const input = { ...base, expected: { ...base.expected, merged_at: mergedAt } };
    expect(classifyEvidence(input).class).toBe("success");
    expect(classifyEvidence({ ...input, postmergeArtifact: { ...base.postmergeArtifact, verified_at: "2026-11-28T00:00:01Z" } }).class).toBe("success");
    expect(classifyEvidence({ ...input, postmergeArtifact: { ...base.postmergeArtifact, verified_at: "2026-11-27T23:59:59Z" } }).class).toBe("malformed-evidence");
  });

  test("run classification never reports success when evidence is missing", () => {
    const g = graph([node("a"), node("b")]);
    expect(classifyRun(g, { a: "complete", b: "complete" }, { a: "success", b: "success" }).status).toBe("success");
    expect(classifyRun(g, { a: "complete", b: "complete" }, { a: "success", b: "missing-evidence" }).status).not.toBe("success");
    expect(classifyRun(g, { a: "complete", b: "active" }, { a: "success" }).status).toBe("in-progress");
    expect(classifyRun(g, { a: "failed-permanent", b: "skipped-blocked" }, {}).status).toBe("failed");
    expect(classifyRun(g, { a: "complete", b: "failed-permanent" }, { a: "success" }).status).toBe("partial-failure");
    expect(classifyRun(g, { a: "stopped", b: "complete" }, { b: "success" }).status).toBe("stopped");
  });
});

describe("scope containment", () => {
  test("verifies merged diff paths against declared scope and exclusions", () => {
    const child = node("a", {
      file_hints: ["plugins/soleur/skills/x/", "plugins/soleur/test/x.test.ts"],
      exclusions: ["plugins/soleur/skills/x/generated/"],
    });
    expect(verifyScopeContainment(["plugins/soleur/skills/x/SKILL.md", "plugins/soleur/test/x.test.ts"], child)).toEqual({ ok: true, violations: [] });
    const bad = verifyScopeContainment(["plugins/soleur/skills/other/SKILL.md", "plugins/soleur/skills/x/generated/out.txt"], child);
    expect(bad.ok).toBe(false);
    expect(bad.violations).toContain("plugins/soleur/skills/other/SKILL.md");
    expect(bad.violations).toContain("plugins/soleur/skills/x/generated/out.txt");
  });
});


describe("one-shot and postmerge integration contract", () => {
  const pluginRoot = resolve(import.meta.dir, "..");
  test("one-shot accepts exact orchestrated-child metadata and receipt duties", () => {
    const raw = readFileSync(resolve(pluginRoot, "skills/one-shot/SKILL.md"), "utf8");
    for (const token of [
      "--orchestrated-child",
      "--orchestrator-run-id",
      "--orchestrator-node-id",
      "--orchestrator-dispatch-id",
      "--orchestrator-graph-hash",
      "--orchestrator-branch",
      "--orchestrator-receipt-path",
      "--orchestrator-postmerge-path",
      "--orchestrator-issue",
      "--orchestrator-approved-sibling-set",
      "--metadata-file .soleur/orchestrated-child.json --from-git",
      "terminal_state",
    ]) expect(raw).toContain(token);
    expect(raw).toContain("In orchestrated-child mode the branch is exactly `--orchestrator-branch`");
    expect(raw).toContain("intentional sibling only when it carries the same orchestrator run id and graph hash");
    expect(raw).toContain("Never disable or broaden the ordinary collision gate");
  });

  test("postmerge owns a machine-readable verification artifact surface", () => {
    const raw = readFileSync(resolve(pluginRoot, "skills/postmerge/SKILL.md"), "utf8");
    expect(raw).toContain("Machine-readable verification artifact");
    expect(raw).toContain('"schema_version": 1');
    expect(raw).toContain('"status": "pass"');
    expect(raw).toContain("orchestrator_postmerge_path");
    expect(raw).toContain('"changed_paths"');
    expect(raw).toContain("For an orchestrated child this artifact is part of the parent merge gate");
  });

  test("feature-orchestrator remains internal and unrouted in v1", () => {
    const raw = readFileSync(resolve(pluginRoot, "skills/feature-orchestrator/SKILL.md"), "utf8");
    expect(raw).toContain("internal, unrouted composition layer");
    expect(raw).toContain("does not invoke a child skill");
    expect(raw).toContain("No `soleur:go` routing");
    expect(raw).toContain("No live fan-out is executed by the implementation PR");
  });
});
