import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import ts from "typescript";
import { describe, expect, it } from "vitest";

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
} from "./helpers/sentry-alert-rule";

// #12668: the cross-artifact contract of the two alerts on the web conversation's read-only GitHub token.
//   installation-token-scope-mismatch  GitHub's reply had a level above read or no levels, or named another repository (any event)
//   mint-gh-token-refused              GitHub refused the mint with 422: a permission it does not hold, or a repository it
//                                      no longer covers. Other statuses pass by themselves or have their own signal
// Each literal below is held to the emitting source and to the rule, so a rename on either side fails here instead of
// silencing the email. The event for a refused shell command (bash-github-refused) is a usage signal and must page nobody.

type Contract = {
  label: string;
  name: string;
  frequency: number;
  file: string;
  feature: string;
  op: string;
  /** Tags every report of this op carries. */
  everyTag: string[];
  fingerprint: boolean;
  /** What the rule asks for beyond feature and op. */
  filter: Record<string, string>;
};

const MISMATCH: Contract = {
  label: "installation_token_scope_mismatch",
  name: "installation-token-scope-mismatch",
  frequency: 66,
  file: "server/github-app.ts",
  feature: "github-app",
  op: "installation-token-scope-mismatch",
  everyTag: ["cause"],
  fingerprint: false,
  filter: {},
};
const MINT: Contract = {
  label: "mint_gh_token_refused",
  name: "mint-gh-token-refused",
  frequency: 1443,
  file: "server/cc-dispatcher.ts",
  feature: "cc-dispatcher",
  op: "mint-gh-token",
  everyTag: ["reason", "status"],
  fingerprint: true,
  filter: { status: "422" },
};
const CONTRACTS = [MISMATCH, MINT];
/** The usage signal: a push or a `gh` write that GitHub refused in the shell. */
const USAGE_OP = "bash-github-refused";

// ── The emitting source, read with the TypeScript parser ─────────────────────────────────────────────────────────────

type Source = { file: string; text: string };
type Report = { file: string; fn: string; first: string; feature?: string; tags: string[]; fingerprint: boolean };

/** The property names an expression can contribute to an object: literals, spreads, `x ? {…} : {…}`, and a local const. */
function propertyNames(expr: ts.Expression | undefined, sf: ts.SourceFile, seen = new Set<string>()): string[] {
  if (!expr) return [];
  if (ts.isParenthesizedExpression(expr) || ts.isAsExpression(expr) || ts.isSatisfiesExpression(expr)) return propertyNames(expr.expression, sf, seen);
  if (ts.isConditionalExpression(expr)) return [...propertyNames(expr.whenTrue, sf, seen), ...propertyNames(expr.whenFalse, sf, seen)];
  if (ts.isBinaryExpression(expr)) return propertyNames(expr.right, sf, seen);
  if (ts.isIdentifier(expr)) {
    if (seen.has(expr.text)) return [];
    seen.add(expr.text);
    let init: ts.Expression | undefined;
    const find = (n: ts.Node): void => {
      if (ts.isVariableDeclaration(n) && ts.isIdentifier(n.name) && n.name.text === expr.text) init ??= n.initializer;
      ts.forEachChild(n, find);
    };
    find(sf);
    return propertyNames(init, sf, seen);
  }
  if (!ts.isObjectLiteralExpression(expr)) return [];
  return expr.properties.flatMap((p) =>
    ts.isSpreadAssignment(p) ? propertyNames(p.expression, sf, seen) : p.name && (ts.isIdentifier(p.name) || ts.isStringLiteral(p.name)) ? [p.name.text] : [],
  );
}

/** Every call `fn(first, { …, op: "<op>", … })`, in code only: a comment or a string is not a call. */
function reportsOf(op: string, sources: readonly Source[]): Report[] {
  return sources
    .filter(({ text }) => text.includes(op))
    .flatMap(({ file, text }) => {
      const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true);
      const out: Report[] = [];
      const visit = (n: ts.Node): void => {
        if (ts.isCallExpression(n) && n.arguments[1] && ts.isObjectLiteralExpression(n.arguments[1])) {
          const prop = (name: string) =>
            (n.arguments[1] as ts.ObjectLiteralExpression).properties
              .filter(ts.isPropertyAssignment)
              .find((p) => p.name.getText(sf) === name)?.initializer;
          const literal = (name: string) => {
            const v = prop(name);
            return v && ts.isStringLiteralLike(v) ? v.text : undefined;
          };
          if (literal("op") === op) {
            out.push({
              file,
              fn: n.expression.getText(sf),
              first: n.arguments[0].getText(sf),
              feature: literal("feature"),
              tags: propertyNames(prop("tags"), sf),
              fingerprint: prop("fingerprint") !== undefined,
            });
          }
        }
        ts.forEachChild(n, visit);
      };
      visit(sf);
      return out;
    });
}

function emitterViolations(c: Contract, sources: readonly Source[]): string[] {
  const reports = reportsOf(c.op, sources);
  if (reports.length === 0) return [`no report with op "${c.op}"`];
  const out: string[] = [];
  for (const r of reports) {
    if (r.file !== c.file) out.push(`reported from ${r.file}, not ${c.file}`);
    // The undebounced error-level report: a debounced or lower-level one could lose the event the rule waits for.
    if (r.fn !== "reportSilentFallback") out.push(`reported with ${r.fn}`);
    // An Error first is captured by the pino mirror, and Sentry then drops the tagged event (#8629).
    if (r.first !== "null") out.push(`first argument ${r.first}, not null`);
    if (r.feature !== c.feature) out.push(`feature ${r.feature}`);
    for (const t of c.everyTag) if (!r.tags.includes(t)) out.push(`a report without the tag ${t}`);
    if (c.fingerprint && !r.fingerprint) out.push("a report without a fingerprint");
  }
  return out;
}

function serverSources(): Source[] {
  const walk = (dir: string): string[] =>
    readdirSync(join(APP_ROOT, dir), { withFileTypes: true }).flatMap((e) =>
      e.isDirectory() ? walk(`${dir}/${e.name}`) : e.name.endsWith(".ts") ? [`${dir}/${e.name}`] : [],
    );
  return walk("server").map((file) => ({ file, text: readFileSync(join(APP_ROOT, file), "utf8") }));
}

// ── The rules ────────────────────────────────────────────────────────────────────────────────────────────────────────

const expectedGroups = (c: Contract, over: Partial<Pick<Contract, "feature" | "op" | "filter">> = {}): Group[] => {
  const { feature, op, filter } = { ...c, ...over };
  return [
    {
      logic: "all",
      conditions: Object.entries({ feature, op, ...filter }).map(([key, value]) => ({ key, match: "eq", value })),
      actions: ["email:issue_owners:ActiveMembers"],
    },
  ];
};

function ruleViolations(c: Contract, tf: string): string[] {
  const rule = parseRule(tf, c.label);
  const out = shapeViolations(rule, c.label, { name: c.name, frequency: c.frequency });
  if (!rule) return out;
  if (rule.monitorIds !== "[data.sentry_project_issue_stream_monitor.web_platform.id]") out.push(`monitor_ids ${rule.monitorIds}`);
  if (rule.extraConditionCount + rule.extraActionCount !== 0) out.push("a condition or action the parser does not know");
  if (JSON.stringify(canonGroups(rule.groups)) !== JSON.stringify(canonGroups(expectedGroups(c)))) out.push(`groups ${JSON.stringify(rule.groups)}`);
  return out;
}

function referenceViolations(c: Contract, ref: ReferenceRule | undefined): string[] {
  if (!ref) return ["no alert-reference.json entry"];
  const { actionFilters, ...rest } = ref;
  const want = { detectorIds: ["1213799"], enabled: true, frequency: c.frequency, name: c.name, triggerConditions: [], triggerLogicType: "single" };
  const out: string[] = [];
  if (JSON.stringify(Object.entries(rest).sort()) !== JSON.stringify(Object.entries(want).sort())) out.push(`entry ${JSON.stringify(rest)}`);
  if (JSON.stringify(canonGroups(referenceGroups(ref))) !== JSON.stringify(canonGroups(expectedGroups(c)))) out.push(`groups ${JSON.stringify(actionFilters)}`);
  if (actionFilters.some((f) => f.actions.some((a) => a.targetIdentifier !== null))) out.push("targetIdentifier");
  return out;
}

/** The labels of every rule in the root that an event with these tags reaches. */
const rulesReachedBy = (allTf: string, tags: Record<string, string>): string[] =>
  [...allTf.matchAll(/^resource\s+"sentry_alert"\s+"([^"]+)"/gm)]
    .map((m) => m[1])
    .filter((label) => parseRule(allTf, label)?.groups.some((g) => g.conditions.length > 0 && groupAdmits(g, tags)));

const tf = issueAlertsTf();
const allTf = allSentryTf();
const sources = serverSources();

describe.each(CONTRACTS)("$name (#12668)", (c) => {
  it(`the source reports op ${c.op} from ${c.file} as the rule expects`, () => {
    expect(emitterViolations(c, sources)).toEqual([]);
  });

  it("the rule routes exactly that feature and op, on every event, to a person", () => {
    expect(ruleViolations(c, tf)).toEqual([]);
  });

  it(`frequency_minutes ${c.frequency} is declared once in the root`, () => {
    expect(frequencies(allTf).filter((f) => f === c.frequency)).toHaveLength(1);
  });

  it("the committed alert-reference.json entry equals the rule", () => {
    expect(referenceViolations(c, alertReference()[c.name] as ReferenceRule | undefined)).toEqual([]);
  });
});

describe("the follow-through probe (scripts/followthroughs/readonly-shell-token-12668.sh)", () => {
  const query = /^readonly QUERY='(.*)'$/m.exec(readFileSync(join(APP_ROOT, "../../scripts/followthroughs/readonly-shell-token-12668.sh"), "utf8"))?.[1] ?? "";
  it("asks for the op names that the source reports", () => {
    expect([...query.matchAll(/\bop:([\w-]+)/g)].map((m) => m[1]).sort()).toEqual([USAGE_OP, ...CONTRACTS.map((c) => c.op)].sort());
    expect(sources.find((s) => s.file === "server/cc-dispatcher.ts")?.text).toContain(`op: "${USAGE_OP}"`);
  });
});

describe("who is paged (#12668)", () => {
  it("a scope mismatch reaches its own rule only, whatever the cause", () => {
    for (const cause of ["permissions_missing", "level_not_read", "level_not_asked", "repository_mismatch"]) {
      expect(rulesReachedBy(allTf, { feature: MISMATCH.feature, op: MISMATCH.op, cause }), cause).toEqual([MISMATCH.label]);
    }
  });

  it("a mint failure reaches its rule with status 422 only", () => {
    const event = { feature: MINT.feature, op: MINT.op, reason: "http_error" };
    expect(rulesReachedBy(allTf, { ...event, status: "422" })).toEqual([MINT.label]);
    for (const status of ["401", "403", "404", "500", "503"]) expect(rulesReachedBy(allTf, { ...event, status }), status).toEqual([]);
    // An unparsable repository URL: nothing was asked of GitHub, so there is no HTTP status.
    expect(rulesReachedBy(allTf, { ...event, reason: "repo_unparsed", status: "none" })).toEqual([]);
  });

  it("a shell command that GitHub refused reaches no rule: it is a usage signal", () => {
    for (const code of ["gh_permission_refused", "git_push_refused"]) {
      expect(rulesReachedBy(allTf, { feature: "cc-dispatcher", op: "bash-github-refused", code }), code).toEqual([]);
    }
  });
});

describe("negative controls: each wrong artifact is refused, the synthesized right one is not (#12668)", () => {
  const rule = (c: Contract, over: { triggers?: string; frequency?: number; groups?: Group[] } = {}) =>
    renderRule(c.label, { name: c.name, frequency: c.frequency, groups: expectedGroups(c), ...over });

  it.each(CONTRACTS)("rule $name", (c) => {
    expect(ruleViolations(c, rule(c))).toEqual([]);
    expect(ruleViolations(c, "")).not.toEqual([]);
    expect(ruleViolations(c, rule(c, { triggers: LIFECYCLE_ONLY_TRIGGERS }))).not.toEqual([]);
    expect(ruleViolations(c, rule(c, { frequency: 64 }))).not.toEqual([]);
    expect(ruleViolations(c, rule(c, { groups: expectedGroups(c, { op: `${c.op}s` }) }))).not.toEqual([]);
    expect(ruleViolations(c, rule(c, { groups: expectedGroups(c, { feature: "other" }) }))).not.toEqual([]);
    expect(ruleViolations(c, rule(c, { groups: expectedGroups(c, { filter: { status: "403" } }) }))).not.toEqual([]);
  });

  it("a mint rule without the status filter would page on every status", () => {
    const wide = rule(MINT, { groups: expectedGroups(MINT, { filter: {} }) });
    expect(ruleViolations(MINT, wide)).not.toEqual([]);
    expect(rulesReachedBy(wide, { feature: MINT.feature, op: MINT.op, status: "503" })).toEqual([MINT.label]);
  });

  const mismatchCall = 'reportSilentFallback(null, { feature: "github-app", op: "installation-token-scope-mismatch", tags: { cause }, extra: { cause } });';
  const mintCalls = `
    const failure = { reason, ...(status ? { status } : { status: "none" }) };
    reportSilentFallback(null, { feature: "cc-dispatcher", op: "mint-gh-token", tags: failure, extra: { ...failure, userId }, fingerprint: ["mint-gh-token", reason, status] });
    reportSilentFallback(null, { feature: "cc-dispatcher", op: "mint-gh-token", tags: { reason: "repo_unparsed", status: "none" }, fingerprint: ["mint-gh-token", "repo_unparsed"] });`;
  const inFile = (c: Contract, text: string, file = c.file): Source[] => [{ file, text }];

  it.each([
    [MISMATCH, mismatchCall],
    [MINT, mintCalls],
  ] as const)("source %#", (c, text) => {
    expect(emitterViolations(c, inFile(c, text))).toEqual([]);
    expect(emitterViolations(c, inFile(c, `// ${text.replaceAll("\n", " ")}`)), "a comment is no report").toEqual([`no report with op "${c.op}"`]);
    expect(emitterViolations(c, inFile(c, text.replaceAll(`op: "${c.op}"`, `op: "${c.op}-2"`))), "renamed op").not.toEqual([]);
    expect(emitterViolations(c, inFile(c, text.replaceAll(`feature: "${c.feature}"`, 'feature: "other"'))), "other feature").not.toEqual([]);
    expect(emitterViolations(c, inFile(c, text.replace("(null,", "(err,"))), "an Error first").toEqual(["first argument err, not null"]);
    expect(emitterViolations(c, inFile(c, text.replace("reportSilentFallback", "warnSilentFallback"))), "a warning").toEqual(["reported with warnSilentFallback"]);
    expect(emitterViolations(c, [...inFile(c, text), ...inFile(c, text, "server/other.ts")]), "a second file").not.toEqual([]);
  });

  it("source: a missing tag or fingerprint", () => {
    expect(emitterViolations(MISMATCH, inFile(MISMATCH, mismatchCall.replace("tags: { cause }, ", "")))).toEqual(["a report without the tag cause"]);
    expect(emitterViolations(MINT, inFile(MINT, mintCalls.replace('...(status ? { status } : { status: "none" })', "")))).toEqual(["a report without the tag status"]);
    expect(emitterViolations(MINT, inFile(MINT, mintCalls.replace('reason: "repo_unparsed", ', "")))).toEqual(["a report without the tag reason"]);
    expect(emitterViolations(MINT, inFile(MINT, mintCalls.replace(', fingerprint: ["mint-gh-token", "repo_unparsed"]', "")))).toEqual(["a report without a fingerprint"]);
  });
});
