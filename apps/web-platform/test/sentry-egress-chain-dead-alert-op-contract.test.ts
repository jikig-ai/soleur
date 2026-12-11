import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { CHAIN_DEAD_STAGES } from "@/server/egress-chain";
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

// #11637 PR-3b2 (CTO G9, G6, F3, R16; AC-A10c): the cross-artifact contract of the egress-chain-dead alert.
//
// `markChainDead` (server/egress-chain.ts) is the one emitter: reportSilentFallback(null, { feature: "egress-chain",
// op: "egress-chain-dead", tags: { stage }, fingerprint: ["egress-chain-dead", stage] }), ERROR level, a message event.
// The rule filters on feature + op only, never on `stage`, so a stage added to CHAIN_DEAD_STAGES cannot go dark; the
// per-stage fingerprint makes each stage its own issue, and the empty trigger group pages every event of an open issue,
// throttled by frequency_minutes 51. The emitter literals are read from the code, not restated.

const RULE_LABEL = "egress_chain_dead";
const RULE_NAME = "egress-chain-dead";
const FREQUENCY = 51;

const read = (rel: string): string => stripComments(readFileSync(join(APP_ROOT, rel), "utf8"), rel);
const chainSrc = read("server/egress-chain.ts");
const observability = read("server/observability.ts");

/** The markChainDead body, from its signature to the next top-level `export function`. */
const markChainDeadBody = (() => {
  const at = chainSrc.indexOf("export function markChainDead(");
  if (at === -1) return "";
  const next = chainSrc.indexOf("\nexport ", at + 1);
  return chainSrc.slice(at, next === -1 ? undefined : next);
})();

/** The emitter's reportSilentFallback call, its first argument and its feature/op literals. */
const EMIT = markChainDeadBody.match(/reportSilentFallback\(\s*([^,]+?)\s*,\s*\{\s*feature:\s*"([^"]+)",\s*op:\s*"([^"]+)",/);
const FEATURE = EMIT?.[2];
const OP = EMIT?.[3];

const expectedGroups = (feature = FEATURE, op = OP): Group[] => [
  {
    logic: "all",
    conditions: [
      { key: "feature", match: "eq", value: feature ?? "" },
      { key: "op", match: "eq", value: op ?? "" },
    ],
    actions: ["email:issue_owners:ActiveMembers"],
  },
];

function chainDeadRuleViolations(tf: string): string[] {
  const rule = parseRule(tf, RULE_LABEL);
  const out = shapeViolations(rule, RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY });
  if (!rule) return out;
  if (JSON.stringify(rule.groups) !== JSON.stringify(expectedGroups())) out.push(`groups ${JSON.stringify(rule.groups)}`);
  return out;
}

const tf = issueAlertsTf();

describe("egress-chain-dead: the emitter", () => {
  it("markChainDead reports through reportSilentFallback with a literal null first argument (an Error would let the pino mirror steal the capture, untagged)", () => {
    expect(markChainDeadBody).not.toBe("");
    expect(EMIT?.[1]).toBe("null");
    expect(FEATURE).toBe("egress-chain");
    expect(OP).toBe(RULE_NAME);
  });

  it("tags the stage and fingerprints per stage; no id in a tag (CLO L6)", () => {
    expect(markChainDeadBody).toMatch(/tags:\s*\{\s*stage\s*\},/);
    expect(markChainDeadBody).toMatch(/fingerprint:\s*\["egress-chain-dead",\s*stage\],/);
    expect(CHAIN_DEAD_STAGES.length).toBeGreaterThan(0);
  });

  it("fires only for a chain found live (F3): the state guard precedes the report", () => {
    const guard = markChainDeadBody.search(/rec\.state\s*!==\s*"live"/);
    const report = markChainDeadBody.indexOf("reportSilentFallback(");
    expect(guard).toBeGreaterThan(-1);
    expect(report).toBeGreaterThan(guard);
  });

  it("is the only emitter of the op in the server tree", () => {
    const walk = (dir: string): string[] =>
      readdirSync(join(APP_ROOT, dir), { withFileTypes: true }).flatMap((e) =>
        e.isDirectory() ? walk(`${dir}/${e.name}`) : e.name.endsWith(".ts") ? [`${dir}/${e.name}`] : [],
      );
    const sites = walk("server").flatMap((f) => [...read(f).matchAll(/\bop:\s*"egress-chain-dead"/g)].map(() => f));
    // the Sentry report and the SOLEUR_EGRESS_CHAIN_DEAD pino line, both in markChainDead
    expect(sites).toEqual(["server/egress-chain.ts", "server/egress-chain.ts"]);
    expect([...markChainDeadBody.matchAll(/\bop:\s*"egress-chain-dead"/g)]).toHaveLength(2);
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

describe("egress-chain-dead: the rule", () => {
  it("routes feature + op (never stage) with an empty trigger group at frequency 51", () => {
    expect(chainDeadRuleViolations(tf)).toEqual([]);
    expect(parseRule(tf, RULE_LABEL)?.groups.flatMap((g) => g.conditions.map((c) => c.key))).not.toContain("stage");
  });

  it("frequency_minutes 51 is declared once root-wide", () => {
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

describe("egress-chain-dead: negative controls (each must go RED)", () => {
  const render = (over: { triggers?: string; groups?: Group[] }) =>
    renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: expectedGroups(), ...over });

  it("must-pass: the synthesized compliant block", () => {
    expect(chainDeadRuleViolations(render({}))).toEqual([]);
  });

  it("an empty .tf parses no rule", () => {
    expect(chainDeadRuleViolations("")).not.toEqual([]);
  });

  it("a lifecycle-only trigger group", () => {
    expect(chainDeadRuleViolations(render({ triggers: LIFECYCLE_ONLY_TRIGGERS }))).not.toEqual([]);
  });

  it("an op that is not the emitter's", () => {
    expect(chainDeadRuleViolations(render({ groups: expectedGroups(FEATURE, "chain-dead") }))).not.toEqual([]);
  });
});
