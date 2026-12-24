# Decision Challenges: #12158 D2-3 PR 2 cleanup, drop the leftover flip-read target (Ref #12158)

Branch `feat-one-shot-12158-flip-read-target-cleanup`. Written during planning, 2026-12-24. Rulings C1 to C27 of PR #14562
(`knowledge-base/project/specs/archive/20261223-210324-feat-one-shot-12158-flip-read-cutover-pr2/decision-challenges.md`) stay in force.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 Record in `apply-web-platform-infra-job-rationale.md` | technical | Ruled by CTO agent, 2026-12-24: no edit - the #12878 paragraph was a record of a note that already lived in that runbook; the #12158 note lived in the workflow and leaves with its line, and the paragraph already states the general pattern. |
| D2 Runbook "Revert rule" step 1 | technical | Ruled by CTO agent, 2026-12-24: leave unchanged - it was written for the state after this PR (C24) and stays true. |
| D3 Runbook paragraph "If PR 2's merge apply did not delete the repo secret" | technical | Ruled by CTO agent, 2026-12-24: replace it with the short record quoted in the plan, which also covers a recreated secret and says that no alert names it - its condition cannot occur, its repair cannot work once the `-target` line is gone, and the paragraph above it warns about recreation. Dissent recorded: deleting the paragraph is the smaller diff. |
| D4 Nine sentences that say "gone once the merge apply has logged the destroy" | technical | Ruled by CTO agent, 2026-12-24: leave all nine and list them in the PR body - each states a condition that is now met, so none reads false, and editing `.tf`, `.sh` and `.c4` files would widen a four-line PR. |
| D5 Does C8 stand, given that the leftover line would also flag a recreated secret | technical | Ruled by CTO agent, 2026-12-24: C8 stands, drop the line and the census entry - recreating the secret takes a run that the runbook forbids, the line detects it but does not prevent it, and the token key is already branch-reachable through the Tier-A state until #14331. Dissent recorded: this loses the only loud signal; a recreated secret could stay readable until someone runs the check or reads the drift report, and the PR body says so. |
| Merge of this PR | technical | Ruled by CTO agent, 2026-12-24: the merge is an ordinary merge, not under the owner's typed-go hold, provided all of these hold; if any fails it needs the owner's go - the secret is already gone from state and two later push applies planned No changes with the -target still present. |
| D7 Eviction in the shared apply concurrency group | technical | Ruled by CTO agent, 2026-12-24: check all six workflows of the group before enqueueing, and if our run is evicted read the first later successful push run instead of re-running - push applies plan the whole of `main`, so a later one covers an evicted one, while an evicted dispatch or acked push is really lost. |
| R1 Queue entry that joins behind an acked PR (S1, CQ-1) | technical | Ruled by CTO agent, 2026-12-24: keep the place when the later entry cannot share our push, decided by the queue's build limit and the entry's state, and put the rule in `apply-web-platform-infra-job-rationale.md` - at build limit 1 an entry behind ours gets no checks until ours has landed. The earlier third fact, a separate Terraform root, was no protection. Dissent: a strict reading dequeues on any qualifying entry, because GitHub does not document this grouping as a guarantee. |
| R2 Dissent from D1 (F1) | technical | Ruled by CTO agent, 2026-12-24: D1 upheld, with its scope stated: it bars a second record of the flip-read cleanup, not the R1 edit to another paragraph of the same file - this cleanup is recorded in `infra-credential-tiers-8209.md`. Dissent: the #12878 cleanup did write its own record there. |
| R3 Runbook paragraph (SEC-1, SEC-2, F2, AS-1 to AS-3) | technical | Ruled by CTO agent, 2026-12-24: adopt the replacement text with a check that cannot pass when `gh` fails, an action for a displaced or failed repair apply, and one for a secret outside Terraform state - the borrowed check printed a passing `0` on a failed read. Dissent: longer than D3 intended. |
| R4a TDR-1 stale census entry or target | technical | Ruled by CTO agent, 2026-12-24: accept without an issue - it does nothing alone, and the repo carries targeted but undeclared lines on purpose. The four #8714 entries belong to #9080 item 1. |
| R4b TDR-2 untested half of G4f | technical | Ruled by CTO agent, 2026-12-24: attach to the arm-token revoke PR of #12158 - that PR adds two `INTENDED_DESTROYS` entries and has to measure the floors again anyway. |
| R4c SEC-2b drift report cut before refresh lines are dropped | technical | Ruled by CTO agent, 2026-12-24: attach to #13337 - it edits the scrub directly after that line, so one PR and one fixture cover both. |
| R5 Relay rollback text (PR-1) | technical | Ruled by CTO agent, 2026-12-24: leave the script alone, name it in the PR body and add it to the arm-token consumer PR's list on #12158 - the text fails safe and the file is outside merge condition 1. |
| R6 C8 condition (F5) | technical | Ruled by CTO agent, 2026-12-24: C8 is satisfied - run 51562837430 logged the destroy and run 51582250838 is the G7 rehearsal, which passed. |

"These" in the merge row are the five merge conditions in the plan's pre-merge acceptance criteria. The plan cites that row as D6.

Rows R1 to R6 answer the review panel on `4d6d28a64c` (8 seats, no P1). Rejected on evidence: F3 (the one-day certificate is in
`inngest-host.test.sh`, as #14614 says) and F4 (that `-target` is typed by hand after a PR 2 revert).
