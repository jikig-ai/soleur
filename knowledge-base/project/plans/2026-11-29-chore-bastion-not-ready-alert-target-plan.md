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

1. A not-ready run always reaches a place that is open and that somebody reads.
2. Every site names the target from one constant.
3. The run summaries name the new target and say truthfully whether the filing worked.

**Cut List.**

- Standing issue with `gh issue reopen` (first CTO ruling): the action-required SLA cron ages from
  `created_at` (`sla-issue-process.ts`, tiers 14/30/60 days), so reopening an old issue would falsely
  escalate it to p0. A new issue per run gets a true clock.
- Find-or-comment dedupe, `gh issue list`, a new `ci/*` label: dispatches are rare and owner-run.
- Repo variable, workflow env constant, re-sourcing the library in the summary: an unreviewed second source,
  or it fails when the workspace is empty (scenario LM).

**Evidence.**

- The three permanent hard-coded comment targets checked are all closed: 7339, 6767, 4804.
- GitHub-token filing of `action-required` issues works on this repo today (13159, 13145 by
  `github-actions`). Both workflows and both callers already hold `issues: write`.
- Labels `action-required`, `domain/engineering`, `priority/p2-medium` all exist (measured).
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

1. `tests/scripts/test-bastion-boot-verify.sh`:
   - Extract the title from the library with one anchored line (`^BASTION_ALERT_TITLE="..."$`); abort unless
     exactly one line matches and it contains no `9421`.
   - The `gh` stub accepts only `issue create` with `--title <that title>`, the three labels and `--body`
     (an optional `--repo`).
   - Re-anchor every row that expects `issue comment 9421`, `#9421` or `9421`.
   - Add: `comment_target` equals the title in every result arm (`posted`, `failed`, `no_token`).
   - Keep `MIN_CASES` at the new measured count.
2. `tests/scripts/test-bastion-host-replace-workflow.sh`:
   - Stub, audit line and scenario `LF`: `gh issue create` from `verify` only, once; key `gh_issue_create`.
   - `STEP_ENV["summary"]` gains `COMMENT_TARGET`; `BASE_CTX` gains
     `steps.verify.outputs.comment_target` with a synthetic value that differs from the real title.
   - `poweroff_lines` expects the four sentences below with the synthetic value (pass-through proof);
     `summary-comment-none` asserts that the synthetic value is absent.
   - Re-anchor the two `cm=` mutations, the two audit control rows and the header text.
   - New structure row (both YAMLs): no `9421` anywhere, and no `[alert]` or `#[0-9]` inside the
     `case "${COMMENT_RESULT}"` block.

### Phase 2 — library

`scripts/lib/bastion-boot-verify.sh`:

- `BASTION_ALERT_TITLE="[alert] soleur-bastion did not reach ready"` next to `_BBV_DIR`. Plain assignment,
  no environment override.
- `_bbv_record_comment` writes `comment_target` first, then `comment_result`, as two `printf` lines. A
  non-empty result therefore implies a written target, so no empty-target fallback is needed.
- Replace the comment call:

```bash
if gh issue create "${repo[@]}" --title "$BASTION_ALERT_TITLE" \
  --label action-required --label domain/engineering --label priority/p2-medium \
  --body "${label} did not reach ready (${poweroff_note}). Run: ${RUN_URL:-unknown}. ${route} Close when handled." >/dev/null 2>&1; then
```

- The `::error::`/`::warning::` split, the `posted|failed|no_token` enum and the control flow stay.
  `failed` means the create returned non-zero. Every message uses the constant.
- Header: the two "commented on #9421" lines become "filed as a new action-required issue titled
  `BASTION_ALERT_TITLE` (#13127)"; the outputs block gains `comment_target`; the `GH_TOKEN` line says "the
  issue". Touch nothing else in the header (PR 13154 edits just above).

### Phase 3 — workflow summaries

Both `.github/workflows/bastion-host-create.yml` and `bastion-host-replace.yml`:

- Summary `env:` gains `COMMENT_TARGET: ${{ steps.verify.outputs.comment_target }}`.
- The permission comment becomes `issues: write  # bastion-boot-verify comments: files the not-ready alert issue`.
- The `cm=` arms (identical in both):

```bash
posted) cm="A new issue was filed: ${COMMENT_TARGET} (label action-required)." ;;
failed) cm="**The issue \"${COMMENT_TARGET}\" was NOT filed**; file it by hand with the run URL." ;;
no_token) cm="No issue was filed for \"${COMMENT_TARGET}\" (GH_TOKEN unset)." ;;
"") cm="" ;;
*) cm="**Alert issue \"${COMMENT_TARGET}\": UNKNOWN verdict**; check the open action-required issues by hand." ;;
```

### Phase 4 — docs

- `knowledge-base/engineering/operations/runbooks/bastion-host.md`: "comments the run URL on #9421" and
  "and commented on #9421" become "files an `action-required` issue" (titled by `BASTION_ALERT_TITLE`);
  "record it on #9421" becomes "record it on that issue, and close it when handled".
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
  cadence: "per owner-dispatched bastion run that is not ready"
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

**Assembly.** One writer (`_bbv_record_comment`, plus the single `gh issue create` call) in the library, and
every byte of the two workflow files: `9421` may appear nowhere in them, and the `COMMENT_RESULT` case blocks
may hold no literal title or issue number. Behaviour flows through the `comment_target` step output.

**Mutation matrix.**

| # | Edit | Must go RED |
|---|---|---|
| 1 | Library passes a hard-coded other title | boot-verify suite (stub refuses, shape row) |
| 2 | `--label action-required` dropped | boot-verify suite |
| 3 | A failed create recorded as `posted` | boot-verify suite |
| 4 | The `comment_target` write dropped | workflow harness S5 in BOTH workflows |
| 5 | A literal put back in a `cm=` arm, one row per YAML | workflow harness structure row |
| 6 | Second member: first YAML compliant, `9421` only in the second | workflow harness structure row |
| 7 | Own dispatch: the `COMMENT_RESULT` case block renamed so the scan finds none | structure row must fail on zero blocks, not pass |

**Harness rows.** A stub that accepts any `gh` argv must fail an audit control row (`gh issue create` from a
step other than `verify`, or `gh issue comment`). Must-PASS non-canonical input: the synthetic
`comment_target` value, which is not the real title, flows through the summary unchanged.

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
- Planned files: 7 | Estimated changed lines: 120
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the root count is met only because code, its suites and its docs must move
  together; the constant has no meaning split across PRs

## Acceptance Criteria

- [ ] `git grep -nE '\b9421\b' -- .github/workflows/bastion-host-create.yml .github/workflows/bastion-host-replace.yml scripts/lib/bastion-boot-verify.sh knowledge-base/engineering/operations/runbooks/bastion-host.md` prints nothing.
- [ ] `grep -c '^BASTION_ALERT_TITLE=' scripts/lib/bastion-boot-verify.sh` prints 1, and `git grep -nF 'soleur-bastion did not reach ready' -- .github scripts tests` prints only that line.
- [ ] `bash tests/scripts/test-bastion-boot-verify.sh` and `bash tests/scripts/test-bastion-host-replace-workflow.sh` pass, with rows for matrix 1 to 7 and the harness rows.
- [ ] `bash scripts/alarm-issue-filing-guard.test.sh`, `bash scripts/lint-workflow-issue-write-scope.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass.
- [ ] `git diff --name-only origin/main...HEAD` lists only `## Files to Edit` plus this feature's plan/spec files; nothing under `apps/web-platform/infra/`, not `apply-web-platform-infra.yml`, not the destroy-guard jq.
- [ ] `git merge-tree --write-tree HEAD <head of PR 13154>` exits with no conflict in the seven edited files (read-only fetch; nothing is pushed to that branch).
- [ ] PR body has `Closes #13127` and `Ref #9421`; after merge 9421 is still open and its 13127 line is ticked by an agent.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings R1 to R5, amended once, in `decision-challenges.md`.

## Test Scenarios

- Not ready with a working `gh`: one `issue create`, `posted`, the summary names the title.
- Create returns non-zero: `failed`, "NOT filed" in the summary, `::error::` on replace and `::warning::` on create.
- `GH_TOKEN` unset: `no_token`, no `gh` call.
- Ready run, plan_only run, Require-main refusal: no create, no summary line.

## Sharp Edges

- `written()` reads one key per line: keep the two `printf` lines separate, `comment_target` first.
- Keep the `issues: write  # bastion-boot-verify comments` prefix; two mutation rows match it.
- The harness S9 tripwires read workflow text: avoid the bare words in `INDIRECT` and `SITE` (for example
  `gh`, `find`, `type`) in the new sentences.
- Merging main after PR 13154 lands: the only near hunk is the library header.
- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` 4.6.
- `gh issue create` from these two workflows is not exercised live before the next real not-ready run. The
  scope is the one the comment uses, and other workflows file issues with the same token type.
