---
title: CLO plan-time read of register part B (#15006)
date: 2026-12-31
type: ruling
issue: 15006
---

# CLO plan-time read, #15006

By the CLO agent, 2026-12-31, for PR #15091, on the plan and the rulings: no code existed. Written down by the lead. It goes into the audit file as a new addendum, with the final read, when the
code exists. R1 to R3 are accepted. The text in section 1 follows the design of that day; the plan's section "Legal" lists what changed after it; the largest
change is that the event `undo_kept` was cut, so R2 below has nothing left to apply to.

**Verdict:** the design is acceptable with two required changes (section 4, R1 and R2). The register needs part B, two markers in PA-2, one marker on Exception 3, and two additions in PA-8. The published pages need no edit. This is an internal draft review, not legal advice, and the final read still has to happen against the code.

## 1. Part B, ready to paste

Place it in PA-2 directly after the "2026-12-30 AMENDMENT (#14806" paragraph, with a `>` line between. It assumes R1 and R2.

```text
> **[2026-12-31 AMENDMENT (#15006, PR #15091 — fires on the merge of PR #15091; void if unmerged; does not depend on `WORKTREE_CARRY_UNSAVED`): saved work loaded into an existing working copy.** While `GIT_DATA_STORE_ENABLED` is on, a session start in a valid existing working copy, except a support session, also fetches the saved work of the member who starts it from the git-data store (PA-36) and fast-forwards the copy to it. Before this change only a fresh clone did so. **(b)** Within PA-2's existing purpose and basis: show the user their latest saved work, because two web hosts serve users and a copy on one can be older than work saved from the other. **(c)** No new category of data in the copy. In a shared workspace all members use one copy per host. The fetch puts the saved work of the member who starts the session into the copy's git data, also when the copy is then not brought up to date, and replaces there what an earlier fetch had loaded for another member. The other members can read that work there, including commits not yet on GitHub, as they already can after a fresh clone. **What the step leaves alone.** It refuses, changes no project file and does not move the branch if the fast-forward would change an edited, staged, untracked or git-ignored file, or bring back a file whose deletion was not committed. It also refuses if a merge is unfinished, if the copy's git configuration defines a filter program, or if the branch's log is incomplete or shows that commits it would bring back had already been in this copy. If that log shows that the user took back the latest saved version itself, the copy stays as it is, without a notice or an alert. A copy that is not on a branch, has no commit, or whose branch has no saved version is also left alone, without a notice or an alert. Two limits: a change that another session makes in the same copy while the fast-forward runs is not protected, and a fast-forward that is stopped partway, or cannot move the branch at its end, can leave files in the saved version; the notice and the alert then follow. **(d)/(e)** No new recipient or transfer. If the two histories cannot be compared, the step first fetches more of the repository's history from GitHub, with the workspace's existing GitHub installation. If the step refuses, fails, or cannot show that one version contains the other, an `overlay-pending` marker is set, the user sees the existing notice, and an alert carries at most `reason`, `phase`, `user_id_hash` and, where the copy was behind and the step refused, `cause` (PA-8). `cause` has three fixed values: `local_change`, `filter_config` and `undo_unknown`. A repeat alert for the same copy and cause within 60 seconds is not sent. A refused or failed membership check, or a host-key fault, is reported as before instead, with the keyed user and workspace hashes those reports can hold (PA-8). While the marker is there, the agent in the chat is told by a fixed text whether an unsaved local change was in the way or not. That text holds no file name, identifier or commit id; the agent names files only if the user asks. **Two information events go to Sentry (PA-8).** `forwarded`, when a copy was brought up to date: the web host, whether more history was fetched, and how long it took, with no identifier of a person or workspace. `undo_kept`, when the user had taken back the latest saved version: the keyed user hash, with no workspace, branch, file or commit id, and at most once per copy and saved version while the server process runs. Its only purpose is to find out how many users are affected by a known fault, that work a user took back can return in a fresh copy or on the other web host. **Note in memory.** The server process keeps, per workspace id and user id, the last outcome with its time and cause, the creation time and inode number of the copy's git folder, and the commit ids of the last two versions that could not be compared and of the saved version last reported as taken back. It is not written to disk and does not leave the host. It ends with the process, at the latest at the next redeploy; account deletion and member removal do not remove it earlier. **(f)** Retention of the copy is unchanged. The `overlay-pending` marker is removed as part (f) of the 2026-12-11 amendment says, and also by a session start that has compared the copy with the user's saved work and found nothing newer, or has loaded it, unless a `soleur-store-tip-*` branch is present or another branch of the copy is behind its saved version. **Qualifies** Exception 3 of the 2026-12-26 amendment (#14696): a session start in an existing copy, not only one that is still cloning, can write that marker after its user was removed or deleted. The residual and its cure (#14711) are unchanged. **Re-open triggers:** the step reads another member's saved work; it overwrites a local file outside the two limits above; its alert gains an identifier or `cause` gains a value that names a file, branch or commit; `forwarded` gains an identifier; `undo_kept` gains a field or is used for anything other than the purpose above; the note in memory is written to disk or leaves the host; the issue on work that returns after an undo is closed while `undo_kept` is still sent.]
```

If the issue from Q1 has a number at merge, put it in place of "the issue on work that returns after an undo".

## 2. Existing register text

Old sentences stay. Each marker goes directly behind its sentence, in the same paragraph.

**2026-12-11 amendment (#13891), part (f)**
- Old: "An `overlay-pending` marker is removed by a clean overlay at session start, or by a later successful save on the same host that set nothing aside; it stays after a save that rescued a newer saved version."
- Add:
```text
**[Superseded 2026-12-31 (#15006; fires on the merge of PR #15091; void if unmerged), as to when a session start removes it: a session start in an existing copy also removes it, under the conditions in part (f) of the 2026-12-31 amendment.]**
```

**2026-12-11 amendment, part (g)**
- Old: "`git-data-unavailable` carries only `reason`, `phase` and `user_id_hash`;"
- Add after the semicolon:
```text
**[Superseded 2026-12-31 (#15006; fires on the merge of PR #15091; void if unmerged): it can also carry `cause`, one of `local_change`, `filter_config` or `undo_unknown`.]**
```

**Exception 3 (#14696)**
- Old: "a session start still cloning when its user is removed or deleted writes an `overlay-pending` marker after the removal; no tombstone stops it."
- Add:
```text
**[Superseded 2026-12-31 (#15006; fires on the merge of PR #15091; void if unmerged), as to "still cloning": a session start in an existing copy can do the same while it loads saved work.]**
```

**2026-12-30 amendment (#14806):** none.

**PA-8**
- No sentence names this alert or closes its tag list, so nothing there becomes untrue.
- The purposes in (b) do not cover the two info events. Item (ix) is the precedent for adding one.

Old, end of (b): "(ix) counting workspace copies … void if unmerged)." Add:
```text
(x) measuring, without an identifier, how often and how fast saved work is loaded into an existing working copy, and finding out, with a keyed user hash, how many users are affected by the known fault that work they took back can return (added 2026-12-31, #15006; takes effect on the merge of PR #15091; void if unmerged).
```
At the end of (c), "Categories of personal data", add:
```text
**[Added 2026-12-31 (#15006; takes effect on the merge of PR #15091; void if unmerged).]** Feature `store-catch-up` sends two information events, `forwarded` (no identifier) and `undo_kept` (keyed user hash only), and `git-data-unavailable` can carry `cause`. Fields and limits: PA-2 amendment of 2026-12-31. Each information event is also written as a line in the application log on the host; that line is below WARN and is not shipped to Better Stack.
```

## 3. Published pages: no edit needed

| Page | Sentence checked | Result |
|---|---|---|
| DPD 5.3(a) | Status files show "whether a member's latest saved work could not be loaded into it" | True; already covers an existing copy |
| GDPR Policy 5.3 | The same status-file sentence | True |
| Privacy Policy 5.7 | Working copy, repository store, deletion at redeploy, "Unsaved work at a redeploy" | True; none says when saved work is loaded |
| Privacy Policy 4.11, DPD 2.3(u) | Co-Members can access the workspace's repository | True |
| Privacy Policy 5.10 | Server reports "can also carry a pseudonymous user identifier"; purpose "Detecting, diagnosing, and responding to service errors"; 90 days | True |
| DPD 2.3(m)(B) | Error and breadcrumb events; pseudonymised user identifiers | True |
| GDPR Policy, balancing test | "limited to error and breadcrumb signals … pseudonymous identifiers necessary to attribute an incident to a user lifecycle" | True for `forwarded` under R1. For `undo_kept` only under R2; this is the tightest fit |

I searched these documents by term and read the matching passages, not every line.

## 4. What I would not accept as planned

**R1 (required): send both info events in a clean scope.**
- `infoSilentFallback` sends in the ambient Sentry scope. That scope can hold breadcrumbs from other sessions or a bound user hash, so "no id" would not be guaranteed.
- Fix: do what `emitOnMessagePath` does (isolation scope, breadcrumbs cleared), and also clear the user on the current scope. Test the whole event, not only the keys passed in.

**R2 (required): `undo_kept` may carry `user_id_hash`, with limits.** The hash is needed because the build trigger is "more than one user in 30 days". Conditions:
- It is described and used only as a signal of the known fault, never as usage statistics.
- It is sent at most once per copy and saved version per process. As planned, it would log every session start of that user (beyond the 60 s sharing) for as long as the undo stands.
- It is removed when the Q1 issue is closed.

If you refuse any of these, drop the hash and change the issue's trigger to a number of events. Then the register text changes too.

**R3 (one more test, please): an erasure that starts during the merge.** The plan tests only one that starts during the fetch. The merge can run 120 s, and the workspace erasure code I read does not take the workspace lock. The test must show that no project file is left, or that the erasure reports a failure.

**Accepted:**
- The `cause` tag. This lifts my earlier limit of three fields.
- The note in memory staying until the process ends.
- The marker residual under #14711.

**Two gaps in the plan's own "Legal" list:** the fetched work is readable by co-members even when the step refuses, and the note in memory. Both are in the text above.

## 5. What the final read has to compare

1. **Alert:** the exact tag and extra keys of `git-data-unavailable`; `cause` only with `copy_behind`, only three values; the 60 s suppression.
2. **Info events:** the full Sentry payload of both, including user, breadcrumbs and extra, plus the host log line; `undo_kept` once per copy and version.
3. **WARN lines from the new code:** they go to Better Stack, so no id, path, branch, file name or raw git message.
4. **Fetch:** the refspec holds only the starting member's namespace, with `--prune`; the membership check comes before it.
5. **Refusals:** each case in "What the step leaves alone" against the code and its test, including which cases set no marker and send no alert.
6. **Marker:** every write and clear site against part (f); nothing new reads it beyond the card, the agent text and the redeploy clean-up (a re-open trigger of 2026-12-11).
7. **Note in memory:** its real fields, its key, when it ends, and that it is never logged.
8. **GitHub:** which token is used, that it goes only to the address the server resolved, and which refs are written.
9. **Agent texts:** fixed, no dynamic value, equal to Q8.
10. **Scope:** support sessions and the store flag being off do nothing.
11. **Register:** PR number, "fires on the merge", and all markers present in the cells.

## Not verified

- No code exists yet, so every statement in part B rests on the plan and the rulings.
- "All members use one copy per host" is taken from my earlier draft; I did not re-check it.
- `ls-remote --heads` did not send the requested branch names to the server in my test on git 2.56.1, so a local-only branch name should not reach GitHub. I did not test 2.47.3 or GitHub itself.
- I did not test whether a merge that is running during an erasure leaves files behind (R3).
