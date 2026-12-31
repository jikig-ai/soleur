import { readFileSync, readdirSync, statSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join, relative, sep } from "node:path";
import { describe, expect, it } from "vitest";

import { GIT_DATA_PAGING_OPS, GIT_DATA_UNAVAILABLE_FEATURE } from "@/server/git-data-availability";
import { stripComments } from "./helpers/strip-comments";
import { stripHclComments } from "./lib/terraform-hcl-blocks";

// #13891 (CTO V4, Guard 2) — the one Sentry rule that makes the card's "We've been alerted" true matches exactly the
// ops the emitter sends, on the message path, and emails a person. The ops are IMPORTED from the emitter, never
// re-typed; the rule's own settings (180, the `op` key, the triggers) are pinned as literals on purpose. HCL comments
// are stripped before any match, so a commented-out filter cannot satisfy an assertion that it is live.

const here = dirname(fileURLToPath(import.meta.url));
const appRoot = join(here, "..");
const sentryDir = join(appRoot, "infra/sentry");
const tf = readFileSync(join(sentryDir, "issue-alerts.tf"), "utf8");
const allTf = readdirSync(sentryDir)
  .filter((f) => f.endsWith(".tf"))
  .map((f) => readFileSync(join(sentryDir, f), "utf8"))
  .join("\n");
const reference = JSON.parse(readFileSync(join(sentryDir, "alert-reference.json"), "utf8")) as Record<
  string,
  {
    enabled: boolean;
    frequency: number;
    detectorIds: string[];
    triggerConditions: Array<{ type: string; comparison: unknown }>;
    actionFilters: Array<{
      logicType: string;
      conditions: Array<{ type: string; comparison: { key: string; match: string; value: string } }>;
      actions: Array<{ type: string; targetType: string; fallthroughType: string }>;
    }>;
  }
>;

function attr(block: string, name: string): string {
  const all = [...block.matchAll(new RegExp(`^\\s*${name}\\s*=\\s*(\\S+)`, "gm"))].map((x) => x[1]);
  if (all.length !== 1) throw new Error(`fixture: expected exactly one ${name}, read ${all.length}`);
  return all[0];
}

function ruleBlock(address: string): string {
  const m = stripHclComments(tf).match(new RegExp(`resource\\s+"sentry_alert"\\s+"${address}"\\s*\\{[\\s\\S]*?\\n\\}`));
  if (!m || !m[0].trim()) throw new Error(`fixture: ${address} resource block not found`);
  return m[0];
}

function listEntries(block: string, name: string): string[] {
  const m = block.match(new RegExp(`^\\s*${name}\\s*=\\s*\\[\\n([\\s\\S]*?)\\n\\s*\\]`, "m"));
  if (!m) throw new Error(`fixture: ${name} not found`);
  const entries = m[1]
    .split("\n")
    .map((l) => l.trim().replace(/,$/, "").replace(/\s+/g, " "))
    .filter((l) => l.length > 0);
  if (entries.length === 0) throw new Error(`fixture: zero ${name} read — never a pass`);
  return entries;
}

const block = () => ruleBlock("git_data_unavailable");

describe("git_data_unavailable — emitter/rule contract (#13891, Guard 2)", () => {
  it("the emitter's ops are the two paging ops, in order", () => {
    expect([...GIT_DATA_PAGING_OPS]).toEqual(["git-data-unavailable", "git-data-store-tip-rescued"]);
    expect(GIT_DATA_UNAVAILABLE_FEATURE).toBe("git-data-availability");
  });

  it("has exactly one condition, an `op in` filter over exactly the emitter's ops, under `all`", () => {
    const c = listEntries(block(), "conditions");
    expect(c).toEqual([`{ tagged_event = { key = "op", match = "in", value = "${GIT_DATA_PAGING_OPS.join(",")}" } }`]);
    expect([...block().matchAll(/^\s*logic_type\s*=\s*"([^"]+)"/gm)].map((x) => x[1])).toEqual(["all"]);
  });

  it("is the ONLY live rule naming either op (a second rule would double-page)", () => {
    const live = stripHclComments(allTf);
    expect(live.match(/^resource\s+"sentry_alert"\s+"git_data_unavailable"/gm)).toHaveLength(1);
    const opFilters = [...live.matchAll(/tagged_event\s*=\s*\{\s*key\s*=\s*"op"\s*,\s*match\s*=\s*"[a-z_]+"\s*,\s*value\s*=\s*"([^"]+)"/g)].map(
      (x) => x[1].split(","),
    );
    expect(opFilters.length).toBeGreaterThan(5); // the root's op filters were read
    for (const op of GIT_DATA_PAGING_OPS) expect(opFilters.filter((v) => v.includes(op)), op).toHaveLength(1);
  });

  it("no rule matches the info event of a copy that was brought up to date (#15006)", () => {
    const live = stripHclComments(allTf);
    const values = [...live.matchAll(/\bvalue\s*=\s*"([^"]*)"/g)].flatMap((x) => x[1].split(","));
    expect(values).toContain("git-data-unavailable");
    expect(values.filter((v) => v === "forwarded" || v === "store-catch-up")).toEqual([]);
  });

  // #13559 / Guard 5: Sentry rejects a non-lifecycle trigger with HTTP 400, and lifecycle triggers alone let an open issue
  // swallow later events. The EMPTY group always fires, so the first event pages at once and every later one re-pages
  // (throttled by frequency_minutes); the `op` filter is the whole scope.
  it("pages on the first event at once and keeps re-paging while events continue (empty trigger group)", () => {
    expect(block()).toMatch(/^\s*trigger_conditions\s*=\s*\[\]\s*$/m);
    expect(block().match(/^\s*trigger_conditions\s*=/gm)).toHaveLength(1);
  });

  it("is enabled, on the web-platform issue stream, and emails a person (issue_owners → ActiveMembers)", () => {
    expect(attr(block(), "enabled")).toBe("true");
    expect(block()).toMatch(/^\s*monitor_ids\s*=\s*\[data\.sentry_project_issue_stream_monitor\.web_platform\.id\]/m);
    expect(listEntries(block(), "actions")).toEqual([
      '{ email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } }',
    ]);
  });

  it("uses frequency_minutes = 180, which no other rule uses (Sentry dedups identical rules at POST)", () => {
    expect(attr(block(), "frequency_minutes")).toBe("180");
    const all = [...stripHclComments(allTf).matchAll(/^\s*frequency_minutes\s*=\s*(\d+)/gm)].map((x) => x[1]);
    expect(all.filter((v) => v === "180")).toHaveLength(1);
  });

  it("the alert-reference.json entry mirrors the rule", () => {
    const ref = reference["git-data-unavailable"];
    if (!ref) throw new Error("fixture: git-data-unavailable missing from alert-reference.json");
    expect(ref.enabled).toBe(true);
    expect(ref.frequency).toBe(180);
    expect(ref.actionFilters).toHaveLength(1);
    expect(ref.actionFilters[0].logicType).toBe("all");
    expect(ref.actionFilters[0].conditions).toEqual([
      { type: "tagged_event", comparison: { key: "op", match: "in", value: GIT_DATA_PAGING_OPS.join(",") } },
    ]);
    expect(ref.actionFilters[0].actions.map((a) => [a.type, a.targetType, a.fallthroughType])).toEqual([
      ["email", "issue_owners", "ActiveMembers"],
    ]);
    expect(ref.triggerConditions).toEqual([]);
    // the same issue stream detector as every other web-platform rule
    expect(ref.detectorIds).toEqual(reference["git-data-host-key-pin-fault"].detectorIds);
  });
});

// ── census: the paging ops have one writer ─────────────────────────────────────────────

function walk(dir: string, out: string[] = []): string[] {
  for (const name of readdirSync(dir)) {
    if (name === "node_modules" || name.startsWith(".")) continue;
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, out);
    else if (/\.(ts|tsx)$/.test(name) && !/\.(test|spec)\.(ts|tsx)$/.test(name)) out.push(p);
  }
  return out;
}

describe("paging-op census — one writer in the app (#13891, Guard 2)", () => {
  const files = ["server", "app", "lib", "components", "hooks"].flatMap((d) => walk(join(appRoot, d)));
  const rel = (p: string) => relative(appRoot, p).split(sep).join("/");
  const code = new Map(files.map((f) => [rel(f), stripComments(readFileSync(f, "utf8"), f)]));

  it("walked the real tree", () => {
    expect([...code.keys()]).toContain("server/git-data-availability.ts");
    expect(code.size).toBeGreaterThan(100);
  });

  for (const op of GIT_DATA_PAGING_OPS) {
    it(`the op string "${op}" appears in code only in server/git-data-availability.ts`, () => {
      const naming = [...code].filter(([, src]) => src.includes(`"${op}"`)).map(([f]) => f);
      expect(naming).toEqual(["server/git-data-availability.ts"]);
    });
  }

  it("the page functions are called at the replication catch, the shed, the rescue, the overlay failure, the rescue-heads cap, and an indeterminate first membership check", () => {
    const calls = (fn: string) =>
      [...code].flatMap(([f, src]) => [...src.matchAll(new RegExp(`\\b${fn}\\(`, "g"))].map(() => f)).filter(
        (f) => f !== "server/git-data-availability.ts",
      );
    expect(calls("reportGitDataUnavailable").sort()).toEqual(
      [
        "server/ensure-workspace-repo.ts",
        "server/git-data-client.ts", // review D3(b): more than 256 rescue heads at a fresh clone
        "server/git-data-client.ts", // review F2: the rescue-heads fetch failed (the overlay marker stays)
        "server/git-data-replication.ts", // pageUnavailable, at most once per save (#14696): its callers are counted below
        "server/git-data-replication.ts", // review D5: more than 256 store-only heads (the overlay marker stays)
        "server/store-catch-up.ts", // #15006: the fetch into a copy in use failed (the overlay marker is written)
      ].sort(),
    );
    // The replication catch, the shed, and an unauthorized save (fix round 2 DISSENT-V4: an indeterminate membership check).
    expect(calls("(?<!function )pageUnavailable")).toEqual(Array(3).fill("server/git-data-replication.ts"));
    // #15006: the start in a copy that exists. One call each for a copy with a cause, for the other two reasons, and for the store.
    expect(calls("reportCopyNotCurrent")).toEqual(Array(2).fill("server/store-catch-up.ts"));
    expect(calls("reportCopyForwarded")).toEqual(["server/store-catch-up.ts"]);
    expect(calls("reportGitDataStoreTipRescued").sort()).toEqual(
      ["server/ensure-workspace-repo.ts", "server/git-data-replication.ts"].sort(), // review B3: the overlay rescue
    );
  });
});
