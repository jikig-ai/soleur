---
title: "fix(brainstorm): make the Phase 0.25 roadmap freshness check report-only"
date: 2026-11-26
slug: fix-brainstorm-roadmap-freshness-report-only
branch: fix2-brainstorm-roadmap-report-only
issue: ISSUE_PENDING
closes: ISSUE_PENDING
type: bug
lane: cross-domain
brand_survival_threshold: none
---

# fix(brainstorm): make the Phase 0.25 roadmap freshness check report-only

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). (No `spec.md` exists on this
branch; the plan was entered directly, not from a brainstorm.)

## Enhancement Summary

**Deepened on:** 2026-11-26 (headless). **Agents:** 29 (3 skills, 18 learnings in 3 batches, a
verify-the-negative pass, a post-edit self-audit, every `soleur:engineering:review:*` agent,
git-history-analyzer, ddd-architect), run through one fan-out subagent; halt gates 4.6–4.13 run inline
(4.7 required the 5-field `## Observability` block).

### Key Improvements

1. Corrected the central claim: no cron reconciles `## Current State` counts (the roadmap-review cron
   checks feature rows, for this repo only), so the new text says fixes go in a separate reviewed
   roadmap PR and names no cron as the fixer; the count-cell owner is a follow-up (DC-5).
2. Closed the test's gaps: the exit-1 arm, the never-run-`To fix:` rule, skip → `none`, never-retry
   and a second `none` arm each have a row; Step-1 mutation scoped; wider product-directory lookahead.
3. Removed internal contradictions: AC2 fail-open wording, stale SpecFlow rows (marked point-in-time),
   learning counts, observability layer names, and a corrected P2 (feature-row drift is uncovered at
   brainstorm time).

### New Considerations Discovered

- Only the verdict lines are pasted: `validate`'s exit-1 stdout also prints a header, `EMPTY_MILESTONE`
  lines and a `To fix:` command that would fire a production cron.
- A jq failure or a milestone-less repo yields `MISSING_ISSUE` on every row; the legend says "no matching
  milestone found" rather than asserting the milestone is absent.

## Overview

The brainstorm skill's roadmap freshness phase currently rewrites the product roadmap file and commits
it, so roadmap edits travel inside unrelated brainstorm pull requests. The shared reconcile module is
read-only by design, and the scheduled roadmap-review function is the sanctioned writer of that file,
through reviewed pull requests. This plan turns the brainstorm phase into a report: it keeps the drift
detection, drops the write and commit, hands the drift verdicts to the domain leaders it spawns, and
records the drift in the brainstorm document.

The issue text (not yet filed; GitHub token is read-only) lives in the coordinator's scratchpad as
`issues/1.md` and is referenced in the PR as `Closes #ISSUE_PENDING (item 1)`.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality on `origin/main` (1ae2e00ca) | Plan response |
|---|---|---|
| `roadmap-reconcile.sh` header: `cron-roadmap-review.ts` is "the sole writer" of `roadmap.md` | Also written by `cron-growth-audit.ts` (step 5.6 "Assign milestones and update roadmap"; `GROWTH_AUDIT_ALLOWED_PATHS` includes `knowledge-base/product/roadmap.md`) and by the human-driven `soleur:product-roadmap` workshop (commits `docs(product): generate product roadmap`). | Code review moved this in scope: the header now lists all three writers and says none of them updates the count cells. |
| "`cron-roadmap-review.ts` is the sole writer of the roadmap, through reviewed PRs" | The cron prompt (`ROADMAP_REVIEW_PROMPT`) checks feature-row statuses (its own STALE_STATUS), milestones and missing issues against `repos/jikig-ai/soleur` and opens a PR for "roadmap status updates"; it does not run `validate` or name the `## Current State` count cells, and it exists only for this repository. | Final text says roadmap fixes go "in a separate, human-reviewed roadmap PR" and names no cron (code review: ADR-054 lists the cron only as a `safeCommitAndPr` exemption); the doc line says "roadmap.md was not edited by this brainstorm". Count-cell ownership is a follow-up (DC-5). |
| Phase 0.25 step 2 is `roadmap-reconcile.sh validate` | True (`SKILL.md` › `### Phase 0.25`, step 2). Exit codes: 0 clean, 1 drift, 2 could not measure (after code review: milestone fetch failed, roadmap unreadable or without countable rows, reconcile failed), 64 usage. | Kept as the only detection step. The exit code drives `ROADMAP_DRIFT`. |
| "Pass the verdicts into the domain leaders' prompts, wherever brainstorm spawns them" | Every brainstorm leader spawn is in Phase 0.5 (table Task Prompts in step 3, the `USER_BRAND_CRITICAL` triad from `brainstorm-domain-config.md`, the lane expansion in step 0, and the custom step 4 "focused refresh" prompts). Phase 1.1 batches the same Phase 0.5 spawns with research agents and only adds context to those same prompts (umbrella child PRs, prospect facts); Phase 2's domain re-assessment re-runs Phase 0.5; technical-ruling spawns (CTO/CLO) can happen at any phase. | One instruction in Phase 0.5 `#### Processing Instructions`: append it, as its own paragraph, to every domain-leader Task prompt, wherever spawned. The shared `brainstorm-domain-config.md` table is not edited: it is also read by `plan` Phase 2.5 and `product-roadmap`, and `cto-interface-selector.test.sh` substitutes only `{desc}` into the Engineering row. |
| "Note the drift in the brainstorm document (its template/section)" | The generic template is `brainstorm-techniques/SKILL.md` › `### Phase 3: Capture the Design`; brainstorm-specific sections (`## Domain Assessments`, `## Capability Gaps`) are defined in `brainstorm/SKILL.md` › `### Phase 3.5`. | Add `## Roadmap Drift` in brainstorm Phase 3.5, next to the other brainstorm-only sections. The shared techniques template is untouched. |

## Research Insights

**Premise Validation (Phase 0.6).** #1745 is CLOSED ("KB items, KB, Session Sharing") — it is the
historical incident the phase exists for, not a blocker. `roadmap-reconcile.sh`,
`cron-roadmap-review.ts` (weekly, `cron: "0 9 * * 1"`) and ADR-054 exist on `origin/main`. ADR-033 is
cited by the script header; three files carry that ordinal, the cron one is
`ADR-033-inngest-cron-functions-invoke-claude-code-via-child-process-spawn.md`. A live
`roadmap-reconcile.sh validate` run returned `roadmap-validate: clean …` (exit 0). The collision
pre-check could not run: `gh pr list` / `gh issue list` return HTTP 401 with this sandbox token
(`SOLEUR_COLLISION exit=2 prs=unchecked`). Recorded as BLOCKED (token read-only), not as a clean result.

**Property List (Phase 0.6b).**

- P1 — Running brainstorm never edits, stages or commits `knowledge-base/product/roadmap.md`.
- P2 — Every domain-leader Task prompt brainstorm spawns carries the drift verdicts when drift exists, so
  a leader does not reason from a stale `## Current State` count (#1745). `validate` checks counts only.
  Feature-row status drift (the exact #1745 shape) is no longer caught at brainstorm time: the
  domain-config `gh issue view` instruction runs only for issues named in `{desc}`, and in this repo the
  weekly roadmap-review cron's STALE_STATUS check is the remaining catch (DC-1).
- P3 — The brainstorm document records the drift that was found.
- P4 — No doc, learning, ADR or test in the repo still describes brainstorm as a roadmap writer.
- P5 — A deterministic test fails on the old SKILL.md text and passes on the new.

**Cut List (Phase 0.6b).**

- Old step 1 (read `last_updated`) → bought nothing once the write is gone; the reconcile reads counts,
  not the date → cut.
- Re-running `validate` at Phase 3.5 to refresh the drift (the abandoned attempt did this) → P3 is
  covered by the Phase 0.25 result; a second network call adds a second
  failure mode for no new property → cut.
- Special-casing "every row is `MISSING_ISSUE`" as unverified (also from the abandoned attempt) → the
  leader block already defines `MISSING_ISSUE` as "no milestone", which is accurate in both the
  wrong-repo and the no-milestones case → cut.
- Editing the shared `brainstorm-domain-config.md` Task Prompt column → P2 is bought by one Phase 0.5
  instruction; editing eight rows touches two other consumers → cut.

**Value-proposition measurement (Phase 0.6c).** Not a cost/performance justification; no measurement.

**Relevant files (content anchors).**

- `plugins/soleur/skills/brainstorm/SKILL.md` › `### Phase 0.25: Roadmap Freshness Check` (the write,
  steps 3–5), › `### Phase 0.5` › `#### Processing Instructions` (leader spawns), › `### Phase 3.5:
  Capture the Design` (doc sections).
- `plugins/soleur/skills/product-roadmap/scripts/roadmap-reconcile.sh` › `main()` `validate` arm,
  `reconcile_counts()` (verdict formats `STALE_STATUS|phase N|roadmap=Xo/Yc|milestone=Xo/Yc`,
  `MISSING_ISSUE|phase N|roadmap=Xo/Yc|milestone=none`, `EMPTY_MILESTONE|phase N|milestone=0o/0c`).
  `EMPTY_MILESTONE` alone means the roadmap row agrees with an empty milestone, so it is not passed on.
- `plugins/soleur/skills/brainstorm/references/brainstorm-domain-config.md` (shared; not edited).
- `plugins/soleur/test/skill-body-budget.json` — brainstorm ceiling 141000 B; file is 140739 B (261 B
  headroom). The ceiling is read from the merge base by `scripts/lint-skill-body-budget.py`, so the
  edit must not grow the file past it. Measured draft: new Phase 0.25 + Phase 0.5 + Phase 3.5 text =
  final SKILL.md is 140980 B.
- `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv` — CWD-relative runner paths in
  SKILL.md are ratcheted; the kept invocation already uses `${CLAUDE_PLUGIN_ROOT}`.
- Tests that read brainstorm SKILL.md (none asserts Phase 0.25): `wireframe-feedback-pause.test.ts`,
  `mandatory-wireframes-hardening.test.ts`, `pencil-headless-prose.test.ts`, `workflow-fidelity.test.ts`,
  `lane-frontmatter.test.sh`, `spec-kit-intake.test.sh`, `generate-kb-index.test.sh`.
  `bun test plugins/soleur/` (test-all `bun` group) picks up any new `plugins/soleur/test/*.test.ts`
  without registration; a new `*.test.sh` would need suite-shard rows, so the new test is a bun test.

**Institutional learnings.**

- `workflow-issues/stale-roadmap-incorrect-domain-assessment-BrainstormSkill-20260410.md` — origin of
  Phase 0.25; its Solution block is the old write recipe → annotate as superseded.
- `2026-07-16-advisory-first-precedent-is-a-claim-to-measure-and-a-coordinate-citation-carries-no-claim.md`
  item 5 — already flagged the "edit + commit the counts" text as stale vs the script → annotate resolved.
- `2026-05-09-brainstorm-skill-heuristics-substring-match-roadmap-skip-cmo-scope.md` — "topic is not a
  skip criterion" stays; its gap-2 narrative (count patched into the Phase 3.6 commit) describes the
  write path → annotate.
- `2026-05-15-brainstorm-enumerate-umbrella-child-prs-before-leader-spawn.md` — bullet "Phase 0.25
  roadmap freshness check updates milestone statuses" → reword.
- `2026-04-27-prospect-anchored-brainstorm-fact-loading.md` — send leaders facts, not interpretations:
  the drift block carries the verdict lines verbatim plus a one-line legend.
- `2026-07-22-a-drift-guard-pr-fails-open-in-the-guard-not-the-guarded-code.md`,
  `2026-07-30-four-ways-a-green-guard-asserted-nothing-rung2-route.md` and AGENTS
  `cq-assert-anchor-not-bare-token` — presence assertions on SKILL.md must anchor on a call form or a
  section scope, and every new assertion is mutation-tested.
- `2026-09-04-an-agent-will-confidently-restate-the-position-your-corpus-already-corrected.md` item 5 —
  `roadmap.md` fails markdownlint on main, so a commit staging it is blocked anyway; another reason the
  brainstorm path must never stage it.
- Learnings that only record a session *skipping* Phase 0.25 (`2026-04-23-…`, `2026-05-19-…`,
  `2026-10-15-…`) describe no write → unchanged. `2026-05-10-content-vendoring-pin-policy-brainstorm.md`
  also proposes a `last_updated`-keyed early exit for the step this plan removes → one-line note.

**ADRs.** ADR-094 Decision §2 names `brainstorm/SKILL.md` "(the reconcile)" as one of the two
automated `last_updated` writers → amend (no new ordinal). ADR-054 lists `cron-roadmap-review.ts` as the
bot-PR writer → unchanged.

**External research.** Skipped (Phase 1.6): strong local context, skill-prose change, no external API.
**Functional overlap (1.5b):** no community skill covers it; the in-repo `soleur:product-roadmap
validate` is the reuse target. **Community discovery (1.5):** no uncovered stack detected.

## Problem

`### Phase 0.25` steps 3–5 tell the brainstorm agent to rewrite `## Current State` count cells and
statuses, bump `last_updated`, and run
`git add knowledge-base/product/roadmap.md && git commit -m "docs: sync roadmap statuses from GitHub milestones"`.
That commit lands on the brainstorm feature branch, so a brainstorm PR can carry unrelated roadmap
churn that bypasses review as a roadmap change. No commit with that exact subject exists in history
(`git log --all --grep`), so the harm is the instruction itself plus its side effects, not observed churn:
an agent following it mixes roadmap edits into a feature PR, and while that PR is open the roadmap-review
cron's ROADMAP.MD CONFLICT GUARD skips its own `roadmap.md` edits. The reconcile module's header says
remediation belongs to the cron, not to the read-only check.

## Proposed Solution

Final text as shipped (SKILL.md is 140980 B against the 141000 B ceiling). Revised after the Step 4.5
advisor consult, the Phase 3 SpecFlow pass, the plan-review panel (`## Plan Review Revisions`), the
deepen-plan fan-out (`## Enhancement Summary`) and the code-review panel (`## Code Review Revisions`).

**1. `### Phase 0.25` (heading through the `**Why:**` line):**

````markdown
### Phase 0.25: Roadmap Freshness Check

Domain leaders read `knowledge-base/product/roadmap.md` as ground truth, so stale `## Current State` counts skew every assessment. This phase **reports** drift to them and never edits, stages or commits `roadmap.md`: roadmap fixes go in a separate, human-reviewed roadmap PR, never in a brainstorm PR.

**Skip if** `knowledge-base/product/roadmap.md` does not exist (set `ROADMAP_DRIFT=none`). Topic ("internal tooling", "CLI infra", "developer-tool", "agent infrastructure") is NOT a skip criterion — the check is cheap, and a stale row misleads a leader on any topic. See `knowledge-base/project/learnings/2026-05-09-brainstorm-skill-heuristics-substring-match-roadmap-skip-cmo-scope.md`.

1. **Detect drift** (read-only; the parser `soleur:product-roadmap validate` uses): `bash "${CLAUDE_PLUGIN_ROOT}/skills/product-roadmap/scripts/roadmap-reconcile.sh" validate`.
2. **Set `ROADMAP_DRIFT`.** Exit 0, or exit 1 with no `STALE_STATUS`/`MISSING_ISSUE` line → `none`. Exit 1 otherwise → `roadmap.md and the live GitHub milestones disagree on these rows (the live count wins; any open item, issue or PR, means not complete; Xo/Yc = open/closed; MISSING_ISSUE = no matching milestone found):` plus only its `STALE_STATUS`/`MISSING_ISSUE` lines, verbatim, one per line. Other exits → `unverified: <its last stderr line, or exit N>; treat roadmap.md statuses as unconfirmed`. For any exit: never block or retry, and do not act on its `To fix:` line.

**Why:** In #1745, the CPO assessed KB sharing as premature because "KB API and viewer are not started" — but both had been shipping for weeks. The stale roadmap caused a domain leader to give incorrect sequencing advice, wasting a brainstorm cycle. `validate` compares phase counts only.
````

**2. In `### Phase 0.5` › `#### Processing Instructions`, before the telemetry paragraph:**

```markdown
**Roadmap drift.** If `ROADMAP_DRIFT` is not `none`, append it verbatim, as its own paragraph, to every domain-leader Task prompt, wherever spawned.
```

**3. In `### Phase 3.5: Capture the Design`, after the `## Capability Gaps` paragraph:**

```markdown
Always add a `## Roadmap Drift` section after Domain Assessments (and Capability Gaps), as the record that the check ran: `ROADMAP_DRIFT` verbatim in a `text` fence (`none` included; if the Phase 0.25 output is no longer in this session, re-run Phase 0.25 and add `(re-checked at Phase 3.5)` below the fence) and the line `roadmap.md was not edited by this brainstorm.`
```

## Plan Review Revisions

Panel: DHH, Kieran, code-simplicity (eng), CTO (devex), CPO (product). Threshold `none`, so no
architecture-strategist/spec-flow escalation (spec-flow already ran in Phase 3).

| Source | Finding | Class | Disposition |
|---|---|---|---|
| DHH P1-3, simplicity, CTO P2-5 | Five-name spawn-variant list duplicates "wherever spawned" (Phase 1.1 and Phase 2 re-run Phase 0.5) | mechanical | Cut; paragraph is "every domain-leader Task prompt, wherever spawned" (also covers technical-ruling spawns, sharp-edges #1). |
| DHH P1-5, simplicity | Phase 3.5 add-ons (receiving leaders, `value lost`) | mechanical | Cut. Section now always written (`none` included) — CPO P2-5. |
| DHH P0-1, simplicity | 15-row in-suite battery is over-built | mechanical | Reduced to M1–M9 (+2 Kieran rows) and 3 in-suite harness rows; H4/H5 by hand. |
| DHH P1-2, CTO P1-4, simplicity, Kieran P1-5 | `\b(update|bump|rewrite|sync)\b` bans ordinary words and misses synonyms | mechanical | Replaced by structure: exactly two numbered steps, and no step names `## Current State`/`last_updated`/count cell/"Done". |
| CTO P0-1, Kieran P0-2 | Product-dir regex fires on two legitimate workshop lines | mechanical | Lookahead limited to the bare directory; must-pass row for `business-validation.md`. |
| CTO P0-2 | A row can pass on a pre-existing violation | mechanical | Each row asserts its tag is absent on the live tree. |
| Kieran P0-1 | "no STALE/MISSING line → none" also matches exit 2 (fails open) | mechanical | "exit 1 with no … line → `none`"; mapping checked rule-by-rule; mutation row added. |
| Kieran P2-7, P2-8; CPO P2-4 | Fix-command clause scope; "stale" is an opinion; leaders need the rule | mechanical | "For any exit: …"; neutral header "roadmap.md and the live GitHub milestones disagree on these rows (the live count wins; open > 0 means not complete …)". |
| CPO P1-1 | #1745 was a feature-row status, which `validate` does not check | mechanical (accuracy) | **Why:** now says `validate` compares phase counts only and leaders confirm a feature row from its issue. The always-on caveat to every prompt is Taste → `decision-challenges.md`. |
| CPO P1-2 | The live phase (Phase 4) carries no frozen counts, so `none` is common | taste | Recorded in `decision-challenges.md`; no change (validate's design). |
| CPO P1-3 | The roadmap-review cron has landed no roadmap change since 2026-07-06 (`git log -- knowledge-base/product/roadmap.md`; `last_reviewed: 2026-07-06`) | taste / follow-up | Recorded in `decision-challenges.md` and the PR body; issue filing BLOCKED by the read-only token. |
| CPO P2-6 | The CPO already reads milestones itself | info | Noted in PR body. |
| DHH P2-6 | Append, don't reword, the 2026-05-15 learning | mechanical | Adopted. |
| DHH P2-9 | Plan ceremony | taste | Recorded; plan kept (gates require the sections). |
| CTO P2-7 | `Closes #ISSUE_PENDING` | info | Coordinator substitutes the number; noted in the decision log. |
| CTO P2-8 | Scan limits (multi-line / variable staging) | mechanical | Stated in the test header. |
| Kieran P2-6 | Phase 3.5 position when no leader sections exist | mechanical | "after the sections above". |
| Kieran P2-9 | ADR amendment covers Context §1 and Decision §2 | mechanical | Adopted. |
| Sharp-edges #5 | Wrong lint/budget commands | mechanical | Fixed in Implementation Phases. |

## Code Review Revisions

Panel (11 seats, report-only, local diff; the branch is not pushed): git-history, pattern-recognition,
architecture, security, data-integrity, agent-native, code-quality, test-design, structural
enumeration (replacing performance-oracle), semgrep receipt, code-simplicity.

Structural-cause roll-up: (A) the text named a fix route for count drift that does not exist (the
roadmap-review cron never touches count cells; ADR-054 only lists it as an exemption) — six seats;
(B) `validate` could report clean or a false `MISSING_ISSUE` per phase when it could not measure
(unreadable roadmap, missing or failing `jq`) — four seats; (C) the test pinned some wording while
missing structural escapes — test-design vs simplicity, resolved by pinning the small, sensitive
lines exactly and keeping only property checks elsewhere.

| Finding | Disposition |
|---|---|
| A: cron/ADR-054 fix-route claim in SKILL.md, ADR amendment, test header | Fixed: "a separate, human-reviewed roadmap PR"; ADR amendment corrected; header rewritten |
| B: false clean / false drift in `validate` | Fixed in `roadmap-reconcile.sh` (readable-file check, reconcile failure -> exit 2; the `jq` preflight was later dropped in fix round 1); 4 new rows in `roadmap-reconcile.test.sh`, mutation-checked RED |
| C: test escapes (prose paragraph, 2nd `none` arm, exemption, decoy heading, `knowledge-base/` sweep, glob) | Fixed: exact text pins (Phase 0.25, drift line, record line), heading uniqueness, edit-verb scan, wider stage scan; failures print the violation list |
| ADR-094 "outside §2's audit" mischaracterised §2; reversal of `c06ca5ee8` (#5753) unrecorded | Fixed in the amendment |
| Compaction can lose `ROADMAP_DRIFT` before Phase 3.5 | Fixed: Phase 3.5 re-runs Phase 0.25 if the value is gone |
| "update the milestone" after reading roadmap.md (Phase 3.6 deferral step, both workshops) | Fixed: names `gh issue edit --milestone`, roadmap.md read-only |
| Legend "open > 0" ignores that `open_issues` counts PRs | Fixed: "any open item, issue or PR" |
| Plan carried a damaged duplicate of old blocks; stale numbers; DC-3 contradicted DC-5 | Fixed |
| Learning annotations in four styles, long duplicated paragraph | Fixed: one-line pointer to the ADR-094 amendment |
| Semgrep `path-join-resolve-traversal` x4 in the test | False positive (developer-set env var, readdir names, read-only) |
| `compound-capture` Step F `git add -A knowledge-base/` could sweep a dirty roadmap.md | Pre-existing, other subsystem; not filed (token read-only); noted in the PR body |
| `validate` reports clean when no Phase row carries counts | Pre-existing; fixed in fix round 1 (exit 2) |
| Workshops compute `ROADMAP_DRIFT` and drop it | Accepted: workshops spawn no leaders and write no brainstorm doc |

Verification pass (one seat + affected gate) found the script's executable bit dropped by fix round 1
(restored) and a too-broad `(read-only)` exemption in the test (narrowed, new row).

Fix round 1 (8 seats on the fix commit): the script still printed the cron as the fix, and
`product-roadmap/SKILL.md` still described exit 2 as fetch-only and named the cron — fixed; `validate`
now also exits 2 on a directory path or a roadmap with no countable Phase row, and the reconcile jq's own
stderr is silenced (TS17b grew to 12 assertions, mutation-checked RED); the redundant `jq` preflight was
dropped; the drift line no longer names a nonexistent "context section"; Phase 3.5 says when and how to re-run; the test
moved to exact text pins plus an edit-verb scan and a cross-file drift-mention check (seats found nine
one-clause escapes in the partial pins); ADR quote and the "no automated job" sentence made exact.

## Files to Edit

- `plugins/soleur/skills/brainstorm/SKILL.md` — the three blocks above.
- `knowledge-base/engineering/architecture/decisions/ADR-094-freshness-last-reviewed-source-fix-and-audit-tripwire.md`
  — append `## Amendment — 2026-11-26 (brainstorm is no longer a roadmap writer)`.
- `knowledge-base/project/learnings/workflow-issues/stale-roadmap-incorrect-domain-assessment-BrainstormSkill-20260410.md`
  — `> **Superseded 2026-11-26:**` blockquote above the Solution recipe and on the Prevention bullet.
- `knowledge-base/project/learnings/2026-07-16-advisory-first-precedent-is-a-claim-to-measure-and-a-coordinate-citation-carries-no-claim.md`
  — "Resolved 2026-11-26" note under item 5.
- `knowledge-base/project/learnings/2026-05-09-brainstorm-skill-heuristics-substring-match-roadmap-skip-cmo-scope.md`
  — superseded note on the gap-2 write narrative; the skip rule stays.
- `knowledge-base/project/learnings/2026-05-15-brainstorm-enumerate-umbrella-child-prs-before-leader-spawn.md`
  — one-line superseded note after the "updates milestone statuses" bullet (append, do not reword).
- `knowledge-base/project/learnings/2026-05-10-content-vendoring-pin-policy-brainstorm.md` — one-line
  superseded note on the proposed `last_updated` early exit (the step it keys on is removed).

- (code review) `plugins/soleur/skills/product-roadmap/scripts/roadmap-reconcile.sh` — `validate` fails
  closed (exit 2) on an unreadable roadmap, a missing `jq`, or a failed reconcile; header corrected.
- (code review) `plugins/soleur/test/roadmap-reconcile.test.sh` — TS17b rows for those exits.
- (code review) `plugins/soleur/skills/brainstorm/references/brainstorm-{brand,validation}-workshop.md`
  — milestone step names `gh issue edit --milestone`; roadmap.md read-only.

## Files to Create

- `plugins/soleur/test/brainstorm-roadmap-report-only.test.ts` — bun skill-content test (Guard 1).

## Implementation Phases

1. **RED.** Write `brainstorm-roadmap-report-only.test.ts`; run it against the unmodified SKILL.md and
   record each failing case.
2. **GREEN.** Apply the three SKILL.md blocks; re-run the test, the existing brainstorm-reading suites,
   and `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`.
3. **Mutation pass.** The in-suite rows (21 after the verification pass) run with the suite; H4 and H5 are run by hand once and recorded.
4. **Docs sweep.** ADR-094 amendment; five learning annotations; re-run the repo-wide grep and confirm
   no non-archive file still describes the brainstorm write as current behaviour.
5. **Lint.** `bash scripts/markdown-lint.sh <edited .md files>` (the repo's pinned runner).

## SpecFlow Findings (Phase 3) and Advisor Consult (Step 4.5)

Point-in-time record. Where a disposition names text later cut or reworded (S3/S11 `value lost`, S7's
variant list, S8 receiving leaders, S12–13 row numbers, S2/S4 mapping wording, A2 row names), the
Proposed Solution and Guard 1 are canonical.

| # | Finding | Disposition |
|---|---|---|
| S1 | Missing roadmap file → `validate` prints `clean`, exit 0 (false clean) | Superseded at code review: `validate` now exits 2 on an unreadable file. Originally: covered: the skip check and the script default resolve the same CWD-relative path, so an absent file skips with `ROADMAP_DRIFT=none`. An absolute `ROADMAP_FILE` was not added (bytes; no divergent-path case exists in Phase 0.25). |
| S2 | Exit 1 with only `EMPTY_MILESTONE` lines leaves `ROADMAP_DRIFT` empty | Fixed: mapping says "`1` with no `STALE_STATUS`/`MISSING_ISSUE` line → `none`" (also raised by the advisor). |
| S3 | Skipped phase leaves `ROADMAP_DRIFT` unset | Fixed: skip arm sets `ROADMAP_DRIFT=none`; Phase 3.5 writes `unverified: value lost` if the value was lost (compaction). |
| S4 | Exit 2/64 collide with `hr-when-a-command-exits-non-zero-or-prints` (agent may retry or stop) | Fixed: "any other code → `unverified: <its stderr line>` …. Never block or retry on it". |
| S5 | No timeout on the network call | Not adopted: `timeout` is absent on stock macOS (plan-sharp-edges portability entry); `gh api` already bounds its HTTP calls. |
| S6 | `<its error line>` is on stderr | Fixed: "stderr line". |
| S7 | Leader prompts are also sent from the Phase 1.1 batch and the Phase 2 re-assessment | Fixed: paragraph targets "every domain-leader Task prompt, wherever spawned" and names both; research agents excluded. |
| S8 | Carry-forward arm / Phase 0.5 skipped → no leader receives the drift | Fixed: Phase 3.5 records the receiving leaders "(or `none`)". |
| S9 | Phase 3.6 reads roadmap.md to pick an issue milestone | Not changed: Phase 3.6's first site runs `gh issue edit --milestone`; the deferred-items site and the two workshop references say "read roadmap.md and update the milestone" without a command (milestone, not file); none edits roadmap.md; a missing milestone fails visibly there. Out of scope. |
| S10 | P2 overstated: `validate` checks counts, not feature-row statuses (old step 3 flipped CLOSED rows to Done) | Reworded P2; row status stays covered by the per-issue `gh issue view` instruction in the Task Prompts. Recorded as an accepted trade-off of the issue's "remove steps 3–5". |
| S11 | Value lost after compaction | Fixed via S3's `value lost` arm. |
| S12–13 | Test gaps (old step 3 alone, mapping arms, subsection bound, harness, floor, in-suite battery, heading edge cases) | Fixed: Guard 1 now runs M1–M15 in-suite, bounds the check at `#### Processing Instructions`, floors on `brainstorm-domain-config.md`, and adds H3–H5. |
| A1 | Advisor: build the self-describing drift block once in Phase 0.25 | Adopted (legend lives in the exit-1 arm). |
| A2 | Advisor: assert the write is gone, not only that strings exist | Adopted (M4/M5 prose-edit rows; report-only sentence assertion). |

## Non-Goals

- Triggering the roadmap-review cron from brainstorm. Report-only is the ask, and that cron does not
  update the count cells anyway (DC-5).
- Changing `plan` Phase 2.5 or `product-roadmap` leader prompts (they do not run Phase 0.25).
- Detecting feature-row status drift (a CLOSED issue still listed "Not started"). `validate` never
  checked it; old step 3 did it by hand-editing the roadmap, which the issue removes (S10).
- A `timeout` wrapper on `validate` (S5) and an absolute `ROADMAP_FILE` (S1).
- Giving the `## Current State` count cells an automated owner (no cron runs `validate`; DC-5), and the
  `last_updated`-only rule for the other automated roadmap writers (DC-6).
- The pipeline path: `soleur:one-shot` / `go --headless` skip brainstorm, so plan Phase 2.5 spawns
  leaders with no drift check. Not a regression of this change (DC-7).
- `ROADMAP_DRIFT=skipped` for a repo with no roadmap: an absent roadmap gives leaders nothing stale to
  read, so `none` is accurate for them.

## Open Code-Review Overlap

Unchecked — `gh issue list --label code-review` returned HTTP 401 (read-only sandbox token). BLOCKED
(token read-only): code-review overlap query.

## User-Brand Impact

**If this lands broken, the user experiences:** a brainstorm whose domain leaders still reason from a
stale roadmap row (the #1745 failure), or a brainstorm PR that still carries an unreviewed roadmap edit.

**If this leaks, the user's workflow is exposed via:** no data path — the change is skill prose; the
only data handled is public milestone counts already read by the existing step.

**Brand-survival threshold:** none

- threshold: none, reason: skill-prose change with no credential, data, auth or payment surface; the
  diff touches no path matching preflight Check 6's sensitive-path regex.

## Observability

Plan Phase 2.9 did not trigger (no file under `apps/*/server/`, `apps/*/src/`, `apps/*/infra/` or
`plugins/*/scripts/`), but deepen-plan Phase 4.7 does (`SKILL.md` under `plugins/*/skills/` and a `.ts`
test), so the block is declared. The changed code is skill prose that runs inside a user's local Claude
Code session (observability layer 7: plugin code on a self-hosted CLI); it emits no telemetry by design,
and its observable outputs are the brainstorm document and the CI test.

```yaml
liveness_signal:
  what: brainstorm-roadmap-report-only.test.ts passes in the bun leg of scripts/test-all.sh
  cadence: every PR push and every push to main
  alert_target: the failing PR check / main CI run
  configured_in: scripts/test-all.sh (run_suite "plugins/soleur" bun test plugins/soleur/)
error_reporting:
  destination: GitHub Actions job log for the bun leg; the PR check status
  fail_loud: true
failure_modes:
  - mode: SKILL.md regresses to an edit/commit instruction or drops the drift threading
    detection: violations() in brainstorm-roadmap-report-only.test.ts — layer 6 (workflow-run log of the CI bun leg)
    alert_route: red PR check blocks merge
  - mode: validate cannot reach GitHub (gh auth, network) during a brainstorm
    detection: ROADMAP_DRIFT = unverified, read in-session from validate's stderr and written into the brainstorm doc's ## Roadmap Drift section — layer 7 (cli-stdout-artifact) locally; on the hosted Concierge surface (plugin tree vendored into the agent image) the same doc section is the signal, committed with the brainstorm
    alert_route: the brainstorm document reviewed in its PR; leaders are told statuses are unconfirmed
  - mode: an agent ignores the report-only instruction and stages roadmap.md anyway
    detection: roadmap.md appears in the brainstorm PR's file list — layer 6 (PR checks and the soleur:review diff read; no server-side telemetry exists for skill prose)
    alert_route: soleur:review on the brainstorm PR
logs:
  where: GitHub Actions logs (CI); brainstorm documents under knowledge-base/project/brainstorms/
  retention: GitHub Actions default retention; brainstorm documents are committed (git history)
discoverability_test:
  command: grep -c "never edits, stages or commits" plugins/soleur/skills/brainstorm/SKILL.md
  expected_output: "1"
```

## Guard Contract

### Guard 1 — brainstorm roadmap report-only content test

**Property.** No brainstorm skill file stages, commits or instructs an edit of `roadmap.md` (or
sweeps `knowledge-base/`); Phase 0.25, the Phase 0.5 drift line and the Phase 3.5 record line equal the
shipped text exactly; the drift line is the only leader-facing mention of the drift outside Phases 0.25
and 3.5. (Final shape after code review and one fix round: earlier partial pins let one-clause escapes
through.)

**Assembly.** The brainstorm skill directory: `SKILL.md` plus every `references/*.md`, globbed at run
time, with a floor requiring `SKILL.md` and `references/brainstorm-domain-config.md`. The suite's core
is a pure `violations(files)`; the live tree must yield none. Exact text lives in the test as
`PHASE_025`, `DRIFT_LINE` and `DOC_LINE`.

**Mutation matrix** (in-suite; each row asserts its tag is ABSENT on the live tree and PRESENT on the
mutated copy; a row whose anchor no longer matches throws). The canonical list is the `rows` array in
`plugins/soleur/test/brainstorm-roadmap-report-only.test.ts` (21 rows).
QA dry run (one subagent executing the prose on this repo) then fixed: drift appended as its own paragraph
(`{desc}` appears twice per prompt and the step-4 refresh prompts have none), `unverified` takes the last
stderr line or `exit N`, drift lines one per line, the record section's placement, and where `<phase>`
titles come from.

| # | Mutation | Expected tag |
|---|---|---|
| M1 | Restore old step 5 (`git add knowledge-base/product/roadmap.md && git commit …`) | `stage-commit SKILL.md` |
| M2 | A reference file stages `knowledge-base/product/`, or sweeps `knowledge-base/` | `stage-commit references/…` |
| M3 | A `do NOT` elsewhere on a staging line | `stage-commit SKILL.md` |
| M4 | An edit step, a qualified report-only clause, an inverted topic rule, a second clean arm, an edit clause in the Why line | `p025-changed` |
| M5 | Rename or duplicate `### Phase 0.25:` | `p025-missing` / `p025-duplicate` |
| M6 | A new phase that edits the roadmap, or a `(read-only)` line that also edits it | `roadmap-edit SKILL.md` |
| M7 | Drift line moved to Phase 3.6, given an exemption, or contradicted elsewhere in Phase 0.5 or in the shared domain config | `p05-drift` |
| M8 | Record line changed or removed | `p35-section` |
| M9 | Drop `references/brainstorm-domain-config.md` from the scanned set | `scan-floor` |

**Harness rows.**

- H2 (must-PASS, in suite): staging `knowledge-base/product/business-validation.md` and
  `knowledge-base/product/design/brand/x/` (the workshops' real lines) plus a negated
  `do NOT use git add -A knowledge-base/` on the same line → no violations.
- H3 (in suite): section bounds — Phase 0.25 stops before the second `### Phase 0.4` (Linear); the
  fenced `### [Domain Name]` line does not end Phase 3.5; Phase 3.5 stops before 3.55.
- H4 (by hand, once): make `section()` return the whole file → M7 must turn green (proves the bound is
  load-bearing); record in the PR.
- H5 (by hand, once): run the suite with `BRAINSTORM_SKILL_DIR` at the `origin/main` copy → RED with
  `stage-commit SKILL.md`, `p025-edit`, `p025-skip-none`, `p025-report-only`, `p025-mapping`,
  `p05-drift`, `p35-section` (measured on the draft).

**Anchor.** Live SKILL.md text, not a stored hash; weakening needs a same-diff edit of the test file.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-094 (no new ordinal): Context item 1 and Decision §2 name `brainstorm/SKILL.md` as an
automated `last_updated` writer. Append an amendment stating brainstorm Phase 0.25 is report-only as of
this change; §2's other named writer (`cron-campaign-calendar.ts` STEP 3) is unaffected; §2's re-grep
missed two automated `roadmap.md` writers (`cron-roadmap-review.ts`, `cron-growth-audit.ts`), which the
amendment records; their date-field rule is a follow-up (DC-6).

### C4 views

No C4 impact. Read `spec.c4`, `views.c4` and the relevant parts of `model.c4` (the plugin component
block and the L3 relationship list). The brainstorm component's edges (`brainstorm -> cto|cmo|cpo
"Phase 0.5 assessment"`, `brainstorm -> kb "Writes brainstorms"`) stay accurate; no edge ever modeled a
brainstorm→roadmap write, and the milestone read via `gh api` predates this change. No new external
actor, external system, data store or access relationship. `plugins/soleur/test/c4-count-parity.test.sh`
run at plan time: `ALL TESTS PASSED`.

### Sequencing

Single slice; the amendment ships in this PR.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal skill-prose/tooling change (no UI surface, no
`Files to Create/Edit` path matches the UI-surface term list).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Make Phase 0.25 report-only. Keep step 2 (`roadmap-reconcile.sh validate`); remove steps 3–5." [issue] | Proposed Solution block 1 | mapped |
| 2 | "Pass any `STALE_STATUS` / `MISSING_ISSUE` verdicts into the domain leaders' prompts" [issue] | Proposed Solution block 2 | mapped |
| 3 | "Note the drift in the brainstorm document." [issue] | Proposed Solution block 3 | mapped |
| 4 | "any test, learning or reference describing the old write is updated." [issue] | Files to Edit (ADR-094, five learnings) | mapped |
| 5 | "Add or update a deterministic test that fails on the old SKILL.md text and passes on the new" [brief] | Files to Create (bun test) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 0.25 rewrite | "remove steps 3–5" | asked |
| Old step 1 removal | — | inferred — justification: step 1 only fed the removed `last_updated` write |
| Phase 0.5 drift paragraph | "Pass any `STALE_STATUS` / `MISSING_ISSUE` verdicts into the domain leaders' prompts" | asked |
| Phase 3.5 `## Roadmap Drift` | "Note the drift in the brainstorm document" | asked |
| ADR-094 amendment | "any test, learning or reference describing the old write is updated" | asked |
| Learning annotations | "any test, learning or reference describing the old write is updated" | asked |
| Bun test | "Add or update a deterministic test" | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur/skills/brainstorm`, `plugins/soleur/test`, `knowledge-base/`
- Planned files: 8 | Estimated changed lines: ~200
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- AC1 — No brainstorm skill file has a `git add`/`git commit` line naming `roadmap.md` or sweeping
  `knowledge-base/`, nor an instruction to edit `roadmap.md`; Phase 0.25 equals the pinned text, which
  has two numbered steps and states it never edits, stages or commits `roadmap.md`.
- AC2 — Phase 0.25 runs `bash "${CLAUDE_PLUGIN_ROOT}/skills/product-roadmap/scripts/roadmap-reconcile.sh" validate`
  and maps exits onto `ROADMAP_DRIFT` (exit 0, or exit 1 with no STALE/MISSING line → `none`; exit 1
  otherwise → header + only the STALE/MISSING lines; other exits → `unverified`; never block or retry; never
  act on the printed `To fix:` line); the skip arm sets `none`.
- AC3 — Phase 0.5 `#### Processing Instructions` say to append `ROADMAP_DRIFT` verbatim, as its own
  paragraph, to every domain-leader Task prompt, wherever spawned.
- AC4 — Phase 3.5 always adds a `## Roadmap Drift` section with `ROADMAP_DRIFT` verbatim (`none`
  included; re-run Phase 0.25 if the value is no longer available) and the not-edited line.
- AC5 — `bun test plugins/soleur/test/brainstorm-roadmap-report-only.test.ts` passes on the branch (all
  in-suite rows), and fails with `BRAINSTORM_SKILL_DIR` set to an `origin/main` copy (H5).
- AC6 — `wc -c plugins/soleur/skills/brainstorm/SKILL.md` ≤ 141000 and the body-budget lint passes.
- AC7 — ADR-094 carries the amendment; the five learnings carry their notes; a repo-wide grep (excluding
  `**/archive/**` and this plan) finds no text presenting the brainstorm roadmap write as current.
- AC8 — Existing brainstorm-reading suites still pass (`wireframe-feedback-pause`, `mandatory-wireframes-hardening`,
  `pencil-headless-prose`, `workflow-fidelity`, `lane-frontmatter`, `spec-kit-intake`,
  `cto-interface-selector`, `roadmap-reconcile`).

## Test Scenarios

See Guard 1 and `## Code Review Revisions`: the live check and the in-suite rows run with the suite; H4 and H5 are one-off runs recorded in
the PR body.

## Dependencies & Risks

- Body budget: 141000 B ceiling; the shipped SKILL.md is 140980 B.
- The drift block is prose the orchestrating model follows; no runtime enforces it. The test pins the
  instruction's presence and placement, not the model's behaviour.
- Read-only token: push, PR, issue filing and overlap checks are expected to fail (recorded in the
  decision log).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not stage `knowledge-base/product/roadmap.md` while testing Phase 0.25 by hand; it fails
  markdownlint on main.

## References

- Issue text: coordinator scratchpad `issues/1.md` (to be filed; `Closes #ISSUE_PENDING (item 1)`).
- #1745 (origin incident), ADR-054, ADR-094, `roadmap-reconcile.sh` header.
