import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { describe, it, expect } from "vitest";

// Cross-artifact contract between the bastion's connector stages and the Sentry rule that pages on them (#12868 PR 1).
//
// The connector is not part of the bastion's readiness: when it does not start, the boot warns and goes on, and the host
// reads READY. A stage no rule lists lands in the shared "soleur-cloud-init boot stage" issue and pages nobody. Three
// artifacts must agree on the stage names: the EMITTERS (bastion-cloud-init.yml, bastion-connector.sh), the ROUTER
// (sentry/issue-alerts.tf) and sentry/alert-reference.json, which the daily drift probe reads.
//
// The emitted warning stages are DERIVED from the sources, so a new one that is not on the rule turns this red. The last
// describe block feeds each pure check a broken copy and requires the verdict to flip.

const RULE = "bastion_tunnel_connector_warning";
const NAME = "bastion tunnel connector: start warning";
const PAGED = [
  "tunnel_connector_degraded",
  "tunnel_connector_id",
  "tunnel_connector_install",
  "tunnel_connector_probe",
  "tunnel_connector_start",
];
// Info events of a healthy boot. On the rule they would page on every good replace.
const NEVER_PAGED = ["tunnel_connector", "tunnel_origin_probe"];

const here = dirname(fileURLToPath(import.meta.url));
const infra = join(here, "../infra");
const read = (p: string): string => readFileSync(join(infra, p), "utf8");
const sentryDir = join(infra, "sentry");
const issueAlerts = read("sentry/issue-alerts.tf");
const allTf = readdirSync(sentryDir)
  .filter((f) => f.endsWith(".tf"))
  .map((f) => readFileSync(join(sentryDir, f), "utf8"))
  .join("\n");
const reference = JSON.parse(read("sentry/alert-reference.json")) as Record<string, unknown>;
const cloudInit = read("bastion-cloud-init.yml");
const connector = read("bastion-connector.sh");

const codeLines = (text: string): string =>
  text
    .split("\n")
    .filter((l) => !/^\s*(#|\/\/)/.test(l))
    .join("\n");

/** Every connector stage the two sources emit, with its level: `_emit "<msg>" <stage> <level>` and `send <DSN> <stage> <level>`,
 * the stage bare or quoted. bastion-connector.sh sends connector stages only, so there a stage of any other form counts too. */
export function emittedStages(...sources: string[]): Array<{ stage: string; level: string }> {
  const out: Array<{ stage: string; level: string }> = [];
  for (const src of sources) {
    const code = codeLines(src);
    for (const m of code.matchAll(/\b_emit\s+"[^"]*"\s+"?(tunnel_\w+)"?\s+"?([^\s";]+)/g)) out.push({ stage: m[1], level: m[2] });
    for (const m of code.matchAll(/\bsend\s+[A-Z]\w*\s+"?([^\s"]+)"?\s+"?([^\s";]+)/g)) out.push({ stage: m[1], level: m[2] });
  }
  return out;
}

export const warningStages = (...sources: string[]): string[] =>
  [...new Set(emittedStages(...sources).filter((e) => e.level !== "info").map((e) => e.stage))].sort();

const ruleBlock = (hcl: string): string | undefined =>
  codeLines(hcl).match(new RegExp(`resource\\s+"sentry_alert"\\s+"${RULE}"\\s*\\{[\\s\\S]*?\\n\\}`))?.[0];

/** Problems with the rule; empty array = compliant. */
export function ruleProblems(hcl: string, all = hcl): string[] {
  const block = ruleBlock(hcl);
  if (!block) return [`no live sentry_alert "${RULE}" block`];
  const bad: string[] = [];
  const tagged = [...block.matchAll(/tagged_event\s*=\s*\{([^}]*)\}/g)].map((m) => m[1]);
  const get = (t: string, k: string) => t.match(new RegExp(`\\b${k}\\s*=\\s*"([^"]*)"`))?.[1];
  if (tagged.length !== 1 || get(tagged[0], "key") !== "stage" || get(tagged[0], "match") !== "in") {
    bad.push("the only condition must be stage in <list>");
  } else {
    const stages = (get(tagged[0], "value") ?? "").split(",").sort();
    if (JSON.stringify(stages) !== JSON.stringify(PAGED)) bad.push(`stages: ${stages.join(",")}`);
  }
  if (!block.includes(`"${NAME}"`)) bad.push("name");
  if (!/^\s*enabled\s*=\s*true/m.test(block)) bad.push("rule not enabled");
  if (!/email\s*=\s*\{\s*target_type\s*=\s*"issue_owners"\s*,\s*fallthrough_type\s*=\s*"ActiveMembers"\s*\}/.test(block)) {
    bad.push("email must be issue_owners + ActiveMembers");
  }
  // Sentry refuses event_frequency_count as a trigger (HTTP 400, #13559), and first_seen_event fires once for the one
  // issue all boot stages share. An empty list fires on every event the filter matches.
  if (!/^\s*trigger_conditions\s*=\s*\[\s*\]\s*(#.*)?$/m.test(block)) bad.push("trigger_conditions must be empty");
  if (/^\s*legacy_trigger_conditions\b/m.test(block)) bad.push("legacy_trigger_conditions must be absent");
  if (!/^\s*monitor_ids\s*=\s*\[data\.sentry_project_issue_stream_monitor\.web_platform\.id\]/m.test(block)) bad.push("monitor_ids");
  if (!/ignore_changes\s*=\s*\[environment\]/.test(block)) bad.push("ignore_changes must be [environment]");
  const freq = Number(block.match(/^\s*frequency_minutes\s*=\s*(\d+)/m)?.[1]);
  const used = [...codeLines(all).matchAll(/^\s*frequency_minutes\s*=\s*(\d+)/gm)].map((m) => Number(m[1]));
  if (used.filter((v) => v === freq).length !== 1) bad.push(`frequency_minutes ${freq} not unique in the root`);
  if (!(freq <= 120)) bad.push(`frequency_minutes ${freq} is not short`);
  return bad;
}

describe("bastion tunnel connector: emitters and rule agree", () => {
  it("every warning stage the bastion emits is on the paging list, and the list names nothing else", () => {
    expect(warningStages(cloudInit, connector)).toEqual(PAGED);
  });

  it("the healthy-boot stages are never emitted as a warning and never paged", () => {
    for (const stage of NEVER_PAGED) {
      const levels = emittedStages(cloudInit, connector).filter((e) => e.stage === stage).map((e) => e.level);
      expect(levels, stage).toEqual(["info"]);
    }
    for (const s of NEVER_PAGED) expect(PAGED).not.toContain(s);
  });

  it("the live rule pages on exactly those stages", () => {
    expect(ruleProblems(issueAlerts, allTf)).toEqual([]);
  });

  it("no other rule lists a connector stage", () => {
    const rest = codeLines(allTf).replace(ruleBlock(issueAlerts) as string, "");
    expect(rest).not.toMatch(/tunnel_connector|tunnel_origin_probe/);
  });

  it("the committed alert reference carries the same rule", () => {
    expect(reference[NAME]).toEqual({
      actionFilters: [
        {
          actions: [{ fallthroughType: "ActiveMembers", targetIdentifier: null, targetType: "issue_owners", type: "email" }],
          conditions: [
            {
              comparison: {
                key: "stage",
                match: "in",
                value: (ruleBlock(issueAlerts) as string).match(/key = "stage"[^}]*value = "([^"]+)"/)?.[1],
              },
              type: "tagged_event",
            },
          ],
          logicType: "any-short",
        },
      ],
      detectorIds: ["1213799"],
      enabled: true,
      frequency: Number((ruleBlock(issueAlerts) as string).match(/frequency_minutes = (\d+)/)?.[1]),
      name: NAME,
      triggerConditions: [],
      triggerLogicType: "single",
    });
  });
});

describe("mutation rows: each broken copy goes red", () => {
  const live = ruleBlock(issueAlerts) as string;
  const broken = (from: string | RegExp, to: string): string[] => {
    const copy = live.replace(from, to);
    expect(copy, `the mutation "${String(from)}" changed nothing`).not.toBe(live);
    return ruleProblems(copy);
  };

  it("the live block alone passes, and so do another order of the stages and a comment after the empty trigger list", () => {
    expect(ruleProblems(live)).toEqual([]);
    expect(broken("trigger_conditions = []", "trigger_conditions = [] # fires on every match")).toEqual([]);
    expect(broken(/value = "[^"]+" \} \}/, `value = "${[...PAGED].reverse().join(",")}" } }`)).toEqual([]);
  });

  it.each([
    ["a stage dropped", ",tunnel_connector_degraded", ""],
    ["the healthy id stage added", ",tunnel_connector_degraded", ",tunnel_connector_degraded,tunnel_connector"],
    ["the healthy probe record added", ",tunnel_connector_degraded", ",tunnel_connector_degraded,tunnel_origin_probe"],
    ["nobody is paged", '"ActiveMembers"', '"NoOne"'],
    ["the rule is off", "= true", "= false"],
    ["the trigger Sentry refuses", "trigger_conditions = []", 'trigger_conditions = [{ event_frequency_count = { interval = "1h", value = 0 } }]'],
    ["a first-seen trigger", "trigger_conditions = []", "trigger_conditions = [{ first_seen_event = {} }]"],
    ["a legacy trigger", "trigger_conditions = []", 'trigger_conditions = []\n  legacy_trigger_conditions = ["event_unique_user_frequency_count"]'],
    ["a day between mails", "= 65", "= 1439"],
  ])("%s", (_label, from, to) => {
    expect(broken(from, to).length).toBeGreaterThan(0);
  });

  it("a frequency another rule uses, and a commented-out rule", () => {
    expect(ruleProblems(live, `${live}\n  frequency_minutes = 65\n`)).toEqual(["frequency_minutes 65 not unique in the root"]);
    expect(ruleProblems(live.replace(/^/gm, "# "))).toEqual([`no live sentry_alert "${RULE}" block`]);
  });

  it("a new warning stage in either emitter is found, and a commented-out one is not", () => {
    expect(warningStages(`x || _emit "soleur-cloud-init boot stage" tunnel_connector_new warning`)).toEqual(["tunnel_connector_new"]);
    expect(warningStages("send SENTRY_DSN tunnel_connector_other error why=x")).toEqual(["tunnel_connector_other"]);
    expect(warningStages(`_emit "x" "tunnel_connector_new" warning`)).toEqual(["tunnel_connector_new"]);
    expect(warningStages('send SENTRY_DSN "$STAGE" warning why=x')).toEqual(["$STAGE"]);
    expect(warningStages('_emit "x" tunnel_connector_new "warning"')).toEqual(["tunnel_connector_new"]);
    expect(warningStages('send SENTRY_DSN tunnel_connector_new "$lvl" why=x')).toEqual(["tunnel_connector_new"]);
    expect(warningStages("# send SENTRY_DSN tunnel_connector_other error why=x")).toEqual([]);
  });
});
