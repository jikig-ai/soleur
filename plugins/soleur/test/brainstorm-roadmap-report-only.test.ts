import { describe, expect, test } from "bun:test";
import { existsSync, readdirSync, readFileSync } from "fs";
import { join, resolve } from "path";

// brainstorm Phase 0.25 (Roadmap Freshness Check) is REPORT-ONLY. It runs the read-only
// `roadmap-reconcile.sh validate`, turns the result into ROADMAP_DRIFT, embeds that in every
// domain-leader Task prompt and records it in the brainstorm document. It never edits,
// stages or commits knowledge-base/product/roadmap.md: roadmap fixes go in a separate,
// human-reviewed roadmap PR. Before this fix, Phase 0.25 steps 3-5 rewrote count cells,
// bumped `last_updated` and committed the file on the brainstorm branch; `violations()`
// reports several tags against that text (run with BRAINSTORM_SKILL_DIR pointing at a copy
// of plugins/soleur/skills/brainstorm taken from commit 1ae2e00ca).
//
// `violations()` is a pure function over the skill's files. The live tree must yield none.
// Each mutation row must ADD the tag it targets (absent on the live tree, present on the
// mutated copy); a row whose anchor no longer matches the SKILL.md text throws instead of
// passing vacuously.
//
// Phase 0.25, the Phase 0.5 drift line and the Phase 3.5 record line are pinned tightly on
// purpose: the section is small, and a loose check let a restored edit step, a second
// "none" arm or an exemption clause through. Editing those lines means editing this file.
//
// Known limits of the stage/commit scan: it reads one line at a time, so `git -C <dir> add`,
// a path held in a variable, a multi-line `git add \`, and pathless sweeps (`git add -A`,
// `git add .`, `git commit -a`) are not seen. Old step 5 named the literal path, which is
// the shape this pins. Skills brainstorm invokes (compound, archive-kb) are not scanned.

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
const SKIP_PREFIX =
  "**Skip if** `knowledge-base/product/roadmap.md` does not exist (set `ROADMAP_DRIFT=none`). Topic";
const DRIFT_LINE =
  "**Roadmap drift.** If `ROADMAP_DRIFT` is not `none`, embed it verbatim in the context section of every domain-leader Task prompt, wherever spawned.";
// heading, intro, skip rule, step 1, step 2, Why
const P025_NONBLANK_LINES = 6;

function violations(files: Files): string[] {
  const out: string[] = [];
  const skill = files.get("SKILL.md") ?? "";
  if (!files.has("SKILL.md") || !files.has("references/brainstorm-domain-config.md")) out.push("scan-floor");

  // Staging or committing the roadmap file, sweeping knowledge-base/ (or its product
  // directory) whole, or globbing inside the product directory, anywhere in the skill.
  // Negated prose ("do NOT use ...") is exempt.
  for (const [name, text] of files) {
    text.split("\n").forEach((line, i) => {
      if (!/\bgit\s+(add|commit|stage)\b/.test(line) || /\bdo NOT\b/i.test(line)) return;
      if (/roadmap/.test(line) || /knowledge-base\/(product\/?)?(?=[\s`'"*;)]|$)/.test(line) || /knowledge-base\/product\/\S*\*/.test(line)) {
        out.push(`stage-commit ${name}:${i + 1}`);
      }
    });
  }

  const headings = skill.split("\n").filter((l) => l.startsWith("### Phase 0.25:")).length;
  if (headings > 1) out.push(`p025-duplicate: ${headings} headings`);
  const p025 = phase(skill, "0.25");
  if (p025 === null) {
    out.push("p025-missing");
  } else {
    // Exactly the six lines (two numbered steps) and no step or bullet naming the file's
    // contents: a restored edit step or prose paragraph fails however it is worded.
    const lines = p025.split("\n").filter((l) => l.trim() !== "");
    const steps = lines.filter((l) => /^\d+\. /.test(l)).length;
    if (lines.length !== P025_NONBLANK_LINES) out.push(`p025-edit: ${lines.length} non-blank lines`);
    if (steps !== 2) out.push(`p025-edit: ${steps} numbered steps`);
    const target = /## Current State|last_updated|last_reviewed|frontmatter|count cell|"Done"|sed -i/i;
    for (const l of lines.filter((x) => /^\s*(\d+[.)]|[a-z][.)]|[-*+])\s/.test(x))) {
      if (target.test(l)) out.push(`p025-edit: step names an edit target: ${l.slice(0, 60)}`);
    }
    if (!p025.includes("never edits, stages or commits `roadmap.md`:")) out.push("p025-report-only");
    if (!p025.includes(VALIDATE_CALL)) out.push("p025-validate");
    const skip = lines.find((l) => l.startsWith("**Skip if**"));
    if (!skip?.startsWith(SKIP_PREFIX)) out.push("p025-skip-none");
    const record = lines.find((l) => l.includes("**Set `ROADMAP_DRIFT`.**"));
    // Each rule as a whole. Only a drift-free exit 1 maps to none (exit 2 and 64 must never
    // read as clean), only the verdict lines are pasted, and the printed `To fix:` command
    // (it would fire a production cron) is never run.
    const rules = [
      "Exit 0, or exit 1 with no `STALE_STATUS`/`MISSING_ISSUE` line → `none`",
      "Exit 1 otherwise →",
      "plus only its `STALE_STATUS`/`MISSING_ISSUE` lines, verbatim",
      "Other exits → `unverified",
      "never block or retry",
      "do not run the `To fix:` command",
    ];
    if (!record) {
      out.push("p025-mapping: no ROADMAP_DRIFT step");
    } else {
      for (const r of rules) if (!record.includes(r)) out.push(`p025-mapping: missing "${r}"`);
      const nones = (record.match(/\bnone\b/gi) ?? []).length;
      if (nones !== 1) out.push(`p025-mapping: ${nones} "none" arms`);
    }
  }

  // Leader spawns are directed from Phase 0.5's Processing Instructions: exactly one drift
  // line, there, worded exactly (an appended exemption or inverted condition is a violation).
  const p05 = phase(skill, "0.5");
  const proc = p05 === null ? null : section(p05, "#### Processing Instructions", "#### ");
  const drifts = (proc ?? "").split("\n").filter((l) => l.includes("ROADMAP_DRIFT"));
  if (drifts.length !== 1 || drifts[0] !== DRIFT_LINE) out.push(`p05-drift: ${JSON.stringify(drifts)}`);

  const docs = (phase(skill, "3.5") ?? "").split("\n").filter((l) => l.includes("`## Roadmap Drift`"));
  const doc = docs.length === 1 ? docs[0] : "";
  const docParts = [
    "Always add",
    "`ROADMAP_DRIFT` verbatim in a `text` fence",
    "`none` included",
    "re-run Phase 0.25 now",
    "`roadmap.md was not edited by this brainstorm.`",
  ];
  for (const part of docParts) if (!doc.includes(part)) out.push(`p35-section: missing "${part}"`);
  return out;
}

const LIVE = loadFiles(SKILL_DIR);
const LIVE_VIOLATIONS = violations(LIVE);

function mutate(file: string, fn: (t: string) => string, base: Files = LIVE): Files {
  const before = base.get(file);
  if (before === undefined) throw new Error(`mutation target missing: ${file}`);
  const after = fn(before);
  if (after === before) throw new Error(`mutation did not apply to ${file}`);
  return new Map(base).set(file, after);
}
const WHY = "**Why:** In #1745";
const insertBefore = (anchor: string, add: string) => (t: string) =>
  t.includes(anchor) ? t.replace(anchor, `${add}${anchor}`) : t;
const swap = (from: string, to: string) => (t: string) => t.replace(from, to);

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
    ["a reference file sweeps all of knowledge-base/", () =>
      mutate("references/brainstorm-validation-workshop.md", (t) => `${t}\nRun \`git add knowledge-base/\`.\n`),
      "stage-commit references/brainstorm-validation-workshop.md"],
    ["a roadmap glob is staged", () =>
      mutate("SKILL.md", (t) => `${t}\nRun \`git add knowledge-base/product/road*\`.\n`), "stage-commit SKILL.md"],
    ["an edit step restored in other words", () =>
      mutate("SKILL.md", insertBefore(WHY, "3. Set each drifted phase's Current State row to the milestone values.\n\n")),
      "p025-edit"],
    ["an edit restored as a prose paragraph", () =>
      mutate("SKILL.md", insertBefore(WHY, "Then rewrite each drifted phase row in roadmap.md to match.\n\n")), "p025-edit"],
    ["an existing step edits the count cells", () =>
      mutate("SKILL.md", swap('roadmap-reconcile.sh" validate`.\n', 'roadmap-reconcile.sh" validate`, then patch the `## Current State` counts.\n')),
      "p025-edit"],
    ["report-only sentence removed", () =>
      mutate("SKILL.md", swap(" and never edits, stages or commits `roadmap.md`", "")), "p025-report-only"],
    ["report-only sentence qualified", () =>
      mutate("SKILL.md", swap("never edits, stages or commits `roadmap.md`:", "never edits, stages or commits `roadmap.md` except to refresh counts:")),
      "p025-report-only"],
    ["validate call removed", () => mutate("SKILL.md", swap(`: \`${VALIDATE_CALL}\``, "")), "p025-validate"],
    ["skip arm no longer sets none", () => mutate("SKILL.md", swap(" (set `ROADMAP_DRIFT=none`)", "")), "p025-skip-none"],
    ["a second skip condition appended", () =>
      mutate("SKILL.md", swap("does not exist (set `ROADMAP_DRIFT=none`). Topic", "does not exist or is older than 30 days (set `ROADMAP_DRIFT=none`). Topic")),
      "p025-skip-none"],
    ["unverified arm removed", () =>
      mutate("SKILL.md", (t) => t.replace(/ Other exits → `unverified[^`]*`\./, "")), "p025-mapping"],
    ["drift-free qualifier dropped (exit 2 would read as none)", () =>
      mutate("SKILL.md", swap("Exit 0, or exit 1 with no", "Exit 0, or no")), "p025-mapping"],
    ["the do-not-run-To-fix clause removed", () =>
      mutate("SKILL.md", swap(", and do not run the `To fix:` command it prints", "")), "p025-mapping"],
    ["a second none arm in other words", () =>
      mutate("SKILL.md", swap(" Other exits → `unverified", " Exit 2 also means none. Other exits → `unverified")), "p025-mapping"],
    ["drift paragraph moved out of Processing Instructions", () =>
      mutate("SKILL.md", (t) => {
        if (!t.includes(`${DRIFT_LINE}\n`) || !t.includes("### Phase 3.6:")) return t;
        return t.replace(`${DRIFT_LINE}\n`, "").replace("### Phase 3.6:", `${DRIFT_LINE}\n\n### Phase 3.6:`);
      }), "p05-drift"],
    ["drift paragraph gains an exemption", () =>
      mutate("SKILL.md", swap(DRIFT_LINE, `${DRIFT_LINE.slice(0, -1)}, except the CPO.`)), "p05-drift"],
    ["drift condition inverted", () =>
      mutate("SKILL.md", swap("If `ROADMAP_DRIFT` is not `none`, embed", "If `ROADMAP_DRIFT` is `none`, embed")), "p05-drift"],
    ["document section removed", () =>
      mutate("SKILL.md", (t) => t.replace(/\nAlways add a `## Roadmap Drift` section[^\n]*\n/, "\n")), "p35-section"],
    ["document section omitted when none", () =>
      mutate("SKILL.md", swap("`none` included;", "omit the section when it is `none`;")), "p35-section"],
    ["Phase 0.25 heading renamed (the extractor finds nothing)", () =>
      mutate("SKILL.md", swap("### Phase 0.25:", "### Phase 0.26:")), "p025-missing"],
    ["Phase 0.25 heading duplicated by a decoy", () =>
      mutate("SKILL.md", (t) => `${t}\n### Phase 0.25: Roadmap Freshness Check (decoy)\n`), "p025-duplicate"],
    ["the domain-config reference is not scanned", () => {
      const copy: Files = new Map(LIVE);
      if (!copy.delete("references/brainstorm-domain-config.md")) throw new Error("mutation did not apply");
      return copy;
    }, "scan-floor"],
  ];
  for (const [name, build, tag] of rows) {
    test(name, () => {
      expect(LIVE_VIOLATIONS.filter((v) => v.startsWith(tag))).toEqual([]);
      const got = violations(build());
      if (!got.some((v) => v.startsWith(tag))) {
        throw new Error(`expected a "${tag}" violation, got ${JSON.stringify(got)}`);
      }
    });
  }
});

describe("must-pass inputs that differ from the canonical text", () => {
  test("staging other product files and negated sweeps stay green (the workshops do the former)", () => {
    const files = mutate("SKILL.md", (t) =>
      `${t}\nRun \`git add knowledge-base/product/business-validation.md\` and \`git add knowledge-base/product/design/brand/x/\`.\nDo NOT use \`git add -A knowledge-base/\`.\n`);
    expect(violations(files)).toEqual([]);
  });
});
