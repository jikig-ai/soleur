// The sharded test jobs cannot stop testing unnoticed (#15088).
//
// Guard 2: every leg in a shard table is a real job that runs its own group with its own shard, in ci.yml and in
//          main-health-monitor.yml.
// Guard 3: push-dedupe counts every child job, and each count matches the matrix it counts.
// Guard 4: a CI leg that owned suites and started none does not end green.
//
// Each guard is a function from file text to a list of named defects. The tree must give an empty list; each mutation row
// edits the text, proves that the edit landed, and must get the named defect. The rows for the count expression as it is
// executed are in scripts/ci-push-dedupe.test.sh.
import { afterAll, beforeAll, describe, expect, setDefaultTimeout, test } from "bun:test";
import { execFileSync, spawnSync } from "node:child_process";
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { parse as parseYaml } from "yaml";

import { gitFixtureEnv } from "./lib/git-fixture-env";

// Guard 4 runs copies of the whole runner; bun's default of 5 s per test is shorter than one copy.
setDefaultTimeout(120_000);

const ROOT = resolve(import.meta.dir, "../../..");
const read = (p: string) => readFileSync(join(ROOT, p), "utf8");

type Files = { ci: string; monitor: string; runner: string; light: string; heavy: string };
const TREE: Files = {
  ci: read(".github/workflows/ci.yml"),
  monitor: read(".github/workflows/main-health-monitor.yml"),
  runner: read("scripts/test-all.sh"),
  light: read("scripts/suite-shard-legs.tsv"),
  heavy: read("scripts/suite-shard-legs-heavy.tsv"),
};

/** Replace `from` exactly once, or throw: a row whose edit did not land proves nothing. */
function swap(text: string, from: string, to: string): string {
  const n = text.split(from).length - 1;
  if (n !== 1) throw new Error(`mutation did not land: ${n} matches for ${JSON.stringify(from.slice(0, 90))}`);
  return text.replace(from, () => to);
}

/** The same, inside one job of a workflow. */
function inJob(text: string, job: string, from: string, to: string): string {
  const start = text.indexOf(`\n  ${job}:\n`);
  if (start < 0) throw new Error(`mutation did not land: no job ${job}`);
  const next = /\n {2}[A-Za-z0-9_-]+:\n/g;
  next.lastIndex = start + job.length + 4;
  const end = next.exec(text)?.index ?? text.length;
  return text.slice(0, start) + swap(text.slice(start, end), from, to) + text.slice(end);
}

// ── Guard 2 ──────────────────────────────────────────────────────────────────

type Env = Record<string, unknown>;
type Step = { name?: string; run?: string; env?: Env; [k: string]: unknown };
type Job = { steps?: Step[]; env?: Env; needs?: string | string[]; strategy?: { matrix?: Record<string, unknown> }; [k: string]: unknown };
type Workflow = { env?: Env; defaults?: unknown; jobs?: Record<string, Job> };

const GROUPS = ["scripts", "scripts-heavy", "bun", "webplat", "infra"];
const STEP_KEYS = new Set(["name", "id", "env", "run", "timeout-minutes"]);
// Variables that change which suites the runner selects. Each may appear only where this guard expects it.
const STEERING = /^(TEST_GROUP|SCRIPTS_SHARD|SOLEUR_TEST_JOBS|SOLEUR_SHARD_MANIFEST(_HEAVY)?)$/;
const STEERING_TEXT = /\b(TEST_GROUP|SCRIPTS_SHARD|SOLEUR_TEST_JOBS|SOLEUR_SHARD_MANIFEST\w*)\b/;
const MONITOR_RUN =
  /^set \+e\n(?:[^\n]*\n)*?bash scripts\/test-all\.sh 2>&1 \| tee "[^"\n]+"\nrc=\$\{PIPESTATUS\[0\]\}\n(?:[^\n]*\n)*?exit "\$rc"\n?$/;

function wiringDefects(f: Files): string[] {
  const out: string[] = [];
  const sides = [
    { wf: "ci", doc: parseYaml(f.ci) as Workflow, collector: "test" },
    { wf: "monitor", doc: parseYaml(f.monitor) as Workflow, collector: "report" },
  ];
  for (const { wf, doc, collector } of sides) {
    for (const k of Object.keys(doc.env ?? {})) if (STEERING.test(k)) out.push(`${wf}: workflow env sets ${k}`);
    if (doc.defaults !== undefined) out.push(`${wf}: workflow defaults can change the shell of the run step`);
    for (const [name, group, table] of [
      ["test-scripts", "scripts", f.light],
      ["test-scripts-heavy", "scripts-heavy", f.heavy],
    ] as const) {
      const at = `${wf}/${name}`;
      const job = doc.jobs?.[name];
      if (!job) {
        out.push(`${at}: job not found`);
        continue;
      }
      // matrix: only `shard`, exactly 1/N..N/N, N from the generated table
      const n = Number(/^# n=(\d+)$/m.exec(table)?.[1] ?? 0);
      const legs = new Set(table.split("\n").filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t")[1]));
      if (!n || legs.size !== n) out.push(`${at}: the shard table names ${legs.size} legs and its header says ${n}`);
      const matrix = job.strategy?.matrix ?? {};
      if (Object.keys(matrix).join() !== "shard") out.push(`${at}: matrix keys are ${Object.keys(matrix).join()}, only shard is allowed`);
      const want = Array.from({ length: n }, (_, i) => `${i + 1}/${n}`);
      if (JSON.stringify(matrix.shard) !== JSON.stringify(want)) out.push(`${at}: matrix shard is not 1/${n} to ${n}/${n}`);

      if (job["continue-on-error"] !== undefined) out.push(`${at}: job has continue-on-error`);
      if (job.defaults !== undefined) out.push(`${at}: job defaults can change the shell of the run step`);
      if (wf === "monitor" && job.if !== undefined) out.push(`${at}: job has an if`);
      for (const [k, v] of Object.entries(job.env ?? {})) {
        if (STEERING.test(k) && !(k === "SCRIPTS_SHARD" && v === "${{ matrix.shard }}")) out.push(`${at}: job env sets ${k}=${v}`);
      }
      if (job.env?.SCRIPTS_SHARD !== "${{ matrix.shard }}") out.push(`${at}: job env does not pass the matrix shard`);

      const steps = job.steps ?? [];
      const runs = steps.filter((s) => s.run?.includes("test-all.sh"));
      if (runs.length !== 1) out.push(`${at}: ${runs.length} steps run test-all.sh, expected 1`);
      for (const s of steps) {
        if (runs.includes(s)) continue;
        if (STEERING_TEXT.test(s.run ?? "")) out.push(`${at}: step "${s.name}" mentions a variable that steers the runner`);
      }
      for (const s of runs) {
        for (const k of Object.keys(s)) if (!STEP_KEYS.has(k)) out.push(`${at}: run step has the key ${k}`);
        if (wf === "ci" && s.run?.trim() !== `bash scripts/test-all.sh ${group}`) out.push(`${at}: run step is not exactly the ${group} group`);
        if (wf === "monitor" && !(MONITOR_RUN.test(s.run ?? "") && s.run?.split("test-all.sh").length === 2)) {
          out.push(`${at}: run step does not pass the runner's exit code on`);
        }
        if (wf === "monitor" && s.env?.TEST_GROUP !== group) out.push(`${at}: run step TEST_GROUP is not ${group}`);
        for (const [k, v] of Object.entries(s.env ?? {})) {
          if (!STEERING.test(k)) continue;
          if (k === "TEST_GROUP" && wf === "monitor") continue;
          if (k === "SOLEUR_TEST_JOBS" && wf === "ci" && group === "scripts" && v === "2") continue;
          out.push(`${at}: run step env sets ${k}=${v}`);
        }
      }
      if (![doc.jobs?.[collector]?.needs ?? []].flat().includes(name)) out.push(`${at}: ${collector} does not need it`);
    }
  }

  // the runner: five defined groups, and every suite registered under exactly one of them
  for (const g of GROUPS) {
    const fn = `want_${g.replace("-", "_")}`;
    const def = new RegExp(`^${fn}\\(\\) *\\{ \\[\\[ "\\$TEST_GROUP" == "all" \\|\\| "\\$TEST_GROUP" == "${g}" \\]\\]; \\}$`, "m");
    if (!def.test(f.runner)) out.push(`runner: ${fn} is not defined as the ${g} group`);
  }
  const gate = new RegExp(`^if want_(${GROUPS.map((g) => g.replace("-", "_")).join("|")}); then$`);
  let open: string | null = null;
  let registered = 0;
  for (const line of f.runner.split("\n")) {
    if (/^if .*then$/.test(line)) open = line;
    else if (line === "fi") open = null;
    if (/\bwant_\w+/.test(line) && /^if /.test(line) && !gate.test(line) && line !== "if ! want_infra; then") {
      out.push(`runner: group gate "${line}" is not one of the five`);
    }
    if (!/^\s*(run_suite|skip_suite) /.test(line)) continue;
    registered++;
    if (!open || !gate.test(open)) out.push(`runner: a suite is registered outside a group gate: ${line.trim().slice(0, 70)}`);
  }
  if (registered < 300) out.push(`runner: only ${registered} registrations read`);
  return out;
}

describe("Guard 2: shard wiring of ci.yml and main-health-monitor.yml", () => {
  test("the tree has no defect", () => expect(wiringDefects(TREE)).toEqual([]));

  const ciRun = "run: bash scripts/test-all.sh scripts-heavy";
  const lightRun = "run: bash scripts/test-all.sh scripts";
  const shardEnv = "SCRIPTS_SHARD: ${{ matrix.shard }}";
  const timing = "TEST_TIMING_LOG: ${{ runner.temp }}/suite-timings.tsv";
  const light = (t: string) => /^ +shard: \[.*13\/13.*\]$/m.exec(t.slice(t.indexOf("\n  test-scripts:\n")))?.[0] ?? "no light matrix";
  const ci = (job: string, from: string, to: string) => (f: Files) => ({ ...f, ci: inJob(f.ci, job, from, to) });
  const mon = (job: string, from: string, to: string) => (f: Files) => ({ ...f, monitor: inJob(f.monitor, job, from, to) });
  const addEnv = (line: string) => `${timing}\n          ${line}`;
  // ci.yml with one suite at a time, whether or not the tree has the line: a second key of the same name is not an edit.
  const serial = TREE.ci.replace(/^ +SOLEUR_TEST_JOBS: "2"\n/m, "");
  const exclude = (t: string) => `${light(t)}\n        exclude: [{shard: '13/13'}]`;

  const rows: [string, (f: Files) => Files, RegExp][] = [
    ["1 heavy step runs the light group", ci("test-scripts-heavy", ciRun, lightRun), /ci\/test-scripts-heavy: run step is not exactly/],
    ["2a heavy step ends in || true", ci("test-scripts-heavy", ciRun, `${ciRun} || true`), /ci\/test-scripts-heavy: run step is not exactly/],
    ["2b heavy step continue-on-error", ci("test-scripts-heavy", ciRun, `continue-on-error: true\n        ${ciRun}`), /run step has the key continue-on-error/],
    ["2c heavy step has an if", ci("test-scripts-heavy", ciRun, `if: github.event_name == 'push'\n        ${ciRun}`), /run step has the key if/],
    ["2d monitor drops the exit code", mon("test-scripts-heavy", 'exit "$rc"', "exit 0"), /monitor\/test-scripts-heavy: run step does not pass/],
    ["3a exclude in ci.yml", ci("test-scripts", light(TREE.ci), exclude(TREE.ci)), /ci\/test-scripts: matrix keys are shard,exclude/],
    ["3b exclude in the monitor", mon("test-scripts", light(TREE.monitor), exclude(TREE.monitor)), /monitor\/test-scripts: matrix keys are shard,exclude/],
    ["4 one light leg deleted", ci("test-scripts", '"10/13", ', ""), /ci\/test-scripts: matrix shard is not 1\/13 to 13\/13/],
    ["5a fixed shard in the ci.yml step", ci("test-scripts", timing, addEnv('SCRIPTS_SHARD: "1/13"')), /ci\/test-scripts: run step env sets SCRIPTS_SHARD/],
    ["5b fixed shard in the monitor step", mon("test-scripts", timing, addEnv('SCRIPTS_SHARD: "1/13"')), /monitor\/test-scripts: run step env sets SCRIPTS_SHARD/],
    ["5c fixed shard in the job env", ci("test-scripts", shardEnv, 'SCRIPTS_SHARD: "1/13"'), /ci\/test-scripts: job env does not pass/],
    ["6a a group name that does not exist", (f) => ({ ...f, runner: `${f.runner}\nif want_script_heavy; then\n  run_suite "new/x" bash x.test.sh\nfi\n` }), /group gate "if want_script_heavy; then" is not one of the five/],
    ["6b a group gate that is never true", (f) => ({ ...f, runner: swap(f.runner, "\nif want_scripts_heavy; then\n", "\nif want_scripts_heavy && false; then\n") }), /group gate "if want_scripts_heavy && false; then"/],
    ["6c a suite outside every group", (f) => ({ ...f, runner: `${f.runner}\nrun_suite "new/x" bash x.test.sh\n` }), /registered outside a group gate/],
    ["8a three suites at a time", (f) => ({ ...f, ci: inJob(serial, "test-scripts", timing, addEnv('SOLEUR_TEST_JOBS: "3"')) }), /ci\/test-scripts: run step env sets SOLEUR_TEST_JOBS=3/],
    ["8b two at a time in the heavy job", ci("test-scripts-heavy", timing, addEnv('SOLEUR_TEST_JOBS: "2"')), /ci\/test-scripts-heavy: run step env sets SOLEUR_TEST_JOBS/],
    ["8c two at a time in the monitor", mon("test-scripts", timing, addEnv('SOLEUR_TEST_JOBS: "2"')), /monitor\/test-scripts: run step env sets SOLEUR_TEST_JOBS/],
    ["8d two at a time for the whole light job", ci("test-scripts", shardEnv, `${shardEnv}\n      SOLEUR_TEST_JOBS: "2"`), /ci\/test-scripts: job env sets SOLEUR_TEST_JOBS/],
    ["9 the aggregator forgets the heavy job", (f) => ({ ...f, ci: dropNeed(f.ci) }), /ci\/test-scripts-heavy: test does not need it/],
    ["10a light job renamed in ci.yml", (f) => ({ ...f, ci: swap(f.ci, "\n  test-scripts:\n", "\n  test-scripts-light:\n") }), /ci\/test-scripts: job not found/],
    ["10b heavy job renamed in the monitor", (f) => ({ ...f, monitor: swap(f.monitor, "\n  test-scripts-heavy:\n", "\n  test-heavy:\n") }), /monitor\/test-scripts-heavy: job not found/],
    ["11a TEST_GROUP overrides the heavy argument", ci("test-scripts-heavy", shardEnv, `${shardEnv}\n      TEST_GROUP: scripts`), /ci\/test-scripts-heavy: job env sets TEST_GROUP/],
    ["11b the monitor's heavy job runs the light group", mon("test-scripts-heavy", "TEST_GROUP: scripts-heavy", "TEST_GROUP: scripts"), /monitor\/test-scripts-heavy: run step TEST_GROUP/],
  ];
  // item 7: both override variables, at every level, in both workflows
  for (const name of ["SOLEUR_SHARD_MANIFEST", "SOLEUR_SHARD_MANIFEST_HEAVY"]) {
    for (const side of ["ci", "monitor"] as const) {
      const edit = side === "ci" ? ci : mon;
      rows.push(
        [`7 ${name} in the ${side} workflow env`, (f) => ({ ...f, [side]: f[side].replace(/^env:\n/m, `env:\n  ${name}: "off"\n`) }), new RegExp(`^${side}: workflow env sets ${name}$`)],
        [`7 ${name} in a ${side} job env`, edit("test-scripts", shardEnv, `${shardEnv}\n      ${name}: "off"`), new RegExp(`${side}/test-scripts: job env sets ${name}=off`)],
        [`7 ${name} in a ${side} step env`, edit("test-scripts-heavy", timing, addEnv(`${name}: "off"`)), new RegExp(`${side}/test-scripts-heavy: run step env sets ${name}=off`)],
      );
    }
  }
  rows.push(["7 the override written to GITHUB_ENV by another step", ci("test-scripts", "- name: Setup Bun", '- name: x\n        run: echo SOLEUR_SHARD_MANIFEST=off >> "$GITHUB_ENV"\n      - name: Setup Bun'), /step "x" mentions a variable that steers the runner/]);

  for (const [name, edit, defect] of rows) {
    test(`RED ${name}`, () => {
      const mutant = edit(TREE);
      expect(JSON.stringify(mutant) === JSON.stringify(TREE)).toBe(false);
      expect(wiringDefects(mutant).filter((d) => defect.test(d)).length).toBeGreaterThan(0);
    });
  }

  // Other spellings of a correct file stay green.
  const two = inJob(serial, "test-scripts", timing, addEnv('SOLEUR_TEST_JOBS: "2"'));
  const list = Array.from({ length: 13 }, (_, i) => `\n          - '${i + 1}/13'`).join("");
  const green: [string, Files][] = [
    ["12 one suite at a time", { ...TREE, ci: serial }],
    ["two at a time in the light step", { ...TREE, ci: two }],
    ["the matrix as a block list with single quotes", { ...TREE, ci: inJob(TREE.ci, "test-scripts", light(TREE.ci), `        shard:${list}`) }],
    ["a trailing comment on the run step", { ...TREE, ci: inJob(TREE.ci, "test-scripts-heavy", ciRun, `${ciRun} # both legs`) }],
  ];
  for (const [name, files] of green) test(`GREEN ${name}`, () => expect(wiringDefects(files)).toEqual([]));
});

/** Remove test-scripts-heavy from the aggregator's `needs`, whatever list style it uses. */
function dropNeed(ci: string): string {
  const start = ci.indexOf("\n  test:\n");
  const tail = ci.slice(start);
  const edited = tail.replace(/(\n {4}needs:[\s\S]*?)(?:, test-scripts-heavy|\n {6}- test-scripts-heavy)(?=[,\]\n])/, "$1");
  if (start < 0 || edited === tail) throw new Error("mutation did not land: aggregator needs");
  return ci.slice(0, start) + edited;
}

// ── Guard 3 ──────────────────────────────────────────────────────────────────

/** How many child jobs a matrix gives. Throws on a shape whose count this rule cannot state. */
function children(job: string, matrix?: Record<string, unknown>): number {
  if (!matrix) return 1;
  const axes = Object.keys(matrix).filter((k) => k !== "include" && k !== "exclude");
  if (matrix.exclude !== undefined) throw new Error(`${job}: a matrix with exclude has no simple count`);
  if (matrix.include !== undefined) {
    if (axes.length || !Array.isArray(matrix.include)) throw new Error(`${job}: a matrix with include and other axes has no simple count`);
    return matrix.include.length;
  }
  return axes.reduce((n, a) => {
    if (!Array.isArray(matrix[a])) throw new Error(`${job}: axis ${a} is not a list`);
    return n * (matrix[a] as unknown[]).length;
  }, 1);
}

function countDefects(ci: string): string[] {
  const out: string[] = [];
  const doc = parseYaml(ci) as Workflow;
  const steps = doc.jobs?.["push-dedupe"]?.steps ?? [];
  const body = steps.map((s) => s.run ?? "").find((r) => r.includes("legs_ok=$(")) ?? "";
  const expr = /legs_ok=\$\(([\s\S]*?)2>\/dev\/null\)/.exec(body)?.[1] ?? "";
  const names = JSON.parse(/select\(\.b as \$x \| (\[[^\]]*\]) \| index\(\$x\)\)/.exec(expr)?.[1] ?? "[]") as string[];
  if (names.length !== 7) out.push(`${names.length} jobs listed, expected 7`);
  if (!expr.includes("| (length == 7) and all(.[]; .ok)\n")) out.push("the expression does not test that every child succeeded");
  const counts = new Map<string, number>();
  for (const m of expr.matchAll(/^ +and \(\(\(map\(select\(\.b == "([^"]+)"\) \| \.n\)\) \+ \[0\]\)\[0\] == (\d+)\)'?\s*$/gm)) counts.set(m[1], Number(m[2]));
  const comparisons = expr.split("| .n))").length - 1;
  if (counts.size !== 7 || comparisons !== 7) out.push(`${counts.size} exact counts read of ${comparisons} comparisons, expected 7`);
  for (const job of names) {
    try {
      if (!doc.jobs?.[job]) throw new Error(`${job}: job not found`);
      const n = children(job, doc.jobs[job].strategy?.matrix);
      if (counts.get(job) !== n) out.push(`${job}: counted ${counts.get(job)}, the matrix has ${n}`);
    } catch (e) {
      out.push((e as Error).message);
    }
  }
  return out;
}

describe("Guard 3: push-dedupe counts every child job", () => {
  const ci = TREE.ci;
  const count = (job: string, n: number) => `(((map(select(.b == "${job}") | .n)) + [0])[0] == ${n})`;
  test("the tree has no defect", () => expect(countDefects(ci)).toEqual([]));

  const rows: [string, () => string, RegExp][] = [
    ["3 a 14th light leg without a new count", () => inJob(ci, "test-scripts", '"13/13"]', '"13/13", "14/13"]'), /test-scripts: counted 13, the matrix has 14/],
    ["6 exclude on test-webplat", () => inJob(ci, "test-webplat", 'shard: ["1/2", "2/2"]', 'shard: ["1/2", "2/2"]\n        exclude: [{shard: "2/2"}]'), /test-webplat: a matrix with exclude/],
    ["6 include beside an axis", () => inJob(ci, "test-webplat", 'shard: ["1/2", "2/2"]', 'shard: ["1/2", "2/2"]\n        include: [{shard: "3/2"}]'), /test-webplat: a matrix with include and other axes/],
    ["7 success no longer tested", () => swap(ci, "(length == 7) and all(.[]; .ok)", "(length == 7)"), /does not test that every child succeeded/],
    ["a job left out of the list", () => swap(ci, '"test-bun","test-scripts"', '"test-scripts"'), /6 jobs listed/],
    ["at least instead of exactly", () => swap(ci, `${count("test-scripts", 13).slice(0, -7)} == 13)`, `${count("test-scripts", 13).slice(0, -7)} >= 13)`), /6 exact counts read of 7/],
  ];
  for (const [job, n] of [["test-webplat", 2], ["test-webplat-mutations", 5], ["test-bun", 1], ["test-scripts", 13], ["test-scripts-heavy", 2], ["web-platform-build", 1], ["shard-totality-mutations", 3]] as const) {
    rows.push([`4 no count for ${job}`, () => swap(ci, count(job, n), "true"), new RegExp(`^${job}: counted undefined`)]);
  }
  for (const [name, edit, defect] of rows) {
    test(`RED ${name}`, () => expect(countDefects(edit()).filter((d) => defect.test(d)).length).toBeGreaterThan(0));
  }
});

// ── Guard 4 ──────────────────────────────────────────────────────────────────

describe("Guard 4: a leg that started nothing is refused", () => {
  let tmp = "";
  let fx = "";
  let seq = 0;

  beforeAll(() => {
    tmp = realpathSync(mkdtempSync(join(tmpdir(), "ci-shard-wiring-")));
    fx = join(tmp, "fx");
    mkdirSync(join(fx, "docs"), { recursive: true });
    // Its own origin/main and an unrelated change: in the real checkout this branch's diff selects every battery.
    const git = (...a: string[]) => execFileSync("git", a, { cwd: fx, env: gitFixtureEnv(fx), stdio: "pipe" });
    git("init", "-q", "-b", "main");
    git("config", "maintenance.auto", "false");
    writeFileSync(join(fx, "docs/a.md"), "a\n");
    git("add", "docs/a.md");
    git("commit", "-qm", "base");
    git("update-ref", "refs/remotes/origin/main", "HEAD");
    git("checkout", "-q", "-b", "pr");
    writeFileSync(join(fx, "docs/a.md"), "b\n");
    git("commit", "-qam", "change");
    writeFileSync(join(tmp, "stub.sh"), '#!/usr/bin/env bash\nprintf "%s\\n" "$1" >> "$(dirname "$0")/started-$2"\n');
    chmodSync(join(tmp, "stub.sh"), 0o755);
  });
  afterAll(() => {
    if (tmp) rmSync(tmp, { recursive: true, force: true });
  });

  type Case = { edit?: (s: string) => string; gated?: string[]; ungated?: string[]; table?: [string, number][]; event?: string; width?: 1 | 2; args?: string[] };
  const A = "stub/a";
  const B = "stub/b";

  /** Run a copy of the runner whose heavy group holds only stub suites. */
  function leg(c: Case) {
    const dir = join(tmp, `r${++seq}`);
    const marks = join(tmp, `started-${seq}`);
    mkdirSync(join(dir, "scripts"), { recursive: true });
    mkdirSync(join(dir, "tmp"));
    cpSync(join(ROOT, "scripts/lib"), join(dir, "scripts/lib"), { recursive: true });
    const table = c.table ?? [[A, 1], [B, 1], ["stub/other-leg", 2]];
    writeFileSync(join(dir, "scripts/suite-shard-legs-heavy.tsv"), `# n=2\n${table.map(([l, n]) => `${l}\t${n}\n`).join("")}`);

    let s = swap(TREE.runner, 'tc_acquire "test-all"', 'true "test-all"');
    s = s.replace(/^tc_preamble\b.*$/m, "true");
    const run = (l: string) => `run_suite "${l}" bash "${join(tmp, "stub.sh")}" "${l}" ${seq}`;
    const body = [
      ...(c.ungated ?? []).map((l) => `  ${run(l)}`),
      ...(c.gated ?? []).map(
        (l) => `  if _diff_touches --pr-gated "apps/never/"; then\n    ${run(l)}\n  else\n    _relevance_declined=$((_relevance_declined + 1))\n    skip_suite "${l}" "relevance" "rerun"\n  fi`,
      ),
    ].join("\n");
    const block = /\nif want_scripts_heavy; then\n[\s\S]*?\nfi\n/;
    if (!block.test(s)) throw new Error("no heavy block in the runner");
    s = s.replace(block, () => `\nif want_scripts_heavy; then\n${body}\nfi\n`);
    if (c.edit) s = c.edit(s);
    writeFileSync(join(dir, "scripts/test-all.sh"), s);

    const env: Record<string, string> = {
      PATH: process.env.PATH ?? "/usr/bin:/bin",
      HOME: join(dir, "tmp"),
      TMPDIR: join(dir, "tmp"),
      GIT_CONFIG_NOSYSTEM: "1",
      GIT_CEILING_DIRECTORIES: tmp,
      CI: "true",
      TEST_GROUP: "scripts-heavy",
      SCRIPTS_SHARD: "1/2",
      TEST_TIMING_LOG: join(dir, "timing.tsv"),
    };
    if (c.event) env.GITHUB_EVENT_NAME = c.event;
    if (c.width === 2) env.SOLEUR_TEST_JOBS = "2";
    const r = spawnSync("bash", [join(dir, "scripts/test-all.sh"), ...(c.args ?? [])], { cwd: fx, env, encoding: "utf8", timeout: 60_000 });
    const text = `${r.stdout}\n${r.stderr}`;
    if (r.status === null) throw new Error(`instrument error: the runner did not finish (${r.signal})\n${text.slice(-1500)}`);
    if (c.width === 2 && !text.includes("[parallel] mode engaged — width=2")) throw new Error(`instrument error: width 2 did not engage\n${text.slice(-1500)}`);
    const started = existsSync(marks) ? readFileSync(marks, "utf8").trim().split("\n").sort() : [];
    return { rc: r.status, text, started };
  }

  const refusal = /ERROR: shard 1\/2 owns \d+ suite\(s\) and started none/;
  const refused = (r: ReturnType<typeof leg>) => {
    expect(r.started).toEqual([]);
    expect(r.text).toMatch(refusal);
    expect(r.rc).toBe(3);
  };

  // The defect this guard is for: the relevance gate no longer limited to pull requests (#15088 item 8).
  const anyEvent = (s: string) => swap(s, '       && [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" ]] \\\n       && [[ "${_pr_gate_canary_failed:-0}"', '       && [[ "${_pr_gate_canary_failed:-0}"');
  const COUNT = "  _suites_started=$(( ${_suites_started:-0} + 1 ))\n";
  const SUITES = "    _shard_enumerate_dispatch \"$label\" \"$@\"; return 0\n  fi\n  suites=$((suites + 1))\n";

  for (const width of [1, 2] as const) {
    test(`1 merge queue, every suite declined by mistake, width ${width}: refused`, () => refused(leg({ edit: anyEvent, gated: [A, B], event: "merge_group", width })));
    test(`7 merge queue, one of two suites starts, width ${width}: green`, () => {
      const r = leg({ edit: anyEvent, gated: [A], ungated: [B], event: "merge_group", width });
      expect({ rc: r.rc, started: r.started }).toEqual({ rc: 0, started: [B] });
      expect(r.text).not.toMatch(refusal);
    });
  }
  test("unmutated, merge queue: both suites start and the leg is green", () => {
    const r = leg({ gated: [A, B], event: "merge_group" });
    expect({ rc: r.rc, started: r.started }).toEqual({ rc: 0, started: [A, B] });
  });
  test("2 no event name: refused, it does not count as a pull request", () => refused(leg({ edit: anyEvent, gated: [A, B] })));

  const lost = (s: string) => swap(s, COUNT, `  return 0\n${COUNT}`);
  test("3 a suite lost just before its start: refused", () => refused(leg({ edit: lost, ungated: [A, B], event: "merge_group" })));
  test("3 the same with the count taken on entry ends green: the row above depends on the position", () => {
    const moved = (s: string) => swap(swap(s, COUNT, "  return 0\n"), SUITES, `${SUITES}${COUNT}`);
    expect(leg({ edit: moved, ungated: [A, B], event: "merge_group" }).rc).toBe(0);
  });
  test("4 SCRIPTS_SHARD is empty at the end: a condition on it never refuses", () => {
    const onEnv = (s: string) => swap(anyEvent(s), "${_ENUMERATE:-0} != 1 && ${_SHARD_N:-0} > 0 &&", "${_ENUMERATE:-0} != 1 && ${SCRIPTS_SHARD:+1}+0 > 0 &&");
    expect(leg({ edit: onEnv, gated: [A, B], event: "merge_group" }).rc).toBe(0);
  });
  test("5 pull request, suites lost above the suites count: refused", () =>
    refused(leg({ edit: (s) => swap(s, SUITES, SUITES.replace("  suites=", "  return 0\n  suites=")), ungated: [A, B], event: "pull_request" })));
  test("5 pull request, suites lost below the suites count: refused", () =>
    refused(leg({ edit: (s) => swap(s, SUITES, `${SUITES}  return 0\n`), ungated: [A, B], event: "pull_request" })));

  const everyone = { gated: [A, B, "stub/other-leg"], event: "pull_request" };
  test("6 pull request, every suite of this leg declined on purpose: green, and it says so", () => {
    const r = leg(everyone);
    expect({ rc: r.rc, started: r.started }).toEqual({ rc: 0, started: [] });
    expect(r.text).toContain("NOTE: this leg started 0 of its 2 suite(s)");
  });
  test("6 the same with the whole group's counter is refused: the row above needs the leg's own", () => {
    const group = (s: string) => swap(s, "(( ${_shard_relevance_declined:-0} == ${_shard_assigned:-0} ))", "(( ${_relevance_declined:-0} == ${_shard_assigned:-0} ))");
    expect(leg({ ...everyone, edit: group }).rc).toBe(3);
  });
  test("8 listing the suites starts none and is green", () => {
    const r = leg({ gated: [A, B], event: "merge_group", args: ["--enumerate"] });
    expect({ rc: r.rc, started: r.started }).toEqual({ rc: 0, started: [] });
    expect(r.text).toContain(A);
  });
});
