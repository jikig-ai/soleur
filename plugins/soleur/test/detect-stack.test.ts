// detect-stack.sh — the stack signals plan-review uses to pick its engineering panel.
//
// Rails = review's predicate (Gemfile AND config/routes.rb at the repository root)
// AND a Ruby file in the plan. TypeScript = a TypeScript file in the plan. Without
// a readable plan the repository root decides. Every fixture is synthesized in a
// temp dir (cq-test-fixtures-synthesized-only) and every run passes --root, so no
// git process is spawned against the contributor's repository.
import { afterAll, describe, expect, test } from "bun:test";
import { spawnSync } from "child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { dirname, join, resolve } from "path";
import { gitCleanEnv } from "./lib/git-clean-env";
import { computeEngPanel } from "../skills/plan-review/lib/eng-panel.mjs";

const SCRIPT = resolve(import.meta.dir, "../scripts/detect-stack.sh");
const roots: string[] = [];
afterAll(() => {
  for (const r of roots) rmSync(r, { recursive: true, force: true });
});

const FENCE = "`".repeat(3);

/** A fixture repository holding `files` (path -> content) under a fresh temp root. */
function repo(files: Record<string, string>): string {
  const root = mkdtempSync(join(tmpdir(), "detect-stack-"));
  roots.push(root);
  for (const [rel, body] of Object.entries(files)) {
    const p = join(root, rel);
    mkdirSync(dirname(p), { recursive: true });
    writeFileSync(p, body);
  }
  return root;
}

const RAILS = { Gemfile: "source 'x'\n", "config/routes.rb": "# routes\n" };
const TS = { "tsconfig.json": "{}\n" };

interface Run {
  status: number | null;
  stdout: string;
  stderr: string;
  sig: Record<string, string>;
}

function run(args: string[]): Run {
  const r = spawnSync("bash", [SCRIPT, ...args], { env: gitCleanEnv(), encoding: "utf8" });
  const sig: Record<string, string> = {};
  for (const line of (r.stdout || "").split("\n")) {
    const m = line.match(/^(rails|typescript|source)=(.*)$/);
    if (m) sig[m[1]] = m[2];
  }
  return { status: r.status, stdout: r.stdout || "", stderr: r.stderr || "", sig };
}

/** Write `plan` into `root` and run the script with --root and --plan. */
function detect(root: string, plan: string): Run {
  const p = join(root, "plan.md");
  writeFileSync(p, plan);
  return run(["--root", root, "--plan", p]);
}

function expectSignals(r: Run, rails: string, typescript: string, source: string) {
  expect(r.status).toBe(0);
  // Exactly the three lines, in order: an empty or partial output must not pass.
  expect(r.stdout).toBe(`rails=${rails}\ntypescript=${typescript}\nsource=${source}\n`);
}

const panelOf = (r: Run) =>
  computeEngPanel({ rails: r.sig.rails === "yes", typescript: r.sig.typescript === "yes" });

describe("detect-stack.sh — the panel for a Rails plan and for a TypeScript plan", () => {
  test("Rails plan in a Rails repo → DHH, Kieran, code-simplicity", () => {
    const r = detect(repo(RAILS), "# P\n\n## Files to Edit\n\n- `app/models/user.rb` — add a scope\n");
    expectSignals(r, "yes", "no", "plan");
    expect(panelOf(r)).toEqual(["dhh-rails", "kieran-rails", "code-simplicity"]);
  });

  test("TypeScript plan in a TypeScript repo → typescript-reviewer, code-simplicity", () => {
    const r = detect(repo(TS), "# P\n\n## Files to Create\n\n- `app/page.tsx`\n");
    expectSignals(r, "no", "yes", "plan");
    expect(panelOf(r)).toEqual(["typescript", "code-simplicity"]);
  });
});

describe("detect-stack.sh — mismatched and other stacks", () => {
  test("TypeScript plan inside a Rails repo → TypeScript only", () => {
    const r = detect(repo(RAILS), "## Files to Edit\n\n- `app/javascript/widget.ts`\n");
    expectSignals(r, "no", "yes", "plan");
    expect(panelOf(r)).toEqual(["typescript", "code-simplicity"]);
  });

  test("Ruby gem (Gemfile without config/routes.rb) is not a Rails app", () => {
    const r = detect(repo({ Gemfile: "x\n" }), "## Files to Edit\n\n- `lib/gem.rb`\n");
    expectSignals(r, "no", "no", "plan");
  });

  test("Python plan → architecture-strategist + code-simplicity", () => {
    const r = detect(repo({}), "## Files to Edit\n\n- `src/app.py`\n");
    expectSignals(r, "no", "no", "plan");
    expect(panelOf(r)).toEqual(["architecture", "code-simplicity"]);
  });

  test("plain JavaScript is not TypeScript", () => {
    const r = detect(repo(TS), "## Files to Edit\n\n- `src/index.js`\n- `lib/x.mjs`\n");
    expectSignals(r, "no", "no", "plan");
  });

  test("docs-only plan in a Rails repo gets no Rails reviewers", () => {
    const r = detect(repo(RAILS), "## Files to Edit\n\n- `README.md`\n");
    expectSignals(r, "no", "no", "plan");
  });

  test("a Rails repo plan touching both Ruby and TypeScript gets both", () => {
    const r = detect(repo(RAILS), "## Files to Edit\n\n- `app/models/a.rb`\n- `app/javascript/b.tsx`\n");
    expectSignals(r, "yes", "yes", "plan");
    expect(panelOf(r)).toEqual(["dhh-rails", "kieran-rails", "typescript", "code-simplicity"]);
  });
});

describe("detect-stack.sh — what the plan scan reads", () => {
  test("a fenced code block is skipped", () => {
    const plan = `## Files to Edit\n\n- \`src/app.py\`\n\n${FENCE}python\nimport "./x.ts"\n${FENCE}\n`;
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("a fenced comment does not end a Files section", () => {
    const plan = `## Files to Edit\n\n${FENCE}bash\n# not a heading\n${FENCE}\n\n- \`src/a.ts\`\n`;
    expectSignals(detect(repo({}), plan), "no", "yes", "plan");
  });

  test("a fenced fake Files heading does not start a section", () => {
    const plan = `## Files to Edit\n\n- \`src/a.py\`\n\n## Notes\n\n${FENCE}md\n## Files to Edit\n- \`b.ts\`\n${FENCE}\n`;
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("without a Files section the whole plan is scanned", () => {
    const r = detect(repo({}), "# P\n\nWe change src/a.ts to export the helper.\n");
    expectSignals(r, "no", "yes", "plan");
  });

  test("a Files to Read section is not part of the change", () => {
    const plan = "## Files to Read\n\n- `a.ts`\n\n## Files to Edit\n\n- `a.py`\n";
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("a Files to Delete section is not part of the change", () => {
    const plan = "## Files to Delete\n\n- `app/models/old.rb`\n\n## Files to Edit\n\n- `a.py`\n";
    expectSignals(detect(repo(RAILS), plan), "no", "no", "plan");
  });

  test("lower-case level-3 heading with a compound verb is read", () => {
    const plan = "# P\n\n### files to create/modify\n\n- `app/models/a.rb`\n";
    expectSignals(detect(repo(RAILS), plan), "yes", "no", "plan");
  });

  test("a second Files section is read too", () => {
    const plan = "## Files to Create\n\n- `a.py`\n\n## Other\n\ntext\n\n## Files to Edit\n\n- `b.ts`\n";
    expectSignals(detect(repo({}), plan), "no", "yes", "plan");
  });

  test("a Files section ends at the next heading of the same level", () => {
    const plan = "## Files to Edit\n\n- `a.py`\n\n## Research\n\n- `x.ts` was read\n";
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("tsconfig*.json and Gemfile count", () => {
    const plan = "## Files to Edit\n\n- `tsconfig.build.json`\n- `Gemfile`\n";
    expectSignals(detect(repo(RAILS), plan), "yes", "yes", "plan");
  });
});

describe("detect-stack.sh — repository-root answer", () => {
  test("no --plan in a Rails repo → the root predicate", () => {
    expectSignals(run(["--root", repo(RAILS)]), "yes", "no", "repo-root");
  });

  test("no --plan in a TypeScript repo → tsconfig.json at the root", () => {
    expectSignals(run(["--root", repo(TS)]), "no", "yes", "repo-root");
  });

  test("unreadable plan → repo-root answer, warning on stderr, exit 0", () => {
    const root = repo(RAILS);
    const r = run(["--root", root, "--plan", join(root, "missing.md")]);
    expectSignals(r, "yes", "no", "repo-root");
    expect(r.stderr).toContain("detect-stack:");
  });

  test("unknown flag → exit 2", () => {
    const r = run(["--bogus"]);
    expect(r.status).toBe(2);
    expect(r.stderr).toContain("detect-stack:");
    expect(r.stdout).toBe("");
  });

  test("missing --root directory → exit 2", () => {
    const r = run(["--root", join(tmpdir(), "detect-stack-does-not-exist-0")]);
    expect(r.status).toBe(2);
    expect(r.stdout).toBe("");
  });
});
