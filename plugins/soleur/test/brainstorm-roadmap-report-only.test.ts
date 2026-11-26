import { describe, expect, test } from "bun:test";
import { existsSync, readdirSync, readFileSync } from "fs";
import { join, resolve } from "path";

// brainstorm Phase 0.25 (Roadmap Freshness Check) is REPORT-ONLY. It runs the read-only
// `roadmap-reconcile.sh validate`, turns the result into ROADMAP_DRIFT, hands that to
// every domain-leader Task prompt and records it in the brainstorm document. It never
// edits, stages or commits knowledge-base/product/roadmap.md: the roadmap-review cron
// (cron-roadmap-review.ts) reconciles drift through its own reviewed PR (ADR-054).
// Before this fix, Phase 0.25 steps 3-5 rewrote count cells, bumped `last_updated` and
// committed the file on the brainstorm branch; `violations()` reports several tags
// against that text (run with BRAINSTORM_SKILL_DIR pointing at an origin/main copy).
//
// `violations()` is a pure function over the skill's files. The live tree must yield
// none. Each mutation row must ADD the tag it targets (absent on the live tree, present
// on the mutated copy), and a row whose anchor no longer matches the SKILL.md text throws
// instead of passing vacuously.
//
// Known limits of the stage/commit scan: it reads one line at a time, so `git -C <dir>
// add`, a path held in a variable, and pathless sweeps (`git add -A`, `git add .`,
// `git commit -a`) are not seen. Old step 5 named the literal path, which is the shape
// this pins.

const REPO_ROOT = resolve(import.meta.dir, "../../..");
const SKILL_DIR = resolve(process.env.BRAINSTORM_SKILL_DIR || resolve(REPO_ROOT, "plugins/soleur/skills/brainstorm"));

type Files = Map<string, string>; // "SKILL.md" | "references/<name>.md" -> text

function loadFiles(dir: string): Files {
  const files: Files = new Map();
  const skill = join(dir, "SKILL.md");
  if (existsSync(skill)) files.set("SKILL.md", readFileSync(skill, "utf-8"));
  const refs = join(dir, "references");
  if (existsSync(refs)) {
    for (const name of readdirSync(refs).sort()) {
      if (name.endsWith(".md")) files.set(`references/${name}`, readFileSync(join(refs, name), "utf-8"));
    }
  }
  return files;
}

// Lines from the first line starting with `start` up to (not including) the next line
// starting with `end`. null when either bound is missing, so a renamed heading or a lost
// end bound is a violation rather than "" or the whole file.
function section(text: string, start: string, end: string): string | null {
  const lines = text.split("\n");
  const s = lines.findIndex((l) => l.startsWith(start));
  if (s === -1) return null;
  const rel = lines.slice(s + 1).findIndex((l) => l.startsWith(end));
  if (rel === -1) return null;
  return lines.slice(s, s + 1 + rel).join("\n");
}

// The `:` after the number keeps `3.5` from matching `3.55`.
const phase = (text: string, n: string) => section(text, `### Phase ${n}:`, "### Phase ");

const VALIDATE_CALL =
  'bash "${CLAUDE_PLUGIN_ROOT}/skills/product-roadmap/scripts/roadmap-reconcile.sh" validate';

function violations(files: Files): string[] {
  const out: string[] = [];
  const skill = files.get("SKILL.md") ?? "";
  if (!files.has("SKILL.md") || !files.has("references/brainstorm-domain-config.md")) out.push("scan-floor");

  // Staging the roadmap file, or the whole product directory, anywhere in the skill.
  for (const [name, text] of files) {
    text.split("\n").forEach((line, i) => {
      if (/\bgit\s+(add|commit)\b/.test(line) && /roadmap\.md|knowledge-base\/product\/?(?=[\s`'"*.;)]|$)/.test(line)) {
        out.push(`stage-commit ${name}:${i + 1}`);
      }
    });
  }

  const p025 = phase(skill, "0.25");
  if (p025 === null) {
    out.push("p025-missing");
  } else {
    // Exactly two steps (detect, record), and no step or bullet targets the file's
    // contents: a restored edit step fails however its verb is worded.
    const lines = p025.split("\n");
    const steps = lines.filter((l) => /^\d+\. /.test(l));
    const items = lines.filter((l) => /^\s*(\d+\.|[-*+])\s/.test(l));
    const target = /## Current State|last_updated|last_reviewed|frontmatter|count cell|"Done"/i;
    if (steps.length !== 2 || items.some((l) => target.test(l))) out.push("p025-edit");
    const skip = lines.find((l) => l.startsWith("**Skip if**"));
    if (!skip?.includes("(set `ROADMAP_DRIFT=none`)")) out.push("p025-skip-none");
    if (!p025.includes("never edits, stages or commits `roadmap.md`")) out.push("p025-report-only");
    if (!p025.includes(VALIDATE_CALL)) out.push("p025-validate");
    const record = p025.split("\n").find((l) => l.includes("**Set `ROADMAP_DRIFT`.**"));
    // Each rule as a whole. Only a drift-free exit 1 maps to none (exit 2 and 64 must
    // never read as clean), only the verdict lines are pasted, and the printed `To fix:`
    // command (it would fire a production cron) is never run.
    const rules = [
      "Exit 0, or exit 1 with no `STALE_STATUS`/`MISSING_ISSUE` line → `none`",
      "Exit 1 otherwise →",
      "plus only its `STALE_STATUS`/`MISSING_ISSUE` lines, verbatim",
      "Other exits → `unverified",
      "never block or retry",
      "do not run the `To fix:` command",
    ];
    const noneArms = record ? record.split("→ `none`").length - 1 : 0;
    if (!record || noneArms !== 1 || rules.some((r) => !record.includes(r))) out.push("p025-mapping");
  }

  // Leader spawns are directed from Phase 0.5's Processing Instructions, so the drift
  // paragraph must sit there, not merely somewhere in the file.
  const p05 = phase(skill, "0.5");
  const proc = p05 === null ? null : section(p05, "#### Processing Instructions", "#### ");
  const drift = proc?.split("\n").find((l) => l.includes("ROADMAP_DRIFT"));
  if (!drift?.includes("append it verbatim to every domain-leader Task prompt, wherever spawned")) {
    out.push("p05-drift");
  }

  const doc = phase(skill, "3.5")
    ?.split("\n")
    .find((l) => l.includes("ROADMAP_DRIFT") && l.includes("`## Roadmap Drift`"));
  if (!doc?.includes("verbatim") || !doc.includes("roadmap.md was not edited")) out.push("p35-section");
  return out;
}

const LIVE = loadFiles(SKILL_DIR);
const LIVE_VIOLATIONS = violations(LIVE);

function mutate(file: string, fn: (t: string) => string): Files {
  const before = LIVE.get(file);
  if (before === undefined) throw new Error(`mutation target missing: ${file}`);
  const after = fn(before);
  if (after === before) throw new Error(`mutation did not apply to ${file}`);
  return new Map(LIVE).set(file, after);
}
const WHY = "**Why:** In #1745";
const insertBefore = (anchor: string, add: string) => (t: string) =>
  t.includes(anchor) ? t.replace(anchor, `${add}${anchor}`) : t;

describe("live brainstorm skill", () => {
  test("is report-only and threads the drift to leaders and the document", () => {
    expect(LIVE_VIOLATIONS).toEqual([]);
  });

  test("section bounds: Phase 0.25 stops at the next phase; fenced ### lines do not end Phase 3.5", () => {
    const skill = LIVE.get("SKILL.md")!;
    expect(phase(skill, "0.25")).not.toContain("Linear Context Preflight");
    expect(phase(skill, "3.5")).toContain("### [Domain Name]");
    expect(phase(skill, "3.5")).not.toContain("### Phase 3.55");
  });
});

describe("each mutation adds the violation it targets", () => {
  const rows: [string, () => Files, string][] = [
    ["old step 5 restored (stage + commit roadmap.md)", () =>
      mutate("SKILL.md", insertBefore(WHY,
        '5. Commit: `git add knowledge-base/product/roadmap.md && git commit -m "docs: sync roadmap statuses"`.\n\n')),
      "stage-commit SKILL.md"],
    ["a reference file stages the product directory", () =>
      mutate("references/brainstorm-brand-workshop.md", (t) => `${t}\nRun \`git add knowledge-base/product/\`.\n`),
      "stage-commit references/brainstorm-brand-workshop.md"],
    ["an edit step restored in other words", () =>
      mutate("SKILL.md", insertBefore(WHY, "3. Set each drifted phase's Current State row to the milestone values.\n\n")),
      "p025-edit"],
    ["report-only sentence removed", () =>
      mutate("SKILL.md", (t) => t.replace(" and never edits, stages or commits `roadmap.md`", "")), "p025-report-only"],
    ["validate call removed", () =>
      mutate("SKILL.md", (t) => t.replace(`: \`${VALIDATE_CALL}\``, "")), "p025-validate"],
    ["unverified arm removed", () =>
      mutate("SKILL.md", (t) => t.replace(/ Other exits → `unverified[^`]*`\./, "")), "p025-mapping"],
    ["drift-free qualifier dropped (exit 2 would read as none)", () =>
      mutate("SKILL.md", (t) => t.replace("Exit 0, or exit 1 with no", "Exit 0, or no")), "p025-mapping"],
    ["an existing step edits the count cells", () =>
      mutate("SKILL.md", (t) => t.replace("roadmap-reconcile.sh\" validate`.\n", "roadmap-reconcile.sh\" validate`, then patch the `## Current State` counts.\n")),
      "p025-edit"],
    ["skip arm no longer sets none", () =>
      mutate("SKILL.md", (t) => t.replace(" (set `ROADMAP_DRIFT=none`)", "")), "p025-skip-none"],
    ["the exit-1 drift arm removed", () =>
      mutate("SKILL.md", (t) => t.replace(/ Exit 1 otherwise → [^\n]*?lines, verbatim\./, "")), "p025-mapping"],
    ["the do-not-run-To-fix clause removed", () =>
      mutate("SKILL.md", (t) => t.replace(", and do not run the `To fix:` command it prints", "")), "p025-mapping"],
    ["a second none arm inserted", () =>
      mutate("SKILL.md", (t) => t.replace(" Other exits → `unverified", " Exit 2 → `none`. Other exits → `unverified")), "p025-mapping"],
    ["drift paragraph moved out of Processing Instructions", () =>
      mutate("SKILL.md", (t) => {
        const line = t.split("\n").find((l) => l.startsWith("**Roadmap drift.**"));
        if (!line || !t.includes("### Phase 3.6:")) return t;
        return t.replace(`${line}\n`, "").replace("### Phase 3.6:", `${line}\n\n### Phase 3.6:`);
      }), "p05-drift"],
    ["document section removed", () =>
      mutate("SKILL.md", (t) => t.replace(/\nAdd a `## Roadmap Drift` section[^\n]*\n/, "\n")), "p35-section"],
    ["the domain-config reference is not scanned", () => {
      const copy: Files = new Map(LIVE);
      if (!copy.delete("references/brainstorm-domain-config.md")) throw new Error("mutation did not apply");
      return copy;
    }, "scan-floor"],
    ["Phase 0.25 heading renamed (the extractor finds nothing)", () =>
      mutate("SKILL.md", (t) => t.replace("### Phase 0.25:", "### Phase 0.26:")), "p025-missing"],
  ];
  for (const [name, build, tag] of rows) {
    test(name, () => {
      expect(LIVE_VIOLATIONS.some((v) => v.startsWith(tag))).toBe(false);
      expect(violations(build()).some((v) => v.startsWith(tag))).toBe(true);
    });
  }
});

describe("must-pass inputs that differ from the canonical text", () => {
  test("rewording the drift paragraph outside its anchor stays green", () => {
    const files = mutate("SKILL.md", (t) => t.replace("**Roadmap drift.** If", "**Roadmap drift.** Whenever"));
    expect(violations(files)).toEqual([]);
  });

  test("staging other product files stays green (the validation and brand workshops do this)", () => {
    const files = mutate("SKILL.md", (t) =>
      `${t}\nRun \`git add knowledge-base/product/business-validation.md\` and \`git add knowledge-base/product/design/brand/x/\`.\n`);
    expect(violations(files)).toEqual([]);
  });
});
