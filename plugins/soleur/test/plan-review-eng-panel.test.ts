import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "fs";
import { resolve } from "path";
import {
  computeEngPanel,
  ENG_PANEL_KEYS,
  parseStackProbe,
} from "../skills/plan-review/lib/eng-panel.mjs";

// ---------------------------------------------------------------------------
// Stack-gated plan-review engineering panel.
//
// computeEngPanel maps detect-stack.sh's signals to the engineering reviewers:
// Rails → DHH + Kieran, TypeScript → typescript-reviewer, neither →
// architecture-strategist (CTO ruling: the correctness seat for other stacks),
// always code-simplicity. parseStackProbe reads the script's stdout as the
// Workflow port's detect agent relays it. Both are duplicated into the Workflow
// script (the runtime cannot import); the parity block pins the copy that runs
// to the copy tested here.
// ---------------------------------------------------------------------------

const PLUGIN_ROOT = resolve(import.meta.dir, "..");
const WORKFLOW = resolve(PLUGIN_ROOT, "skills/plan-review/workflows/plan-review.workflow.js");
const LIB = resolve(PLUGIN_ROOT, "skills/plan-review/lib/eng-panel.mjs");
const SKILL = resolve(PLUGIN_ROOT, "skills/plan-review/SKILL.md");
const REVIEW_SKILL = resolve(PLUGIN_ROOT, "skills/review/SKILL.md");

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

  test("every key it can return is a known key", () => {
    for (const s of [{}, { rails: true }, { typescript: true }, { rails: true, typescript: true }]) {
      for (const k of computeEngPanel(s)) expect(ENG_PANEL_KEYS).toContain(k);
    }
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

  test("returns null when a required line is missing or the run failed", () => {
    expect(parseStackProbe("")).toBeNull();
    expect(parseStackProbe(undefined)).toBeNull();
    expect(parseStackProbe("ERROR: detect-stack.sh not found")).toBeNull();
    expect(parseStackProbe("rails=yes\nsource=plan\n")).toBeNull();
    expect(parseStackProbe("rails=maybe\ntypescript=no\n")).toBeNull();
  });

  test("source defaults to 'unknown' when the line is absent", () => {
    expect(parseStackProbe("rails=no\ntypescript=no\n")).toEqual({ rails: false, typescript: false, source: "unknown" });
  });
});

describe("plan-review workflow keeps the stack-gated panel (drift guard)", () => {
  const src = readFileSync(WORKFLOW, "utf-8");
  const libSrc = readFileSync(LIB, "utf-8");

  // Extract the three duplicated pieces and normalize away comments, `export`
  // and whitespace, so the comparison sees only the logic.
  const extractLogic = (source: string): string => {
    const keys = source.match(/ENG_PANEL_KEYS\s*=\s*\[[^\]]*\]/);
    const parse = source.match(/function parseStackProbe\(text\)\s*\{[\s\S]*?\n\}/);
    const panel = source.match(/function computeEngPanel\(signals\)\s*\{[\s\S]*?\n\}/);
    if (!keys || !parse || !panel) return "";
    const norm = (s: string) =>
      s
        .replace(/\/\/[^\n]*\n/g, "\n")
        .replace(/\s+/g, " ")
        .trim();
    return [keys[0], parse[0], panel[0]].map(norm).join(" || ");
  };

  test("workflow copy is identical to the lib copy", () => {
    const w = extractLogic(src);
    const l = extractLogic(libSrc);
    expect(w).not.toBe("");
    expect(l).not.toBe("");
    expect(w).toBe(l);
  });

  test("the workflow builds the panel from computeEngPanel, not a fixed baseline", () => {
    expect(src).not.toMatch(/^\s*const BASELINE_PANEL\s*=/m);
    expect(src).toMatch(/computeEngPanel\(stack\)/);
  });

  test("every panel key has a REVIEWERS entry with an agentType", () => {
    for (const key of ENG_PANEL_KEYS) {
      const entry = new RegExp(`^\\s*'?${key}'?:\\s*\\{\\s*\\n\\s*agentType:\\s*'soleur:[a-z:-]+'`, "m");
      expect(src, `REVIEWERS has no agentType for ${key}`).toMatch(entry);
    }
    expect(src).toContain("agentType: 'soleur:engineering:review:typescript-reviewer'");
  });

  test("every agentType the panel can name is an agent file in this plugin", () => {
    for (const id of [
      "soleur:engineering:review:dhh-rails-reviewer",
      "soleur:engineering:review:kieran-rails-reviewer",
      "soleur:engineering:review:typescript-reviewer",
      "soleur:engineering:review:architecture-strategist",
      "soleur:engineering:review:code-simplicity-reviewer",
    ]) {
      const file = resolve(PLUGIN_ROOT, "agents", ...id.replace(/^soleur:/, "").split(":")) + ".md";
      expect(existsSync(file), `${id} has no agent file at ${file}`).toBe(true);
    }
  });

  test("the detect step relays detect-stack.sh output and the report carries the stack", () => {
    expect(src).toMatch(/stackProbe:\s*\{\s*type:\s*'string'/);
    expect(src).toContain("scripts/detect-stack.sh");
    expect(src).toMatch(/^\s*stack,\s*$/m);
  });
});

describe("plan-review SKILL.md and review SKILL.md text", () => {
  const skill = readFileSync(SKILL, "utf-8");
  const review = readFileSync(REVIEW_SKILL, "utf-8");

  test("the fixed Rails panel line is gone", () => {
    expect(skill).not.toContain(
      "Have soleur:engineering:review:dhh-rails-reviewer soleur:engineering:review:kieran-rails-reviewer soleur:engineering:review:code-simplicity-reviewer review this plan in parallel.",
    );
    expect(skill).not.toMatch(/^description:.*spawns DHH, Kieran/m);
  });

  test("the stack-gated section runs detect-stack.sh", () => {
    expect(skill).toMatch(/^## Stack-gated engineering panel$/m);
    expect(skill).toMatch(/^\s*bash "\$\{CLAUDE_PLUGIN_ROOT\}\/scripts\/detect-stack\.sh" --plan /m);
  });

  test("review's Rails predicate and its pointer to detect-stack.sh sit together", () => {
    const at = review.indexOf("Gemfile AND config/routes.rb exist at repo root");
    expect(at).toBeGreaterThan(-1);
    const block = review.slice(at, at + 600);
    expect(block).toContain("scripts/detect-stack.sh");
  });
});
