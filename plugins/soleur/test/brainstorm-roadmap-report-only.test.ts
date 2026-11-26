import { describe, expect, test } from "bun:test";
import { existsSync, readdirSync, readFileSync } from "fs";
import { join, resolve } from "path";

// brainstorm Phase 0.25 (Roadmap Freshness Check) is REPORT-ONLY. It runs the read-only
// `roadmap-reconcile.sh validate`, turns the result into ROADMAP_DRIFT, adds that to every
// domain-leader Task prompt and records it in the brainstorm document. It never edits, stages
// or commits knowledge-base/product/roadmap.md: roadmap fixes go in a separate,
// human-reviewed roadmap PR. Before this fix, Phase 0.25 steps 3-5 rewrote count cells,
// bumped `last_updated` and committed the file on the brainstorm branch; `violations()`
// reports several tags against that text (run with BRAINSTORM_SKILL_DIR pointing at a copy
// of plugins/soleur/skills/brainstorm taken from commit 1ae2e00ca).
//
// Phase 0.25, the Phase 0.5 drift line and the Phase 3.5 record line are pinned as EXACT
// text below. Review found that any looser check let an edit step, a second "none" arm, a
// skip condition or a leader exemption through as one added clause. Editing those lines
// means editing this file, on purpose.
//
// `violations()` is a pure function over the skill's files; the live tree must yield none.
// Each mutation row must ADD the tag it targets (absent on the live tree, present on the
// mutated copy); a row whose anchor no longer matches throws instead of passing vacuously.
//
// Known limits: the stage/commit and edit-verb scans read one line at a time, so
// `git -C <dir> add`, a path held in a variable, a multi-line `git add \`, and pathless
// sweeps (`git add -A`, `git add .`, `git commit -a`) are not seen. Skills brainstorm
// invokes (compound, archive-kb) are not scanned.

const REPO_ROOT = resolve(import.meta.dir, "../../..");
const SKILL_DIR = resolve(process.env.BRAINSTORM_SKILL_DIR || resolve(REPO_ROOT, "plugins/soleur/skills/brainstorm"));

const PHASE_025 = [
  "### Phase 0.25: Roadmap Freshness Check",
  "",
  "Domain leaders read `knowledge-base/product/roadmap.md` as ground truth, so stale `## Current State` counts skew every assessment. This phase **reports** drift to them and never edits, stages or commits `roadmap.md`: roadmap fixes go in a separate, human-reviewed roadmap PR, never in a brainstorm PR.",
  "",
  "**Skip if** `knowledge-base/product/roadmap.md` does not exist (set `ROADMAP_DRIFT=none`). Topic (\"internal tooling\", \"CLI infra\", \"developer-tool\", \"agent infrastructure\") is NOT a skip criterion — the check is cheap, and a stale row misleads a leader on any topic. See `knowledge-base/project/learnings/2026-05-09-brainstorm-skill-heuristics-substring-match-roadmap-skip-cmo-scope.md`.",
  "",
  "1. **Detect drift** (read-only; the parser `soleur:product-roadmap validate` uses): `bash \"${CLAUDE_PLUGIN_ROOT}/skills/product-roadmap/scripts/roadmap-reconcile.sh\" validate`.",
  "2. **Set `ROADMAP_DRIFT`.** Exit 0, or exit 1 with no `STALE_STATUS`/`MISSING_ISSUE` line → `none`. Exit 1 otherwise → `roadmap.md and the live GitHub milestones disagree on these rows (the live count wins; any open item, issue or PR, means not complete; Xo/Yc = open/closed; MISSING_ISSUE = no matching milestone found):` plus only its `STALE_STATUS`/`MISSING_ISSUE` lines, verbatim, one per line. Other exits → `unverified: <its last stderr line, or exit N>; treat roadmap.md statuses as unconfirmed`. For any exit: never block or retry, and do not act on its `To fix:` line.",
  "",
  "**Why:** In #1745, the CPO assessed KB sharing as premature because \"KB API and viewer are not started\" — but both had been shipping for weeks. The stale roadmap caused a domain leader to give incorrect sequencing advice, wasting a brainstorm cycle. `validate` compares phase counts only.",
].join("\n");
const DRIFT_LINE =
  "**Roadmap drift.** If `ROADMAP_DRIFT` is not `none`, append it verbatim, as its own paragraph, to every domain-leader Task prompt, wherever spawned.";
const DOC_LINE =
  "Always add a `## Roadmap Drift` section after Domain Assessments (and Capability Gaps), as the record that the check ran: `ROADMAP_DRIFT` verbatim in a `text` fence (`none` included; if the Phase 0.25 output is no longer in this session, re-run Phase 0.25 and add `(re-checked at Phase 3.5)` below the fence) and the line `roadmap.md was not edited by this brainstorm.`";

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

const STAGE = /\bgit\s+(add|commit|stage)\b/;
const NEGATED_STAGE = /do NOT (use|run) `git (add|commit|stage)[^`]*`/g;
const ROADMAP_TARGET = /roadmap|knowledge-base\/(product\/?)?(?=[\s`'"*;)]|$)|knowledge-base\/product\/\S*\*/;
const READ_ONLY_SPAN = "`knowledge-base/product/roadmap.md` (read-only)";
const EDIT_VERB =
  /\b(rewrite|update|edit|patch|bump|sync|modify)\w*\b[^.]*roadmap\.md|roadmap\.md[^.]*\b(rewrite|update|edit|patch|bump|sync|modify)\w*\b/i;

function violations(files: Files): string[] {
  const out: string[] = [];
  const skill = files.get("SKILL.md") ?? "";
  if (!files.has("SKILL.md") || !files.has("references/brainstorm-domain-config.md")) out.push("scan-floor");

  const headings = skill.split("\n").filter((l) => l.startsWith("### Phase 0.25:")).length;
  if (headings > 1) out.push(`p025-duplicate: ${headings} headings`);
  const p025 = phase(skill, "0.25");
  if (p025 === null) out.push("p025-missing");
  else if (p025.trimEnd() !== PHASE_025) {
    const got = p025.trimEnd().split("\n");
    const want = PHASE_025.split("\n");
    const i = want.findIndex((l, n) => got[n] !== l);
    out.push(`p025-changed: line ${i === -1 ? want.length + 1 : i + 1}: ${JSON.stringify((got[i === -1 ? want.length : i] ?? "").slice(0, 80))}`);
  }
  const p025Lines = new Set((p025 ?? "").split("\n"));

  for (const [name, text] of files) {
    text.split("\n").forEach((line, i) => {
      // Staging or committing the roadmap file, sweeping knowledge-base/ (or its product
      // directory) whole, or globbing inside the product directory. Only a negated
      // `do NOT use \`git ...\`` span is exempt, not the rest of its line.
      const live = line.replace(NEGATED_STAGE, "");
      if (STAGE.test(live) && ROADMAP_TARGET.test(live)) out.push(`stage-commit ${name}:${i + 1}`);
      // An instruction to edit roadmap.md anywhere outside the pinned Phase 0.25 text and
      // the pinned record line. Only the exact span "`...roadmap.md` (read-only)" is
      // removed before the scan, so a later edit of roadmap.md on the same line still counts.
      if (name === "SKILL.md" && p025Lines.has(line)) return;
      if (line === DOC_LINE) return;
      if (EDIT_VERB.test(line.split(READ_ONLY_SPAN).join(""))) out.push(`roadmap-edit ${name}:${i + 1}`);
    });
  }

  // Exactly one drift instruction for leaders, in Phase 0.5's Processing Instructions,
  // worded exactly; any other mention outside Phases 0.25 and 3.5 (an exemption, a second
  // rule) is a violation.
  const p05 = phase(skill, "0.5");
  const proc = p05 === null ? "" : section(p05, "#### Processing Instructions", "#### ") ?? "";
  const p35Lines = new Set((phase(skill, "3.5") ?? "").split("\n"));
  const mentions: string[] = [];
  for (const [name, text] of files) {
    for (const line of text.split("\n")) {
      if (!/ROADMAP_DRIFT|roadmap drift/i.test(line)) continue;
      if (name === "SKILL.md" && (p025Lines.has(line) || p35Lines.has(line))) continue;
      mentions.push(line);
    }
  }
  if (mentions.length !== 1 || mentions[0] !== DRIFT_LINE || !proc.split("\n").includes(DRIFT_LINE)) {
    out.push(`p05-drift: ${mentions.length} mentions outside 0.25/3.5`);
  }

  const docs = [...p35Lines].filter((l) => l.includes("`## Roadmap Drift`"));
  if (docs.length !== 1 || docs[0] !== DOC_LINE) out.push(`p35-section: ${docs.length} matching lines`);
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
const swap = (from: string, to: string) => (t: string) => t.replace(from, to);
const insertBefore = (anchor: string, add: string) => swap(anchor, `${add}${anchor}`);
const append = (add: string) => (t: string) => `${t}\n${add}\n`;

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
      mutate("SKILL.md", insertBefore(WHY, '5. Commit: `git add knowledge-base/product/roadmap.md && git commit -m "x"`.\n\n')),
      "stage-commit SKILL.md"],
    ["a reference file stages the product directory", () =>
      mutate("references/brainstorm-brand-workshop.md", append("Run `git add knowledge-base/product/`.")),
      "stage-commit references/brainstorm-brand-workshop.md"],
    ["a reference file sweeps all of knowledge-base/", () =>
      mutate("references/brainstorm-validation-workshop.md", append("Run `git add knowledge-base/`.")),
      "stage-commit references/brainstorm-validation-workshop.md"],
    ["a roadmap glob is staged", () => mutate("SKILL.md", append("Run `git add knowledge-base/product/road*`.")), "stage-commit SKILL.md"],
    ["a 'do NOT' elsewhere on the line does not exempt the staging", () =>
      mutate("SKILL.md", append("(do NOT push) Run `git add knowledge-base/product/roadmap.md && git commit`.")), "stage-commit SKILL.md"],
    ["an edit step added to Phase 0.25", () =>
      mutate("SKILL.md", insertBefore(WHY, "3. Set each drifted phase's Current State row to the milestone values.\n\n")), "p025-changed"],
    ["a clause appended to the report-only sentence", () =>
      mutate("SKILL.md", swap("never in a brainstorm PR.", "never in a brainstorm PR, unless the user asks to sync it here.")), "p025-changed"],
    ["the topic rule inverted", () => mutate("SKILL.md", swap("is NOT a skip criterion", "is also a skip criterion")), "p025-changed"],
    ["a second clean arm added", () =>
      mutate("SKILL.md", swap("For any exit: never block", "Exit 2 → treat as no drift. For any exit: never block")), "p025-changed"],
    ["an edit clause added to the Why line", () =>
      mutate("SKILL.md", swap("`validate` compares phase counts only.", "`validate` compares phase counts only; rewrite each drifted row in roadmap.md.")),
      "p025-changed"],
    ["Phase 0.25 heading renamed (the extractor finds nothing)", () =>
      mutate("SKILL.md", swap("### Phase 0.25:", "### Phase 0.26:")), "p025-missing"],
    ["Phase 0.25 heading duplicated by a decoy", () =>
      mutate("SKILL.md", append("### Phase 0.25: Roadmap Freshness Check (decoy)")), "p025-duplicate"],
    ["a new phase edits the roadmap", () =>
      mutate("SKILL.md", insertBefore("### Phase 0.4: Linear Context Preflight",
        "### Phase 0.3: Roadmap Sync\n\nRewrite the count cells in `roadmap.md` to the live milestone values.\n\n")),
      "roadmap-edit SKILL.md"],
    ["a read-only line that also edits roadmap.md", () =>
      mutate("SKILL.md", swap(`${READ_ONLY_SPAN} and, if`, `${READ_ONLY_SPAN}, then update the counts in roadmap.md and, if`)),
      "roadmap-edit SKILL.md"],
    ["drift instruction moved out of Processing Instructions", () =>
      mutate("SKILL.md", (t) => (t.includes(`${DRIFT_LINE}\n`) && t.includes("### Phase 3.6:")
        ? t.replace(`${DRIFT_LINE}\n`, "").replace("### Phase 3.6:", `${DRIFT_LINE}\n\n### Phase 3.6:`)
        : t)), "p05-drift"],
    ["drift instruction gains an exemption", () => mutate("SKILL.md", swap(DRIFT_LINE, `${DRIFT_LINE.slice(0, -1)}, except the CPO.`)), "p05-drift"],
    ["a leader exemption elsewhere in Phase 0.5", () =>
      mutate("SKILL.md", swap("#### Brand Workshop", "Do not pass ROADMAP_DRIFT to the CPO.\n\n#### Brand Workshop")), "p05-drift"],
    ["a leader exemption in the shared domain config", () =>
      mutate("references/brainstorm-domain-config.md", append("Never include roadmap drift in the CTO prompt.")), "p05-drift"],
    ["the record line changed", () =>
      mutate("SKILL.md", swap(DOC_LINE, `${DOC_LINE} Delete the section when it reads \`none\`.`)), "p35-section"],
    ["the record line removed", () => mutate("SKILL.md", swap(`\n${DOC_LINE}\n`, "\n")), "p35-section"],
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
  test("staging other product files and a negated sweep stay green (the workshops do the former)", () => {
    const files = mutate("SKILL.md", append(
      "Run `git add knowledge-base/product/business-validation.md` and `git add knowledge-base/product/design/brand/x/`; do NOT use `git add -A knowledge-base/`."));
    expect(violations(files)).toEqual([]);
  });
});
