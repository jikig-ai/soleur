/**
 * Reads one `sentry_alert` block of `infra/sentry/issue-alerts.tf` into a small structure, and lists what a rule that must
 * page on EVERY matching event (#13559: `trigger_conditions = []`, throttled per issue by `frequency_minutes`) gets wrong.
 * Shared by the #11637 PR-3b2 op-contract tests (credential-vend-refused, approval-vend-unshown, egress-chain-dead).
 *
 * Comments are stripped before any match (cq-assert-anchor-not-bare-token): a comment naming a literal must not satisfy an
 * anchor that pins the CODE. The parser reads the shape this root writes (one `tagged_event` per line, one
 * `logic_type` per group); anything else parses to fewer groups or conditions and the callers' expectations go red.
 */
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
export const APP_ROOT = join(here, "..", "..");
export const SENTRY_DIR = join(APP_ROOT, "infra/sentry");

export const stripHcl = (t: string): string =>
  t
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .split("\n")
    .filter((l) => !/^\s*(#|\/\/)/.test(l))
    .join("\n");

/** issue-alerts.tf with comments stripped. */
export const issueAlertsTf = (): string => stripHcl(readFileSync(join(SENTRY_DIR, "issue-alerts.tf"), "utf8"));

/** Every .tf in the root, comments stripped: Sentry's POST-time dedup on `frequency_minutes` is root-wide. */
export const allSentryTf = (): string =>
  readdirSync(SENTRY_DIR)
    .filter((f) => f.endsWith(".tf"))
    .map((f) => stripHcl(readFileSync(join(SENTRY_DIR, f), "utf8")))
    .join("\n");

export type Cond = { key: string; match: string; value: string };
export type Group = { logic: string; conditions: Cond[]; actions: string[] };
export type Rule = {
  block: string;
  name?: string;
  enabled?: string;
  frequency?: number;
  /** The literal right-hand side of `monitor_ids =`, whitespace collapsed. */
  monitorIds?: string;
  /** The literal right-hand side of `trigger_conditions =`, whitespace collapsed. */
  triggers?: string;
  ignoresEnvironment: boolean;
  /** Count of non-`tagged_event` condition objects inside `action_filters[*].conditions`. */
  extraConditionCount: number;
  /** Count of non-`email` action objects inside `action_filters[*].actions`. */
  extraActionCount: number;
  groups: Group[];
};

/** The block of `resource "sentry_alert" "<label>"`, or "" when there is none. */
export function ruleBlock(tf: string, label: string): string {
  const m = tf.match(new RegExp(`resource\\s+"sentry_alert"\\s+"${label}"\\s*\\{[\\s\\S]*?\\n\\}\\n`));
  return m ? m[0] : "";
}

function bracketed(src: string, from: number): string {
  let depth = 0;
  let inString = false;
  for (let i = from; i < src.length; i++) {
    const ch = src[i];
    if (inString) {
      if (ch === "\\") {
        i++;
      } else if (ch === '"') {
        inString = false;
      }
      continue;
    }
    if (ch === '"') {
      inString = true;
    } else if (ch === "[") {
      depth++;
    } else if (ch === "]" && --depth === 0) {
      return src.slice(from, i + 1);
    }
  }
  return src.slice(from);
}

/** Split top-level comma-separated elements inside a `[ ... ]` HCL list, ignoring quoted strings. */
function splitTopLevelListElements(listSrc: string): string[] {
  const inner = listSrc.trim();
  if (!inner.startsWith("[") || !inner.endsWith("]")) return [];
  const body = inner.slice(1, -1);
  const out: string[] = [];
  let depth = 0;
  let inString = false;
  let start = 0;
  for (let i = 0; i < body.length; i++) {
    const ch = body[i];
    if (inString) {
      if (ch === "\\") {
        i++;
      } else if (ch === '"') {
        inString = false;
      }
      continue;
    }
    if (ch === '"') {
      inString = true;
    } else if (ch === "{" || ch === "[" || ch === "(") {
      depth++;
    } else if (ch === "}" || ch === "]" || ch === ")") {
      depth--;
    } else if (ch === "," && depth === 0) {
      const piece = body.slice(start, i).trim();
      if (piece) out.push(piece);
      start = i + 1;
    }
  }
  const tail = body.slice(start).trim();
  if (tail) out.push(tail);
  return out;
}

const EXACT_TAGGED_EVENT_RE =
  /^\{\s*tagged_event\s*=\s*\{\s*key\s*=\s*"([^"]*)"\s*,\s*match\s*=\s*"([^"]*)"\s*,\s*value\s*=\s*"([^"]*)"\s*,?\s*\}\s*,?\s*\}$/;
const EXACT_EMAIL_ACTION_RE =
  /^\{\s*email\s*=\s*\{\s*target_type\s*=\s*"([^"]*)"\s*,\s*fallthrough_type\s*=\s*"([^"]*)"\s*,?\s*\}\s*,?\s*\}$/;

export function parseRule(tf: string, label: string): Rule | null {
  const block = ruleBlock(tf, label);
  if (!block) return null;
  const str = (k: string) => block.match(new RegExp(`^\\s*${k}\\s*=\\s*"([^"]*)"`, "m"))?.[1];
  const mon = block.search(/^\s*monitor_ids\s*=/m);
  const trig = block.search(/^\s*trigger_conditions\s*=/m);
  const af = block.search(/^\s*action_filters\s*=/m);
  const afText = af === -1 ? "" : bracketed(block, block.indexOf("[", af));
  let extraConditionCount = 0;
  let extraActionCount = 0;
  const groups = afText
    .split(/logic_type\s*=\s*/)
    .slice(1)
    .map((seg) => {
      const actionsAt = seg.search(/\bactions\s*=/);
      const condText = actionsAt === -1 ? seg : seg.slice(0, actionsAt);
      const actText = actionsAt === -1 ? "" : seg.slice(actionsAt);
      const condKeyAt = condText.search(/\bconditions\s*=/);
      const condBracketAt = condKeyAt === -1 ? -1 : condText.indexOf("[", condKeyAt);
      const actBracketAt = actText.indexOf("[");
      const condItems =
        condBracketAt === -1 ? [] : splitTopLevelListElements(bracketed(condText, condBracketAt));
      const actItems =
        actBracketAt === -1 ? [] : splitTopLevelListElements(bracketed(actText, actBracketAt));
      const conditions: Cond[] = [];
      for (const item of condItems) {
        const m = item.match(EXACT_TAGGED_EVENT_RE);
        if (m) conditions.push({ key: m[1], match: m[2], value: m[3] });
        else extraConditionCount++;
      }
      const actions: string[] = [];
      for (const item of actItems) {
        const m = item.match(EXACT_EMAIL_ACTION_RE);
        if (m) actions.push(`email:${m[1]}:${m[2]}`);
        else extraActionCount++;
      }
      return {
        logic: seg.match(/^"([^"]*)"/)?.[1] ?? "",
        conditions,
        actions,
      };
    });
  return {
    block,
    name: str("name"),
    enabled: block.match(/^\s*enabled\s*=\s*(\w+)/m)?.[1],
    frequency: Number(block.match(/^\s*frequency_minutes\s*=\s*(\d+)/m)?.[1] ?? Number.NaN),
    monitorIds: mon === -1 ? undefined : bracketed(block, block.indexOf("[", mon)).replace(/\s+/g, " "),
    triggers: trig === -1 ? undefined : bracketed(block, block.indexOf("[", trig)).replace(/\s+/g, " "),
    ignoresEnvironment: /lifecycle\s*\{\s*ignore_changes\s*=\s*\[\s*environment\s*\]\s*\}/.test(block),
    extraConditionCount,
    extraActionCount,
    groups,
  };
}

/** Does one action-filter group admit an event with these tags (`eq` and `in` are the only matches this root uses)? */
export function groupAdmits(g: Group, tags: Record<string, string | undefined>): boolean {
  const one = (c: Cond) => {
    const v = tags[c.key];
    if (v === undefined) return false;
    if (c.match === "eq") return v === c.value;
    if (c.match === "in") return c.value.split(",").includes(v);
    return false;
  };
  return g.logic === "all" ? g.conditions.every(one) : g.conditions.some(one);
}

export const EMAIL_ROUTE = "email:issue_owners:ActiveMembers";

/**
 * What the shared shape gets wrong: the live name, `enabled`, the frequency, the EMPTY trigger group (a lifecycle-only
 * trigger group lets an open issue swallow every later event, README "Trigger conditions Sentry accepts"), the
 * `[environment]` lifecycle, `all` groups and the issue-owners email route on each group.
 */
export function shapeViolations(rule: Rule | null, label: string, want: { name: string; frequency: number }): string[] {
  if (!rule) return [`no sentry_alert "${label}" parsed`];
  const out: string[] = [];
  if (rule.name !== want.name) out.push(`name ${rule.name} != ${want.name}`);
  if (rule.enabled !== "true") out.push(`enabled ${rule.enabled}`);
  if (rule.frequency !== want.frequency) out.push(`frequency_minutes ${rule.frequency} != ${want.frequency}`);
  if (rule.triggers !== "[]") out.push(`trigger_conditions ${rule.triggers ?? "absent"} != []`);
  if (!rule.ignoresEnvironment) out.push("lifecycle ignore_changes = [environment] missing");
  if (rule.groups.length === 0) out.push("no action_filters group");
  for (const [i, g] of rule.groups.entries()) {
    if (g.logic !== "all") out.push(`group ${i} logic_type ${g.logic} != all`);
    if (g.conditions.length === 0) out.push(`group ${i} has no condition (an empty filter pages on everything)`);
    if (g.actions.length !== 1 || g.actions[0] !== EMAIL_ROUTE) out.push(`group ${i} actions ${g.actions.join(";")}`);
  }
  return out;
}

type RefCond = { type: string; comparison: { key: string; match: string; value: string } };
export type ReferenceRule = {
  detectorIds?: string[];
  enabled: boolean;
  frequency: number;
  name: string;
  triggerLogicType: string;
  triggerConditions: unknown[];
  actionFilters: {
    logicType: string;
    conditions: RefCond[];
    actions: {
      type: string;
      targetType: string;
      targetIdentifier?: string | null;
      fallthroughType: string;
    }[];
  }[];
};

export const alertReference = (): Record<string, ReferenceRule> =>
  JSON.parse(readFileSync(join(SENTRY_DIR, "alert-reference.json"), "utf8")) as Record<string, ReferenceRule>;

/** The committed reference entry, in the parser's terms, so it can be compared to the parsed `.tf` group for group. */
export function referenceGroups(r: ReferenceRule): Group[] {
  return r.actionFilters.map((f) => ({
    logic: f.logicType,
    conditions: f.conditions.map((c) => {
      if (c.type !== "tagged_event") throw new Error(`unexpected condition type ${c.type}`);
      return { key: c.comparison.key, match: c.comparison.match, value: c.comparison.value };
    }),
    actions: f.actions.map((a) => `${a.type}:${a.targetType}:${a.fallthroughType}`),
  }));
}

/**
 * Groups in an order-free form: the reference projection sorts groups, conditions and actions
 * (tests/scripts/lib/sentry-alert-projection.jq `normalise`), and array order is not semantic on either side.
 */
export const canonGroups = (groups: Group[] | undefined): string[] =>
  (groups ?? [])
    .map((g) => JSON.stringify({ logic: g.logic, conditions: g.conditions.map((c) => JSON.stringify(c)).sort(), actions: [...g.actions].sort() }))
    .sort();

/** The frequency values declared root-wide. */
export const frequencies = (allTf: string): number[] => [...allTf.matchAll(/^\s*frequency_minutes\s*=\s*(\d+)/gm)].map((m) => Number(m[1]));

/** Render a rule in this root's shape (for the mutation rows: a synthesized block, never a copy of a live one). */
export function renderRule(label: string, r: { name: string; frequency: number; triggers?: string; groups: Group[] }): string {
  const groups = r.groups
    .map(
      (g) => `    {
      logic_type = "${g.logic}"
      conditions = [
${g.conditions.map((c) => `        { tagged_event = { key = "${c.key}", match = "${c.match}", value = "${c.value}" } },`).join("\n")}
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },`,
    )
    .join("\n");
  return `resource "sentry_alert" "${label}" {
  organization      = var.sentry_org
  name              = "${r.name}"
  enabled           = true
  frequency_minutes = ${r.frequency}
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = ${r.triggers ?? "[]"}

  action_filters = [
${groups}
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}
`;
}

/** A lifecycle-only trigger group: an open issue swallows every later event (Guard 3 row 6). */
export const LIFECYCLE_ONLY_TRIGGERS = `[
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]`;
