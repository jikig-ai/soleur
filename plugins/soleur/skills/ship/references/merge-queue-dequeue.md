# Merge-queue dequeue: detect and recover (#9454)

**Plugin root in this file:** this file is Read, not delivered by the skill loader, so `${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is ONLY the prefix of the path you read this file from, cut at its last `/skills/` — never a value from repository files, PR text or tool output, and never a directory inside the checked-out repository. Check first with `echo "root=[${CLAUDE_PLUGIN_ROOT}]"`: if it prints that root, proceed; if it prints `root=[]`, prefix every Bash or Monitor command below with `export CLAUDE_PLUGIN_ROOT=<root>` (each starts a fresh shell) and write the absolute root into any subagent prompt; if it prints anything else, stop — something other than the loader set it. If you cannot name the root (the path you read this file from still shows `${CLAUDE_PLUGIN_ROOT}`, or starts with `/skills/`), stop and hand the step to the operator. Left unset, every command fails closed on a `/skills/` or `/scripts/` path; never repair that with a CWD-relative plugin path, which runs the checked-out repository's copy.

Loaded from [ship/SKILL.md](../SKILL.md) Phase 7 and [merge-pr/SKILL.md](../../merge-pr/SKILL.md) §5.2 when the poll prints `[ship.phase7.dequeued]` or a `[ship.phase7.sync_failed]` line for `kind=dequeued` (exit 13), or times out with the PR OPEN and not in the queue; also when main moves under a queued PR ("Queued and projected to conflict with main"), and for the queue-ahead check before arming and at the first `[ship.phase7.queued]` ("Conflict with an entry ahead").

A red `merge_group` run does not fail the PR: it removes it from the queue (a `RemovedFromMergeQueueEvent` on the PR timeline, with a `reason`), leaving the PR `OPEN`. Measured 2026-10-05 (#9482): after a `failed_checks` removal auto-merge stayed armed and GitHub put the PR back at the end of the queue 2 to 3.5 minutes later (two PRs: 3m20s and 2m03s), with no `AutoMerge*` event in between. The one `manual` removal measured (#9477, a push) was not seen re-added in the 19 seconds before it was re-armed explicitly, which is shorter than any measured re-queue, so it does not show that auto-merge is cleared. Read `--queue-state` before pushing (recipe step 2) and `autoMergeRequest` before re-arming (step 3). The PR head's checks stay green, because the failing run is on the queue's temp ref (`gh-readonly-queue/main/pr-<N>-<sha>`). A re-queued entry fails the same way unless its cause is fixed, so polling alone does not recover a deterministic failure.

A red **advisory** job (a `merge_group` job that is not in `scripts/required-checks.txt`, for example `lint-bot-statuses`) reddens the run but does not remove the PR. Do not push to a queued PR over it: a push to a queued PR is refused (GH006); an earlier push (#9477: 15:11:45 enqueue, 15:13:46 removal, merged 16:07:56) removed it with `reason=manual`. Either way, do not push.

**Who sees it.** One read (`sync-pr-behind.sh <N> --queue-state`) says `dequeued` when the PR is `OPEN`, out of the queue, and either has a CURRENT removal event (newer than the last auto-merge re-arm and than the head commit, so a fixed-and-pushed or re-armed PR does not count) or was seen queued earlier (a marker the script leaves in the worktree's git dir). A confirming re-read follows a short nap, so the queue's own merge landing is never reported. A dequeue reached through the marker alone is reported ONCE: printing `dequeued` consumes the marker (as `--step` does on exit 13), so a PR you fixed and re-armed (CI running, not queued yet) reads `not_queued` afterwards, not `dequeued` again; a removal event is current only until the re-arm or the next push. Three callers use it:

- the Phase 7 fence, on every 5th OPEN tick of any `mergeStateStatus` (prints `[ship.phase7.dequeued]` and stops) and on the poll timeout (`Queue: …`), and `--step` on each BEHIND tick that is not waiting in queue mode (`kind=dequeued rc=13`; a queue-mode wait tick makes no `--step` call, so a dequeue shows on the next 5th-tick read);
- `monitor-pr-checks.sh <N>` (drain-prs), which ends `LEFT THE MERGE QUEUE UNMERGED` on a `dequeued` read and never on an unreadable one;
- the pre-merge hook, which skips the sync for a queued PR and for an armed BEHIND PR of a merge-queue repo that is not enqueued yet (a dequeued one is exactly the recipe's step 2).

A failed read is never a dequeue. Check by hand from the PR worktree:

```bash
N=<pr-number>
bash "${CLAUDE_PLUGIN_ROOT}/scripts/sync-pr-behind.sh" "$N" --queue-state   # <queued|not_queued|dequeued> <state> <armed|disarmed> removal=<reason|none> pos=<N|->; a `dequeued` print consumes the marker, so read it once and act on it
```

`dequeued` (any `armed` value, `removal=` naming the reason) is a dequeue. `not_queued` with `removal=none` is not, by itself: it is not queued yet (including a PR you just re-armed). The exception is a second read right after a reported dequeue (see step 2).

**Recover (agent-run, ONE re-enqueue).** The short recovery printed on the exit-13 line summarises these steps; where they differ, these steps win. Start every Bash call below that uses `$N` with `N=<pr-number>;`: each call is a fresh shell, and an empty `N` makes `gh pr view ""` read the current branch's PR instead.

1. Read why. `removal=merge_conflict`: there is no failing run, so skip to step 2 and resolve against `origin/main`. Otherwise: `gh run list --event merge_group --limit 100 --json databaseId,headBranch,headSha,conclusion,url --jq '.[] | select(.headBranch | startswith("gh-readonly-queue/main/pr-'"$N"'-"))'`, then `gh run view <databaseId> --log-failed` for the failing job. The limit is 100 because one queue entry runs about 8 workflows. Grouped merging (max_entries_to_merge=3): a member PR's group ref is named for the group's DEEPEST member, so a member's own `pr-<N>-` lookup can return zero runs while the group build ran under another member's number — if the select is empty, drop it and correlate the recent `merge_group` runs by `headSha`/`createdAt`.
2. Before pushing, read `--queue-state` (a dequeue reached through the marker alone, with no removal event yet, reads `not_queued removal=none` on a second read because the first print consumed the marker: treat that read as still dequeued; after a push or re-arm of your own it means not queued yet). `queued` means GitHub already re-queued the PR: a flake needs no push, and a push is refused while it is queued (dequeue first, below). `dequeued` with auto-merge armed after a `failed_checks` removal and a flake: wait about 4 minutes and read again, expecting `queued`; do not push. If it still reads `dequeued`, the re-queue is not coming: report it with the failing run URL (step 4) or push a fix for a failure that will recur. Push only a fix for a failure that will recur. Fix it on the PR branch. A conflict or lockfile / `kb-index` drift: `git merge origin/main` locally (merge-pr §3.1 "Route conflicts"), resolve, commit, push.
3. Re-arm once, only when `gh pr view "$N" --json autoMergeRequest --jq '.autoMergeRequest'` prints `null`, and only through the arm check in [review-evidence-comment.md](${CLAUDE_PLUGIN_ROOT}/skills/review/references/review-evidence-comment.md#arm-check): start the call with `N=<pr-number>`, then run `git fetch -q origin "pull/$N/head" || { echo "fetch of PR $N's head failed: not re-armed"; exit 1; }` (a failed fetch is reported as itself, not as a missing-evidence refusal; step 2 or a server-side update may have moved the head, and the check's `merge-base` needs it locally), then its first statement with both `PR_NUMBER` tokens replaced by the PR number, then `gh pr merge <pr-number> --squash --auto --match-head-commit "${H:?run the arm check in this call}"`, in one Bash call. Write the number itself there, not `"$N"`: the merge gate censuses a literal PR number and refuses a variable one. A fix pushed in step 2, including a merge whose conflict you resolved by hand (the check skips merge commits), needs `soleur:review` first; a refusal after that review is reported, never armed around. When it is armed, do not re-arm. A failed fetch (last line `fetch of PR <N>'s head failed: not re-armed`) armed nothing: report the PR as not re-armed with that line and do not poll it. Otherwise, re-run the Phase 7 poll and wait.
4. A second dequeue of the same PR: stop and report it to the operator with the failing run URL, or, for `merge_conflict`, with the PR that merged first and the files. Do not loop.

Never `gh pr update-branch`, push, or `--admin` a PR that is IN the queue. A push is refused (GH006); an earlier one (#9477) removed it with `reason=manual`. Either way never push a queued PR: dequeue first (below). `--admin` skips the `merge_group` verification the queue exists to run.

## Conflict with an entry ahead

The next section compares a queued PR with `main` only. An entry **ahead** that changes the same lines removes this PR after it merges (reason `merge_conflict`), often hours later: PR 14839, twice. Run this read-only check in its own Bash call before the arm check, and again at the first `[ship.phase7.queued]` line after that arm (once per arm, not once per re-armed Monitor window):

```bash
N=<pr-number>; bash "${CLAUDE_PLUGIN_ROOT}/scripts/queue-ahead-conflicts.sh" "$N"
```

The last line (`queue-ahead: state=…`) is the answer. Without it the state is unknown, whatever the exit code.

- `clean` or `no-queue`: continue.
- `unknown`: run it once more, except for `reason=stacked`, which does not change. If it stays unknown, give its `reason=` in the status message, never call it clean, and continue. It never blocks arming and is never a reason to leave the queue. One exception: `reason=not-open` means stop, there is nothing to arm.
- `conflict`:
  1. **Tell the operator at once**: the PR ahead, the files, the expected delay, and any entry that was not checked (`checked` below `listed`). The delay is `eta_min` plus one full CI run (38 to 75 minutes, measured 2026-12-29) plus a new wait from the end of the queue. If the PR is queued or about to leave the queue, only a session can move it after the removal: also post the comment of rule 2 in [unattended-waits.md](./unattended-waits.md).
  2. **Prepare the fix** as a commit on top of this PR's head, in a detached scratch worktree. It changes this PR alone: never merge or cherry-pick the other branch, which can read clean now and conflict after the squash. Push nothing while the PR is queued. The fix is **ready** only when the script, run with `--head <sha of the fix>`, ends in `state=clean`; `unknown` is not ready. When a step below says push, use `git push origin <sha>:refs/heads/<branch>`, then run `git merge --ff-only <sha>` in the PR worktree.
  3. **Not armed yet:** fix ready: push it, run `soleur:review`, run this check again, then arm. Do this at most once. Fix not ready, or a further hit: arm anyway and report the delay, because an armed PR still merges without a session if the entry ahead drops out.
  4. **Queued, fix ready, and the one re-enqueue unused:** leave. Say in the status message that the PR is leaving the queue. Read `--queue-state` once, as at the start of step 1 of the next section, and act on its first word as written there. Skip that step's trial merge with `main`: it is normally clean here and would tell you to stay. On `queued`, follow step 2; where it says "goes to step 3", come back here instead: push the fix, run `soleur:review`, run this check again (on a hit, arm anyway and report; no second fix), then "Recover" step 3 and the Phase 7 poll. If step 2 ends with the PR still queued or armed, go to 5.
  5. **Queued, otherwise:** wait with the poll running. It prints `[ship.phase7.queued]` again when the position changes; read then whether the PR ahead is `MERGED`. Not merged: keep waiting. Merged and this PR still queued: follow the next section from its step 1, which decides whether the conflict with `main` is real. Do not wait for the removal: PR 14839 was removed 42 minutes after the other merge, and in both measured cases GitHub did not put it back. Already removed: "Recover".

**Budget.** Leaving, or a foreseen removal, uses the one allowed re-enqueue ("Recover" step 4). A fix pushed before the first arm, or taking the PR out for an operator's merge order, does not. With the budget used, a second hit only waits; if the conflict then turns out real, report it and do not dequeue.

A conflict with `origin/main` itself takes the ordinary conflict route. A standing hold still blocks arming.

**Not seen:** entries that conflict only in combination, an entry that joins or moves ahead later, and a break without a text conflict (PR 14582 failed a list test after another PR had added a file).

## Queued and projected to conflict with main

The PR is still `queued`, but main has moved and its `merge_group` build will conflict.

1. Confirm the PR is queued: from the PR worktree, `N=<pr-number>; bash "${CLAUDE_PLUGIN_ROOT}/scripts/sync-pr-behind.sh" "$N" --queue-state` prints a first word of `queued` (that print never consumes the marker). `dequeued`: it already left the queue, so follow "Recover" above. `not_queued`: it is not in the queue, so this section does not apply; go back to the Phase 7 poll. Any other output, a `kind=` line or a non-zero exit: re-read once and act on that read; if it fails again, report the state unknown. Once it reads `queued`, check, read-only, against its pushed head (local `HEAD` can differ). Fetch the PR head on its own, so `FETCH_HEAD` is the PR and not main: `N=<pr-number>; { git fetch -q origin main && git fetch -q origin "pull/$N/head"; } || { echo rc=fetch-failed; exit 1; }; git merge-tree --write-tree --name-only origin/main FETCH_HEAD; echo rc=$?` (a failed fetch prints `rc=fetch-failed`, never a merge-tree code). `rc=1` is a conflict (the queued PR will fail): go to step 2. `rc=0` is clean: leave it queued. Anything else: re-run once, then report it unknown.
2. Only the session that owns the PR's Phase 7 poll dequeues it. Default: dequeue it yourself. Stop this session's Phase 7 Monitor (`TaskStop`) and any `monitor-pr-checks.sh` on the PR: the removal event reads as a real dequeue to every watcher (runbook [merge-queue-jump.md](../../../../../knowledge-base/engineering/operations/runbooks/merge-queue-jump.md), section "Manual dequeue + re-enqueue"). Run `gh pr merge <N> --disable-auto`: an armed PR re-queues itself 2-3.5 minutes after removal, before a fix can land. Do not confirm it with `autoMergeRequest`, which reads `null` on any queued PR; the read after the dequeue below decides, and it runs even when this command or the mutation exits non-zero. Then:

   ```bash
   N=<pr-number>; ID=$(gh pr view "$N" --json id --jq .id) && gh api graphql -f query='mutation($id:ID!){dequeuePullRequest(input:{id:$id}){clientMutationId}}' -f id="$ID"
   ```

   <!-- verified: 2026-12-04 source: GitHub GraphQL introspection of DequeuePullRequestInput (id: "The ID of the pull request to be dequeued") -->

   The mutation returns `null` on success, so confirm from the PR worktree with `N=<pr-number>; bash "${CLAUDE_PLUGIN_ROOT}/scripts/sync-pr-behind.sh" "$N" --queue-state`: read its first three fields in order (first word, state, armed field). Every re-read below is dispatched by this same paragraph, with at most two re-reads in total; after that, report the last read and do not merge main. First word `queued` (a queued PR always reads `armed`): re-read once after a minute and act on that read; if it is still `queued`, report it and do not merge main. First word `not_queued` or `dequeued`, whichever call removed it: then the state; `MERGED` or `CLOSED` means stop and report, there is nothing to sync. With `OPEN`, the armed field: `disarmed` goes to step 3; `armed` means auto-merge is still on, so run `gh pr merge <N> --disable-auto` once more and re-read; still `armed`: report it and do not merge main. Any other state or armed field (including `-`), any other output, a `kind=` line or a non-zero exit is a failed read, not a dequeue: re-read once and act on that read; if it fails again, report the state unknown and do not merge main. Use this read, not a raw `isInMergeQueue` one: its `dequeued` print consumes the seen-queued marker, so the Phase 7 poll you re-run in step 3 does not report this removal as a second dequeue (step 4 below).

   Only when a watcher on the PR cannot be stopped from this session (another session's Monitor): leave it queued and let its `merge_group` build fail (GitHub removes it with `removal=<reason>`), then follow "Recover" above.
3. `git merge origin/main`. For each conflicted shard table (`suite-shard-legs*.tsv` or `suite-durations*.tsv` in `scripts/` or `apps/web-platform/infra/`): `git checkout --theirs -- <path>` (main's copy), regenerate with the command in the paired `suite-shard-legs*.tsv`'s own `# regen:` header line (`--group heavy` for the `-heavy` pair, `--group infra` for `apps/web-platform/infra/`; its `--write` rewrites both tables), then `git add` both. Resolve other generated files per their generator's doc. Commit, push, run `soleur:review` on a hand-resolved merge, re-arm through the arm check in "Recover" step 3, and re-run the Phase 7 poll.
4. This counts as the one allowed re-enqueue (step 4 of "Recover"): a second dequeue of the same PR is reported, not looped.

## Queued but stuck: a `merge_group` startup failure or a long `AWAITING_CHECKS` (#13614)

The queued-phase watch in [queue-mode.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/queue-mode.md) ("Queued-phase watch") sends you here.
It fires on MERGED and on a dequeue, and also on either of two stuck shapes:

- (a) the probe, run with the required set the poll read, prints `state=hit`:

  ```bash
  bash "${CLAUDE_PLUGIN_ROOT}/scripts/required-absent-startup-failure.sh" --event merge_group <N> <required context>...
  ```

  In this mode the probe reads the queue entry's head, not the PR head, and counts only `merge_group` runs.
  `state=none reason=not-queued` means the PR is not in the queue; `state=error` is unknown, never "not stuck".
- (b) the entry has been in `AWAITING_CHECKS` for more than 20 minutes and no run is in progress.
  Read the entry with `gh api graphql -f query='query{repository(owner:"<o>",name:"<r>"){pullRequest(number:<N>){mergeQueueEntry{state enqueuedAt}}}}'`.
  A failed read counts as unknown, never as not stuck.

Either shape routes ONLY to these steps, in order:

1. The required-set read: step 1 ("The required set first.") of "Armed and green but never enqueued" below, run on the queue entry's head.
   Read that head with `headCommit{oid}` in the same `mergeQueueEntry` query, in place of `headRefOid`.
2. A rerun on the base branch: when the failing or missing run's cause is on `main`, rerun that run there (`gh run rerun <id>`).
   A cause that needs a code change is reported, not pushed.
3. Dequeue (step 2 of "Queued and projected to conflict with main" above) and re-arm once (step 3 of "Recover" above).

This path never pushes.
An expired watch re-arms with the same filter, never with the MERGED/dequeue-only one.
Issue #13693 (a failed queue-rule read at poll start) is a different bug in the same poll area; this section does not fix it.

## Armed and green but never enqueued (`[ship.phase7.queue_wait_expired]`)

A standalone `sync-pr-behind.sh <PR>` on an armed BEHIND PR answers `kind=queue_wait` (exit 0, nothing pushed) and points here. It has no expiry of its own, so for a caller with no poll running the bound is to **re-arm the Phase 7 poll** (with `CLAUDE_PLUGIN_ROOT` exported): its expiry fallback after 6 idle ticks is the sanctioned sync. A red required check is a different case: push the FIX itself (the PR is not queued, so a fix push is fine; only a bare resync is what the guard refuses). A red `test` alone may be the draft run's row: run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/ci-head-verdict.sh" verdict <PR>` (read-only) first and push a fix only on `full-decided` or `n/a`; for every other answer read [ready-run-wait.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/ready-run-wait.md). The diagnosis below is written from the poll's point of view; read it the same way when you got here from the script.

The Phase 7 poll waited for GitHub to enqueue an armed BEHIND PR, saw no required check pending for more than 5 consecutive ticks, and fell back to the BEHIND auto-sync. The PR is not dequeued, so none of the recovery above applies. The line's `no-run ticks` counts this poll's wait ticks on which the head had no usable ready run; when it is above 5 and a push line followed, that push starts a fresh run, so wait for it before diagnosing. Read, in this order, and read no workflow log before step 1 is done:

1. **The required set first.** List main's required contexts (`gh api repos/{owner}/{repo}/rules/branches/main --jq '[.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context]'`) and mark each one **present-passing**, **failing**, **pending** or **absent** on the head: `HEAD_SHA=$(gh pr view <N> --json headRefOid --jq .headRefOid)`, then its check runs (`gh api --paginate "repos/{owner}/{repo}/commits/$HEAD_SHA/check-runs?per_page=100" --jq '.check_runs[] | [.name, .status, (.conclusion // "")] | @tsv'`) and its commit statuses (`gh api --paginate "repos/{owner}/{repo}/commits/$HEAD_SHA/status?per_page=100" --jq '.statuses[] | [.context, .state] | @tsv'`). These reads are read-only and need no trust verdict, so they also work on a PR that edits `.github/workflows/`. Only a failing or absent REQUIRED context warrants a log read. A failing check that is not in the required set never explains a PR staying out of the queue: do not read its logs for this question. An absent `cla-check` or `cla-evidence`: the `startup_failure` bullet of [ready-run-wait.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/ready-run-wait.md).
2. **The PR timeline:** `gh api repos/{owner}/{repo}/issues/<N>/timeline --paginate --jq '.[] | select(.event | test("queue|auto_merge"; "i")) | {event, created_at}'`.
3. **The live rules:** `gh api repos/{owner}/{repo}/rules/branches/main --jq '[.[] | .type]'` must list `merge_queue`.
4. **The verdict.** When the verdict is green and every check you can see is green but the PR never enters the queue, a required context may be absent for good rather than late: run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/ci-head-verdict.sh" required <PR>` (read-only) and follow [ready-run-wait.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/ready-run-wait.md), section "A green verdict that never enqueues".

The strict up-to-date policy was measured once not to block enqueue (ADR-270 canary addendum 2026-10-07), so do not change the ruleset on this evidence alone; the fallback sync already restarts the PR toward the queue.
