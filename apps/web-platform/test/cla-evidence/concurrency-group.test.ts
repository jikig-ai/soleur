// Guard — a comment run must never displace the PR head's pending run (#13115).
//
// GitHub keeps one running and one PENDING run per concurrency group, and a
// newer pending run cancels the older one even with `cancel-in-progress: false`.
// `cla-evidence` is a REQUIRED check reported on the PR head, so any other event
// that can land in a head's group can leave that head BLOCKED.
//
// The property is checked by resolving every group expression for concrete
// events and comparing the results. No copy of the expression is stored here.
import { describe, it, expect } from "vitest";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { parse } from "yaml";

const repoRoot = execFileSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).trim();
const source = readFileSync(join(repoRoot, ".github/workflows/cla-evidence.yml"), "utf8");

type Concurrency = string | { group?: unknown; "cancel-in-progress"?: unknown } | null;
interface Workflow {
  on: Record<string, unknown>;
  concurrency?: Concurrency;
  jobs: Record<string, { concurrency?: Concurrency }>;
}
type Context = { [key: string]: Context | string | number };

const SHA_A = "a".repeat(40);
const SHA_B = "b".repeat(40);
let runs = 1000;
/** Every event is its own run: the per-run fields differ between any two of them. */
const run = (event_name: string, event: Context): Context => {
  const id = ++runs;
  return { github: { event_name, run_id: id, run_number: id, actor: `user-${id}`, event } };
};
const head = (number: number, sha: string) =>
  run("pull_request_target", { pull_request: { number, head: { sha } } });
const comment = (number: number) =>
  run("issue_comment", { issue: { number }, comment: { id: runs + 5000 } });

/** Resolves `||` chains of dotted `github.*` paths and quoted literals; throws on anything else. */
function resolveGroup(group: unknown, context: Context): string {
  if (typeof group !== "string") throw new Error(`unreadable group: ${JSON.stringify(group)}`);
  const resolved = group.replace(/\$\{\{(.*?)\}\}/gs, (_, body: string) => {
    // A missing path is the empty string, which is falsy, as on GitHub.
    let value = "";
    for (const operand of body.split("||").map((part) => part.trim())) {
      const literal = /^'([^']*)'$/.exec(operand);
      if (literal) value = literal[1];
      else if (/^github(\.[a-z_]+)+$/.test(operand)) {
        let node: Context | string | number | undefined = context;
        for (const key of operand.split(".")) {
          node = typeof node === "object" ? node[key] : undefined;
        }
        if (typeof node === "object") throw new Error(`not a scalar: ${operand}`);
        value = String(node ?? "");
      } else throw new Error(`unsupported expression: ${operand}`);
      if (value !== "") break;
    }
    return value;
  });
  if (resolved.includes("${{")) throw new Error(`unterminated expression: ${group}`);
  return resolved.toLowerCase(); // group names are case-insensitive
}

/** Reasons the workflow breaks the property; an empty list means it holds. */
function violations(doc: Workflow): string[] {
  const found: string[] = [];
  const triggers = Object.keys(doc.on).sort().join(",");
  if (triggers !== "issue_comment,pull_request_target") found.push(`triggers changed: ${triggers}`);

  const mappings: [string, Concurrency][] = [];
  if (doc.concurrency !== undefined) mappings.push(["workflow", doc.concurrency]);
  for (const [id, job] of Object.entries(doc.jobs)) {
    if (job.concurrency !== undefined) mappings.push([`job ${id}`, job.concurrency]);
  }
  if (mappings.length === 0) found.push("no concurrency mapping");

  const events = {
    head: head(1, SHA_A),
    otherHead: head(1, SHA_B),
    otherPrSameSha: head(2, SHA_A),
    comment: comment(1),
    samePrComment: comment(1),
    otherPrComment: comment(2),
  };
  type Name = keyof typeof events;
  const groups: { where: string; by: Record<Name, string> }[] = [];
  for (const [where, value] of mappings) {
    const isString = typeof value === "string";
    if (!isString && value?.["cancel-in-progress"] !== false) {
      found.push(`${where}: cancel-in-progress is not literal false`);
    }
    const group = isString ? value : value?.group;
    try {
      const by = {} as Record<Name, string>;
      for (const name of Object.keys(events) as Name[]) by[name] = resolveGroup(group, events[name]);
      const differ = (a: Name, b: Name, reason: string) => {
        if (by[a] === by[b]) found.push(`${where}: ${reason}`);
      };
      differ("head", "comment", "a comment shares the head's group");
      differ("head", "otherPrComment", "another PR's comment shares the head's group");
      differ("head", "otherHead", "two heads of one PR share a group");
      differ("head", "otherPrSameSha", "two PRs with one head SHA share a group");
      differ("comment", "otherPrComment", "comments of two PRs share a group");
      if (by.comment !== by.samePrComment) {
        found.push(`${where}: comments of one PR are not coalesced (see #7816)`);
      }
      for (const other of groups) {
        // GitHub cancels a job that waits on a group its own run already holds.
        if ((Object.keys(by) as Name[]).some((name) => by[name] === other.by[name])) {
          found.push(`${where}: resolves to the same group as ${other.where}`);
        }
      }
      groups.push({ where, by });
    } catch (error) {
      found.push(`${where}: ${(error as Error).message}`);
    }
  }
  return found;
}

const load = (): Workflow => parse(source) as Workflow;
const NUMBER = "${{ github.event.pull_request.number || github.event.issue.number }}";
const HEAD = "${{ github.event.pull_request.head.sha || 'comment' }}";
const withGroup = (group: string) => (doc: Workflow) => {
  doc.concurrency = { group, "cancel-in-progress": false };
};
const setJob = (doc: Workflow, concurrency: Concurrency) => {
  doc.jobs["cla-evidence"].concurrency = concurrency;
};

describe("cla-evidence.yml concurrency groups", () => {
  it("anti-vacuity: the document under test is the tracked workflow", () => {
    expect(source).toContain("Compute CLA doc hash at PR base SHA");
    expect(Object.keys(load().jobs)).toEqual(["cla-evidence"]);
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
    ["no PR number", withGroup(`c-${HEAD}`), "comments of two PRs share a group"],
    ["comments keyed per run", withGroup(`c-${NUMBER}-\${{ github.event.pull_request.head.sha || github.run_id }}`), "not coalesced (see #7816)"],
    ["cancel-in-progress true", (doc) => { doc.concurrency = { group: `c-${NUMBER}-${HEAD}`, "cancel-in-progress": true }; }, "not literal false"],
    ["cancel-in-progress expression", (doc) => { doc.concurrency = { group: `c-${NUMBER}-${HEAD}`, "cancel-in-progress": "${{ true }}" }; }, "not literal false"],
    ["no concurrency block", (doc) => { delete doc.concurrency; }, "no concurrency mapping"],
    ["a second, job-level mapping", (doc) => setJob(doc, { group: `job-${NUMBER}`, "cancel-in-progress": false }), "job cla-evidence: a comment shares the head's group"],
    ["a second, job-level string", (doc) => setJob(doc, `job-${NUMBER}`), "job cla-evidence: a comment shares the head's group"],
    ["a third trigger", (doc) => { doc.on.push = {}; }, "triggers changed"],
    ["an unsupported expression", withGroup(`c-${NUMBER}-\${{ hashFiles('x') }}`), "unsupported expression"],
    ["no PR number for heads", withGroup("c-${{ github.event.pull_request.head.sha || github.event.issue.number }}"), "two PRs with one head SHA share a group"],
    ["a job-level copy of the workflow group", (doc) => setJob(doc, `c-${NUMBER}-${HEAD}`), "resolves to the same group as workflow"],
    ["an empty concurrency value", (doc) => { doc.concurrency = null; }, "unreadable group"],
  ];
  it.each(mutants)("rejects %s", (_name, mutate, reason) => {
    const doc = load();
    // Mutate from a known-good base, so the expected reason is the mutation's own.
    withGroup(`c-${NUMBER}-${HEAD}`)(doc);
    expect(violations(doc)).toEqual([]);
    mutate(doc);
    expect(violations(doc).join("\n")).toContain(reason);
  });
});
