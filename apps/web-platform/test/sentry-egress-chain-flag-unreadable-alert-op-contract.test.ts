import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { stripComments } from "./approval/source-scan";
import {
  APP_ROOT,
  LIFECYCLE_ONLY_TRIGGERS,
  alertReference,
  allSentryTf,
  canonGroups,
  frequencies,
  groupAdmits,
  issueAlertsTf,
  parseRule,
  referenceGroups,
  renderRule,
  shapeViolations,
  type Group,
  type ReferenceRule,
  type Rule,
} from "./helpers/sentry-alert-rule";

// #11637 PR-3d1 / #13946 D1 (CTO-4, Guard 1): cross-artifact contract of the `egress-chain-flag-unreadable` alert.
//
// `reportBrokerFlagUnreadable` (server/credential-broker/b1-seam.ts) is the sole `op: "flag-unreadable"` emitter across
// `server/`: when `mirror` is true, it emits ERROR-level `mirrorWithDebounce(null, { feature: "egress-chain",
// op: "flag-unreadable", tags: { mirror: "1", subreason }, extra: { flagsmith_configured }, fingerprint:
// ["egress-chain-flag-unreadable", "mirror-1", subreason] })`. Only `mirror:1` pages, via a single `all` group with an
// empty trigger group (`trigger_conditions = []`, Guard 5 / #13559) and root-wide unique `frequency_minutes = 55`.

const RULE_LABEL = "egress_chain_flag_unreadable";
const RULE_NAME = "egress-chain-flag-unreadable";
const FREQUENCY = 55;
const SEAM_REL = "server/credential-broker/b1-seam.ts";

const read = (rel: string): string => stripComments(readFileSync(join(APP_ROOT, rel), "utf8"), rel);
const seamSrc = read(SEAM_REL);

/** The reportBrokerFlagUnreadable body, from its signature to the next top-level `export function`. */
const reportFlagUnreadableBody = (() => {
  const at = seamSrc.indexOf("export function reportBrokerFlagUnreadable(");
  if (at === -1) return "";
  const next = seamSrc.indexOf("\nexport ", at + 1);
  return seamSrc.slice(at, next === -1 ? undefined : next);
})();

const FEATURE = reportFlagUnreadableBody.match(/\bfeature:\s*"([^"]+)"/)?.[1];
const OP = reportFlagUnreadableBody.match(/\bop:\s*"([^"]+)"/)?.[1];

const expectedGroups = (
  feature = FEATURE,
  op = OP,
  mirrorValue: string | null = "1",
): Group[] => [
  {
    logic: "all",
    conditions: [
      { key: "feature", match: "eq", value: feature ?? "" },
      { key: "op", match: "eq", value: op ?? "" },
      ...(mirrorValue !== null ? [{ key: "mirror", match: "eq", value: mirrorValue }] : []),
    ],
    actions: ["email:issue_owners:ActiveMembers"],
  },
];

function flagUnreadableRuleViolations(tf: string): string[] {
  const rule = parseRule(tf, RULE_LABEL);
  const out = shapeViolations(rule, RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY });
  if (!rule) return out;
  if (!/monitor_ids\s*=\s*\[\s*data\.sentry_project_issue_stream_monitor\.web_platform\.id\s*\]/.test(rule.block)) {
    out.push("missing web_platform issue-stream monitor_ids binding");
  }
  if (JSON.stringify(canonGroups(rule.groups)) !== JSON.stringify(canonGroups(expectedGroups()))) {
    out.push(`groups ${JSON.stringify(rule.groups)}`);
  }
  return out;
}

function flagUnreadableEmitterSites(files: ReadonlyArray<{ file: string; text: string }>): string[] {
  return files.flatMap(({ file, text }) => [...text.matchAll(/\bop:\s*["'`]flag-unreadable["'`]/g)].map(() => file));
}

function serverTsSources(): Array<{ file: string; text: string }> {
  const walk = (dir: string): string[] =>
    readdirSync(join(APP_ROOT, dir), { withFileTypes: true }).flatMap((e) =>
      e.isDirectory() ? walk(`${dir}/${e.name}`) : e.name.endsWith(".ts") ? [`${dir}/${e.name}`] : [],
    );
  return walk("server").map((file) => ({ file, text: read(file) }));
}

function referenceDriftViolations(ref: (ReferenceRule & { detectorIds?: string[] }) | undefined, rule: Rule | null): string[] {
  const out: string[] = [];
  if (!ref) return [`missing alert-reference.json entry for ${RULE_NAME}`];
  if (!rule) return [`missing .tf rule ${RULE_LABEL}`];
  if (ref.name !== RULE_NAME) out.push(`name ${ref.name} != ${RULE_NAME}`);
  if (ref.enabled !== true) out.push(`enabled ${String(ref.enabled)}`);
  if (ref.frequency !== FREQUENCY) out.push(`frequency ${ref.frequency} != ${FREQUENCY}`);
  if (JSON.stringify(ref.detectorIds) !== JSON.stringify(["1213799"])) {
    out.push(`detectorIds ${JSON.stringify(ref.detectorIds)} != ["1213799"]`);
  }
  if (ref.triggerConditions.length !== 0) out.push(`triggerConditions ${JSON.stringify(ref.triggerConditions)}`);
  if (ref.triggerLogicType !== "single") out.push(`triggerLogicType ${ref.triggerLogicType} != single`);
  if (JSON.stringify(canonGroups(referenceGroups(ref))) !== JSON.stringify(canonGroups(rule.groups))) {
    out.push(`groups mismatch between alert-reference.json and ${RULE_LABEL}`);
  }
  return out;
}

const tf = issueAlertsTf();
const serverSources = serverTsSources();

describe("egress-chain-flag-unreadable: the emitter", () => {
  it("reportBrokerFlagUnreadable emits mirrorWithDebounce(null, ...) with feature egress-chain, op flag-unreadable, mirror/subreason tags, flagsmith_configured extra, and per-mirror/subreason fingerprint", () => {
    expect(reportFlagUnreadableBody).not.toBe("");
    expect(FEATURE).toBe("egress-chain");
    expect(OP).toBe("flag-unreadable");
    expect(reportFlagUnreadableBody).toMatch(/if\s*\(mirror\)\s*mirrorWithDebounce\(\s*null,\s*ctx,/);
    expect(reportFlagUnreadableBody).toMatch(/else\s+mirrorWarnWithDebounce\(\s*null,\s*ctx,/);
    expect(reportFlagUnreadableBody).toMatch(/tags:\s*\{\s*mirror:\s*mirror\s*\?\s*"1"\s*:\s*"0",\s*subreason\s*\}/);
    expect(reportFlagUnreadableBody).toMatch(/extra:\s*\{\s*flagsmith_configured:\s*flagsmithConfigured\s*\}/);
    expect(reportFlagUnreadableBody).toMatch(/fingerprint:\s*\["egress-chain-flag-unreadable",\s*mirror\s*\?\s*"mirror-1"\s*:\s*"mirror-0",\s*subreason\]/);
  });

  it("is the sole op: flag-unreadable emitter across apps/web-platform/server/", () => {
    expect(flagUnreadableEmitterSites(serverSources)).toEqual([SEAM_REL]);
  });
});

describe("egress-chain-flag-unreadable: the rule (Guard 1)", () => {
  it("routes feature + op + mirror eq 1 with an empty trigger group at frequency 55", () => {
    expect(flagUnreadableRuleViolations(tf)).toEqual([]);
  });

  it("admits mirror=1 events (both subreasons) and rejects mirror=0, missing mirror, and other feature/op tags", () => {
    const rule = parseRule(tf, RULE_LABEL);
    expect(rule?.groups).toHaveLength(1);
    const [group] = rule!.groups;
    expect(groupAdmits(group, { feature: FEATURE, op: OP, mirror: "1", subreason: "read-failed" })).toBe(true);
    expect(groupAdmits(group, { feature: FEATURE, op: OP, mirror: "1", subreason: "fell-back" })).toBe(true);
    expect(groupAdmits(group, { feature: FEATURE, op: OP, mirror: "0", subreason: "read-failed" })).toBe(false);
    expect(groupAdmits(group, { feature: FEATURE, op: OP, subreason: "read-failed" })).toBe(false);
    expect(groupAdmits(group, { feature: FEATURE, op: "chain-refused", mirror: "1" })).toBe(false);
    expect(groupAdmits(group, { feature: "other", op: OP, mirror: "1" })).toBe(false);
  });

  it("frequency_minutes 55 is declared once root-wide", () => {
    expect(frequencies(allSentryTf()).filter((f) => f === FREQUENCY)).toHaveLength(1);
  });

  it("the committed alert-reference.json entry equals the .tf rule", () => {
    const r = alertReference()[RULE_NAME];
    const rule = parseRule(tf, RULE_LABEL);
    expect(referenceDriftViolations(r, rule)).toEqual([]);
  });
});

describe("egress-chain-flag-unreadable: Guard 1 negative controls (each must go RED)", () => {
  const render = (over: { triggers?: string; groups?: Group[]; frequency?: number }) =>
    renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: expectedGroups(), ...over });

  it("row 1a: adding lifecycle trigger_conditions (first_seen_event / reappeared / regression) goes RED", () => {
    expect(flagUnreadableRuleViolations(render({ triggers: LIFECYCLE_ONLY_TRIGGERS }))).not.toEqual([]);
  });

  it("row 1b: adding event_frequency_count in trigger_conditions (Guard 5 / #13559) goes RED", () => {
    const freqTrigger = `[\n    { event_frequency_count = { interval = "1h", value = 0 } },\n  ]`;
    expect(flagUnreadableRuleViolations(render({ triggers: freqTrigger }))).not.toEqual([]);
  });

  it("row 2a: dropping mirror eq 1 from action_filters admits mirror=0 and goes RED", () => {
    const withoutMirror = render({ groups: expectedGroups(FEATURE, OP, null) });
    expect(flagUnreadableRuleViolations(withoutMirror)).not.toEqual([]);
    const parsed = parseRule(withoutMirror, RULE_LABEL)!;
    expect(groupAdmits(parsed.groups[0]!, { feature: FEATURE, op: OP, mirror: "0" })).toBe(true);
  });

  it("row 2b: changing mirror eq 1 to mirror eq 0 goes RED", () => {
    const mirrorZero = render({ groups: expectedGroups(FEATURE, OP, "0") });
    expect(flagUnreadableRuleViolations(mirrorZero)).not.toEqual([]);
    const parsed = parseRule(mirrorZero, RULE_LABEL)!;
    expect(groupAdmits(parsed.groups[0]!, { feature: FEATURE, op: OP, mirror: "0" })).toBe(true);
    expect(groupAdmits(parsed.groups[0]!, { feature: FEATURE, op: OP, mirror: "1" })).toBe(false);
  });

  it("row 3: duplicating frequency_minutes = 55 on a second rule goes RED", () => {
    const duplicated = `${allSentryTf()}\n${renderRule("duplicate_rule", { name: "duplicate-rule", frequency: FREQUENCY, groups: expectedGroups() })}`;
    expect(frequencies(duplicated).filter((f) => f === FREQUENCY).length).toBeGreaterThan(1);
  });

  it("row 4: adding a second op: flag-unreadable emitter in another server/*.ts file after the compliant one goes RED", () => {
    const augmented = [...serverSources, { file: "server/rogue-emitter.ts", text: 'const x = { feature: "egress-chain", op: "flag-unreadable" };' }];
    expect(flagUnreadableEmitterSites(augmented)).not.toEqual([SEAM_REL]);
    expect(flagUnreadableEmitterSites(augmented)).toEqual([SEAM_REL, "server/rogue-emitter.ts"]);
  });

  it("row 5a: removing egress-chain-flag-unreadable from alert-reference.json goes RED", () => {
    const compliantRule = parseRule(render({}), RULE_LABEL);
    expect(referenceDriftViolations(undefined, compliantRule)).toEqual([`missing alert-reference.json entry for ${RULE_NAME}`]);
  });

  it("row 5b: drifting alert-reference.json actionFilters or detectorIds goes RED", () => {
    const compliantRule = parseRule(render({}), RULE_LABEL);
    const driftedRef = {
      name: RULE_NAME,
      enabled: true,
      frequency: FREQUENCY,
      detectorIds: [],
      triggerConditions: [],
      triggerLogicType: "single",
      actionFilters: [
        {
          logicType: "all",
          conditions: [
            { type: "tagged_event", comparison: { key: "feature", match: "eq", value: "egress-chain" } },
            { type: "tagged_event", comparison: { key: "op", match: "eq", value: "flag-unreadable" } },
            { type: "tagged_event", comparison: { key: "mirror", match: "eq", value: "0" } },
          ],
          actions: [{ type: "email", targetType: "issue_owners", fallthroughType: "ActiveMembers" }],
        },
      ],
    };
    const errs = referenceDriftViolations(driftedRef, compliantRule);
    expect(errs.some((e) => e.includes("detectorIds"))).toBe(true);
    expect(errs.some((e) => e.includes("groups mismatch"))).toBe(true);
  });

  it("row 6 (must-PASS non-canonical input): reordering mirror, op, feature inside the same all group still passes", () => {
    const reordered: Group[] = [
      {
        logic: "all",
        conditions: [
          { key: "mirror", match: "eq", value: "1" },
          { key: "op", match: "eq", value: OP ?? "" },
          { key: "feature", match: "eq", value: FEATURE ?? "" },
        ],
        actions: ["email:issue_owners:ActiveMembers"],
      },
    ];
    expect(flagUnreadableRuleViolations(render({ groups: reordered }))).toEqual([]);
  });
});
