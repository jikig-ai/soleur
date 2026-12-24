import { readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ warn: vi.fn(), report: vi.fn() }));
vi.mock("@/server/observability", () => ({ warnSilentFallback: h.warn, reportSilentFallback: h.report }));
vi.mock("@/server/logger", () => ({ default: { warn: vi.fn(), info: vi.fn() }, createChildLogger: () => ({ warn: vi.fn(), info: vi.fn() }) }));

import { APPROVAL_OPS, LEGAL_OPS, reportApprovalOp, type ApprovalOp } from "@/server/approval/ops";
import { stripComments } from "./approval/source-scan";
import {
  APP_ROOT,
  LIFECYCLE_ONLY_TRIGGERS,
  alertReference,
  canonGroups,
  allSentryTf,
  frequencies,
  issueAlertsTf,
  parseRule,
  referenceGroups,
  renderRule,
  shapeViolations,
  type Group,
} from "./helpers/sentry-alert-rule";

// #11637 PR-3b2 (CTO G9, CLO L6; AC-A10a): the cross-artifact contract of the approval-vend-unshown alert.
//
// AP409 (a vend approve whose card did not show the current request) reports APPROVAL_OPS.vendUnshown through
// reportApprovalOp -> warnSilentFallback(null, ...): a message event with one static message, so without a fingerprint
// every row would share one Sentry issue and the rule would page once per frequency window for all rows together. The
// op carries `fingerprintBy: "approvalId"` (the only op with that value), so the event's fingerprint is
// ["approval-vend-unshown", approvalId]: one issue per row, counted per row. The approval id is a row UUID (CLO L6: an
// existing B-4 field); anything that is not a UUID gets no fingerprint. The rule filters on feature + op with an empty
// trigger group at frequency_minutes 53.

const RULE_LABEL = "approval_vend_unshown";
const RULE_NAME = "approval-vend-unshown";
const FREQUENCY = 53;
const ROW = "00000000-0000-4000-8000-00000000a409";

const read = (rel: string): string => stripComments(readFileSync(join(APP_ROOT, rel), "utf8"), rel);
const opsSrc = read("server/approval/ops.ts");
const FEATURE = opsSrc.match(/^const FEATURE = "([^"]+)";$/m)?.[1];

const expectedGroups = (feature = FEATURE, op: string = APPROVAL_OPS.vendUnshown.op): Group[] => [
  {
    logic: "all",
    conditions: [
      { key: "feature", match: "eq", value: feature ?? "" },
      { key: "op", match: "eq", value: op },
    ],
    actions: ["email:issue_owners:ActiveMembers"],
  },
];

function unshownRuleViolations(tf: string): string[] {
  const rule = parseRule(tf, RULE_LABEL);
  const out = shapeViolations(rule, RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY });
  if (!rule) return out;
  if (JSON.stringify(rule.groups) !== JSON.stringify(expectedGroups())) out.push(`groups ${JSON.stringify(rule.groups)}`);
  return out;
}

const tf = issueAlertsTf();

beforeEach(() => {
  h.warn.mockClear();
  h.report.mockClear();
});

describe("approval-vend-unshown: the op and its emitter", () => {
  it("is registered at warn level with its own op and message, and is the only op that fingerprints by approval id", () => {
    const def: ApprovalOp = APPROVAL_OPS.vendUnshown;
    expect(def.op).toBe(RULE_NAME);
    expect(def.level).toBe("warn");
    expect(def.fingerprintBy).toBe("approvalId");
    const all: ApprovalOp[] = [...Object.values(APPROVAL_OPS), ...Object.values(LEGAL_OPS)];
    expect(all.filter((o) => o.op === def.op)).toHaveLength(1);
    expect(all.filter((o) => o.message === def.message)).toHaveLength(1);
    expect(all.filter((o) => o.fingerprintBy === "approvalId").map((o) => o.op)).toEqual([RULE_NAME]);
  });

  it("reportApprovalOp sends it through warnSilentFallback(null, ...) with feature, op, the approval_id tag and the per-row fingerprint", () => {
    reportApprovalOp("vendUnshown", new Error("AP409"), { approvalId: ROW, conversationId: ROW, userId: "u-1" });
    expect(h.report).not.toHaveBeenCalled();
    expect(h.warn).toHaveBeenCalledTimes(1);
    const [first, options] = h.warn.mock.calls[0] as [unknown, Record<string, unknown>];
    expect(first).toBeNull();
    expect(options).toMatchObject({ feature: FEATURE, op: RULE_NAME, tags: { approval_id: ROW }, fingerprint: [RULE_NAME, ROW] });
  });

  it("no approval id, or one that is not a UUID, means no fingerprint (an issue key is never free text)", () => {
    reportApprovalOp("vendUnshown", null, {});
    reportApprovalOp("vendUnshown", null, { approvalId: "/repos/canary" });
    for (const [, options] of h.warn.mock.calls as [unknown, Record<string, unknown>][]) expect(options).not.toHaveProperty("fingerprint");
  });

  it("an op without fingerprintBy keeps Sentry's default grouping even with an approval id", () => {
    reportApprovalOp("consumeRejected", null, { approvalId: ROW });
    expect(h.warn.mock.calls[0]?.[1]).not.toHaveProperty("fingerprint");
  });

  it("both AP409 call sites pass the approval id", () => {
    for (const [file, arg] of [
      ["server/ws-handler.ts", "msg.approvalId"],
      ["app/api/approvals/[id]/decide/route.ts", "id"],
    ] as const) {
      const sites = [...read(file).matchAll(/reportApprovalOp\("vendUnshown",\s*err,\s*\{\s*approvalId:\s*([\w.]+)/g)].map((m) => m[1]);
      expect(sites, file).toEqual([arg]);
    }
  });
});

describe("approval-vend-unshown: the rule", () => {
  it("routes the registry's feature and op with an empty trigger group at frequency 53", () => {
    expect(FEATURE).toBe("approval-queue");
    expect(unshownRuleViolations(tf)).toEqual([]);
  });

  it("frequency_minutes 53 is declared once root-wide", () => {
    expect(frequencies(allSentryTf()).filter((f) => f === FREQUENCY)).toHaveLength(1);
  });

  it("the committed alert-reference.json entry equals the .tf rule", () => {
    const r = alertReference()[RULE_NAME];
    expect(r).toBeDefined();
    expect(r.name).toBe(RULE_NAME);
    expect(r.enabled).toBe(true);
    expect(r.frequency).toBe(FREQUENCY);
    expect(r.triggerConditions).toEqual([]);
    expect(r.triggerLogicType).toBe("single");
    expect(canonGroups(referenceGroups(r))).toEqual(canonGroups(parseRule(tf, RULE_LABEL)?.groups));
  });
});

describe("approval-vend-unshown: negative controls (each must go RED)", () => {
  const render = (over: { triggers?: string; groups?: Group[] }) =>
    renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: expectedGroups(), ...over });

  it("must-pass: the synthesized compliant block", () => {
    expect(unshownRuleViolations(render({}))).toEqual([]);
  });

  it("an empty .tf parses no rule", () => {
    expect(unshownRuleViolations("")).not.toEqual([]);
  });

  it("a lifecycle-only trigger group (the second unshown row in an open issue would not page)", () => {
    expect(unshownRuleViolations(render({ triggers: LIFECYCLE_ONLY_TRIGGERS }))).not.toEqual([]);
  });

  it("the gate's other op in the filter", () => {
    expect(unshownRuleViolations(render({ groups: expectedGroups(FEATURE, APPROVAL_OPS.consumeRejected.op) }))).not.toEqual([]);
  });
});
