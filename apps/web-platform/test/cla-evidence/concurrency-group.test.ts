// Guard — a comment run must never displace the PR head's pending run (#13115).
//
// GitHub keeps one running and one PENDING run per concurrency group, and a
// newer pending run cancels the older one even with `cancel-in-progress: false`.
// `cla-evidence` is a REQUIRED check reported on the PR head, so a run that
// reports elsewhere but lands in a head's group can leave that head BLOCKED.
//
// The property is checked by resolving the group expression for concrete
// events and comparing the results. No copy of the expression is stored here.
// An operand outside MODELLED throws: resolving it to '' would let a key pass
// that GitHub fills in (`github.head_ref`, `github.actor`, `github.sha`).
//
// NOT covered: another workflow reusing the group string; activity types,
// `branches:` / `paths:` filters; the job's `if:`, `name:`, `timeout-minutes:` or
// `uses:`; a step or another workflow that cancels runs. Two runs of one head
// may share a group on purpose: the newer one reports on the same SHA.
import { describe, it, expect } from "vitest";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { parse } from "yaml";

const repoRoot = execFileSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).trim();
const source = readFileSync(join(repoRoot, ".github/workflows/cla-evidence.yml"), "utf8");

interface Workflow {
  on: Record<string, unknown>;
  concurrency?: unknown;
  jobs: Record<string, { concurrency?: unknown }>;
}

const MODELLED = [
  "github.event_name",
  "github.run_id",
  "github.event.pull_request.number",
  "github.event.pull_request.head.sha",
  "github.event.issue.number",
] as const;
type RunContext = Record<(typeof MODELLED)[number], string>;

const SHA_A = "a".repeat(40);
const SHA_B = "b".repeat(40);
let runs = 1000;
// Every event is its own run. A path the payload lacks is '', as on GitHub, and is
// stated per event: adding to MODELLED forces a value in both (tsc).
const head = (number: number, sha: string): RunContext => ({
  "github.event_name": "pull_request_target",
  "github.run_id": String(++runs),
  "github.event.pull_request.number": String(number),
  "github.event.pull_request.head.sha": sha,
  "github.event.issue.number": "",
});
const comment = (number: number): RunContext => ({
  "github.event_name": "issue_comment",
  "github.run_id": String(++runs),
  "github.event.pull_request.number": "",
  "github.event.pull_request.head.sha": "",
  "github.event.issue.number": String(number),
});

/** Resolves `||` chains of MODELLED paths and quoted literals; throws on anything else. */
function resolveGroup(group: unknown, context: RunContext): string {
  if (typeof group !== "string") throw new Error(`unreadable group: ${JSON.stringify(group)}`);
  const resolved = group.replace(/\$\{\{(.*?)\}\}/gs, (_, body: string) => {
    let value = "";
    // Every operand is read, so an unmodelled one throws even behind a truthy one.
    for (const operand of body.split("||").map((part) => part.trim())) {
      const literal = /^'([^']*)'$/.exec(operand);
      const known = MODELLED.find((path) => path === operand);
      if (!literal && !known) throw new Error(`unmodelled operand: ${operand}`);
      value ||= literal ? literal[1] : context[known!];
    }
    return value;
  });
  if (resolved.includes("${{")) throw new Error(`unterminated expression: ${group}`);
  return resolved;
}

/** Reasons the workflow breaks the property; an empty list means it holds. */
function violations(doc: Workflow): string[] {
  const found: string[] = [];
  const triggers = Object.keys(doc.on).sort().join(",");
  if (triggers !== "issue_comment,pull_request_target") found.push(`triggers changed: ${triggers}`);
  for (const [id, job] of Object.entries(doc.jobs)) {
    if ("concurrency" in job) found.push(`job ${id} has its own concurrency`);
  }

  const { concurrency } = doc;
  if (typeof concurrency !== "object" || concurrency === null) {
    return [...found, "no workflow-level concurrency mapping"];
  }
  const mapping = concurrency as { group?: unknown; "cancel-in-progress"?: unknown };
  // `queue: max` would keep every pending run, so comments would stop coalescing.
  const unknown = Object.keys(mapping).filter((key) => !["group", "cancel-in-progress"].includes(key));
  if (unknown.length > 0) found.push(`unknown concurrency keys: ${unknown.join(",")}`);
  if (mapping["cancel-in-progress"] !== false) {
    found.push("cancel-in-progress is not literal false");
  }

  try {
    const groupOf = (event: RunContext) => resolveGroup(mapping.group, event);
    const differ = (a: RunContext, b: RunContext, reason: string) => {
      if (groupOf(a) === groupOf(b)) found.push(reason);
    };
    differ(head(1, SHA_A), comment(1), "a comment shares the head's group");
    differ(head(1, SHA_A), head(1, SHA_B), "two heads of one PR share a group");
    differ(head(1, SHA_A), head(2, SHA_A), "two PRs with one head SHA share a group");
    differ(comment(1), comment(2), "comments of two PRs share a group");
    if (groupOf(comment(1)) !== groupOf(comment(1))) {
      found.push("comments of one PR are not coalesced (see #7816)");
    }
  } catch (error) {
    found.push((error as Error).message);
  }
  return found;
}

const load = (): Workflow => parse(source) as Workflow;
const NUMBER = "${{ github.event.pull_request.number || github.event.issue.number }}";
const SHA = "github.event.pull_request.head.sha";
const HEAD = `\${{ ${SHA} || 'comment' }}`;
const withConcurrency = (concurrency: unknown) => (doc: Workflow) => {
  doc.concurrency = concurrency;
};
const withGroup = (group: string) => withConcurrency({ group, "cancel-in-progress": false });
const GOOD = `c-${NUMBER}-${HEAD}`;

describe("cla-evidence.yml concurrency groups", () => {
  it("anti-vacuity: the document under test is the tracked workflow", () => {
    expect(source).toContain("Compute CLA doc hash at PR base SHA");
    // The job id is the required check's name.
    expect(Object.keys(load().jobs)).toContain("cla-evidence");
  });

  it("the tracked workflow holds the property", () => {
    expect(violations(load())).toEqual([]);
  });

  it("accepts the same operands in another order", () => {
    const doc = load();
    withGroup(`cla-evidence-${HEAD}-${NUMBER}`)(doc);
    expect(violations(doc)).toEqual([]);
  });

  const mutants: [string, (doc: Workflow) => void, string][] = [
    ["the old shared group", withGroup(`cla-evidence-${NUMBER}`), "a comment shares the head's group"],
    ["event name and number only", withGroup(`c-\${{ github.event_name }}-${NUMBER}`), "two heads of one PR share a group"],
    ["comments without their PR number", withGroup(`c-\${{ github.event.pull_request.number }}-${HEAD}`), "comments of two PRs share a group"],
    ["no PR number for heads", withGroup(`c-\${{ github.event.issue.number }}-${HEAD}`), "two PRs with one head SHA share a group"],
    ["comments keyed per run", withGroup(`c-${NUMBER}-\${{ ${SHA} || github.run_id }}`), "not coalesced (see #7816)"],
    ["cancel-in-progress true", withConcurrency({ group: GOOD, "cancel-in-progress": true }), "not literal false"],
    ["cancel-in-progress expression", withConcurrency({ group: GOOD, "cancel-in-progress": "${{ true }}" }), "not literal false"],
    ["cancel-in-progress omitted", withConcurrency({ group: GOOD }), "not literal false"],
    ["no concurrency block", (doc) => { delete doc.concurrency; }, "no workflow-level concurrency mapping"],
    ["an empty concurrency value", withConcurrency(null), "no workflow-level concurrency mapping"],
    ["a plain-string concurrency value", withConcurrency(GOOD), "no workflow-level concurrency mapping"],
    ["no group", withConcurrency({ "cancel-in-progress": false }), "unreadable group"],
    ["a job-level mapping", (doc) => { doc.jobs["cla-evidence"].concurrency = { group: GOOD, "cancel-in-progress": false }; }, "job cla-evidence has its own concurrency"],
    ["an empty job-level value on a second job", (doc) => { doc.jobs.other = { concurrency: null }; }, "job other has its own concurrency"],
    ["an unknown concurrency key", withConcurrency({ group: GOOD, "cancel-in-progress": false, queue: "max" }), "unknown concurrency keys: queue"],
    ["a swapped trigger", (doc) => { delete doc.on.issue_comment; doc.on.push = {}; }, "triggers changed"],
    ["a third trigger", (doc) => { doc.on.push = {}; }, "triggers changed"],
    ["an unsupported expression", withGroup(`c-${NUMBER}-\${{ hashFiles('x') }}`), "unmodelled operand: hashFiles('x')"],
    ["an unsupported operator", withGroup(`c-${NUMBER}-\${{ 'a' && 'b' }}`), "unmodelled operand: 'a' && 'b'"],
    ["an unmodelled operand behind a set one", withGroup(`c-${NUMBER}-\${{ ${SHA} || github.event.issue.number || github.sha }}`), "unmodelled operand: github.sha"],
    ["an unterminated expression", withGroup(`${GOOD}-\${{ ${SHA}`), "unterminated expression"],
    ["a branch name ahead of the SHA", withGroup(`c-${NUMBER}-\${{ github.head_ref || ${SHA} || 'comment' }}`), "unmodelled operand: github.head_ref"],
    ["the pusher instead of the SHA", withGroup(`c-${NUMBER}-\${{ github.event.issue.number || github.actor }}`), "unmodelled operand: github.actor"],
    ["comments keyed on the default branch", withGroup(`c-${NUMBER}-\${{ ${SHA} || github.sha }}`), "unmodelled operand: github.sha"],
  ];
  it.each(mutants)("rejects %s", (_name, mutate, reason) => {
    const doc = load();
    // Mutate from a known-good base, so the expected reason is the mutation's own.
    withGroup(GOOD)(doc);
    expect(violations(doc)).toEqual([]);
    mutate(doc);
    expect(violations(doc).join("\n")).toContain(reason);
  });
});
