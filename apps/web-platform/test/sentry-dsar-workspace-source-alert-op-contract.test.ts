import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { describe, it, expect } from "vitest";

// Cross-artifact contract for the DSAR workspace-source paging rule (#13366, CTO B-9).
//
// server/dsar-workspace-source.ts raises ONE reportSilentFallback per failed export whose workspace files could not be
// read (the job then fails with workspace_source_unavailable, no archive). Sentry rule
// `dsar_workspace_source_unavailable` in infra/sentry/issue-alerts.tf routes it by the `op` tag alone, with the art17
// trigger set so every repeat re-pages, and alert-reference.json (the daily drift probe's reference) must carry the
// same rule. Renaming the op on either side, or dropping a trigger, darks the page while every handler test stays green.
// The op literal is DERIVED from the emitter source (comments stripped), never restated here, and the negative controls
// at the bottom prove each extractor fails on its mutation.

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const read = (rel: string): string => readFileSync(join(root, rel), "utf8");

const stripJs = (t: string): string => t.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
const stripHcl = (t: string): string =>
  t
    .split("\n")
    .filter((l) => !/^\s*#/.test(l))
    .join("\n");

const emitter = stripJs(read("server/dsar-workspace-source.ts"));
const tf = stripHcl(read("infra/sentry/issue-alerts.tf"));
const rootTf = readdirSync(join(root, "infra/sentry"))
  .filter((f) => f.endsWith(".tf"))
  .sort()
  .map((f) => stripHcl(read(`infra/sentry/${f}`)))
  .join("\n");
const reference = JSON.parse(read("infra/sentry/alert-reference.json")) as Record<string, any>;

const LABEL = "dsar_workspace_source_unavailable";
const NAME = "dsar-workspace-source-unavailable";
const FREQ = 48;

/** The op the emitter's unavailable report uses: the UNAVAILABLE_OP constant, and the report must pass it. */
function emittedOp(src: string): string | undefined {
  const c = /^const UNAVAILABLE_OP = "([a-z0-9-]+)";$/m.exec(src)?.[1];
  if (!c) return undefined;
  // the constant must actually reach a reportSilentFallback call as `op: UNAVAILABLE_OP`
  if (!/reportSilentFallback\([^;]*?op:\s*UNAVAILABLE_OP\b/s.test(src)) return undefined;
  return c;
}

function ruleBlock(src: string, label: string): string {
  const start = src.indexOf(`resource "sentry_alert" "${label}"`);
  if (start === -1) return "";
  const rest = src.slice(start);
  const end = rest.search(/\n\}\n/);
  return end === -1 ? "" : rest.slice(0, end + 2);
}

function routedOp(block: string): { match: string; value: string; conditions: number } | undefined {
  const af = block.indexOf("action_filters = [");
  if (af === -1) return undefined;
  const conds = [...block.slice(af).matchAll(/tagged_event\s*=\s*\{([^}]*)\}/g)].map((m) => m[1]);
  const op = conds.find((c) => /key\s*=\s*"op"/.test(c));
  if (!op) return undefined;
  return {
    match: /match\s*=\s*"([^"]+)"/.exec(op)?.[1] ?? "",
    value: /value\s*=\s*"([^"]+)"/.exec(op)?.[1] ?? "",
    conditions: conds.length,
  };
}

const squash = (t: string): string => t.replace(/\s+/g, " ").trim();
const ART17_TRIGGERS =
  '[ { first_seen_event = {} }, { reappeared_event = {} }, { regression_event = {} }, { event_frequency_count = { interval = "1h", value = 0 } }, ]';
const triggersOf = (block: string): string => squash(block.match(/^\s*trigger_conditions\s*=\s*(\[[\s\S]*?\n\s*\])/m)?.[1] ?? "");

describe("dsar-workspace-source-unavailable alert op contract (#13366)", () => {
  const block = ruleBlock(tf, LABEL);

  it("the emitter pins one op constant, and the rule filters on exactly that op, alone, with eq", () => {
    const op = emittedOp(emitter);
    expect(op).toBe(NAME);
    expect(routedOp(block)).toEqual({ match: "eq", value: op, conditions: 1 });
  });

  it("the rule is enabled, on the issue stream, emails ActiveMembers, and carries the art17 trigger set", () => {
    expect(block).not.toBe("");
    expect(block).toMatch(new RegExp(`^\\s*name\\s*=\\s*"${NAME}"\\s*$`, "m"));
    expect(block).toMatch(/^\s*enabled\s*=\s*true\s*$/m);
    expect(block).not.toMatch(/^\s*(count|for_each)\s*=/m);
    expect(block).toMatch(/^\s*monitor_ids\s*=\s*\[\s*data\.sentry_project_issue_stream_monitor\.web_platform\.id\s*\]\s*$/m);
    expect(block).toMatch(/^\s*logic_type\s*=\s*"all"\s*$/m);
    expect(block.match(/\bemail\s*=/g)).toHaveLength(1);
    expect(block).toMatch(/\{ email = \{ target_type = "issue_owners", fallthrough_type = "ActiveMembers" \} \}/);
    expect(triggersOf(block)).toBe(ART17_TRIGGERS);
  });

  it("frequency_minutes is unique across every .tf in the root (Sentry POST-time dedup)", () => {
    expect(block).toMatch(new RegExp(`^\\s*frequency_minutes\\s*=\\s*${FREQ}\\s*$`, "m"));
    const all = [...rootTf.matchAll(/^\s*frequency_minutes\s*=\s*(\d+)\s*$/gm)].map((m) => Number(m[1]));
    expect(all.filter((f) => f === FREQ)).toHaveLength(1);
  });

  it("alert-reference.json carries the same rule (the daily drift probe's reference)", () => {
    const r = reference[NAME];
    expect(r).toBeDefined();
    expect(r.name).toBe(NAME);
    expect(r.enabled).toBe(true);
    expect(r.frequency).toBe(FREQ);
    expect(r.detectorIds).toEqual(reference["art17-workspace-tree-erasure-incomplete"].detectorIds);
    expect(r.triggerLogicType).toBe("any-short");
    expect(r.triggerConditions.map((t: { type: string }) => t.type)).toEqual([
      "first_seen_event",
      "reappeared_event",
      "regression_event",
      "event_frequency_count",
    ]);
    expect(r.triggerConditions[3].comparison).toEqual({ interval: "1h", value: 0 });
    expect(r.actionFilters).toHaveLength(1);
    expect(r.actionFilters[0].logicType).toBe("all");
    expect(r.actionFilters[0].conditions).toEqual([
      { type: "tagged_event", comparison: { key: "op", match: "eq", value: emittedOp(emitter) } },
    ]);
    expect(r.actionFilters[0].actions).toEqual([
      { type: "email", targetType: "issue_owners", targetIdentifier: null, fallthroughType: "ActiveMembers" },
    ]);
  });

  describe("negative controls: each extractor fails on its mutation", () => {
    it("a renamed op constant, or a report that stops passing it, loses the emitted op", () => {
      expect(emittedOp(emitter.replace(`"${NAME}"`, '"dsar-source-gone"'))).toBe("dsar-source-gone");
      expect(emittedOp(emitter.replace(/op:\s*UNAVAILABLE_OP\b/g, 'op: "other"'))).toBeUndefined();
    });

    it("a rule filtering on another op, or with a second condition, no longer matches", () => {
      const renamed = block.replace(`value = "${NAME}"`, 'value = "other-op"');
      expect(routedOp(renamed)?.value).toBe("other-op");
      const twoConds = block.replace(
        /(\s)conditions = \[\n/,
        '$1conditions = [\n        { tagged_event = { key = "feature", match = "eq", value = "dsar-export" } },\n',
      );
      expect(routedOp(twoConds)?.conditions).toBe(2);
    });

    it("dropping a trigger changes the trigger set", () => {
      expect(triggersOf(block.replace(/\s*\{ reappeared_event = \{\} \},/, ""))).not.toBe(ART17_TRIGGERS);
    });
  });
});
