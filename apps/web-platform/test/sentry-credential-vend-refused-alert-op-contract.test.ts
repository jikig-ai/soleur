import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import {
  VEND_AUDIT_TAGS,
  VEND_REASONS,
  VEND_REFUSED_MESSAGE,
  VEND_RPC_CODES,
  safeVendFields,
  vendRefusalFingerprint,
  VEND_GRAPHQL_SUBREASONS,
} from "@/server/credential-broker/vend-audit-keys";
import { stripComments } from "./approval/source-scan";
import {
  APP_ROOT,
  LIFECYCLE_ONLY_TRIGGERS,
  alertReference,
  canonGroups,
  allSentryTf,
  frequencies,
  groupAdmits,
  issueAlertsTf,
  parseRule,
  referenceGroups,
  renderRule,
  shapeViolations,
  type Group,
} from "./helpers/sentry-alert-rule";

// #11637 PR-3b2 (CTO G9, Guard 3, AC-A10b): the cross-artifact contract of the credential-vend-refused alert.
//
// The refusal event (server/credential-broker/vend-audit.ts `reportVendRefusal`) carries exactly two tags, `reason` and
// `subreason` (CLO B-4: no feature, no op, no id), and a fingerprint per (reason, subreason). One `sentry_alert` routes
// the alerted pairs through five disjoint `all` groups:
//   (a)  reason in approval-unavailable,internal
//   (b1) reason = consume-failed, subreason in the list GENERATED from VEND_RPC_CODES (bare `rpc_error` plus
//        `rpc_error:<code>` per code: `withCode` keeps a code only from that closed set)
//   (b2) reason = consume-failed, subreason = unknown
//   (c)  reason = flag-off, subreason = read-failed
//   (d)  reason = invalid-action, subreason = default-branch-unknown (#14893: it stops every push of the session)
// The expected groups are derived here from the code's own sets, never restated in a second constant, so adding a code
// to VEND_RPC_CODES without the .tf red-lights this suite (Guard 3 row 2). Each row of the Guard 3 mutation matrix is a
// negative control below, and each must go RED.

const RULE_LABEL = "credential_vend_refused";
const RULE_NAME = "credential-vend-refused";
const FREQUENCY = 52;

const ALERTED_REASONS_A = ["approval-unavailable", "internal"] as const;

const rpcErrorList = (codes: readonly string[]): string => ["rpc_error", ...codes.map((c) => `rpc_error:${c}`)].join(",");

/** The four G9 groups, from the code's sets, and the default-branch one (#14893). */
function expectedGroups(codes: readonly string[] = VEND_RPC_CODES): Group[] {
  const email = ["email:issue_owners:ActiveMembers"];
  return [
    { logic: "all", conditions: [{ key: "reason", match: "in", value: ALERTED_REASONS_A.join(",") }], actions: email },
    {
      logic: "all",
      conditions: [
        { key: "reason", match: "eq", value: "consume-failed" },
        { key: "subreason", match: "in", value: rpcErrorList(codes) },
      ],
      actions: email,
    },
    {
      logic: "all",
      conditions: [
        { key: "reason", match: "eq", value: "consume-failed" },
        { key: "subreason", match: "eq", value: "unknown" },
      ],
      actions: email,
    },
    {
      logic: "all",
      conditions: [
        { key: "reason", match: "eq", value: "flag-off" },
        { key: "subreason", match: "eq", value: "read-failed" },
      ],
      actions: email,
    },
    {
      logic: "all",
      conditions: [
        { key: "reason", match: "eq", value: "invalid-action" },
        { key: "subreason", match: "eq", value: "default-branch-unknown" },
      ],
      actions: email,
    },
  ];
}

const canon = (g: Group): string =>
  JSON.stringify({ logic: g.logic, conditions: [...g.conditions].sort((x, y) => x.key.localeCompare(y.key)), actions: g.actions });

/** Every way the rule in `tf` misses Guard 3. Empty means compliant. Group ORDER is free; the group SET is not. */
function vendRuleViolations(tf: string, codes: readonly string[] = VEND_RPC_CODES): string[] {
  const rule = parseRule(tf, RULE_LABEL);
  const out = shapeViolations(rule, RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY });
  if (!rule) return out;
  const want = expectedGroups(codes).map(canon).sort();
  const got = rule.groups.map(canon).sort();
  if (JSON.stringify(got) !== JSON.stringify(want)) out.push(`groups differ from G9: got ${got.join(" | ")}`);
  return out;
}

const tf = issueAlertsTf();
const reference = alertReference();

/** The pairs G9 alerts on (a sample of each group's set, every (b1) value, and a subreason-less (a) refusal). */
const ALERTED: { reason: string; subreason?: string }[] = [
  ...ALERTED_REASONS_A.flatMap((reason) => [{ reason }, { reason, subreason: "unknown" }, { reason, subreason: "exception" }]),
  { reason: "approval-unavailable", subreason: "rpc_error" },
  { reason: "approval-unavailable", subreason: "list-failed:57014" },
  ...rpcErrorList(VEND_RPC_CODES).split(",").map((subreason) => ({ reason: "consume-failed", subreason })),
  { reason: "consume-failed", subreason: "unknown" },
  { reason: "flag-off", subreason: "read-failed" },
  { reason: "invalid-action", subreason: "default-branch-unknown" },
];
/** Refusals that are the system working (AC-A28: never a page), including `no-row`-class answers. */
const NOT_ALERTED: { reason: string; subreason?: string }[] = [
  { reason: "no-approval" },
  { reason: "pending" },
  { reason: "cap" },
  { reason: "denied-recently" },
  { reason: "not-allowlisted" },
  { reason: "session-restart-required", subreason: "flag-off" },
  { reason: "chain-dead" },
  { reason: "flag-off", subreason: "off" },
  { reason: "flag-off", subreason: "fell-back" },
  { reason: "consume-failed", subreason: "not_found" },
  { reason: "consume-failed", subreason: "expired" },
  { reason: "consume-failed", subreason: "already_consumed" },
  { reason: "body-too-large", subreason: "body-over-card-cap" },
  { reason: "invalid-action", subreason: "body-not-showable" },
  { reason: "invalid-action" },
  // #14893: a push the broker never makes is the system working; only an unknown default branch emails.
  ...["default-branch", "ref-outside-heads", "delete", "too-many-updates", "push-option", "receive-pack"].map((subreason) => ({ reason: "invalid-action", subreason })),
  // #14892: what a client may ask for by mistake, or gh by itself: it asks for project cards in `gh pr view` and `gh issue view`.
  ...VEND_GRAPHQL_SUBREASONS.map((subreason) => ({ reason: "graphql-refused", subreason })),
];

describe("credential-vend-refused: the emitter", () => {
  const vendAudit = stripComments(readFileSync(join(APP_ROOT, "server/credential-broker/vend-audit.ts"), "utf8"));

  it("captures the one constant message at warning level, tags only reason and subreason, and fingerprints by the shared builder", () => {
    expect(vendAudit).toMatch(/Sentry\.captureMessage\(VEND_REFUSED_MESSAGE,\s*\{\s*level:\s*"warning",/);
    expect(vendAudit).toMatch(/fingerprint:\s*vendRefusalFingerprint\(safe\)/);
    // The rule filters on exactly these tag keys; the scrub keeps exactly these (sentry-scrub.ts rebuildVendRefusal).
    expect([...VEND_AUDIT_TAGS]).toEqual(["reason", "subreason"]);
    expect(VEND_REFUSED_MESSAGE).toBe("credential-vend refused");
  });

  it("the beforeSend rebuild keeps the fingerprint by recomputing it from the validated tags, not by copying the event's", () => {
    const scrub = stripComments(readFileSync(join(APP_ROOT, "server/sentry-scrub.ts"), "utf8"));
    expect(scrub).toMatch(/vendRefusalFingerprint\(tags\)/);
    expect(scrub).not.toMatch(/VEND_EVENT_KEYS\s*=\s*\[[^\]]*"fingerprint"/);
  });

  it("the fingerprint head is the rule name, then the reason, then the subreason or `none`", () => {
    expect(vendRefusalFingerprint({ reason: "internal" })).toEqual([RULE_NAME, "internal", "none"]);
    expect(vendRefusalFingerprint({ reason: "consume-failed", subreason: "rpc_error:57014" })).toEqual([RULE_NAME, "consume-failed", "rpc_error:57014"]);
    expect(vendRefusalFingerprint({})).toBeUndefined();
  });

  it("every value the rule filters on survives the emitter's validator unchanged (a typo'd value is a dark page)", () => {
    const rule = parseRule(tf, RULE_LABEL);
    expect(rule?.groups.length).toBe(5);
    for (const g of rule?.groups ?? [])
      for (const c of g.conditions) {
        expect(["reason", "subreason"]).toContain(c.key);
        for (const v of c.match === "in" ? c.value.split(",") : [c.value]) {
          expect(safeVendFields({ [c.key]: v }), `${c.key}=${v}`).toEqual({ [c.key]: v });
          if (c.key === "reason") expect(VEND_REASONS as readonly string[]).toContain(v);
        }
      }
  });

  it("no other server emitter tags `reason` with an alerted reason literal (the rule has no feature/op tag to scope it, CLO B-4)", () => {
    const walk = (dir: string): string[] =>
      readdirSync(join(APP_ROOT, dir), { withFileTypes: true }).flatMap((e) =>
        e.isDirectory() ? walk(`${dir}/${e.name}`) : /\.tsx?$/.test(e.name) ? [`${dir}/${e.name}`] : [],
      );
    const alerted = new Set<string>([...ALERTED_REASONS_A, "consume-failed", "flag-off", "invalid-action"]);
    const files = [...walk("server"), ...walk("app"), ...walk("lib")].filter((f) => !f.startsWith("server/credential-broker/"));
    expect(files.length).toBeGreaterThan(100);
    const hits: string[] = [];
    for (const f of files) {
      const src = stripComments(readFileSync(join(APP_ROOT, f), "utf8"), f);
      for (const m of src.matchAll(/tags:\s*\{[^}]*\breason:\s*"([^"]+)"/g)) if (alerted.has(m[1])) hits.push(`${f}: reason=${m[1]}`);
    }
    expect(hits).toEqual([]);
  });
});

describe("credential-vend-refused: the rule (Guard 3)", () => {
  it("is one compliant rule: G9's four groups and the default-branch one, (b1) generated from VEND_RPC_CODES, empty trigger group, frequency 52", () => {
    expect(vendRuleViolations(tf)).toEqual([]);
  });

  it("every alerted (reason, subreason) is admitted by exactly ONE group (disjoint, complete)", () => {
    const rule = parseRule(tf, RULE_LABEL);
    for (const pair of ALERTED) expect(rule?.groups.filter((g) => groupAdmits(g, pair)).length, JSON.stringify(pair)).toBe(1);
  });

  it("must-pass: refusals outside the alerted set are admitted by no group", () => {
    const rule = parseRule(tf, RULE_LABEL);
    for (const pair of NOT_ALERTED) expect(rule?.groups.some((g) => groupAdmits(g, pair)), JSON.stringify(pair)).toBe(false);
  });

  it("must-pass: the same groups in a different order are compliant", () => {
    const reordered = renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: [...expectedGroups()].reverse() });
    expect(vendRuleViolations(reordered)).toEqual([]);
  });

  it("frequency_minutes 52 is declared once root-wide (Sentry POST-time dedup)", () => {
    expect(frequencies(allSentryTf()).filter((f) => f === FREQUENCY)).toHaveLength(1);
  });

  it("the committed alert-reference.json entry equals the .tf rule, group for group", () => {
    const r = reference[RULE_NAME];
    expect(r).toBeDefined();
    expect(r.name).toBe(RULE_NAME);
    expect(r.enabled).toBe(true);
    expect(r.frequency).toBe(FREQUENCY);
    expect(r.triggerConditions).toEqual([]);
    expect(r.triggerLogicType).toBe("single");
    expect(canonGroups(referenceGroups(r))).toEqual(canonGroups(parseRule(tf, RULE_LABEL)?.groups));
  });
});

describe("credential-vend-refused: Guard 3 mutation matrix (each must go RED)", () => {
  const real = tf;
  const mutate = (from: string, to: string): string => {
    expect(real).toContain(from); // a mutation that changes nothing would pass vacuously
    return real.replace(from, to);
  };

  it("1. drop `internal` from group (a)", () => {
    expect(vendRuleViolations(mutate('value = "approval-unavailable,internal"', 'value = "approval-unavailable"'))).not.toEqual([]);
  });

  it("2. a code added to VEND_RPC_CODES without the (b1) list", () => {
    expect(vendRuleViolations(real, [...VEND_RPC_CODES, "XX000"])).not.toEqual([]);
  });

  it("3. a second (b1) subreason after a compliant first, misspelled", () => {
    expect(vendRuleViolations(mutate('value = "rpc_error,rpc_error:', 'value = "rpc_error,rpc_eror:57014,rpc_error:'))).not.toEqual([]);
  });

  it("4. groups (b1) and (b2) merged into one `any` group (disjointness)", () => {
    const [a, b1, b2, c, d] = expectedGroups();
    const merged: Group = { logic: "any", conditions: [...b1.conditions, b2.conditions[1]], actions: b1.actions };
    expect(vendRuleViolations(renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: [a, merged, c, d] }))).not.toEqual([]);
  });

  it("5. the parser pointed at an empty .tf parses zero rules and fails, not passes", () => {
    expect(vendRuleViolations("")).not.toEqual([]);
    expect(parseRule("", RULE_LABEL)).toBeNull();
  });

  it("6. a lifecycle-only trigger group (an open issue swallows the second event)", () => {
    const lifecycle = renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, triggers: LIFECYCLE_ONLY_TRIGGERS, groups: expectedGroups() });
    expect(vendRuleViolations(lifecycle)).toEqual(["trigger_conditions [ { first_seen_event = {} }, { reappeared_event = {} }, { regression_event = {} }, ] != []"]);
  });

  it("7. group (d) without its subreason (every refused push would email)", () => {
    const [a, b1, b2, c, d] = expectedGroups();
    const wide: Group = { ...d, conditions: [d.conditions[0]] };
    expect(vendRuleViolations(renderRule(RULE_LABEL, { name: RULE_NAME, frequency: FREQUENCY, groups: [a, b1, b2, c, wide] }))).not.toEqual([]);
  });
});
