# Decision challenges — PR #13974 (proposal 12, unpushed gate after the remote branch is gone)

Forks raised by the review panel on 8b20738e85. Each was routed to the CTO agent; none was put to the operator.

## F1 — may the inconclusive allow fire while local commits are unpushed?

Raised by security-sentinel SS-2, git-history HIST-2 and test-design G3.

- **Class:** technical
- **Ruled by CTO agent, 2026-12-11:** option (a). Keep the allow, but only when `git rev-list origin/<b>..HEAD --count` returns exactly `0`. The count fails closed: an error or empty output denies; it is never read as `0`. When commits are unpushed, deny with the count, say the remote branch is gone, and give the recovery: cherry-pick onto a new branch cut from origin/main, and never push the old name.
- **Rejected:** (b), moving the stdin-shell arm to the definite class. It departs from Guard 4 and buys nothing once the count gate exists. (c), checks on `branch.<b>.merge` and `pushurl`. The hook already assumes `origin/<branch>` everywhere, so adding them to one arm would be inconsistent and would close no real path.

## F2 — pre-merge-rebase.sh can push a squash-merged branch back to origin

Raised by architecture-strategist A2. Pre-existing and outside the diff.

- **Class:** technical
- **Ruled by CTO agent, 2026-12-11:** option (a), fix inline in this PR. It is the same harm one hook over, and the fix is two files and well under 100 lines, so the cost-of-filing gate applies. Ruling S1 split work across hooks for scope; it does not cover leaving this harm open. **Condition:** write the failing row in `.claude/hooks/pre-merge-rebase.test.sh` first. If that row cannot reach the push, record that the bug was not reproduced and drop the fix.

## F3 — ship-kb-archive-gate.sh asks for a fetch that can never succeed

Raised by architecture-strategist A3.

- **Class:** technical
- **Ruled by CTO agent, 2026-12-11:** option (a), a message-only fix inline. Name the deleted-branch case: there is nothing to merge, so run post-merge steps from origin/main. Keep the hatch text. No probe is needed.

## F4 — the wording of the recovery command

Raised by code-quality CQA-4 and architecture-strategist A7.

- **Class:** taste
- **Ruled by CTO agent, 2026-12-11:** use the canonical form from ship/SKILL.md (After merge, step 2): `git fetch origin main && git -C "$(git rev-parse --git-common-dir)/.." worktree add --detach .worktrees/postmerge-<PR> origin/main`. Add one clause for a PR closed without merging: push the work under a NEW branch name and open a new PR. Add no GitHub API call to the hook to tell the cases apart.

## F5 — the pruned tracking ref (fix round 1)

Raised by six of eight fix-round seats (security, architecture, git-history, pattern, test-design, structural enumeration; simplicity as a lead). `cleanup-merged` runs `git fetch --prune`, which deletes the stale `refs/remotes/origin/<b>` for every worktree.

- **Class:** technical
- **Ruled by CTO agent, 2026-12-11 (fork A):** option a1. pre-merge-rebase.sh also probes when `git config --get branch.<b>.merge` is exactly `refs/heads/<b>` (only `git push -u` writes it; prune leaves it). Write a failing T-GONE2 row first (push -u, delete the remote branch, fetch --prune, assert origin/<b> is not recreated). Residual: a branch pushed without `-u` and then pruned.
- **Ruled by CTO agent, 2026-12-11 (fork B):** option b1. The unpushed gate keeps its pre-existing pass-through when the tracking ref is absent. After a squash merge no ref marks the branch's commits as delivered, so a post-prune count would call every merged commit stranded. Document the residual in the header and a fixture comment, and pin the pass-through with a row.
- **Ruled by CTO agent, 2026-12-11 (fork C):** option c2. No shared helper in this PR. File one follow-up naming `.claude/hooks/lib/`, a `remote_branch_state -> gone|present|unknown` interface, the six bounded-timeout copies and the fork A condition.
- **Ruled by CTO agent, 2026-12-11 (fork D):** option d2. Count `git rev-list --count HEAD --not --remotes=origin` inside the ref-gone arm, and make the "could not be counted" hint `git log HEAD --not --remotes=origin`. Ruling F1's fail-closed reading still applies.

## F6 — the review-gate deny in state L still advises a push (ship advisor consult)

Raised by the ship Phase 5.5 completeness advisor. In `pre-merge-rebase.sh`, `_state` is read only for a numbered `gh pr merge` (state O). A target-less merge from the checkout of a squash-merged branch with no review evidence therefore keeps the default advice (trailer, `git push`, re-issue), and the deleted-branch probe runs only after this deny.

- **Class:** technical
- **Ruled by CTO agent, 2026-12-11:** option (b), defer to #13995 and ship #13974 as is. The fix there: call `remote_branch_state` in state L before the review gate; on `gone`, blank `_where` and `_advice` and use the non-OPEN `_tail` wording; add a row for state L with the origin branch gone and no review evidence, asserting the deny names neither `git push` nor `re-issue gh pr merge`. Rationale: the gap is advice text whose worst outcome is a recoverable stray branch on origin (no user data, no production effect). It needs a merged branch with no review evidence, or only a code-review issue, which the open-only PR lookup cannot find. A fix after the verification pass costs a full escalated panel and moves a network read in front of the deny.
- **Rejected:** (a) fix now, for the cost above. (c) reword the state-L deny only: it is still a hook-string edit that escalates the same way, and it warns without fixing anything.
- **Dissent:** this leaves a hole in the PR's own promise not to push a merged branch. Flip to fixing now if a session shows a target-less merge hitting this deny on a merged branch.
