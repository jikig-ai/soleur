---
title: "fix(compound): insert routed bullets beside their closest related bullet, never at the end of the file"
type: fix
date: 2026-12-05
slug: fix-compound-insert-bullets-not-append
branch: feat-one-shot-sharp-edges-insert-not-append
issue: none
lane: single-domain
---

# fix(compound): insert routed bullets beside their closest related bullet, never at the end of the file

## Enhancement Summary

**Deepened on:** 2026-12-05 (light pass, per the brief: docs-only, no broad research fan-out)
**Sections enhanced:** 3. Research Insights (adjacent learning), Observability (added for the Phase 4.7 gate), Acceptance Criteria (AC wording re-verified against the simulated edit).
**Research agents used:** none spawned in deepen. The plan phase ran one `soleur:engineering:review:code-simplicity-reviewer` seat. Deepen ran direct greps only.

### Key Improvements

1. Added a `## Observability` section. Deepen Phase 4.7 treats `.md` under `plugins/*/skills/` as shipped surface, not pure docs, so the plan-time skip did not hold.
2. Cited the adjacent institutional learning on merge-queue conflicts that come from shared lines in a committed file.
3. Re-ran the halt gates. 4.6: User-Brand Impact is present with threshold `none` and a scope-out, and no sensitive path is touched. 4.8: the PAT sweep found 0 hits. 4.9, 4.10, 4.11 and 4.13 have no trigger. 4.12: exactly one unfenced `## Scope Check`, all rows mapped or justified.

### New Considerations Discovered

- Byte headroom is the one thing that can break this PR. A sibling PR that grows `compound/SKILL.md` and merges first would shrink the 57 B margin. AC3 must be re-run after every sync with main.

## Overview

This applies the approved retro proposal `compound-sharp-edges-insert-not-append`. The CTO agent approved it with amendments on 2026-12-05, and the ruling is recorded in the queue file's `decision_rationale`.

Today, compound's route step limits each affected file to "a single bullet-point append". Agents read "append" as "add at the end of the file". Two PRs that each add a bullet at the end of the same shared list then conflict in the merge queue. That happened on 2026-12-05: PR #13545, the #13415 retro PR, was dequeued with `removal=merge_conflict` because it and a sibling PR each added one bullet at the end of `plugins/soleur/skills/plan/references/plan-sharp-edges.md`.

The fix is two prose edits:

1. In `plugins/soleur/skills/compound/SKILL.md`, the general edit-surface rule now says to insert the new bullet beside its closest related bullet, never last in its list, and gives the reason.
2. In `plugins/soleur/skills/plan/references/plan-sharp-edges.md`, a one-sentence writer note at the top gives the same instruction, so every writer of that file sees it.

Out of scope, per the CTO amendment:

- No `merge=union` `.gitattributes` driver.
- The example bullet in compound's "Error prevention" routing line stays as it is (content anchor: "the catalogue lives in references/ since #8302").
- No edit to any existing bullet in `plan-sharp-edges.md`.

## Research Insights

**Research depth.** The brief sets the MINIMAL detail level and rules out a broad research fan-out. Every fact this plan needed came from direct greps, listed below, so the repo-research, learnings, functional-overlap, external-research and Step 4.5 advisor spawns were skipped. This is a two-file docs change with no architecture choice.

**Premise Validation.**

- PR #13545 is `MERGED` (2026-12-05T20:34:36Z, "fix(retro): apply the eleven #13415 retro proposals; …"). The incident the proposal cites is real.
- The queue file is `status: approved`. Its `decision_rationale` is "Ruled by CTO agent, 2026-12-05: approve-amended…", which matches the brief's scope.
- `compound/SKILL.md` on the merge base (`99800247bb`) still contains the target phrase "each affected file gets a single bullet-point append". `origin/main` has not changed either target file since the merge base (`git diff --stat HEAD origin/main` on both paths is empty).
- **`plan-sharp-edges.md` has no writer note today.** Line 1 is `## Sharp Edges`. Line 3 is the "**Plugin root in this file:**" paragraph, which is a note for readers. The first bullet is on line 5. The brief's "writer note at the top" therefore has to be created: one new paragraph between the plugin-root paragraph and the first bullet. Phase 0.6b, step 2 checks whether an existing writer note is the authority for this. It is not: no "writer", "when adding" or "new bullet" note exists in the file's preamble.
- Collision check: open PR #13603 is this branch's own draft PR. Open PRs #13586, #13577 and #13266 change `plan-sharp-edges.md` only at hunks `@@ -402`, `@@ -403`, `@@ -30`, `@@ -97` and `@@ -169`. None of them touches lines 1–4, so a new paragraph at line 4 cannot conflict with them.
- compound-capture Step 8.3 (`plugins/soleur/skills/compound-capture/SKILL.md`, "Find the most relevant existing section for a new bullet") does not say where in a section the bullet goes. Review found it is where the bullet is actually written, so Step 8.4 now carries the placement clause (and `commands/sync.md` Phase 4 Accept, which routes learnings the same way).

**Adjacent learning.** `knowledge-base/project/learnings/2026-12-01-draft-ci-hid-three-ratchets-and-a-generated-header-cost-three-merge-conflicts.md` describes the same class of failure on a different surface. Two PRs that each rewrite the same shared line of a committed file (there, a `# generated-at=` header) are dequeued with `removal=merge_conflict` regardless of their other changes. Its fix is the same shape as this one: make each PR's diff touch lines no sibling touches.

**Property List.**

- P1: An agent following compound's route step puts a new bullet next to related content, not at the end of the file.
- P2: Any writer of `plan-sharp-edges.md`, whether or not it came through compound, is told the same thing at the top of the file.
- P3: The reason (merge-queue conflict between two end-of-file additions, #13545) is stated next to the instruction, so it is not dropped as arbitrary.
- P4: `compound/SKILL.md` stays under its byte ceiling with the 50-byte margin that ship requires.

**Cut List.**

- `merge=union` in `.gitattributes`. It would cover P1 and P2 mechanically, but it is unverified whether GitHub's merge queue honours custom merge drivers. The CTO ruled it out.
- Rewording compound's "Error prevention" example bullet. P1 is already covered by the general edit-surface rule, and the CTO ruled that bullet out of scope.

**Byte budget (Phase 1.8 analogue: body-budget lint, measured).**

- Ceiling: `"compound": 57000` in `plugins/soleur/test/skill-body-budget.json`, read at the merge base.
- Current size: `wc -c plugins/soleur/skills/compound/SKILL.md` = **56949**. The lint measures raw `st_size` (`scripts/lint-skill-body-budget.py`, `size = skill.stat().st_size`), so headroom is **51 B**.
- The ship ready-run margin is ≥ 50 B (`compound/references/route-budget-fit.md`). The net growth allowed is therefore **≤ +1 B**.
- The new wording measures **+102 B** (python `len(s.encode())` delta of old vs new clause). A compensating trim of **−108 B** removes the motivational sentence " This feeds insights back into the instructions that directly govern behavior, preventing repeated mistakes." from the Route Learning to Definition preamble. That sentence states no instruction, and the sentence before it already says what the step does. **Net −6 B, so headroom after the change is 57 B (≥ 50).** (Simulated: Edits A+B+C applied to a copy measure 56943 B.)
- `python3 scripts/lint-skill-body-budget.py --base 99800247bb…` currently reports OK (10 lifecycle skills within ceilings).
- No test pins any of the edited strings (grep of `plugins/soleur/test`, `scripts`, `tests` for "After constitution promotion", "bullet-point", "After the append" and "bounded surface" returned nothing). Correction at review: `plugins/soleur/skills/compound/test/route-budget-fit.test.sh` pins "After the append, run …" byte-for-byte, so Edit A keeps that sentence unchanged.

**Applicable sharp edges** (targeted pass, see Sharp Edges): `plan-sharp-edges.md` entries on lifecycle SKILL.md byte budgeting with a 50 B margin, on diff-scope ACs needing to include files the pipeline writes, and on "additions only" ACs needing to be checked against every edit the plan prescribes.

## Files to Edit

1. `plugins/soleur/skills/compound/SKILL.md`, the Route Learning to Definition section.
   - **Edit A (step 3, edit-surface rule).** Replace
     `each affected file gets a single bullet-point append, a single Sharp Edges entry, or a ≤3-line instruction clarification. After the append, run`
     with
     `each affected file gets one bullet or Sharp Edges entry inserted beside its closest related bullet, never last in its list (two PRs' tail bullets conflict in the merge queue, #13545), or a ≤3-line instruction clarification. After the append, run`
   - **Edit B (step 5, headless note).** Replace `(single bullet append)` with `(single bullet insert)` (0 B delta) so the section stops using the word that caused the problem.
   - **Edit C (budget trim).** In the paragraph that begins "After constitution promotion, compound routes the captured learning…", delete the second sentence: " This feeds insights back into the instructions that directly govern behavior, preventing repeated mistakes." (−108 B).
   - Do NOT touch the "Error prevention" example bullet (anchor: "the catalogue lives in references/ since #8302").
2. `plugins/soleur/skills/plan/references/plan-sharp-edges.md`. Insert one new paragraph plus a blank line after the "**Plugin root in this file:**" paragraph and before the first bullet:
   `**Adding an entry:** insert it beside its closest related bullet, never as this file's last line — two PRs that both add a tail bullet conflict in the merge queue (#13545 was dequeued once for this).`
   This is an insertion only. No existing line changes.

No files are created.

## Open Code-Review Overlap

None. Checked at plan time with `gh issue list --label code-review --state open --json number,title,body --limit 200` (102 open issues), then a standalone `jq --arg path … contains($path)` search on both planned paths. No issue matched.

## User-Brand Impact

- **If this lands broken, the user experiences:** a later compound run puts a routed bullet in an odd spot in a skill file. In the worst case a merge-queue conflict recurs for Soleur's own contributors. No product end user sees anything.
- **If this leaks, the user's data / workflow / money is exposed via:** nothing. The change is prose in plugin instruction files and handles no data.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** internal agent-instruction wording with no runtime path and no user data, so neither `aggregate pattern` nor `single-user incident` applies. `threshold: none, reason: the diff touches only plugin prose files (compound SKILL.md, a plan reference) that no user-facing runtime or data path reads.`

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "in plugins/soleur/skills/compound/SKILL.md, change the general edit-surface rule that says each affected file gets \"a single bullet-point append\" so a new bullet is inserted directly after its closest related bullet and never as the file's last line, giving the reason" | Files to Edit 1, Edit A (+ Edit B wording consistency) | mapped |
| 2 | "Leave the plan-sharp-edges.md example bullet line (the one anchored \"the catalogue lives in references/ since\") alone." | Files to Edit 1, "Do NOT touch"; AC4 | mapped |
| 3 | "Add one sentence with the same instruction to the writer note at the top of plugins/soleur/skills/plan/references/plan-sharp-edges.md." | Files to Edit 2 | mapped |
| 4 | "Do NOT add a merge=union .gitattributes driver." | Cut List; AC6 | mapped |
| 5 | "Keep the change small; respect the skill body budget lint." | Edit C trim; AC3 | mapped |
| 6 | "Leave the main checkout's uncommitted .mcp.json alone." | AC6 diff-scope | mapped |
| 7 | "keep the edit to the top writer note only" | Files to Edit 2 (insertion at line 4 only); AC5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Edit A | "change the general edit-surface rule" | asked |
| Edit B `(single bullet append)` → `(single bullet insert)` | — | inferred — justification: the same section's step 5 restates the rule as "append". Leaving it would keep the word that caused the problem one paragraph below the fix. It is a 0-byte wording change inside the same rule. |
| Edit C trim | "respect the skill body budget lint" | asked (the measured 51 B headroom makes a trim necessary for the ≥ 50 B ship margin) |
| plan-sharp-edges.md writer note | "Add one sentence with the same instruction to the writer note at the top" | asked |

### Split Assessment

- Subsystems touched: 1 (`plugins/soleur/skills/`)
- Planned files: 2 | Estimated changed lines: 4
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1: `grep -c "single bullet-point append" plugins/soleur/skills/compound/SKILL.md` prints `0`, and `grep -c "inserted beside its closest related bullet, never last in its list" plugins/soleur/skills/compound/SKILL.md` prints `1`.
- [x] AC2: `grep -c "#13545" plugins/soleur/skills/compound/SKILL.md` prints `1`, and `grep -c "merge queue" plugins/soleur/skills/compound/SKILL.md` is ≥ 1. The reason is stated beside the rule.
- [x] AC3: `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` exits 0, and `57000 - $(wc -c < plugins/soleur/skills/compound/SKILL.md)` is ≥ 50 (expected 57).
- [x] AC4: the "Error prevention" example line is byte-identical to the merge base: `diff <(git show "$(git merge-base origin/main HEAD)":plugins/soleur/skills/compound/SKILL.md | grep -F "the catalogue lives in references/ since #8302") <(grep -F "the catalogue lives in references/ since #8302" plugins/soleur/skills/compound/SKILL.md)` exits 0.
- [x] AC5: `git diff --numstat "$(git merge-base origin/main HEAD)" -- plugins/soleur/skills/plan/references/plan-sharp-edges.md | awk '{print $2}'` prints `0` (insertion only, zero deleted lines). `grep -n "Adding an entry:" plugins/soleur/skills/plan/references/plan-sharp-edges.md` reports line `5`, and `grep -n -m1 '^- ' plugins/soleur/skills/plan/references/plan-sharp-edges.md` reports a line number greater than 5, so the note sits above the first bullet.
- [x] AC6: `git diff --name-only "$(git merge-base origin/main HEAD)"` lists only the two files above, the two review-added sites (`plugins/soleur/skills/compound-capture/SKILL.md`, `plugins/soleur/commands/sync.md`), plus the pipeline's own artifacts: this plan, `knowledge-base/project/specs/feat-one-shot-sharp-edges-insert-not-append/{tasks.md,session-state.md,decision-challenges.md}`, and any generated `knowledge-base/INDEX.md` or archive moves produced by ship. No `.gitattributes`, no `.mcp.json`, no `cf-lb-overlay.yml`.

## Observability

The change is prose in agent-instruction files. It has no runtime process, so the "signal" is whether the instruction is present and whether the failure class recurs in the merge queue.

```yaml
liveness_signal:
  what: compound/SKILL.md carries the insert-beside rule and stays under its byte ceiling, checked by lint-skill-body-budget.py on every PR
  cadence: per-PR (CI lint), and per compound route run (the route step re-runs the lint)
  alert_target: red required check on the PR that breaks it
  configured_in: scripts/lint-skill-body-budget.py with plugins/soleur/test/skill-body-budget.json
error_reporting:
  destination: GitHub PR checks (lint-skill-body-budget output)
  fail_loud: the lint prints "<skill>: <size> > ceiling" and exits non-zero
failure_modes:
  - mode: an agent still adds a bullet at the end of plan-sharp-edges.md and two PRs conflict
    detection: merge-queue removal reason removal=merge_conflict on the PR, captured in the session transcript and run-health ledger that session-retrospective-compound reads
    alert_route: retrospective proposal queue (.soleur/retrospective-proposals/), triaged by the operator
  - mode: a later edit pushes compound/SKILL.md over its ceiling
    detection: lint-skill-body-budget.py fails the PR check
    alert_route: PR author via the red check
logs:
  where: GitHub Actions logs for the PR check, plus the merge-queue event on the PR timeline
  retention: GitHub default Actions log retention
discoverability_test:
  command: grep -c "inserted beside its closest related bullet, never last in its list" plugins/soleur/skills/compound/SKILL.md
  expected_output: "1"
```

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is a tooling/docs change to plugin instruction prose. No UI-surface file is in Files to Edit, so the Product/UX gate does not apply. The IaC (2.8), GDPR (2.7), ADR/C4 (2.10), Encryption (2.11) and Guard Contract (2.12) gates were checked and skipped: no new infrastructure, no regulated data, no architectural decision, no store or connection, and no guard. Observability is declared above because deepen Phase 4.7 counts `plugins/*/skills/` prose as shipped surface.

## Test Scenarios

- Run AC1–AC6 as listed. No new test is warranted. The change is prose with no executable surface, and the existing body-budget lint plus the components test are the relevant gates.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- **The byte math is load-bearing.** Edit A alone (+102 B) would leave 51 − 102 < 0 and fail the lint. Apply Edit C in the same commit, then re-measure with `wc -c` before committing. If `origin/main` grows `compound/SKILL.md` before merge, the margin shrinks. Re-run AC3 after any sync with main.
- The `plan-sharp-edges.md` note goes at the TOP (after the plugin-root paragraph). Putting it anywhere near the tail would collide with #13586 and #13577, which both change the file's last lines.
- Catalogue pass: the brief asked for a light planning pass, so this plan applied a targeted grep of `plan-sharp-edges.md` (byte-ceiling margin, diff-scope ACs, "additions only" ACs) instead of a full three-page read.

## Plan Review

The light review was one seat: `soleur:engineering:review:code-simplicity-reviewer`, in line with the brief's MINIMAL scope. Its mechanical findings were applied:

1. The wording changed from "inserted after" to "inserted beside" (+1 B). "After its closest related bullet, never as the last line" contradicts itself when the closest related bullet is already the file's last bullet. "Beside" keeps the rule of placing it next to related content without that contradiction. The writer note and AC1 were updated to match.
2. AC5 originally asserted the note's line number was < 5, but the note lands on line 5. It now asserts line 5 and checks that the first bullet comes after it. The deletion check moved from `grep '^-[^-]'`, which is blind to deleted `-- **` bullet lines and deleted blank lines, to `git diff --numstat` with deleted lines = 0.
3. AC7, the components test, was cut. It could not fail, because no reference link changes.

Edit C was confirmed safe: it removes motivation only, and no other file pins the deleted sentence. `route-budget-fit.md`'s "After the append" describes when to run the lint, not where the bullet goes, so it stays out of scope.

## Review (2026-12-06)

Five-seat panel (git-history, pattern, security, quality, simplicity). Fixed inline:

1. "never as the last line" → "never last in its list" (0 B): a `## Sharp Edges` list usually ends before its file does, so "the last line" let an agent append at the end of the list and still comply.
2. compound-capture Step 8.4 and `commands/sync.md` Phase 4 Accept, the two sites that actually write a routed bullet, now carry the placement clause.
3. The plan-sharp-edges note says "dequeued once for this": #13545 was dequeued twice, and only the second dequeue was a tail-bullet conflict in that file (the first was a paragraph conflict in merge-pr/SKILL.md).

Left as is: "After the append, run …" (pinned by route-budget-fit.test.sh, says when to run the lint, not where the bullet goes); constitution-promotion appends (a different file class, low collision rate, and compound/SKILL.md has 7 B of spare budget).
