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

## F6a — amendment to F6's prescribed fix (review fix round 3)

- **Class:** technical
- **Challenge:** a fix-round seat found F6's prescription inconsistent with the hook. The non-OPEN `_tail` interpolates `$PR_HEAD_NUMBER` and `$_state`, both empty in state L, so it would render "PR # is , so". It also contains "do not re-issue gh pr merge for it", so the prescribed absence row would fail against the prescribed fix. And blanking `_where` does nothing in state L, where it is already empty.
- **Ruled by CTO agent, 2026-12-11:** amend. The fix stays deferred to #13995. The fix there: in state L (no `PR_HEAD_OID`, no `PR_HEAD_NUMBER`), before the review-gate deny is built, call `remote_branch_state` on `CURRENT_BRANCH`. That is the `.claude/hooks/lib/` helper #13995 introduces under fork C; it does not exist yet, and today the gone check is the inline `ls-remote --exit-code` probe. Call it only when the branch has an origin upstream (the same tracking-ref-or-`%(upstream)` predicate as the deleted-branch probe), so a never-pushed branch keeps today's advice. On `gone`, set `_advice` to empty and set `_tail` to a state-L wording that names the branch and no PR number or state: " origin/$CURRENT_BRANCH no longer exists, so its PR merged or was closed and there is nothing left to merge from this checkout: do not push $CURRENT_BRANCH (a push recreates it on origin) and do not re-issue gh pr merge from here. Run post-merge steps, or the merge of another PR, from a fresh worktree on origin/main." Do not reuse the non-OPEN `_tail`. On `present` or `unknown`, keep `_tail` and `_advice` unchanged. Add two rows to `pre-merge-rebase.test.sh`. Row one: state L, origin branch gone, no review evidence. It asserts the deny keeps `rf-never-skip-qa-review-before-merging` and carries the new tail with the branch name, and that the reason contains none of `then git push`, `then re-issue gh pr merge`, `Run the trailer script and the push` or `emit-review-trailer` (the F5 row's form plus the re-issue clause). Row two: state L, origin branch present, no review evidence. It asserts the default "as its own command, then git push, then re-issue gh pr merge" wording is still emitted.
- **Rationale:** F6 as written prescribed a fix whose own test fails and whose message renders empty fields. Anchoring the message on the branch name, and asserting the absence of each `then …` clause, matches the existing F5 row.

## G1-G12 — escalated panel over 8b20738e85..c422e0bbbc (2026-12-13)

Raised by the nine escalated seats (0 P1/P2 by the repo rubric; structural-enumeration's seat-rule "P1"s regraded P3). Full prescriptions: #13995 comment 7670958115.

- **Class:** technical (G9 taste).
- **Ruled by CTO agent, 2026-12-13:** no branch change at the time. Hook-behaviour gaps deferred to #13995 with fixes and rows: G2 (probe predicate from `branch.<b>.remote`/`.merge`; F5's "only `git push -u` writes it" was wrong), G3 (branch name from `symbolic-ref -q HEAD`), G4 (exact-line `ls-remote` match), G6 (amends F6a: gate on `-z "$PR_HEAD_OID"` alone), G8 (`--no-merges` cherry-pick advice), G10 (other hooks' push advice as helper callers), G11/G12 (comment and row hygiene). G5 and G9 dropped. G12 row 8 filed as #14076. Named residuals: G3, M3 (state-O race), M6/U6/K3 (guards key on origin's ref, not merged state).
- **Fold-in rule (applied):** if anything else forced a commit before merge, G1, G7 and G12 rows 1, 2, 5 go into it. The ready-run CI reds forced one, so they are in it: G1, an inconclusive deleted-branch probe (rc other than 0 and 2) now skips the sync with its own note (T-GONE3/3b flipped; T-GONE3c pins rc 0 keeping it); G7, the non-OPEN arm clears `_notes` and a CLOSED PR gets ruling F4's NEW-branch clause (T-PR19b updated, T-PR19c, T-PR19d); G12 rows T-GONE4 (dirty tree on a gone branch) and T-GONE5 (upstream origin/main, never pushed, not probed). G12 row 5 is the panel's M11: T-PR19c (MERGED + origin/main fetch failing) plus T-PR19d (state-less PR JSON, which kills the surviving `!= "-"` mutant). G12's other rows stay deferred (G11/G12 hygiene above; row 8 is #14076).
- **Dissent:** G1 was the one gap where the hook itself pushed; the fold-in closes it.

## H1 — the T-merged-10 impostor tag vs the battery tag-authorship ledger (CI-red fix, 2026-12-13)

`scripts/battery-tag-authorship.test.sh` (ADR-207) flagged T-merged-10's deliberate `git tag` inside its mktemp fixture; the exemption ledger was at its ceiling (16).

- **Class:** technical
- **Ruled by CTO agent, 2026-12-13:** option (b). Raise the ceiling 16 → 17 through ADR-207 section 5, declare the site with a `repo-boundary-tag-exempt:` marker and a ledger entry, update mutation rows R7/R8; keep both halves of T-merged-10 (the tag half is the only row killing a `--tags` mutant of the stranded-commit count).
- **Rejected:** (a) drop the tag half (leaves that mutant alive in a commit-loss gate); (c) write `.git/refs/tags` directly (games a declaration-based guard).
- **Dissent:** third ceiling raise for a mktemp-fixture tag; a fourth should trigger a fixture-root ledger class in ADR-207 instead of another number.

## J1, K1-K6 — escalated panel 2 over 8b20738e85..59fe7835b4 (2026-12-13)

Panel 2 (nine seats) found 0 P1, one P2 (J1, raised by the architecture and security seats and reproduced in a sandbox), and P3 wording and fixture notes. This was the second escalation, so the fix-round cap is now reached.

- **J1 (P2, fixed inline):** the G1 inconclusive-probe exit sat above the uncommitted-changes check, so a live branch with a dirty tree was allowed when the probe failed. The rc-2 exit stays above that check (T-GONE4). The inconclusive case now sets `_gone_unconfirmed=1`, initialised to 0 before the probe, and its note and exit run right after the dirty check. New row T-GONE3d covers it.
- **Class:** technical (K3(i) and K5 taste).
- **Ruled by CTO agent, 2026-12-13:**
  - **Inline P3s agreed:** comment drift, the next step in the inconclusive note, `_state=""` initialisation, the hint text, the ledger re-review trigger, and naming G12 row 5. Added: initialise `_gone_unconfirmed` before the probe's `if`.
  - **K1 (a):** keep the expectations' arm as it is, with only the clearer hint. Two notes go to #13995: compare `${parent##*/}`, and a host with no `timeout` must stay UNRESOLVED, not SKIP, because `hook-suite-dep-unresolved` rejects a zero-exit skip.
  - **K2:** keep the state-less read's behaviour, since routing it to the failed-gh path would weaken the gate (T-PR7). #13995 renders "gh returned no state" instead of "is -".
  - **K3:**
    - (i) Fixed now: the CLOSED tail drops ", from a fresh worktree on origin/main".
    - (ii) Fixed now: the rc-2 gone note gains F4's NEW-branch clause.
    - (iii) The #13995 F6a `unknown` arm makes its push advice conditional on a successful `ls-remote --exit-code`, rather than dropping it.
  - **K4:** SE-1 goes to #13995's scope, with the non-OPEN wording in the "not this PR's checkout" skip block plus a row.
  - **K5:** S1 and S4 are dropped (taste).
  - **K6:** fixed in this PR as "#13231 (landed in PR #13272)", after `gh issue view 13231` confirmed that PR #13272 closed it.
- **Dissent (K1):** macOS `ps -o comm=` may print a full path. If so, `parent=timeout` fails even with gnubin first on PATH; #13995 compares only the basename.
