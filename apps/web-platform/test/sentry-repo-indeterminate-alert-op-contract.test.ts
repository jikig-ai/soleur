import { describe, expect, it } from "vitest";

import { INDETERMINATE_REPORT } from "@/server/repo-connect-responses";
import {
  EMAIL_ROUTE,
  LIFECYCLE_ONLY_TRIGGERS,
  alertReference,
  allSentryTf,
  frequencies,
  groupAdmits,
  issueAlertsTf,
  parseRule,
  referenceGroups,
  renderRule,
  shapeViolations,
  type Cond,
  type Group,
} from "./helpers/sentry-alert-rule";

// #14379 (Guard 2): cross-artifact op-contract test for the repo-setup and
// repo-create indeterminate Sentry alert rules. Expected features and ops are
// derived directly from `INDETERMINATE_REPORT` in `server/repo-connect-responses.ts`
// so a rename or new route on either side fails CI instead of silently darking
// the alert.

const WRITE_RULE_LABEL = "repo_setup_caller_write_indeterminate";
const WRITE_RULE_NAME = "repo-setup-caller-write-indeterminate";
const WRITE_FREQUENCY = 58;

const CREATE_RULE_LABEL = "repo_create_caller_create_indeterminate";
const CREATE_RULE_NAME = "repo-create-caller-create-indeterminate";
const CREATE_FREQUENCY = 59;

const WRITE_FEATURES = [
  INDETERMINATE_REPORT.connect.feature,
  INDETERMINATE_REPORT.install.feature,
  INDETERMINATE_REPORT.detect.feature,
] as const;
const WRITE_OP = INDETERMINATE_REPORT.connect.op;

const CREATE_FEATURE = INDETERMINATE_REPORT.create.feature;
const CREATE_OP = INDETERMINATE_REPORT.create.op;

/** Order-independent canonical form, including comma-separated `in` values. */
function normalizeCond(c: Cond): Cond {
  if (c.match === "in") {
    return { ...c, value: c.value.split(",").sort().join(",") };
  }
  return c;
}

function canonNormalizedGroups(groups: Group[] | undefined): string[] {
  return (groups ?? [])
    .map((g) =>
      JSON.stringify({
        logic: g.logic,
        conditions: g.conditions.map((c) => JSON.stringify(normalizeCond(c))).sort(),
        actions: [...g.actions].sort(),
      }),
    )
    .sort();
}

function expectedWriteGroups(features: readonly string[] = WRITE_FEATURES, op = WRITE_OP): Group[] {
  return [
    {
      logic: "all",
      conditions: [
        { key: "feature", match: "in", value: features.join(",") },
        { key: "op", match: "eq", value: op },
      ],
      actions: [EMAIL_ROUTE],
    },
  ];
}

function expectedCreateGroups(feature = CREATE_FEATURE, op = CREATE_OP): Group[] {
  return [
    {
      logic: "all",
      conditions: [
        { key: "feature", match: "eq", value: feature },
        { key: "op", match: "eq", value: op },
      ],
      actions: [EMAIL_ROUTE],
    },
  ];
}

function violations(
  tf: string,
  label: string,
  want: { name: string; frequency: number; groups: Group[] },
): string[] {
  const rule = parseRule(tf, label);
  const out = shapeViolations(rule, label, { name: want.name, frequency: want.frequency });
  if (
    rule &&
    JSON.stringify(canonNormalizedGroups(rule.groups)) !==
      JSON.stringify(canonNormalizedGroups(want.groups))
  ) {
    out.push(`groups ${JSON.stringify(rule.groups)}`);
  }
  return out;
}

const tf = issueAlertsTf();
const allTf = allSentryTf();

describe("repo indeterminate Sentry alert rules (#14379)", () => {
  it("INDETERMINATE_REPORT routes connect/install/detect to caller-write-indeterminate and create to caller-create-indeterminate", () => {
    expect(INDETERMINATE_REPORT.connect.op).toBe(WRITE_OP);
    expect(INDETERMINATE_REPORT.install.op).toBe(WRITE_OP);
    expect(INDETERMINATE_REPORT.detect.op).toBe(WRITE_OP);
    expect(WRITE_FEATURES).toEqual(["repo-setup", "repo-install", "repo-detect"]);
    expect(WRITE_OP).toBe("caller-write-indeterminate");
    expect(CREATE_FEATURE).toBe("repo-create");
    expect(CREATE_OP).toBe("caller-create-indeterminate");
  });

  it("repo_setup_caller_write_indeterminate matches INDETERMINATE_REPORT with empty triggers and unique frequency 58", () => {
    expect(
      violations(tf, WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }),
    ).toEqual([]);
    expect(frequencies(allTf).filter((f) => f === WRITE_FREQUENCY)).toHaveLength(1);

    const rule = parseRule(tf, WRITE_RULE_LABEL)!;
    for (const feature of WRITE_FEATURES) {
      expect(groupAdmits(rule.groups[0], { feature, op: WRITE_OP })).toBe(true);
    }
    expect(groupAdmits(rule.groups[0], { feature: CREATE_FEATURE, op: WRITE_OP })).toBe(false);
    expect(groupAdmits(rule.groups[0], { feature: "repo-setup", op: "read-workspace-repo-url" })).toBe(false);
  });

  it("repo_create_caller_create_indeterminate matches INDETERMINATE_REPORT with empty triggers and unique frequency 59", () => {
    expect(
      violations(tf, CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }),
    ).toEqual([]);
    expect(frequencies(allTf).filter((f) => f === CREATE_FREQUENCY)).toHaveLength(1);

    const rule = parseRule(tf, CREATE_RULE_LABEL)!;
    expect(groupAdmits(rule.groups[0], { feature: CREATE_FEATURE, op: CREATE_OP })).toBe(true);
    expect(groupAdmits(rule.groups[0], { feature: "repo-setup", op: CREATE_OP })).toBe(false);
    expect(groupAdmits(rule.groups[0], { feature: CREATE_FEATURE, op: "other-op" })).toBe(false);
  });

  it("alert-reference.json mirrors both .tf rules exactly", () => {
    const ref = alertReference();
    for (const [label, name, frequency] of [
      [WRITE_RULE_LABEL, WRITE_RULE_NAME, WRITE_FREQUENCY],
      [CREATE_RULE_LABEL, CREATE_RULE_NAME, CREATE_FREQUENCY],
    ] as const) {
      const r = ref[name];
      expect(r, `alert-reference.json missing ${name}`).toBeDefined();
      expect(r).toMatchObject({
        name,
        enabled: true,
        frequency,
        triggerConditions: [],
        triggerLogicType: "single",
      });
      expect(canonNormalizedGroups(referenceGroups(r))).toEqual(
        canonNormalizedGroups(parseRule(tf, label)?.groups),
      );
    }
  });

  it("Guard 2 mutation matrix: every negative mutation fails and non-canonical reordered rule passes", () => {
    const renderWrite = (over: { triggers?: string; groups?: Group[]; frequency?: number }) =>
      renderRule(WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: over.frequency ?? WRITE_FREQUENCY,
        triggers: over.triggers,
        groups: over.groups ?? expectedWriteGroups(),
      });
    const renderCreate = (over: { triggers?: string; groups?: Group[]; frequency?: number }) =>
      renderRule(CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: over.frequency ?? CREATE_FREQUENCY,
        triggers: over.triggers,
        groups: over.groups ?? expectedCreateGroups(),
      });

    // Control: synthesized valid rules pass.
    expect(
      violations(renderWrite({}), WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }),
    ).toEqual([]);
    expect(
      violations(renderCreate({}), CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }),
    ).toEqual([]);

    // Mutation 1: drop repo-detect from Rule 1's feature `in` filter -> RED.
    expect(
      violations(
        renderWrite({ groups: expectedWriteGroups(["repo-setup", "repo-install"]) }),
        WRITE_RULE_LABEL,
        { name: WRITE_RULE_NAME, frequency: WRITE_FREQUENCY, groups: expectedWriteGroups() },
      ),
    ).not.toEqual([]);

    // Mutation 2: empty HCL "" -> RED (anti-vacuity).
    expect(
      violations("", WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }),
    ).not.toEqual([]);
    expect(
      violations("", CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }),
    ).not.toEqual([]);

    // Mutation 3: duplicate frequency_minutes 58 or 59 -> frequency count > 1 (RED).
    const dupWriteTf = `${renderWrite({})}\n${renderRule("sibling_dup", {
      name: "sibling-dup",
      frequency: WRITE_FREQUENCY,
      groups: expectedCreateGroups(),
    })}`;
    expect(frequencies(dupWriteTf).filter((f) => f === WRITE_FREQUENCY).length).toBeGreaterThan(1);
    const dupCreateTf = `${renderCreate({})}\n${renderRule("sibling_dup_2", {
      name: "sibling-dup-2",
      frequency: CREATE_FREQUENCY,
      groups: expectedWriteGroups(),
    })}`;
    expect(frequencies(dupCreateTf).filter((f) => f === CREATE_FREQUENCY).length).toBeGreaterThan(1);

    // Mutation 4: lifecycle-only triggers OR fallthrough_type NoOne -> RED.
    expect(
      violations(renderWrite({ triggers: LIFECYCLE_ONLY_TRIGGERS }), WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }),
    ).not.toEqual([]);
    const noOneTf = renderCreate({}).replace('fallthrough_type = "ActiveMembers"', 'fallthrough_type = "NoOne"');
    expect(
      violations(noOneTf, CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }),
    ).not.toEqual([]);

    // Mutation 5 (must-PASS non-canonical): reordered conditions (op before feature)
    // AND reordered comma-separated `in` values ("repo-detect,repo-install,repo-setup").
    const reorderedGroups: Group[] = [
      {
        logic: "all",
        conditions: [
          { key: "op", match: "eq", value: WRITE_OP },
          { key: "feature", match: "in", value: "repo-detect,repo-install,repo-setup" },
        ],
        actions: [EMAIL_ROUTE],
      },
    ];
    const reorderedTf = renderWrite({ groups: reorderedGroups });
    expect(
      violations(reorderedTf, WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }),
    ).toEqual([]);
    const parsedReordered = parseRule(reorderedTf, WRITE_RULE_LABEL)!;
    for (const feature of WRITE_FEATURES) {
      expect(groupAdmits(parsedReordered.groups[0], { feature, op: WRITE_OP })).toBe(true);
    }
  });
});
