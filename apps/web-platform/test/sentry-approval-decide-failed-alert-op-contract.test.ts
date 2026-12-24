import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { APPROVAL_OPS } from "@/server/approval/ops";
import { stripComments } from "./approval/source-scan";
import {
  APP_ROOT,
  LIFECYCLE_ONLY_TRIGGERS,
  alertReference,
  allSentryTf,
  canonGroups,
  frequencies,
  issueAlertsTf,
  parseRule,
  referenceGroups,
  renderRule,
  shapeViolations,
  type Group,
} from "./helpers/sentry-alert-rule";

// #14596: the cross-artifact contract of the approval-decide-failed alert. One rule routes the two reports of a decision
// that was not recorded: the browser's (lib/approval-decide-client.ts) and the server's (APPROVAL_OPS.decideFailed). The
// literals are read from the source, so a rename on either side fails here instead of silencing the rule.

const RULE_LABEL = "approval_decide_failed";
const RULE_NAME = "approval-decide-failed";
const FREQUENCY = 57;

const read = (rel: string): string => stripComments(readFileSync(join(APP_ROOT, rel), "utf8"), rel);
const SERVER_FEATURE = read("server/approval/ops.ts").match(/^const FEATURE = "([^"]+)";$/m)?.[1];
const clientReports = [...read("lib/approval-decide-client.ts").matchAll(/warnSilentFallback\(null,\s*\{\s*feature:\s*"([^"]+)",\s*op:\s*"([^"]+)"/g)].map((m) => ({ feature: m[1], op: m[2] }));

const expectedGroups = (ops = `${clientReports[0]?.op},${APPROVAL_OPS.decideFailed.op}`): Group[] => [
  {
    logic: "all",
    conditions: [
      { key: "feature", match: "eq", value: SERVER_FEATURE ?? "" },
      { key: "op", match: "in", value: ops },
    ],
    actions: ["email:issue_owners:ActiveMembers"],
  },
];

function violations(tf: string): string[] {
  const rule = parseRule(tf, RULE_LABEL);
  const out = shapeViolations(rule, RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY });
  if (rule && JSON.stringify(rule.groups) !== JSON.stringify(expectedGroups())) out.push(`groups ${JSON.stringify(rule.groups)}`);
  return out;
}

const tf = issueAlertsTf();

describe("approval-decide-failed", () => {
  it("the browser client has one report site, under the server's feature and its own op", () => {
    expect(SERVER_FEATURE).toBe("approval-queue");
    expect(clientReports).toEqual([{ feature: SERVER_FEATURE, op: "approval-decide-client-failed" }]);
  });

  it("the rule routes exactly the browser's op and the server's, with an empty trigger group at frequency 57", () => {
    expect(violations(tf)).toEqual([]);
    expect(frequencies(allSentryTf()).filter((f) => f === FREQUENCY)).toHaveLength(1);
  });

  it("the committed alert-reference.json entry equals the .tf rule", () => {
    const r = alertReference()[RULE_NAME];
    expect(r).toMatchObject({ name: RULE_NAME, enabled: true, frequency: FREQUENCY, triggerConditions: [], triggerLogicType: "single" });
    expect(canonGroups(referenceGroups(r))).toEqual(canonGroups(parseRule(tf, RULE_LABEL)?.groups));
  });

  it("negative controls: each wrong rule is refused, the synthesized right one is not", () => {
    const render = (over: { triggers?: string; groups?: Group[] }) => renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: expectedGroups(), ...over });
    expect(violations(render({}))).toEqual([]);
    expect(violations("")).not.toEqual([]);
    expect(violations(render({ triggers: LIFECYCLE_ONLY_TRIGGERS }))).not.toEqual([]);
    expect(violations(render({ groups: expectedGroups(APPROVAL_OPS.decideFailed.op) }))).not.toEqual([]);
    expect(violations(render({ groups: expectedGroups(`${clientReports[0]?.op},${APPROVAL_OPS.decideRefused.op}`) }))).not.toEqual([]);
  });
});
