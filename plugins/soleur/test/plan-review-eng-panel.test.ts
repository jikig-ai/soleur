import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "fs";
import { resolve } from "path";
import { computeEngPanel, parseStackProbe } from "../skills/plan-review/lib/eng-panel.mjs";

// ---------------------------------------------------------------------------
// Stack-gated plan-review engineering panel.
//
// computeEngPanel maps detect-stack.sh's signals to the engineering reviewers:
// Rails → DHH + Kieran, TypeScript → typescript-reviewer, neither →
// architecture-strategist (CTO ruling: the correctness seat for other stacks),
// always code-simplicity. parseStackProbe reads the script's stdout as the
// Workflow port's detect agent relays it. Both are duplicated into the Workflow
// script (the runtime cannot import); the parity block pins the copy that runs
// to the copy tested here, and the harness block RUNS the Workflow script under
// stubbed runtime globals to check which reviewers it actually spawns.
// ---------------------------------------------------------------------------

const PLUGIN_ROOT = resolve(import.meta.dir, "..");
const WORKFLOW = resolve(PLUGIN_ROOT, "skills/plan-review/workflows/plan-review.workflow.js");
const LIB = resolve(PLUGIN_ROOT, "skills/plan-review/lib/eng-panel.mjs");
const SKILL = resolve(PLUGIN_ROOT, "skills/plan-review/SKILL.md");
const REVIEW_SKILL = resolve(PLUGIN_ROOT, "skills/review/SKILL.md");
const TS_AGENT = resolve(PLUGIN_ROOT, "agents/engineering/review/typescript-reviewer.md");

const ID = {
  dhh: "soleur:engineering:review:dhh-rails-reviewer",
  kieran: "soleur:engineering:review:kieran-rails-reviewer",
  ts: "soleur:engineering:review:typescript-reviewer",
  arch: "soleur:engineering:review:architecture-strategist",
  simp: "soleur:engineering:review:code-simplicity-reviewer",
  flow: "soleur:product:spec-flow-analyzer",
};

describe("computeEngPanel", () => {
  test("Rails plan → DHH, Kieran, code-simplicity", () => {
    expect(computeEngPanel({ rails: true, typescript: false })).toEqual([
      "dhh-rails",
      "kieran-rails",
      "code-simplicity",
    ]);
  });

  test("TypeScript plan → typescript, code-simplicity", () => {
    expect(computeEngPanel({ rails: false, typescript: true })).toEqual(["typescript", "code-simplicity"]);
  });

  test("Rails + TypeScript → all three language seats, no architecture seat", () => {
    expect(computeEngPanel({ rails: true, typescript: true })).toEqual([
      "dhh-rails",
      "kieran-rails",
      "typescript",
      "code-simplicity",
    ]);
  });

  test("neither (Python, Go, shell, docs) → architecture, code-simplicity", () => {
    expect(computeEngPanel({ rails: false, typescript: false })).toEqual(["architecture", "code-simplicity"]);
    expect(computeEngPanel(undefined)).toEqual(["architecture", "code-simplicity"]);
  });
});

describe("parseStackProbe", () => {
  const OUT = "rails=yes\ntypescript=no\nsource=plan\n";

  test("reads the script's own output", () => {
    expect(parseStackProbe(OUT)).toEqual({ rails: true, typescript: false, source: "plan" });
  });

  test("tolerates a code fence, blank lines and surrounding prose from the relaying agent", () => {
    const fenced = "Here is the output:\n" + "`".repeat(3) + "\nrails=no\n\ntypescript=yes\nsource=repo-root\n" + "`".repeat(3) + "\n";
    expect(parseStackProbe(fenced)).toEqual({ rails: false, typescript: true, source: "repo-root" });
    expect(parseStackProbe(OUT + "\n\n")).toEqual({ rails: true, typescript: false, source: "plan" });
  });

  test("tolerates CRLF line ends and indentation", () => {
    expect(parseStackProbe("rails=yes\r\ntypescript=yes\r\nsource=plan\r\n")).toEqual({
      rails: true,
      typescript: true,
      source: "plan",
    });
    expect(parseStackProbe("  rails=no\n\ttypescript=yes\n  source=plan\n")).toEqual({
      rails: false,
      typescript: true,
      source: "plan",
    });
  });

  test("the first line for a key wins", () => {
    expect(parseStackProbe("rails=no\ntypescript=no\nrails=yes\n")).toEqual({
      rails: false,
      typescript: false,
      source: "unknown",
    });
  });

  test("a key must start its line", () => {
    expect(parseStackProbe("xrails=yes\ntypescript=no\n")).toBeNull();
  });

  test("returns null when the run failed", () => {
    expect(parseStackProbe("")).toBeNull();
    expect(parseStackProbe(undefined)).toBeNull();
    expect(parseStackProbe("ERROR: detect-stack.sh not found")).toBeNull();
  });

  test("returns null when a value is missing or malformed", () => {
    expect(parseStackProbe("rails=yes\nsource=plan\n")).toBeNull();
    expect(parseStackProbe("rails=maybe\ntypescript=no\n")).toBeNull();
  });

  test("source is plan, repo-root or unknown, never another token", () => {
    expect(parseStackProbe("rails=no\ntypescript=no\n")?.source).toBe("unknown");
    expect(parseStackProbe("rails=no\ntypescript=no\nsource=failed\n")?.source).toBe("unknown");
  });
});

describe("plan-review workflow keeps the stack-gated panel (drift guard)", () => {
  const src = readFileSync(WORKFLOW, "utf-8");
  const libSrc = readFileSync(LIB, "utf-8");

  // Extract the two duplicated functions and normalize away comments, `export`
  // and whitespace, so the comparison sees only the logic.
  const extractLogic = (source: string): string => {
    const parse = source.match(/function parseStackProbe\(text\)\s*\{[\s\S]*?\n\}/);
    const panel = source.match(/function computeEngPanel\(signals\)\s*\{[\s\S]*?\n\}/);
    if (!parse) return "missing parseStackProbe";
    if (!panel) return "missing computeEngPanel";
    const norm = (s: string) =>
      s
        .replace(/\/\/[^\n]*\n/g, "\n")
        .replace(/\s+/g, " ")
        .trim();
    return [parse[0], panel[0]].map(norm).join(" || ");
  };

  test("workflow copy is identical to the lib copy", () => {
    const w = extractLogic(src);
    expect(w).not.toMatch(/^missing /);
    expect(w).toBe(extractLogic(libSrc));
  });
});

// ---------------------------------------------------------------------------
// Harness: run the Workflow script with stubbed runtime globals. The detect
// agent returns a canned stackProbe; every reviewer spawn is recorded.
// ---------------------------------------------------------------------------
interface Spawn {
  label: string;
  agentType?: string;
  prompt: string;
  schema?: { required?: string[] };
}

async function runWorkflow(opts: { probe: string; threshold?: boolean; args?: unknown }) {
  const src = readFileSync(WORKFLOW, "utf-8").replace(/^export const meta/m, "const meta");
  const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
  const fn = new AsyncFunction("args", "agent", "parallel", "phase", "log", "budget", src);
  const spawns: Spawn[] = [];
  const logs: string[] = [];
  const agent = async (prompt: string, o: Spawn) => {
    spawns.push({ label: o.label, agentType: o.agentType, prompt, schema: o.schema });
    if (o.label === "detect-threshold") {
      return {
        thresholdDeclared: !!opts.threshold,
        stackProbe: opts.probe,
        uiSurfaceHit: false,
        productSignal: false,
        marketingSignal: false,
        uxSignal: false,
        devexSignal: false,
      };
    }
    if (o.label === "consolidate") return { decisions: [], summary: "s" };
    return { verdict: "approve", findings: [] };
  };
  const parallel = async (fns: Array<() => Promise<unknown>>) => Promise.all(fns.map((f) => f()));
  const budget = { total: 0, remaining: () => 1e9, spent: () => 0 };
  const args = opts.args === undefined ? { plan: "kb/plan.md", pluginRoot: "/opt/soleur" } : opts.args;
  const report = await fn(args, agent, parallel, () => {}, (m: string) => logs.push(m), budget);
  const detect = spawns.find((s) => s.label === "detect-threshold")!;
  const reviewers = spawns.filter((s) => s.label.startsWith("review:")).map((s) => s.agentType);
  return { report, detect, reviewers, logs };
}

const probe = (rails: string, ts: string, source = "plan") => `rails=${rails}\ntypescript=${ts}\nsource=${source}\n`;

describe("plan-review workflow, run under a stub runtime", () => {
  test("Rails plan spawns DHH, Kieran and code-simplicity", async () => {
    const r = await runWorkflow({ probe: probe("yes", "no") });
    expect(r.reviewers).toEqual([ID.dhh, ID.kieran, ID.simp]);
    expect(r.report.stack).toEqual({ rails: true, typescript: false, source: "plan" });
    expect(r.report.panel.simplification).toEqual(["dhh-rails", "code-simplicity"]);
    expect(r.report.panel.correctness).toEqual(["kieran-rails"]);
  });

  test("TypeScript plan spawns typescript-reviewer on the correctness axis", async () => {
    const r = await runWorkflow({ probe: probe("no", "yes") });
    expect(r.reviewers).toEqual([ID.ts, ID.simp]);
    expect(r.report.panel.correctness).toEqual(["typescript"]);
  });

  test("a plan that is neither spawns architecture-strategist", async () => {
    const r = await runWorkflow({ probe: probe("no", "no") });
    expect(r.reviewers).toEqual([ID.arch, ID.simp]);
  });

  test("unusable probe → architecture + code-simplicity, source=failed, a warning", async () => {
    const r = await runWorkflow({ probe: "ERROR: detect-stack.sh: No such file" });
    expect(r.reviewers).toEqual([ID.arch, ID.simp]);
    expect(r.report.stack.source).toBe("failed");
    expect(r.logs.some((l) => l.startsWith("⚠ detect-stack.sh output unusable"))).toBe(true);
  });

  test("a probe answered from the repository root is flagged", async () => {
    const r = await runWorkflow({ probe: probe("yes", "no", "repo-root") });
    expect(r.reviewers).toEqual([ID.dhh, ID.kieran, ID.simp]);
    expect(r.logs.some((l) => l.startsWith("⚠ detect-stack.sh could not read the plan"))).toBe(true);
  });

  test("threshold adds architecture + spec-flow, each once", async () => {
    const rails = await runWorkflow({ probe: probe("yes", "no"), threshold: true });
    expect(rails.reviewers).toEqual([ID.dhh, ID.kieran, ID.simp, ID.arch, ID.flow]);
    const neither = await runWorkflow({ probe: probe("no", "no"), threshold: true });
    expect(neither.reviewers).toEqual([ID.arch, ID.simp, ID.flow]);
  });

  test("the detect step runs the plugin's script on the plan and must return stackProbe", async () => {
    const r = await runWorkflow({ probe: probe("no", "no") });
    expect(r.detect.prompt).toContain('bash "/opt/soleur/scripts/detect-stack.sh" --plan "kb/plan.md"');
    expect(r.detect.schema?.required).toContain("stackProbe");
  });

  test("without an absolute pluginRoot nothing is run and the stack falls back", async () => {
    for (const args of [
      { plan: "kb/plan.md" },
      { plan: "kb/plan.md", pluginRoot: "plugins/soleur" },
      { plan: "kb/plan.md", pluginRoot: "${CLAUDE_PLUGIN_ROOT}" },
      "kb/plan.md",
    ]) {
      const r = await runWorkflow({ probe: "ERROR: no absolute pluginRoot was passed", args });
      expect(r.detect.prompt).not.toContain("detect-stack.sh");
      expect(r.detect.prompt).toContain("ERROR: no absolute pluginRoot was passed");
      expect(r.reviewers).toEqual([ID.arch, ID.simp]);
    }
  });

  test("every agentType the workflow spawns is an agent file in this plugin", async () => {
    const seen = new Set<string>();
    for (const [rails, ts] of [
      ["yes", "no"],
      ["no", "yes"],
      ["no", "no"],
      ["yes", "yes"],
    ]) {
      for (const r of [await runWorkflow({ probe: probe(rails, ts) }), await runWorkflow({ probe: probe(rails, ts), threshold: true })]) {
        for (const id of r.reviewers) seen.add(id!);
      }
    }
    expect(seen.size).toBe(6);
    for (const id of seen) {
      const file = resolve(PLUGIN_ROOT, "agents", ...id.replace(/^soleur:/, "").split(":")) + ".md";
      expect(existsSync(file), `${id} has no agent file at ${file}`).toBe(true);
    }
  });
});

describe("plan-review SKILL.md, review SKILL.md and the typescript-reviewer text", () => {
  // HTML comments are removed first so a commented-out line cannot satisfy a pin.
  // Repeated to a fixed point, then an unterminated `<!--` drops the rest of the file.
  const strip = (s: string) => {
    let prev: string;
    do {
      prev = s;
      s = s.replace(/<!--[\s\S]*?-->/g, "");
    } while (s !== prev);
    return s.replace(/<!--[\s\S]*$/, "");
  };
  const skill = strip(readFileSync(SKILL, "utf-8"));
  const review = strip(readFileSync(REVIEW_SKILL, "utf-8"));

  test("no line names the old fixed Rails panel", () => {
    for (const line of skill.split("\n")) {
      const fixed = line.includes(ID.dhh) && line.includes(ID.kieran) && line.includes(ID.simp);
      expect(fixed, `fixed panel line: ${line}`).toBe(false);
    }
    expect(skill).not.toMatch(/^description:.*spawns DHH, Kieran/m);
  });

  test("the stack-gated section runs detect-stack.sh", () => {
    expect(skill).toMatch(/^## Stack-gated engineering panel$/m);
    expect(skill).toMatch(/^\s*bash "\$\{CLAUDE_PLUGIN_ROOT\}\/scripts\/detect-stack\.sh" --plan /m);
  });

  test("the mapping table has one row per signal", () => {
    const rows: Array<[string, string[]]> = [
      ["`rails=yes`", [ID.dhh, ID.kieran]],
      ["`typescript=yes`", [ID.ts]],
      ["both `no`", [ID.arch]],
      ["always", [ID.simp]],
    ];
    for (const [signal, ids] of rows) {
      const row = skill.split("\n").find((l) => l.startsWith(`| ${signal}`));
      expect(row, `no table row for ${signal}`).toBeDefined();
      for (const id of ids) expect(row).toContain(id);
      for (const other of Object.values(ID)) if (!ids.includes(other)) expect(row).not.toContain(other);
    }
  });

  test("a failed script falls back to architecture + code-simplicity, not a model judgement", () => {
    const line = skill.split("\n").find((l) => l.includes("If the script cannot run"));
    expect(line).toBeDefined();
    expect(line).toContain(`spawn ${ID.arch} + ${ID.simp}`);
    expect(line).not.toMatch(/yourself, and say/);
  });

  test("the threshold paragraph adds architecture-strategist once and spec-flow", () => {
    const line = skill.split("\n").find((l) => l.startsWith("When the plan declares `Brand-survival threshold"));
    expect(line).toBeDefined();
    expect(line).toContain(`${ID.arch} (once, if not already in the panel)`);
    expect(line).toContain(ID.flow);
  });

  test("typescript-reviewer has a plan-review exception for reviewing without a diff", () => {
    const agent = readFileSync(TS_AGENT, "utf-8");
    expect(agent).toMatch(/^\*\*Exception — `plan-review`:\*\* there is no diff yet\./m);
  });

  test("review's Rails predicate and its pointer to detect-stack.sh sit together", () => {
    const at = review.indexOf("Gemfile AND config/routes.rb exist at repo root");
    expect(at).toBeGreaterThan(-1);
    const block = review.slice(at, at + 600);
    expect(block).toContain('detect-stack.sh"` prints `rails=yes` exactly when this check holds');
  });
});
