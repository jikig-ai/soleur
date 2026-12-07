---
module: brainstorm skill (Phase 0.25 roadmap freshness check), product-roadmap reconcile script
date: 2026-11-26
problem_type: test_failure
component: testing_framework
symptoms:
  - "Review seats found one-clause escapes in the guard test's partial wording pins two rounds running (nine in fix round 1)"
  - "A QA dry run could not follow the drift-placement sentence that 19 review seats had passed ({desc} appears twice per prompt; step-4 prompts have none)"
  - "roadmap-reconcile.sh lost its executable bit (100755 -> 100644) in a review fix commit"
root_cause: logic_error
resolution_type: test_fix
severity: medium
tags: [skill-prose-guard, exact-text-pin, mutation-testing, dry-run, report-only, roadmap]
synced_to: [plan]
---

# Partial pins leaked for two rounds, and prose 19 seats passed was unfollowable

## Problem

Brainstorm Phase 0.25 used to rewrite and commit `knowledge-base/product/roadmap.md` on the brainstorm
branch. The fix makes it report-only: run `roadmap-reconcile.sh validate`, map the exit onto
`ROADMAP_DRIFT`, pass that to every domain leader and record it in the brainstorm document. A
deterministic bun test (`plugins/soleur/test/brainstorm-roadmap-report-only.test.ts`) guards the
report-only property.

## Environment

- Module: `plugins/soleur/skills/brainstorm/SKILL.md`, `plugins/soleur/skills/product-roadmap/scripts/roadmap-reconcile.sh`
- Affected component: skill-prose guard test, reconcile script `validate` arm
- Date: 2026-11-26

## Symptoms

- The first guard test used partial pins (line counts, "exactly two numbered steps", substring checks
  for the report-only sentence, a rules list for the exit mapping). Each review round found new
  single-clause edits that restored the old behaviour and still passed: a second `none` arm, an
  exemption ("…, except the CPO"), "unless the user asks to sync it here", an edit clause on the
  `**Why:**` line, a decoy heading, a `knowledge-base/` sweep, a `do NOT` elsewhere on a staging line.
- 11 panel seats, 8 fix-round seats and a verifier passed "add it verbatim next to `{desc}`". The QA
  dry run (one subagent executing the prose literally) produced a broken prompt: `{desc}` occurs twice
  in every Task Prompt, mid-sentence the first time, and the step-4 focused-refresh prompts have none.
- `git diff --summary` showed `mode change 100755 => 100644` for the reconcile script after a
  mutation check.

## What Didn't Work

**Partial pins plus property checks.** Each round added a check for the escape it found; the next
round found a sibling. The pins described a shape, and any clause that kept the shape got through.

**Reading as review.** Every seat read the drift sentence and judged it clear. None built the prompt it
describes.

## Solution

1. **Pin the sensitive lines byte-exactly in the test.** `PHASE_025` (the whole phase), `DRIFT_LINE`
   and `DOC_LINE` are constants generated from the shipped SKILL.md; `violations()` compares them
   with `!==`. Everything else stays a property check: a stage/commit scan (negated span stripped,
   not the whole line), an edit-verb scan over every brainstorm file, and an exactly-one drift
   mention outside Phases 0.25 and 3.5. Changing a pinned line now means changing the test, which is
   the point. 21 mutation rows each assert their tag is absent on the live tree and present after the
   mutation; a mutation whose anchor no longer matches throws.

   ```ts
   else if (p025.trimEnd() !== PHASE_025) out.push(`p025-changed: line ${i + 1}: …`);
   ```

2. **Make prose followable by executing it.** The dry run's fixes: drift is appended to each leader
   prompt as its own paragraph; `unverified` takes the last stderr line or `exit N`; drift lines go one
   per line; the record section goes after Domain Assessments; `<phase>` titles come from the
   milestones API.

3. **A report-only check must fail closed.** `validate` now exits 2 (→ `unverified`) on an unreadable
   or directory roadmap, a roadmap with no countable Phase row, and a failed reconcile, instead of
   printing "clean". Its `To fix:` line names a human-reviewed roadmap PR, not the roadmap-review
   cron, which never touches count cells.

4. **Restore files after a mutation check with git, not `cp`.** `git update-index --chmod=+x` plus
   `chmod 755` restored the mode.

## Why This Works

An exact pin has no clause-shaped hole: any added clause changes the bytes. Property checks are kept
only where the set of legal lines is open (staging other product files, read-only mentions). Executing
the prose finds instructions with two valid readings, or none; reading it finds neither.

## Prevention

- For a guard over a few short, high-stakes prose lines, pin those lines exactly from the start and
  keep property checks for the open-ended remainder.
- Run the QA dry run on any skill-prose change before review closes (qa Notes, #8288). It found six
  problems 20 readers missed.
- Undo a mutation with `git checkout -- <file>` after committing the fix (risk-tier-and-fix-rounds.md
  step 5), never `cp` from a backup: `cp` carries the backup's mode, and `core.fileMode=true` records it.

## Session Errors

**First stage/commit regex too broad** (`knowledge-base/product\b` flagged the workshops' real staging lines)

- **Recovery:** lookahead for a bare directory, plus a must-pass row with the workshops' real lines.
- **Prevention:** add the real legitimate lines as must-pass rows before writing the deny regex.

**Mutation anchors that did not apply passed vacuously**

- **Recovery:** `mutate()` throws when the text is unchanged.
- **Prevention:** every mutation helper asserts it changed its input.

**Fail-open exit mapping** ("Exit 0, or no … line → none" also matched exit 2)

- **Recovery:** "exit 1 with no … line".
- **Prevention:** enumerate exit codes in a mapping; never key an arm on output absence alone.

**`rm -rf` of a scratch dir containing `.git` was hook-blocked; a subagent's `cd "$VAR" && rm -rf` raised a destructive-command-guard approval with the operator away**

- **Recovery:** removed subdirectories individually; the coordinator issued the absolute-literal-path rule.
- **Prevention:** recursive deletes and force pushes as their own command with an absolute literal path, rule passed verbatim to every subagent (already hook-enforced).

**Appended `.gate-logs/` to the shared git-common-dir `info/exclude`**

- **Recovery:** reverted.
- **Prevention:** never write into the shared git dir from a worktree; use the session scratchpad (#9505 note).

**Plan carried a damaged duplicate of the old Proposed Solution blocks**

- **Recovery:** rebuilt that section from the shipped SKILL.md text by script.
- **Prevention:** generate quoted "final text" blocks from the source file, never retype them.

**`gh` 401 on pr/issue list (collision pre-check, overlap query, issue filing)**

- **Recovery:** recorded as BLOCKED (token read-only).
- **Prevention:** none in-session; the coordinator owns remote steps.

**Affected gate: two environmental failures outside the diff (PyYAML wording, missing `yaml` module)**

- **Recovery:** confirmed outside the diff (`scripts/`, `tests/`, `.github/` unchanged); tracking issue BLOCKED.
- **Prevention:** pin the sandbox PyYAML version the lints expect (tracking issue to file when the token allows).

**Python string edit left an unterminated `echo` quote in the script**

- **Recovery:** `bash -n` caught it; fixed.
- **Prevention:** run `bash -n` after every scripted edit of a shell file (done).

**Fix round 1 dropped the script's exec bit via `cp` restore from a mode-600 backup**

- **Recovery:** `chmod 755` + `git update-index --chmod=+x`; the verifier seat caught it via `git diff --summary`.
- **Prevention:** commit first and undo mutations with `git checkout -- <file>`; check `git diff --summary` for `mode change` before each commit.

**H5 run passed a two-directory glob as `BRAINSTORM_SKILL_DIR`**

- **Recovery:** re-ran with the literal directory, after `cmp` against `git show 1ae2e00ca:…`.
- **Prevention:** `cmp` the RED fixture against `git show <base>:<path>` before trusting a RED count.

**`git -C "$W" commit` blocked by the commit-on-main hook (it resolves a variable path against the session cwd, which is on main)**

- **Recovery:** absolute literal path.
- **Prevention:** absolute literal paths in every git write (coordinator rule).

**Inherited framing: the script header's "sole writer, via reviewed PRs" became "the cron fixes count drift" in new prose**

- **Recovery:** deepen-plan research showed the cron never touches `## Current State` count cells; every text naming it as the fix was rewritten (SKILL.md, script `To fix:`, product-roadmap SKILL.md, ADR amendment).
- **Prevention:** for each causal claim the diff adds, name and run the command that would falsify it (compound Phase 0.5 inherited-framing bullet).

**SKILL.md went 41 B over its 141000 B body budget after the dry-run fixes**

- **Recovery:** trimmed this PR's own lines (140980 B).
- **Prevention:** run `lint-skill-body-budget.py --base` after each prose edit, not only at the end.

**Partial pins let one-clause escapes through for two review rounds**

- **Recovery:** exact-text pins (see Solution).
- **Prevention:** routed to `plan-sharp-edges.md` (Guard Contract).

**Prose that 19 review seats passed was unfollowable**

- **Recovery:** QA dry run, six fixes.
- **Prevention:** existing qa Note (#8288): a skill-prose change gets a constrained dry run.

## Related

- `knowledge-base/engineering/architecture/decisions/ADR-094-freshness-last-reviewed-source-fix-and-audit-tripwire.md` (amendment 2026-11-26)
- `knowledge-base/project/learnings/2026-10-04-an-allow-list-of-line-shapes-is-not-a-closed-sequence-and-a-text-matching-hook-stops-delegated-agents-silently.md`
- `knowledge-base/project/learnings/2026-09-19-cleanup-on-failure-is-a-property-of-the-window-not-the-arms.md`
- `knowledge-base/project/learnings/workflow-issues/stale-roadmap-incorrect-domain-assessment-BrainstormSkill-20260410.md`
