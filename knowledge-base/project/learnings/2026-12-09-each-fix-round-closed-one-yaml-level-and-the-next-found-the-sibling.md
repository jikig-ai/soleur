---
title: Each fix round closed one YAML level and the next found the sibling one level over
date: 2026-12-09
category: workflow-issues
module: apply-web-platform-infra, registry-host-replace-dispatch, review fix-rounds
tags: [review, fix-round, guard-contract, closed-set, github-actions, escalation]
issue: "#13737, #11488"
pr: "#13826"
---

# Learning: close the whole input surface on the first fix, not the instance the seat named

## Problem

PR #13826 added a static guard and runtime refusals around an un-graded `terraform apply`, and made a registry dispatch gate fail closed. The full 10-seat panel found that the guard pinned how the refusals were *spelled* and not that nothing else could undo them. Every fix round after that closed exactly the instance a seat had named, and the next round found the same class one level over:

| Round | What was closed | What the next round found |
|---|---|---|
| Fix 1 | The bridge step's env keys, `shell:` and `working-directory` | A workflow-level or job-level `env:`, `BASH_ENV` or `defaults.run.shell` |
| Fix 2 | A deny-list of workflow and job env names | Names missing from the deny-list (`XDG_CONFIG_HOME`, `LD_PRELOAD`), an unanchored `ENV` alternative, the coherence step's own keys |
| Fix 3 | Closed workflow and apply-job env sets, step keys on four steps | Job-level `container:`, `services:` and `defaults:`; the host jobs' env; the *main* graded apply's argv (the bridge argv was pinned); ignored `*.tf` files |
| Escalated | Closed job key sets for all three jobs, the main argv pinned, `git ls-files --others` | Verification pass: no P1 or P2 |

Two targeted rounds plus one escalated full panel and one verification pass. In total 38 seat runs.

## Solution

Enumerate the **channels** that reach the guarded property before writing the first fix, and pin each one as a **closed set**, never a deny-list:

- the workflow key set, the workflow env keys and the values the steps depend on (`INFRA_DIR`);
- for each protected job: its key set (this refuses `container:`, `services:`, `defaults:` and any key added later), its env keys and `runs-on`;
- for each protected step: its env keys, no `shell:`, its `working-directory`, its exact script prelude, and the exact argv of every command the guard exists for. That means the main graded apply too, not only the step under review.

One helper (`plugins/soleur/test/lib/pinned-step.ts`) runs the checks for every suite.

Channels that YAML cannot see (`$GITHUB_ENV`, `$GITHUB_PATH`, `BASH_ENV`, `DOCKER_*`) are written down as a residual with an owner (#13829) and are not claimed as covered.

The structural-enumeration seat's channel map (covered / recorded residual / UNCOVERED) was the artifact that ended the treadmill. Run it **before** the first fix, not as the escalation.

## Key Insight

A seat names an instance. The class is "every input that reaches the property", and its shape is a tree: workflow, then job, then step, then argv. A fix that closes one node leaves its siblings open, and the next round finds them at the price of a full round. A deny-list is the same defect in a list: it is a claim about which names matter. For a guard, the first fix should be a closed set at every level of that tree.

The second trap: a command written into a fix brief is a claim until it has been run. `git status --ignored=matching -- ':(glob)*.tf'` prints `!! .terraform/` on the CI tree even when that directory holds no `.tf` file. That alone would have failed the apply of every merge. The fix agent caught it only because it replayed the prelude on a CI-shaped clone.

## Session Errors

1. **Planning:** collision-precheck exit 10 on this branch's own draft PR. Recovery: reported only. **Prevention:** none needed; precheck output names its own PR.
2. **Planning:** a malformed `decision-challenges.md` row. Recovery: CTO ruling, the gate re-ran. **Prevention:** covered by the technical-ruling gate.
3. **Planning:** three premises corrected in-session (the `behind` run-attempt refinement, the empty `gh --jq` list, the apply count). **Prevention:** none; caught by planning's own re-derivation.
4. **Review seats ended without writing their report** four times (structural panel, round-1 pattern ×2, escalated structural partial, verification ×2). Recovery: re-prompted through SendMessage; the pattern seat was abandoned. **Prevention (proposal, not applied):** in the review orchestrator, treat a "completed" notice as liveness only. Check that the report file exists and ends with `WROTE`, and resume the seat before counting it.
5. **EDQUOT on /tmp/claude-1000**, filled by other sessions' scratch folders. Recovery: the operator ruled "delete >2 days untouched"; nothing qualified and the condition cleared. **Prevention:** keep sandboxes under `/var/tmp` (as `soleur-sandbox.sh` does) and logs in the worktree.
6. **`gh issue create` blocked by a hook** twice. Recovery: a milestone plus a `Mandated-By:` line; the body written with the Write tool in a separate step. **Prevention:** write the body file before the `gh issue create` call. The hook reads it at PreToolUse time, so a heredoc in the same command does not exist yet.
7. **CI reds on repo-wide ratchets** (inert-tfvars 6d, the web-1 count, census G2b) that the local suite selection never ran. Recovery: fixed in a972a9dfe1. **Prevention:** already in work/SKILL.md ("A file-selected suite set cannot see a repo-global ratchet"). After any edit to `apply-web-platform-infra.yml`, run the inert-tfvars, web-hosts-generic and privileged-tier census suites too.
8. **My own wording change broke T15 and T5b.** Recovery: the test anchors were updated. **Prevention:** grep the tests for the exact message text before rewording a refusal.
9. **Timeouts:** the privileged census needs more than 300 s locally. Recovery: re-run with a 900 s timeout. **Prevention:** give that suite `timeout 900`.
10. **The plugin-root `review-scan-gate.sh` (109 commits stale) refused.** Recovery: ran the worktree copy. **Prevention:** in a worktree, run review and ship scripts from `plugins/soleur/...` inside the worktree, never from the bare root.
11. **Fix-round treadmill (this learning).** Recovery: escalated panel, then closed sets at every level. **Prevention (proposal, not applied):** in `review/references/risk-tier-and-fix-rounds.md`, make the first fix of a guard-shaped finding run the structural-enumeration channel map and close every level as a closed set. Do not wait for the escalation to do it.
12. **A command prescribed in a brief would have failed every merge.** Recovery: the agent tested it and substituted `git ls-files --others`. **Prevention:** before a brief prescribes a shell command for a CI step, run it once against a CI-shaped tree.
13. **`lint-bot-statuses` went red** on a review note quoted in the plan. Recovery: wrapped it in `<!-- lint-infra-ignore -->`. **Prevention:** wrap quoted review records in plans in `lint-infra-ignore` from the start.
14. **Commit-message overclaims** ("trap beside first mktemp", "%q every raw preflight value"). Recovery: corrected in the PR body. The PINNED line was fixed in fddd9b3b47. **Prevention:** a commit subject that claims "every" needs the grep that proves it.
15. **A Python replace asserted the wrong count and stopped mid-run.** Recovery: re-ran on the remaining files. **Prevention:** count every file first and write only when all counts match.

## Tags
category: workflow-issues
module: review fix-rounds, apply-web-platform-infra
