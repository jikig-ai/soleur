// TR4 (#13946): no workflow may name the retired GitHub environment `fr-s2-probe`.
//
// The environment and its deployment policy were deleted with the probe. A workflow that names a deleted
// environment makes GitHub create it again on the first run, with no reviewers and with any branch allowed
// (#6780), so a reused name would read as an approval gate and be none.
//
// `binderFindings` is a pure function over [file name, text] pairs; an empty list means clean. The rows below run
// it on synthetic files, and one test runs it on the live `.github/workflows/`. A job reaches an environment
// through its own `environment:`, an expression in that value, or a reusable workflow it calls. All three are
// judged, and whatever cannot be read is a finding. Any other mention of the name in a file is a finding too, comments
// included. Not seen: composite actions, scripts, other branches, and names written with
// YAML escapes or put together at run time.
//
// Test harness: bun:test (matches sibling tests in plugins/soleur/test/*.ts).

import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { parse as parseYaml } from "yaml";

const WORKFLOWS_DIR = resolve(import.meta.dir, "../../../.github/workflows");
const RETIRED = "fr-s2-probe";

type WorkflowFile = readonly [name: string, text: string];

/**
 * The only templated `environment:` values allowed: exact (file, trimmed expression) pairs, never a shape. They also make
 * an empty read of the live tree fail, as stale exemptions; if this list is ever emptied, assert a non-empty read instead.
 */
const CUTOVER = {
  file: "cutover-inngest.yml",
  expression:
    "${{ (inputs.op == 'rollback' || inputs.op == 'resume' || inputs.op == 'backup' || inputs.op == 'archive-stale-apps') && 'inngest-cutover' || 'deploy-channel' }}",
};
const MINT = {
  file: "mint-origin-ca-cert.yml",
  expression: "${{ needs.guard.outputs.mode == 'apply' && 'web-platform-infra-apply' || 'infra-privileged' }}",
};
const TEMPLATED_ALLOWLIST = [CUTOVER, MINT];

const isMapping = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

function binderFindings(files: ReadonlyArray<WorkflowFile>): string[] {
  const findings: string[] = [];
  const unusedExemptions = new Set(TEMPLATED_ALLOWLIST);
  for (const [file, text] of files) {
    const before = findings.length;
    let doc: unknown;
    try {
      doc = parseYaml(text);
    } catch {
      findings.push(`${file} (yaml-parse-error)`);
      continue;
    }
    const jobs = isMapping(doc) ? doc.jobs : undefined;
    if (!isMapping(jobs)) {
      findings.push(`${file} (unreadable jobs)`);
      continue;
    }
    for (const [id, entry] of Object.entries(jobs)) {
      const at = `${file}:${id}`;
      if (!isMapping(entry)) {
        findings.push(`${at} (unreadable job)`);
        continue;
      }
      // A called workflow's environments are only read when the callee is a local file, which this scan visits.
      const { uses } = entry;
      if (uses !== undefined && !(typeof uses === "string" && uses.startsWith("./.github/workflows/"))) {
        findings.push(`${at} (non-local uses)`);
      }
      if (!("environment" in entry)) continue;
      const { environment } = entry;
      const name = isMapping(environment) ? environment.name : environment;
      if (typeof name !== "string") {
        findings.push(`${at} (unreadable environment)`);
      } else if (name.includes("${{")) {
        const exemption = TEMPLATED_ALLOWLIST.find((e) => e.file === file && e.expression === name.trim());
        if (exemption) unusedExemptions.delete(exemption);
        else findings.push(`${at} (templated)`);
      } else if (name.trim().toLowerCase() === RETIRED) {
        findings.push(`${at} (binder)`);
      }
    }
    if (findings.length === before && text.toLowerCase().includes(RETIRED)) findings.push(`${file} (mention)`);
  }
  for (const { file } of unusedExemptions) findings.push(`${file} (stale exemption)`);
  return findings;
}

// ── Synthetic base: one clean file, and both allowlisted files with their live expressions ──
const FIRST = "clean.yml";
const job = (id: string, body: string): string => `  ${id}:\n    ${body}\n`;
const workflow = (...jobs: string[]): string => `on: workflow_dispatch\njobs:\n${jobs.join("")}`;
const CLEAN_JOB = job("build", "runs-on: ubuntu-24.04");
const exemptJob = (expression: string): string => job("exempt", `environment: "${expression}"`);

const BASE: ReadonlyMap<string, string> = new Map([
  [FIRST, workflow(CLEAN_JOB)],
  ...TEMPLATED_ALLOWLIST.map((e): [string, string] => [e.file, workflow(exemptJob(e.expression))]),
]);

/** Findings for the base with one file replaced. */
const findingsWith = (file: string, text: string): string[] => {
  expect(BASE.has(file) && BASE.get(file) !== text, `${file}: the row must change a base file`).toBe(true);
  return binderFindings([...new Map(BASE).set(file, text)]);
};

describe("binderFindings", () => {
  test("the synthetic base is clean", () => {
    expect(binderFindings([...BASE])).toEqual([]);
  });

  for (const value of [RETIRED, `"${RETIRED}"`, "FR-S2-Probe", `{ name: ${RETIRED} }`]) {
    test(`a job that binds ${value} is a finding`, () => {
      expect(findingsWith(FIRST, workflow(job("a", `environment: ${value}`)))).toEqual([`${FIRST}:a (binder)`]);
    });
  }

  test("a second job that binds the name after a clean first job is a finding", () => {
    expect(findingsWith(FIRST, workflow(CLEAN_JOB, job("b", `environment: ${RETIRED}`)))).toEqual([
      `${FIRST}:b (binder)`,
    ]);
  });

  // Inside the allowlisted files, where a substring match would let these through.
  for (const { file, expression } of TEMPLATED_ALLOWLIST) {
    for (const bad of [
      "fr-s2-${{ inputs.go && 'probe' || 'dev' }}",
      "${{ 'fr-s2-probe' || inputs.x && 'a' || 'b' }}",
      "${{ inputs.env_name || inputs.x && 'a' || 'b' }}",
      "${{ inputs.prefix }}${{ inputs.x && 'a' || 'b' }}",
      `${expression}-${RETIRED}`,
      `${RETIRED}${expression}`,
    ]) {
      test(`${file}: an extra job with environment ${bad} is a finding`, () => {
        expect(findingsWith(file, workflow(exemptJob(expression), job("extra", `environment: "${bad}"`)))).toEqual([
          `${file}:extra (templated)`,
        ]);
      });
    }
  }

  test("an allowlisted expression in any file but its own is a finding", () => {
    for (const [own, other] of [
      [CUTOVER, MINT],
      [MINT, CUTOVER],
    ]) {
      const extra = job("extra", `environment: "${own.expression}"`);
      expect(findingsWith(FIRST, workflow(extra))).toEqual([`${FIRST}:extra (templated)`]);
      expect(findingsWith(other.file, workflow(exemptJob(other.expression), extra))).toEqual([
        `${other.file}:extra (templated)`,
      ]);
    }
  });

  for (const uses of ["org/other/.github/workflows/c.yml@v1", "jikig-ai/soleur/.github/workflows/c.yml@feat"]) {
    test(`a reusable workflow this scan cannot read (${uses}) is a finding`, () => {
      expect(findingsWith(FIRST, workflow(job("call", `uses: ${uses}`)))).toEqual([`${FIRST}:call (non-local uses)`]);
    });
  }

  test("a file that is not valid YAML is a finding", () => {
    expect(findingsWith(FIRST, "jobs: [unclosed\n  - : :\n")).toEqual([`${FIRST} (yaml-parse-error)`]);
  });

  for (const [label, text] of [
    ["an API call in a step", workflow(job("a", "steps:\n      - run: gh api -X PUT repos/o/r/environments/FR-S2-Probe"))],
    ["a merge key", `x-env: &env { environment: ${RETIRED} }\n${workflow(job("a", "<<: *env"))}`],
  ] as const) {
    test(`the name in ${label}, which the job walk does not judge, is a finding`, () => {
      expect(findingsWith(FIRST, text)).toEqual([`${FIRST} (mention)`]);
    });
  }

  // Comments count, and so do the two allowlisted files.
  for (const { file, expression } of TEMPLATED_ALLOWLIST) {
    for (const [kind, comment] of [["whole-line", "    # was"], ["trailing", "    timeout-minutes: 5 # was"]] as const) {
      test(`${file}: the name in a ${kind} comment is a finding`, () => {
        const text = workflow(exemptJob(expression), `${comment} ${RETIRED}\n`);
        expect(findingsWith(file, text)).toEqual([`${file} (mention)`]);
      });
    }
  }

  for (const { file } of TEMPLATED_ALLOWLIST) {
    test(`${file}: an exemption that no job uses is a finding`, () => {
      expect(findingsWith(file, workflow(CLEAN_JOB))).toEqual([`${file} (stale exemption)`]);
    });
  }

  for (const value of [`[${RETIRED}]`, "{ url: https://example.test }", "{ name: [a] }", ""]) {
    test(`environment: ${value || "(empty)"} cannot be read and is a finding`, () => {
      expect(findingsWith(FIRST, workflow(job("a", `environment: ${value}`)))).toEqual([
        `${FIRST}:a (unreadable environment)`,
      ]);
    });
  }

  test("jobs that are not a mapping, and a job that is not a mapping, are findings", () => {
    const listed = `on: workflow_dispatch\njobs:\n  - a:\n      environment: { name: ${RETIRED} }\n`;
    expect(findingsWith(FIRST, listed)).toEqual([`${FIRST} (unreadable jobs)`]);
    expect(findingsWith(FIRST, `on: workflow_dispatch\n`)).toEqual([`${FIRST} (unreadable jobs)`]);
    expect(findingsWith(FIRST, workflow(CLEAN_JOB, job("a", `- environment: { name: ${RETIRED} }`)))).toEqual([
      `${FIRST}:a (unreadable job)`,
    ]);
    expect(findingsWith(FIRST, workflow(CLEAN_JOB, "  a: text\n"))).toEqual([`${FIRST}:a (unreadable job)`]);
  });

  // Must pass
  for (const [label, file, text] of [
    ["a local reusable workflow", FIRST, workflow(job("call", "uses: ./.github/workflows/x.yml"))],
    ["another plain environment", FIRST, workflow(job("a", "environment: deploy-channel"))],
    ["an allowlisted expression with spaces around it", MINT.file, workflow(exemptJob(`  ${MINT.expression}  `))],
  ] as const) {
    test(`${label} is clean`, () => {
      expect(findingsWith(file, text)).toEqual([]);
    });
  }
});

test("exactly two templated environments are exempt", () => {
  expect(TEMPLATED_ALLOWLIST).toHaveLength(2);
});

test("no live workflow names the retired environment, or hides which one it names", () => {
  const live = readdirSync(WORKFLOWS_DIR)
    .filter((name) => /\.ya?ml$/.test(name))
    .map((name): WorkflowFile => [name, readFileSync(resolve(WORKFLOWS_DIR, name), "utf8")]);
  // A second, unfiltered listing: whatever the filter above drops was not read.
  expect(
    live.map(([name]) => name),
    "Every entry of .github/workflows must be a .yml or .yaml file, because this scan reads no other: move the listed entry elsewhere.",
  ).toEqual(readdirSync(WORKFLOWS_DIR));
  expect(
    binderFindings(live),
    [
      `A workflow that names the deleted environment ${RETIRED} creates it again with no reviewers (#6780).`,
      "binder: use another environment. mention: reword it, comments included.",
      "templated: use a literal name, or add the exact (file, expression) pair to TEMPLATED_ALLOWLIST and its count test.",
      "stale exemption: remove or update that pair. non-local uses: call a local workflow, or extend this scan.",
      "unreadable or yaml-parse-error: fix the YAML.",
    ].join("\n"),
  ).toEqual([]);
});
