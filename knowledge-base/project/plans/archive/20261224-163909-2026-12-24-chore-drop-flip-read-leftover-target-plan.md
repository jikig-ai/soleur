---
title: "chore(infra): drop the retired flip-read repo secret's leftover apply target"
type: chore
date: 2026-12-24
slug: chore-drop-flip-read-leftover-target
branch: feat-one-shot-12158-flip-read-target-cleanup
issue: 12158
lane: cross-domain
brand_survival_threshold: none
---

# chore(infra): drop the retired flip-read repo secret's leftover apply target

Ref #12158 (never `Closes`: the arm-token work stays open there). Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

PR #14562 (`bf5d0914a7`) removed the flip-read repo secret from Terraform and kept one bare `-target` line, so that its own
merge apply would plan the delete. That apply destroyed the secret (run 51562837430, 2026-12-24: 0 added, 0 changed,
1 destroyed), and the plan-only rehearsal passed (run 51582250838). This PR removes the leftovers: four lines in two files,
one runbook paragraph that they make wrong, and one learning file.

**It plans no destroy and needs no `[ack-destroy]`.** The two push applies after the destroy (51570862077 and 51579370509)
still carried the line and planned "No changes". Removing a target can only shrink a plan. Do not add an ack: it would cover
every destroy in the same push.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A broken line continuation in the plan command would make the next infrastructure apply fail before it changes anything.
- **If this leaks, the user's data is exposed via:** no new route. The secret is already gone, and no credential, permission or delivery path changes. One residual, accepted in ruling D5: if a forbidden re-run of an old apply creates the secret again, no alert names it. Today the next infrastructure merge would stop red. Afterwards the secret could stay readable from any pushed branch until someone runs the check in the runbook or reads the general drift report (#10835).
- **Brand-survival threshold:** `none`
- `threshold: none, reason: the workflow edit removes a target for an address that is in neither the configuration nor the state, so no apply does anything different.`
- **Threshold decision (challengeable):** `none`, not `single-user incident`, because no user-facing surface, credential or host is touched.

## Research Insights

**Premise validation (2026-12-24).** #12158 is open. Both triggers are recorded there. `gh secret list` no longer shows the
name. The branch contains `bf5d0914a7`. The only open PR for this step is this branch's own draft, #14647.

**Property list.** P1: the apply names no address that does not exist. P2: the census tolerates no destroy that has already
happened. P3: no runbook instruction depends on a line that is gone. P4: the lessons of #14562 are findable.

**Cut list.** A new record in the rationale runbook (D1), a tense pass over sentences that are still true (D4), and any new
guard or test: none buys a property above.

**No test pins the removed text.** Read, not run: the census counts check rows, not dict entries or targets. Its row G4c looks only
at blocks that the merge base declares, and `main` no longer declares this one. `terraform-target-parity.test.ts` starts from
declared resources. The workflow size gate is an upper bound. No mutation row anchors on the removed lines.

**Rulings.** D1 to D7 in `knowledge-base/project/specs/feat-one-shot-12158-flip-read-target-cleanup/decision-challenges.md`;
C1 to C27 of PR #14562 stay in force.

**Reviews folded in.** Plan review and the deepen pass ran as one round with two seats (simplicity, and correctness with flow gaps). They
changed the D3 text, the eviction handling, the ack check and the criteria. The full agent fan-out of `soleur:deepen-plan` was not run, because
the change is four deleted lines.

**Precedent.** #13334 (after #13218) and #12306 (after #12268) each removed the target lines and census entries in one PR.

**Community overlap.** None found. No stack skill applies: no TypeScript or React file changes.

## Files to Edit

1. `.github/workflows/apply-web-platform-infra.yml`, 3 deletions and no insertion:
   - the two comment lines above `run:` that start "The flip-read repo secret's `-target`" and end "No comment may go INSIDE the list." Keep the next line, `# Rationale: … §MAIN plan step`: it is older than #14562.
   - `-target=github_actions_secret.doppler_token_inngest_flip_read \`. Its neighbours stay, and so does `-target=doppler_service_token.inngest_flip_read \`.
2. `tests/scripts/test-infra-privileged-tier-census.sh`, 1 deletion: the `"github_actions_secret.doppler_token_inngest_flip_read": "#12158 D2-3 PR 2",` entry of `INTENDED_DESTROYS`. The four `#8714` entries and the name in `REPO_SCOPED_PRIV` stay.
3. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: replace the paragraph from "**If PR 2's merge apply did not delete the repo secret**" through "A `manual-rerun` dispatch cannot carry an ack." with the text of ruling D3:

   ```text
   **PR 2's merge apply deleted the repo secret** on 2026-12-24 (run 51562837430), and a follow-up PR removed its `-target`
   line and its census `INTENDED_DESTROYS` entry. If an old run creates it again, no alert names it: the 12-hour drift check
   only lists it in the general drift report. After such a run, the command in step 2 of the Revert rule must print `0`. If it
   prints `1`, a PR must restore the bare `-target` line and carry `[ack-destroy]` alone on a line of a commit body, on a new
   owner go. A PR that also deletes the resource block (PR 2 landed again after a revert) needs the census entry too. The ack
   counts only for that one push, and a `manual-rerun` dispatch cannot carry it.
   ```

   "Revert rule" step 1 is not edited (D2).

## Files to Create

`knowledge-base/project/learnings/2026-12-24-<slug>.md`, one file in the current root-level form (`title`, `date`, `category`,
`module`, `tags`, `issue: 12158`, `pr: 14562`; then Problem, Solution, Key Insight). Source, on this machine only:
`/data/git-repositories/jikig-ai/soleur/.soleur/runs/feat-one-shot-12158-flip-read-cutover-pr2-20261222T211144Z/closeout-notes.md`. Two lessons:

1. **The merge-queue gate had no usable rule for a PR that joins after ours.** G6 said: read every entry, and if a check
   fails after enqueueing, dequeue and start again. PR #14613 touched an apply push path and joined behind us, twice. The
   literal rule dequeues each time and may never end. A ruling settled it by asking what the late entry could change: it was
   behind us, had no build, and its files belong to a separate Terraform root and state. The push then carried our one commit.
   State the queue settings measured on 2026-12-24 (`maximumEntriesToBuild` 1, `maximumEntriesToMerge` 3) and the recorded
   dissent (a strict reading dequeues). Extend, do not repeat, `2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`.
2. **Four local red suites were the state of the host, and each was proven by removing the cause:** a live process with
   id 4242 (616 passed, 0 failed in a fresh process namespace), `gitleaks` in `PATH` matching a grep for `leak`, ShellCheck 0.12.0
   against CI's own version, and a one-day certificate checked in the second it was made. Link the general class to
   `workflow-patterns/2026-11-07-a-cleanup-pr-owes-its-counts-to-the-merged-tree-and-its-premises-to-a-fresh-read.md`.

## Test Defects

**Main session's decision, 2026-12-24: nothing to file.** It counts the items in the close-out notes as covered by #14614, #14506,
#14557, #14559 and #13330. The planning search also found #14644 for the scratch-residue leaf. For the record, that search found no
issue that names two items, both seen only on a loaded host and green alone:

- web-platform tests that scan the source tree and pass the 16 s limit: `runtime-resume-route.test.ts`, `c4-render-argv-fixture.test.ts`, `sentry-credential-vend-refused-alert-op-contract.test.ts`, `sentry-no-text-block-alert-op-contract.test.ts`;
- `plugins/soleur/test/opencode-npm-package.test.ts`, which passed its 5 s limit (5.2 s).

## References Checked

**Made wrong by this PR, and fixed here:** `infra-credential-tiers-8209.md:1590` (the paragraph above).

**True as written, left alone, listed in the PR body.** Each states a condition that is now met:

- The D4 class, nine places with the `.tf` header below: `infra-credential-tiers-8209.md:1364`; `inngest-server.md:205` and `:331`; `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh:16`; `tests/scripts/test-infra-privileged-tier-census.sh:994`; `knowledge-base/engineering/architecture/diagrams/model.c4:1074` (and its generated JSON); ADR-241:1816; ADR-282:721.
- Also: `infra-credential-tiers-8209.md:1565` (D2), ADR-241:1821 and ADR-282:705.

**For the arm-token PR (step 2 of #12158), which owns the `.tf` comment leftovers:** `apps/web-platform/infra/inngest-flip-read-token.tf:15-17`,
"Once the merge apply of PR 2 of #12158 has logged the destroy of the repo secret". True, but it reads as if still pending.

**Still correct and needed:** `infra-credential-tiers-8209.md:1505`, a second `-target` typed by hand after a revert.

## Observability

No new signal. The existing ones cover this change.

```yaml
liveness_signal:
  what: the push apply of apply-web-platform-infra.yml that this merge starts
  cadence: per merge that touches the apply's push paths
  alert_target: ops email from the notify-apply-failure job
  configured_in: .github/workflows/apply-web-platform-infra.yml
error_reporting:
  destination: GitHub Actions run log and the ops email
  fail_loud: the terraform plan step exits non-zero with an ::error:: line
failure_modes:
  - mode: the plan command breaks after the line is removed
    detection: the push apply is red before it applies anything
    alert_route: ops email from notify-apply-failure
  - mode: an old run creates the repo secret again
    detection: listed in the 12-hour drift report; no alert names it (accepted, ruling D5)
    alert_route: the standing drift issue
logs:
  where: GitHub Actions run logs
  retention: the repository's Actions log retention
discoverability_test:
  command: git grep -hcF target=doppler_service_token.inngest_flip_read -- .github/workflows/apply-web-platform-infra.yml
  expected_output: "1"
```

## Open Code-Review Overlap

None (open `code-review` issues checked against the three edited files).

## Implementation Phases

1. Make the three edits and write the learning file.
2. Run the census suite locally with `export PU_TIERB=0`, then the affected gate. CI's required `test` check on the pushed head decides.
3. Ship. The PR body uses `Ref #12158`, carries the "true as written" list and names the D5 residual. Check the merge conditions below, then merge (ruling D6).
   Before enqueueing, no run may be queued, pending, waiting or in progress in the concurrency group `terraform-apply-web-platform-host`
   (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `cf-lb-overlay.yml`, `inngest-provision-rehearsal.yml`,
   `inngest-key-rotate.yml`, `key-rotate.yml`): the group keeps one pending run, and ours would evict it. If it is busy, wait. If we evict a
   run anyway, record its ID; if it was a dispatch or carried an ack, report it and do not dispatch it again.
4. After the merge, watch the push apply that the workflow edit itself starts. If a later merge evicts it, do not re-run or dispatch: read the
   first later successful push run that contains the merge commit. If it is red, follow `apply-web-platform-infra-red-run.md`.

**Holds.** No relay stage, host replace, `op=resume`, `op=rollback`, token revoke or workflow dispatch. Never re-run an apply run from
before `bf5d0914a7`. Do not add the infra-credentials loader to any `on.push.paths`. Leave `.worktrees/owner-12158-tierb-seed`
and all other worktrees alone. Never run `worktree-manager.sh cleanup-merged`.

**Skipped sections.** Encryption posture, guard contract, infrastructure and ADR/C4: the PR only deletes code, adds no
resource, store, connection or guard, and changes no architectural decision.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "drop the leftover `-target=github_actions_secret.doppler_token_inngest_flip_read` line and the two-line note above that step" | Files to Edit 1 | mapped |
| 2 | "drop the matching INTENDED_DESTROYS entry; KEEP the token resource, its own -target line, the output, and the name in REPO_SCOPED_PRIV" | Files to Edit 2 | mapped |
| 3 | "update tense only if it now reads false, and record this retirement in apply-web-platform-infra-job-rationale.md only if the precedent (#12878 paragraph) calls for it" | Rulings D1 and D2: no edit | mapped |
| 4 | "one learning file capturing the learnings … and list its unfiled test-defect items for filing after a duplicate search" | Files to Create; Test Defects | mapped |
| 5 | "It must plan no destroy and needs no ack-destroy." | Overview; acceptance criteria | mapped |
| 6 | "Also grep for every other reference that becomes false … and list them with file:line." | References Checked; Files to Edit 3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Edit 1 and 2, Files to Create | asks 1, 2 and 4 | asked |
| Files to Edit 3 | — | inferred — justification: this PR makes the paragraph's repair impossible to follow (ruling D3) |
| Phases 3 and 4, merge conditions and the watch on the push apply | ask 5 | asked |

### Split Assessment

- Subsystems touched: 3 — `.github`, `tests`, `knowledge-base`
- Planned files: 4 | Estimated changed lines: 80
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Test Plan

no-test-scenarios: the change removes one Terraform target and one census entry and has no user interface or API. The
census and target-parity suites, the affected gate and the commands below are the checks.

## Acceptance Criteria

### Pre-merge

- [x] `git diff --numstat "$(git merge-base origin/main HEAD)" HEAD` shows `0 3` for the workflow and `0 1` for the census file (evidence for condition 1).
- [x] `git grep -c 'github_actions_secret.doppler_token_inngest_flip_read' -- .github tests` prints nothing.
- [x] `git grep -c 'target=doppler_service_token.inngest_flip_read ' -- .github/workflows/apply-web-platform-infra.yml` ends in `:1`.
- [x] The learning file exists, the runbook no longer contains "If PR 2's merge apply did not delete the repo secret", and the PR body says `Ref #12158` with no closing keyword.

**Merge conditions (ruling D6).** With all five true this is an ordinary merge. If any one fails, the merge needs the owner's go.

- [x] 1. The diff holds only the `-target` line, its note, the census entry, docs or runbook text, and learnings. No `.tf` file.
- [ ] 2. The newest push apply on `main` covers all infrastructure commits, and shows "No changes" and 0/0/0 in both apply stages.
- [ ] 3. No other infrastructure PR is ahead in the merge queue. Recheck condition 2 if one lands.
- [ ] 4. No commit message and no PR body has `[ack-destroy]` alone on a line. This prints `clean`, and the same filter over a non-empty PR body does too. It also refuses the skip token, which would suppress the post-merge apply:

  ```bash
  git fetch origin main && msgs="$(git log --format=%B origin/main..HEAD)" && [ -n "$msgs" ] \
    && ! tr -d '\r' <<<"$msgs" | grep -xF -e '[ack-destroy]' -e '[skip-web-platform-apply]' && echo clean
  ```

- [ ] 5. Required checks, review and the arm check pass, and the merge is pinned with `--match-head-commit`.

### Post-merge

- [ ] The merge's own push apply reads 0 added, 0 changed, 0 destroyed in both apply stages. If it was evicted, the first later successful push run that contains the merge commit plans nothing for `github_actions_secret.doppler_token_inngest_flip_read`; other changes there belong to other commits.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO ruled D1 to D7 on 2026-12-24 and confirmed that the merge starts a production apply that plans no change for this address and needs no ack.

Product, Legal, Finance, Marketing, Sales, Support and Operations: no implication. No user-facing file, regulated data or cost changes.
