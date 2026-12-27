# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-25-chore-inngest-arm-token-consumer-removal-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-12158-arm-token-consumer-20261225T105944Z
- cto_spawns: recorded in decision-challenges.md

### Errors
None blocking. Reduced review fan-out (5 agents instead of the full deepen set). No test suites were run while planning. The Doppler rejection text was measured with a made-up token only, never with a revoked real one.

### Decisions
- Premise holds: op=rollback and op=resume pass only the cutover write token; nothing reads the exported arm token.
- Write-token check outcomes: exit 3 empty, exit 4 rejected, exit 5 unverified, exit 0 success.
- Two suites the brief did not name must change: the replace preflight suite and the grep-q-pipe-guard suite.
- The fail-closed hold check goes in its own later PR; this PR carries text only.
- Ordinary merge if the five CTO conditions hold just before arming.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan and the planning agents.

## Merge freeze on main (peer request)

- Received 2026-12-25T11:09Z from the "Admin Server/Bastion Epic" session, for PR #14397 / #14398 (epic #9421). Up to about 5 hours, until that session says it is over.
- Until then: no gh pr merge, no auto-merge arming, no dispatch of apply-web-platform-infra, apply-deploy-pipeline-fix or cutover workflows. Coding, pushes and PR checks are fine.
- Before arming #14686: confirm the freeze is over, then re-read the newest main infra apply.

## Operator Constraints
- constraint: No relay stage, not even a plan, without my go quoting the exact command.
- constraint: Any host replace, op=resume, op=rollback, arm-token revoke or workflow dispatch needs my typed go naming the exact command. A menu pick is not authorization. No standing delegation is in force, and all earlier goes are used up.
- constraint: Until the blocks are gone nobody runs `doppler configs tokens revoke` or `gh secret delete`.
- constraint: Both Terraform resources, both -target lines and the repo secret stay. The plan must read 0/0/0; change nothing that renders into user_data. Merging it must not itself revoke the token.
- constraint: V4 is out of scope (#14448): do not add the infra-credentials loader to any apply workflow on.push.paths. #14449 is separate too.
- constraint: Never re-run an apply run from before bf5d0914a7: it would recreate the deleted secret.
- constraint: Leave other sessions' worktrees alone.
- constraint: Always export PU_TIERB=0 for local test runs.
- constraint: PRs use Ref, never Closes, for #12158, #9927 and #10390.

## Review phase

- 2026-12-25: panel of 12 seats on 13e95f74f8, 0 P1. The CTO agent ruled R1 to R11 (`decision-challenges.md`); all fixes are in one fix round.
- For the revoke PR: remove the arm token from the "Credentials." line of the LUKS key restore (`inngest-luks-cutover-6894.md`). It does not silence the #12229 probe; the cleanup PR does.
- 2026-12-25, fix round 1 (range 13e95f74f8..3a60466d93, 12 seats): 0 P1, 3 P2, all in documentation text; no finding contradicts a ruling. All were fixed inline. The recovery order now also covers a waiting or pending run, the workflow that starts an apply by itself, a replace that fails half way, and a stop after one replace. The `rc 0` message of R2 now says to dispatch once more, as the runbook already did.
- Declined from the first round: GH-3 (short provenance labels in comments; `git blame` has them) and TD-6 (print the captured output of an older row that went red once under load; not touched by this PR). S7 needs no change (R5).
- For the `hold` check PR: the hold lookup in `tests/scripts/lib/inngest-host-replace-gate.sh` and in `apps/web-platform/infra/inngest-bootstrap.sh` (an image input).
- `inngest-host.test.sh` was red on this machine and on `origin/main` alike: a one-day certificate was made and checked in the same second. This PR adds a two-second wait to that row; no other change to the suite.
- Correction to the fix round 1 line above: one finding, DEC-1, did question a recorded decision (the ADR-241 entry of 2026-12-17). The entry stays as it is, and the entry of 2026-12-25 corrects it.
- 2026-12-25, fix round 2 (range 3a60466d93..796ca32013, 12 seats): 0 P1, 1 P2 (reported by agent-native and architecture and structural; P3 at data-integrity): the lock check in the recovery order missed workflows that start an apply from outside the lock group. The check now finds them by their dispatch line, names the one that dispatches from a script, and runs again at Terraform's prompt. The P3s are fixed too, except two with a reason: the date stamps in two test comments are correct as measured, and "six more workflows" in R1 is right (the seat counted another concurrency group).
- 2026-12-25, verification pass on 07bb1cd006 (1 seat): 0 P1, 1 P2, 2 P3, all in runbook sentences that fix round 2 added. The P2: waiting at Terraform's prompt until another run ends, and then answering yes, applies a stale plan. Class fix: step 3 of the recovery order is now one ordered list (3a to 3e) with one next step per outcome. The fix comes after the verification pass, so a full panel follows (`fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`).
- 2026-12-25, full panel on a5e14b55fb (12 of 12 seats, fix range 13e95f74f8..a5e14b55fb): 0 P1, 1 P2, 8 P3. The P2: the check at Terraform's prompt did not show a run that started and ended after the first check. It now lists runs that ended after a start time; tested with a current start time (prints nothing) and an earlier one (prints four ended runs). Fixed too: auto-merge and the merge queue in the stop, a queued or half-failed replace in the blank-volume text, a failed read, `errored.tfstate` in `.gitignore`, and one test row (only the export and check steps name the write token). No change: the round labels in the commit subjects ("the first fix round found" names the round that found the gaps).
- 2026-12-25, second full panel on c92a80c629 (12 of 12 seats, same fix range): 0 P1, 1 P2, and P3s for the same defect from seven other seats: the start time of the check was never printed, and Terraform's prompt holds the first terminal, so the second look always ran without it. The runbook now prints the value, says to set it in the second terminal, and the loop refuses to run without it. Tested without a value (refused), with an old one (lists ended runs) and with a fresh one. The second P3 was the test count in the PR body (now 1070).
- 2026-12-25, QA on 1b878f970d: the plan's test table and the affected gate. Three repo-wide ratchets were red because of this diff (credential census, fixture write sites, knowledge-base consumer baseline); fixed in f66164898d. Learning: `knowledge-base/project/learnings/2026-12-25-draft-ci-hid-three-ratchets-again-because-i-kept-stopping-the-one-run-that-shows-them.md`.
