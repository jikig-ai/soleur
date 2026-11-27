import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

// ---------------------------------------------------------------------------
// The review workflow's Next.js/React seat (soleur:nextjs-react).
//
// A Workflow script cannot be imported (top-level await/return), so this suite
// EXTRACTS the real `conditionalDimensions` function from the workflow source
// and RUNS it: the assertion is about the code that ships, not about a copy.
// The schema and lens assertions are anchored on syntax (an object key followed
// by `:` / a `required` array literal), never on a bare token a comment carries.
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

type Dims = (t?: Record<string, unknown>) => string[];
const conditionalDimensions = new Function(
  `${extractFunction(WORKFLOW, "conditionalDimensions")}\nreturn conditionalDimensions;`,
)() as Dims;

describe("review workflow: nextjs-react seat", () => {
  test("the trigger adds the nextjs-react dimension", () => {
    expect(conditionalDimensions({ nextjsReact: true })).toContain("nextjs-react");
  });

  test("no trigger, no seat (and the seat is not added by an unrelated trigger)", () => {
    expect(conditionalDimensions({})).not.toContain("nextjs-react");
    expect(conditionalDimensions({ antiSlop: true, hasTests: true })).not.toContain("nextjs-react");
  });

  test("nextjsReact is a required classify trigger with a schema property", () => {
    const required = WORKFLOW.match(/required:\s*\[('isRailsApp'[^\]]*)\]/);
    expect(required, "classify triggers required list not found").not.toBeNull();
    const keys = [...required![1].matchAll(/'([A-Za-z]+)'/g)].map((m) => m[1]);
    expect(keys).toContain("nextjsReact");
    expect(WORKFLOW).toMatch(/^\s*nextjsReact:\s*\{\s*type:\s*'boolean'/m);
  });

  test("the classify prompt tells the agent to run the detector's --changed-files mode", () => {
    expect(WORKFLOW).toMatch(
      /^- nextjsReact: .*detect-nextjs-react\.sh \. --changed-files .*review_trigger=true/m,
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
