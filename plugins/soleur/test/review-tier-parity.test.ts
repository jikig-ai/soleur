import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import MarkdownIt from "markdown-it";

// ---------------------------------------------------------------------------
// Guard 3 (ADR-267, #9399): three-way parity pin —
//   references/risk-tier-and-fix-rounds.md  (the normative table)
//   workflows/review.workflow.js            (the gating that runs)
//   scripts/fix-round-seats.sh              (the path→seat map both use)
//
// The copy that runs must match the copy that is specified. Normalized-source
// comparisons, never presence greps (a comment can satisfy a bare token).
// ---------------------------------------------------------------------------

const PLUGIN_ROOT = resolve(import.meta.dir, "..");
const read = (p: string) => readFileSync(resolve(PLUGIN_ROOT, p), "utf8");

const REF = read("skills/review/references/risk-tier-and-fix-rounds.md");
const WORKFLOW = read("skills/review/workflows/review.workflow.js");
const SCRIPT = read("skills/review/scripts/fix-round-seats.sh");
const PREFLIGHT = read("skills/preflight/SKILL.md");
const GDPR_SKILL = read("skills/gdpr-gate/SKILL.md");
const PLAN_SKILL = read("skills/plan/SKILL.md");
const SECURITY_SENTINEL = read("agents/engineering/review/security-sentinel.md");
const ONE_SHOT = read("skills/one-shot/SKILL.md");

const TIERS = ["none", "single-user incident", "aggregate pattern"];

// Extract the tier rows of the `## Seat scaling` table — section-scoped, and
// collecting EVERY backticked first-column cell so an unrecognized fourth row
// reddens the set-equality assertion instead of being silently skipped.
function seatScalingTiers(src: string): string[] {
  const section = src.split(/^## /m).find((s) => s.startsWith("Seat scaling"))!;
  const tiers: string[] = [];
  for (const line of section.split("\n")) {
    const m = line.match(/^\|\s*`([^`]+)`/);
    if (m) tiers.push(m[1].replace(/\s*\(.*$/, ""));
  }
  return tiers;
}

function shellVar(name: string): string {
  const m = SCRIPT.match(new RegExp(`${name}='([^']+)'`));
  expect(m, `fix-round-seats.sh carries ${name}`).not.toBeNull();
  return m![1];
}

// Seat registry: agentType leaves in the workflow's DIMENSIONS, plus the
// deterministic/non-agent seats the workflow carries as `deterministic: true`
// dims, plus the SKILL-only seats (structural-enumeration's guard-shaped pass;
// code-simplicity-reviewer, which the ledger may legitimately name as a
// reporting seat even though it is not a spawned dimension).
function workflowSeats(): Set<string> {
  const seats = new Set<string>();
  for (const m of WORKFLOW.matchAll(/agentType:\s*'soleur:(?:[a-z-]+:)+([a-z-]+)'/g)) {
    seats.add(m[1]);
  }
  // Deterministic dims are derived from the workflow's own `deterministic: true`
  // markers, mapped to their emitted seat names — not restated as constants.
  for (const m of WORKFLOW.matchAll(/['"]?([a-z-]+)['"]?\s*:\s*\{[^}]*deterministic:\s*true/g)) {
    const dim = m[1];
    seats.add(dim === "semgrep" ? "semgrep-sast" : dim === "gdpr" ? "gdpr-gate" : dim);
  }
  for (const s of ["structural-enumeration", "code-simplicity-reviewer"]) seats.add(s);
  return seats;
}

describe("review-tier parity (ADR-267)", () => {
  test("the seat-scaling table's tier set is exactly the resolved enum", () => {
    expect(seatScalingTiers(REF).sort()).toEqual([...TIERS].sort());
  });

  test("workflow brandThreshold enum = 3 resolved tiers + the undeclared parse state", () => {
    const m = WORKFLOW.match(/brandThreshold:\s*\{[^}]*enum:\s*\[([^\]]+)\]/);
    expect(m, "workflow carries no brandThreshold enum").not.toBeNull();
    const vals = [...m![1].matchAll(/'([^']+)'/g)].map((x) => x[1]);
    expect(vals.sort()).toEqual([...TIERS, "undeclared"].sort());
  });

  test("workflow fires user-impact iff tier is single-user incident or aggregate pattern", () => {
    // The reference table's two elevated rows both carry `+ user-impact-reviewer`.
    // Anchor on table rows (`| \`<tier>\``) — plain `includes` would match the
    // enum bullets in the "Risk tier" section above the table.
    for (const t of ["single-user incident", "aggregate pattern"]) {
      const row = REF.split("\n").find((l) => l.startsWith(`| \`${t}\``));
      expect(row, `reference row for ${t}`).toContain("user-impact-reviewer");
    }
    const noneRow = REF.split("\n").find((l) => l.startsWith("| `none`"))!;
    // Bare token, not the `+ ` spelling — the name must not appear in the row at all.
    expect(noneRow).not.toContain("user-impact-reviewer");
    // The workflow gates the seat on exactly those two values.
    const norm = WORKFLOW.replace(/\s+/g, " ");
    expect(norm).toMatch(
      /brandThreshold\s*===?\s*'single-user incident'\s*\|\|\s*\w+\.brandThreshold\s*===?\s*'aggregate pattern'[^;]*push\('user-impact'\)/,
    );
    // And never on the `none`/`undeclared` values.
    expect(norm).not.toMatch(/brandThreshold\s*===?\s*'none'[^;]*user-impact/);
    expect(norm).not.toMatch(/brandThreshold\s*===?\s*'undeclared'[^;]*user-impact/);
  });

  test("workflow SKEPTICS escalates iff aggregate pattern (table: SKEPTICS=3 row)", () => {
    const aggRow = REF.split("\n").find((l) => l.startsWith("| `aggregate pattern`"));
    expect(aggRow).toContain("SKEPTICS=3");
    for (const t of ["none", "single-user incident"]) {
      const row = REF.split("\n").find((l) => l.startsWith(`| \`${t}\``));
      expect(row).not.toContain("SKEPTICS=3");
    }
    const norm = WORKFLOW.replace(/\s+/g, " ");
    expect(norm).toMatch(/SKEPTICS\s*=\s*[^;]*'aggregate pattern'[^;]*\?\s*3\s*:\s*1/);
  });

  test("none-tier trigger-gates exactly {data-integrity, agent-native, performance}", () => {
    const noneRow = REF.split("\n").find((l) => l.startsWith("| `none`"))!;
    // The row's FIRST {...} group is the gated set (the second is the floor).
    const gatedGroup = noneRow.match(/\{([^}]+)\}/)![1].split(",").map((s) => s.trim());
    const gateMap = WORKFLOW.match(/NONE_TIER_GATED\s*=\s*\{([^}]+)\}/);
    expect(gateMap, "workflow carries NONE_TIER_GATED").not.toBeNull();
    const gateKeys = [...gateMap![1].matchAll(/['"]?([a-z-]+)['"]?\s*:/g)].map((m) => m[1]);
    expect(gateKeys.sort()).toEqual(["agent-native", "data-integrity", "performance"]);
    expect([...gatedGroup].sort()).toEqual([...gateKeys].sort());
    // And the floor set the row declares is the never-shed remainder.
    const floorGroup = noneRow.match(/\}.*\{([^}]+)\}/s)![1].split(",").map((s) => s.trim());
    expect([...floorGroup].sort()).toEqual(
      ["architecture", "code-quality", "git-history", "pattern", "security"].sort(),
    );
  });

  test("deep review bypasses the none-tier gate (override beats every tier row)", () => {
    // Contract: the override "is unchanged and beats every row above". The
    // ternary's TRUE branch must be the unscaled class set — a neutered
    // `deepReview ? scaleAlwaysOn(x) : scaleAlwaysOn(y)` must not pass.
    const norm = WORKFLOW.replace(/\s+/g, " ");
    expect(norm).toMatch(/deepReview\s*\?\s*\(?\s*CLASS_DIMENSIONS[^:]*:\s*scaleAlwaysOn\(/);
  });

  test("script SENSITIVE_PATH_RE is byte-identical to the preflight canonical", () => {
    // Anchor on the Check 6 Step 6.1 section, not the first textual occurrence.
    const section = PREFLIGHT.split(/Step 6\.1/)[1];
    const canonical = section.match(/SENSITIVE_PATH_RE='([^']+)'/)![1];
    const copy = shellVar("SENSITIVE_PATH_RE");
    expect(copy).toBe(canonical);
  });

  test("script GDPR_PATH_RE is byte-identical to the gdpr-gate canonical regex", () => {
    // Anchored on the canonical section heading, not the first fenced block.
    const block = GDPR_SKILL.split(/^## Path globs \(canonical\)/m)[1];
    const canonical = block.match(/```\n(\^[^\n]+)\n```/)![1];
    const copy = shellVar("GDPR_PATH_RE");
    expect(copy).toBe(canonical);
  });

  test("workflow MECHANICAL_SURFACE_RE copies are byte-identical to the script's arms", () => {
    // A JS regex literal escapes `/` as `\/`; the script's ERE literals do not.
    const wf = (key: string) =>
      WORKFLOW.match(new RegExp(`${key}:\\s*/(.*?)/,\\s*\\n`))![1].replaceAll("\\/", "/");
    expect(wf("sensitivePath")).toBe(shellVar("SENSITIVE_PATH_RE"));
    expect(wf("gdprMatch")).toBe(shellVar("GDPR_PATH_RE"));
    expect(wf("agentNativeSurface")).toBe(shellVar("AGENT_SURFACE_RE"));
    expect(wf("perfSurface")).toBe(shellVar("PERF_RE"));
    // dataIntegritySurface is the union of the script's MIGRATION and PERSIST arms.
    const mig = shellVar("MIGRATION_RE").replace(/^\(|\)$/g, "");
    const per = shellVar("PERSIST_RE").replace(/^\(|\)$/g, "");
    expect(wf("dataIntegritySurface")).toBe(`(${mig}|${per})`);
    // The conditional-seat triggers get the same fail-closed backstop (a model
    // false can't shed a path-proven seat; bashOnly is a universal quantifier
    // and stays model-judged).
    expect(wf("hasMigration")).toBe(shellVar("MIGRATION_RE"));
    expect(wf("hasTests")).toBe(shellVar("TEST_RE"));
    expect(wf("antiSlop")).toBe(shellVar("ANTISLOP_RE"));
    // The TypeScript reviewer's trigger (issue item 5): one arm, two copies.
    expect(wf("hasTypeScript")).toBe(shellVar("TS_RE"));
  });

  test("the workflow's own functions select the typescript dimension for TypeScript paths only", () => {
    // Execute the workflow's code (not its text), so a commented-out line cannot pass.
    const slice = (from: string, to: string) => {
      const a = WORKFLOW.indexOf(from);
      const b = WORKFLOW.indexOf(to, a);
      expect(a, `workflow carries ${from}`).toBeGreaterThanOrEqual(0);
      expect(b, `workflow carries ${to} after ${from}`).toBeGreaterThan(a);
      return WORKFLOW.slice(a, b);
    };
    const src =
      slice("function conditionalDimensions(", "// `none`-tier scaling") +
      slice("const MECHANICAL_SURFACE_RE = {", "// Tier resolution");
    const api = new Function(`${src}; return { conditionalDimensions, mechanicalSurfaces };`)() as {
      conditionalDimensions: (t: Record<string, unknown>) => string[];
      mechanicalSurfaces: (files: string[]) => Record<string, boolean>;
    };
    const picks = (files: string[]) => api.conditionalDimensions(api.mechanicalSurfaces(files)).includes("typescript");
    for (const p of ["src/index.ts", "c/button.tsx", "src/esm.mts", "src/cjs.cts", "types/env.d.ts", "tsconfig.json", "apps/web/tsconfig.build.json"])
      expect(picks([p]), `should select: ${p}`).toBe(true);
    for (const p of ["app/models/user.rb", "Gemfile", "src/index.js", "src/index.mjs", "docs/typescript.md", "tsconfig.json.example", "tsconfig.tsbuildinfo", "fixtures/data.tsv", "foo-tsconfig.json"])
      expect(picks([p]), `should not select: ${p}`).toBe(false);
    expect(picks(["app/models/user.rb", "src/index.ts"]), "second member").toBe(true);
    // The dimension resolves to the real agent (comment-stripped, line-anchored).
    const code = WORKFLOW.split("\n").filter((l) => !/^\s*\/\//.test(l)).join("\n");
    expect(code).toMatch(/^\s*typescript:\s*\{ agentType: 'soleur:engineering:review:typescript-reviewer'/m);
  });

  test("hasTests narrows e2e matching to terminal test extensions (#9855)", () => {
    // The parity pin above proves the two copies AGREE; this row proves the
    // pattern is NARROW — the unanchored `\.e2e` arm it replaced fired on
    // helper/config names the pyramid classifier does not treat as tests.
    const literal = WORKFLOW.match(/hasTests:\s*\/(.*?)\/,\s*\n/)![1];
    const re = new RegExp(literal);
    for (const p of ["apps/web-platform/e2e/smoke.e2e.ts", "x/y/foo.e2e.ts", "e2e/helpers/x.ts", "e2e/utils/e2e-utils.ts"])
      expect(re.test(p), `should trigger: ${p}`).toBe(true);
    // e2e-infix names OUTSIDE an e2e/ dir are not test files.
    for (const p of ["src/e2e-utils.ts", "x/setup.e2e.config.ts", "x/foo.e2e.mjs", "playwright.e2e.config.ts"])
      expect(re.test(p), `should not trigger: ${p}`).toBe(false);
  });

  test("script SEAT_REGISTRY resolves against the workflow registry", () => {
    const registry = workflowSeats();
    const scriptSeats = new Set(shellVar("SEAT_REGISTRY").split(/\s+/));
    for (const seat of scriptSeats) {
      expect(registry.has(seat), `SEAT_REGISTRY carries unregistered seat '${seat}'`).toBe(true);
    }
    // Reverse direction: a spawnable agent seat the script lacks would be
    // silently droppable by --finding-seats ("extend both, never one").
    const scriptOnly = ["structural-enumeration", "code-simplicity-reviewer", "shellcheck", "anti-slop", "gdpr-gate"];
    for (const seat of registry) {
      if (scriptOnly.includes(seat)) continue;
      expect(scriptSeats.has(seat), `workflow seat '${seat}' missing from SEAT_REGISTRY`).toBe(true);
    }
  });

  test("model.c4 review component no longer claims a fixed 8-seat panel", () => {
    const c4 = readFileSync(
      resolve(PLUGIN_ROOT, "../../knowledge-base/engineering/architecture/diagrams/model.c4"),
      "utf8",
    );
    const comp = c4.match(/review = component "review skill" \{[^}]+\}/s)!;
    expect(comp, "model.c4 review component block").not.toBeNull();
    expect(comp[0]).not.toContain("8 parallel reviewers");
    expect(comp[0]).toContain("risk tier");
  });
});

// ---------------------------------------------------------------------------
// The five D5 pins (ADR-267 addendum 2026-12-08, CI-red reduced round): the only
// things that can drift between scripts/ci-red-reduced-eligible.sh, item 4 of the
// reference, review.workflow.js and fix-round-seats.sh.
// ---------------------------------------------------------------------------

const ELIGIBLE = read("skills/review/scripts/ci-red-reduced-eligible.sh");

// Item 4 of `## Fix-commit targeted round`, from its numbered opener to item 5's.
function item4(src: string): string {
  const start = src.search(/^4\. \*\*Cap two targeted rounds\.\*\*/m);
  expect(start, "reference carries item 4 (Cap two targeted rounds)").toBeGreaterThanOrEqual(0);
  const rest = src.slice(start);
  const end = rest.search(/^5\. /m);
  expect(end, "reference carries item 5 after item 4").toBeGreaterThan(0);
  return rest.slice(0, end);
}

function eligibleVar(name: string): string {
  const all = [...ELIGIBLE.matchAll(new RegExp(`^${name}='([^']+)'$`, "gm"))];
  expect(all.length, `ci-red-reduced-eligible.sh assigns ${name} exactly once`).toBe(1);
  return all[0][1];
}

// The ruled A3 list (CTO amendment A3, inflected forms added by ruling RV1;
// decision-challenges.md).
const A3_PROHIBITION_WORDS =
  "never not no nor none nothing neither only must unless except always without " +
  "refuse refuses refused refusing deny denies denied denying block blocks blocked blocking " +
  "forbid forbids forbade forbidden forbidding cannot";

describe("CI-red reduced round parity (D5)", () => {
  test("pin 1: review.workflow.js still refuses --fix-round / --since", () => {
    // Execute the refusal block (not its text): a commented-out `if` cannot pass.
    const code = WORKFLOW.split("\n").filter((l) => !/^\s*\/\//.test(l)).join("\n");
    const a = code.indexOf("if (/--fix-round");
    const b = code.indexOf("const target =", a);
    expect(a, "workflow carries the --fix-round refusal").toBeGreaterThanOrEqual(0);
    expect(b, "the refusal precedes target resolution").toBeGreaterThan(a);
    const refuse = new Function("args", "log", `${code.slice(a, b)}\nreturn null;`) as (
      args: unknown,
      log: (s: string) => void,
    ) => { fixRound?: boolean; error?: string } | null;
    const log = () => {};
    for (const args of ["123 --fix-round --since abc", "--since abc", "--fix-round"]) {
      const r = refuse(args, log);
      expect(r, `refuses '${args}'`).not.toBeNull();
      expect(r!.fixRound).toBe(true);
    }
    expect(refuse("123", log), "a bare target is not refused").toBeNull();
  });

  test("pin 2: the script's SENSITIVE_PATH_RE is byte-identical to fix-round-seats.sh's", () => {
    const canonical = shellVar("SENSITIVE_PATH_RE");
    const copy = eligibleVar("SENSITIVE_PATH_RE");
    expect(
      copy,
      "SENSITIVE_PATH_RE drift. All five copies must be byte-identical: " +
        "plugins/soleur/skills/preflight/SKILL.md (Check 6 Step 6.1 AND Check 10 Step 10.1), " +
        "plugins/soleur/skills/deepen-plan/SKILL.md (Phase 4.6 Step 2), " +
        "plugins/soleur/skills/review/scripts/fix-round-seats.sh, " +
        "plugins/soleur/skills/review/scripts/ci-red-reduced-eligible.sh. " +
        `Copy this line: SENSITIVE_PATH_RE='${canonical}'`,
    ).toBe(canonical);
  });

  // Ruling RV2: item 4 no longer restates the ordered list; every reason it does name
  // must be one the script can print (a subset, not an equality).
  test("pin 3: every ineligible:<reason> item 4 names is one of the script's 16 REASONS", () => {
    const reasons = eligibleVar("REASONS").split(/\s+/);
    expect(reasons.length).toBe(16);
    expect(new Set(reasons).size, "REASONS has no duplicate").toBe(16);
    const item = item4(REF);
    const written = [...item.matchAll(/ineligible:([a-z][a-z-]*)/g)].map((m) => m[1]);
    expect(written.length, "item 4 names at least one reason").toBeGreaterThan(0);
    const unknown = written.filter((r) => !reasons.includes(r));
    expect(unknown, "item 4 names a reason the script cannot print").toEqual([]);
  });

  test("pin 4: the prohibition list equals item 4's A3 list", () => {
    const script = eligibleVar("PROHIBITION_WORDS").split(/\s+/);
    const m = item4(REF).match(/prohibition word \(`([^`]+)`\)/);
    expect(m, "item 4 lists the prohibition words in backticks").not.toBeNull();
    const prose = m![1].split(/\s+/);
    expect(script).toEqual(prose);
    expect(script).toEqual(A3_PROHIBITION_WORDS.split(" "));
  });

  test("pin 5: item 4 links the script relatively, with no plugin-root or gate-or-skip text", () => {
    const item = item4(REF);
    expect(item).toContain("](../scripts/ci-red-reduced-eligible.sh)");
    // The link resolves from the reference's own directory to the real script.
    expect(
      readFileSync(resolve(PLUGIN_ROOT, "skills/review/references", "../scripts/ci-red-reduced-eligible.sh"), "utf8"),
    ).toBe(ELIGIBLE);
    expect(item).not.toContain("${CLAUDE_PLUGIN_ROOT}/");
    expect(item).not.toContain("gate-or-skip");
  });

  // Guard 3 (#13922, ADR-267 addendum 2026-12-10): both prose sites that route a
  // post-verification fix name fix-round-cap.sh and its three verdicts, and check the
  // cap BEFORE the CI-red reduced round. Comment-stripped reads (H1); each site must be
  // non-empty (H2), so a scoping regex that matches nothing reddens.
  test("pin 6: both routing sites check fix-round-cap.sh before the CI-red reduced round", () => {
    const strip = (t: string) => t.replace(/<!--[\s\S]*?-->/g, "");
    const item = item4(strip(REF));
    const capLink = item.indexOf("](../scripts/fix-round-cap.sh)");
    const ciRedLink = item.indexOf("](../scripts/ci-red-reduced-eligible.sh)");
    expect(capLink, "item 4 links fix-round-cap.sh relatively").toBeGreaterThanOrEqual(0);
    expect(ciRedLink, "item 4 still links ci-red-reduced-eligible.sh").toBeGreaterThanOrEqual(0);
    expect(capLink, "item 4 checks the cap before the CI-red reduced round").toBeLessThan(ciRedLink);
    expect(
      readFileSync(resolve(PLUGIN_ROOT, "skills/review/references", "../scripts/fix-round-cap.sh"), "utf8").length,
    ).toBeGreaterThan(0);
    for (const v of ["fix-round-cap: capped", "fix-round-cap: targeted-p2", "fix-round-cap: escalate", "fix-round-cap: unknown"]) {
      expect(item, `item 4 names the verdict '${v}'`).toContain(v);
    }

    const diag = strip(read("skills/ship/references/ci-run-diagnosis.md"));
    const sentence = diag.split("\n").find((l) => l.startsWith("After the push: the review fix round")) ?? "";
    expect(sentence.length, "ci-run-diagnosis.md carries the fix-round sentence").toBeGreaterThan(0);
    const cap = sentence.indexOf("fix-round-cap.sh");
    const ciRed = sentence.indexOf("ci-red-reduced");
    expect(cap, "the fix-round sentence runs fix-round-cap.sh").toBeGreaterThanOrEqual(0);
    expect(ciRed, "the fix-round sentence still names the CI-red check").toBeGreaterThanOrEqual(0);
    expect(cap, "the fix-round sentence checks the cap before the CI-red check").toBeLessThan(ciRed);
    expect(sentence).toContain("fix-round-cap: capped");
    expect(sentence).toContain("fix-round-cap: targeted-p2");
  });

  // Pin 7 (#13922 review): what the `capped` verdict makes the agent DO, pinned as WHOLE
  // sentences (comment-stripped), each exactly once and anchored on the text before it, at
  // every routing site plus the one-shot sites that pass the operator's cap and arm the
  // default. An edit inside any pinned sentence reddens, and the item-4 arm is anchored on
  // the closing fence of the cap-check block, so a paragraph inserted before it reddens too. Residual: a negation written as a SEPARATE sentence elsewhere in the same
  // paragraph is not caught (a sentence pin cannot read meaning).
  test("pin 7: the capped arm prescribes ONE seat and --mode capped at every routing site", () => {
    const strip = (t: string) => t.replace(/<!--[\s\S]*?-->/g, "");
    const count = (hay: string, needle: string) => hay.split(needle).length - 1;

    const item = item4(strip(REF));
    const arm =
      "   ```\n\n   `fix-round-cap: capped …` with rc 0: the cap is reached, so the fix gets ONE verification seat " +
      "over the fix diff instead of another class panel, attested with `emit-review-trailer.sh --fix-round " +
      "--since <base> --mode capped --agents-ran 1 --agents-expected 1` (`Reviewed-Fix-Round: capped 1/1 agents`, " +
      "never branch coverage). ";
    expect(count(item, arm), "item 4 states the capped arm once, right after the cap-check block").toBe(1);
    const armAt = item.indexOf(arm);
    const resume =
      "and one line `resume: (1) bash <plugin-root>/scripts/pipeline-tally.sh init --branch <branch> " +
      "--max-escalations <cap+1> (2) delete from session-state.md the status line, the escalations marker line " +
      "and this resume line (3) fix the P1, commit it, and run soleur:review <PR> --fix-round --since <PANEL_SHA>` " +
      "with every value filled in, to session-state.md;";
    expect(count(item, resume), "item 4 writes the three-step resume line once").toBe(1);
    expect(resume, "the resume line never carries the token one-shot halts on").not.toContain("budget-capped");
    const escAt = item.indexOf("`fix-round-cap: escalate …`");
    expect(escAt, "the escalate arm follows the capped arm").toBeGreaterThan(armAt);
    expect(item.slice(armAt, escAt), "the capped arm never attests escalated").not.toContain("--mode escalated");
    const tp2 =
      "`fix-round-cap: targeted-p2 …` with rc 3: the newest full seated escalated panel recorded `Reviewed-Fix-P1: 0` " +
      "(exact single trailer, never degraded), so this single-use P2-cleanup round runs `{seats that raised those P2s} ∪ " +
      "{fix-round-seats.sh path-mapped seats for the fix diff} ∪ {1 fresh verification seat}`";
    expect(count(item, tp2), "item 4 states the targeted-p2 rc 3 arm once").toBe(1);
    expect(item.slice(armAt, escAt), "targeted-p2 arm attests --mode targeted-p2").toContain("--mode targeted-p2");

    const diag = strip(read("skills/ship/references/ci-run-diagnosis.md"));
    const sentence = diag.split("\n").find((l) => l.startsWith("After the push: the review fix round")) ?? "";
    const diagArm =
      "#fix-commit-targeted-round): run its escalation cap check `fix-round-cap.sh` first: `fix-round-cap: capped` with rc 0 runs one " +
      "verification seat and attests `--mode capped --agents-ran 1 --agents-expected 1`; otherwise ";
    expect(count(sentence, diagArm), "ci-run-diagnosis.md states the capped arm once").toBe(1);
    expect(
      count(
        sentence,
        "`fix-round-cap: targeted-p2` with rc 3 runs the P2-reporting seats plus path-mapped seats and one verification seat and attests `--mode targeted-p2`; otherwise ",
      ),
      "ci-run-diagnosis.md states the targeted-p2 rc 3 arm once",
    ).toBe(1);

    const oneShot = strip(read("skills/one-shot/SKILL.md"));
    expect(
      count(
        oneShot,
        "never claim it covers the whole branch. After the verification pass, every further fix runs " +
          "`fix-round-cap.sh` first (item 4 of `risk-tier-and-fix-rounds.md`), with `--cap N` when the operator " +
          "typed `--max-escalations N` (argv beats the tally, so this also lowers it); quote its `fix-round-cap:` " +
          "line word for word in each such round's summary.",
      ),
      "one-shot Step 5 routes post-verification fixes through the cap and passes the operator's lower cap",
    ).toBe(1);
    expect(
      count(
        oneShot,
        "→ budget-capped exit. When the operator named no `--max-escalations`, the `init` also passes " +
          "`--max-escalations 2` (the ratchet keeps a higher armed cap), so the cap is armed and shown.",
      ),
      "one-shot Step 0d arms the default cap",
    ).toBe(1);
  });
});

describe("constraint-first remediation contract", () => {
  // Tokenize HTML instead of reviving the incomplete-sanitization regex removed by
  // fb7f9ca044. Unique operative token source maps bound each section across every
  // mapped line; non-comment raw HTML omits only its containing block, and inline
  // HTML-comment/code spans are masked by MarkdownIt's own inline rules while
  // preserving source line numbers. Residual: negation in a SEPARATE paragraph is
  // not interpreted as semantics by this pin.
  type SpanMeta = { rawSpan?: [number, number] };
  type InlineRuleEntry = {
    name: string;
    fn: (state: { pos: number; tokens: Array<{ type: string; meta: unknown }> }, silent: boolean) => boolean;
  };
  const markdown = new MarkdownIt({ html: true });
  const inlineRules = (markdown.inline.ruler as unknown as { __rules__?: InlineRuleEntry[] }).__rules__;
  if (!Array.isArray(inlineRules)) {
    throw new Error("markdown-it inline ruler rules unavailable for span tracking");
  }
  for (const ruleName of ["backticks", "html_inline"] as const) {
    const entry = inlineRules.find((rule) => rule.name === ruleName);
    if (!entry) throw new Error(`missing markdown-it inline rule: ${ruleName}`);
    const orig = entry.fn;
    markdown.inline.ruler.at(ruleName, (state, silent) => {
      const start = state.pos;
      const before = state.tokens.length;
      const ok = orig(state as Parameters<typeof orig>[0], silent);
      if (ok && !silent) {
        for (let idx = before; idx < state.tokens.length; idx++) {
          const tok = state.tokens[idx];
          if (tok && (tok.type === "code_inline" || tok.type === "html_inline")) {
            const prevMeta = (tok.meta && typeof tok.meta === "object" ? tok.meta : {}) as SpanMeta;
            tok.meta = { ...prevMeta, rawSpan: [start, state.pos] as [number, number] };
          }
        }
      }
      return ok;
    });
  }
  const normalize = (text: string) => text.replace(/\s+/g, " ").trim();
  const operativeBlocks = (source: string): string[] => {
    const blocks: string[] = [];
    for (const token of markdown.parse(source, {})) {
      if (token.type !== "inline") continue;
      let content = token.content;
      let excluded = false;
      for (const child of token.children ?? []) {
        if (child.type !== "html_inline") continue;
        if (child.content.startsWith("<!--") && child.content.endsWith("-->")) {
          content = content.split(child.content).join("");
        } else {
          excluded = true;
          break;
        }
      }
      if (excluded) continue;
      const normalized = normalize(content);
      if (normalized) blocks.push(normalized);
    }
    return blocks;
  };
  const markerLine = (source: string, marker: string): number => {
    const wanted = marker.trim();
    const tokens = markdown.parse(source, {});
    const matchedLines = new Set<number>();
    for (let i = 0; i < tokens.length; i++) {
      const token = tokens[i];
      if (!token || token.type !== "inline" || !token.map) continue;
      const [mapStart, mapEnd] = token.map;
      const spans: Array<{ start: number; end: number; mask: "" | "\u0000" }> = [];
      let excluded = false;
      for (const child of token.children ?? []) {
        if (child.type === "html_inline") {
          if (child.content.startsWith("<!--") && child.content.endsWith("-->")) {
            const rawSpan = (child.meta as SpanMeta | null | undefined)?.rawSpan;
            if (!rawSpan) throw new Error("missing rawSpan on html_inline comment");
            spans.push({ start: rawSpan[0], end: rawSpan[1], mask: "" });
          } else {
            excluded = true;
            break;
          }
        } else if (child.type === "code_inline") {
          const rawSpan = (child.meta as SpanMeta | null | undefined)?.rawSpan;
          if (!rawSpan) throw new Error("missing rawSpan on code_inline");
          spans.push({ start: rawSpan[0], end: rawSpan[1], mask: "\u0000" });
        }
      }
      if (excluded) continue;
      spans.sort((a, b) => a.start - b.start);
      let masked = "";
      let cursor = 0;
      for (const span of spans) {
        if (span.start < cursor) continue;
        masked += token.content.slice(cursor, span.start);
        masked += token.content.slice(span.start, span.end).replace(/[^\n]/g, span.mask);
        cursor = span.end;
      }
      masked += token.content.slice(cursor);
      const prev = tokens[i - 1];
      const headingPrefix = prev?.type === "heading_open" && prev.markup.startsWith("#") ? `${prev.markup} ` : "";
      const maskedLines = masked.split("\n");
      for (let k = 0; k < maskedLines.length; k++) {
        const lineNum = mapStart + k;
        if (lineNum >= mapEnd) break;
        const line = ((k === 0 ? headingPrefix : "") + (maskedLines[k] ?? "")).trim();
        if (line === wanted || (line.startsWith(wanted) && /\s/.test(line[wanted.length] ?? ""))) {
          matchedLines.add(lineNum);
        }
      }
    }
    const matches = [...matchedLines].sort((a, b) => a - b);
    if (matches.length !== 1) {
      throw new Error(
        `expected one operative section marker ${marker}, found ${matches.length} (lines: ${matches.join(", ") || "none"})`,
      );
    }
    const [line] = matches;
    if (line === undefined) throw new Error(`unreadable operative section marker ${marker}`);
    return line;
  };
  const between = (source: string, start: string, end: string) => {
    const lines = source.split(/\r?\n/);
    const startLine = markerLine(source, start);
    const endLine = markerLine(source, end);
    if (endLine <= startLine) {
      throw new Error(`section markers out of order: ${start} (line ${startLine}) / ${end} (line ${endLine})`);
    }
    return lines.slice(startLine, endLine).join("\n");
  };
  const count = (hay: string, needle: string) => {
    const expected = normalize(needle);
    return operativeBlocks(hay).filter((block) => block === expected).length;
  };
  const expectPinnedOnce = (hay: string, needle: string, label: string) => {
    expect(count(hay, needle), label).toBe(1);
  };

  test("plan requires the structural-constraint fork before scanner hardening", () => {
    const paragraph =
      "**Constraint-first remediation fork (mandatory for general-grammar, credential, or egress guards).** " +
      "Before widening a lexical scanner/denylist, compare incremental scanner hardening with a structural constraint rewrite. " +
      "Candidates: a runtime constructor/validator, credential-owning wrapper, or narrowed fail-closed grammar. " +
      "Record the choice in the contract or class ledger. Scanner hardening must justify structural impossibility/disproportionality, " +
      "name residuals, and state the stop rule. It does not authorize later instance hardening; the review-time stop rule governs remediation. " +
      "Lexically scanning an ever-larger subset of shell, SQL, curl, or another general grammar is the exception, not the default.";
    expectPinnedOnce(
      between(PLAN_SKILL, "### 2.12. Guard Contract Gate", "### 3. SpecFlow Analysis"),
      paragraph,
      "plan pins the complete structural-comparison paragraph",
    );
  });

  test("fix rounds require a class ledger before the first fix", () => {
    const paragraph =
      "When a finding bypasses a guard, scanner, denylist, or security control and plausibly has sibling arms, the lead MUST write a small class ledger before dispatching the fix. " +
      "The ledger is the entry decision for the `class=` line required below, not a replacement for it. It names the property being enforced, " +
      "the assembly/chokepoint the property really covers, at least one structural constraint rewrite (shared runtime constructor/validator, " +
      "credential-owning wrapper, typed/pinned artifact, or narrowed accepted grammar), the incremental scanner-hardening alternative, the chosen path, " +
      "the residual channels accepted by that choice, and the family plus round count. A family is one enforcement property plus one bypass mechanism class; " +
      "its round count increments when a review round reports a new in-contract ordinary bypass in that family. Prefer the structural rewrite when it is feasible; " +
      "instance hardening is justified only when the structural option is impossible or materially disproportionate, and the ledger must say why. " +
      "After a second sibling escape in the same family, stop adding one-pattern-at-a-time scanner rules: the next fix is the structural rewrite or an explicit operator/CTO ruling accepting the residual. " +
      "An operator/CTO ruling resolves the finding only when the contract or test header is narrowed so the accepted residual is outside the property claimed for this PR and a tracking issue is linked; " +
      "otherwise a residual that bypasses the property this PR adds remains blocking. Record the ledger in the fix-round summary and the feature decision artifacts " +
      "so the verification seat reviews the class decision rather than only the first repro.";
    expectPinnedOnce(
      between(REF, "### Constraint-first fix fork (before the first fix)", "## Briefing fix agents and seats"),
      paragraph,
      "fix-round reference pins the complete class-ledger and stop-rule paragraph",
    );
  });

  test("review and orchestration surfaces point at the same fork", () => {
    const oneShotParagraph =
      "Before spawning resolver agents for any matching issue that bypasses a guard, scanner, denylist, or security control, " +
      "apply the constraint-first fix fork in `risk-tier-and-fix-rounds.md`: compare the structural constraint rewrite with incremental hardening " +
      "before the first fix, and stop one-pattern-at-a-time scanner hardening after repeated sibling escapes. If the fork selects a structural rewrite " +
      "or an operator/CTO residual ruling, implement that class path instead of dispatching spelling-only resolvers.";
    expectPinnedOnce(
      between(ONE_SHOT, "**Steps 3-8: Implementation, Review, and Ship**", "5.5. **Claude:**"),
      oneShotParagraph,
      "one-shot pins the complete pre-resolver structural-comparison paragraph",
    );

    const sentinelBullet =
      "[ ] **Guard/scanner bypasses are reported as a family, not only as the first repro.** For each bypass of a guard, scanner, denylist, or credential/egress control, name the sibling arms you checked, the structural chokepoint that would enforce the property once (runtime constructor/validator, credential-owning wrapper, typed/pinned artifact, or narrowed accepted grammar), and whether the proposed remediation is class closure or instance hardening. " +
      "Verify the remediation ledger carries the `class=<rule> round=<n> class-fix=<landed|not> run-time-binding=<yes|no — evidence|n/a>` line, the family plus round count, the chosen path, and the residual boundary required by `risk-tier-and-fix-rounds.md`. " +
      "After repeated sibling escapes in the same family, continued spelling-only scanner hardening without a structural rewrite or an explicit operator/CTO ruling plus a narrowed contract is a P1 finding. " +
      "Instance hardening without that structural comparison is incomplete review evidence.";
    expectPinnedOnce(
      between(SECURITY_SENTINEL, "## Security Requirements Checklist", "## Post-Quantum Cryptography & Crypto-Agility Checklist"),
      sentinelBullet,
      "security-sentinel pins the whole guard/scanner family checklist bullet",
    );
  });

  test("operative pin controls reject content and section decoys", () => {
    const needle = "The plan requires a structural rewrite.";
    const start = "### 2.12. Guard Contract Gate";
    const end = "### 3. SpecFlow Analysis";
    const paraStart = "**Steps 3-8: Implementation, Review, and Ship**";
    const paraEnd = "5.5. **Claude:**";
    expect(count(`<!-- ${needle} -->`, needle), "comment-only decoy").toBe(0);
    expect(count(`Rejected: ${needle}`, needle), "rejected-prefix decoy").toBe(0);
    expect(count(`${needle} Except for legacy callers.`, needle), "appended-exception decoy").toBe(0);
    expect(count(`<code>${needle}</code>`, needle), "raw-HTML code decoy").toBe(0);
    expect(count(`<del>${needle}</del>`, needle), "raw-HTML deleted decoy").toBe(0);
    expect(count(`\`${needle}\``, needle), "Markdown code-span decoy").toBe(0);
    expect(count(needle, needle), "positive control").toBe(1);
    expect(
      count("The plan <!-- synthesized note --> requires a structural rewrite.", needle),
      "inline-comment removal positive control",
    ).toBe(1);

    const commentMarkers = `<!--\n${start}\n${needle}\n${end}\n-->\n\n${start}\n\nRejected: ${needle}\n\n${end}`;
    expect(count(between(commentMarkers, start, end), needle), "comment-embedded section markers").toBe(0);
    const fencedMarkers = `\`\`\`\n${start}\n${needle}\n${end}\n\`\`\`\n\n${start}\n\nRejected: ${needle}\n\n${end}`;
    expect(count(between(fencedMarkers, start, end), needle), "fenced-code section markers").toBe(0);
    expect(() => between(`${start}\n${start}\n${end}`, start, end), "duplicate operative start").toThrow();
    expect(() => between(`${start}\n${end}\n${end}`, start, end), "duplicate operative end").toThrow();
    expect(
      () => between(`${paraStart}\n${paraStart}\n\n${needle}\n\n${paraEnd}`, paraStart, paraEnd),
      "duplicate multiline operative start in one inline token",
    ).toThrow();
    expect(
      () => between(`${paraStart}\n\n${needle}\n\n${paraEnd} a\n${paraEnd} b`, paraStart, paraEnd),
      "duplicate multiline operative end in one inline token",
    ).toThrow();
    expect(
      count(between(`Lead-in line\n${paraStart}\n\n${needle}\n\n${paraEnd} done`, paraStart, paraEnd), needle),
      "continuation-line operative start positive control",
    ).toBe(1);
    const multilineCommentDecoy = `Lead-in <!--\n${paraStart}\n-->\n\n${paraStart}\n\n${needle}\n\n${paraEnd} done`;
    expect(
      count(between(multilineCommentDecoy, paraStart, paraEnd), needle),
      "multiline inline HTML-comment decoy ignored beside real operative start",
    ).toBe(1);
    expect(
      () => between(`Lead-in <!--\n${paraStart}\n-->\n\n${needle}\n\n${paraEnd} done`, paraStart, paraEnd),
      "multiline inline HTML-comment cannot supply a missing start marker",
    ).toThrow();
    const multilineCodeDecoy = `Lead-in \`code\n${paraStart}\nend\`\n\n${paraStart}\n\n${needle}\n\n${paraEnd} done`;
    expect(
      count(between(multilineCodeDecoy, paraStart, paraEnd), needle),
      "multiline inline code-span decoy ignored beside real operative start",
    ).toBe(1);
    expect(
      () => between(`Lead-in \`code\n${paraStart}\nend\`\n\n${needle}\n\n${paraEnd} done`, paraStart, paraEnd),
      "multiline inline code-span cannot supply a missing start marker",
    ).toThrow();
    const multilineHtmlDecoy = `Lead-in <code>\n${paraStart}\n</code>\n\n${paraStart}\n\n${needle}\n\n${paraEnd} done`;
    expect(
      count(between(multilineHtmlDecoy, paraStart, paraEnd), needle),
      "multiline raw-HTML tag decoy ignored beside real operative start",
    ).toBe(1);
    expect(
      () => between(`Lead-in <span\ntitle="\n${paraStart}\n">x</span>\n\n${needle}\n\n${paraEnd} done`, paraStart, paraEnd),
      "multiline raw-HTML attribute cannot supply a missing start marker",
    ).toThrow();
    expect(
      count(between(`${start}\n\n${needle}\n\n${end}`, start, end), needle),
      "operative section positive control",
    ).toBe(1);
  });
});
