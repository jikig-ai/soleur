import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

// ---------------------------------------------------------------------------
// The review workflow's Next.js/React seat (soleur:nextjs-react).
//
// A Workflow script cannot be imported (top-level await/return), so this suite
// EXTRACTS the real `conditionalDimensions` and `nextjsReactTrigger` functions
// from the workflow source and RUNS them: the assertions are about the code
// that ships, not about a copy. Source assertions are anchored on syntax (line
// starts, object keys followed by `:`), never on a bare token a comment carries.
// ---------------------------------------------------------------------------

const PLUGIN_ROOT = resolve(import.meta.dir, "..");
const WORKFLOW = readFileSync(
  resolve(PLUGIN_ROOT, "skills/review/workflows/review.workflow.js"),
  "utf8",
);

function extractFunction(src: string, name: string): string {
  const start = src.indexOf(`function ${name}(`);
  if (start === -1) throw new Error(`function ${name} not found in workflow`);
  const end = src.indexOf("\n}\n", start);
  if (end === -1) throw new Error(`end of function ${name} not found`);
  return src.slice(start, end + 2);
}

// Literal pattern (no RegExp built from a string): the one constant the
// trigger function closes over.
function extractSourceRe(src: string): string {
  const m = src.match(/^const NEXTJS_REACT_SOURCE_RE = [^\n]+$/m);
  if (!m) throw new Error("const NEXTJS_REACT_SOURCE_RE not found in workflow");
  return m[0];
}

type Dims = (t?: Record<string, unknown>) => string[];
const conditionalDimensions = new Function(
  `${extractFunction(WORKFLOW, "conditionalDimensions")}\nreturn conditionalDimensions;`,
)() as Dims;

type Trigger = (line?: string, files?: string[]) => boolean;
const nextjsReactTrigger = new Function(
  `${extractSourceRe(WORKFLOW)}\n${extractFunction(WORKFLOW, "nextjsReactTrigger")}\nreturn nextjsReactTrigger;`,
)() as Trigger;

describe("review workflow: nextjs-react seat", () => {
  test("the derived trigger adds the nextjs-react dimension", () => {
    expect(conditionalDimensions({ nextjsReact: true })).toContain("nextjs-react");
  });

  test("no trigger, no seat (and the seat is not added by an unrelated trigger)", () => {
    expect(conditionalDimensions({})).not.toContain("nextjs-react");
    expect(conditionalDimensions({ antiSlop: true, hasTests: true })).not.toContain("nextjs-react");
  });

  test("the detector's verdict decides; a missing or failed detector falls back to file extensions", () => {
    const tsx = ["apps/web/app/page.tsx"];
    const docs = ["README.md", "knowledge-base/x.md"];
    expect(nextjsReactTrigger("review_trigger=true", docs)).toBe(true);
    expect(nextjsReactTrigger("review_trigger=false", tsx)).toBe(false);
    expect(nextjsReactTrigger(" review_trigger=false \n", tsx)).toBe(false);
    expect(nextjsReactTrigger("detector-missing", tsx)).toBe(true);
    expect(nextjsReactTrigger("detector-error", ["src/a.scss"])).toBe(true);
    expect(nextjsReactTrigger("detector-missing", docs)).toBe(false);
    expect(nextjsReactTrigger("", [])).toBe(false);
  });

  test("the workflow derives triggers.nextjsReact from the copied line, in code", () => {
    expect(WORKFLOW).toMatch(
      /^triggers\.nextjsReact = nextjsReactTrigger\(classification\.triggers\.nextjsReactLine, classification\.changedFiles\)$/m,
    );
  });

  test("nextjsReactLine is a required classify field with a string schema property", () => {
    const required = WORKFLOW.match(/required:\s*\[('isRailsApp'[^\]]*)\]/);
    expect(required, "classify triggers required list not found").not.toBeNull();
    const keys = [...required![1].matchAll(/'([A-Za-z]+)'/g)].map((m) => m[1]);
    expect(keys).toContain("nextjsReactLine");
    expect(WORKFLOW).toMatch(/^\s*nextjsReactLine:\s*\{\s*type:\s*'string'/m);
  });

  test("the classify prompt tells the agent to copy the detector's --changed-files line", () => {
    expect(WORKFLOW).toMatch(
      /^- nextjsReactLine: .*detect-nextjs-react\.sh \. --changed-files .*review_trigger=true/m,
    );
  });

  test("the dimension is lens-only and its lens names a checklist that exists", () => {
    const dim = WORKFLOW.match(/^\s*'nextjs-react':\s*\{([^\n]*)\},?$/m);
    expect(dim, "nextjs-react DIMENSIONS entry not found").not.toBeNull();
    expect(dim![1]).not.toMatch(/agentType\s*:/);
    const path = dim![1].match(/plugins\/soleur\/(skills\/nextjs-react\/references\/[a-z-]+\.md)/);
    expect(path, "lens does not name the checklist path").not.toBeNull();
    expect(existsSync(resolve(PLUGIN_ROOT, path![1]))).toBe(true);
  });
});
