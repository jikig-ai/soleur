---
title: "docs: capture the keyward slice A learning (shared-dev migration red, vacuity-floor slicer shape, Inngest self-gate red correlated with a missed heartbeat)"
type: docs
date: 2026-12-08
slug: docs-keyward-slice-a-learning
branch: feat-one-shot-keyward-slice-a-learning
issue: 13620
closes: none
priority: p3
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# docs: capture the keyward slice A learning

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-08
**Sections enhanced:** 5 (Research Insights, Phase 1, Acceptance Criteria, Sharp Edges, tasks.md)
**Agents used:** `soleur:engineering:research:learnings-researcher` (overlap sweep), plus the
plan-time CTO ruling and the 3-agent plan-review panel. Context7 `/websites/betterstack_uptime` was
used for heartbeat semantics.

Gates: 4.6 passed (threshold `none`, no sensitive path); 4.12 passed (one unfenced Scope Check, three
subsections, no unmapped rows). 4.7, 4.9, 4.10, 4.11 and 4.13 were skipped (pure-docs; no UI, store,
guard or new task). 4.8 passed (no PAT-shaped tokens). Both cited rule IDs are active in `AGENTS.md`.

### Key Improvements

1. **Lesson 1 points at the existing mechanism instead of inventing one.**
   `plugins/soleur/scripts/check-red-on-main.sh` (`ship` Phase 7, `red-on-main-quarantine.md`)
   already does "check main's own run". The 2026-12-03 learning adds the caveat that red-on-main is
   a job verdict, so the failing assertion must be compared. Here it matched exactly: the same test
   and the same `expected false to be true` on main's run 47881391382 and PR #13622's run
   47886109595.
2. **Lesson 2 is a recurrence.** The 2026-10-06 prefixed-assignment learning, item 3, already states
   the contiguous-assignment rule. The new learning adds only the conditions that learning lacks
   (standalone same-indent `fi`, no one-line `if`, no `;`/`$(`, no comment or blank line between) and
   links it as primary.
3. **The lesson 3 timing inference is backed by vendor docs.** Better Stack's API docs say a
   heartbeat "opens an incident when your cron job or service doesn't request its URL within the
   specified period plus grace seconds". With 60 + 30, the last ping was no later than about
   06:29:06Z: after the deploy job started (06:28:59Z) but before its first call to one of our hosts (Pre-rerun
   lock probe, 06:29:18Z, to the web host). (Corrected at review: 06:29:18Z was a step start, not the job start.)

### New Considerations Discovered

- ADR-061 (`ADR-061-per-ref-behavioural-schema-gate-over-shared-dev.md`) states the per-ref goal
  that "`main` and unrelated PRs stay green despite the leave-behind on shared dev". Its per-ref
  scoping is implemented for the named gates (WORM preflight, ledger classifier), not for the
  tenant-integration suite's own assertions. The learning names that gap as an observation only. It
  does not prescribe or claim a new check (docs-only), and ADR-061 already lists "Ephemeral
  throwaway DB per CI run" as a considered alternative.
- More cross-links found: `2026-05-21-dev-supabase-drift-from-unmerged-feature-branch-migrations.md`
  (same class; its dev-revert procedure is #13695's resolution option 2) and
  `2026-12-03-a-red-on-main-job-is-not-a-pre-existing-assertion.md`.
  `2026-11-29-an-unmerged-migration-is-frozen-once-the-dev-lane-applied-it.md` is a partial overlap
  and optional.
- The AC commands were dry-run on a synthetic fixture (a good file and a bad file in the
  scratchpad). The fence check, the line-number grep and the link resolver each pass the good
  fixture and flag the bad one.

## Overview

Docs-only change. Write ONE learning file under `knowledge-base/project/learnings/` (through
`soleur:compound`) recording three lessons from shipping keyward slice A (epic #13620, PR #13622,
merge commit `64860a3213`, merged 2026-12-08T06:15:01Z). Each lesson is about a red signal during
slice A's path to production whose cause sat outside the PR's own code path, and about where to
look first:

1. **Shared dev Supabase carried an unmerged PR's migration.** PR #13692 (credential-broker
   PR-3a, a draft at the time) had `198_approval_request_vend_surfaces.sql` applied to the shared
   dev project. That migration moved the 10-minute notification window from `created_at` to
   `notify_sent_at`, and `approval-request.tenant-isolation.test.ts` on `main` still forged only
   `created_at`. The required `tenant-integration` check went red on main and on every PR based on
   it (#13695). Lesson: when tenant-integration is red on PRs that have nothing to do with each
   other, read main's OWN tenant-integration run first.
2. **The guard-vacuity-floor slicer accepts one floor shape.** Promotion through `PROMOTED_FILES`
   needs the threshold bound on the line(s) directly above a multi-line `if`, closed by a `fi` on
   its own line at the `if`'s indentation. `build_mutant()` walks back over adjacent simple
   assignments only, and forward to a standalone `fi`. A one-line `if …; then …; fi` is not
   sliced.
3. **The release self-gate failure correlated with a missed `inngest_prd` heartbeat.** Web Platform
   Release run 48001098569 attempt 1 failed with `reason=inngest_link_selfgate_failed`,
   `inngest_link_selfgate_phase: "request"`, inside the window of Better Stack incident
   `soleur-inngest-server-prd` "Missed heartbeat" (#13711, opened 06:30:35Z, auto-closed 06:46:43Z).
   Attempt 2 of the same run on the same SHA passed at 06:57Z.

Ship as a docs PR. Context only, not work targets: #13670 (Act 1, waiting for the operator's typed
go) and #13712 (keyward key release health incident, keeps paging until then). Neither is closed,
commented on, or edited by this work.

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (verified 2026-12-08) | Plan response |
|---|---|---|
| "the draft credential-broker PR carrying migration 198 … closed" | PR #13692 was a draft when it reddened main; it has since **MERGED** (2026-12-07T21:53:49Z, merge `4957c52df4`), and that merge closed #13695 (`closedByPullRequestsReferences: [13692]`, resolution option 1 of the issue). | Learning says "draft at the time, merged 2026-12-07T21:53Z, which cleared it". Do not call it "closed unmerged". |
| "the slicer only walks adjacent assignments" | Confirmed, with two more conditions the brief does not state: an assignment line is carried only when it matches `^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=[^;]*$` (no `;`) and holds no `$(` command substitution (`$((` arithmetic is allowed). A comment line between the bound and the `if` stops the walk. | Learning states every condition (six disqualifiers, see Sharp Edges), citing `build_mutant()` in `scripts/guard-vacuity-floor.test.sh`. |
| "needs `fi` on its own line" | Confirmed: the end search is `awk … -v ind="^${indent}fi[[:space:]]*$"`, the first line at or after the `if` that is a bare `fi` at the **same indentation** as the `if`. | Learning adds the same-indentation condition. |
| "a one-line `if …; then …; fi` is not recognised" | Confirmed by the in-file history note (search ``which build_mutant cannot slice (it needs a standalone `fi`)``): such a floor scored CONSTRUCTION until split across lines. | Learning states only the measured CONSTRUCTION outcome (plan-review: no unobserved behaviour in a learning). Two more disqualifiers follow from the same regex: a blank line, and a prefixed assignment (`local X=…`). |
| Lesson 3 as the brief framed it (an exoneration; superseded at review by D1 and D2) | Evidence: same SHA failed then passed; the heartbeat from a timer on our own Inngest host (60 s period, 30 s grace) last pinged no later than about 06:29:06 (inferred from the 60 + 30 s rule, not measured), at least about 93 s before the gate failure; Better Stack declared it missed 4 s before the failure, and it recovered 11 min before the passing re-run; slice A touched no `ci-deploy.sh`, stunnel or Inngest-host file. Not established: what made the beat stop. | Wording per the CTO ruling in `decision-challenges.md` (Item A as amended at review by D1–D3). |

## Research Insights

**Premise Validation (Phase 0.6).**

- #13620 OPEN (epic). PR #13622 MERGED 2026-12-08T06:15:01Z; `64860a3213` is `origin/main` HEAD and
  this branch's base (`HEAD~1 == origin/main`).
- #13692 MERGED (see Reconciliation). #13695 CLOSED 2026-12-07T21:53:51Z by #13692.
- #13711 CLOSED 2026-12-08T06:46:43Z (auto-resolved by `scripts/betterstack-incident-mirror.sh`).
- #13670, #13712 OPEN: context only.
- Collision pre-check (`collision-precheck.sh` on 13620, 13695, 13711): `prs=none`; one foreign
  process, `test-all.sh` pid 1575242 in worktree `feat-one-shot-13134-remove-v0415-shim`. Unrelated
  work (a test run in another worktree), not a duplicate of this learning.
- This branch already has a WIP draft PR, #13720 (`feat-one-shot-keyward-slice-a-learning`). Ship
  reuses it and does not open a second one.

**Evidence, lesson 1 (tenant-integration).**

- Main push `73590392b4` (docs-only), Tenant integration run 47881391382: failure. Its log, from
  `apps/web-platform/scripts/dev-ledger-parity.sh` `classify-missing`, prints
  `ledger-classify: in-flight=11 stale=0 merged=0 orphan=0 …` and the warning row
  `198_approval_request_vend_surfaces.sql (in-flight: unmerged on live branch feat-credential-broker-pr3-11637 via exact name — merging clears it; deleting the branch unmerged turns main red)`.
  So main's own run already named the owning branch. The failing test's subject
  (`approval-request`) matches the in-flight migration's name (`198_approval_request_…`), which
  picks it out of the 11 in-flight rows.
- Failure: `approval-request.tenant-isolation.test.ts > migration 180 behaviour … only the first new request in 10 minutes has notify=true`, `expected false to be true`.
- The ledger gate works as designed. ADR-061's per-ref ownership classes an owned unmerged row as an
  `in-flight` warning, not a block. A behaviour test that asserts live RPC semantics has no such
  ownership tolerance. That is why an owned, warned-about migration could still turn the required
  check red.
- Prior learnings on the same class (cross-link, do not restate):
  `knowledge-base/project/learnings/workflow-patterns/2026-07-03-dev-apply-during-work-broke-shared-tenant-integration-and-sibling-collision.md`
  (a behaviour-changing migration applied to shared dev before merge reds other PRs; this time the
  migration arrived through the owning PR's own CI apply under `ALLOW_UNMERGED_DEV_APPLY=1`, a path
  its /work-time Prevention does not cover), and
  `knowledge-base/project/learnings/2026-09-23-a-blocking-gate-over-shared-dev-must-say-who-owns-each-row.md`
  (the per-ref ownership classifier that printed the owner here).

**Evidence, lesson 2 (slicer).**

- `scripts/guard-vacuity-floor.test.sh`, function `build_mutant()` (content anchor:
  `build_mutant() { # <suite> <floor-lineno> <out>`) and its header comment
  `The slice is widened BACKWARD over contiguous simple assignments`.
- Slice A's promotion block in the same file, anchor
  `` `apps/keyward/bin/keyward-custody-audit.test.sh` and `apps/keyward/infra/main.test.sh` added by #13620 ``,
  records both floors as `-lt` over `$pass` with the bound "on the line directly above its multi-line `if`".
- In-suite notes that carry the rule: `apps/keyward/bin/keyward-custody-audit.test.sh` (anchor
  ``# The bound sits directly above a multi-line `if` ``, `EXPECTED=60`) and
  `apps/keyward/infra/main.test.sh` (anchor ``# The bound sits directly above its `if`, as one assignment``,
  `EXPECTED_OK=$(( ${GUARD3_ONLY:-0} == 1 ? 65 : 67 ))`: arithmetic `$((`, so it is carried).
- Precedent of the same shape failure: the history note ``which build_mutant cannot slice (it needs a standalone `fi`)``
  in `scripts/guard-vacuity-floor.test.sh`. Related learnings:
  `knowledge-base/project/learnings/2026-10-06-a-line-anchored-extractor-cannot-see-a-prefixed-assignment.md`
  (item 3 covers the same slicer from the prefixed-assignment side) and
  `knowledge-base/project/learnings/test-failures/2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard-and-a-fix-pass-must-be-audited-in-every-run.md`.
  `.claude/hooks/README.md` already tells authors to add a `PROMOTED_FILES` entry. It does not
  state the shape.

**Evidence, lesson 3 (self-gate).**

- Run 48001098569 (Web Platform Release, head `64860a3213`). Attempt 1: deploy job failed;
  `##[error]ci-deploy.sh exited 1 (reason=inngest_link_selfgate_failed, tag=v0.425.0)` at
  06:30:39Z; state dump `"inngest_link_selfgate_phase": "request"`. Attempt 2 started 06:57:35Z:
  success.
- Emitter: `apps/web-platform/infra/ci-deploy.sh`, anchor
  `INNGEST_LINK_REASON=inngest_link_selfgate_failed; return 1;` (the `_inngest_link_selfgate` call
  site) and the `INNGEST_LINK_SELFGATE_PHASE=""` declaration comment (closed-enum
  `inngest_link_selfgate_phase` key). The run-log line is printed by
  `.github/workflows/web-platform-release.yml`, anchor
  `echo "::error::ci-deploy.sh exited $EXIT_CODE (reason=$REASON, tag=$TAG)"`.
- Heartbeat: `apps/web-platform/infra/inngest.tf` `resource "betteruptime_heartbeat" "inngest_prd"`
  (`name = "soleur-inngest-server-prd"`, `period = 60`, `grace = 30`). Incident 1064631366 started
  06:30:35.97Z, mirrored as #13711 by `scheduled-betterstack-incident-mirror`, auto-closed 06:46:43Z.
- Runbook already covers decoding:
  `knowledge-base/engineering/operations/runbooks/inngest-server.md` §"Reading `selfgate_failed`"
  (the `phase=request` row: "TLS completed and verified, no HTTP response came back"; "Do not re-flip
  on `phase=request` alone") and the paragraph starting "**While the flag is on, a broken gate blocks
  ordinary releases.**" (host replace / stunnel restart / short network blip refuses the deploy and
  the old container keeps serving). The learning links to these sections and does not copy them.
- Related learning: `knowledge-base/project/learnings/2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md`
  (same refusal class on 2026-12-04, during a host replace).

**Sibling learning for the same PR:** `knowledge-base/project/learnings/2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md`
(review fix rounds). It does not cover any of the three topics. Cross-link it.

**Learning format.** `plugins/soleur/skills/compound-capture/schema.yaml` /
`references/yaml-schema.md`. Recent root-level learnings use the
`title/date/category/module/tags/issues/pr` frontmatter, as in the 2026-12-07 sibling.
`scripts/lint-diagnosis-claims.sh` scans only
`.github/workflows`, `.github/actions`, `scripts`, `apps/web-platform/infra` (its `DIRS` list).
Exoneration wording in a learning is out of its scope, but the wording still follows the CTO ruling.

**Property List (Phase 0.6b).**

- P1: an agent facing a red `tenant-integration` on an unrelated PR finds a three-step diagnosis
  order: main's own run, then its in-flight ledger rows, then the test subject matched to a
  migration name.
- P2: an agent promoting a floor into `guard-vacuity-floor` knows the exact shape `build_mutant()`
  slices before CI scores it CONSTRUCTION.
- P3: an agent seeing `inngest_link_selfgate_failed phase=request` checks for an open
  `soleur-inngest-server-prd` incident first. If there is one, it waits for the incident to clear,
  re-runs once, and does not debug the PR.
- P4: no source, workflow, `AGENTS.md`, or runbook file changes (brief: "Docs-only").

**Cut List (Phase 0.6b).**

- New AGENTS.md rule → P1/P3 → cut. The brief forbids AGENTS.md edits, and a learning is the
  requested vehicle.
- Runbook amendment for lesson 3 → P3 → cut. The runbook already covers the decode. The learning
  links to it.
- Comment or doc edit in `scripts/guard-vacuity-floor.test.sh` stating the shape → P2 → cut. The
  in-file comments and per-suite notes already state it. The learning is the discoverable summary,
  and the brief forbids source edits.
- Separate learning per lesson → cut. The brief asks for ONE file.

**Value-proposition measurement (0.6c):** not applicable. No cost or performance saving is claimed.

## Files to Create

- `knowledge-base/project/learnings/2026-12-08-<slug>.md`. One learning, written by
  `soleur:compound`. Default location is the root of `learnings/`, date-prefixed, matching the
  2026-12-07 keyward sibling. `soleur:compound` picks the final slug and category. Suggested slug:
  `keyward-slice-a-three-reds-whose-cause-was-not-the-diff` (renamed at review to `keyward-slice-a-three-reds-to-diagnose-outside-the-diff-first`, because lesson 3's cause is not established).
- `knowledge-base/project/specs/feat-one-shot-keyward-slice-a-learning/tasks.md` (plan artifact).
- `knowledge-base/project/specs/feat-one-shot-keyward-slice-a-learning/decision-challenges.md` (decision table).

## Files to Edit

None. No source, workflow, `AGENTS.md`, runbook, or existing-learning edits. Existing learnings are
cross-linked from the new file only. They are not back-linked, because editing them is outside the
brief.

## Open Code-Review Overlap

None. Checked the open `code-review` issues for `knowledge-base/project/learnings/2026-12-08`,
`scripts/guard-vacuity-floor.test.sh` and the 2026-07-03 learning path: no matches.

## Implementation Phases

### Phase 1: Write the learning via `soleur:compound`

Run `soleur:compound` with the three lessons and the evidence above. The file must contain:

- **Frontmatter:** `title`, `date: 2026-12-08`, `category`, `module: keyward, tenant-integration, guard-vacuity-floor, ci-deploy`,
  `tags` (lowercase-hyphenated, e.g. `keyward, tenant-integration, dev-supabase, migration-drift, guard-vacuity-floor, build-mutant, inngest-link, selfgate, betterstack-heartbeat`),
  `issues: ["#13620", "#13695", "#13711", "#13692"]`, `pr: 13622`. Also add any fields the compound
  schema requires.
- **Problem / Solution / Key Insight / Prevention** per lesson. Use content anchors for every code
  citation, never line numbers (`cq-cite-content-anchor-not-line-number`).
- **Lesson 1:** the three-step diagnosis order (P1) with the run IDs and the in-flight warning line.
  - Step 1 is the existing red-on-main probe (`plugins/soleur/scripts/check-red-on-main.sh`, used by
    `soleur:ship` Phase 7 via `plugins/soleur/skills/ship/references/red-on-main-quarantine.md`).
    Name it rather than describing a manual hunt.
  - Add the 2026-12-03 caveat: "red on main" is a job verdict, so compare the failing assertion. Here
    main's run 47881391382 and PR #13622's run 47886109595 failed on the same test and the same
    `expected false to be true` line.
  - Add one sentence on why ADR-061's per-ref scoping (it keeps "`main` and unrelated PRs … green
    despite the leave-behind on shared dev" for the named gates) does not reach the suite's own
    assertions against live RPC semantics.
  - Add a "recurrence of" link to the 2026-07-03 learning, and links to 2026-05-21 (same class; its
    dev-revert procedure was resolution option 2 in #13695) and 2026-12-03.
- **Lesson 2:** frame it as a recurrence. The 2026-10-06 prefixed-assignment learning, item 3,
  already says "The floor operands must sit on contiguous assignment lines directly above the `if`".
  Add what that learning does not cover: a standalone `fi` at the `if`'s indentation, no one-line
  `if`, no `;`, no `$(`, no comment or blank line between. Give the accepted shape as a short fenced
  bash example. Cite `build_mutant()` and link the 2026-10-06 learning.
- **Lesson 3:** the timeline (last heartbeat ping no later than about 06:29:06, from Better Stack's
  documented rule that a heartbeat "opens an incident when your cron job or service doesn't request
  its URL within the specified period plus grace seconds", here 60 + 30;
  06:28:59 deploy job start; 06:29:18 first host call (lock probe); 06:30:35 incident open; 06:30:39 gate
  fail; 06:46:43 #13711 close; 06:57:35 re-run pass). Use the CTO-ruled wording (decision-challenges
  Item A as amended by D1–D3): the failure is correlated with a missed `inngest_prd` heartbeat from
  our own host's timer; the same-SHA re-run passed, so the failure did not reproduce on the same
  code; what made the beat stop is not established. Add the rule:
  re-run the newest refused release once, same SHA, after the Better Stack incident on the
  `soleur-inngest-server-prd` heartbeat closes (the mirror issue lags; amended at review); if the re-run fails too, waiting
  did not clear it, so follow the runbook; never apply this to an `inngest_link` flag flip. Link the runbook
  sections.
- **Lesson 1 wording (decision-challenges Item B):** the per-ref classifier "detected it as a
  warning on main's run but does not block by design". The fix was the owning PR merging, not a
  change on the affected branch. Do not describe any new check as in force.
- **Context-only note:** #13670 and #13712 stay open and untouched.
- **Session Errors:** whatever `soleur:compound` collects, which may be none.

### Phase 2: Verify

Run the Acceptance Criteria commands. Run `npx markdownlint-cli2` on the new file, or the repo's
lefthook markdown lint.

### Phase 3: Ship

`soleur:ship` as a docs PR on the existing draft PR #13720. The PR body cites #13620 with `Ref`, not
`Closes`, because the epic stays open. It does not reference #13670 or #13712 with closing keywords.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing. The deliverable is an
  internal knowledge-base markdown file. The worst case is a misleading diagnosis note that sends a
  future agent down the wrong path during a red-CI or failed-deploy episode. That would slow internal
  shipping and would not reach a founder's workflow or data.
- **If this leaks, the user's data / workflow / money is exposed via:** no exposure vector. The file
  quotes public run IDs, issue numbers, a branch name and a Better Stack incident ID. It contains no
  secrets, tokens, hostnames beyond what the public runbook already names, and no user data.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** docs-only and internal. It touches no sensitive path
  (no schema, auth, API, infra or workflow file), so no user-impacting failure mode exists.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is an internal engineering knowledge-base change with
no product, marketing, legal, finance, operations, sales or support surface.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "capture ONE learning file under knowledge-base/project/learnings/ (via soleur:compound)" | Files to Create (learning) / Phase 1 | mapped |
| 2 | "(1) The dev Supabase project carried a DRAFT PR's migration 198 … diagnose via main's OWN tenant-integration run first" | Phase 1 Lesson 1 / AC2 | mapped |
| 3 | "(2) guard-vacuity-floor promotion needs the floor variable bound DIRECTLY above a MULTI-LINE `if` … (a one-line `if …; then …; fi` is not recognised)" | Phase 1 Lesson 2 / AC3 | mapped |
| 4 | "(3) The release self-gate failed with `inngest_link_selfgate_failed phase=request` … one deploy re-run cleared it" | Phase 1 Lesson 3 / AC4 | mapped |
| 5 | "Then ship it as a docs PR (no code changes)." | Phase 3 / AC1 | mapped |
| 6 | "do not close or comment-close: Act 1 (#13670) … (#13712)" | AC9 | mapped |
| 7 | "cite its actual file + content anchor (not line numbers)" | Research Insights lesson 2 / AC3, AC5 | mapped |
| 8 | "locate where `inngest_link_selfgate_failed` is emitted" | Research Insights lesson 3 / AC4 | mapped |
| 9 | "Check for existing learnings … cross-link rather than duplicate." | Research Insights cross-links / AC2, AC6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Learning file | "capture ONE learning file" | asked |
| Cross-links to 2026-05-21, 2026-07-03, 2026-09-23, 2026-10-06, 2026-12-03, 2026-12-04, 2026-12-07 learnings | "cross-link rather than duplicate" | asked |
| Runbook section links (inngest-server.md) | "cross-link rather than duplicate" | asked |
| `decision-challenges.md` | "Persist every decision as a row of the `\| Item \| Class \| Ruling \|` table" | asked |
| Reuse draft PR #13720 | "ship it as a docs PR" | inferred — justification: #13720 is this branch's existing WIP draft PR. A second PR for the same branch is not possible. |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base/project/`
- Planned files: 3 (learning, tasks.md, decision-challenges.md) + this plan | Estimated changed lines: ~250
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

`F` is the new learning's path:
`F=$(git diff --name-only --diff-filter=A origin/main...HEAD -- knowledge-base/project/learnings/)`.

- [x] **AC1, exactly one new learning, docs-only diff, no edits to existing learnings.**
  `git diff --name-only origin/main...HEAD | grep -vE '^knowledge-base/project/(learnings|plans|specs)/'`
  prints nothing.
  `git diff --name-only --diff-filter=A origin/main...HEAD -- knowledge-base/project/learnings/ | wc -l`
  prints `1`.
  `git diff --name-only --diff-filter=a origin/main...HEAD -- knowledge-base/project/learnings/`
  prints nothing. This rules out modified, renamed or deleted learnings, such as a back-link that
  `soleur:compound` adds to a sibling.
- [x] **AC2, lesson 1 anchored on its distinctive evidence.** Each of the following returns a count
  of at least 1:
  - `grep -cF '47881391382' "$F"`
  - `grep -cF 'merging clears it' "$F"` (the in-flight warning text, not the bare token `in-flight`)
  - `grep -cF '198_approval_request_vend_surfaces.sql' "$F"`
  - `grep -cF '2026-07-03-dev-apply-during-work-broke-shared-tenant-integration-and-sibling-collision.md' "$F"`
  - `grep -cF 'check-red-on-main.sh' "$F"` (step 1 names the existing probe)
- [x] **AC3, lesson 2 shape example present.**
  `grep -cF 'build_mutant' "$F"` returns at least 1.
  The following exits 0, proving a bash fence that contains a standalone `fi`:
  ``awk '/^```bash/{f=1;next} /^```/{f=0} f && /^[[:space:]]*fi[[:space:]]*$/{c++} END{exit !c}' "$F"``
- [x] **AC4, lesson 3 cites both emitter sites and the incident.** Each of the following returns a
  count of at least 1:
  - `grep -cF 'apps/web-platform/infra/ci-deploy.sh' "$F"`
  - `grep -cF 'web-platform-release.yml' "$F"`
  - `grep -cF '48001098569' "$F"`
  - `grep -cF '#13711' "$F"`
- [x] **AC5, content anchors, never line numbers** (`cq-cite-content-anchor-not-line-number`).
  `grep -nE '\.(sh|yml|tf|ts|md):[0-9]+|#L[0-9]+|[Ll]ine [0-9]+' "$F"` prints nothing.
- [x] **AC6, relative links resolve.** The following prints nothing:
  `d=$(dirname "$F"); grep -oE '\]\([^)#:]+\.md' "$F" | cut -c3- | while read -r p; do test -f "$d/$p" || echo "MISSING $p"; done`
  The `[^)#:]` class excludes `https:` links and drops `#anchor` suffixes before `test -f`.
- [x] **AC7, markdown lint clean.** `npx markdownlint-cli2 "$F"` exits 0, or the lefthook markdown
  step passes on commit.
- [x] **AC8, lesson 3 wording matches CTO ruling Item A (as amended at review, D2).**
  `grep -cF 'correlated with a missed' "$F"` returns at least 1.
  `grep -ciE 'not a code defect|not the cause' "$F"` returns 0.
- [ ] **AC9, the PR closes none of the context-only issues or the epic.**
  `gh pr view 13720 --json closingIssuesReferences --jq '[.closingIssuesReferences[].number|select(.==13620 or .==13670 or .==13712)]|length'`
  prints `0`.
  `gh pr view 13720 --json body --jq .body | grep -niE '(close[sd]?|fix(e[sd])?|resolve[sd]?) #(13620|13670|13712)'`
  prints nothing.
  This checks the PR itself, not the issues' state. #13712 is a `ci/betterstack-incident` mirror
  issue that auto-closes when its incident clears, so its state can change with no link to this diff.

## Test Scenarios

The ACs are the tests. Each is a deterministic `unit`-layer check over the committed file or the PR
metadata. None depends on concurrent processes: AC9 reads the PR, not the issues' state.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. This one is filled (`none`, with reason).
- `soleur:compound` may pick a category subdirectory. `workflow-issues/` does not exist, but
  `test-failures/` and `workflow-patterns/` do. AC1 counts additions under all of `learnings/`, so the
  choice does not break it. Relative cross-links must be computed from the file's final directory
  (AC6).
- Do not restate the runbook's `phase=request` decode table or the 2026-07-03 prevention list. Link
  them. The brief says "cross-link rather than duplicate". PR #13692's state is recorded once, in the
  Research Reconciliation table.
- `soleur:compound` has side-effect arms that write outside `learnings/`. Error-to-Workflow Feedback
  can propose `AGENTS.md`/skill edits, and `soleur:kb-glossary` writes
  `knowledge-base/project/glossary.md`. Run it `--headless`. Any such proposal is out of scope (the
  brief says no AGENTS.md edits) and is dispositioned as `file-tracked`, not applied. AC1 catches
  any that slip through. `.soleur/runs/` is gitignored, so the run record does not enter the diff.
- Lesson 2 has six disqualifiers, all derived from `build_mutant()`:
  - a comment line between the bound and the `if`;
  - a blank line between them;
  - a prefixed assignment (`local`, `export`, `readonly` or `declare X=…`), because the name must
    start the line;
  - `;` in the assignment;
  - `$(` command substitution in the assignment (`$((` arithmetic is carried, so
    `EXPECTED_OK=$(( … ))` works; do not simplify this to "no `$(`");
  - a one-line `if …; then …; fi`, measured as scored CONSTRUCTION.

  Also, `fi` must be at the `if`'s indentation. State only the measured outcome for the one-line
  `if`: what a later standalone `fi` would do is reasoned from the awk, not observed, and stays out
  of the learning.
- Lesson 3 has two emitter sites. `apps/web-platform/infra/ci-deploy.sh` sets the reason (anchor
  `INNGEST_LINK_REASON=inngest_link_selfgate_failed; return 1;`).
  `.github/workflows/web-platform-release.yml` prints the run-log line (anchor
  `echo "::error::ci-deploy.sh exited $EXIT_CODE (reason=$REASON, tag=$TAG)"`).

## Plan Review Disposition (2026-12-08)

The eng panel (DHH, Kieran, code-simplicity) found only Mechanical issues. All were applied except
the ones below.

- **Applied:**
  - AC1 now also blocks modifications to existing learnings (Kieran).
  - AC2–AC4 use distinctive anchors instead of bare tokens (Kieran, simplicity;
    `cq-assert-anchor-not-bare-token`).
  - AC3 has a runnable fence check, and AC6 is a runnable link resolver (Kieran).
  - The line-number grep is widened (Kieran).
  - AC8 is a phrase grep plus a negative grep (Kieran).
  - AC9 checks PR closing references instead of issue state (Kieran, DHH, simplicity). The old
    check could be flipped by the incident-mirror cron.
  - Lesson 2 lists six disqualifiers (Kieran).
  - The unobserved "later `fi`" claim is dropped (DHH).
  - Lesson 3 names both emitter sites (Kieran).
  - Test Scenarios are collapsed into the ACs (simplicity).
  - The "MERGED not closed" duplication is removed (simplicity).
- **Declined (pipeline-mandated):**
  - Dropping `tasks.md`: the `soleur:plan` Save Tasks step requires it.
  - Deleting Scope Check Split Assessment, Provenance, Domain Review and the long User-Brand Impact:
    plan Phase 2.4, 2.5 and 2.6 require them, and `deepen-plan` 4.6 and 4.12 halt without them.
  - Dropping `decision-challenges.md` rows C and D: the brief says "Persist every decision as a row".
  - Cutting the collision-precheck note: plan Phase 0.6 step 6 requires reporting every hit.
