// detect-stack.sh — the stack signals plan-review uses to pick its engineering panel.
//
// Rails = review's predicate (Gemfile AND config/routes.rb at the repository root)
// AND a Ruby file in the plan. TypeScript = a TypeScript file in the plan. Without
// a readable plan the repository root decides. Every fixture is synthesized in a
// temp dir (cq-test-fixtures-synthesized-only). Every run passes --root except the
// one that checks the default, which runs inside its own fresh git repository, so no
// git process is spawned against the contributor's repository.
import { afterAll, describe, expect, test } from "bun:test";
import { spawnSync } from "child_process";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { dirname, join, resolve } from "path";
import { gitCleanEnv } from "./lib/git-clean-env";
import { gitFixtureEnv } from "./lib/git-fixture-env";
import { computeEngPanel, parseStackProbe } from "../skills/plan-review/lib/eng-panel.mjs";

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

function run(args: string[], cwd?: string): Run {
  const r = spawnSync("bash", [SCRIPT, ...args], { env: gitCleanEnv(), encoding: "utf8", cwd });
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

// The same path the Workflow port takes: parse the stdout, then map it.
const panelOf = (r: Run) => computeEngPanel(parseStackProbe(r.stdout));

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

describe("detect-stack.sh — section, fence and token edge cases", () => {
  test("a sub-section inside a Files section is still read", () => {
    const plan = "## Files to Edit\n\n### Backend\n\n- `app/models/a.rb`\n\n## Notes\n\nx\n";
    expectSignals(detect(repo(RAILS), plan), "yes", "no", "plan");
  });

  test("a nested Files heading does not cut the outer section short", () => {
    const plan = "## Files to Edit\n\n### Files to create\n\n- `a.py`\n\n### Backend\n\n- `app/b.rb`\n";
    expectSignals(detect(repo(RAILS), plan), "yes", "no", "plan");
  });

  test("a file named in a heading inside a Files section counts", () => {
    const plan = "## Files to Edit\n\n### `app/u.rb`\n\nadd a scope\n";
    expectSignals(detect(repo(RAILS), plan), "yes", "no", "plan");
  });

  test("a shallower heading ends a deeper Files section", () => {
    const plan = "### Files to Edit\n\n- `a.py`\n\n## Research\n\n- `x.ts`\n";
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("a level-1 Files heading is not a section, so the whole plan is read", () => {
    const plan = "We read `x.ts` first.\n\n# Files to Edit\n\n- `a.py`\n";
    expectSignals(detect(repo({}), plan), "no", "yes", "plan");
  });

  test("a singular File to Edit heading is a section", () => {
    const plan = "## File to Edit\n\n- `a.py`\n\n## Research\n\n- `x.ts`\n";
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("Files to Remove and Files Not ... sections are not part of the change", () => {
    const plan = "## Files to Remove\n\n- `app/a.rb`\n\n## Files Not to Touch\n\n- `app/b.rb`\n\n## Files to Edit\n\n- `a.py`\n";
    expectSignals(detect(repo(RAILS), plan), "no", "no", "plan");
    const not = "## Files to Not Touch\n\n- `app/b.rb`\n\n## Files to Edit\n\n- `a.py`\n";
    expectSignals(detect(repo(RAILS), not), "no", "no", "plan");
  });

  test("a tilde line inside a backtick fence does not close it", () => {
    const plan = `## Files to Edit\n\n${FENCE}\n~~~\nimport "./x.ts"\n${FENCE}\n\n- \`a.py\`\n`;
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("a shorter fence does not close a longer one", () => {
    const plan = `## Files to Edit\n\n${FENCE}${"`"}\n${FENCE}\nimport "./x.ts"\n${FENCE}${"`"}\n\n- \`a.py\`\n`;
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("a tilde fence is skipped too", () => {
    const plan = "## Files to Edit\n\n~~~\nimport './x.ts'\n~~~\n\n- `a.py`\n";
    expectSignals(detect(repo({}), plan), "no", "no", "plan");
  });

  test("a fence indented four spaces is not a fence", () => {
    const plan = `## Files to Edit\n\n    ${FENCE}\n- \`a.ts\`\n`;
    expectSignals(detect(repo({}), plan), "no", "yes", "plan");
  });

  test("a trailing full stop is not part of the file name", () => {
    expectSignals(detect(repo({}), "# P\n\nWe change src/a.ts.\n"), "no", "yes", "plan");
  });

  test(".erb, .rake, .mts and .cts count; Gemfile.lock does not", () => {
    expectSignals(detect(repo(RAILS), "## Files to Edit\n\n- `app/views/a.html.erb`\n"), "yes", "no", "plan");
    expectSignals(detect(repo(RAILS), "## Files to Edit\n\n- `lib/tasks/a.rake`\n"), "yes", "no", "plan");
    expectSignals(detect(repo(RAILS), "## Files to Edit\n\n- `Gemfile.lock`\n"), "no", "no", "plan");
    expectSignals(detect(repo({}), "## Files to Edit\n\n- `src/a.mts`\n"), "no", "yes", "plan");
    expectSignals(detect(repo({}), "## Files to Edit\n\n- `src/a.cts`\n"), "no", "yes", "plan");
  });

  test("a relative plan path that looks like an awk assignment is read as a file", () => {
    const root = repo({ "a=b.md": "## Files to Edit\n\n- `src/a.ts`\n" });
    expectSignals(run(["--root", root, "--plan", "a=b.md"], root), "no", "yes", "plan");
  });

  test("the TypeScript set matches review's TS_RE (ADR-267)", () => {
    const seats = readFileSync(resolve(import.meta.dir, "../skills/review/scripts/fix-round-seats.sh"), "utf8");
    const m = seats.match(/^TS_RE='([^']+)'$/m);
    expect(m).not.toBeNull();
    const tsRe = new RegExp(m![1]);
    const corpus = [
      "a.ts", "a.tsx", "a.mts", "a.cts", "a.d.ts", "tsconfig.json", "tsconfig.build.json",
      "pkg/tsconfig.json", "tsconfig-base.json", "a.js", "a.mjs", "a.tsv", "ts", "a.ts.bak", "mytsconfig.json",
    ];
    const root = repo({});
    for (const tok of corpus) {
      const r = detect(root, `## Files to Edit\n\n- \`${tok}\`\n`);
      expect(r.sig.typescript, tok).toBe(tsRe.test(tok) ? "yes" : "no");
    }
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

  test("a plan that cannot be read → repo-root answer, exit 0", () => {
    if (process.getuid && process.getuid() === 0) return; // root reads a mode-000 file
    const root = repo(RAILS);
    const p = join(root, "locked.md");
    writeFileSync(p, "## Files to Edit\n\n- `a.ts`\n");
    chmodSync(p, 0o000);
    const r = run(["--root", root, "--plan", p]);
    expectSignals(r, "yes", "no", "repo-root");
    expect(r.stderr).toContain("plan not readable");
  });

  test("without --root the git top level of the working directory decides", () => {
    const root = repo(RAILS);
    const init = spawnSync("git", ["init", "-q", root], { env: gitFixtureEnv(root) });
    expect(init.status).toBe(0);
    mkdirSync(join(root, "app"), { recursive: true });
    expectSignals(run([], join(root, "app")), "yes", "no", "repo-root");
  });

  test("--plan with no value → exit 2", () => {
    const r = run(["--root", repo({}), "--plan"]);
    expect(r.status).toBe(2);
    expect(r.stderr).toContain("--plan needs a file");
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
