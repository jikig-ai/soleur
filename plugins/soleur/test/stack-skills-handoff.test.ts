import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

// ---------------------------------------------------------------------------
// The built-in stack-skill hand-off: plan Phase 1.5 detects a stack and writes
// a `## Stack Skills` section; work loads it and passes it to any subagent it
// spawns. The section heading is a vocabulary shared by four files and the
// skill names in the detection table must exist, so both are pinned here.
// Anchors are line-start syntax a prose comment cannot produce.
// ---------------------------------------------------------------------------

const PLUGIN_ROOT = resolve(import.meta.dir, "..");
const read = (p: string) => readFileSync(resolve(PLUGIN_ROOT, p), "utf8");

const DISCOVERY = read("skills/plan/references/plan-community-discovery.md");
const PLAN = read("skills/plan/SKILL.md");
const WORK = read("skills/work/SKILL.md");
const FANOUT = read("skills/work/references/work-subagent-fanout.md");
const TEMPLATES = read("skills/plan/references/plan-issue-templates.md");
const TS_SKILL = read("skills/typescript-node/SKILL.md");
const TS_AGENT = read("agents/engineering/review/typescript-reviewer.md");

function section(src: string, heading: string): string {
  const at = src.indexOf(`\n${heading}\n`);
  const start = at === -1 ? -1 : at + 1;
  expect(start, `heading present: ${heading}`).toBeGreaterThanOrEqual(0);
  const next = src.indexOf("\n## ", start + heading.length);
  return next === -1 ? src.slice(start) : src.slice(start, next);
}

describe("built-in stack-skill hand-off", () => {
  test("plan's discovery reference carries an always-run stack-skills step before the community check", () => {
    const builtIn = DISCOVERY.indexOf("\n## Built-in stack skills (always runs)\n");
    const community = DISCOVERY.indexOf("\n## Community discovery (conditional)\n");
    expect(builtIn).toBeGreaterThanOrEqual(0);
    expect(community).toBeGreaterThan(builtIn);
    // The community skip condition is scoped to the community steps only.
    expect(DISCOVERY).toMatch(/^\*\*Skip condition \(community steps 1–4 only\):\*\*/m);
  });

  test("every skill in the Step 0 signature table exists, and typescript-node is one of them", () => {
    const step0 = section(DISCOVERY, "## Built-in stack skills (always runs)");
    const skills = [...step0.matchAll(/^\|[^\n]*\|\s*`soleur:([a-z0-9-]+)`\s*\|\s*$/gm)].map((m) => m[1]);
    expect(skills.length, "Step 0 table has at least one row").toBeGreaterThanOrEqual(1);
    expect(skills).toContain("typescript-node");
    const tsRow = step0.split("\n").find((l) => l.includes("`soleur:typescript-node`"))!;
    expect(tsRow).toContain("tsconfig.json");
    expect(tsRow).toContain('"typescript":');
    for (const name of skills) {
      expect(existsSync(resolve(PLUGIN_ROOT, `skills/${name}/SKILL.md`)), `skill ${name} exists`).toBe(true);
    }
  });

  test("the pinned section format is a `## Stack Skills` heading with `- soleur:<name>` bullets", () => {
    expect(DISCOVERY).toMatch(/^ {3}## Stack Skills\n\n {3}- soleur:typescript-node$/m);
    expect(TEMPLATES).toMatch(/^\*\*`## Stack Skills` \(all detail levels, when present\)\.\*\*/m);
  });

  test("plan §1.5 can no longer skip the stack-skills step", () => {
    const line = PLAN.split("\n").find((l) => l.includes("plan-community-discovery.md` now**"));
    expect(line, "plan §1.5 read-now line").toBeDefined();
    expect(line!).toContain("its stack-skills step always runs");
    expect(line!).not.toContain("Skip if no uncovered stacks detected");
  });

  test("work loads the plan's `## Stack Skills` and passes them to fan-out subagents", () => {
    expect(WORK).toMatch(/^ {3}- Review any references or links provided in the plan; load its `## Stack Skills`$/m);
    expect(FANOUT).toMatch(/^STACK SKILLS:\n\[The plan's ## Stack Skills bullets/m);
  });

  test("review block 14 runs the path map over the changed-file list and fails toward review", () => {
    const REVIEW = read("skills/review/SKILL.md");
    const line = REVIEW.split("\n").find((l) => l.startsWith("**If the diff touches TypeScript**"));
    expect(line, "block 14 heading line").toBeDefined();
    expect(line!).toContain('REVIEW_TMP="$(git rev-parse --git-dir)"');
    expect(line!).toContain('skills/review/scripts/fix-round-seats.sh" --files "$(cat "$REVIEW_TMP/review-changed.txt")"');
    expect(line!).toContain("a non-zero exit, or a missing or empty `review-changed.txt`");
    expect(REVIEW).toMatch(/^14\. Task soleur:engineering:review:typescript-reviewer\(PR content\)/m);
  });

  test("the skill's formatter contract section exists once with every role label", () => {
    expect(TS_SKILL.match(/^## Formatter and linter defaults$/gm)?.length).toBe(1);
    const fmt = section(TS_SKILL, "## Formatter and linter defaults");
    for (const role of ["install", "config files", "format-check", "format-write", "lint", "typecheck", "ci"]) {
      expect(fmt, `role row: ${role}`).toMatch(new RegExp(`^\\| ${role} \\|`, "m"));
    }
  });

  test("the reviewer is registered for the typescript stack and grades against the skill's checklist", () => {
    expect(TS_AGENT).toMatch(/^stack: typescript$/m);
    expect(TS_SKILL).toMatch(/^## Review checklist$/m);
    expect(TS_AGENT).toMatch(/^## 3\. Check against the skill's review checklist$/m);
  });
});
