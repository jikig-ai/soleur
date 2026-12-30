import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { describe, it, expect } from "vitest";

// Cross-artifact contract test (#13365 PR-3b).
//
// The `workspaces-luks-drift` Sentry issue-alert pages on LUKS at-rest drift
// and on carried working copies (#14806), across ALL FOUR emit paths:
//   1. server/readiness.ts — in-container prod readiness drift mirror
//      (reportSilentFallback(null, { feature: "workspaces-luks", op: "workspaces-luks-drift", ... }))
//   2. infra/ci-deploy.sh — host-side deploy findmnt/prep/canary gate
//      (`worktrees_luks_emit`)
//   3. infra/workspaces-luks-emit.sh — daily luks-monitor / cutover canary
//      direct-curl envelope (`workspaces_luks_emit`)
//   4. server/carried-copy-review.ts — the 6-hourly review of carried working copies
//
// The Terraform rule `sentry_alert.workspaces_luks_drift` (and its daily drift
// reference in `alert-reference.json`) filters with `logic_type = "all"` on
// `feature == "workspaces-luks"` AND `op == "workspaces-luks-drift"`. Comments
// are stripped from every source before extraction so prose cannot make a
// check pass vacuously, and negative controls at the bottom verify each
// extractor fails on its mutation.

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const read = (rel: string): string => readFileSync(join(root, rel), "utf8");

const stripJs = (t: string): string =>
  t.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
const stripHashComments = (t: string): string =>
  t
    .split("\n")
    .filter((l) => !/^\s*#/.test(l))
    .join("\n");

const tf = stripHashComments(read("infra/sentry/issue-alerts.tf"));
const rootTf = readdirSync(join(root, "infra/sentry"))
  .filter((f) => f.endsWith(".tf"))
  .sort()
  .map((f) => stripHashComments(read(`infra/sentry/${f}`)))
  .join("\n");
const readiness = stripJs(read("server/readiness.ts"));
const ciDeploy = stripHashComments(read("infra/ci-deploy.sh"));
const carriedReview = stripJs(read("server/carried-copy-review.ts"));
const luksEmitSh = stripHashComments(read("infra/workspaces-luks-emit.sh"));
const reference = JSON.parse(read("infra/sentry/alert-reference.json")) as Record<string, any>;

const LABEL = "workspaces_luks_drift";
const NAME = "workspaces-luks-drift";
const FEATURE_TAG = "workspaces-luks";
const ALERT_OP = "workspaces-luks-drift";
const FREQ = 25;

function ruleBlock(src: string, label: string): string {
  const decl = `resource "sentry_alert" "${label}"`;
  const start = src.indexOf(decl);
  if (start === -1) return "";
  const rest = src.slice(start);
  const end = rest.search(/\n\}(?:\n|$)/);
  return end === -1 ? "" : rest.slice(0, end + 2);
}

function bashFunctionBody(src: string, fnName: string): string {
  const decl = `\n${fnName}() {`;
  const start = src.indexOf(decl);
  if (start === -1) return "";
  const end = src.indexOf("\n}", start + decl.length);
  return end === -1 ? "" : src.slice(start, end + 2);
}

interface EmittedPair {
  firstArgNull: boolean;
  feature: string;
  op: string;
}

/** Extract all reportSilentFallback(...) calls in readiness.ts matching the LUKS feature or op. */
function extractReadinessLuksEmits(src: string): EmittedPair[] {
  const calls = [...src.matchAll(/reportSilentFallback\s*\(([^,]+),\s*\{([\s\S]*?)\}\s*,?\s*\)/g)];
  const out: EmittedPair[] = [];
  for (const m of calls) {
    const firstArg = m[1].trim();
    const body = m[2];
    const feature = /\bfeature:\s*"([^"]+)"/.exec(body)?.[1];
    const op = /\bop:\s*"([^"]+)"/.exec(body)?.[1];
    if (feature === FEATURE_TAG || op === ALERT_OP) {
      out.push({
        firstArgNull: firstArg === "null",
        feature: feature ?? "",
        op: op ?? "",
      });
    }
  }
  return out;
}

/** Extract {feature, op} from ci-deploy.sh's worktrees_luks_emit jq payload. */
function extractCiDeployEmit(src: string): { feature: string; op: string } | undefined {
  const body = bashFunctionBody(src, "worktrees_luks_emit");
  if (!body) return undefined;
  const tagsMatch = /tags:\s*\{([^}]*)\}/.exec(body)?.[1];
  if (!tagsMatch) return undefined;
  const feature = /\bfeature:\s*"([^"]+)"/.exec(tagsMatch)?.[1];
  const op = /\bop:\s*"([^"]+)"/.exec(tagsMatch)?.[1];
  if (!feature || !op) return undefined;
  return { feature, op };
}

/** Extract {feature, op} from workspaces-luks-emit.sh's workspaces_luks_emit JSON envelope. */
function extractLuksEmitSh(src: string): { feature: string; op: string } | undefined {
  const body = bashFunctionBody(src, "workspaces_luks_emit");
  if (!body) return undefined;
  const tagsMatch = /"tags":\s*\{([^}]*)\}/.exec(body)?.[1];
  if (!tagsMatch) return undefined;
  const feature = /"feature"\s*:\s*"([^"]+)"/.exec(tagsMatch)?.[1];
  const op = /"op"\s*:\s*"([^"]+)"/.exec(tagsMatch)?.[1];
  if (!feature || !op) return undefined;
  return { feature, op };
}

interface ParsedRuleFilters {
  actionFilterCount: number;
  logicTypes: string[];
  conditions: Array<{ key: string; match: string; value: string }>;
  emailActions: Array<{ targetType: string; fallthroughType: string }>;
}

function extractBracketBody(src: string, key: string): string | undefined {
  const m = new RegExp(`^\\s*${key}\\s*=\\s*\\[`, "m").exec(src);
  if (!m) return undefined;
  const openIdx = m.index + m[0].length - 1;
  let depth = 0;
  for (let i = openIdx; i < src.length; i++) {
    const ch = src[i];
    if (ch === "[") depth++;
    else if (ch === "]") {
      depth--;
      if (depth === 0) return src.slice(openIdx + 1, i);
    }
  }
  return undefined;
}

function parseRuleFilters(block: string): ParsedRuleFilters | undefined {
  const afBody = extractBracketBody(block, "action_filters");
  if (afBody === undefined) return undefined;
  const logicTypes = [...afBody.matchAll(/\blogic_type\s*=\s*"([^"]+)"/g)].map((m) => m[1]);
  const conditions = [...afBody.matchAll(/tagged_event\s*=\s*\{([^}]*)\}/g)].map((m) => {
    const inner = m[1];
    return {
      key: /\bkey\s*=\s*"([^"]+)"/.exec(inner)?.[1] ?? "",
      match: /\bmatch\s*=\s*"([^"]+)"/.exec(inner)?.[1] ?? "",
      value: /\bvalue\s*=\s*"([^"]+)"/.exec(inner)?.[1] ?? "",
    };
  });
  const emailActions = [...afBody.matchAll(/\bemail\s*=\s*\{([^}]*)\}/g)].map((m) => {
    const inner = m[1];
    return {
      targetType: /\btarget_type\s*=\s*"([^"]+)"/.exec(inner)?.[1] ?? "",
      fallthroughType: /\bfallthrough_type\s*=\s*"([^"]+)"/.exec(inner)?.[1] ?? "",
    };
  });
  return {
    actionFilterCount: logicTypes.length,
    logicTypes,
    conditions,
    emailActions,
  };
}

describe("workspaces-luks-drift alert op/feature contract (#13365)", () => {
  const block = ruleBlock(tf, LABEL);

  it("declares sentry_alert.workspaces_luks_drift EXACTLY ONCE in comment-stripped issue-alerts.tf", () => {
    expect(block).not.toBe("");
    const occurrences =
      tf.match(new RegExp(`resource\\s+"sentry_alert"\\s+"${LABEL}"`, "g")) ?? [];
    expect(occurrences).toHaveLength(1);
  });

  it("rule is enabled, on the issue stream, has 1 action_filter (logic_type=all), exact 2 conditions (feature+op), and emails ActiveMembers", () => {
    expect(block).toMatch(new RegExp(`^\\s*name\\s*=\\s*"${NAME}"\\s*$`, "m"));
    expect(block).toMatch(/^\s*enabled\s*=\s*true\s*$/m);
    expect(block).not.toMatch(/^\s*(count|for_each)\s*=/m);
    expect(block).toMatch(
      /^\s*monitor_ids\s*=\s*\[\s*data\.sentry_project_issue_stream_monitor\.web_platform\.id\s*\]\s*$/m,
    );

    const parsed = parseRuleFilters(block);
    expect(parsed).toBeDefined();
    expect(parsed!.actionFilterCount).toBe(1);
    expect(parsed!.logicTypes).toEqual(["all"]);
    expect(parsed!.conditions).toHaveLength(2);
    expect(parsed!.conditions).toEqual([
      { key: "feature", match: "eq", value: FEATURE_TAG },
      { key: "op", match: "eq", value: ALERT_OP },
    ]);
    expect(parsed!.emailActions).toEqual([
      { targetType: "issue_owners", fallthroughType: "ActiveMembers" },
    ]);
  });

  it("pins ALL THREE emitters (readiness.ts single literal-null reportSilentFallback, ci-deploy.sh worktrees_luks_emit, workspaces-luks-emit.sh workspaces_luks_emit)", () => {
    const readinessEmits = extractReadinessLuksEmits(readiness);
    expect(readinessEmits).toEqual([
      { firstArgNull: true, feature: FEATURE_TAG, op: ALERT_OP },
    ]);

    const ciEmit = extractCiDeployEmit(ciDeploy);
    expect(ciEmit).toEqual({ feature: FEATURE_TAG, op: ALERT_OP });

    const shEmit = extractLuksEmitSh(luksEmitSh);
    expect(shEmit).toEqual({ feature: FEATURE_TAG, op: ALERT_OP });

    // It gets the reporter injected, so the call has another name there.
    const reviewCalls = carriedReview.replaceAll("deps.report(", "reportSilentFallback(");
    const reviewEmit = { firstArgNull: true, feature: FEATURE_TAG, op: ALERT_OP };
    expect(extractReadinessLuksEmits(reviewCalls)).toEqual([reviewEmit, reviewEmit]); // per copy, and for a review that cannot finish
  });

  it("frequency_minutes is unique across EVERY .tf file in infra/sentry/ (Sentry POST-time dedup)", () => {
    expect(block).toMatch(new RegExp(`^\\s*frequency_minutes\\s*=\\s*${FREQ}\\s*$`, "m"));
    const all = [...rootTf.matchAll(/^\s*frequency_minutes\s*=\s*(\d+)\s*$/gm)].map((m) =>
      Number(m[1]),
    );
    expect(all.filter((f) => f === FREQ)).toHaveLength(1);
  });

  it("alert-reference.json carries identical rule parity (daily drift probe reference)", () => {
    const r = reference[NAME];
    expect(r).toBeDefined();
    expect(r.name).toBe(NAME);
    expect(r.enabled).toBe(true);
    expect(r.frequency).toBe(FREQ);
    expect(r.triggerLogicType).toBe("single");
    expect(r.triggerConditions).toEqual([
      { type: "event_frequency_count", comparison: { interval: "1h", value: 0 } },
    ]);
    expect(r.actionFilters).toHaveLength(1);
    expect(r.actionFilters[0].logicType).toBe("all");
    expect(r.actionFilters[0].conditions).toEqual([
      {
        type: "tagged_event",
        comparison: { key: "feature", match: "eq", value: FEATURE_TAG },
      },
      {
        type: "tagged_event",
        comparison: { key: "op", match: "eq", value: ALERT_OP },
      },
    ]);
    expect(r.actionFilters[0].actions).toEqual([
      {
        type: "email",
        targetType: "issue_owners",
        targetIdentifier: null,
        fallthroughType: "ActiveMembers",
      },
    ]);
  });

  describe("negative controls: each extractor fails on its mutation", () => {
    it("commented-out Terraform resource is rejected after comment stripping", () => {
      const commentedTf = stripHashComments(
        block
          .split("\n")
          .map((l) => `# ${l}`)
          .join("\n"),
      );
      expect(ruleBlock(commentedTf, LABEL)).toBe("");
    });

    it("commented-out reportSilentFallback in readiness.ts is rejected after comment stripping", () => {
      const commentedReadiness = stripJs(
        read("server/readiness.ts").replace(
          /reportSilentFallback\(null,\s*\{[\s\S]*?op:\s*"workspaces-luks-drift"[\s\S]*?\}\);/,
          (m) => `/* ${m} */`,
        ),
      );
      expect(extractReadinessLuksEmits(commentedReadiness)).toEqual([]);
    });

    it("non-null first argument to reportSilentFallback in readiness.ts fails the literal-null pin", () => {
      const mutated = readiness.replace(
        /reportSilentFallback\(\s*null\s*,(\s*\{\s*feature:\s*"workspaces-luks")/,
        "reportSilentFallback(new Error('x'),$1",
      );
      expect(mutated).not.toBe(readiness);
      expect(extractReadinessLuksEmits(mutated)).toEqual([
        { firstArgNull: false, feature: FEATURE_TAG, op: ALERT_OP },
      ]);
    });

    it("renamed op in readiness.ts, ci-deploy.sh, or workspaces-luks-emit.sh breaks parity", () => {
      const renamedReadiness = readiness.replace(`op: "${ALERT_OP}"`, 'op: "other-op"');
      expect(extractReadinessLuksEmits(renamedReadiness)[0]?.op).toBe("other-op");

      const renamedCi = ciDeploy.replace(`op: "${ALERT_OP}"`, 'op: "other-op"');
      expect(extractCiDeployEmit(renamedCi)?.op).toBe("other-op");

      const renamedSh = luksEmitSh.replace(`"op":"${ALERT_OP}"`, '"op":"other-op"');
      expect(extractLuksEmitSh(renamedSh)?.op).toBe("other-op");
    });

    it("extra condition, changed logic_type, or changed fallthrough_type in issue-alerts.tf is detected", () => {
      const threeConds = block.replace(
        /(\s)conditions = \[\n/,
        '$1conditions = [\n        { tagged_event = { key = "env", match = "eq", value = "prod" } },\n',
      );
      expect(parseRuleFilters(threeConds)?.conditions).toHaveLength(3);

      const anyLogic = block.replace('logic_type = "all"', 'logic_type = "any-short"');
      expect(parseRuleFilters(anyLogic)?.logicTypes).toEqual(["any-short"]);

      const quietFallthrough = block.replace(
        'fallthrough_type = "ActiveMembers"',
        'fallthrough_type = "NoOne"',
      );
      expect(parseRuleFilters(quietFallthrough)?.emailActions[0]?.fallthroughType).toBe("NoOne");
    });
  });
});
