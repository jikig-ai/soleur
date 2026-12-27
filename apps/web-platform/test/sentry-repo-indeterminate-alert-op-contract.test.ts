import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { RECHECK_SENTRY_FEATURE } from "@/server/repo-binding-recheck";
import { INDETERMINATE_REPORT } from "@/server/repo-connect-responses";
import {
  APP_ROOT,
  EMAIL_ROUTE,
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
  type Cond,
  type Group,
  type Rule,
} from "./helpers/sentry-alert-rule";

// #14379 & #14378 (Guard 2): cross-artifact op-contract test for:
//   1. `repo_setup_caller_write_indeterminate` & `repo_create_caller_create_indeterminate`
//      (#14379), derived exhaustively from `INDETERMINATE_REPORT` in
//      `server/repo-connect-responses.ts` (including a source scan ensuring no
//      bypass emitter emits either op directly outside `repo-connect-responses.ts`).
//   2. `repo_binding_recheck` (#14378), routing all `feature = "repo-binding-recheck"`
//      events from `cron-repo-binding-recheck.ts` so binding drift or probe
//      failures never sit silent in Sentry.

const EXPECTED_MONITOR_IDS = "[data.sentry_project_issue_stream_monitor.web_platform.id]";
const EXPECTED_DETECTOR_IDS = ["1213799"];

const WRITE_RULE_LABEL = "repo_setup_caller_write_indeterminate";
const WRITE_RULE_NAME = "repo-setup-caller-write-indeterminate";
const WRITE_FREQUENCY = 58;

const CREATE_RULE_LABEL = "repo_create_caller_create_indeterminate";
const CREATE_RULE_NAME = "repo-create-caller-create-indeterminate";
const CREATE_FREQUENCY = 59;

const RECHECK_RULE_LABEL = "repo_binding_recheck";
const RECHECK_RULE_NAME = "repo-binding-recheck";
const RECHECK_FREQUENCY = 64;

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

function expectedRecheckGroups(feature = RECHECK_SENTRY_FEATURE): Group[] {
  return [
    {
      logic: "all",
      conditions: [{ key: "feature", match: "eq", value: feature }],
      actions: [EMAIL_ROUTE],
    },
  ];
}

function requireRule(tfSource: string, label: string): Rule {
  const rule = parseRule(tfSource, label);
  if (!rule) throw new Error(`expected sentry_alert "${label}" to parse`);
  return rule;
}

function violations(
  tfSource: string,
  label: string,
  want: { name: string; frequency: number; groups: Group[] },
): string[] {
  const rule = parseRule(tfSource, label);
  const out = shapeViolations(rule, label, { name: want.name, frequency: want.frequency });
  if (rule) {
    if (rule.monitorIds !== EXPECTED_MONITOR_IDS) {
      out.push(`monitor_ids ${rule.monitorIds ?? "absent"} != ${EXPECTED_MONITOR_IDS}`);
    }
    if (rule.extraConditionCount > 0) {
      out.push(`rule has ${rule.extraConditionCount} non-tagged_event condition(s)`);
    }
    if (rule.extraActionCount > 0) {
      out.push(`rule has ${rule.extraActionCount} non-email action(s)`);
    }
    if (
      JSON.stringify(canonNormalizedGroups(rule.groups)) !==
      JSON.stringify(canonNormalizedGroups(want.groups))
    ) {
      out.push(`groups ${JSON.stringify(rule.groups)}`);
    }
  }
  return out;
}

function collectTsFiles(dir: string): string[] {
  const out: string[] = [];
  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry);
    const st = statSync(full);
    if (st.isDirectory()) {
      out.push(...collectTsFiles(full));
    } else if (entry.endsWith(".ts") || entry.endsWith(".tsx")) {
      out.push(full);
    }
  }
  return out;
}

const tf = issueAlertsTf();
const allTf = allSentryTf();

describe("repo indeterminate & recheck Sentry alert rules (#14379, #14378)", () => {
  it("INDETERMINATE_REPORT has an exhaustive closed key set and every entry is admitted by a parsed .tf rule", () => {
    expect(Object.keys(INDETERMINATE_REPORT).sort()).toEqual([
      "connect",
      "create",
      "detect",
      "install",
    ]);
    expect(INDETERMINATE_REPORT.connect.op).toBe(WRITE_OP);
    expect(INDETERMINATE_REPORT.install.op).toBe(WRITE_OP);
    expect(INDETERMINATE_REPORT.detect.op).toBe(WRITE_OP);
    expect(WRITE_FEATURES).toEqual(["repo-setup", "repo-install", "repo-detect"]);
    expect(WRITE_OP).toBe("caller-write-indeterminate");
    expect(CREATE_FEATURE).toBe("repo-create");
    expect(CREATE_OP).toBe("caller-create-indeterminate");

    const writeRule = requireRule(tf, WRITE_RULE_LABEL);
    const createRule = requireRule(tf, CREATE_RULE_LABEL);
    for (const [route, spec] of Object.entries(INDETERMINATE_REPORT)) {
      const admitted =
        groupAdmits(writeRule.groups[0], spec) || groupAdmits(createRule.groups[0], spec);
      expect(admitted, `INDETERMINATE_REPORT.${route} (${spec.feature}/${spec.op}) is unrouted`).toBe(
        true,
      );
    }
  });

  it("no production file emits caller-write-indeterminate or caller-create-indeterminate outside INDETERMINATE_REPORT", () => {
    const allowedPath = join(APP_ROOT, "server/repo-connect-responses.ts");
    const offenders: string[] = [];
    const scanDirs = ["app", "server", "lib", "scripts", "components", "hooks"];
    const files: string[] = [];
    for (const sub of scanDirs) {
      const dir = join(APP_ROOT, sub);
      if (existsSync(dir)) files.push(...collectTsFiles(dir));
    }
    for (const rootFile of ["middleware.ts", "instrumentation.ts"]) {
      const full = join(APP_ROOT, rootFile);
      if (existsSync(full)) files.push(full);
    }
    for (const file of files) {
      const text = readFileSync(file, "utf8");
      if (file === allowedPath) {
        // Inside repo-connect-responses.ts, each op literal may appear only inside INDETERMINATE_REPORT
        // (3 write routes + 1 create route = 3 and 1 occurrences, zero direct bypass emits).
        expect((text.match(/"caller-write-indeterminate"/g) ?? []).length).toBe(3);
        expect((text.match(/"caller-create-indeterminate"/g) ?? []).length).toBe(1);
        continue;
      }
      if (
        text.includes("caller-write-indeterminate") ||
        text.includes("caller-create-indeterminate")
      ) {
        offenders.push(file);
      }
    }
    expect(offenders).toEqual([]);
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

    const rule = requireRule(tf, WRITE_RULE_LABEL);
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

    const rule = requireRule(tf, CREATE_RULE_LABEL);
    expect(groupAdmits(rule.groups[0], { feature: CREATE_FEATURE, op: CREATE_OP })).toBe(true);
    expect(groupAdmits(rule.groups[0], { feature: "repo-setup", op: CREATE_OP })).toBe(false);
    expect(groupAdmits(rule.groups[0], { feature: CREATE_FEATURE, op: "other-op" })).toBe(false);
  });

  it("repo_binding_recheck routes all cron-repo-binding-recheck Sentry signals with empty triggers and unique frequency 64 (#14378)", () => {
    expect(RECHECK_SENTRY_FEATURE).toBe("repo-binding-recheck");
    expect(
      violations(tf, RECHECK_RULE_LABEL, {
        name: RECHECK_RULE_NAME,
        frequency: RECHECK_FREQUENCY,
        groups: expectedRecheckGroups(),
      }),
    ).toEqual([]);
    expect(frequencies(allTf).filter((f) => f === RECHECK_FREQUENCY)).toHaveLength(1);

    const rule = requireRule(tf, RECHECK_RULE_LABEL);
    for (const op of ["recheck-failed", "bindings-failed", "bindings-indeterminate"]) {
      expect(groupAdmits(rule.groups[0], { feature: RECHECK_SENTRY_FEATURE, op })).toBe(true);
    }
    expect(groupAdmits(rule.groups[0], { feature: "workspace-sync-health", op: "scan" })).toBe(false);
  });

  it("alert-reference.json mirrors all three .tf rules exactly (including detectorIds and targetIdentifier)", () => {
    const ref = alertReference();
    for (const [label, name, frequency] of [
      [WRITE_RULE_LABEL, WRITE_RULE_NAME, WRITE_FREQUENCY],
      [CREATE_RULE_LABEL, CREATE_RULE_NAME, CREATE_FREQUENCY],
      [RECHECK_RULE_LABEL, RECHECK_RULE_NAME, RECHECK_FREQUENCY],
    ] as const) {
      const r = ref[name];
      expect(r, `alert-reference.json missing ${name}`).toBeDefined();
      expect(r).toMatchObject({
        name,
        enabled: true,
        frequency,
        detectorIds: EXPECTED_DETECTOR_IDS,
        triggerConditions: [],
        triggerLogicType: "single",
      });
      for (const filter of r.actionFilters) {
        for (const action of filter.actions) {
          expect(action.targetIdentifier).toBeNull();
        }
      }
      const parsed = requireRule(tf, label);
      expect(canonGroups(referenceGroups(r))).toEqual(canonGroups(parsed.groups));
    }
  });

  it("Guard 2 mutation matrix: every negative mutation fails for the right reason and non-canonical reordered rule passes", () => {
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

    // Mutation 1: drop repo-detect from Rule 1's feature `in` filter -> RED on groups.
    expect(
      violations(
        renderWrite({ groups: expectedWriteGroups(["repo-setup", "repo-install"]) }),
        WRITE_RULE_LABEL,
        { name: WRITE_RULE_NAME, frequency: WRITE_FREQUENCY, groups: expectedWriteGroups() },
      ).join("\n"),
    ).toContain("groups ");

    // Mutation 2: empty HCL "" -> RED on missing rule (anti-vacuity).
    expect(
      violations("", WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }),
    ).toEqual([`no sentry_alert "${WRITE_RULE_LABEL}" parsed`]);
    expect(
      violations("", CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }),
    ).toEqual([`no sentry_alert "${CREATE_RULE_LABEL}" parsed`]);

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

    // Mutation 4: lifecycle-only triggers OR fallthrough_type NoOne -> RED for each specific reason.
    expect(
      violations(renderWrite({ triggers: LIFECYCLE_ONLY_TRIGGERS }), WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }).join("\n"),
    ).toContain("trigger_conditions");
    const noOneTf = renderCreate({}).replace('fallthrough_type = "ActiveMembers"', 'fallthrough_type = "NoOne"');
    expect(
      violations(noOneTf, CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }).join("\n"),
    ).toContain("actions ");

    // Mutation 5: wrong monitor_ids, extra non-tagged_event condition, sibling attribute inside condition,
    // extra non-email action, and wrong repo_binding_recheck feature -> RED for each specific reason.
    const wrongMonitorTf = renderWrite({}).replace(
      EXPECTED_MONITOR_IDS,
      "[]",
    );
    expect(
      violations(wrongMonitorTf, WRITE_RULE_LABEL, {
        name: WRITE_RULE_NAME,
        frequency: WRITE_FREQUENCY,
        groups: expectedWriteGroups(),
      }).join("\n"),
    ).toContain("monitor_ids ");

    const extraCondTf = renderCreate({}).replace(
      "      conditions = [\n",
      '      conditions = [\n        { event_frequency_count = { value = 1000, interval = "1m" } },\n',
    );
    expect(
      violations(extraCondTf, CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }).join("\n"),
    ).toContain("non-tagged_event condition");

    const siblingAttrCondTf = renderCreate({}).replace(
      '{ tagged_event = { key = "feature", match = "eq", value = "repo-create" } }',
      '{ tagged_event = { key = "feature", match = "eq", value = "repo-create" }, level = { match = "eq", level = 50 } }',
    );
    expect(
      violations(siblingAttrCondTf, CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }).join("\n"),
    ).toContain("non-tagged_event condition");

    const extraActionTf = renderCreate({}).replace(
      "      actions = [\n",
      '      actions = [\n        { webhook = { target_type = "specific" } },\n',
    );
    expect(
      violations(extraActionTf, CREATE_RULE_LABEL, {
        name: CREATE_RULE_NAME,
        frequency: CREATE_FREQUENCY,
        groups: expectedCreateGroups(),
      }).join("\n"),
    ).toContain("non-email action");

    const badRecheckTf = renderRule(RECHECK_RULE_LABEL, {
      name: RECHECK_RULE_NAME,
      frequency: RECHECK_FREQUENCY,
      groups: expectedRecheckGroups("renamed-feature"),
    });
    expect(
      violations(badRecheckTf, RECHECK_RULE_LABEL, {
        name: RECHECK_RULE_NAME,
        frequency: RECHECK_FREQUENCY,
        groups: expectedRecheckGroups(),
      }).join("\n"),
    ).toContain("groups ");

    // Mutation 6 (must-PASS non-canonical): reordered conditions (op before feature)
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
    const parsedReordered = requireRule(reorderedTf, WRITE_RULE_LABEL);
    for (const feature of WRITE_FEATURES) {
      expect(groupAdmits(parsedReordered.groups[0], { feature, op: WRITE_OP })).toBe(true);
    }
  });
});
