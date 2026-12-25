import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { CHAIN_REFUSED_STAGES } from "@/server/egress-chain";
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

// #11637 PR-3c / #13946 item 6 (CTO T5, Guard 4, AC-S13946): the cross-artifact contract of the egress-chain-refused alert.
//
// `reportEgressChainRefused` (server/egress-chain.ts) is the one emitter: reportSilentFallback(null, { feature: "egress-chain",
// op: "chain-refused", tags: { stage }, fingerprint: ["egress-chain-refused", stage] }), ERROR level, a message event.
// `scope-empty`, `web-off`, and `flag-unreadable` are pino info lines only. `b1-refused` and `repository-fork-network` reach
// Sentry for diagnosis but MUST NOT page (non-paging policy refusals). Only `mint-failed` and `spawn-failed` page, via a
// single `all` group with an empty trigger group (`trigger_conditions = []`), throttled per stage issue by root-wide unique `frequency_minutes = 54`.

const RULE_LABEL = "egress_chain_refused";
const RULE_NAME = "egress-chain-refused";
const FREQUENCY = 54;
const ALERTED_STAGES = ["mint-failed", "spawn-failed"] as const;
const NON_ALERTED_STAGES = CHAIN_REFUSED_STAGES.filter((s) => !(ALERTED_STAGES as readonly string[]).includes(s));

const read = (rel: string): string => stripComments(readFileSync(join(APP_ROOT, rel), "utf8"), rel);
const chainSrc = read("server/egress-chain.ts");
const observability = read("server/observability.ts");

/** The reportEgressChainRefused body, from its signature to the next top-level `export function`. */
const reportChainRefusedBody = (() => {
  const at = chainSrc.indexOf("export function reportEgressChainRefused(");
  if (at === -1) return "";
  const next = chainSrc.indexOf("\nexport ", at + 1);
  return chainSrc.slice(at, next === -1 ? undefined : next);
})();

/** The emitter's reportSilentFallback call, its first argument and its feature/op literals. */
const EMIT = reportChainRefusedBody.match(/reportSilentFallback\(\s*([^,]+?)\s*,\s*\{\s*feature:\s*"([^"]+)",\s*op:\s*"([^"]+)",/);
const FEATURE = EMIT?.[2];
const OP = EMIT?.[3];

const expectedGroups = (
  feature = FEATURE,
  op = OP,
  stages: readonly string[] = ALERTED_STAGES,
): Group[] => [
  {
    logic: "all",
    conditions: [
      { key: "feature", match: "eq", value: feature ?? "" },
      { key: "op", match: "eq", value: op ?? "" },
      { key: "stage", match: "in", value: stages.join(",") },
    ],
    actions: ["email:issue_owners:ActiveMembers"],
  },
];

function chainRefusedRuleViolations(tf: string): string[] {
  const rule = parseRule(tf, RULE_LABEL);
  const out = shapeViolations(rule, RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY });
  if (!rule) return out;
  if (JSON.stringify(canonGroups(rule.groups)) !== JSON.stringify(canonGroups(expectedGroups()))) {
    out.push(`groups ${JSON.stringify(rule.groups)}`);
  }
  return out;
}

function emitterHasPerStageFingerprint(body: string): boolean {
  return /fingerprint:\s*\["egress-chain-refused",\s*stage\],/.test(body);
}

function referenceDriftViolations(ref: ReferenceRule | undefined, rule: Rule | null): string[] {
  const out: string[] = [];
  if (!ref) return [`missing alert-reference.json entry for ${RULE_NAME}`];
  if (!rule) return [`missing .tf rule ${RULE_LABEL}`];
  if (ref.name !== RULE_NAME) out.push(`name ${ref.name} != ${RULE_NAME}`);
  if (ref.enabled !== true) out.push(`enabled ${String(ref.enabled)}`);
  if (ref.frequency !== FREQUENCY) out.push(`frequency ${ref.frequency} != ${FREQUENCY}`);
  if (ref.triggerConditions.length !== 0) out.push(`triggerConditions ${JSON.stringify(ref.triggerConditions)}`);
  if (ref.triggerLogicType !== "single") out.push(`triggerLogicType ${ref.triggerLogicType} != single`);
  if (JSON.stringify(canonGroups(referenceGroups(ref))) !== JSON.stringify(canonGroups(rule.groups))) {
    out.push(`groups mismatch between alert-reference.json and ${RULE_LABEL}`);
  }
  return out;
}

const tf = issueAlertsTf();

describe("egress-chain-refused: the emitter", () => {
  it("reportEgressChainRefused reports through reportSilentFallback with a literal null first argument (an Error would let the pino mirror steal the capture, untagged)", () => {
    expect(reportChainRefusedBody).not.toBe("");
    expect(EMIT?.[1]).toBe("null");
    expect(FEATURE).toBe("egress-chain");
    expect(OP).toBe("chain-refused");
  });

  it("tags the stage and fingerprints per stage so non-paging b1-refused cannot starve mint-failed/spawn-failed (CTO T5, CLO L6)", () => {
    expect(reportChainRefusedBody).toMatch(/tags:\s*\{\s*stage\s*\},/);
    expect(emitterHasPerStageFingerprint(reportChainRefusedBody)).toBe(true);
    for (const s of ALERTED_STAGES) expect(CHAIN_REFUSED_STAGES as readonly string[]).toContain(s);
    // Exact, so a new stage fails here until someone decides whether it pages.
    expect([...NON_ALERTED_STAGES].sort()).toEqual(["b1-refused", "flag-unreadable", "repository-fork-network", "scope-empty", "web-off"]);
  });

  it("keeps scope-empty, web-off, and flag-unreadable on the pino-only return branch before reportSilentFallback", () => {
    const pinoGuard = reportChainRefusedBody.search(/stage\s*===\s*"scope-empty"\s*\|\|\s*stage\s*===\s*"web-off"\s*\|\|\s*stage\s*===\s*"flag-unreadable"/);
    const report = reportChainRefusedBody.indexOf("reportSilentFallback(");
    expect(pinoGuard).toBeGreaterThan(-1);
    expect(report).toBeGreaterThan(pinoGuard);
  });

  it("is the only emitter of the op in the server tree", () => {
    const walk = (dir: string): string[] =>
      readdirSync(join(APP_ROOT, dir), { withFileTypes: true }).flatMap((e) =>
        e.isDirectory() ? walk(`${dir}/${e.name}`) : e.name.endsWith(".ts") ? [`${dir}/${e.name}`] : [],
      );
    const sites = walk("server").flatMap((f) => [...read(f).matchAll(/\bop:\s*"chain-refused"/g)].map(() => f));
    // the pino-only log.info line and the Sentry reportSilentFallback call, both in reportEgressChainRefused
    expect(sites).toEqual(["server/egress-chain.ts", "server/egress-chain.ts"]);
    expect([...reportChainRefusedBody.matchAll(/\bop:\s*"chain-refused"/g)]).toHaveLength(2);
  });

  it("reportSilentFallback sends a message event at ERROR level carrying the fingerprint, and keeps the `, user }` shorthand last in its error arm", () => {
    const body = observability.slice(observability.indexOf("export function reportSilentFallback"), observability.indexOf("export function warnSilentFallback"));
    expect(body).not.toBe("");
    const elseAt = body.indexOf("} else if");
    const errorArm = body.slice(0, elseAt);
    const messageArm = body.slice(elseAt);
    expect(errorArm).toMatch(/Sentry\.captureException\(err,\s*\{[^}]*\.\.\.\(fingerprint \? \{ fingerprint \} : \{\}\),\s*user\s*\}/);
    expect(messageArm).toMatch(/Sentry\.captureMessage\(safeMessage,\s*\{\s*level:\s*"error",/);
    expect(messageArm).toMatch(/\.\.\.\(fingerprint \? \{ fingerprint \} : \{\}\)/);
  });
});

describe("egress-chain-refused: the rule (Guard 4)", () => {
  it("routes feature + op + stage in mint-failed,spawn-failed with an empty trigger group at frequency 54", () => {
    expect(chainRefusedRuleViolations(tf)).toEqual([]);
  });

  it("admits mint-failed and spawn-failed and rejects b1-refused and every other non-alerted stage", () => {
    const rule = parseRule(tf, RULE_LABEL);
    expect(rule?.groups).toHaveLength(1);
    const [group] = rule!.groups;
    for (const stage of ALERTED_STAGES) {
      expect(groupAdmits(group, { feature: FEATURE, op: OP, stage }), stage).toBe(true);
    }
    for (const stage of NON_ALERTED_STAGES) {
      expect(groupAdmits(group, { feature: FEATURE, op: OP, stage }), stage).toBe(false);
    }
    expect(groupAdmits(group, { feature: FEATURE, op: "egress-chain-dead", stage: "mint-failed" })).toBe(false);
    expect(groupAdmits(group, { feature: "other", op: OP, stage: "spawn-failed" })).toBe(false);
    expect(groupAdmits(group, { feature: FEATURE, op: OP })).toBe(false);
  });

  it("frequency_minutes 54 is declared once root-wide", () => {
    expect(frequencies(allSentryTf()).filter((f) => f === FREQUENCY)).toHaveLength(1);
  });

  it("the committed alert-reference.json entry equals the .tf rule", () => {
    const r = alertReference()[RULE_NAME];
    const rule = parseRule(tf, RULE_LABEL);
    expect(referenceDriftViolations(r, rule)).toEqual([]);
  });
});

describe("egress-chain-refused: Guard 4 negative controls (each must go RED)", () => {
  const render = (over: { triggers?: string; groups?: Group[]; frequency?: number }) =>
    renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: expectedGroups(), ...over });

  it("must-pass: the synthesized compliant block", () => {
    expect(chainRefusedRuleViolations(render({}))).toEqual([]);
  });

  it("1a. an empty .tf parses no rule", () => {
    expect(chainRefusedRuleViolations("")).not.toEqual([]);
    expect(parseRule("", RULE_LABEL)).toBeNull();
  });

  it("1b. a lifecycle-only trigger group", () => {
    expect(chainRefusedRuleViolations(render({ triggers: LIFECYCLE_ONLY_TRIGGERS }))).not.toEqual([]);
  });

  it("2a. including b1-refused in the stage filter", () => {
    expect(
      chainRefusedRuleViolations(render({ groups: expectedGroups(FEATURE, OP, ["b1-refused", "mint-failed", "spawn-failed"]) })),
    ).not.toEqual([]);
  });

  it("2b. dropping spawn-failed from the stage filter", () => {
    expect(chainRefusedRuleViolations(render({ groups: expectedGroups(FEATURE, OP, ["mint-failed"]) }))).not.toEqual([]);
  });

  it("2c. an op that is not the emitter's", () => {
    expect(chainRefusedRuleViolations(render({ groups: expectedGroups(FEATURE, "egress-chain-dead") }))).not.toEqual([]);
  });

  it("2d. removing the per-stage fingerprint from reportEgressChainRefused", () => {
    const withoutFingerprint = reportChainRefusedBody.replace(/fingerprint:\s*\["egress-chain-refused",\s*stage\],/, "");
    expect(withoutFingerprint).not.toBe(reportChainRefusedBody);
    expect(emitterHasPerStageFingerprint(withoutFingerprint)).toBe(false);
  });

  it("3a. a second sentry_alert sharing frequency_minutes 54 root-wide", () => {
    const duplicated = `${allSentryTf()}\n${renderRule("duplicate_rule", { name: "duplicate-rule", frequency: FREQUENCY, groups: expectedGroups() })}`;
    expect(frequencies(duplicated).filter((f) => f === FREQUENCY).length).toBeGreaterThan(1);
  });

  it("3b. an alert-reference.json entry drifted from the .tf rule", () => {
    const compliantRule = parseRule(render({}), RULE_LABEL);
    const driftedRef: ReferenceRule = {
      name: RULE_NAME,
      enabled: true,
      frequency: FREQUENCY,
      triggerConditions: [],
      triggerLogicType: "single",
      actionFilters: [
        {
          logicType: "all",
          conditions: [
            { type: "tagged_event", comparison: { key: "feature", match: "eq", value: "egress-chain" } },
            { type: "tagged_event", comparison: { key: "op", match: "eq", value: "chain-refused" } },
            { type: "tagged_event", comparison: { key: "stage", match: "in", value: "mint-failed" } },
          ],
          actions: [{ type: "email", targetType: "issue_owners", fallthroughType: "ActiveMembers" }],
        },
      ],
    };
    expect(referenceDriftViolations(driftedRef, compliantRule)).not.toEqual([]);
  });
});
