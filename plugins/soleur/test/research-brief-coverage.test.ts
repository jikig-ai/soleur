// Research-brief contract guard (issue: research agents get word-count targets).
//
// A research brief composed by plan / work / deepen-plan must list the questions its
// output has to answer, set no length target, and ask for a coverage report that the
// spawning skill checks before accepting the output. This suite pins:
//
//   1. the linter (`lintBrief`) against must-RED / must-PASS fixtures;
//   2. every carrier an agent copies a brief from — the reference template, the
//      deepen-plan §4 template, the work fan-out Step B2 block, and the deepen-plan
//      workflow's RENDERED `researchPrompt()` (evaluated, not grepped);
//   3. the check clauses and their placement in plan / work / deepen-plan / fan-out;
//   4. the workflow schemas (the two optional fields are declared and not required)
//      and `mergePrompt()` carrying open questions into the plan.
//
// Guard Contract + mutation matrix:
// knowledge-base/project/plans/2026-11-26-fix-research-briefs-coverage-goals-not-word-counts-plan.md

import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync, existsSync } from "node:fs";
import { resolve } from "node:path";
import { lintBrief } from "../skills/plan/lib/research-brief-lint.mjs";

const REPO_ROOT = resolve(import.meta.dir, "../../..");
const read = (rel: string) => readFileSync(resolve(REPO_ROOT, rel), "utf8");

const REFERENCE = "plugins/soleur/skills/plan/references/research-brief-coverage.md";
const PLAN_SKILL = "plugins/soleur/skills/plan/SKILL.md";
const WORK_SKILL = "plugins/soleur/skills/work/SKILL.md";
const DEEPEN_SKILL = "plugins/soleur/skills/deepen-plan/SKILL.md";
const FANOUT = "plugins/soleur/skills/work/references/work-subagent-fanout.md";
const WORKFLOW = "plugins/soleur/skills/deepen-plan/workflows/deepen-plan.workflow.js";

const SECTION_TITLE = "Research Briefs: Coverage Questions, Not Word Counts";

// Body of the section that starts at the line equal to `heading`, up to the next
// heading of level 1-3. Returns "" when the heading is absent (callers assert first).
function sectionBody(text: string, heading: string): string {
  const lines = text.split(/\r?\n/);
  const start = lines.findIndex((l) => l === heading);
  if (start < 0) return "";
  const out: string[] = [];
  for (const line of lines.slice(start + 1)) {
    if (/^#{1,3} /.test(line)) break;
    out.push(line);
  }
  return out.join("\n");
}

// First fenced block (``` or ~~~, any info string) inside `body`.
function firstFence(body: string): string {
  const lines = body.split(/\r?\n/);
  const open = lines.findIndex((l) => /^\s*(```|~~~)/.test(l));
  if (open < 0) return "";
  const marker = lines[open].trim().slice(0, 3);
  const out: string[] = [];
  for (const line of lines.slice(open + 1)) {
    if (line.trim().startsWith(marker)) return out.join("\n");
    out.push(line);
  }
  return "";
}

// --------------------------------------------------------------------------
// 1. The linter
// --------------------------------------------------------------------------

const brief = (extra: string, questions = ["Which retry budget applies?", "Who owns the cache?"]) =>
  [
    "RESEARCH GOAL: decide the retry policy",
    "COVERAGE QUESTIONS (answer every one):",
    ...questions.map((q, i) => `${i + 1}. ${q}`),
    `OUTPUT: inline. ${extra}`,
    'BEFORE YOU FINISH: end with a "## Coverage" section.',
  ].join("\n");

const MUST_RED_INSTRUCTIONS = [
  "Write 1,500–3,500 words per document.",
  "Do not exceed 2,000 words.",
  "Use no fewer than 1,500 words.",
  "Produce a 2,000-word report.",
  "Aim for about 2k words.",
  "Keep it to two pages.",
  "Write 1,500–3,500\nwords per document.",
  "Keep it short.",
  "TL;DR only.",
  "Max 500 tokens.",
];

const MUST_PASS_INSTRUCTIONS = [
  "No length target: as long as the answers need, no longer.",
  "Return the top 5 risks.",
];

const MUST_PASS_QUESTIONS = [
  "Which files exceed 500 lines?",
  "Does X truncate at 280 characters?",
  "What token budget does merge reserve?",
];

describe("lintBrief — fixtures", () => {
  test("a compliant brief has questions, no length target, asks for coverage", () => {
    const r = lintBrief(brief("No length target."));
    expect(r.questions).toEqual(["Which retry budget applies?", "Who owns the cache?"]);
    expect(r.lengthTargets).toEqual([]);
    expect(r.asksCoverageList).toBe(true);
    expect(r.problems).toEqual([]);
  });

  for (const s of MUST_RED_INSTRUCTIONS) {
    test(`must-RED instruction: ${JSON.stringify(s)}`, () => {
      const r = lintBrief(brief(s));
      expect(r.lengthTargets.length).toBeGreaterThan(0);
      expect(r.problems.some((p: string) => p.startsWith("length target"))).toBe(true);
    });
  }

  test("must-RED question line: a quantifier + count inside a numbered question", () => {
    const r = lintBrief(brief("", ["Which provider?", "Cover this in about 2,000 words."]));
    expect(r.lengthTargets.length).toBeGreaterThan(0);
  });

  for (const s of MUST_PASS_INSTRUCTIONS) {
    test(`must-PASS instruction: ${JSON.stringify(s)}`, () => {
      expect(lintBrief(brief(s)).problems).toEqual([]);
    });
  }

  test("must-PASS question lines that name sizes as subject matter", () => {
    const r = lintBrief(brief("", MUST_PASS_QUESTIONS));
    expect(r.questions.length).toBe(MUST_PASS_QUESTIONS.length);
    expect(r.problems).toEqual([]);
  });

  test("a range is reported whole", () => {
    const r = lintBrief(brief("Write 1,500–3,500 words per document."));
    expect(r.lengthTargets.some((t: string) => t.includes("1,500–3,500 words"))).toBe(true);
  });

  test("a brief with no COVERAGE QUESTIONS line is a problem", () => {
    const r = lintBrief("RESEARCH GOAL: x\nOUTPUT: inline. End with ## Coverage.");
    expect(r.questions).toEqual([]);
    expect(r.problems.some((p: string) => p.startsWith("no coverage questions"))).toBe(true);
  });

  test("a COVERAGE QUESTIONS line with no numbered questions is a problem", () => {
    const r = lintBrief("COVERAGE QUESTIONS:\nOUTPUT: inline. End with ## Coverage.");
    expect(r.questions).toEqual([]);
    expect(r.problems.some((p: string) => p.startsWith("no coverage questions"))).toBe(true);
  });

  test("a brief that asks for no coverage report is a problem", () => {
    const r = lintBrief("COVERAGE QUESTIONS:\n1. Which?\nOUTPUT: inline.");
    expect(r.asksCoverageList).toBe(false);
    expect(r.problems.some((p: string) => p.startsWith("no coverage report"))).toBe(true);
  });

  test("an indented continuation line belongs to the previous question", () => {
    const r = lintBrief("COVERAGE QUESTIONS:\n1. Which retry budget\n   applies to the merge stage?\nEnd with ## Coverage.");
    expect(r.questions).toEqual(["Which retry budget applies to the merge stage?"]);
  });

  test("non-vacuity: every must-RED fixture was exercised", () => {
    const flagged = MUST_RED_INSTRUCTIONS.filter((s) => lintBrief(brief(s)).lengthTargets.length > 0);
    expect(flagged.length).toBe(MUST_RED_INSTRUCTIONS.length);
  });
});

// --------------------------------------------------------------------------
// 2. The reference contract
// --------------------------------------------------------------------------

describe("reference — research-brief-coverage.md", () => {
  const ref = read(REFERENCE);
  const template = firstFence(sectionBody(ref, "## Brief template"));

  test("the brief template block is present and non-empty", () => {
    expect(template.length).toBeGreaterThan(0);
  });

  test("the brief template passes the linter", () => {
    const r = lintBrief(template);
    expect(r.questions.length).toBeGreaterThanOrEqual(1);
    expect(r.lengthTargets).toEqual([]);
    expect(r.asksCoverageList).toBe(true);
    expect(r.problems).toEqual([]);
  });

  test("the labelled anti-example is caught by the linter", () => {
    const m = ref.match(/<!-- research-brief-anti-example:start -->([\s\S]*?)<!-- research-brief-anti-example:end -->/);
    expect(m).not.toBeNull();
    const r = lintBrief(m![1]);
    expect(r.lengthTargets.some((t: string) => t.includes("1,500–3,500 words"))).toBe(true);
    expect(r.problems.some((p: string) => p.startsWith("no coverage questions"))).toBe(true);
  });

  test("the contract names plan-prescribed research tasks and the coverage check", () => {
    expect(sectionBody(ref, "## When it applies")).toContain("tasks.md");
    expect(sectionBody(ref, "## The coverage check").length).toBeGreaterThan(0);
  });
});

// --------------------------------------------------------------------------
// 3. Wiring: plan / work / deepen-plan / fan-out
// --------------------------------------------------------------------------

describe("wiring — plan, work, deepen-plan, fan-out", () => {
  const plan = read(PLAN_SKILL);
  const work = read(WORK_SKILL);
  const deepen = read(DEEPEN_SKILL);
  const fanout = read(FANOUT);

  const PLAN_HEADING = `### 0.8. ${SECTION_TITLE}`;
  const WORK_HEADING = `### ${SECTION_TITLE}`;

  test("plan: the section sits after Phase 0.7 and before the §1 research spawns", () => {
    const lines = plan.split(/\r?\n/);
    const at = (re: RegExp) => lines.findIndex((l) => re.test(l));
    const p07 = at(/^### 0\.7\. /);
    const p08 = lines.findIndex((l) => l === PLAN_HEADING);
    const p1 = at(/^### 1\. Local Research/);
    expect(p07).toBeGreaterThanOrEqual(0);
    expect(p08).toBeGreaterThan(p07);
    expect(p1).toBeGreaterThan(p08);
  });

  test("plan: the section links the reference, names tasks.md, and carries the check clause", () => {
    const body = sectionBody(plan, PLAN_HEADING);
    expect(body).toContain("](./references/research-brief-coverage.md)");
    expect(body).toContain("tasks.md");
    expect(body).toContain("Coverage list");
    expect(body).toContain("§1.7");
  });

  test("work: the section sits immediately before Phase 2.5 and carries the check clause", () => {
    const lines = work.split(/\r?\n/);
    const w = lines.findIndex((l) => l === WORK_HEADING);
    expect(w).toBeGreaterThanOrEqual(0);
    const next = lines.slice(w + 1).find((l) => /^#{1,3} /.test(l));
    expect(next?.startsWith("### Phase 2.5: Research Validation Loop")).toBe(true);
    const body = sectionBody(work, WORK_HEADING);
    expect(body).toContain("](../plan/references/research-brief-coverage.md)");
    expect(body).toContain("Coverage list");
    // Every delegate tier (Tier A teammates, Tier B fan-out), not only Tier B.
    expect(body).toContain("(any tier, task loop, Phase 2.5)");
  });

  test("deepen-plan §4.5: the network-outage deep-dive reports per layer under the contract", () => {
    const body = sectionBody(deepen, "### 4.5. Network-Outage Deep-Dive (Conditional)");
    expect(body.length).toBeGreaterThan(0);
    expect(body).toContain("](../plan/references/research-brief-coverage.md)");
    expect(body).toContain("verified (artifact) or not verified (where looked)");
    expect(body).toContain("no length target");
  });

  test("exactly plan and work carry the headed section", () => {
    const skillsDir = resolve(REPO_ROOT, "plugins/soleur/skills");
    const carriers = readdirSync(skillsDir)
      .filter((d) => existsSync(resolve(skillsDir, d, "SKILL.md")))
      .filter((d) =>
        readFileSync(resolve(skillsDir, d, "SKILL.md"), "utf8")
          .split(/\r?\n/)
          .some((l) => /^#{2,4} /.test(l) && l.endsWith(SECTION_TITLE)),
      )
      .sort();
    expect(carriers).toEqual(["plan", "work"]);
  });

  test("deepen-plan §4: the template passes the linter and the forward note is present", () => {
    const body = sectionBody(deepen, "### 4. Launch Per-Section Research Agents");
    expect(body.length).toBeGreaterThan(0);
    expect(body).toContain("](../plan/references/research-brief-coverage.md)");
    expect(body).toContain("§6");
    expect(body).toContain("**Open Questions:**");
    const tpl = firstFence(body);
    expect(tpl.length).toBeGreaterThan(0);
    expect(tpl).toContain("Task Explore:");
    const r = lintBrief(tpl);
    expect(r.questions.length).toBeGreaterThanOrEqual(1);
    expect(r.lengthTargets).toEqual([]);
    expect(r.asksCoverageList).toBe(true);
  });

  test("fan-out Step B2: the brief template carries the research-task instruction", () => {
    const tpl = firstFence(sectionBody(fanout, "## Step B2: Group and spawn subagents"));
    expect(tpl.length).toBeGreaterThan(0);
    expect(tpl).toContain("COVERAGE QUESTIONS");
    expect(tpl).toContain("## Coverage");
    expect(tpl).toContain("research-brief-coverage.md");
  });

  test("fan-out Step B3: the coverage check runs before the batch is committed", () => {
    const body = sectionBody(fanout, "## Step B3: Collect results and integrate");
    expect(body).toContain("Coverage list");
  });
});

// --------------------------------------------------------------------------
// 4. The deepen-plan workflow (evaluated from source, not grepped)
// --------------------------------------------------------------------------

describe("workflow — deepen-plan.workflow.js", () => {
  const src = read(WORKFLOW);

  function slice(from: string, to: string): string {
    const a = src.indexOf(from);
    const b = src.indexOf(to, a + from.length);
    if (a < 0 || b < 0) return "";
    return src.slice(a, b);
  }

  const schemaSrc = slice("const GATE_VERDICT = {", "const MERGE_SCHEMA = {");
  const researchSrc = slice("function researchPrompt(", "function mergePrompt(");
  const mergeSrc = slice("function mergePrompt(", "const MERGE_FLOOR");

  test("the whole workflow script parses (top-level await/return need an async body)", () => {
    // `export const meta` is module syntax; strip it so the body can be wrapped. An unescaped
    // backtick inside a prompt template literal (shipped once, in #8412) fails here.
    const body = src.replace(/^export const /m, "const ");
    const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
    expect(() => new AsyncFunction("args", "agent", "parallel", "phase", "log", "budget", body)).not.toThrow();
  });

  test("every evaluated span was found", () => {
    expect(schemaSrc.length).toBeGreaterThan(0);
    expect(researchSrc.length).toBeGreaterThan(0);
    expect(mergeSrc.length).toBeGreaterThan(0);
  });

  const schemas = new Function(`${schemaSrc}\nreturn { PARSE_SCHEMA, ENRICHMENT_SCHEMA };`)() as {
    PARSE_SCHEMA: any;
    ENRICHMENT_SCHEMA: any;
  };
  const researchPrompt = new Function("planPath", `${researchSrc}\nreturn researchPrompt;`)(
    "/tmp/plan.md",
  ) as (section: unknown, ctx: unknown) => string;
  const mergePrompt = new Function("planPath", "outPath", "inPlace", `${mergeSrc}\nreturn mergePrompt;`)(
    "/tmp/plan.md",
    "/tmp/plan.md",
    true,
  ) as (enrichments: unknown[], ctx: unknown) => string;

  const ctx = { planTitle: "Retry policy", technologies: [] };
  const section = (coverageQuestions?: string[]) => ({
    id: "technical-approach",
    heading: "## Technical Approach",
    researchBrief: "How the retry loop should back off.",
    domains: ["performance"],
    ...(coverageQuestions ? { coverageQuestions } : {}),
  });

  test("researchPrompt renders the section's coverage questions and passes the linter", () => {
    const r = lintBrief(researchPrompt(section(["Which backoff curve?", "What caps the retries?"]), ctx));
    expect(r.questions).toEqual(["Which backoff curve?", "What caps the retries?"]);
    expect(r.lengthTargets).toEqual([]);
    expect(r.asksCoverageList).toBe(true);
    expect(r.problems).toEqual([]);
  });

  test("researchPrompt falls back to exactly one question when none were extracted", () => {
    const r = lintBrief(researchPrompt(section(), ctx));
    expect(r.questions.length).toBe(1);
    expect(r.problems).toEqual([]);
  });

  test("coverageQuestions and openQuestions are declared and optional", () => {
    const sectionItems = schemas.PARSE_SCHEMA.properties.sections.items;
    expect(sectionItems.properties.coverageQuestions?.type).toBe("array");
    expect(sectionItems.required).not.toContain("coverageQuestions");
    expect(schemas.ENRICHMENT_SCHEMA.properties.openQuestions?.type).toBe("array");
    expect(schemas.ENRICHMENT_SCHEMA.required).not.toContain("openQuestions");
  });

  test("the parse step is asked to extract coverage questions", () => {
    const step3 = slice("STEP 3", "Do NOT edit the plan.");
    expect(step3).toContain("coverageQuestions");
  });

  test("mergePrompt carries a section's open questions into the plan", () => {
    const out = mergePrompt(
      [
        {
          sectionId: "technical-approach",
          heading: "## Technical Approach",
          bestPractices: [],
          performance: [],
          implementationDetails: "",
          edgeCases: [],
          references: [],
          openQuestions: ["What caps the retries? (not found — searched the SDK docs)"],
        },
      ],
      ctx,
    );
    expect(out).toContain("**Open Questions:**");
    expect(out).toContain("What caps the retries? (not found — searched the SDK docs)");
  });
});
