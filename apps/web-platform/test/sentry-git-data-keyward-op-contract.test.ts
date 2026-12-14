import { existsSync, readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { describe, it, expect } from "vitest";

// Cross-artifact contract for keyward slice B-2's git-data paging (#13890, ADR-341, CTO rulings T10, R1, R2, D5).
//
// Three emitters and one routing file must agree:
//   apps/web-platform/infra/git-data-luks-reopen.sh   at most one row per reopen run (a noop run sends none): luks_reopen_ok (info)
//                                                     or luks_reopen_fallback (error)
//   apps/web-platform/infra/keyward-enroll.sh         keyward_enroll_ok (info) or keyward_enroll (error)
//   scripts/lib/git-data-keyward-preconditions.sh     keyward_unpaired_replace (error, CI side, label=prd)
//   apps/web-platform/infra/sentry/issue-alerts.tf    git-data-keyward (50), git-data-keyward-hygiene (9),
//                                                     git-data-keyward-unpaired (8), plus keyward_host_dl and
//                                                     liveness_fetch on git-data-boot-fatal
// A stage the emitters send that no rule routes is a write-only page; a rule value nobody emits is a dark page; a rule
// without `label eq prd` pages on every rung-2 rehearsal boot (R2). This file binds them by DERIVING the stage set from
// the emitters' own `git-data-emit` call sites, never by restating it alone.
//
// The derivation is narrow on purpose. A call is `git-data-emit "<msg>" <stage> <level> [detail] [k=v ...]` (the
// emitter's documented usage). A literal stage token is taken as is; a `$VAR` stage token resolves to every literal
// that file assigns to VAR. A call shape the extractor cannot read (a wrapper function, tags in an unquoted variable)
// reds here by name instead of passing silently: the emitter authors keep the documented shape, with `label=` among
// the call's own k=v arguments.
//
// Whole-line `#` comments are stripped from every shell file and every HCL comment from the .tf before any assertion,
// so prose that quotes a literal cannot satisfy an anchor that pins code (cq-assert-anchor-not-bare-token).

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const repo = join(root, "../..");

const EMITTERS = {
  reopen: join(root, "infra/git-data-luks-reopen.sh"),
  enroll: join(root, "infra/keyward-enroll.sh"),
  preconditions: join(repo, "scripts/lib/git-data-keyward-preconditions.sh"),
} as const;
const TEMPLATE = join(root, "infra/cloud-init-git-data.yml");

// Stage vocabulary per emitter (T10, PR-C4). Exact sets: a new stage in either file is a routing decision, made here.
const REOPEN_STAGES = ["luks_reopen_fallback", "luks_reopen_ok"] as const;
const ENROLL_STAGES = ["keyward_enroll", "keyward_enroll_ok"] as const;
const INFO_STAGES = ["luks_reopen_ok", "keyward_enroll_ok"] as const;
const PAGING_STAGES = ["luks_reopen_fallback", "keyward_enroll"] as const;
const UNPAIRED_STAGE = "keyward_unpaired_replace";
// T1 and the host fetch: birth-time fatals that join git-data-boot-fatal, never the keyward rules.
const NEW_FATAL_STAGES = ["keyward_host_dl", "liveness_fetch"] as const;

const RULES = {
  git_data_keyward: { name: "git-data-keyward", freq: 50 },
  git_data_keyward_hygiene: { name: "git-data-keyward-hygiene", freq: 9 },
  git_data_keyward_unpaired: { name: "git-data-keyward-unpaired", freq: 8 },
} as const;

const read = (p: string): string => readFileSync(p, "utf8");

// String-aware HCL comment stripper (the sentry-git-data-erasure-redrive-alert-op-contract.test.ts shape): `#`, `//`
// and `/* */` outside double-quoted strings.
export function stripHcl(t: string): string {
  let out = "";
  let inStr = false;
  for (let i = 0; i < t.length; i++) {
    const c = t[i];
    if (inStr) {
      out += c;
      if (c === "\\" && i + 1 < t.length) out += t[++i];
      else if (c === '"') inStr = false;
      continue;
    }
    if (c === '"') {
      inStr = true;
      out += c;
    } else if (c === "#" || (c === "/" && t[i + 1] === "/")) {
      while (i < t.length && t[i] !== "\n") i++;
      out += "\n";
    } else if (c === "/" && t[i + 1] === "*") {
      const end = t.indexOf("*/", i + 2);
      i = end < 0 ? t.length : end + 1;
    } else out += c;
  }
  return out;
}

/** Whole-line `#` comments become empty lines (line structure kept), then backslash continuations are joined. */
export function shellCode(src: string): string {
  return src
    .split("\n")
    .map((l) => (/^\s*#/.test(l) ? "" : l))
    .join("\n")
    .replace(/\\\n\s*/g, " ");
}

/** Reads an emitter, failing with a named message while the file has not landed yet. */
function emitter(path: string): string {
  expect(existsSync(path), `emitter not present yet: ${path} (B-2 workstream lands it)`).toBe(true);
  return shellCode(read(path));
}

export type EmitCall = { stageToken: string; levelToken: string; args: string; stages: string[]; levels: string[] };

const TOKEN = String.raw`"?(\$\{?[A-Za-z_][A-Za-z0-9_]*\}?|[A-Za-z0-9_]+)"?`;
// A CALL, not a mention: `git-data-emit` at command position (line start, or after `;`, `&&`, `||`,
// `(`, `{`, `then`, `do`, `else`) with a QUOTED message first, the documented shape
// `git-data-emit "<msg>" <stage> <level> [detail] [k=v ...]`. A string that merely names the emitter
// (e.g. a printf diagnostic "git-data-emit rc=$1 after ...") is neither, so it is not a call.
const EMIT_RE = new RegExp(
  String.raw`(?:^|[;&|({]|\b(?:then|do|else))[ \t]*git-data-emit[ \t]+("(?:[^"\\]|\\.)*"|'[^']*')[ \t]+` +
    TOKEN + String.raw`[ \t]+` + TOKEN + String.raw`([^\n]*)`,
  "gm",
);

/** Every literal value the file assigns to VAR (`VAR=x`, `VAR="x"`, `local VAR=x`, `VAR=x;`). */
export function assignedLiterals(code: string, name: string): string[] {
  const re = new RegExp(String.raw`(?:^|[\s;(&|])${name}=("?)([A-Za-z0-9_]+)\1(?=$|[\s;)&|])`, "gm");
  return [...new Set([...code.matchAll(re)].map((m) => m[2]))];
}

function resolveToken(code: string, tok: string): string[] {
  const v = /^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$/.exec(tok);
  return v ? assignedLiterals(code, v[1]) : [tok];
}

/**
 * True when the call's own arguments carry `label=`: literally, or through an expanded array
 * (`"${NAME[@]}"`) whose EVERY plain assignment `NAME=( ... )` in the file contains a `label=` element
 * (a `+=` append cannot remove it; a re-assignment without it would). Assignments are single-line after
 * shellCode joins continuations.
 */
export function argsCarryLabel(code: string, args: string): boolean {
  if (/(^|[\s"'])label=/.test(args)) return true;
  for (const m of args.matchAll(/"\$\{([A-Za-z_][A-Za-z0-9_]*)\[@\]\}"/g)) {
    const assigns = [...code.matchAll(new RegExp(String.raw`(?:^|[\s;(&|])${m[1]}=\(([^\n]*)\)`, "gm"))].map((a) => a[1]);
    if (assigns.length > 0 && assigns.every((a) => /(^|[\s"'])label=/.test(a))) return true;
  }
  return false;
}

/** Every `git-data-emit` call in a comment-stripped, continuation-joined shell corpus. */
export function emitCalls(code: string): EmitCall[] {
  return [...code.matchAll(EMIT_RE)].map((m) => ({
    stageToken: m[2],
    levelToken: m[3],
    args: m[4],
    stages: resolveToken(code, m[2]),
    levels: resolveToken(code, m[3]),
  }));
}

/** A jq object key set to a string literal: `key: "value"` as its own member (after `{` or `,`, before `,` or `}`). */
const jqMember = (key: string, value: string) => new RegExp(String.raw`(?:^|[{,])\s*${key}:\s*"${value}"\s*(?=[,}])`);
const STAGE_MEMBER = jqMember("stage", UNPAIRED_STAGE);
const LABEL_MEMBER = jqMember("label", "prd");

/**
 * The unpaired-replace event bodies (T4(ii), R1): the single-quoted jq object filters that set
 * `stage: "keyward_unpaired_replace"`. The Sentry body carries stage and label inside `tags: {…}` (the
 * rule's tagged_event filters read tags); the Better Stack body carries them at top level. Both are
 * required, and every body that names the stage also names `label: "prd"` in the same object.
 * Throws (via expect) on any deviation, so it runs on mutated copies too.
 */
export function assertUnpairedEmit(code: string): void {
  const objects = [...code.matchAll(/'(\{[^']*\})'/g)].map((m) => {
    const tags = /\btags:\s*\{([^{}]*)\}/.exec(m[1])?.[1] ?? null;
    return { tags, top: m[1].replace(/\btags:\s*\{[^{}]*\}/, "") };
  });
  const bodies = objects.filter((o) => STAGE_MEMBER.test(o.top) || (o.tags !== null && STAGE_MEMBER.test(o.tags)));
  expect(bodies.length, `no jq event body sets stage "${UNPAIRED_STAGE}"`).toBeGreaterThan(0);
  const sentry = bodies.filter((o) => o.tags !== null && STAGE_MEMBER.test(o.tags) && LABEL_MEMBER.test(o.tags));
  expect(sentry.length, `no Sentry body with tags {stage: "${UNPAIRED_STAGE}", label: "prd"}`).toBe(1);
  const betterStack = bodies.filter((o) => o.tags === null && STAGE_MEMBER.test(o.top) && LABEL_MEMBER.test(o.top));
  expect(betterStack.length, `no Better Stack body with top-level stage "${UNPAIRED_STAGE}" and label "prd"`).toBe(1);
  for (const o of bodies) {
    const where = o.tags !== null && STAGE_MEMBER.test(o.tags) ? o.tags : o.top;
    expect(LABEL_MEMBER.test(where), `a body sets stage "${UNPAIRED_STAGE}" without label "prd" beside it`).toBe(true);
  }
}

function ruleBlock(src: string, label: string): string {
  return src.match(new RegExp(`resource\\s+"sentry_alert"\\s+"${label}"\\s*\\{[\\s\\S]*?\\n\\}(?:\\n|$)`))?.[0] ?? "";
}

type Cond = { key: string; match: string; value: string };
export function conditions(block: string): Cond[] {
  const af = block.indexOf("action_filters");
  if (af === -1) return [];
  return [...block.slice(af).matchAll(/tagged_event\s*=\s*\{([^}]*)\}/g)].map((m) => ({
    key: /key\s*=\s*"([^"]*)"/.exec(m[1])?.[1] ?? "",
    match: /match\s*=\s*"([^"]*)"/.exec(m[1])?.[1] ?? "",
    value: /value\s*=\s*"([^"]*)"/.exec(m[1])?.[1] ?? "",
  }));
}

/** Stage values a rule routes: `eq` rows and the comma-joined `in` rows. */
export function routedStages(block: string): string[] {
  return conditions(block)
    .filter((c) => c.key === "stage")
    .flatMap((c) => (c.match === "in" ? c.value.split(",").map((s) => s.trim()) : [c.value]));
}

/**
 * The empty trigger group (#13559, README "Trigger conditions Sentry accepts"): `trigger_conditions = []` always fires,
 * so a matching row pages unless the same (rule, issue group) paged within `frequency_minutes`. git-data-emit sends the
 * caller's message with no fingerprint, so each distinct message is its own issue group. Only the error stages vary
 * their message (class and reason in it); the info and boot-fatal stages send one fixed message per stage. A recurring
 * message lands in its already-open group, where a lifecycle trigger would not fire again. Sentry refuses
 * `event_frequency_count` as a trigger on every write (Guard 5), and no `legacy_trigger_conditions` line may sit beside
 * the empty group. Read on one comment-stripped rule block. A second assignment beside the empty group is not checked
 * here: Terraform refuses a redefined attribute.
 */
export function assertEmptyTriggerGroup(block: string, label: string): void {
  expect(block, `${label}: trigger_conditions = []`).toMatch(/^\s*trigger_conditions\s*=\s*\[\s*\]\s*$/m);
  expect(block, `${label}: no legacy_trigger_conditions line`).not.toMatch(/^\s*legacy_trigger_conditions\b/m);
}

/** Structural assertions on one comment-stripped rule block. Throws on any deviation (used on mutated copies too). */
export function assertKeywardRule(src: string, label: keyof typeof RULES): void {
  const { name, freq } = RULES[label];
  const b = ruleBlock(src, label);
  expect(b, `resource sentry_alert.${label} present`).not.toBe("");
  expect(b).toMatch(new RegExp(`^\\s*name\\s*=\\s*"${name}"\\s*$`, "m"));
  expect(b).toMatch(/^\s*enabled\s*=\s*true\s*$/m);
  expect(b).toMatch(new RegExp(`^\\s*frequency_minutes\\s*=\\s*${freq}\\s*$`, "m"));
  expect(b).toMatch(/monitor_ids\s*=\s*\[data\.sentry_project_issue_stream_monitor\.web_platform\.id\]/);
  // Empty trigger group, as git_data_boot_fatal (assertEmptyTriggerGroup says why).
  assertEmptyTriggerGroup(b, label);
  // R2: a `label eq prd` filter needs `all`; `any`/`any-short` would page on any rehearsal row.
  const logic = [...b.matchAll(/logic_type\s*=\s*"([^"]+)"/g)].map((m) => m[1]);
  expect(logic, `${label} logic_type`).toEqual(["all"]);
  const conds = conditions(b);
  expect(
    conds.filter((c) => c.key === "label" && c.match === "eq" && c.value === "prd"),
    `${label} carries label eq prd`,
  ).toHaveLength(1);
  expect(b).toMatch(/email\s*=\s*\{\s*target_type\s*=\s*"issue_owners",\s*fallthrough_type\s*=\s*"ActiveMembers"\s*\}/);
  expect(b).not.toMatch(/\b(count|for_each)\s*=/);
}

const tf = stripHcl(read(join(root, "infra/sentry/issue-alerts.tf")));
const rootTf = readdirSync(join(root, "infra/sentry"))
  .filter((f) => f.endsWith(".tf"))
  .sort()
  .map((f) => stripHcl(read(join(root, "infra/sentry", f))))
  .join("\n");
const reference = JSON.parse(read(join(root, "infra/sentry/alert-reference.json"))) as Record<string, any>;
const allRuleLabels = [...tf.matchAll(/^resource\s+"sentry_alert"\s+"([a-z0-9_]+)"/gm)].map((m) => m[1]);

describe("git-data keyward rules: structure (R1, R2)", () => {
  it("each of the three rules is ActiveMembers, all(label eq prd, …), an empty trigger group, its own frequency", () => {
    for (const label of Object.keys(RULES) as (keyof typeof RULES)[]) assertKeywardRule(tf, label);
  });

  it("each rule's second filter is exactly the planned one", () => {
    const nonLabel = (label: string) => conditions(ruleBlock(tf, label)).filter((c) => c.key !== "label");
    expect(nonLabel("git_data_keyward")).toEqual([
      { key: "stage", match: "in", value: "luks_reopen_fallback,keyward_enroll" },
    ]);
    expect(nonLabel("git_data_keyward_hygiene")).toEqual([{ key: "kw_warn", match: "eq", value: "1" }]);
    expect(nonLabel("git_data_keyward_unpaired")).toEqual([{ key: "stage", match: "eq", value: UNPAIRED_STAGE }]);
  });

  it("frequencies 50, 9 and 8 are each used by exactly one rule in the whole Sentry root (taken-set check)", () => {
    const all = [...rootTf.matchAll(/^\s*frequency_minutes\s*=\s*(\d+)\s*$/gm)].map((m) => Number(m[1]));
    for (const { name, freq } of Object.values(RULES)) {
      expect(all.filter((f) => f === freq), `${name} frequency ${freq} is shared`).toHaveLength(1);
    }
  });

  it("the unpaired audit event has its own rule and shares none with the per-boot signals (R1)", () => {
    for (const label of allRuleLabels.filter((l) => l !== "git_data_keyward_unpaired")) {
      expect(routedStages(ruleBlock(tf, label)), label).not.toContain(UNPAIRED_STAGE);
    }
  });
});

describe("git-data keyward rules: emitter reconciliation (T10, D5)", () => {
  it("the reopen script's stage vocabulary is exactly luks_reopen_ok / luks_reopen_fallback", () => {
    const calls = emitCalls(emitter(EMITTERS.reopen));
    const unread = calls.filter((c) => c.stages.length === 0).map((c) => c.stageToken);
    expect(unread, "a stage token with no literal assignment in the file").toEqual([]);
    expect([...new Set(calls.flatMap((c) => c.stages))].sort()).toEqual([...REOPEN_STAGES].sort());
  });

  it("the enroll wrapper's stage vocabulary is exactly keyward_enroll_ok / keyward_enroll", () => {
    const calls = emitCalls(emitter(EMITTERS.enroll));
    const unread = calls.filter((c) => c.stages.length === 0).map((c) => c.stageToken);
    expect(unread, "a stage token with no literal assignment in the file").toEqual([]);
    expect([...new Set(calls.flatMap((c) => c.stages))].sort()).toEqual([...ENROLL_STAGES].sort());
  });

  it("every emit of a listed stage carries a label= tag among its own arguments (R2)", () => {
    for (const path of [EMITTERS.reopen, EMITTERS.enroll]) {
      const calls = emitCalls(emitter(path)).filter((c) =>
        c.stages.some((s) => (REOPEN_STAGES as readonly string[]).includes(s) || (ENROLL_STAGES as readonly string[]).includes(s)),
      );
      expect(calls.length, `${path}: no emit call found`).toBeGreaterThan(0);
      const code = emitter(path);
      for (const c of calls) {
        expect(argsCarryLabel(code, c.args), `${path}: emit of ${c.stages.join("|")} has no label= tag (args: ${c.args})`).toBe(true);
      }
    }
  });

  it("the template's keyward_enroll launch rows carry label= among their own arguments (R2, K1.1)", () => {
    // The runcmd calls the emitter by absolute path; normalise it to the command-position shape EMIT_RE reads.
    const code = shellCode(read(TEMPLATE)).replaceAll("/usr/local/bin/git-data-emit", "git-data-emit");
    const calls = emitCalls(code).filter((c) => c.stages.some((s) => (ENROLL_STAGES as readonly string[]).includes(s)));
    expect(calls.length, "the birth launch and reprint enable rows").toBe(2);
    for (const c of calls) {
      expect(argsCarryLabel(code, c.args), `template emit has no label= tag (args: ${c.args})`).toBe(true);
      // FR-DI4/FR-T3: a launch row is keyward_enroll/error and names the server like the emitters do.
      expect([c.stages, c.levels], `template emit stage/level (args: ${c.args})`).toEqual([["keyward_enroll"], ["error"]]);
      expect(c.args, "template emit has no server_id= tag").toMatch(/(^|[\s"])server_id=\$_kw_sid"?(\s|$)/);
      expect(c.args, "template emit has no op=launch tag").toMatch(/(^|[\s"])op=launch"?(\s|$)/);
    }
    expect(assignedLiterals(code, "_kw_sid"), "_kw_sid falls back to unknown, never unset").toEqual(["unknown"]);
  });

  it("literal levels match the severity split: success rows info, failure rows error or fatal", () => {
    for (const path of [EMITTERS.reopen, EMITTERS.enroll]) {
      for (const c of emitCalls(emitter(path))) {
        if (c.stages.length !== 1 || c.levels.length !== 1) continue; // a variable pairing is the runtime suite's job
        const [s] = c.stages;
        const [l] = c.levels;
        if ((INFO_STAGES as readonly string[]).includes(s)) expect(l, `${s} level`).toBe("info");
        if ((PAGING_STAGES as readonly string[]).includes(s)) expect(["error", "fatal"], `${s} level`).toContain(l);
      }
    }
  });

  it("git-data-keyward routes exactly the emitters' failure stages; success stages reach no rule at all", () => {
    const emitted = new Set([
      ...emitCalls(emitter(EMITTERS.reopen)).flatMap((c) => c.stages),
      ...emitCalls(emitter(EMITTERS.enroll)).flatMap((c) => c.stages),
    ]);
    const failures = [...emitted].filter((s) => !(INFO_STAGES as readonly string[]).includes(s)).sort();
    expect(routedStages(ruleBlock(tf, "git_data_keyward")).sort()).toEqual(failures);
    expect(failures).toEqual([...PAGING_STAGES].sort());
    // git_data_boot_fatal has no level condition, so an info stage on ANY stage rule pages on every healthy boot.
    for (const label of allRuleLabels) {
      for (const s of INFO_STAGES) expect(routedStages(ruleBlock(tf, label)), `${label} routes ${s}`).not.toContain(s);
    }
  });

  it("keyward stages stay off git-data-boot-fatal (T10)", () => {
    const fatal = routedStages(ruleBlock(tf, "git_data_boot_fatal"));
    for (const s of [...REOPEN_STAGES, ...ENROLL_STAGES, UNPAIRED_STAGE]) expect(fatal, s).not.toContain(s);
  });

  it("kw_warn is only ever set to 1 by the emitters, and both set it (hygiene rule input, R2/D5)", () => {
    for (const path of [EMITTERS.reopen, EMITTERS.enroll]) {
      const code = emitter(path);
      const vals = [...code.matchAll(/\bkw_warn=("?)([^"\s;)]*)\1/g)].map((m) => m[2]);
      expect(vals.length, `${path}: no kw_warn= tag`).toBeGreaterThan(0);
      for (const v of vals) expect(v, `${path}: kw_warn value`).toBe("1");
    }
  });

  it("the preconditions lib emits keyward_unpaired_replace with label=prd (T4(ii), R1)", () => {
    assertUnpairedEmit(emitter(EMITTERS.preconditions));
  });
});

describe("git-data-boot-fatal gains the two new birth stages (T1, §3)", () => {
  it("keyward_host_dl and liveness_fetch are eq rows on the fatal rule, and on no keyward rule", () => {
    const fatal = ruleBlock(tf, "git_data_boot_fatal");
    for (const s of NEW_FATAL_STAGES) {
      expect(conditions(fatal), s).toContainEqual({ key: "stage", match: "eq", value: s });
      for (const label of Object.keys(RULES)) expect(routedStages(ruleBlock(tf, label)), `${label}/${s}`).not.toContain(s);
    }
  });

  it("the fatal rule, whose stage rows B-2 edited, is migrated to the empty trigger group (#13559, Guard 5)", () => {
    const fatal = ruleBlock(tf, "git_data_boot_fatal");
    expect(fatal).not.toBe("");
    assertEmptyTriggerGroup(fatal, "git_data_boot_fatal");
  });

  it("the template carries each new fatal stage as a runcmd STAGE= or a literal fatal emit", () => {
    const code = shellCode(read(TEMPLATE));
    for (const s of NEW_FATAL_STAGES) {
      const assigned = new RegExp(String.raw`^\s*STAGE=${s}\s*(#.*)?$`, "m").test(code);
      const literal = emitCalls(code).some((c) => c.stageToken === s && c.levelToken === "fatal");
      expect(assigned || literal, `template does not emit ${s}`).toBe(true);
    }
  });
});

describe("alert-reference.json mirrors the rules", () => {
  const refConds = (name: string) =>
    (reference[name]?.actionFilters?.[0]?.conditions ?? [])
      .map((c: any) => `${c.comparison.key}:${c.comparison.match}:${c.comparison.value}`)
      .sort();

  it("each new rule has a reference row equal to its .tf filters", () => {
    for (const [label, { name, freq }] of Object.entries(RULES)) {
      const ref = reference[name];
      expect(ref, name).toBeDefined();
      expect(ref.name).toBe(name);
      expect(ref.enabled).toBe(true);
      expect(ref.frequency).toBe(freq);
      expect(ref.detectorIds).toEqual(["1213799"]);
      expect(ref.triggerLogicType).toBe("single");
      expect(ref.triggerConditions).toEqual([]);
      expect(ref.actionFilters).toHaveLength(1);
      expect(ref.actionFilters[0].logicType).toBe("all");
      expect(ref.actionFilters[0].actions).toEqual([
        { type: "email", targetType: "issue_owners", targetIdentifier: null, fallthroughType: "ActiveMembers" },
      ]);
      const tfConds = conditions(ruleBlock(tf, label)).map((c) => `${c.key}:${c.match}:${c.value}`).sort();
      expect(refConds(name)).toEqual(tfConds);
    }
  });

  it("the git-data-boot-fatal reference row carries exactly the .tf stage set", () => {
    const tfConds = conditions(ruleBlock(tf, "git_data_boot_fatal")).map((c) => `${c.key}:${c.match}:${c.value}`).sort();
    expect(refConds("git-data-boot-fatal")).toEqual(tfConds);
    for (const s of NEW_FATAL_STAGES) expect(refConds("git-data-boot-fatal")).toContain(`stage:eq:${s}`);
    expect(reference["git-data-boot-fatal"].triggerLogicType).toBe("single");
    expect(reference["git-data-boot-fatal"].triggerConditions).toEqual([]);
  });
});

// Negative controls: each helper fails on the mutation it exists to catch.
describe("negative controls", () => {
  it("assertKeywardRule throws on a dropped label filter, an any-short logic type and a taken frequency", () => {
    const b = ruleBlock(tf, "git_data_keyward");
    expect(b).not.toBe("");
    const noLabel = tf.replace(b, b.replace(/\{\s*tagged_event\s*=\s*\{\s*key\s*=\s*"label"[^}]*\}\s*\},?/, ""));
    expect(() => assertKeywardRule(noLabel, "git_data_keyward")).toThrow();
    const anyShort = tf.replace(b, b.replace('logic_type = "all"', 'logic_type = "any-short"'));
    expect(() => assertKeywardRule(anyShort, "git_data_keyward")).toThrow();
    const nopage = tf.replace(b, b.replace('"ActiveMembers"', '"NoOne"'));
    expect(() => assertKeywardRule(nopage, "git_data_keyward")).toThrow();
  });

  it("assertEmptyTriggerGroup throws when the empty group gains a trigger (event_frequency_count or lifecycle)", () => {
    for (const label of ["git_data_keyward", "git_data_boot_fatal"]) {
      const b = ruleBlock(tf, label);
      expect(() => assertEmptyTriggerGroup(b, label)).not.toThrow();
      const restored = b.replace(
        /trigger_conditions\s*=\s*\[\s*\]/,
        'trigger_conditions = [\n    { event_frequency_count = { interval = "1h", value = 0 } },\n  ]',
      );
      expect(restored, `${label}: the mutation changed nothing`).not.toBe(b);
      expect(() => assertEmptyTriggerGroup(restored, label), `${label} restored`).toThrow();
      const lifecycle = b.replace(/trigger_conditions\s*=\s*\[\s*\]/, "trigger_conditions = [\n    { first_seen_event = {} },\n  ]");
      expect(() => assertEmptyTriggerGroup(lifecycle, label), `${label} lifecycle`).toThrow();
      const legacy = b.replace(/^(\s*)trigger_conditions\s*=\s*\[\s*\]/m, '$&\n$1legacy_trigger_conditions = ["event_frequency_count"]');
      expect(legacy, `${label}: the legacy mutation changed nothing`).not.toBe(b);
      expect(() => assertEmptyTriggerGroup(legacy, label), `${label} legacy_trigger_conditions`).toThrow();
    }
    const kw = ruleBlock(tf, "git_data_keyward");
    const restoredTf = tf.replace(
      kw,
      kw.replace(/trigger_conditions\s*=\s*\[\s*\]/, 'trigger_conditions = [\n    { event_frequency_count = { interval = "1h", value = 0 } },\n  ]'),
    );
    expect(() => assertKeywardRule(restoredTf, "git_data_keyward")).toThrow();
  });

  it("assertUnpairedEmit passes the live lib and throws when stage or label leaves either event body", () => {
    const raw = read(EMITTERS.preconditions);
    expect(() => assertUnpairedEmit(shellCode(raw))).not.toThrow();
    const SENTRY = `{stage: "${UNPAIRED_STAGE}", label: "prd", `;
    const BS = `, stage: "${UNPAIRED_STAGE}", label: "prd", `;
    const once = (from: string, to: string) => {
      expect([from, raw.split(from).length - 1]).toEqual([from, 1]);
      return raw.replace(from, () => to);
    };
    const rows: Array<[string, string]> = [
      ["label dropped from the Sentry tags", once(SENTRY, `{stage: "${UNPAIRED_STAGE}", `)],
      ["label dropped from the Better Stack body", once(BS, `, stage: "${UNPAIRED_STAGE}", `)],
      ["label prd -> rehearsal in the Sentry tags", once(SENTRY, `{stage: "${UNPAIRED_STAGE}", label: "rehearsal", `)],
      ["stage dropped from the Sentry tags", once(SENTRY, `{label: "prd", `)],
      ["stage dropped from the Better Stack body", once(BS, `, label: "prd", `)],
      ["both keys dropped everywhere", raw.replaceAll(`stage: "${UNPAIRED_STAGE}", label: "prd", `, "")],
      ["the bodies only in comments", raw.replace(/^(\s*)('\{message:[^\n]*)$/gm, "$1# $2")],
    ];
    for (const [name, mutated] of rows) {
      expect(mutated, `${name}: the mutation changed nothing`).not.toBe(raw);
      expect(() => assertUnpairedEmit(shellCode(mutated)), name).toThrow();
    }
  });

  it("emitCalls resolves a variable stage token and refuses an unassigned one", () => {
    const code = shellCode('_s=luks_reopen_ok\n[ x ] && _s="luks_reopen_fallback"\ngit-data-emit "m" "$_s" info "" \\\n  "label=$KEYWARD_LABEL"\n');
    const [c] = emitCalls(code);
    expect(c.stages.sort()).toEqual(["luks_reopen_fallback", "luks_reopen_ok"]);
    expect(c.args).toMatch(/label=/);
    expect(emitCalls('git-data-emit "m" "$NOPE" info ""')[0].stages).toEqual([]);
    // An indented comment line that WOULD read as a call (the `;` puts git-data-emit at command position):
    // raw, the extractor sees it; through shellCode, it is gone.
    const commented = '    # was: true; git-data-emit "m" keyward_enroll error ""\n';
    expect(emitCalls(commented).map((c) => c.stageToken)).toEqual(["keyward_enroll"]);
    expect(emitCalls(shellCode(commented))).toEqual([]);
    // A mention inside a diagnostic string is not a call; an unquoted message is not the documented shape.
    expect(emitCalls(`  *) printf '%s\\n' "git-data-emit rc=$1 after a successful reopen" >&2 ;;`)).toEqual([]);
    expect(emitCalls("git-data-emit msg keyward_enroll error")).toEqual([]);
    expect(emitCalls('[ x ] && git-data-emit "m" keyward_enroll error ""').map((c) => c.stageToken)).toEqual(["keyward_enroll"]);
  });

  it("argsCarryLabel accepts a literal tag or an array whose every assignment carries label=, and nothing else", () => {
    expect(argsCarryLabel("", ' "" "label=prd" "x=1"')).toBe(true);
    const ok = 'T=("a=1" "label=$L")\nT+=("b=2")\n';
    expect(argsCarryLabel(ok, ' "" "${T[@]}"')).toBe(true);
    const reassigned = 'T=("a=1" "label=$L")\nT=("a=1")\n';
    expect(argsCarryLabel(reassigned, ' "" "${T[@]}"')).toBe(false);
    expect(argsCarryLabel('T=("a=1")\n', ' "" "${T[@]}"')).toBe(false);
    expect(argsCarryLabel("", ' "" "${UNSET[@]}" "mylabel=x"')).toBe(false);
  });

  it("routedStages splits an `in` row and reads `eq` rows", () => {
    const b = 'action_filters = [ { conditions = [ { tagged_event = { key = "stage", match = "in", value = "a,b" } }, { tagged_event = { key = "stage", match = "eq", value = "c" } } ] } ]';
    expect(routedStages(b)).toEqual(["a", "b", "c"]);
    expect(ruleBlock(tf, "git_data_keyward_nope")).toBe("");
  });
});
