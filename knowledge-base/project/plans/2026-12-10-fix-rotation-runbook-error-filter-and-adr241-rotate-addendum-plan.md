---
title: "fix: rotation runbook log filter keeps ::error lines; ADR-241 /rotate addendum; two approved retrospective captures"
type: fix
date: 2026-12-10
slug: rotation-runbook-error-filter-and-adr241-rotate-addendum
branch: feat-one-shot-9294-rotation-runbook-filter-adr241-addendum
issue: 13839
closes: [13839, 13824]
priority: p3
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# fix: rotation runbook log filter keeps ::error lines; ADR-241 /rotate addendum; two approved retrospective captures

## Overview

Two small follow-ups to the native Cloudflare `/rotate` mode that merged to main on 2026-12-10 as commit 990e3745df
(#13756, Ref #9294):

1. **#13839.** Step 3 of `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md` tells an
   agent to read the detached run's log through `grep -E 'verdict=|cause=|occurred=|warn=|note=|hazard=|token_expires_at='`.
   That alternation drops every `::error title=...::` line that
   `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` prints (the `refuse` helper at the top of the script and
   the write-failure arm), and those lines carry the recovery text. Add `::error` to the alternation and pin it in the
   suite `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh`, test first.
2. **#13824.** Append (never edit the 2026-12-09 entry) a dated addendum to ADR-241 that states the merge as fact and records
   which path is routine, which is for a leaked secret, what the two-PR id swap is now for, and that running a rotation
   does not retire the four tier-a census rows.

The same PR also carries the pipeline's compound lesson (PJ_TRIPLES merge arithmetic) and two operator-approved
retrospective captures from the proposals directory (13751-07 a learning file, 13751-08 glossary entries). No production
write, no change to the script, the workflows or any credential.

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** 3 (Research Insights, Phase 1, Observability)
**Method (proportionate to a docs plus one-row change):** mechanical halt gates run directly, citations verified live, and the extraction recipe prototyped on the real runbook line; no per-section research fan-out (nothing external to research). Subagents used during the pipeline: a simplicity reviewer and a CTO ruling, both `sonnet`.

### Key Improvements

1. The R3b extraction recipe is now proven on the real runbook line, not just described (see Research Insights, Deepen verification).
2. Gate results are recorded: User-Brand (scope-out present), Observability (5 fields, probe allowlisted), PAT halt (no hit), Guard Contract lint (1 guard, 3 rows), Scope Check (1 live section), rule ids and issue citations all resolve.
3. Plan-review applied: five mechanical fixes taken (AC wording, R3 label, AC9 file set, AC7 diff recipe, AC12 milestone) and the CTO kept one behavioural row.

### New Considerations Discovered

- The Observability `discoverability_test` probe prints its literal only after Phase 2 lands (today the runbook ends the filter at `token_expires_at='`), so preflight Check 10 would fail it on a pre-fix tree; that is correct for this PR because the plan ships with the fix.
- The old pattern genuinely drops the `::error` line and the new one keeps it (measured below), so #13839's failure scenario is reproduced, not assumed.

## Research Insights

**Premise validation (Phase 0.6).** `gh issue view` shows #13839, #13824 and #9294 all OPEN with no closing PR. The only open
PR naming 9294 is this branch's draft (#13876). Collision pre-check: `prs=none`; the six "foreign" hits are other
worktrees' `test-all.sh` processes (host is under load, so no full local battery is planned; see Phase 5). The cited
artifacts exist on this tree: the runbook step-3 filter (line 93), the script's two `::error` emit sites
(`cf-access-deploy-token-mint.sh` lines 92 and 423), the suite's `[runbook prose]` block with rows R2 to R6, the
ADR-241 2026-12-09 entry (last entry of the file) and `PJ_TRIPLES=443` at `.claude/hooks/grep-q-pipe-guard.test.sh`. The
mechanism (append to an alternation, add an assertion row, append an ADR addendum) is not in any ADR's rejected
alternatives; ADR-241's own amendment log is append-only by convention, which the issue repeats.

**Property List.**

- P1: an agent reading only the filtered step-3 view sees the script's `::error` recovery text.
- P2: that property cannot regress silently (a suite row reddens when `::error` leaves the filter).
- P3: ADR-241 records the post-merge usage of `/rotate` without altering any earlier dated entry.
- P4: the two approved captures (a learning, three glossary entries) are on disk in the repo.
- P5: the pipe-guard count lesson reaches the compound step with its recompute command.

**Cut List.** None proposed by the ask. Considered and cut: a runbook rewrite of the filter into a script (the line is the
contract the R3 row already pins; a wrapper adds a second artifact for a one-token fix); extending the filter to
`::warning`/`::notice` (the script emits only `::error`: `grep -n '::' cf-access-deploy-token-mint.sh` shows two sites,
both `::error`).

**Research Reconciliation (spec vs codebase).**

| Claim | Reality | Plan response |
|---|---|---|
| Proposal 13751-08 names the battery as `scripts/affected-tests.sh` | No such file (`ls scripts \| grep affected` shows only `test-affected-*.sh` suites and a bench). The affected run is `scripts/test-all.sh --affected` (ADR-242, runner header) | The glossary text cites `scripts/test-all.sh --affected`, not the nonexistent path |
| Proposal 13751-08 cites the runner-changed definer as `scripts/lib/test-affected-paths.sh` header "SELF-INCLUSION" with ADR-242 decision 20 | Present: SELF-INCLUSION paragraph at line 68, ADR-242 decision 20 and the registration-only exception named; `runner-changed` literal at lines 72 and 83 | Use as written |
| The issue says "add a phrase-check row" | The existing R3 row already pins the whole old filter string `grep -E 'verdict=...|token_expires_at='`; appending`\|::error` changes the closing quote, so R3's pinned fixed string no longer matches | R3's pin is updated to the new full filter in the same change, and the new row is behavioural (it runs the pattern), see Guard 1 |
| The ADR addendum "records the two-PR id swap is the fallback" | The 2026-12-09 entry already says "stays the fallback when a new token id is wanted" (as intent, before merge) | The addendum restates it as the merged reality in one sentence, without re-deriving the design |
| Proposal 13751-08 "held back" entry (registry ratchet) | No definer exists in `scripts/pre-push-ratchet-lane.sh` for the group; the glossary format forbids inventing one | Not written here; tracked by an issue (Phase 4, task 4.4) |

**Deepen verification (2026-12-10).**

- Extraction recipe proven on the current runbook section (`awk` section cut as in the suite, then
  `sed -n "s/^ *grep -E '\(.*\)' \"\$d\/apply\.log\"\$/\1/p"`): it yields exactly
  `verdict=|cause=|occurred=|warn=|note=|hazard=|token_expires_at=` (one line, non-empty). Over a sample of a `verdict=`
  line, an `::error title=...` line and chatter, `grep -E "$pat"` printed only the `verdict=` line (the #13839 defect,
  reproduced) and `grep -E "$pat|::error"` printed both. R3b should assert the `::error` line is printed and the
  pattern is non-empty (`grep -E ''` matches every line).
- Citations resolved live: #13756, #13800 and #13788 MERGED; #13805, #13102, #13839, #13824 and #9294 OPEN;
  commit `990e3745df` exists, is an ancestor of `origin/main`, dated 2026-12-10 and titled as the plan says. All four
  cited rule ids (`cq-cite-content-anchor-not-line-number`, `cq-write-failing-tests-before`,
  `hr-when-a-plan-specifies-relative-paths-e-g`, `wg-kb-artifacts-archived-in-pr`) are active in `AGENTS.md`.
- `PJ_TRIPLES=443` is the current pin on this tree (it already includes #13756's +1, per its own history comment).
- Gates: User-Brand present with a `threshold: none, reason:` scope-out (the edited `apps/web-platform/infra/` path matches the
  sensitive-path regex); Observability has all five fields, `grep` is an allowlisted verb, the command is a one-shot
  grep (not a suite), `expected_output` is a literal; PAT-shape sweep clean; `lint-guard-contract.py` green (1 guard,
  3 matrix rows); one unfenced `## Scope Check`; Phase 4.9 (UI), 4.10 (encryption: no store or connection) and 4.13
  (no new autonomous task) do not fire; Phase 4.55 (downtime) does not fire (docs and a test row).

**Institutional learnings applied.** `2026-12-09-redate-adr-entry-stated-sibling-pr-as-fact.md` (an ADR entry that states a
not-yet-merged sibling as fact is exactly why #13824 waited; here the merge is a fact, with commit and date, so state it
plainly); `2026-12-01-a-sentence-that-restates-a-condition-list-contradicts-it.md` (do not restate the tier-a census
condition list in prose, point at the 2026-12-09 entry); proposal 13751-07 itself (new-file registry ratchets and a
runner edit turning the local battery into a four-hour gate: this PR adds no file under `scripts/`, `tests/` or
`plugins/`, edits no runner or edge index, so a bounded selection applies).

**CLAUDE.md / AGENTS.md conventions applied.** `cq-write-failing-tests-before` (Phase 1 before Phase 2),
`hr-when-a-plan-specifies-relative-paths-e-g` (every path below was checked with `ls`/`test -f`),
`cq-cite-content-anchor-not-line-number` (the plan cites content anchors; line numbers above are orientation only),
`wg-kb-artifacts-archived-in-pr`.

## Open Code-Review Overlap

None. Queried open `code-review` issues for the four edited paths (runbook, rotate suite, ADR-241, glossary); no match.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly (docs and one assertion row). The indirect failure is an
  agent or the founder reading a filtered rotation log without the script's recovery text after a partial write.
- **If this leaks, the user's workflow is exposed via:** no vector. No secret is printed or read; the filter and the
  suite row operate on synthetic log lines, and the script's no-secret output contract is unchanged.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** one-line docs and test-row edits with no credential, workflow or production
  surface touched; `single-user incident` would apply only if the script or a credential holder changed.

`threshold: none, reason: the touched infra path holds only a test suite; the script under test, the workflows and every credential holder are unchanged and no production write occurs.`

## Observability

No new runtime surface. The signal is the rotate suite's R3 and R3b rows, run by the required `test` CI check.

```yaml
liveness_signal:
  what: R3 and R3b of the rotate suite run on every CI test run
  cadence: per CI run
  alert_target: the required test check on the PR and on main
  configured_in: apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh
error_reporting:
  destination: CI test check output
  fail_loud: the suite exits non-zero and the row label names the missing ::error alternative
failure_modes:
  - mode: ::error is removed from the step-3 filter, or the filter line is moved so extraction finds nothing
    detection: R3 pin and R3b (empty-pattern guard) fail
    alert_route: required test check turns red
logs:
  where: CI job log of the test check
  retention: GitHub Actions default retention
discoverability_test:
  command: "grep -oF \"token_expires_at=|::error'\" knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md"
  expected_output: "token_expires_at=|::error'"
```

## Guard Contract

### Guard 1 — step-3 log filter keeps the script's own `::error` lines

**Property.** The filter printed in runbook step 3 is non-empty and, applied to a sample log, keeps a
`::error title=...::` line.

**Assembly.** The filter is one line in the "Rotation Procedures" section of the runbook
(`grep -E '<alternation>' "$d/apply.log"`). Two members guard it: the R3 fixed-string pin (updated to the new full
literal) and one behavioural row, R3b, which extracts the pattern from the section text and runs it with `grep -E` over a
sample containing a `::error title=` line. The runbook line is the single chokepoint every reader goes through; the
script's two `::error` emit sites are not an assembly member (the emitter is stable and covered by the suite's other rows).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `\|::error` from the runbook filter | RED (R3 pin and R3b both fail) |
| 2 | Move or reword the filter so the extraction finds nothing (R3b's own dispatch: an empty pattern would match every line) | RED (R3b fails on the empty-pattern guard instead of passing vacuously) |
| 3 | Harness: empty the sample log inside R3b | RED (R3b requires the `::error` line to be printed, so an empty sample cannot pass) |

**Anchor.** The R3 pin proves only consistency with the runbook, since one diff edits both; R3b is the behavioural check.
Nothing outside the commit is compared, so no further anchor applies.

Ruled by CTO agent, 2026-12-10: A-plus-single-assertion - the pin already covers deletion; one behavioural row that fails on an empty extraction is the proportionate guard, and the emit-site check, count, negative control and reorder row guard drift with no known incident.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add `::error` to the agent log-filter alternation ... Add a phrase-check row ... Write the failing test first." | Phase 1 and Phase 2; Files to Edit rows 1 and 2 | mapped |
| 2 | "append (never edit the existing 2026-12-09 entry) a dated addendum to ADR-241 recording: ..." | Phase 3; Files to Edit row 3 | mapped |
| 3 | "soleur:compound session lesson (captured later at the compound step, NOT by you; just list it in the plan as a task)" | Phase 5 task 5.5 (listed only) | mapped |
| 4 | "13751-07 (learning file ...) and 13751-08 (glossary entries via soleur:kb-glossary ...). Plan these as tasks" | Phase 4; Files to Create row 1, Files to Edit row 4 | mapped |
| 5 | "do not touch .claude/worktrees/feat-9294-rotation-prep" | AC 9 | mapped |
| 6 | "Every subagent you spawn uses model sonnet" | Phase 5 (any review spawn passes model sonnet) | mapped |
| 7 | "No production writes in this PR" | AC 10 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Filter edit and suite row | "add `::error` to the agent log-filter alternation" | asked |
| Update the R3 pin to the new full filter | — | inferred — justification: R3 pins the old string including the closing quote; appending the alternative breaks it, so the same change must update it |
| One behavioural row R3b beside the R3 pin update | "Add a phrase-check row" | asked (R3 pin update is the phrase check; R3b is the single behavioural assertion the CTO ruling kept) |
| ADR addendum | "append ... a dated addendum to ADR-241" | asked |
| One References bullet for the addendum | — | inferred — justification: every prior entry has one in the ADR's References list; it is an addition, not an edit of the 2026-12-09 entry |
| Recompute PJ_TRIPLES on the committed tree | "Derive the count from the merged tree with the recompute command" | asked |
| Tracking issue for the held-back "registry ratchet" glossary term | — | inferred — justification: the deferral-tracking rule requires an issue for any deferred item and the approved proposal explicitly defers it |

### Split Assessment

- Subsystems touched: 3 (knowledge-base/engineering, apps/web-platform/infra test, knowledge-base/project)
- Planned files: 4 edited + 1 created (+ plan, tasks, decision-challenges) | Estimated changed lines: about 330 (mostly the verbatim learning and ADR addendum)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Pre-merge (PR):

- [x] AC1 (RED first): before the runbook edit, `bash apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` fails exactly the rows task 1.1/1.2 add or change (and no other); the RED run is captured in the work log.
- [x] AC2: after the edit the whole rotate suite passes (its final ledger shows 0 failed).
- [x] AC3: the runbook step-3 filter line is `grep -E 'verdict=|cause=|occurred=|warn=|note=|hazard=|token_expires_at=|::error' "$d/apply.log"` and appears once in the "Rotation Procedures" section.
- [x] AC4: the new row's pattern extraction fails (RED) when `::error` is removed from a scratch copy of the section (mutation 1) and when the filter line is deleted (mutation 2); both were run once by hand and noted in the work log.
- [x] AC5: ADR-241 diff is additions only: `git diff --numstat origin/main...HEAD -- <ADR-241 path>` reports 0 deleted lines. The new entry is the last `### 2026-12-10` heading, after the 2026-12-09 entry, and states: routine path `--rotate-secret --expires-at <RFC3339Z>`; leaked secret `--rotate-secret --revoke-previous-now`; two-PR id swap is the fallback for a new token id only; running a rotation does not retire the four tier-a census rows, which retire only when the literal readback shapes leave the files, fuse 2027-01-31 (#13805); merge on 2026-12-10 as 990e3745df.
- [x] AC6: no line of the addendum starts with `Re-date:`, `Allow:`, `Reclass:` or `OPEN tier-a residual`, and `bash tests/scripts/test-trio-baseline-census.sh` passes with the ADR diff in place.
- [x] AC7: the learning exists at `knowledge-base/project/learnings/workflow-issues/2026-12-09-a-runner-edit-makes-the-local-battery-a-four-hour-gate-and-the-new-file-ratchets-fire-only-in-ci.md`, identical to the proposal body after the proposal's own frontmatter block: `diff <(sed '1,/^---$/d' <proposal>) <learning>` is empty apart from the blank line that follows the proposal's closing `---` (strip it on one side).
- [x] AC8: `knowledge-base/project/glossary.md` has the ratchet-lane sense of **Lane** (existing sense labelled, one body per sense), a **Seat** entry and a **runner-changed (degrade)** entry, each a pointer with an `_Avoid_` line; every path in them resolves (`test -f`), and `scripts/affected-tests.sh` appears nowhere.
- [x] AC9: `git diff --name-only origin/main...HEAD` contains no path under `.claude/worktrees/` and no path outside this set: the runbook, the rotate suite, ADR-241, the glossary (a `last_reviewed` bump only if the kb-glossary skill requires it), the learning, `.claude/hooks/grep-q-pipe-guard.test.sh` (only if AC11 shows a different derived count), plus the plan, tasks.md, decision-challenges.md and session-state.md.
- [x] AC10: the diff has no change to `scripts/`, `.github/`, `*.tf` or the mint script; no production command is run during the work.
- [x] AC11: `PJ_TRIPLES` in `.claude/hooks/grep-q-pipe-guard.test.sh` still equals the derived count on the committed branch tree (recompute command in task 5.2). If it differs, the file is edited to the derived number and its history comment gets one line; the number is never computed as ours plus theirs.
- [x] AC12: a tracking issue exists for the held-back "registry ratchet" glossary term (milestone per the roadmap lookup, body names the definer to write first), and its number is cited in the PR body.

Post-merge: none.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected: a runbook line, one suite row, an ADR addendum and two internal knowledge-base
captures. No UI, legal, marketing or financial surface. No ADR/C4 decision is made or changed (the addendum records usage
of a decision #13800 already recorded), so Phase 2.10 is skipped.

## Files to Edit

1. `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md` (step 3 filter line)
2. `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` (`[runbook prose]` block: R3 pin update plus one new behavioural row R3b)
3. `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` (append one amendment-log entry at the end, one References bullet after the 2026-12-09 bullet)
4. `knowledge-base/project/glossary.md` (via `soleur:kb-glossary`)
5. `.claude/hooks/grep-q-pipe-guard.test.sh` only if task 5.2 shows the derived count differs from 443

## Files to Create

1. `knowledge-base/project/learnings/workflow-issues/2026-12-09-a-runner-edit-makes-the-local-battery-a-four-hour-gate-and-the-new-file-ratchets-fire-only-in-ci.md`
2. `knowledge-base/project/specs/feat-one-shot-9294-rotation-runbook-filter-adr241-addendum/tasks.md` and `decision-challenges.md` (planning artifacts)

## Implementation Phases

### Phase 1 — RED (test first)

- 1.1 In the `[runbook prose]` block of the rotate suite, update R3's fixed-string pin to the new full filter
  (`...|token_expires_at=|::error'`), keeping `setsid nohup bash` and `810 s`, and update its label (it reads "the step-3 filter carries note= and hazard=") to mention `::error`.
- 1.2 Add row R3b directly after R3: extract the pattern from `$SBX/rb-sec.md` with `sed -n` (the single-quoted pattern
  between `grep -E '` and `' "$d/apply.log"`), fail if it is empty, build a sample log (`verdict=`, `::error title=...`,
  an unrelated line), run `grep -E "$pat"` over it from a file or here-string (never `printf | grep -q`: the R6 rule and
  the pipe guard forbid it) and require the `::error` line to be printed.
- 1.3 Run the suite; confirm only R3 and R3b are red (AC1) and keep the RED output in the work log.

### Phase 2 — GREEN: runbook

- 2.1 Edit the step-3 filter line to append `|::error`. Add one clause to the sentence introducing the filter: the script's
  `::error` lines carry its recovery text, so the filtered view must keep them. Do not touch the "Partial writes" prose.
- 2.2 Re-run the suite (AC2). Run mutations 1 and 2 on a scratch copy once and record them (AC4).

### Phase 3 — ADR-241 addendum

- 3.1 Append `### 2026-12-10 (#13824, #9294): the native /rotate mode is merged; the routine path, the leaked-secret path and the fallback` after the 2026-12-09 entry, opening with "No status change." Content per AC5, in the
  entry style of its neighbours (hard-wrapped at about 120 columns), pointing to the runbook section for procedure rather than
  restating it. Cite the commit as `990e3745df` and the date 2026-12-10.
- 3.2 Add one bullet to the References list (after the 2026-12-09 bullet): the addendum, #9294, #13824, #13839, #13805.
- 3.3 Verify AC5 and AC6.

### Phase 4 — approved retrospective captures

- 4.1 13751-07: read `/data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals/13751-07-learning-new-file-registry-ratchets-and-killed-battery.md`
  and write the body after the proposal's frontmatter block to the proposal's `target_file`, verbatim, with the Write tool
  (not a shell heredoc: the text contains a phrase the doppler redirect hook matches, which the learning itself documents).
- 4.2 13751-08: invoke `soleur:kb-glossary` with the proposal at
  `/data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals/13751-08-glossary-ratchet-lane-seat-runner-changed.md`.
  Apply the three proposed entries; apply the reconciliation (battery is `scripts/test-all.sh --affected`); label the existing
  **Lane** sense and add the ratchet-lane sense; leave "Registry ratchet" out.
- 4.3 Check every path named in the new entries with `test -f` and anchor each to a heading or header phrase.
- 4.4 File the tracking issue for the held-back "registry ratchet" term (definer first in `scripts/pre-push-ratchet-lane.sh`
  header, then the glossary pointer, with the operator's open question whether "registry pin" is the honest word for the
  equality-style members); milestone per `knowledge-base/product/roadmap.md`.

### Phase 5 — verification and compound handoff

- 5.1 Run the touched suites only: the rotate suite, `tests/scripts/test-trio-baseline-census.sh`, markdownlint on the changed
  markdown files. Do not launch a full `test-all.sh` battery (loaded host; no runner or edge-index file is edited, so the
  affected selection stays bounded; the ratchet lane `bash scripts/pre-push-ratchet-lane.sh` is the pre-ready net).
- 5.2 After committing (the recompute needs a tree with no uncommitted tracked change), run the pipe-guard recompute from the
  suite's own header: `PJ_ALL="$(git ls-files)"; . <(sed -n '/^# PJ-DERIVE-BEGIN/,/^# PJ-DERIVE-END/p' .claude/hooks/grep-q-pipe-guard.test.sh); pj_join_pairs | LC_ALL=C sort -u | wc -l`
  and compare with `PJ_TRIPLES` (AC11). Run it again after any merge of `origin/main` into the branch.
- 5.3 `git diff --name-only origin/main...HEAD` against AC9; confirm nothing under `.claude/worktrees/`.
- 5.4 Any review agent spawned from this pipeline passes `model: "sonnet"`.
- 5.5 **Compound-step lesson (captured by the pipeline's compound step, not by this plan or the work phase; listed here so it
  is not lost).** When two branches conflict on a pipe-guard count (`PJ_TRIPLES` in `.claude/hooks/grep-q-pipe-guard.test.sh`),
  the right value is not ours plus theirs. Merging the two most recent branches gave 443, not 442, because one pipe exists
  only in the merged tree (#13788's `doppler-read.sh` became a producer that #13756's suite then paired with; the history
  comment on the pin records it as "found at the merge of origin/main"). Derive the count from the merged tree with the
  recompute command in `grep-q-pipe-guard.test.sh`, never by arithmetic on the two sides.

## Test Scenarios

- Given the runbook filter without `::error`, when the suite runs, then R3 and R3b fail and name the missing alternative.
- Given the new filter, when the sample log (`verdict=`, `::error title=`, unrelated) is filtered, then the `::error` line is printed.
- Given the filter line deleted or reworded, when the suite runs, then R3b fails on the empty extraction.
- Given the addendum added to ADR-241, when the trio-baseline census runs on the diff, then it passes (no re-date, allow or reclass line is introduced).
- Given the glossary edit, when `soleur:kb-glossary` validates the entries, then every cited path resolves.

## Sharp Edges

- A plan whose `## User-Brand Impact` is empty or omits the threshold fails deepen-plan; this one declares `none` with a scope-out reason.
- Appending to the filter changes R3's closing quote; forgetting to update R3 leaves a red suite after a correct runbook edit.
- Never start an ADR line with `Re-date:`, `Allow:` or `Reclass:`: the trio census treats such lines in an ADR diff as authorizing a baseline change.
- The 2026-12-09 entry is append-only; verify with `git diff --numstat` (0 deletions), not by reading.
- The learning text contains a phrase that a PreToolUse hook matches inside shell command text; write it with the Write tool.
- The recompute command needs a committed tree; running it with the new row uncommitted measures the wrong tree.
- `scripts/affected-tests.sh` does not exist; the proposal's mention is a typo for `scripts/test-all.sh --affected`.
- Do not stage the main checkout's `.soleur/` proposal files; they are untracked input, read from the absolute path.
