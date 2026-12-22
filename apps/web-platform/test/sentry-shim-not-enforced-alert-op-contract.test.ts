// Contract between the emit in server/agent-shim-enforcement.ts and the Sentry rule `shim_not_enforced` that emails about it. The op is
// read from the emitted constant, so a rename on either side is red. That the event really carries these tags is proven with the real
// logger in shim-not-enforced-sentry-path.test.ts.
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { SHIM_NOT_ENFORCED_OP } from "@/server/agent-shim-enforcement";

const SENTRY_DIR = join(__dirname, "../infra/sentry");
const FEATURE = "agent-sandbox";

/** Block comments and whole-line comments removed, so a commented-out rule is not a rule. */
const stripHcl = (s: string) =>
  s
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .split("\n")
    .filter((l) => !/^\s*(#|\/\/)/.test(l))
    .join("\n");

const allTf = readdirSync(SENTRY_DIR)
  .filter((f) => f.endsWith(".tf"))
  .map((f) => readFileSync(join(SENTRY_DIR, f), "utf8"))
  .join("\n");
const reference = JSON.parse(readFileSync(join(SENTRY_DIR, "alert-reference.json"), "utf8"));

const blockOf = (hcl: string) => stripHcl(hcl).match(/resource\s+"sentry_alert"\s+"shim_not_enforced"\s*\{[\s\S]*?\n\}/)?.[0] ?? null;

/** Problems with the rule; empty = it emails a person on the first event. */
function ruleProblems(hcl: string): string[] {
  const block = blockOf(hcl);
  if (!block) return ["no live rule"];
  const bad: string[] = [];
  const conditions = [...block.matchAll(/tagged_event\s*=\s*\{\s*key\s*=\s*"([^"]+)",\s*match\s*=\s*"([^"]+)",\s*value\s*=\s*"([^"]+)"\s*\}/g)]
    .map((m) => m.slice(1).join(" "))
    .sort();
  // A condition of another type would narrow the rule without appearing in the list above.
  const rest = block
    .match(/^\s*conditions\s*=\s*\[([\s\S]*?)^\s*\]/m)?.[1]
    .replace(/\{\s*tagged_event\s*=\s*\{[^{}]*\}\s*\}/g, "")
    .replace(/[\s,]/g, "");
  // Counted by name too: a tagged_event written in another shape is in neither list.
  const tagged = block.match(/tagged_event\s*=/g)?.length;
  if (tagged !== 2 || rest !== "" || conditions.join("|") !== `feature eq ${FEATURE}|op eq ${SHIM_NOT_ENFORCED_OP}`) bad.push("conditions");
  if (!/^\s*logic_type\s*=\s*"all"/m.test(block)) bad.push("logic_type");
  if (!/^\s*enabled\s*=\s*true/m.test(block)) bad.push("enabled");
  // Sentry refuses a written frequency trigger; the empty group fires on every event (sentry-destroy Guard 5).
  if (!/^\s*trigger_conditions\s*=\s*\[\]\s*$/m.test(block)) bad.push("trigger");
  if (!/email\s*=\s*\{\s*target_type\s*=\s*"issue_owners",\s*fallthrough_type\s*=\s*"ActiveMembers"\s*\}/.test(block)) bad.push("email");
  if (!/^\s*monitor_ids\s*=\s*\[data\.sentry_project_issue_stream_monitor\.web_platform\.id\]/m.test(block)) bad.push("monitor");
  const frequency = block.match(/^\s*frequency_minutes\s*=\s*(\d+)/m)?.[1];
  const same = [...stripHcl(hcl).matchAll(/^\s*frequency_minutes\s*=\s*(\d+)/gm)].filter((m) => m[1] === frequency);
  if (same.length !== 1) bad.push("frequency not unique");
  return bad;
}

describe("shim-not-enforced alert", () => {
  it("the live rule matches the emitted op and feature and emails a person on the first event", () => {
    expect(ruleProblems(allTf)).toEqual([]);
  });

  it("the committed reference carries the same rule", () => {
    const entry = reference[SHIM_NOT_ENFORCED_OP];
    expect(entry).toMatchObject({ enabled: true, name: SHIM_NOT_ENFORCED_OP, triggerConditions: [] });
    expect(entry.actionFilters).toHaveLength(1);
    expect(entry.actionFilters[0]).toMatchObject({ logicType: "all" });
    expect(entry.actionFilters[0].conditions.map((c: { comparison: { key: string; value: string } }) => `${c.comparison.key}=${c.comparison.value}`).sort()).toEqual([
      `feature=${FEATURE}`,
      `op=${SHIM_NOT_ENFORCED_OP}`,
    ]);
    expect(blockOf(allTf)).toMatch(new RegExp(`frequency_minutes\\s*=\\s*${entry.frequency}\\b`));
  });

  const live = blockOf(allTf)!;
  it.each<[string, (s: string) => string, string]>([
    ["another op", (s) => s.replace(`value = "${SHIM_NOT_ENFORCED_OP}"`, 'value = "shim-off"'), "conditions"],
    ["another feature", (s) => s.replace(`value = "${FEATURE}"`, 'value = "agent"'), "conditions"],
    ["no op condition", (s) => s.replace(/\n[^\n]*key = "op"[^\n]*/, ""), "conditions"],
    ["a third condition of another type", (s) => s.replace(/(\n[^\n]*key = "op"[^\n]*)/, '$1\n        { level = { match = "eq", level = "fatal" } },'), "conditions"],
    ["a third condition on the same line", (s) => s.replace(/(\n[^\n]*key = "op"[^\n]*)/, '$1 { level = { match = "eq", level = "fatal" } },'), "conditions"],
    ["a third tagged_event with its fields reordered", (s) => s.replace(/(\n[^\n]*key = "op"[^\n]*)/, '$1\n        { tagged_event = { value = "x", key = "check", match = "eq" } },'), "conditions"],
    ["any instead of all", (s) => s.replace('"all"', '"any-short"'), "logic_type"],
    ["disabled", (s) => s.replace(/enabled(\s*)= true/, "enabled$1= false"), "enabled"],
    ["a frequency trigger, which Sentry refuses", (s) => s.replace("trigger_conditions = []", 'trigger_conditions = [{ event_frequency_count = { interval = "1h", value = 0 } }]'), "trigger"],
    ["a fallthrough to nobody", (s) => s.replace("ActiveMembers", "NoOne"), "email"],
    ["a shared frequency", (s) => `${s}\n  frequency_minutes = 56\n`, "frequency not unique"],
    ["commented out", (s) => s.replace(/^/gm, "# "), "no live rule"],
  ])("goes red with %s", (_label, change, problem) => {
    const changed = change(live);
    expect(changed).not.toBe(live);
    expect(ruleProblems(changed)).toEqual([problem]);
  });
});
