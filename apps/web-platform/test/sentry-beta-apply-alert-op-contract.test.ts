import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { describe, it, expect } from "vitest";

// Cross-artifact contract between the /api/apply emitters (app/api/apply/apply.ts and route.ts) and
// sentry_alert.beta_apply_failure. The rule joins `feature eq beta-apply` AND `op in (...)` with
// logic_type "all", so renaming the feature or a paged op on either side darks the page while every
// route test stays green (they read the emitted call, not the rule). Comment lines are stripped from
// every file before matching, so a comment naming a literal cannot satisfy an anchor.

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const sentryDir = join(root, "infra/sentry");
const stripComments = (s: string): string =>
  s
    .split("\n")
    .filter((l) => !/^\s*(#|\/\/|\*|\/\*)/.test(l))
    .join("\n");

const tf = stripComments(readFileSync(join(sentryDir, "issue-alerts.tf"), "utf8"));
const allTf = readdirSync(sentryDir)
  .filter((f) => f.endsWith(".tf"))
  .map((f) => stripComments(readFileSync(join(sentryDir, f), "utf8")))
  .join("\n");
const emitters = ["app/api/apply/apply.ts", "app/api/apply/route.ts"]
  .map((rel) => stripComments(readFileSync(join(root, rel), "utf8")))
  .join("\n");

const PAGED_OPS = ["insert", "handler", "validate"];
const UNPAGED_OPS = ["origin", "honeypot"];

function ruleBlock(): string {
  const m = tf.match(/resource\s+"sentry_alert"\s+"beta_apply_failure"\s*\{[\s\S]*?\n\}/);
  if (!m) throw new Error("fixture: beta_apply_failure resource block not found");
  return m[0];
}

function filterValue(key: string): { match: string; value: string } {
  const re = new RegExp(
    `tagged_event\\s*=\\s*\\{\\s*key\\s*=\\s*"${key}"\\s*,\\s*match\\s*=\\s*"([a-z]+)"\\s*,\\s*value\\s*=\\s*"([^"]+)"`,
  );
  const m = ruleBlock().match(re);
  if (!m) throw new Error(`fixture: the rule's \`${key}\` filter was not found`);
  return { match: m[1], value: m[2] };
}

describe("beta_apply_failure — emitter/rule contract (Segment B, ADR-345)", () => {
  it("filters feature eq beta-apply AND op in (insert, handler, validate)", () => {
    expect(ruleBlock()).toMatch(/^\s*logic_type\s*=\s*"all"/m);
    expect(filterValue("feature")).toEqual({ match: "eq", value: "beta-apply" });
    const op = filterValue("op");
    expect(op.match).toBe("in");
    expect(op.value.split(",")).toEqual(PAGED_OPS);
    for (const unpaged of UNPAGED_OPS) expect(op.value.split(",")).not.toContain(unpaged);
  });

  it("every paged op is emitted under feature beta-apply with a null first argument (#8629)", () => {
    for (const op of PAGED_OPS) {
      // The op is either a literal at the call or the `op` parameter of warnSubmitRejected.
      const literal = new RegExp(
        `(?:reportSilentFallback|warnSilentFallback)\\(null,\\s*\\{\\s*feature:\\s*"beta-apply",\\s*op:\\s*"${op}"`,
      );
      const viaHelper = new RegExp(`warnSubmitRejected\\(ip,\\s*"${op}"`);
      expect(literal.test(emitters) || viaHelper.test(emitters), `op ${op} not emitted`).toBe(true);
    }
    expect(emitters).toMatch(/warnSilentFallback\(null,\s*\{\s*feature:\s*"beta-apply",\s*op,/);
  });

  it("emails issue owners with an ActiveMembers fallthrough on the three lifecycle triggers", () => {
    const block = ruleBlock();
    expect(block).toMatch(
      /email\s*=\s*\{\s*target_type\s*=\s*"issue_owners"\s*,\s*fallthrough_type\s*=\s*"ActiveMembers"\s*\}/,
    );
    for (const t of ["first_seen_event", "reappeared_event", "regression_event"]) {
      expect(block).toMatch(new RegExp(`\\{\\s*${t}\\s*=\\s*\\{\\}\\s*\\}`));
    }
  });

  it("uses a frequency_minutes no other rule in the root uses", () => {
    const freq = ruleBlock().match(/frequency_minutes\s*=\s*(\d+)/);
    if (!freq) throw new Error("fixture: frequency_minutes not found");
    const all = [...allTf.matchAll(/frequency_minutes\s*=\s*(\d+)/g)].map((m) => m[1]);
    expect(all.filter((v) => v === freq[1])).toHaveLength(1);
  });

  it("the committed alert-reference.json entry equals the Terraform filters", () => {
    const ref = JSON.parse(readFileSync(join(sentryDir, "alert-reference.json"), "utf8"))[
      "beta-apply-failure"
    ] as {
      enabled: boolean;
      frequency: number;
      actionFilters: Array<{
        logicType: string;
        conditions: Array<{ comparison: { key: string; match: string; value: string } }>;
        actions: Array<{ type: string; targetType: string; fallthroughType: string }>;
      }>;
      triggerConditions: Array<{ type: string }>;
    };
    expect(ref).toBeDefined();
    expect(ref.enabled).toBe(true);
    expect(ref.frequency).toBe(Number(ruleBlock().match(/frequency_minutes\s*=\s*(\d+)/)?.[1]));
    expect(ref.actionFilters).toHaveLength(1);
    expect(ref.actionFilters[0].logicType).toBe("all");
    expect(ref.actionFilters[0].conditions.map((c) => [c.comparison.key, c.comparison.match, c.comparison.value])).toEqual([
      ["feature", "eq", "beta-apply"],
      ["op", "in", PAGED_OPS.join(",")],
    ]);
    expect(ref.actionFilters[0].actions.map((a) => [a.type, a.targetType, a.fallthroughType])).toEqual([
      ["email", "issue_owners", "ActiveMembers"],
    ]);
    expect(ref.triggerConditions.map((t) => t.type)).toEqual([
      "first_seen_event",
      "reappeared_event",
      "regression_event",
    ]);
  });
});
