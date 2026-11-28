---
title: "fix(ci): a comment run must not cancel the PR head's pending cla-evidence run"
type: fix
date: 2026-11-28
slug: fix-cla-evidence-concurrency-group
branch: feat-one-shot-13115-cla-evidence-concurrency
issue: 13115
closes: 13115
priority: p3
domain: engineering
lane: single-domain
brand_survival_threshold: none
---

# fix(ci): a comment run must not cancel the PR head's pending cla-evidence run

## Enhancement Summary

**Deepened on:** 2026-11-28
**Agents used:** CTO (two rounds of rulings), security-sentinel, code-simplicity-reviewer, kieran-rails-reviewer. The fan-out was kept small on purpose: the deliverable is one expression and one guard.
**Changes:** the property now names comment coalescing; the violation function catches the evaluator's error; a prototype guard was run against rows 1 to 9 of the plan-time matrix; its rows 10 and 11 and the actionlint criterion came from the correctness review; the fork-PR run count and the bypass-key 429 are stated and accepted; the #7816 comment carries the suppression risk as a hard prerequisite. The review then tightened the guard and rewrote matrix rows 5, 6, 7, 9 and 11.

## Overview

`.github/workflows/cla-evidence.yml` puts `pull_request_target` runs (which report the required `cla-evidence` check on the PR head) and `issue_comment` runs (which report on `main`) in one per-PR concurrency group. GitHub keeps one running and one pending run per group, so a comment can displace the head's pending run and the PR stays BLOCKED until someone reruns it. The fix changes the group expression: the `pull_request_target` path is keyed on PR number plus head SHA, and comments keep their per-PR coalescing in a separate group. A small vitest guard pins the property.

## Research Insights

**Premise validation.** #13115 is OPEN with no closing PR; the only open PR that names it is this branch's own #13136. The shared block is present at `origin/main`. No ADR rejects the mechanism (the hits for "concurrency" concern app and Terraform concurrency). The issue's re-evaluation trigger ("the next cancellation on a PR head") has fired repeatedly, see below.

**Measured 2026-11-28** (`gh run list --workflow cla-evidence.yml --limit 400`, window 2026-11-26T14:34Z to 11-28T20:44Z): 9 `pull_request_target` and 6 `issue_comment` runs cancelled. Head runs cancelled 1 to 2 s after a comment run was created: `46143180825` (by `46143182327`), `46081071984`, `46060492942`, `45862265426`, `46134789070`, `46088930416` (attributed by timing: run listings do not name a comment's PR). The other three, `46163447516`, `46134712475` and `46133248457`, were displaced by a newer head's run, which is harmless.

**Sibling `cla.yml`:** same two triggers, no `concurrency:` block, so it does not have the problem. No edit.

**Serialization is not needed for correctness.** `pull_request_target` only does the bypass PUT and `issue_comment` only does the evidence PUT and the receipt comment, so the two paths share no object. Both PUTs go through `apps/cla-evidence/scripts/r2-conditional-put.sh` (`If-None-Match: *`; 412 and `ObjectLockedByBucketPolicy` exit 0). The bypass key is per principal and quarter, first writer wins. The evidence key is a hash of a payload that contains `workflow_run_id`. An edit or delete appends its own record; nothing mutates an existing one. Two heads of one allowlisted PR can PUT the same bypass key at once and may draw a 429; the script retries and a third failure reddens the check loudly, so the race is integrity-safe (accepted, security finding L2). No step writes a commit status.

**Superseded heads on same-repo PRs are already reaped.** `.github/workflows/cancel-superseded-pr-runs.yml` cancels not-yet-started `pull_request_target` runs, but `current-head` rows are skipped, so it does not recreate this bug. It skips fork and Dependabot PRs, so there the live run count rises from at most two per PR to one per pushed SHA. Accepted (CTO ruling on security finding L1): the runs execute base code only, so an outsider controls their number and not their length, and `cla.yml` already has that shape. The ruling flips on an observed hung or throttled run. The `cla-evidence.yml` row in `scripts/pr-fanout-ledger.txt` stays valid (`cancel=no`); do not edit it.

**Why not the alternatives.** Deleting the block, or keying comments on `run_id`, removes comment coalescing, and each PR-comment run polls the statuses API about ten times, so a comment burst could spend the repository's `GITHUB_TOKEN` budget. `queue: max` exists in GitHub's docs, but CI's pinned actionlint 1.7.7 rejects the key (verified locally: `unexpected key "queue"`). Splitting only by `github.event_name` leaves head-versus-head displacement open, and GitHub does not guarantee ordering.

**Candidate checked:** pinned actionlint 1.7.7 with shellcheck disabled exits 0 on the new expression and on the unchanged file.

**Separate finding (not fixed here).** The comment evidence write is dormant: 0 of 52 recent successful `issue_comment` runs executed `Build and write evidence record`. Its gate polls a commit status with context `license/cla`; the pinned `contributor-assistant/github-action` bundle (`ca4a40a7`) contains neither that string nor a `createCommitStatus` call, and head `80805cb2d7` carries no commit statuses. #7816 notes the skip but not this cause. Reviving the gate before #7816's sign-phrase check would start the capture #7813 contests, so the CTO ruled it an acceptance condition recorded on #7816 (task 4).

**Property list.** P1: no comment run can displace a head's `cla-evidence` run. P2: no run for another head can displace it. P3: comments of one PR stay coalesced. Heads no longer displace comments either. P4: the privileged envelope is not widened.
**Cut list.** `queue: max` (rejected by the linter); removing the block (loses P3); a third-trigger re-evaluation note (covered by the guard's trigger check).

**Research scope note.** Research ran inline: no external framework question, stack gap or community-registry overlap applies to a one-line group key in this repository's own workflow.

## User-Brand Impact

- **If this lands broken, the user experiences:** a contributor's PR stays BLOCKED on a missing or cancelled `cla-evidence` check, which is today's defect.
- **If this leaks, the user's data is exposed via:** no new path. The group key holds only a GitHub-assigned number and a hex SHA, no permission, trigger, step or secret changes.
- **Brand-survival threshold:** none
- threshold: none, reason: the edit to this privileged workflow changes only a concurrency group key, so no data, secret or evidence write path moves.
- **Threshold decision (challengeable):** `none` because the worst outcome is a delayed merge that a rerun clears; nothing reaches user data.

## Implementation Phases

### Phase 1: RED guard

Create `apps/web-platform/test/cla-evidence/concurrency-group.test.ts` and list it in `REPO_WIDE_SUITES` in `apps/web-platform/test/repo-wide-suites.ts` (beside `test/cla-evidence/cla-doc-path.test.ts`). Run it against the unchanged workflow and see it fail.

### Phase 2: GREEN

Replace the comment and `concurrency:` block in `.github/workflows/cla-evidence.yml`:

```yaml
# Concurrency groups keep one running and one pending run; a newer pending run
# cancels the older, even with cancel-in-progress: false.
# - pull_request_target reports the REQUIRED cla-evidence check on the PR head,
#   so it is keyed per PR + head SHA: no comment or other head can displace it (#13115).
# - issue_comment stays coalesced per PR: a run polls the API for up to 30s, so
#   an uncoalesced comment burst could exhaust the repository's GITHUB_TOKEN budget.
#   Revisit before the evidence write is revived (#7816): a displaced comment
#   run records nothing.
# No write needs serializing: the two paths write disjoint objects and the
# R2 PUTs are conditional.
# Guard: apps/web-platform/test/cla-evidence/concurrency-group.test.ts
concurrency:
  group: cla-evidence-${{ github.event.pull_request.number || github.event.issue.number }}-${{ github.event.pull_request.head.sha || 'comment' }}
  cancel-in-progress: false
```

### Phase 3: Verify

Run the suites in Acceptance Criteria. Security review of the diff at review time (`soleur:engineering:review:security-sentinel`).

### Phase 4: Record the dormant gate on #7816

Comment on #7816 (no new issue; CTO ruling `dormant-gate-r`): the cause and the 52-run measurement, plus two acceptance conditions. The sign-phrase predicate, and un-coalescing comment runs (or filtering non-sign comments before they enter the group), land before or with the revived gate; otherwise anyone able to comment could suppress a pending signing record. Describe the measurement only; the legal posture belongs to `soleur:legal:clo`.

## Files to Edit

- `.github/workflows/cla-evidence.yml`
- `apps/web-platform/test/repo-wide-suites.ts`
- `scripts/lib/test-affected-paths.sh` (review: a workflow-only edit must select the guard locally)

## Files to Create

- `apps/web-platform/test/cla-evidence/concurrency-group.test.ts`

## Open Code-Review Overlap

None.

## Guard Contract

### Guard 1 — cla-evidence concurrency groups

**Property.** Under the one concurrency mapping `cla-evidence.yml` may have, a `pull_request_target` run of one PR head never resolves to the same group as any run of another head, another PR, or a comment; comments of different PRs never share a group while comments of one PR always do; and it never cancels an in-progress run.

**Assembly.** The parsed workflow document (tightened at review, CTO ruling `guard-r`). The top level must be a mapping with only `group` and `cancel-in-progress`, and a `concurrency` key on any job, even null, is a violation, so there is one group expression to judge. One evaluator resolves `||` chains of a closed operand set (`github.event_name`, `github.run_id`, the PR number, the PR head SHA, the issue number) and quoted literals, and throws on any other operand: resolving an unknown path to the empty string would pass a key that GitHub fills in. `violations` reports the throw. The two-PR fixtures share one head SHA. The parsed `on:` keys must equal `pull_request_target` plus `issue_comment`. Not covered, and stated in the suite header: another workflow reusing the string, activity types and filters, the job's `if:`/`name:`/`timeout-minutes:`/`uses:`, and steps or workflows that cancel runs.

**Mutation matrix.**

| # | Edit | Expected |
|---|------|----------|
| 1 | Restore the old shared group expression | RED: head equals comment |
| 2 | Key by `github.event_name` and number only | RED: two heads of one PR collide |
| 3 | Drop the PR number for comments only | RED: two PRs' comments collide |
| 4 | Key comments on `github.run_id` | RED: comments of one PR are no longer coalesced (P3, cites #7816) |
| 5 | Set `cancel-in-progress` to `true`, to the string `${{ true }}`, or omit it | RED each time: it must be literal `false` |
| 6 | Delete the concurrency block, empty it, make it a plain string, drop its `group`, or add a key such as `queue: max` | RED each time |
| 7 | Add a job-level mapping, or an empty job-level value on a second job | RED: any job-level `concurrency` is a violation |
| 8 | Add a third trigger under `on:`, or swap one | RED |
| 9 | Make the group use an unsupported expression or operator, an unmodelled operand behind a set one, or an unterminated expression | RED: the violation list carries the evaluator's error |
| 10 | Drop the PR number for head runs only | RED: two PRs sharing a head SHA collide |
| 11 | Put `github.head_ref` ahead of the SHA; use `github.actor` instead of it; key comments on `github.sha` | RED each time: unmodelled operand |

**Harness rows.** Each mutant is applied to the parsed document in the test and passed to the same `violations(doc)` function the real file uses; every mutant row asserts a non-empty result that contains its expected reason, and the real document asserts an empty one. The 11 rows expand to 24 mutants. Stubbing `violations` to return an empty list must therefore fail all 24. Must-pass input that is not the canonical: the same two operands with the fragment order swapped (head SHA before number) is accepted.

**Anchor.** The guard compares behaviour computed from the workflow, not a stored copy of the expression, so one edit cannot move a pinned value and the thing together.

## Observability

```yaml
liveness_signal:
  what: "the required cla-evidence check run on every PR head"
  cadence: "per PR push"
  alert_target: "the PR's merge state; ship's Phase 7 required-set read reports state=absent"
  configured_in: ".github/workflows/cla-evidence.yml"
error_reporting:
  destination: "GitHub Actions run conclusion on the PR head"
  fail_loud: "a cancelled or missing required check keeps the PR BLOCKED"
failure_modes:
  - mode: "a head run is displaced again"
    detection: "concurrency-group.test.ts in CI; ship's required-set read at merge time"
    alert_route: "the PR author and the shipping session"
logs:
  where: "GitHub Actions run logs"
  retention: "90 days"
discoverability_test:
  command: grep -F "group: cla-evidence-" .github/workflows/cla-evidence.yml
  expected_output: "github.event.pull_request.head.sha"
```

## Architecture Decision (ADR/C4)

No ADR and no C4 change (CTO ruling): no boundary, actor, external system, data store or access relationship changes; the workflow comment is the record.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Prevent the cancellation (candidate: split the group by github.event_name; the CTO agent rules the design" [brief] | Phase 2 | mapped |
| 2 | "changing its concurrency key (for example splitting the group by `github.event_name`, or keying the comment path on the PR head) needs its own review" [issue #13115] | Phase 3 security review; CTO rulings | mapped |
| 3 | "Note the sibling .github/workflows/cla.yml: check whether it has the same sharing problem." [brief] | Research Insights: it has none | mapped |
| 4 | "check serialization needs: whether the sidecar's writes (R2, comments, statuses, tombstones) are safe if the two event types run concurrently for one PR" [brief] | Research Insights | mapped |
| 5 | "whether two pull_request_target runs (synchronize) of one PR can still cancel a pending run for the newer head" [brief] | Phase 2 head SHA key; Guard 1 row 2 | mapped |
| 6 | "check whether multiple pending issue_comment runs cancelling each other loses evidence" and "decide scope with the CTO" [brief] | Research Insights; Phase 4; ruled out of scope | mapped |
| 7 | "the probable diff is one YAML expression plus a guard test" [brief] | Phases 1 and 2 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `cla-evidence.yml` | "Prevent the cancellation" | asked |
| `concurrency-group.test.ts` and Guard 1 | "one YAML expression plus a guard test" | asked |
| `repo-wide-suites.ts` | — | inferred — justification: `repo-wide-containment.test.ts` fails when a suite that reads outside the app is not listed |
| `test-affected-paths.sh` | — | inferred — justification: review finding; without the edge a workflow-only edit does not select the guard locally |
| Phase 4 comment on #7816 | — | inferred — justification: `wg-when-an-audit-identifies-pre-existing` requires a durable record for a pre-existing defect the research found; CTO ruling |

### Split Assessment

- Subsystems touched: 3 — `.github`, `apps/web-platform`, `scripts`
- Planned files: 4 | Estimated changed lines: 170
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge

- [x] `cd apps/web-platform && npx vitest run test/cla-evidence test/repo-wide-containment.test.ts` passes; `concurrency-group.test.ts` was seen failing against the unchanged workflow.
- [x] `git diff origin/main...HEAD -- .github/workflows/cla-evidence.yml` touches only the `concurrency:` block and its comment: no change to `on:`, `permissions:`, `jobs:`, or any `uses:` line. `git diff --stat origin/main...HEAD -- .github/workflows/cla.yml scripts/pr-fanout-ledger.txt docs` is empty.
- [x] `actionlint -shellcheck= .github/workflows/cla-evidence.yml` (1.7.7, the version pinned in `ci.yml`) exits 0. With shellcheck on it exits 1 before and after the change (pre-existing SC2129 in `Load Doppler secrets`).
- [x] `bash plugins/soleur/test/pr-fanout-ledger.test.sh` passes (it takes over two minutes).
- [x] The Phase 4 comment exists on #7816 and names #7813.
- [x] PR body carries `Closes #13115`.

### Post-merge

- [ ] `pull_request_target` never reads the workflow from the PR head, so this PR's own checks still use the old key. After merge, list `cla-evidence.yml` `pull_request_target` runs created after the merge with conclusion `cancelled` (`gh run list --workflow cla-evidence.yml --event pull_request_target --status cancelled --limit 200 --created ">=<merge time>" --json databaseId,headSha,headBranch,createdAt`); every one must be on a head that a later push superseded, or have a newer run on the same head. An empty list also passes. Does not depend on a production deploy.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO ruled the design, the write-safety question, the scope of comment-versus-comment displacement, the guard, and the follow-up (2026-11-28), and settled the review's dissents the same day. See the spec's `decision-challenges.md`. Legal was assessed as not engaged: no processing, capture predicate or disclosure changes; the dormant gate is recorded on #7816.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
- Do not "tidy" the comment path to `run_id`: guard row 4 rejects it until #7816 settles.
- Concurrency group names are repository-wide; `cla-evidence-timestamp` is the only neighbour and cannot equal a numbered group.
- A prototype of the guard (the `yaml` package, about 40 lines) was run at plan time: the shipped block gave `prt=comment` and `heads`, the new key gave no violations, rows 1 to 9 of the plan-time matrix went red and the swapped-order input passed; rows 10 and 11 were added afterwards.
- The new suite must name `repoRoot` (as `cla-doc-path.test.ts` does) or use at least three `..` hops, or the containment guard reads the manifest entry as stale.
