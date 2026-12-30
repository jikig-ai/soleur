---
title: "feat(ship): check the merge-queue entries ahead, and make waits survive a stopped session"
date: 2026-12-29
type: feat
slug: feat-merge-queue-ahead-check
branch: feat-one-shot-merge-queue-ahead-check
pr: 14958
lane: cross-domain
brand_survival_threshold: none
---

# feat(ship): check the merge-queue entries ahead, and make waits survive a stopped session

## Enhancement Summary

**Deepened on:** 2026-12-29. **Reviewed by:** CTO (15 rulings), code-simplicity reviewer, flow analyst (two rounds), a fact and consistency audit, a registry overlap check. The full agent fan-out was not used, because the change is small and the brief asks for a proportionate plan.

1. The script can no longer report a false `clean` for heads with several merge bases, or against an old base in a single-branch clone.
2. A `--head <sha>` mode tests an unpushed fix against every other entry and the base, so "leave or wait" rests on a check instead of a guess.
3. Every state has one next step: leaving no longer runs into the "clean, stay queued" exit of the older section, waiting ends when the other PR merges (42 minutes earlier than its removal), and a restart does not arm again a PR that was taken out on purpose.
4. An operator-set order also works when it arrives after arming or after the plan was archived.

## Overview

A pull request can wait for hours in the merge queue behind another one that changes the same lines, and is removed when that one merges. The ship instructions compare a queued PR with `main` only. This plan adds:

- **(A)** one small read-only script that trial-merges a PR with every queue entry ahead of it and names the conflicting files, plus the instructions that run it directly before arming and once more when the PR enters the queue;
- **(B)** a short reference with four rules for waits that would otherwise need a running session, with the operator's addition that an operator-set merge order wins.

Sources: retrospective proposals 02 (steps 1, 2 and 4) and 04 of the PR 14839 run, both approved by the operator on 2026-12-29 with amendments. They are local, gitignored files, so their content is restated here. There is no tracking issue; PR 14839, 14860, 14870 and 14706 are merged and are cited without a closing keyword.

Spec lacks valid `lane:` — defaulted to cross-domain (TR2 fail-closed). There is no spec.md; the change itself is engineering only.

## Research Insights

**Premise Validation (2026-12-29).** `gh pr view`: 14839, 14860, 14870, 14706 and 14582 are all MERGED. The PR 14839 timeline shows two removals with reason `merge_conflict`: queued 2026-12-28 20:23:41 and removed 2026-12-29 00:03:52 (PR 14860 had merged at 23:22:01); queued 11:23:33 and removed 13:04:41, the second PR 14870 merged. In neither case did GitHub put the PR back by itself; auto-merge was enabled again by hand 10 h and 3 h later. No open issue covers this. No open code-review issue names the touched files.

**Property List.**

1. Before arming, and again on entering the queue, the agent knows which entries ahead conflict with this PR, and in which files.
2. A read that failed is reported as unknown and never as clean.
3. On a conflict the operator learns the expected delay at once, and the agent has a prepared resolution and a rule for waiting or leaving.
4. Nothing is pushed to a queued PR.
5. Each PR in an agreed order has a next step that needs no session, or the operator was told that it has none.

**Cut List.**

- List tests on the combined tree (proposal 02 step 3): out of scope by operator decision.
- A new merge-order mechanism: the existing `## Operator Holds` entry with `Gate: pr-merged <N>` already records it; the evaluator checks it with a `Delegation:` line, and an agent checks it by hand without one.
- A separate `--pair` mode for the replay: the replay runs the real script against a stub `gh`, so no extra mode ships.
- A change to the Phase 7 poll fence: the fence already prints `[ship.phase7.queued]`; the instruction reacts to that line. Neither fence changes.

**Measured commands (git 2.56.1, run 2026-12-29 in this worktree).**

| Command | Result |
|---|---|
| `git merge-tree --write-tree --name-only --no-messages 69c521ec… 9dbc7f9c…` | rc 1; tree OID, then `apps/web-platform/server/pdf-chapter-router.ts` |
| same, `69c521ec… f08ac9d7…` | rc 1; tree OID, then `tests/scripts/test-argv-bearer-sweep.sh` |
| same, `9dbc7f9c… f08ac9d7…` (PR 14860 x 14870) | **rc 0**; tree OID only: a real clean pair, which the proposal had not tested |
| same, with an object that does not exist | **rc 1 with empty stdout** ("not something we can merge"), the same code as a conflict |
| same, unrelated histories | rc 128 |
| `git -c core.quotePath=true merge-tree …` with a newline, ESC and `é` in the file name | one line, `"we\nird\033[31m\303\251"`: control characters cannot reach the output |
| `gh api graphql` on `pullRequest(number:N){headRefOid mergeQueueEntry{position} mergeQueue{entries(first:100){totalCount pageInfo{hasNextPage} nodes{position state estimatedTimeToMerge pullRequest{number headRefOid}}}}}` | works for a queued PR and for a draft PR that is not queued (`mergeQueueEntry: null`, `mergeQueue` still filled); one query gives everything |
| last 12 successful `pull_request` runs of `ci.yml` | 38 to 75 minutes, one 2-minute outlier |

So rc 1 alone does not prove a conflict: a conflict is rc 1 **and** a tree OID line. File names can be missing: a directory-rename split gives rc 1 and an OID with no name (reproduced by the plan review and by the CTO).

`git merge-base` prints only one base when two heads have several. Both reproduced a pair where one base was on `main` and the other was not: the trial merge was clean, and conflicted after the squash. So the stacked check needs `--all`.

`estimatedTimeToMerge` is in seconds (API schema). `gh pr view --json comments` returns `viewerDidAuthor` (checked on PR 14839). `hold-gate-eval.sh` exits 3 for a hold without a `Delegation:` line, even when its gate is true (run by the plan review).

**Functional overlap.** No registry skill does this for the GitHub merge queue. The closest, `atc`, trial-merges open PRs before a PR is created and uses the same three answers.

**Byte headroom.** `plugins/soleur/skills/ship/SKILL.md` is 273904 bytes; its ceiling is 273955 (`plugins/soleur/test/skill-body-budget.json`, read from the merge base). `ready-run-wait.md` asks for 50 bytes of headroom, so the net change may be at most +1 byte. `merge-pr/SKILL.md` (55866 bytes) and the references have no ceiling.

**Tests that pin the text of the touched files** (`git grep` over `plugins/soleur/test`, `.claude/hooks`, `scripts`, `tests`, `apps/web-platform/test`). None pins a sentence this plan changes; the ones that could react are:

| File | Tests that read it | What to keep |
|---|---|---|
| `merge-queue-dequeue.md` | `plugins/soleur/test/arm-check-sites.test.sh` | the one arm line, the arm-check link, the fetch line and the sentence "When it is armed, do not re-arm." No new `gh pr merge … --auto` and no text that assigns the arm check's head variable |
| same | `ship-phase-7-poll-fixtures.test.sh`, `monitor-pr-checks.test.sh`, `sync-pr-behind.test.sh`, `.claude/hooks/pre-merge-rebase.test.sh`, `cron-bot-pr-reaper.test.ts` | they pin the file **name** and the heading "Armed and green but never enqueued" in script output; do not rename either |
| `ship/SKILL.md`, near the edit | `arm-check-sites`, `concurrent-ship`, `ci-head-verdict` (row L2, the ready chain), `pr-merge-poll.test.ts`, `ship-phase-7-poll-fixtures.test.sh` (fence tokens and mirror parity), `workflow-fidelity.test.ts` | leave the ready chain, the lock block and the poll fence untouched. `pr-merge-poll.test.ts` bans "once/after/until the poll … prints" and any "any poll exit" clause without its carve-out in every skill file |
| `ship/SKILL.md`, elsewhere | `admin-merge-ready-wiring`, `changed-path-readers`, `collision-precheck`, `components.test.ts`, `deploy-arm`, `fullsuite-merge-gate.test.ts`, `go-hold-routing`, `net-issue-flow`, `pr-overlap-preflight`, the `ship-*` suites, `token-sweep-registry`, `web-platform-runtime-plugin-trigger.test.ts`, `scripts/followthrough-predicate-parity.test.sh`, `tests/scripts/argv-bearer-sweep/`, `tests/scripts/trio-baseline.tsv` | sections this plan does not touch |
| `merge-pr/SKILL.md` | `admin-merge-ready-wiring`, `arm-check-sites`, `ci-head-verdict` L2, `concurrent-ship`, `pr-merge-poll.test.ts`, `ship-phase-7-poll-fixtures.test.sh` (mirror parity) | the inline ready chain, the lock block, the mirrored fence |
| `operator-holds.md` | `components.test.ts`, `cto-interface-selector`, `go-hold-routing`, `pr-overlap-preflight`, `merge-effect-class.test.sh` | they read the file or pin its name; the added clause changes no existing sentence |
| all three, and new files | `apps/web-platform/test/plugin-root-anchoring.test.ts` (W4a/W4b), `components.test.ts` (references are named by markdown link), the harness-parity suites, `scripts/lint-skill-body-budget.py` | links to `merge-queue-dequeue.md` use `${CLAUDE_PLUGIN_ROOT}/…`; the new reference must not carry that token |

The paragraph moved out of `ship/SKILL.md` ("This complements the PreToolUse hook …", 589 bytes) is pinned by no test.

**New-script obligations.** The token sweep (`scripts/token-sweep-registry.tsv`) selects `changed-path-readers.test.sh` (literal `--name-only`) and `plugin-root-anchoring` for this diff. Its census matches `git diff|log|show` readers, not `merge-tree` (precedent: `resolve-regenerable-conflicts.sh`). A sibling `*.test.sh` in `plugins/soleur/scripts/` is registered by `SUITE_GLOBS`; `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv` take one row each from their own generator.

**Learnings applied.**

- `knowledge-base/project/learnings/2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`: say how many entries were listed and how many were checked.
- `knowledge-base/project/learnings/2026-12-04-a-signal-over-a-shared-ledger-must-be-ruled-per-caller-timing.md`: a combined fetch left `main` in `FETCH_HEAD` and compared `main` with itself. The script merges by the SHA from the API and never reads `FETCH_HEAD`.
- `knowledge-base/project/learnings/2026-12-04-a-stacked-branch-after-its-base-squash-merges-needs-the-replay-tree-not-a-merge.md`: a stacked PR can read clean and conflict after the squash.
- `knowledge-base/project/learnings/2026-04-03-git-env-var-leak-resolve-git-root-test.md`: fixtures clear every `GIT_*` variable.
- `knowledge-base/project/learnings/2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`: make room by moving a paragraph, not by compressing sentences.

**Research decision.** Local only. Stack detectors answered `stack=none`; the change is bash and Markdown, so no stack skill applies. No external research: the platform facts were read from the live API.

## Research Reconciliation — Brief vs. Codebase

| Brief | Reality | Plan response |
|---|---|---|
| merge-tree rc=1 is a conflict | rc 1 is also returned for a missing object, with empty output | the script needs rc 1 plus an OID line; everything else but a clean rc 0 is `unknown` |
| pair 1 and 2 use the head 69c521ec | that is the final head of PR 14839; the heads queued in the two incidents were `a171656280` and `98bfb7054f` | the replay runs the operator's pairs and both queued heads; all four name the expected file |
| "a pair without a conflict must print nothing" | a fully silent run looks the same as a script that never ran | nothing is printed **for the pair**; each run ends with one summary line of counts (CTO ruling R2) |
| the clean case "is not yet tested" | PR 14860 x 14870 is a real clean pair (rc 0) | it is the third replay row |
| add the text to ship/SKILL.md or a reference | 51 bytes of room | references, plus a pointer paid for by moving one 589-byte paragraph |

## Files to Create

- `plugins/soleur/scripts/queue-ahead-conflicts.sh` — the read-only check (about 120 lines with header).
- `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` — its suite: synthesized git repositories and a stub `gh`.
- `plugins/soleur/skills/ship/references/unattended-waits.md` — part (B), about 3 KB, without the plugin-root token.

## Files to Edit

- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` — new section "Conflict with an entry ahead", placed before "Queued and projected to conflict with main"; the "Loaded from" sentence names it. "Recover" steps 1 and 4 get one clause each for a removal with reason `merge_conflict`, which has no `merge_group` run to read.
- `plugins/soleur/skills/ship/SKILL.md` — one pointer paragraph in "CI Status Check", a few words at `[ship.phase7.queued]` in the "Queue mode" paragraph, one corrected clause in the hold sentence before Phase 6.45, one explanatory paragraph moved out.
- `plugins/soleur/skills/ship/references/queue-mode.md` — receives the moved paragraph beside "Standalone guard".
- `plugins/soleur/skills/ship/references/operator-holds.md` — one clause in section 1: a merge order recorded after the plan was archived, or without a plan, is a `Merge-order hold:` PR comment (`unattended-waits.md`, rule 1).
- `plugins/soleur/skills/merge-pr/SKILL.md` — the same pointer in 5.1 (before "Merge gate") and the same few words at `[ship.phase7.queued]` in 5.2.
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` — generator output for the new suite.

## Open Code-Review Overlap

None. No open `code-review` issue names `ship/SKILL.md`, `merge-pr/SKILL.md` or `merge-queue-dequeue.md`; the other files are new or generated.

## User-Brand Impact

- **If this lands broken, the user experiences:** a wrong line in the agent's status message ("conflicts with an entry ahead" or its absence) while a PR waits; the PR itself is merged or refused by GitHub exactly as today.
- **If this leaks, the user's data is exposed via:** nothing new. The script prints PR numbers and file paths the repository already shows, and sends no data anywhere except the existing `gh` reads.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** none, because the script only reads and the text only changes when an agent reports or waits; no user data, money or credential is involved.

`threshold: none, reason: a read-only merge-queue check and ship instructions; no user data, credential or production path is touched.`

## The script

`bash "${CLAUDE_PLUGIN_ROOT}/scripts/queue-ahead-conflicts.sh" <pr-number> [--head <sha>]` runs inside a checkout whose `origin` is the PR's repository.

**Two modes.** Without `--head` it compares the PR's pushed head with the entries **ahead**: every entry when the PR is not queued, only lower positions when it is. With `--head <sha>` it tests a local, unpushed candidate fix against **every** entry except the PR's own, and against the freshly fetched base branch, because leaving the queue puts the PR behind all of them. Without a merge queue `--head` still compares the base, so its state is never `no-queue`.

**Reads, in order.**

1. One `gh api graphql` query (shape in Research Insights, plus the PR's `state` and `baseRefName`) with `--jq`. GitHub supplies the base branch's queue through `pullRequest.mergeQueue`, so no branch name is hard-coded.
2. `git fetch` of `+refs/heads/<base>:refs/remotes/origin/<base>` (the explicit destination matters: in a single-branch clone a fetch without it returns 0 and leaves an old base), and of `refs/pull/<n>/head` for each head that is not present locally, with `--no-tags --no-write-fetch-head`. The trial merge uses the SHA from the API, never `FETCH_HEAD`; a head that moved since the read is therefore missing, not silently replaced.
3. Per entry: `git -c core.quotePath=true merge-tree --write-tree --name-only --no-messages <entry-head> <pr-head or candidate>`.

**Per-entry verdict.**

| Observation | Verdict | Printed |
|---|---|---|
| rc 1 and the first line is an OID | conflict | `conflict ahead=#<n> eta_min=<m or unknown> files=<a, b>`; `files=-` when git names none |
| rc 0, an OID, and **every** commit of `git merge-base --all` is an ancestor of the fetched base | clean | nothing |
| rc 0, but some merge base is not on the base branch (a stacked PR: clean here can conflict after the squash) | unknown | `unknown ahead=#<n> reason=stacked` |
| anything else: missing object, other rc, empty or failed `--all`, an ancestor test that is neither 0 nor 1 | unknown | `unknown ahead=#<n> reason=unreadable` |

With `--head`, the base branch is one more member: `conflict base=<branch> files=…` or `unknown base=<branch> reason=…`, included in both counts. `eta_min` is `estimatedTimeToMerge` divided by 60 and rounded up.

**Last line, always exactly one:** `queue-ahead: state=<clean|conflict|unknown|no-queue> pr=<n> listed=<L> checked=<C>`. `listed` counts the members to compare, `checked` those with a clean or conflict verdict.

**Whole-run unknowns** compare nothing and add `reason=<word> listed=0 checked=0`:

| Word | When |
|---|---|
| `usage` | bad arguments, or a git without `merge-tree --write-tree`; `pr=-` if no number was given |
| `gh` | the queue read failed |
| `parse` | a row, SHA, number or branch name does not have the expected shape |
| `partial` | fewer rows than `totalCount`, or `hasNextPage` |
| `not-open` | the PR is merged or closed |
| `base-fetch` | the base branch could not be fetched |
| `head` | the PR head is unreadable, or the `--head` value is not a commit that descends from the PR head |

**Exit code:** 0 clean or no queue, 1 at least one conflict, 2 unknown. A conflict wins over an unknown, and `checked` below `listed` still shows the gap. **The last line is the authority:** a run without it is unknown whatever its exit code, because a crashed or killed script can also exit 1.

**Constraints.** Every rc is captured at its call. `GIT_DIR` and its relatives are unset as in `required-absent-startup-failure.sh`. One shape check covers all API values before use. No `timeout`, no `jq` binary, no GNU-only flag: `gh --jq` parses, and a hung call that the caller cuts off reads as unknown. It writes git objects and the base's remote-tracking ref only: never a branch, the index, the working tree, `FETCH_HEAD`, GitHub or the PR. `--help` prints the output contract.

## The text

### merge-queue-dequeue.md, new section

> ## Conflict with an entry ahead
>
> The next section compares a queued PR with `main` only. An entry **ahead** that changes the same lines removes this PR after it merges (reason `merge_conflict`), often hours later: PR 14839, twice. Run this read-only check in its own Bash call before the arm check, and again at the first `[ship.phase7.queued]` line after that arm (once per arm, not once per re-armed Monitor window):
>
> ```bash
> N=<pr-number>; bash "${CLAUDE_PLUGIN_ROOT}/scripts/queue-ahead-conflicts.sh" "$N"
> ```
>
> The last line (`queue-ahead: state=…`) is the answer. Without it the state is unknown, whatever the exit code.
>
> - `clean` or `no-queue`: continue.
> - `unknown`: run it once more, except for `reason=stacked`, which does not change. If it stays unknown, give its `reason=` in the status message, never call it clean, and continue. It never blocks arming and is never a reason to leave the queue. One exception: `reason=not-open` means stop, there is nothing to arm.
> - `conflict`:
>   1. **Tell the operator at once**: the PR ahead, the files, the expected delay, and any entry that was not checked (`checked` below `listed`). The delay is `eta_min` plus one full CI run (38 to 75 minutes, measured 2026-12-29) plus a new wait from the end of the queue. If the PR is queued or about to leave the queue, only a session can move it after the removal: also post the comment of rule 2 in [unattended-waits.md](../unattended-waits.md).
>   2. **Prepare the fix** as a commit on top of this PR's head, in a detached scratch worktree. It changes this PR alone: never merge or cherry-pick the other branch, which can read clean now and conflict after the squash. Push nothing while the PR is queued. The fix is **ready** only when the script, run with `--head <sha of the fix>`, ends in `state=clean`; `unknown` is not ready. When a step below says push, use `git push origin <sha>:refs/heads/<branch>`, then run `git merge --ff-only <sha>` in the PR worktree.
>   3. **Not armed yet:** fix ready: push it, run `soleur:review`, run this check again, then arm. Do this at most once. Fix not ready, or a further hit: arm anyway and report the delay, because an armed PR still merges without a session if the entry ahead drops out.
>   4. **Queued, fix ready, and the one re-enqueue unused:** leave. Say in the status message that the PR is leaving the queue. Read `--queue-state` once, as at the start of step 1 of the next section, and act on its first word as written there. Skip that step's trial merge with `main`: it is normally clean here and would tell you to stay. On `queued`, follow step 2; where it says "goes to step 3", come back here instead: push the fix, run `soleur:review`, run this check again (on a hit, arm anyway and report; no second fix), then "Recover" step 3 and the Phase 7 poll. If step 2 ends with the PR still queued or armed, go to 5.
>   5. **Queued, otherwise:** wait with the poll running. It prints `[ship.phase7.queued]` again when the position changes; read then whether the PR ahead is `MERGED`. Not merged: keep waiting. Merged and this PR still queued: follow the next section from its step 1, which decides whether the conflict with `main` is real. Do not wait for the removal: PR 14839 was removed 42 minutes after the other merge, and in both measured cases GitHub did not put it back. Already removed: "Recover".
>
> **Budget.** Leaving, or a foreseen removal, uses the one allowed re-enqueue ("Recover" step 4). A fix pushed before the first arm, or taking the PR out for an operator's merge order, does not. With the budget used, a second hit only waits; if the conflict then turns out real, report it and do not dequeue.
>
> A conflict with `origin/main` itself takes the ordinary conflict route. A standing hold still blocks arming.
>
> **Not seen:** entries that conflict only in combination, an entry that joins or moves ahead later, and a break without a text conflict (PR 14582 failed a list test after another PR had added a file).

"Recover" step 1 gets: "`removal=merge_conflict`: there is no failing run, so skip to step 2 and resolve against `origin/main`." Step 4 gets: "or, for `merge_conflict`, with the PR that merged first and the files".

### ship/SKILL.md

Pointer, immediately before "**Arm only through the arm check**" (514 bytes with its blank line):

> **Queue-ahead check, in its own Bash call before the arm check and again at the first `[ship.phase7.queued]` after it:** `bash "${CLAUDE_PLUGIN_ROOT}/scripts/queue-ahead-conflicts.sh" PR_NUMBER`. Unless its last line says `clean` or `no-queue`: [merge-queue-dequeue.md](../${CLAUDE_PLUGIN_ROOT}/skills/ship/references/merge-queue-dequeue.md) ("Conflict with an entry ahead"). Before ANY arm or disarm (read holds first), a promised watch, or after a restart: [unattended-waits.md](../references/unattended-waits.md).

- "Queue mode (#9710)" paragraph: inside the parenthesis after `[ship.phase7.queued]` add "; first time: queue-ahead check" (31 bytes).
- Hold sentence before Phase 6.45 (starts "In that line `hold-gate-eval.sh` is"): "any exit other than 0" becomes "any exit other than 0 or a hand-checked 3" (20 bytes). It contradicts the line above it ("exit 1 or 2 stops arming") and `operator-holds.md` section 4 ("exit 3 does not").
- Budget: the moved paragraph frees 590 bytes with its blank line; the additions are 565. Expected size 273879, limit for this plan 273905.

The moved paragraph goes to `queue-mode.md` with two changes: the hook link gets one more `../`, and both uses of "this loop" become "the Phase 7 poll".

### unattended-waits.md

It names the two sibling references by bare file name, not by link: both carry the plugin-root token, and test W4b refuses a relative link to such a file.

> # Waits that must not need a running session
>
> Sessions stop: the computer sleeps or restarts, or the session ends. On 2026-12-29 auto-merge on PR 14839 stayed off for PR 14706, with an agreed limit of 03:00 UTC. Both sessions stopped at about 01:00, and nothing acted until 09:49.
>
> **Before any arm,** read whether an operator order or hold applies: `## Operator Holds` in the plan, and the latest hold comment on the PR written by this account (rule 1).
>
> 1. **Merge order: first come, first merged.** Do not keep or switch auto-merge off for an agreed order while the other PR is not in the queue yet. The later PR redoes its part. For an agreed order, if the other PR is already queued, arming puts this one behind it, so there is nothing to hold off. An order agreed between sessions, or proposed by an agent, is not an operator's order.
>
>    **An order the operator sets wins.** Auto-merge on the PR that goes second stays off until the first PR, N, has merged, even when N is already queued, because N can drop out.
>    - If this PR is armed, disarm it. If it is queued, use step 2 of "Queued and projected to conflict with main" in merge-queue-dequeue.md and stop once it reads `disarmed`. Stop this session's Phase 7 poll first. If the PR cannot be taken out, tell the operator at once that it can still merge before N, and why; do not report the order as in force.
>    - Record the order once, as a hold with `Gate: pr-merged <N>` (format in operator-holds.md). While the plan is still at its live path: under `## Operator Holds` in the plan. After it is archived, or with no plan: in one PR comment. Never the same order in both, and never in the archived copy. A hold comment starts with the line `Merge-order hold:`; a rule 2 comment never does. A change or withdrawal is always a new hold comment, also when the order was recorded in the plan (`Merge-order hold: withdrawn`). The latest hold comment written by this account (`viewerDidAuthor` in `gh pr view <PR> --json comments`) replaces every earlier record, the plan's included.
>    - Without a `Delegation:` line the hold evaluator exits 3 for this hold, and it never sees a comment. In both cases check by hand: N is `MERGED`, and its merge commit is an ancestor of this branch's HEAD. After N merges, bring `main` into the branch first; expect a new CI run. When both are true, write `Done: <the hold> - checked: pr-merged <N>` in the PR body, leave the hold itself as it is, and go on to the arm check. Until then the hold stands.
>    - If N closes without merging, ask the operator for the new order. Auto-merge stays off until the answer is recorded.
>
>    This rule is about order only. Switching auto-merge off for a fix or another hold stays as written elsewhere.
> 2. **If only a session can move the PR, say so in the status message**: what the PR waits for, until when, that nothing moves it if the session stops, and what the operator can type to resume. Post the same line as a PR comment, so that a restarted session can read it. No comment when the PR has a next step without a session. The comment is public: nothing internal in it.
> 3. **Before promising the operator a watch**, ask for the computer to be kept awake for that period, or put the checks into a scheduled workflow. Without one of the two, do not promise it; name the period that will not be watched.
> 4. **After a restart, first read which waits have expired**: that comment, the holds, promised watches, and one `sync-pr-behind.sh <PR> --queue-state` read (act on that one read; a second one can answer differently). Report the gap with its start and end times before anything else. Then the first match wins. `MERGED` or `CLOSED`: nothing is waiting; report it. An operator order or hold still stands: follow rule 1, also when the PR is armed or queued. `queued`, or `not_queued` and `armed`: start the Phase 7 poll again. `dequeued` with a `removal=` other than `manual`: "Recover" in merge-queue-dequeue.md. Everything else that reads `disarmed`, including `dequeued` with `removal=manual`: a session took it out; continue what the comment says, and if there is none, report it and do not arm again. A failed read is unknown.
>
> **Test:** each PR in the order has a next step that needs no session, or the operator was told that it has none.
>
> **Limit:** these rules would not have merged PR 14839 that night. Its CI run had also failed, for two unrelated reasons, and `main` conflicted by the morning.

### merge-pr/SKILL.md

The same pointer before "**Merge gate.**" in 5.1, with `<number>` and `${CLAUDE_PLUGIN_ROOT}/skills/ship/references/…` for both files, and "(first time: queue-ahead check of 5.1)" at `[ship.phase7.queued]` in 5.2. It says "Before ANY arm", which is how merge-pr gets to read a hold: today its 5.1 never does.

The wording above is the target. The implementer may adjust a phrase to satisfy a pin, but not drop a condition.

## Implementation Phases

1. **Test first.** Write `queue-ahead-conflicts.test.sh` with the rows of the Guard Contract and see it fail for the missing script. The stub `gh` holds raw API JSON and runs the script's own `--jq` expression through real `jq`, refuses any other argv shape, and logs refusals; every row asserts an empty refusal log. Fixtures use a local bare "origin" with `refs/pull/<n>/head`, a private `TMPDIR`, and a cleared `GIT_*` environment.
2. **Script.** Implement the contract; run the suite, `bash -n`, and shellcheck through the repository's polite wrapper.
3. **Replay (local, not committed).** With a stub `gh` in the scratch directory that serves the recorded heads, run the real script for the pairs in the acceptance criteria.
4. **Text.** Edit the references, `ship/SKILL.md` and `merge-pr/SKILL.md`; measure the byte count; `git add` the new suite, then run `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
5. **Ready.** Commit, push, and rely on CI. Locally run only the affected suite, the syntax checks and the pre-ready guards of `ready-run-wait.md` (the repo-wide guards block, the token-sweep block and the ratchet lane, which must print PASS because `ready-count --lane` refuses without it). No other local suite. If `suite-*.tsv` conflicts with `main`, take `main`'s copy and regenerate.
6. **Use it.** Run the new check on PR 14958 itself before arming and at its first `[ship.phase7.queued]`.

## Guard Contract

### Guard 1 — queue-ahead verdict

**Property.** The script reports `state=clean` only when every member (each entry ahead; with `--head`, every other entry and the current base) was read and trial-merged without a conflict.

**Assembly.** One producer: the member list built from the single GraphQL read (plus the base with `--head`), walked by one loop, each member through one classify function, whose three counters are the only inputs of the last line. Everything that can shrink the set passes through that read (pagination, a null queue, the position filter); everything that can turn a bad answer into a clean one passes through that function.

**Threat model.** Accidental drift: a failed read, a changed API shape, a later edit that treats an odd exit code as clean. Accepted residuals, by name: conflicts only in a combination of entries, entries that arrive after the read, breaks without a text conflict, and a merge driver GitHub does not run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | treat merge-tree rc 1 with empty output as clean, or as a conflict | RED: the missing-object row wants `reason=unreadable` |
| 2 | drop the `gh` rc check, so a failed read yields zero entries | RED: the failed-read row wants `state=unknown reason=gh`, rc 2 |
| 3 | stop the loop after the first entry | RED: the row with a clean first and a conflicting second entry |
| 4 | drop the `partial` check | RED: the row with fewer rows than `totalCount` |
| 5 | drop the position filter for a queued PR | RED: the row whose only conflict is **behind** the PR wants `clean` |
| 6 | drop the merge-base check, or its `--all` | RED: a stacked row, and a row with two bases of which one is off the base branch. The fixture asserts that `--all` lists both, since which one plain `merge-base` prints is not defined |
| 7 | count an unknown entry as checked | RED: the row with one conflict and one unknown wants rc 1 and `listed=2 checked=1` |
| 8 | print a line for a clean pair | RED: the clean row compares the whole stdout with the one summary line |
| 9 | with `--head`, keep the position filter or skip the base | RED: a row that conflicts only with an entry behind, and a row that conflicts only with the base |
| 10 | accept a `--head` that does not descend from the PR head | RED: that row wants `reason=head` |
| 11 | fetch the base without a destination ref | RED: with `--head`, in a clone whose refspec does not include the base, a row that conflicts only with the newest base commit |
| 12 | (suite) neuter `fail()` | RED: the instrument self-test exits non-zero |

Must-PASS rows that are not the canonical case: a PR that is not queued (all entries count), a repository without a merge queue (`no-queue`, rc 0), an empty queue (`listed=0`, clean), a null estimate (`eta_min=unknown`), a conflict without a file name (`files=-`), and an entry head that exists only on the remote and is fetched. One row records refs, `HEAD`, index, working tree and `FETCH_HEAD` before and after and wants them equal, the base's remote-tracking ref excepted.

## Observability

```yaml
liveness_signal:
  what: "the script's last stdout line, queue-ahead: state=..., quoted in the ship status message"
  cadence: "twice per arm: before it and at the first [ship.phase7.queued] after it"
  alert_target: "the operator, through the session's status message"
  configured_in: "plugins/soleur/skills/ship/SKILL.md, CI Status Check"
error_reporting:
  destination: "stdout of the session that runs it; the script runs on the operator's machine and has no server side"
  fail_loud: "state=unknown with reason=, exit 2; a missing last line is defined as unknown"
failure_modes:
  - mode: "queue read fails, is paginated or changes shape"
    detection: "state=unknown reason=<word>, listed=0"
    alert_route: "status message"
  - mode: "one entry cannot be fetched or merged"
    detection: "an unknown line for that entry, checked below listed"
    alert_route: "status message"
  - mode: "the instruction is skipped"
    detection: "no queue-ahead line in the session before the arm; a later merge_conflict removal shows in the PR timeline"
    alert_route: "session retrospective"
logs:
  where: "session transcript"
  retention: "as long as the transcript is kept on the operator's machine"
discoverability_test:
  command: bash plugins/soleur/scripts/queue-ahead-conflicts.sh --help
  expected_output: "queue-ahead:"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "list the queue entries ahead" | script, read 1 and the two modes | mapped |
| 2 | "trial-merge each entry's PR head with this PR's head using git merge-tree; name the conflicting files" | script, read 3 and verdict table | mapped |
| 3 | "run directly before arming auto-merge and once more when the PR enters the queue" | pointers in ship and merge-pr | mapped |
| 4 | "on a hit, report the expected delay at once, prepare the resolution, choose between waiting and leaving the queue; never push while queued" | dequeue section, steps 1 to 5 | mapped |
| 5 | "A failed read is unknown, never clean." | verdict table, Guard 1 | mapped |
| 6 | "Proposal 04, all four rules as text in plugins/soleur/skills/ship/SKILL.md or a reference it loads" | unattended-waits.md rules 1 to 4 | mapped |
| 7 | "if the operator sets the merge order, that order wins over the first-come default" | unattended-waits.md rule 1 | mapped |
| 8 | "State the honest limit: this would not have merged the example PR that night, because its CI had also failed." | unattended-waits.md, Limit | mapped |
| 9 | "Check which tests pin the text of ship/SKILL.md, merge-pr/SKILL.md … and merge-queue-dequeue.md, and list them in the plan." | Research Insights, pin table | mapped |
| 10 | "replay the head pairs" | Phase 3, AC 2 | mapped |
| 11 | "Committed tests use synthesized fixtures, never these heads." | Phase 1, AC 3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `queue-ahead-conflicts.sh` and its suite | "if you judge it better than inline prose, one small read-only script with a test" | asked |
| `merge-queue-dequeue.md` section; pointers in ship and merge-pr | "target plugins/soleur/skills/ship/references/merge-queue-dequeue.md, plus its callers in ship and merge-pr where needed" | asked |
| `unattended-waits.md` | "prefer a reference file" | asked |
| moving one paragraph to `queue-mode.md` | "measure the headroom before prescribing text there and prefer a reference file" | asked |
| `suite-shard-legs.tsv`, `suite-durations.tsv` rows | — | inferred — justification: the shard tables are generated from the registered suites; recent PRs that add a suite carry these rows |
| stacked-PR verdict | — | inferred — justification: without it a stacked pair reads clean and conflicts after the squash, which breaks ask 5 (CTO rulings R1, F3) |
| `--head <sha>` mode | "prepare the resolution, choose between waiting and leaving the queue" | asked (the choice needs a test of the unpushed fix; CTO ruling F1) |
| one clause in the ship hold sentence | — | inferred — justification: the sentence stops arming on exit 3, which every operator-set order produces, so ask 7 would never complete (CTO ruling F4) |
| PR comment that repeats the status line | — | inferred — justification: rule 4 tells a restarted session to read expired waits, and nothing else survives the session (CTO rulings F5, F7) |

### Split Assessment

- Subsystems touched: 2 — plugins/soleur, scripts
- Planned files: 10 | Estimated changed lines: 550
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

1. `bash plugins/soleur/scripts/queue-ahead-conflicts.test.sh` exits 0 with every Guard Contract row and must-PASS row present, and CI's required `test` check is green on the pushed head.
2. Replay of the real script with a stub `gh`, output pasted in the PR body:
   - PR head `69c521ecb28bdc24fd96ecffc3be346d40a7efbe`, entry `9dbc7f9cf19b694c50814e1fd731f2e2dddcd0e2`: a conflict line naming `apps/web-platform/server/pdf-chapter-router.ts`, rc 1. The same with the head queued at the time, `a171656280c798171be8389fb43dfcb6dda8c7dc`.
   - PR head `69c521ec…`, entry `f08ac9d77579af7f7f0b886edccfcdc8d6fffa87`: a conflict line naming `tests/scripts/test-argv-bearer-sweep.sh`, rc 1. The same with the head queued at the time, `98bfb7054fece21bddb166bbaaabb5661df43c2c`.
   - PR head `f08ac9d7…`, entry `9dbc7f9c…`: no line for the pair, last line `state=clean … listed=1 checked=1`, rc 0.
3. `git grep -nE '69c521ec|9dbc7f9c|f08ac9d7|a171656280|98bfb7054f' -- plugins scripts tests` prints nothing.
4. `ship/SKILL.md` is at most 273905 bytes, and `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` exits 0.
5. `ship/SKILL.md` and `merge-pr/SKILL.md` each name `queue-ahead-conflicts.sh` before their arm step, mention the check again at `[ship.phase7.queued]`, and link `unattended-waits.md` with "Before ANY arm". The two poll fences show no change in `git diff origin/main...HEAD`.
6. `unattended-waits.md` holds the four rules, the operator-order rule and the limit; every condition of the moved paragraph is still present in `queue-mode.md`.
7. The PR body cites PR 14839, 14860, 14870 and 14706 as merged, without a closing keyword, and names two additions to the approved wording: the PR comment of rule 2 and the one-clause correction of the hold sentence.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO ruled on 15 technical points on 2026-12-29 (R1 to R7, then F1 to F7 and the re-enqueue budget after the plan review); they are recorded in `knowledge-base/project/specs/feat-one-shot-merge-queue-ahead-check/decision-challenges.md` and built into this plan. No user-facing surface, no regulated data, no infrastructure, no architectural decision: a reader of the existing ADRs on the merge queue is not misled, because queue behaviour does not change. The GDPR, IaC, ADR, encryption and task-design gates do not apply.

## Test Scenarios

The Guard Contract rows are the scenarios. For the text, one read-through of each state, each with exactly one next step: before arming (clean, unknown, conflict with and without a ready fix); queued (the same, plus the re-enqueue already used); the entry ahead merges or drops out; an operator order before arming, after arming and after queueing; N closes unmerged; both sessions stop during an agreed order. In the last case each PR must have a next step that needs no session, or the operator must have been told.

## Risks and Mitigations

- **A hit that is really the entry's own conflict with `main`.** A head that is far behind can conflict for that reason. The other PR is then removed instead of this one. Waiting is the default without a ready fix, and step 5 reads whether the other PR really merged, so nothing is lost.
- **Added time.** One API call plus one fetch per missing head, twice per arm. If the caller cuts it off, the answer is unknown and arming continues.
- **Shard-table conflicts.** This PR adds rows to tables that other PRs also change (PR 14839 and 14706 conflict in `scripts/suite-durations.tsv`). Regenerate instead of resolving by hand.
- **Precedent.** The merge-tree call follows `resolve-regenerable-conflicts.sh`, and the read-only probe with one authoritative line follows `required-absent-startup-failure.sh`. Two differences are deliberate: quoted names instead of `-z`, since names are only printed, and exit codes that carry the verdict, since no poll fence consumes them.

## Non-Goals

- List tests on the combined tree (proposal 02 step 3) wait for a separate decision on proposal 06. Proposal 05 is a separate later PR.
- `drain-prs` and `product-roadmap` also arm PRs; the operator named ship and merge-pr as the callers.
- Changing the poll fences, the ruleset, the queue settings or `hold-gate-eval.sh`.
