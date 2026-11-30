---
title: "infra: file a labelled issue for a not-ready bastion run instead of commenting on epic #9421"
date: 2026-11-29
slug: chore-bastion-not-ready-alert-target
branch: feat-one-shot-13127-bastion-alert-target
issue: 13127
closes: 13127
type: chore
priority: p3-low
domain: engineering
lane: single-domain
brand_survival_threshold: none
---

## Enhancement Summary

**Deepened on:** 2026-11-29. **Seats:** CTO (binding, two amendments), learnings, correctness, simplicity, test design.
The full deepen-plan fan-out was not run: this is a p3 chore with no new surface. Halts 4.5 to 4.13 pass.

1. The design flipped from a standing issue to one new issue per run (the SLA cron ages from `created_at`).
2. Two mutation rows that the harness could not execute were moved or replaced; one scan guard was cut.
3. Three independent best-effort edits (priority, domain, milestone) follow the create (constitution: scripts that create issues set a milestone).

## Overview

When a bastion birth or replace does not reach ready, `bastion_boot_verify` runs `gh issue comment 9421`.
9421 is the web-1 retirement epic and will close. A comment on a closed issue still succeeds, so the alert
would be recorded as `posted` and nobody would see it.

Boot-verify files one new `action-required` issue per not-ready run. The title is one constant,
`BASTION_ALERT_TITLE`, in `scripts/lib/bastion-boot-verify.sh`. The two workflow summaries read it from the
verify step's `comment_target` output. This is the "label-routed alert" arm of the issue's done-when.

## Research Insights

**Premise Validation.** 13127 and 9421 are OPEN (checked 2026-11-29). 9421's checklist carries 13127 as a
blocker. All sites hold on `8f894f3e10`. One listed site does not: the `#9421` in
`scripts/lib/test-affected-paths.sh` is a provenance note ("#9421, promoted"), not an alert target.
PR 13168 is this branch's own WIP PR. No foreign collision.

**Property List.**

1. When `bastion_boot_verify` returns not-ready, the alert lands in an open issue that somebody reads (a cancelled
   run, or a library that fails to load, files nothing today and after this change).
2. Every site names the target from one constant.
3. The run summaries name the new target and say truthfully whether the filing worked.

**Cut List.**

- Standing issue with `gh issue reopen` (first CTO ruling): the action-required SLA cron ages from
  `created_at` (`sla-issue-process.ts`; tiers 14/30/60 days in `action-required-sla-policy.ts`), so reopening an old issue would falsely
  escalate it to p0. A new issue per run gets a true clock.
- Find-or-comment dedupe, `gh issue list`, a new `ci/*` label: dispatches are rare and owner-run.
- Repo variable, workflow env constant, re-sourcing the library in the summary: an unreviewed second source,
  or it fails when the workspace is empty (scenario LM).

**Evidence.**

- The three permanent hard-coded comment targets checked are all closed: 7339, 6767, 4804.
- GitHub-token filing of `action-required` issues works on this repo today (13159, 13145 by
  `github-actions`). Both workflows and both callers already hold `issues: write`.
- Labels `action-required`, `domain/engineering`, `priority/p1-high` all exist (measured).
- `written()` in `tests/scripts/test-bastion-host-replace-workflow.sh` reads ONE key per
  `GITHUB_OUTPUT` line, by `printf '<key>=`. So `comment_target` needs its own `printf` line.
- The `PERM` mutation row matches the prefix `issues: write  # bastion-boot-verify comments`.
- `scripts/alarm-issue-filing-guard.test.sh` (8 passed) and `scripts/lint-workflow-issue-write-scope.test.sh`
  (23 passed) are green on the base; `gh issue create` in a library is outside the first one's walk.
- Baseline: `test-bastion-boot-verify.sh` passes 105 assertions in about 12 s. The workflow harness takes
  about 4 minutes.
- No learning covers a rotted issue-number target. `2026-05-06-plan-prescribed-labels-must-be-verified.md`
  and `2026-06-16-wserrorcode-second-canonical-copy-and-mount-fetch-sibling-test-sweep.md` (a mirrored
  literal is a replicated pair, so derive it) apply.
- Held PR 13154 edits other lines of the same files (nearest: the library header, three lines above our edit).

Community discovery and functional-overlap agents were not spawned: a one-call change inside an existing
library has no community analogue.

## Research Reconciliation — Spec vs. Codebase

| Issue claim | Reality | Plan response |
|---|---|---|
| Line numbers at dbdf69153d | Stale | Cite content anchors |
| `test-affected-paths.sh` holds an alert literal | Provenance citation | Leave it; say so in the PR body |
| (not listed) runbook, ADR-327, two suites | Name 9421 as the target | Edited here |

## Implementation Phases

### Phase 1 — tests first (RED)

1. `tests/scripts/test-bastion-boot-verify.sh` (BV):
   - Extract the title from the library under repo, not the mutant, with one anchored line
     (`^BASTION_ALERT_TITLE="..."$`); abort unless exactly one line matches and it contains no `9421`. Pass it to
     the stub through `run()`'s `env -i` list.
   - The `gh` stub compares positional `"$@"` (not `"$*"`) and accepts exactly `issue create` (optional `--repo`,
     that title, `--label action-required`, `--body`; prints a URL) and `issue edit <that URL>` (optional `--repo`,
     exactly one of the three edit flags). A refusal exits 9.
   - The stub logs argv BEFORE it refuses, so every re-anchored "filed" predicate also requires `CR == posted`;
     a create that should fail is checked by its own arm. Quote the title in `[[ ]]` and use `grep -F`:
     `[alert]` is a glob class.
   - Re-anchor every row that expects `issue comment 9421`, `#9421` or `9421`, plus `cmt_failed_shape`
     (`did NOT post`) and the negative `SUM != *"commented on #9421"*`, which turns vacuous unless it names the new
     posted text. Keep the run-URL-in-body row.
   - Add: `comment_target` equals the title and precedes `comment_result` in `posted`, `failed` and `no_token`;
     failed edits stay `posted` and print one `::warning::` each.
   - `MIN_CASES` at the new measured count.
2. `tests/scripts/test-bastion-host-replace-workflow.sh` (WF):
   - Stub, audit and scenario `LF`: one `gh issue create` and three `gh issue edit` calls, from `verify` only;
     keys `gh_issue_create`, `gh_issue_edit_priority`, `gh_issue_edit_domain`, `gh_issue_edit_milestone`.
   - `STEP_ENV["summary"]` gains `COMMENT_TARGET`; `BASE_CTX` gains `steps.verify.outputs.comment_target` with a
     synthetic value that differs from the real title.
   - `poweroff_lines` expects the sentences below with the synthetic value, compared by `grep -qxF`, so a literal
     in any non-empty arm goes RED. `summary-comment-none`: the posted run has exactly one `cm` line, and the empty
     run's summary equals the posted run's minus that line.
   - Re-anchor the two `cm=` mutations, the audit control rows and the header text.
   - New raw-byte row over both YAMLs: no `\b9421\b`.
   - Update the exact counters `MIN_CHECKS` and `MIN_MUT` (and `MIN_META` only if a meta row is added).

### Phase 2 — library

`scripts/lib/bastion-boot-verify.sh`:

- `BASTION_ALERT_TITLE="[alert] soleur-bastion did not reach ready"` next to `_BBV_DIR`. Plain assignment,
  no environment override.
- `_bbv_record_comment` writes `comment_target` first, then `comment_result`, as two `printf` lines. A
  non-empty result therefore implies a written target, so no empty-target fallback is needed.
- Replace the comment call:

```bash
local url
if url="$(gh issue create "${repo[@]}" --title "$BASTION_ALERT_TITLE" \
  --label action-required \
  --body "${label} did not reach ready (${poweroff_note}). Run: ${RUN_URL:-unknown}. ${route} Close when handled.")"; then
  _bbv_record_comment posted "..."   # recorded before the best-effort edits
  for meta in "--add-label=priority/p1-high" "--add-label=domain/engineering" "--milestone=Post-MVP / Later"; do
    gh issue edit "$url" "${repo[@]}" "$meta" >/dev/null \
      || echo "::warning::bastion-boot-verify: the alert issue was filed but ${meta#--} was not set."
  done
```

- The `::error::`/`::warning::` split, the `posted|failed|no_token` enum and the control flow stay.
  `failed` means the create returned non-zero; the edits never change it. Every message uses the constant.
  The failed and no-token messages (annotation and step-summary line) say to file it by hand with the run URL and
  label action-required.
- Header: the two "commented on #9421" lines become "filed as a new action-required issue titled
  `BASTION_ALERT_TITLE` (#13127)"; the outputs block gains `comment_target`; the `GH_TOKEN` line says "the
  issue". Touch nothing else in the header (PR 13154 edits just above).

### Phase 3 — workflow summaries

Both `.github/workflows/bastion-host-create.yml` and `bastion-host-replace.yml`:

- Summary `env:` gains `COMMENT_TARGET: ${{ steps.verify.outputs.comment_target }}`.
- In the create workflow, the comment that lists the library's outputs gains `comment_target`.
- The permission comment becomes `issues: write  # bastion-boot-verify files the not-ready alert issue` (the `PERM` mutation row moves with it).
- The `cm=` arms (identical in both):

```bash
posted) cm="A new issue was filed: ${COMMENT_TARGET} (label action-required)." ;;
failed) cm="**The issue \"${COMMENT_TARGET}\" was NOT filed**; file it by hand with the run URL and label action-required." ;;
no_token) cm="No issue was filed for \"${COMMENT_TARGET}\" (GH_TOKEN unset); file it by hand with the run URL and label action-required." ;;
"") cm="" ;;
*) cm="**Alert issue \"${COMMENT_TARGET}\": UNKNOWN verdict**; check the open action-required issues by hand." ;;
```

### Phase 4 — docs

- `knowledge-base/engineering/operations/runbooks/bastion-host.md`: "comments the run URL on #9421" and
  "and commented on #9421" become "files an `action-required` issue" (titled by `BASTION_ALERT_TITLE`);
  "record it on #9421" becomes "record it on that issue, or file one if none was filed, and close it when handled".
- `ADR-327`: append to the one line "Not-ready runs are commented on #9421, not #12879." the text
  "(2026-11-29, #13127: each not-ready run now files its own `action-required` issue, title
  `BASTION_ALERT_TITLE` in `scripts/lib/bastion-boot-verify.sh`.)". No new ADR.

### Phase 5 — verify, ship, follow-up (agent)

- Run the suites under Acceptance Criteria.
- PR body: `Closes #13127`; `Ref #9421`; states that `test-affected-paths.sh` is not an alert target.
- After merge, an agent ticks the 13127 line in the 9421 body, citing the PR. 9421 stays open.

No issue or label needs creating. No workflow dispatch is part of this plan.

## Files to Edit

- `scripts/lib/bastion-boot-verify.sh`
- `.github/workflows/bastion-host-create.yml`
- `.github/workflows/bastion-host-replace.yml`
- `tests/scripts/test-bastion-boot-verify.sh`
- `tests/scripts/test-bastion-host-replace-workflow.sh`
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`

## Files to Create

None.

## Open Code-Review Overlap

None.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The owner would miss the durable record of
  a not-ready bastion run; the job is still red and the host is still powered off.
- **If this leaks, the user's data is exposed via:** no vector. The issue body carries the same text and run
  URL that the comment carries today.
- **Brand-survival threshold:** none
- threshold: none, reason: the change moves one internal alert between GitHub issues and touches no user path, credential or host.

## Observability

```yaml
liveness_signal:
  what: "the not-ready issue plus the red bastion job"
  cadence: "per run in which bastion_boot_verify returns not-ready"
  alert_target: "open action-required issues, read by the operator digest and the SLA cron"
  configured_in: "scripts/lib/bastion-boot-verify.sh"
error_reporting:
  destination: "GitHub Actions run annotations and step summary"
  fail_loud: "comment_result=failed prints ::error:: (replace) or ::warning:: (create) and 'was NOT filed' in the summary; the job is red in every case"
failure_modes:
  - mode: "gh issue create fails (API error, a label deleted, token scope)"
    detection: "comment_result=failed, annotation and summary line"
    alert_route: "the red run, watched by its dispatcher"
  - mode: "GH_TOKEN unset"
    detection: "comment_result=no_token and a ::warning::"
    alert_route: "the red run"
logs:
  where: "GitHub Actions run log and step summary"
  retention: "90 days; the issue is permanent"
discoverability_test:
  command: "grep -c ^BASTION_ALERT_TITLE= scripts/lib/bastion-boot-verify.sh"
  expected_output: "1"
```

## Architecture Decision (ADR/C4)

No new decision. ADR-327 gets the one-line note above. C4: no impact. Checked `model.c4`, `views.c4` and
`spec.c4`: the actors (founder, public reader of GitHub issues), the system (github), the container
(`platform.infra.bastion`) and the GitHub Actions edges are already modelled, none names the alert target, and
`plugins/soleur/test/c4-count-parity.test.sh` is green on the base.

## Guard Contract

### Guard 1 — one alert-target constant

**Property.** Every place that files or names the not-ready alert takes the title from `BASTION_ALERT_TITLE`.

**Assembly.** One writer (`_bbv_record_comment`) and one `gh issue create` call in the library. The workflows can
only name the title through the `comment_target` step output: each `cm=` arm is executed against a synthetic value,
and the raw bytes of both files hold no `\b9421\b`.

**Mutation matrix.**

| # | Edit | Must go RED |
|---|---|---|
| 1 | Library passes a hard-coded other title | BV `mrow`, predicate needs `CR == posted` |
| 2 | `--label action-required` dropped | BV `mrow`, same predicate |
| 3 | A failed create recorded as `posted` | BV, existing row re-anchored |
| 4 | The `comment_target` write dropped (and, separately, written after `comment_result`) | BV `mrow`, value and order |
| 5 | A failed edit recorded as `failed` | BV `mrow` |
| 6 | A literal put back in a `cm=` arm, one row per YAML | WF `D-`/`X-summary-comment-posted` |
| 7 | `#9421` put back in a YAML, second file's inside a YAML comment (first file compliant) | WF raw-byte row |
| 8 | Own dispatch: the raw-byte row given a path that does not exist | WF row fails, never passes on zero bytes |
| 9 | `9421` put back in the library's text (ruling C) | BV `mrow`, `no_epic_shape` |

**Harness rows.** In the `verify` step, `gh issue comment 9421` and a create missing a label must be RED (a row in
another step is RED through the audit key whatever the stub accepts, so it proves nothing about the stub).
Must-PASS non-canonical input: the synthetic `comment_target`, not the real title, flows through unchanged.

**Anchor.** The title is derived from the library, not stored twice, so no stored copy can drift. The closing
check that 9421 is gone is a literal absence, independent of the constant.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "The not-ready comment target is a long-lived issue (or a label-routed alert), not epic #9421, and all sites above read it from ONE constant." | Phases 2, 3 | mapped (the `test-affected-paths.sh` site is not an alert target) |
| 2 | "The workflow summaries name the new target." | Phase 3 | mapped |
| 3 | "This lands before #9421 is closed." | Phase 5; 9421 is open | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Library, YAMLs | "all sites above read it from ONE constant" | asked |
| Suites | "Re-check tests that mention the literal" | asked |
| Runbook | "The bastion-host runbook may also name the target" | asked |
| ADR-327 note | — | inferred — justification: the ADR states the old target as current; CTO ruling R4 |

### Split Assessment

- Subsystems touched: 4 — scripts, .github/workflows, tests, knowledge-base
- Planned files: 7 | Estimated changed lines: 180
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the root count is met only because code, its suites and its docs must move
  together; the constant has no meaning split across PRs

## Acceptance Criteria

- [x] `git grep -nE '\b9421\b' -- .github/workflows/bastion-host-create.yml .github/workflows/bastion-host-replace.yml scripts/lib/bastion-boot-verify.sh knowledge-base/engineering/operations/runbooks/bastion-host.md` prints nothing.
- [x] `grep -c '^BASTION_ALERT_TITLE=' scripts/lib/bastion-boot-verify.sh` prints 1, and `git grep -nF 'soleur-bastion did not reach ready' -- .github scripts tests` prints only that line.
- [x] `bash tests/scripts/test-bastion-boot-verify.sh` and `bash tests/scripts/test-bastion-host-replace-workflow.sh` pass, with rows for matrix 1 to 9 and the harness rows.
- [x] `bash scripts/lint-workflow-issue-write-scope.test.sh` passes.
- [x] `grep -cF 'BASTION_ALERT_TITLE' knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` prints 1.
- [x] `git diff --name-only origin/main...HEAD` lists only `## Files to Edit` plus this feature's plan/spec files and the compound output (one learning, one bullet in `plugins/soleur/skills/work/references/work-test-harness-sharp-edges.md`); nothing under `apps/web-platform/infra/`, not `apply-web-platform-infra.yml`, not the destroy-guard jq.
- [ ] PR body has `Closes #13127` and `Ref #9421`; after merge 9421 is still open and its 13127 line is ticked by an agent.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings R1 to R7, amended after review, in `decision-challenges.md`.

## Test Scenarios

- Not ready with a working `gh`: one `issue create`, `posted`, the summary names the title.
- The edits fail: still `posted`, one `::warning::` each.
- Create returns non-zero: `failed`, "NOT filed" in the summary, `::error::` on replace and `::warning::` on create.
- `GH_TOKEN` unset: `no_token`, no `gh` call.
- Ready run, plan_only run, Require-main refusal: no create, no summary line.

## Sharp Edges

- `written()` reads one key per line: keep the two `printf` lines separate, `comment_target` first.
- The `issues: write  # bastion-boot-verify files` prefix is matched by the `PERM` rows.
- The harness S9 tripwires read workflow text: avoid the bare words in `INDIRECT` and `SITE` (for example
  `gh`, `find`, `type`) in the new sentences.
- `git merge-tree` of the plan commit with the held PR 13154 head was clean (2026-11-29). The only near hunk is the
  library header; repeat the read-only check before ship.
- `mut` edits only YAML and `written()` always reads the real library, so no library mutation can
  be proved through S5.
- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` 4.6.
- `gh issue create` from these two workflows is not exercised live before the next real not-ready run. The
  scope is the one the comment uses, and other workflows file issues with the same token type.
