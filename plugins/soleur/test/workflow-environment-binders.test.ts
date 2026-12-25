// TR4 (#13946): no workflow may name the retired GitHub environment `fr-s2-probe`.
//
// The environment and its deployment policy were deleted with the probe. A workflow that names a deleted
// environment makes GitHub create it again on the first run, with no reviewers and with any branch allowed
// (#6780), so a reused name would read as an approval gate and be none.
//
// `binderFindings` is a pure function over [file name, text] pairs; an empty list means clean. The rows below run
// it on synthetic files, and one test runs it on the live `.github/workflows/`. A job reaches an environment
// through its own `environment:`, an expression in that value, or a reusable workflow it calls. All three are
// judged, and whatever cannot be read is a finding.
//
// Test harness: bun:test (matches sibling tests in plugins/soleur/test/*.ts).

import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { parse as parseYaml } from "yaml";

const WORKFLOWS_DIR = resolve(import.meta.dir, "../../../.github/workflows");
const RETIRED = "fr-s2-probe";
const MIN_FILES = 21;

type WorkflowFile = readonly [name: string, text: string];

/** The only templated `environment:` values allowed: exact (file, trimmed expression) pairs, never a shape. */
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

const RAW_BINDER = new RegExp(`^\\s*environment\\s*:\\s*["']?${RETIRED}["']?\\s*(?:#.*)?$`, "im");

const isMapping = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

function binderFindings(files: ReadonlyArray<WorkflowFile>): string[] {
  const findings: string[] = [];
  const unusedExemptions = new Set(TEMPLATED_ALLOWLIST);
  for (const [file, text] of files) {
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
    let bound = false;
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
        bound = true;
        findings.push(`${at} (binder)`);
      }
    }
    if (!bound && RAW_BINDER.test(text)) findings.push(`${file} (raw-only)`);
  }
  for (const { file } of unusedExemptions) findings.push(`${file} (stale exemption)`);
  if (files.length < MIN_FILES) findings.push(`too few files: ${files.length}`);
  return findings;
}

// ── Synthetic base: exactly MIN_FILES clean files, both allowlisted files included with their live expressions ──
const FIRST = "clean-01.yml";
const job = (id: string, body: string): string => `  ${id}:\n    ${body}\n`;
const workflow = (...jobs: string[]): string => `on: workflow_dispatch\njobs:\n${jobs.join("")}`;
const CLEAN_JOB = job("build", "runs-on: ubuntu-24.04");
const exemptJob = (expression: string): string => job("exempt", `environment: "${expression}"`);

const BASE: ReadonlyMap<string, string> = new Map([
  ...Array.from(
    { length: MIN_FILES - TEMPLATED_ALLOWLIST.length },
    (_, i): [string, string] => [`clean-${String(i + 1).padStart(2, "0")}.yml`, workflow(CLEAN_JOB)],
  ),
  ...TEMPLATED_ALLOWLIST.map((e): [string, string] => [e.file, workflow(exemptJob(e.expression))]),
]);

/** Findings for the base with one file replaced. */
const findingsWith = (file: string, text: string): string[] => {
  expect(BASE.has(file) && BASE.get(file) !== text, `${file}: the row must change a base file`).toBe(true);
  return binderFindings([...new Map(BASE).set(file, text)]);
};

describe("binderFindings", () => {
  test("the synthetic base holds the minimum number of files and is clean", () => {
    expect(BASE.size).toBe(MIN_FILES);
    expect(binderFindings([...BASE])).toEqual([]);
  });

  // Row 1
  for (const value of [RETIRED, `"${RETIRED}"`, "FR-S2-Probe", `{ name: ${RETIRED} }`]) {
    test(`a job that binds ${value} is a finding`, () => {
      expect(findingsWith(FIRST, workflow(job("a", `environment: ${value}`)))).toEqual([`${FIRST}:a (binder)`]);
    });
  }

  // Row 2
  test("too few files is a finding", () => {
    expect(binderFindings([])).toEqual([
      ...TEMPLATED_ALLOWLIST.map((e) => `${e.file} (stale exemption)`),
      "too few files: 0",
    ]);
    expect(binderFindings([...BASE].filter(([name]) => name !== FIRST))).toEqual([`too few files: ${MIN_FILES - 1}`]);
  });

  // Row 3
  test("a second job that binds the name after a clean first job is a finding", () => {
    expect(findingsWith(FIRST, workflow(CLEAN_JOB, job("b", `environment: ${RETIRED}`)))).toEqual([
      `${FIRST}:b (binder)`,
    ]);
  });

  // Row 4: inside the allowlisted files, where a substring match would let these through.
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

  // Row 5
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

  // Row 6
  for (const uses of ["org/other/.github/workflows/c.yml@v1", "jikig-ai/soleur/.github/workflows/c.yml@feat"]) {
    test(`a reusable workflow this scan cannot read (${uses}) is a finding`, () => {
      expect(findingsWith(FIRST, workflow(job("call", `uses: ${uses}`)))).toEqual([`${FIRST}:call (non-local uses)`]);
    });
  }

  // Row 7
  test("a file that is not valid YAML is a finding", () => {
    expect(findingsWith(FIRST, "jobs: [unclosed\n  - : :\n")).toEqual([`${FIRST} (yaml-parse-error)`]);
  });

  // Row 8
  test("a raw match that the YAML walk does not see is a finding", () => {
    const text = workflow(job("a", `steps:\n      - run: |\n          environment: ${RETIRED}`));
    expect(findingsWith(FIRST, text)).toEqual([`${FIRST} (raw-only)`]);
  });

  // Row 9
  for (const { file } of TEMPLATED_ALLOWLIST) {
    test(`${file}: an exemption that no job uses is a finding`, () => {
      expect(findingsWith(file, workflow(CLEAN_JOB))).toEqual([`${file} (stale exemption)`]);
    });
  }

  // Row 10
  for (const value of [`[${RETIRED}]`, "{ url: https://example.test }", "{ name: [a] }", ""]) {
    test(`environment: ${value || "(empty)"} cannot be read and is a finding`, () => {
      expect(findingsWith(FIRST, workflow(job("a", `environment: ${value}`)))).toEqual([
        `${FIRST}:a (unreadable environment)`,
      ]);
    });
  }

  // Row 11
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

test("no live workflow names the retired environment", () => {
  const live = readdirSync(WORKFLOWS_DIR)
    .filter((name) => /\.ya?ml$/.test(name))
    .map((name): WorkflowFile => [name, readFileSync(resolve(WORKFLOWS_DIR, name), "utf8")]);
  expect(binderFindings(live)).toEqual([]);
});
