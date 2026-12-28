# Decisions: push after each commit

Rulings by the CTO agent on 2026-12-28, during planning. Evidence and measurements are in the plan
(`knowledge-base/project/plans/2026-12-28-feat-work-push-after-each-commit-plan.md`).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| R1 how often to push | technical | Ruled by CTO agent, 2026-12-28: push after every commit, one push after the last of several made in a row - most extra pushes are replaced within minutes, and a time window would leave the newest commits on one machine; fall back to one push per 10 minutes if queue wait clearly rises |
| R2 secret scan | technical | Ruled by CTO agent, 2026-12-28: full-range scan before each push, continue on 0 and 43 (with a note), never on any other code - it takes about 2 seconds, and review already publishes the same commits on 43 |
| R3 rejected push after a rebase or amend | technical | Ruled by CTO agent, 2026-12-28: print the advice `git merge -s ours` and only when the remote tip is in this branch's reflog, else report only - a plain merge brought back a deleted file in a test; the script never merges and never forces |
| R4 Phase 4 entry guard | technical | Ruled by CTO agent, 2026-12-28: compare the branch with the default branch, leaving out plans and specs, with an exit for plans whose deliverable is a spec - a commit count is always above zero in one-shot |
| R5 `ci_cycles` | technical | Ruled by CTO agent, 2026-12-28: these pushes do not count - the cap limits CI cycles a run waits on, and counting them would halt a healthy run at 8 commits |
| R6 web platform | technical | Ruled by CTO agent, 2026-12-28: skip in hosted sessions, detected by `GIT_INSTALLATION_TOKEN` or a plugin under `/app/` - every push there asks the Owner for an approval |
| R7 Grok Build | technical | Ruled by CTO agent, 2026-12-28: skip there with one line - an exemption would weaken a check that one-shot and ship call mandatory |
| R8 script or prose | technical | Ruled by CTO agent, 2026-12-28: a script with a behaviour test - a text search cannot prove refusals or exit codes |
| R9 base of the affected-tests gate | technical | Ruled by CTO agent, 2026-12-28: fix it in this PR, `@{upstream}` is not a base when it is the branch's own remote copy - with per-commit pushes the gate can report "no tests affected" for untested code in a user's repository. Dissent: if this is refused, do not ship the push to users' repositories |
| R4a which directories the entry guard leaves out | technical | Ruled by CTO agent, 2026-12-28: plans, specs, brainstorms and product/design, anchored to the repository root; a planned deliverable there passes only when the plan names that exact path and it changed - all four are committed before work starts, and "some file exists there" would make the guard empty again |
| R10 Class R delegation | technical | Ruled by CTO agent, 2026-12-28: one clause in the bullet, no detection in the script - an ordinary build is not a Class R act, and the script cannot see which authority a session acts under |
| R2a scan results, after the security review | technical | Ruled by CTO agent, 2026-12-28: no push on `base-unresolvable` (say to run `git fetch origin`); "not published" only when the remote tip shows it; rewrite only commits after that tip; relay the first "secret scan not run" line - one fetch restores the scan, and users must hear that commits go out unscanned |
| R3a when the merge advice is safe | technical | Ruled by CTO agent, 2026-12-28: only for a remote tip whose reflog entry starts with `commit`, merged by SHA, and never after a rewrite that removed a secret - a pull or a fast-forward rebase also writes the reflog, and in a test the merge then discarded a colleague's file |
| R8a ask the remote first | technical | Ruled by CTO agent, 2026-12-28: one read of the push URL gives the live default branch and the real tip; skip when the remote branch was deleted or there are several push URLs; push without tags and submodules - local copies are not refreshed by git, and user settings can publish more than the scanned commit |
| R9 is wider than the request | operator (scope) | Adds a small fix to `plugins/soleur/scripts/affected-tests.sh` to a request for one small instruction change plus its test (technical row R9). It goes ahead unless the owner objects |

## Amendments at review

Rulings by the CTO agent on 2026-12-28 on the findings of the 13-seat review that contradicted or extended the rows above.

| Item | Class | Ruling |
|---|---|---|
| R2, R2a: no scan could run (code 43) | technical | Ruled by CTO agent, 2026-12-28: still push, but refuse a newly added `.env`, `.env.*`, `*.pem`, `*.key` or private SSH key file, and say in plain words that nobody checked the commits - in a user's repository this is the normal result, and a committed `.env` was published in a test |
| R3a: when the merge advice is safe | technical | Ruled by CTO agent, 2026-12-28: only when the remote tip and every commit the merge would drop were made here - a colleague's commit under our own tip was dropped in a test |
| R2a, R8a: the base of the scan | technical | Ruled by CTO agent, 2026-12-28: the remote's live default-branch commit, fetched once when it is missing - a stale local copy republished a purged secret, and the advised `git fetch origin` did nothing in a bare or single-branch clone |
| R8a: which address is asked | technical | Ruled by CTO agent, 2026-12-28: no push when git reads and pushes `origin` at two addresses (`insteadOf`) - the answer would come from another repository |
| R6: tracing | technical | Ruled by CTO agent, 2026-12-28: refuse every traced run - any push URL can hold a credential |
| R7: Grok Build | technical | Ruled by CTO agent, 2026-12-28: test the same four markers as the rest of the plugin |
| Deploy branches | technical | Ruled by CTO agent, 2026-12-28: never push `staging`, `production`, `prod` or `gh-pages` - half-built commits could go live |
| Off switch | technical | Ruled by CTO agent, 2026-12-28: `SOLEUR_DISABLE_WORK_PUSH=1`, named in the README; the build relays the first line the script prints |
| R9: what is not a base | technical | Ruled by CTO agent, 2026-12-28: the same branch on any remote, and a ref that contains HEAD unless nothing else is left |
| R4a: limits of the entry guard | technical | Ruled by CTO agent, 2026-12-28: accepted and named in the plan - the worst result is a review of a wrong or empty diff |
| Hosts without `timeout` | technical | Ruled by CTO agent, 2026-12-28: use `perl` for the limits - a stock Mac would otherwise hang for 4 minutes per commit |
| Threshold | technical | Ruled by CTO agent, 2026-12-28: `single-user incident`, with one CPO read before the PR is ready |
| R1: cost for the plugin's users | operator (money) | Pushing after every commit is on by default for everyone who uses the plugin and can raise their CI cost. It goes ahead unless the owner objects |
| R2: a shallow clone (`no-merge-base`) | technical | Ruled by CTO agent, 2026-12-28: refuse, and name `git fetch --unshallow origin` - the scan is only hidden by missing history and one command restores it; before this, a working, configured scan was skipped and a test token was published |
| R3a: a commit that is "still in HEAD" | technical | Ruled by CTO agent, 2026-12-28: only commits made here count, with no exception for an equal patch - git calls an equal patch "still there" even after a revert, and a colleague's file was dropped in a test; the stricter rule can only withhold advice |
| R8a: the default branch's name | technical | Ruled by CTO agent, 2026-12-28: refuse a name that `git check-ref-format` rejects, in this PR - the remote chooses the name, and after a planted replace ref an ordinary push published the remote's content as the user's own |
| R2a, R8a: a server that lies about its own commits | technical | Ruled by CTO agent, 2026-12-28: accepted as a named limit, no code change - an honest remote can only name a commit it already holds, and the known fix refused every push in an honest bare clone; a test key was published to that server, so this is an exception to the rule below |
| Review of the two comment lines that named the live plan and spec paths | technical | Ruled by CTO agent, 2026-12-28: a second escalated panel, then the pure archive commit - the evidence contract covers any commit after the evidence head, and a ruling cannot change the cap; the two open P3s stay deferred |

Size: the CTO accepted the growth of the script because each addition closes a state that was reproduced or removes a hang, and ruled that a later finding is accepted as a named limit unless it is data loss, a leaked secret or a push to a default branch.
