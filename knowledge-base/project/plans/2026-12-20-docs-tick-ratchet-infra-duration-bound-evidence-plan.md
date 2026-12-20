---
title: "docs: tick the three evidence-pending checkboxes of the merged ratchet infra duration-bound work (PR #14407)"
type: docs
date: 2026-12-20
slug: docs-tick-ratchet-infra-duration-bound-evidence
branch: feat-one-shot-tick-ratchet-infra-duration-bound-evidence
issue: 14399
lane: procedural
---

# docs: tick the evidence-pending checkboxes of PR #14407's archived plan and tasks

## Enhancement Summary

**Deepened on:** 2026-12-20
**Scope of the deepen pass:** proportionate to a docs-only edit of three checkbox lines with no code, infrastructure,
UI, or library surface. All halt gates ran mechanically. The skill's broad skill-, learning-, and review-agent fan-out
was not repeated. The plan phase had already run the CTO ruling, the learnings-researcher and a two-seat plan-review
panel over the same plan, and there is no framework, API or external dependency to research. Context7 and web search
do not apply.

### Gate results

- 4.6 User-Brand Impact: present, threshold `none`; no Files-to-Edit path matches the sensitive-path regex. Pass.
- 4.7 Observability: skipped. Every Files-to-Edit path is under `knowledge-base/`, so the plan is pure docs.
- 4.8 PAT-shaped variables: no match.
- 4.9 / 4.10 / 4.11 / 4.13: not triggered (no UI surface, store or connection, guard, or autonomous task).
- 4.12 Scope Check: one unfenced section with all three subsections, no `unmapped` status, both `inferred` rows
  justified, and the `Recommendation:` line present. Pass.
- 4.55 Downtime and 4.5 Network-outage: not triggered.

### Citations verified live

- Rule IDs `cq-cite-content-anchor-not-line-number` and `wg-kb-artifacts-archived-in-pr` are both active in `AGENTS.md`.
- `ADR-183-full-suite-runs-at-ship-not-at-implementation-exit.md` exists. `plugins/soleur/skills/work/SKILL.md` contains
  the quoted "tick it `owned by CI at <sha>`" sentence exactly once.
- Archive-edit precedents: `221d1de613` (#13353) and `63eedc57f7` (#13140) each show `M` on an existing
  `knowledge-base/project/plans/archive/*.md` file (`git show --name-status`).
- PR #14407, issue #14399, check-runs on 91e308e3ce, comment 7889127493, the shard `test-scripts (9/12)` log line, and
  the `bash -n` rc=0 results are as recorded under Premise Validation.

### Key improvements over the first draft

1. The evidence notes separate the aggregate `test` job (the linked URL) from the shard log line that evidences the
   lane suite. They quote `unresolved-P1-P2=0` verbatim.
2. AC4 admits ship's compound learning and drops the gitignored `knowledge-base/INDEX.md`. AC3 is now a numstat check
   plus a `+`-line check rather than a circular byte-identity check.
3. Each Phase 1 check names the boxes it gates, so a stale artifact blocks only the ticks that depend on it.

## Overview

PR #14407 merged the ratchet-lane fix that reads every declared suite-duration table. Its archived plan keeps one
acceptance criterion unticked and its archived tasks file keeps two Phase 3 items unticked, because their evidence (a
green required CI `test` check on the final head, and the Review-Evidence comment) landed after the ship-time archive
commit. This follow-up ticks those three boxes, each with a short evidence note, in its own docs-only PR (draft #14453)
that carries its own Review-Evidence.

Issue #14399 is CLOSED by PR #14407. This PR references it (`Ref #14399`) and closes nothing.

Spec lacks valid lane: (no spec.md for this branch) — set to `procedural` for a three-line records edit; no domain fan-out
applies (see Domain Review).

## Research Insights

### Premise Validation (read-only, 2026-12-20)

- PR #14407: `state=MERGED`, head `91e308e3ce61e9e4c549fc7ecc78f392f7666830`, merge commit `5c27b395cd`
  (`gh pr view 14407 --json state,headRefOid,mergeCommit`). Held.
- Issue #14399: `CLOSED`, closed by PR #14407. Held — this plan references it and does not re-close it.
- Required `test` check runs on the head
  (`gh api 'repos/jikig-ai/soleur/commits/91e308e3ce61e9e4c549fc7ecc78f392f7666830/check-runs?check_name=test'`):
  - job `156278020716` in run `50643037946` — `success`, started `2026-12-20T15:51:59Z` (the aggregate runs after the
    shards; the run was created 15:20:16Z).
  - job `156267214635` in run `50642236552` — `failure`. Its aggregate log ends with every test leg reading
    `SKIPPED — the leg did not run` and `draft: full battery owed at ready`. No test failed; the PR was still draft.
- Lane suite in the passing run: shard `test-scripts (9/12)` logs `--- scripts/pre-push-ratchet-lane ---`, then
  `=== Results: 341 passed, 0 failed ===`, then `[ok] scripts/pre-push-ratchet-lane (112370ms)`. The suite is
  registered in `scripts/test-all.sh` as `run_suite "scripts/pre-push-ratchet-lane"`.
- Review-Evidence comment `https://github.com/jikig-ai/soleur/pull/14407#issuecomment-7889127493` begins
  `Review-Evidence: head=91e308e3ce61e9e4c549fc7ecc78f392f7666830; soleur:review ran; coverage=full;` and contains
  `unresolved-P1-P2=0` and `Seat guard: preflight SEAT_GUARD_ACTIVE (origin-main), canary denied.` Held.
- Changed shell files in PR #14407: exactly `scripts/pre-push-ratchet-lane.sh` and
  `scripts/pre-push-ratchet-lane.test.sh` (`git diff --name-only 5c27b395cd~1...91e308e3ce -- '*.sh'`). Both blobs
  are identical at head and merge (`git diff --quiet 91e308e3ce 5c27b395cd -- <f>`), and the whole head tree equals the
  merge tree (`git diff --name-only 91e308e3ce 5c27b395cd` prints nothing).
- `bash -n` on the head blobs (`git show 91e308e3ce:<f> > <scratch>; bash -n <scratch>`): rc=0 for both files, run
  2026-12-20 during planning. No artifact from PR #14407 recorded a `bash -n` run, so this post-merge run is the
  evidence, and the note says so.
- Compound: the merge added
  `knowledge-base/project/learnings/test-failures/2026-12-20-my-mutation-battery-mutated-the-code-and-never-moved-the-fixtures.md`
  (plus a bullet in `plugins/soleur/skills/work/references/work-test-harness-sharp-edges.md`).
- Unticked boxes, confirmed by `grep -n -- '- \[ \]'`: the archived plan has exactly one (the AC beginning
  "The complete lane suite, changed-file syntax checks"); the archived tasks.md has exactly two (Phase 3, beginning
  "`bash -n` on changed shell files" and "Review (seat-guard preflight + canary first)"). The brief's line numbers
  (281; 25–26) match today, but the work phase locates them by these content anchors.
- PR #14407's own archive commit said: "Tick the five verified plan acceptance criteria (the CI one stays open until
  the required check is green)" — the open boxes were deliberately left for evidence that did not yet exist.
- Collision pre-check (`collision-precheck.sh 14407`): `prs=none`; the foreign hits are `test-all.sh` processes in
  unrelated worktrees (14415, 14326, 14381, wave-3b). No open PR touches these archived files.

### Conventions applied

- `plugins/soleur/skills/work/SKILL.md` (Phase 2 exit, ADR-183): "A plan task that prescribes a local run this skill
  gives to CI loses: tick it `owned by CI at <sha>` with the CI run link." This governs the affected-test-gate
  sub-claim: CI's required `test` context runs the full battery, a superset of the affected selection.
- `cq-cite-content-anchor-not-line-number`: edits and checks key on line content, not line numbers.
- `wg-kb-artifacts-archived-in-pr` / `.claude/hooks/ship-kb-archive-gate.sh`: this PR's own live plan, tasks, and
  decision-challenges must be archived by ship before merge. Editing files already under `archive/` is not gated.
- `.markdownlintignore` excludes `knowledge-base/project/`; `scripts/lint-infra-no-human-steps.py` (pre-commit) still
  scans plans, so evidence text must not pair a human-actor token with an infrastructure imperative.
- Archived tasks.md wraps at about 120 columns with a 6-space continuation indent; the plan's AC items are single long
  lines. The edits keep each file's shape.

### Property List

1. P1 — Each of the three boxes reads `[x]` only if every sub-claim in its text has a named artifact.
2. P2 — A reader can find, beside each tick, which artifact evidences which sub-claim, including that `bash -n` ran
   after the merge and that the affected gate is CI-owned rather than run locally.
3. P3 — Nothing else in the archived records, and nothing outside `knowledge-base/project/`, changes.

### Cut List

- A separate evidence file or a new section in the archived plan → P2 → an inline parenthetical per box already gives
  P2 (CTO ruling v).
- Re-running the lane suite or the affected gate locally → P1 → CI run 50643037946 already evidences both (ADR-183
  convention); a local run on a merged tree adds nothing.
- Editing the archived decision-challenges.md or ADR-242 → no property → out of scope per the brief.

### Learnings

- No learning covers post-merge ticks; no hook or lint rejects edits under `archive/` (precedents that modified existing
  archived plans: #13353, #13140).
- `2026-07-20-adding-a-second-copy-of-a-guarded-literal-disarms-the-first.md` and
  `2026-12-01-a-green-gate-on-a-commit-review-was-about-to-replace.md`: a check is evidence only about the SHA it read.
  Here every box claims something about PR #14407's pushed head, and every cited artifact is pinned to that head
  (91e308e3ce); the post-merge `bash -n` reads the head blobs.
- `2026-10-18-a-record-pr-said-measured-where-the-evidence-was-printed.md`,
  `2026-09-08-the-guard-was-deleted-the-plan-still-cited-it-and-the-linter-validated-the-citation.md`,
  `2026-11-30-i-relabelled-two-rulings-so-the-gate-that-judged-them-stopped-looking.md`: tick one box at a time from
  the command output that evidences it, never in bulk, and word each note as what the artifact printed (the CI log
  line is quoted, not paraphrased as "measured").
- `2026-12-17-opencode-seam-census-ast-and-symmetric-provenance-tests.md`: the Review-Evidence arm check rejects a
  non-merge commit after the evidence head, so every edit lands before this PR's Review-Evidence is posted.
- `2026-10-12-docs-only-ci-skip-premise-is-false-when-tests-read-the-kb.md`: CI still runs on a docs-only PR because
  suites read the KB tree; AC6 keeps the required `test` check as the merge gate.

## Implementation Phases

### Phase 1 — Re-verify evidence (read-only)

Run each check. A mismatch leaves the boxes it gates unticked; report it and do not fall back on the planning-time
reading:

1. `gh pr view 14407 --repo jikig-ai/soleur --json state,headRefOid --jq '.state+" "+.headRefOid'` prints
   `MERGED 91e308e3ce61e9e4c549fc7ecc78f392f7666830`. Gates all three boxes.
2. `gh api 'repos/jikig-ai/soleur/commits/91e308e3ce61e9e4c549fc7ecc78f392f7666830/check-runs?check_name=test' --jq '.check_runs[] | [.conclusion, .html_url] | @tsv'`
   prints a `success` row with `/runs/50643037946/job/156278020716`. Gates the plan AC and the tasks.md `bash -n` box.
3. `gh api repos/jikig-ai/soleur/issues/comments/7889127493 --jq '.body' | head -c 300` begins
   `Review-Evidence: head=91e308e3ce61e9e4c549fc7ecc78f392f7666830`. Gates the plan AC and the tasks.md review box.
4. For `f` in `scripts/pre-push-ratchet-lane.sh scripts/pre-push-ratchet-lane.test.sh`: `git show 91e308e3ce:"$f" > "$TMP"; bash -n "$TMP"; echo rc=$?`
   prints `rc=0` for each file (`TMP` is a scratch file outside the repo). Gates the plan AC and the tasks.md `bash -n`
   box.

### Phase 2 — Tick the three boxes (one edit each, original wording unchanged)

1. Archived plan, AC beginning "The complete lane suite, changed-file syntax checks": `- [ ]` → `- [x]`, and append on
   the same line:

   ```text
    (Evidence, ticked post-merge 2026-12-20, all at head 91e308e3ce: CI `test` = required `test` job success in run 50643037946 (https://github.com/jikig-ai/soleur/actions/runs/50643037946/job/156278020716); lane suite = that run's shard `test-scripts (9/12)` log line "=== Results: 341 passed, 0 failed ==="; syntax checks = post-merge `bash -n` rc=0 on both changed .sh files; affected-test gate owned by CI at 91e308e3ce; Review-Evidence = https://github.com/jikig-ai/soleur/pull/14407#issuecomment-7889127493. Earlier run 50642236552 on the same head failed only because the draft PR skipped its test legs.)
   ```

2. Archived tasks.md, Phase 3 item beginning "`bash -n` on changed shell files": `- [ ]` → `- [x]`, keep the item text,
   and add 6-space-indented continuation lines wrapped near 120 columns:

   ```text
         (post-merge 2026-12-20: `bash -n` rc=0 on scripts/pre-push-ratchet-lane{,.test}.sh at 91e308e3ce; affected gate
         owned by CI at 91e308e3ce; CI `test` success in run 50643037946:
         https://github.com/jikig-ai/soleur/actions/runs/50643037946/job/156278020716 (draft run 50642236552 skipped its
         test legs; no test failed).)
   ```

3. Archived tasks.md, Phase 3 item beginning "Review (seat-guard preflight + canary first)": `- [ ]` → `- [x]`, with:

   ```text
         (Review-Evidence https://github.com/jikig-ai/soleur/pull/14407#issuecomment-7889127493: seat-guard preflight
         SEAT_GUARD_ACTIVE + canary denied, coverage=full, unresolved-P1-P2=0; compound =
         knowledge-base/project/learnings/test-failures/2026-12-20-my-mutation-battery-mutated-the-code-and-never-moved-the-fixtures.md;
         shipped as merge 5c27b395cd.)
   ```

   Cite the comment, not the squash `Reviewed-Commit` trailers: those point at `b505d0a91d` and `fecbe47a0a`, not at
   the head.

### Phase 3 — Verify and ship

1. `git fetch origin main`, then the checks in §Acceptance Criteria (a stale `origin/main` after ship's main-merge would
   put main's commits into the AC3/AC4 diffs).
2. No local test-suite run: no code, test, or registered file changes. CI's required `test` check on this PR's pushed
   head is the merge gate.
3. Review (seat-guard preflight + canary first; seats never read prd credentials and never run gh, doppler, or ssh),
   then ship with this PR's own Review-Evidence comment, posted only after the last commit (including ship's archive
   commit) so the arm check sees no later non-merge commit. Ship archives this branch's plan, tasks, and
   decision-challenges. Later run-health upserts omit `--prompt-file`.

## Files to Edit

- `knowledge-base/project/plans/archive/20261220-155620-2026-12-18-fix-ratchet-infra-duration-bound-plan.md` — one AC
  line.
- `knowledge-base/project/specs/archive/20261220-155620-feat-one-shot-14399-ratchet-infra-duration-bound/tasks.md` — two
  Phase 3 items.

## Files to Create

- `knowledge-base/project/plans/2026-12-20-docs-tick-ratchet-infra-duration-bound-evidence-plan.md` (this plan)
- `knowledge-base/project/specs/feat-one-shot-tick-ratchet-infra-duration-bound-evidence/tasks.md`
- `knowledge-base/project/specs/feat-one-shot-tick-ratchet-infra-duration-bound-evidence/decision-challenges.md`

- `knowledge-base/project/specs/feat-one-shot-tick-ratchet-infra-duration-bound-evidence/session-state.md` — already on
  disk, untracked; committed and archived with the spec dir. Its `run_health_dir:` line stays as is.

## Open Code-Review Overlap

None — no open `code-review` issue body names either archived file (checked at plan time; re-run the Phase 1.7.5 query
if the file list changes).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "tick the three remaining checkboxes of the merged ratchet-infra-duration-bound work (PR 14407)" [brief] | Phase 2 steps 1–3 | mapped |
| 2 | "Evidence to cite on each tick (verify read-only before ticking)" [brief] | Phase 1; evidence parentheticals in Phase 2 | mapped |
| 3 | "Change only those three `[ ]` -> `[x]` (plus a short evidence note if the file convention wants one); no code, table, workflow or ADR changes." [brief] | Files to Edit; AC3, AC4 | mapped |
| 4 | "Docs-only follow-up, its own PR with its own Review-Evidence" [brief] | Phase 3 step 3; AC6 | mapped |
| 5 | "Preserve the CTO rulings recorded for that work" [brief] | AC4 (archived decision-challenges.md and ADR-242 untouched) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Archived plan AC edit | asks 1–3 | asked |
| Archived tasks.md edits | asks 1–3 | asked |
| Phase 1 re-verification | ask 2 | asked |
| Post-merge `bash -n` cited as evidence | — | inferred — justification: no PR #14407 artifact recorded `bash -n`, and the brief forbids ticking an unevidenced sub-claim; CTO ruling (ii). |
| Disclosure of run 50642236552 | — | inferred — justification: CTO ruling (iv); a red `test` run on the same head would otherwise read as hidden. |
| This branch's plan, tasks, decision-challenges | ask 4 | asked |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base`
- Planned files: 6 | Estimated changed lines: 230 (about 10 in the archived records; the rest is this branch's artifacts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at runtime; a contributor reading the archived plan sees a
  tick whose evidence note is wrong or missing, and could trust an unproven gate.
- **If this leaks, the user's data / workflow / money is exposed via:** no vector — the edit adds public CI run and PR
  comment links to two already-public planning records.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** docs-only edits to two archived records, no code, credential, or production
  path; `aggregate pattern` would need a repeatable user-facing failure, and there is none.

## Acceptance Criteria

- [ ] AC1 — Phase 1 checks 1–4 print their expected values on the work-phase date; each tick is made only after the
      checks that gate it pass.
- [ ] AC2 — `grep -c '^- \[ \]'` prints `0` for both archived files (on `origin/main` at 5c27b395cd: 1 and 2).
- [ ] AC3 — `git diff --numstat origin/main...HEAD -- <archived plan> <archived tasks.md>` prints `1 1` for the plan and
      `N 2` for tasks.md (N = 2 + the continuation lines). For each removed line L, the diff adds a line that starts
      with L with its first `[ ]` replaced by `[x]` (plan: followed by ` (Evidence`; tasks.md: exactly that line), and
      every other added tasks.md line starts with six spaces.
- [ ] AC4 — `git diff --name-only origin/main...HEAD` lists only the two archived files, this branch's plan and
      `specs/feat-one-shot-tick-ratchet-infra-duration-bound-evidence/` files (or their `archive/` paths after ship),
      and any `knowledge-base/project/learnings/*.md` added by ship's compound step. No path under `scripts/`,
      `.github/`, `apps/`, `plugins/`, `knowledge-base/engineering/architecture/`, or any `*suite-durations*.tsv`; a
      compound edit outside `knowledge-base/project/` (e.g. `plugins/`, `AGENTS.rules.md`) goes to a follow-up issue,
      not this PR.
- [ ] AC5 — Each note matches its Phase 2 text block: the plan AC note and the tasks.md `bash -n` note each name run
      50643037946, `bash -n` as "post-merge", the affected gate as "owned by CI at 91e308e3ce" (never "ran"), and run
      50642236552 as draft-skipped; the tasks.md review note names comment 7889127493 and quotes
      `unresolved-P1-P2=0` verbatim.
- [ ] AC6 — CI's required `test` check passes on this PR's pushed head, and this PR carries its own Review-Evidence
      comment.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — docs-only records edit with no product, legal, marketing, operations, sales,
finance, or support surface. Engineering's only question (the evidence bar) was ruled by the CTO agent and is recorded
in `knowledge-base/project/specs/feat-one-shot-tick-ratchet-infra-duration-bound-evidence/decision-challenges.md`.

Gates skipped as not triggered: Observability (pure docs, no code/infra path), GDPR (no regulated-data surface),
IaC routing (no infrastructure), ADR/C4 (no architectural decision), Encryption Posture (no store or connection), Guard
Contract (no guard), Task Design (no autonomous task).

## Test Scenarios

The check-to-box gating lives in Phase 1 (each check names the boxes it gates). There is no executable test: no code
changes.

## Sharp Edges

- AC3 fails if the work phase reflows the original item text in tasks.md; add continuation lines below it instead of
  rewrapping it.
- A plan whose `## User-Brand Impact` section is empty, placeholder-only, or missing its threshold fails `deepen-plan`
  Phase 4.6 (kept: plan Phase 2.6 step 4 requires this entry).
- The post-merge `bash -n` precedent is limited by the decision-challenges.md "Precedent limit" row; do not reuse it
  where a file changed between review and merge.

## Plan Review (2026-12-20)

Panel (`detect-stack.sh --plan`: rails=no, typescript=no, source=plan): architecture-strategist, code-simplicity-reviewer.
Named panel not activated (docs-only; no code, infra, UI, product or market surface). Both seats returned 0 P1. All
findings were mechanical and are applied: AC4 now admits ship's compound learning and drops the gitignored
`knowledge-base/INDEX.md`; the plan note links the aggregate `test` job and quotes the shard log line separately;
`unresolved-P1-P2=0` quoted verbatim; AC3 rewritten as a numstat + `+`-line check; AC5 scoped per note; AC1/AC2
de-duplicated; Test Scenarios folded into Phase 1; Sharp Edges cut to three; the archive-edit precedent corrected to
#13353/#13140; `git fetch origin main` before the diffs; `session-state.md` listed. Kept against one simplicity P3: the
"later run-health upserts omit `--prompt-file`" line, because it is an explicit brief constraint.
