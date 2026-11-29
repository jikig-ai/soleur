---
title: "content: gh's stderr hint for AI agents switches off 2>&1 scripts (PSA thread draft)"
type: chore
date: 2026-11-29
slug: content-gh-stderr-hint-psa-thread
branch: feat-one-shot-13130-gh-stderr-hint-psa
issue: 13130
lane: cross-domain
domain: marketing
priority: p3
brand_survival_threshold: none
---

# content: gh's stderr hint for AI agents switches off 2>&1 scripts (PSA thread draft)

## Overview

Add one inert draft file with the PSA posts (X thread of 3, Bluesky 2, Discord 1; 6 posts) and point
the two existing `content-strategy.md` rows at it. Nothing is published by this PR. PR body says
`Ref #13130`; the issue stays open because publishing is still owed.

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-11-29. **Agents used:** `soleur:engineering:cto` (one batched ruling, two items);
the rest was inline measurement and tagged source reading, per the brief's 0-3 agent cap. The
plan-review panel and the all-agents deepen fan-out were not run (one-file content plan).

1. The command list is five, not three (F5), read from source at both tags.
2. The hint needs an agent environment (F2), so every re-check runs both ways.
3. Halt gates pass: user-brand impact, scope check, PAT, infra-prose and guard-contract lints;
   observability, UI, encryption and task-design do not apply (all paths under `knowledge-base/`).

## Why the brief changes

Two findings from planning change the brief, both measured on 2026-11-29:

1. **`status: draft` alone is not inert.** The daily publisher (14:00 UTC) auto-promotes a draft that
   declares a channel and has a non-empty section, overwriting whatever `publish_date` holds. A normal
   draft from this PR was computed to post on 2026-12-08. The draft must have an empty `channels:`.
2. **The hint is for AI agents only.** `gh` prints it only when it detects an agent from environment
   variables. With `CLAUDECODE` and `AI_AGENT` unset, the same command prints 0 hint lines. The
   issue's "we found no way to silence it" is therefore not safe to publish as it stands, and
   "gh 2.106's hint" is too narrow: the code is already in 2.105.0. The issue's own rule applies
   ("add that fact or drop the post"); this plan adds the fact.

## Research Insights

**Premise Validation.** #13130 OPEN; PR #13112 MERGED 2026-11-28T20:25:42Z; #13053 OPEN with no file and
no date; #13018 OPEN. Collision check: only this branch's own PR #13164 names #13130. `gh` 2.106.0 is
still the latest release. Stale: the silencing claim and the version scope (below).

### Fact sheet for the copy (source plus measurement; re-verified at work time)

| # | Fact | Evidence |
|---|---|---|
| F1 | 8 lines on stderr, exit 0, before stdout, for `gh pr view` of an open PR | measured on PR #13164 with gh 2.106.0 |
| F2 | Printed only when gh detects an AI agent by environment variables | cli/cli v2.106.0 `internal/agents/detect.go`, `pkg/cmd/pr/view/view.go` `InvokingAgent`; measured: clean env 0 lines, `CLAUDECODE=1` 8 lines, `AI_AGENT=x` 8 lines, `CI=true GITHUB_ACTIONS=true` alone 0 lines |
| F3 | The hint file is absent from 2.104.0 and present in 2.105.0 and 2.106.0 | `pkg/cmd/event/shared/hint.go` at each tag; runtime measured on 2.106.0 only |
| F4 | Also `gh api repos/O/R/pulls/N` and sub-paths (GET, after a successful read, any PR state) | `pkg/cmd/api/hint.go`; measured on merged #13112 and open #13164 `/files` |
| F5 | Exactly five commands carry a hint call in 2.105.0 and 2.106.0: `gh pr view` (open PR), `gh pr create` (after creating), `gh run view` (unfinished PR run), `gh run watch` (PR run), `gh api` on a PR path. The issue lists three. The two `run` commands print a checks-flavoured text, so quote no hint wording for them | source: every non-test caller of `PrintListenHint` / `PrintChecksListenHint` at both tags; `pr create` and `run watch` not measured at run time |
| F6 | No hint: merged `gh pr view`, `gh pr checks`, `gh pr list`, `gh issue view`, `gh run list`, non-PR `gh api` | measured |
| F7 | Off switch: 8 environment variables and 5 config keys tried, we found none documented; hiding the agent variables from that one call does stop it | learning file of PR #13112; measured today |
| F8 | Our merge poll: three of four branches stopped firing, the poll-ending one still worked, heartbeats continued | learning file table |
| F10 | `gh pr view` prints nothing for merged or closed PRs | source; merged measured |
| F9 | Not GitHub Enterprise Server or tenancy hosts | `SupportedHost` in `pkg/cmd/event/client/client.go`; source only, optional in copy |

> **Corrected at work time, 2026-11-29 (fact-checker):** F1's "before stdout" holds for `pr view`, `run view` and
> `run watch` only; `gh api` and `pr create` print the hint after the output. F8's "three of four branches" counts a
> four-row table, not the poll: every branch matching on OPEN stopped, and the merged/closed exit kept working.
> F2 is wider than agent shells (`REPL_ID`, `TERM_PROGRAM=kiro` and others also trigger it).

### File format contract

- Publisher headings are exact: `## X/Twitter Thread`, `## Bluesky`, `## Discord`.
- The Bluesky channel posts its whole section as ONE post cut to 300 characters, so post 2 sits in
  `## Bluesky Reply`, which no consumer maps.
- X posts use `**Tweet N (...):**` labels; length counts a URL as 23, limit 280. Discord limit 2000.
- A comment inside any section is posted verbatim, so comments go only above the first `##`. No comment
  line may begin with `status:`, `publish_date:`, `channels:`, `## ` or be a bare `---`.
- No double-brace or brace-percent template markers, and not the phrase "Not scheduled for", in the body.
- No `pr_reference` key (keeps postmerge's search from picking the file up).
- The format test gates nothing channel-specific while `channels:` is empty, so the checks run on an
  armed scratch copy.

**Property List.** P1 the six posts exist in publisher-ready form. P2 no scheduled job can post them
without a later deliberate edit. P3 every public claim is true and checked. P4 the strategy rows lead
to the file. **Cut List.** A follow-through probe or new test: P2 is bought by the empty `channels:`,
and the open issue plus the calendar's stale-draft row (after 7 days) already give the reminder. A
publish date: schedule belongs to the operator.

**Conventions.** Brand guide: hook first, link only in the last X post, no hashtag on Bluesky, no emoji
in the X hook, each Bluesky post stands alone, a handle only when verified (default: no handles).

## Files to Create

- `knowledge-base/marketing/distribution-content/2026-11-29-gh-stderr-hint-psa.md`
  - Frontmatter: `title`, `type: spoke`, `publish_date: ""`, bare `channels:`, `status: draft`,
    `issue_reference: "#13130"`.
  - Top comment: intended channels are x, bluesky and discord; filling the channel list alone arms
    auto-posting on the next daily run; to hold with channels set parked; to publish set status
    scheduled, date and channels in ONE edit; the Bluesky reply is posted by script after post 1;
    re-check the hint first; 48h from the #13053 thread; not after about 2026-12-12.
  - Outline (copy is written in the work phase):
    - X 1 hook: gh now prints a hint on stderr when it sees an AI agent; a `2>&1` capture puts it inside
      the value. X 2 failure: exit 0, nothing errors, three of four branches stopped, heartbeats went
      on (F1, F8). X 3 fix: read stdout only, send stderr to a file read only on failure; F7 wording
      "we found none"; link to PR #13112.
    - Bluesky 1: symptom and cause, stands alone. `## Bluesky Reply`: the fix.
    - Discord: one message with who is affected (F2), commands (F1, F4, F5 as checked), versions (F3),
      fix, link.

## Files to Edit

- `knowledge-base/marketing/content-strategy.md`: the Pillar 2 row and the calendar row that name
  Issue #13130. Add the draft path; correct the hook's version and agent-only scope per F2/F3/F7. No
  other line. `campaign-calendar.md` is generated and is not edited.

## Implementation Phases

1. **Re-check.** `gh --version`, latest cli/cli release, open-PR `gh pr view` with and without the
   agent variables. If the hint is gone, stop and report on the issue instead of drafting.
2. **Draft** from the outline; compute every length from the final text.
3. **Fact-check.** Spawn `soleur:marketing:fact-checker` on the draft with the fact sheet and cli/cli
   source at v2.104.0, v2.105.0, v2.106.0; it must rule on the version claim, the full command list and
   the agent-only scope. A claim it cannot confirm is cut, not softened.
4. **Format checks** on an armed scratch copy (under the session scratch directory, never in the repo):
   copy `plugins/soleur/test/distribution-content-format.test.ts` and the draft into the same relative
   paths, set the copy's channel line to `channels: x, bluesky, discord`, run the bun test there, and
   `bash scripts/lib/validate-tweet-draft.sh <armed copy>`. On the real file run
   `bash scripts/lint-distribution-content.sh` and the in-repo bun test.
5. **Pointer edit** to the two strategy rows.
6. **Ship.** PR body `Ref #13130`, with the F2/F3 correction. Post the same correction as a comment on
   #13130 so the publish step and the owner of the learning file see it.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at merge; a later public thread that tells
  developers a wrong cause, version or command list.
- **If this leaks, the user's data / workflow / money is exposed via:** no user data is involved; the
  file is public text in a public repository.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the merge publishes nothing and every claim is fact-checked
  before a separate, deliberate publish edit.

## Non-Goals

- Two publisher-tooling gaps the review found (pre-existing, not fixed here: the first sits in a tree this PR may not touch, and neither can post this file). (1) `distribution-content-format.test.ts` reads a bare `channels:` line as the next line's text, so a file set to `scheduled` with no channels passes CI; the publisher then skips it (and, if its date is past, marks it stale). The draft's top comment says to set all three fields in one edit. (2) The Liquid check in `scripts/lint-distribution-content.sh` and `validate_no_liquid_markers` stops at the first `---` in the body; the format test and `isReadyDraft` scan the whole body.
- Publishing, or choosing the publish date (2026-12-08 and 2026-12-10 are the free Tue/Thu slots before
  2026-12-12): tracked by #13130, which stays open.
- Editing PR #13112's learning file or any script: the correction goes to #13130 as a comment.
- Blog, HN, LinkedIn.

## Open Code-Review Overlap

None for the new file or the two edited rows. #10240 and #3649 mention these paths in their text
(calendar refresh; an unrelated content brief): acknowledged, different concerns, both stay open.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "one new file in knowledge-base/marketing/distribution-content/ with `status: draft` and no publish_date the publisher cron could drain" [brief] | Files to Create, AC1, AC2 | mapped |
| 2 | "about 6 posts (X 2-3 post thread, Bluesky 2, Discord 1)" [brief] | Files to Create outline, AC3 | mapped |
| 3 | "content-strategy.md row/calendar entry updated to point at the file if needed" [brief] | Files to Edit, AC7 | mapped |
| 4 | "say \"we found none\", never \"there is none\"" [brief] | AC5 | mapped |
| 5 | "leave out internal skill and script names; tag no unchecked handle" [brief] | AC5 | mapped |
| 6 | "fact-check the version and command list through soleur:marketing:fact-checker at work time" [brief] | Phase 3, AC4 | mapped |
| 7 | "Re-run `gh --version` and an open-PR `gh pr view`. If the hint is gone, or GitHub has added a way to silence it, add that fact or drop the post." [issue #13130] | Phase 1, F2, F7 | mapped |
| 8 | "keep 48h from the #13053 thread; no later than about 2026-12-12; link PR #13112 in the last X post" [brief] | top comment, AC3, AC6 | mapped |
| 9 | "PR body says `Ref #13130` (not Closes)" [brief] | Phase 6, AC8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Draft file | "one new file" | asked |
| Empty `channels:` | "NOTHING PUBLISHED" | asked |
| `## Bluesky Reply` section | "Bluesky 2" | asked |
| Strategy row edits | "updated to point at the file if needed" | asked |
| Agent-only and 2.105 correction | "add that fact or drop the post" | asked |
| Comment on #13130 | — | inferred — justification: the issue brief carries the superseded claim and is what the publish step reads |

### Split Assessment

- Subsystems touched: 1 — knowledge-base/marketing
- Planned files: 2 | Estimated changed lines: 70
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1 Frontmatter has exactly `status: draft`, `publish_date: ""`, a bare `channels:`,
  `issue_reference: "#13130"`, and no `pr_reference`.
- [x] AC2 On the real file, `isReadyDraft` returns false and `planPromotions` returns no entry for it
  (one scratch run of `content-promotion.ts`).
- [x] AC3 Three labelled X posts, `## Bluesky`, `## Bluesky Reply`, `## Discord`; the armed scratch copy
  passes the bun format test and `validate-tweet-draft.sh`; both Bluesky sections are 300 characters
  or fewer and Discord 2000 or fewer, measured with the publisher's `extract_section` in a UTF-8 locale;
  `https://github.com/jikig-ai/soleur/pull/13112` is in X post 3 and in no earlier X post.
- [x] AC4 The fact-checker confirmed the version claim, the command list and the agent-only scope; its
  verdict is in the PR body.
- [x] AC5 In the posted sections: "we found none" occurs; "there is none", `@`-handles, `soleur:`, `.sh`
  and internal skill or script names, and advisory identifiers do not (grep count 0, read once by eye).
- [x] AC6 The top comment carries the hold, publish, reply, 48h and 2026-12-12 notes, and sits above the
  first `##`.
- [x] AC7 `git diff origin/main...HEAD -- knowledge-base/marketing/content-strategy.md` shows only the
  two rows naming Issue #13130 rewritten.
- [ ] AC8 `git diff --name-only origin/main...HEAD` lists only the two files above plus pipeline
  artifacts under `knowledge-base/project/` (and a regenerated `knowledge-base/INDEX.md` if the
  hook writes one); PR body contains `Ref #13130` and no closing keyword for it.

## Domain Review

**Domains relevant:** Marketing

### Marketing

**Status:** reviewed (carried forward)
**Assessment:** the CMO content gate at PR #13112 set channels, angle, timing and the pre-post checks
(issue #13130 body). No new domain spawn; the fact-checker runs at work time.

## Test Scenarios

- Given the merged file, when the 14:00 UTC publisher runs on 2026-12-01 to 2026-12-10, then the file
  is neither promoted nor posted.
- Given only the channel list is filled later, then the next daily run promotes it; the top comment
  warns about this.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan`
  Phase 4.6.
- Run the hint check with and without the agent variables. An agent shell alone always shows the hint.
- `kb-archive` is a required check: ship archives this plan and its spec directory before PR-ready.
