---
title: "fix: save to git-data after merging a branch older than the last save"
type: fix
date: 2027-01-01
slug: fix-store-save-refused-after-merging-older-branch
branch: feat-one-shot-15060-store-shallow-push
issue: 15060
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix: save to git-data after merging a branch older than the last save

## Enhancement Summary

**Deepened on:** 2027-01-01. **Reviewers:** architecture, TypeScript, simplicity, security, test design, flow analysis, and the CTO agent for the
open technical points (rulings E1 to E5, G1, G2, G5). All halt gates of the deepening step pass.

**What changed**

1. The helper ref's lease always comes from the newest listing. With the first listing's value every repair, and every save after a stopped one,
   would have been refused (measured).
2. The refusal text is `Could not read <commit id>`, never the bare words: git prints `Could not read from remote repository` for every ssh failure.
3. After a failed helper, one head gets a turn on its own, so one bad or huge head cannot keep the others out for good.
4. A save that a shutdown has marked never clears that marker itself. Otherwise it could remove the protection of a later save.
5. Three git settings of the workspace are overridden for store pushes. One of them (`push.recurseSubmodules=only`) makes git send nothing and
   report success today (measured).
6. The tests now say which push did what, so the repair cannot hide a broken first helper.

## Overview

When a session ends, the app pushes the workspace's history to the shared git-data store. The store is shallow on purpose: it holds
history only back to the first save. If a user merges a branch that forked before that point, git wrongly assumes the store has the fork
point. It sends a pack the store cannot complete, and the store refuses the save: `pack has N unresolved deltas`. Every later save of that
workspace is refused the same way.

The fix tells git, for the helper push only, where the store's history ends. A save that needs it first pushes one helper commit that has all
commits to be saved as its parents. That push runs with a temporary shallow file, which is removed afterwards. Then today's pushes run
unchanged, and the helper is deleted. A save that does not need this is pushed exactly as today.

Measuring during planning changed the ruled shape in two ways. All numbers are in
[measurements.md](../../specs/feat-one-shot-15060-store-shallow-push/measurements.md).

1. **Naming the store tips alone is too slow.** On the real commits that push took 109 s, and the app stops a store push after 60 s. With the
   fork points named as well it took 20 to 35 s (M5, M12).
2. **A push stores only the first ref that adds a boundary.** git's `receive-pack` drops the refs after it (M8). The helper commit gives all
   boundaries to one ref, so the normal refs can follow together.

**What is proven and what is not.** The mechanism is proven: the real commits give the production error, and the fix makes the same save
pass. That production failed for this reason is inferred. The production count of 4 was **not reproduced, and this gap stays open**: the
replay gives 5 or 7 for a store that starts on the day production's first saves were made (M2, M3), and two attempts to repeat it with
GitHub's own packs did not finish (M10). How that workspace's two working copies came to hold full history is not known either (M4). A refusal while the cut
is in use would disprove the diagnosis, so the failure report says whether the helper push was used and what came of it.

**This plan contains no automatic merge.** Merging starts a web-platform release, so the merge waits for the user's typed go that names the
exact command.

## Research Insights

**Premise Validation.** #15060, #14013 and #11737 are open. #12867 is closed and its final check printed GO (2027-01-01 01:02 UTC), so the
issue's "merge after that flip" hold is over. All cited files exist on `origin/main`. The collision check found two open pull requests that name #15060:
this one (#15119) and #15026 (another branch; it mentions the issue only for a standby hand-off). Better Stack shows exactly two refused
saves of this kind, 2026-12-29 16:19 UTC (web-2) and 16:29 UTC (web-1), same workspace and same push. No ADR rejects this mechanism.

**Property List.**

1. A save that merges a branch older than the store's start lands.
2. A save that works today still works, and a linear save is pushed the same way.
3. The store stays valid, and a full store stays full.
4. The workspace's own history and `.git/shallow` do not change.
5. No other git call can run with a false view of history.
6. Telemetry shows, without asking anyone, that a refused workspace saves again.
7. A save that this fix makes longer leaves its marker and page if the process stops.

**Cut List.**

- "Cut at the tips only" → property 1, but too slow → replaced by tips and edges.
- One push per ref that adds a boundary, with limits of 16 pushes and 180 s, and a check of every ref → properties 1 and 2 → cut; one helper
  commit gives both, and today's pushes stay as they are.
- A general `extraEnv` exception → property 1 → cut; a typed option covers it and keeps property 5.
- A new validated reader of `.git/shallow` → property 4 → cut; `readShallow` in `git-isolated-push-dir.ts` already does it.
- A new network call for the full listing → property 1 → cut; the existing `ls-remote` already receives it.
- A new follow-through scheduler → property 6 → cut; the daily sweeper exists and has the credentials.

**Code facts that shape the work.**

- `transport` in `replicateUnderChain` is the only push caller of `gitWithPrivateKeyAuth`.
- `gitWithPrivateKeyAuth` spreads `opts` into `execFile`, so a new option must be taken out first. Its `finally` already removes two temporary files.
- `host-git.ts` is a leaf: a test pins its imports, so it cannot import `readShallow`.
- 44 test files mock `git-auth`. The real-git helper `runGitDataLocal` reads only `cwd` and `timeoutMs`; it would drop a new option silently, and the
  new tests would then pass or fail for the wrong reason.
- Every store push needs the two push options (lease generation and worktree id); the pre-receive hook refuses a push without them.
- Rows of the pre-push suite that save from a depth-1 clone ("(R1)", "(F1)", "store AHEAD and the tip is missing locally", "(A6) a store tag on a
  BLOB") can now see one more push first. They must find a push by its lease, not by its index.
- A push to `main` that touches `apps/web-platform/infra/**` starts a production Terraform apply. This PR therefore changes no file there.

**Learnings applied** (under `knowledge-base/project/learnings/`).

- `test-failures/2026-10-27-shallow-fetch-red-trigger-is-a-shallow-store-not-a-deep-ref.md`: make the store shallow in the fixture, not the ref deep.
- `test-failures/2026-11-11-the-fake-transport-raced-the-push-and-the-guard-rows-sampled-one-push.md`: assert over every push, not the first.
- `2026-10-31-an-atomic-flag-turned-one-stale-ref-into-a-permanent-stall-and-my-clean-scan-had-no-control.md`: one bad ref must not stop the others
  for good.
- `2026-09-19-cleanup-on-failure-is-a-property-of-the-window-not-the-arms.md`: test the file's removal by position, not by named error.
- `2026-09-28-my-pager-read-its-verdict-from-bytes-the-tenant-could-write.md`: log counts and closed reasons, never ref names.
- `2026-12-31-a-ban-on-the-transport-did-not-stop-the-request.md`: test the real environment of the child, not the option.

**External research:** none. The behaviour is specific to git's own receive side and was measured directly. Community registries have no
matching skill or agent.

## Stack Skills

- soleur:typescript-node (the app's own ESLint and `tsc --noEmit` win; named exports, `node:` imports, a
  discriminated union for the plan's result, TSDoc on exports)
- soleur:nextjs-react (stack=nextjs, app_dirs=apps/web-platform, next_bundled_docs=present; no page or component changes here)

## Research Reconciliation: Spec vs. Codebase

| Issue or brief says | What was found | Plan response |
|---|---|---|
| Declare the store tips as boundaries | Passes, but sends all history below the fork point: 109 s against a 60 s limit | Also name the fork points (ruling D1) |
| "the store tips the client holds" | git leaves out history reachable from **every** ref the store lists, peers' included; the check lists only the member's own | List all refs (D2) |
| A merge from a fork older than the store's **newest** commit fails | Only a fork older than the store's **oldest** commit fails; one inside its range is accepted today (M6, row 4) | The failing test forks below the store's start; a second row covers a fork in range |
| One push per step | `receive-pack` stops after the first ref that adds a boundary (M8) | One helper commit brings all boundaries in through one ref (C1) |
| `host-git.ts` allowlist needs an exception | The general list would admit the variable on fetches, which can write a false view down | A typed option for `push` only (D4) |
| PR 15091 touches `git-data-replication.ts` and `host-git.ts` | It also changes `gitWithPrivateKeyAuth` in `git-auth.ts` | Destructure next to its option; see Coordination |
| The fix merges after the last check of #12867 | Final check printed GO on 2027-01-01 01:02 UTC; the issue is closed | That hold is released; the typed go for the merge stays |
| The store save marker proves saves | `git_data_replication_success=1` carries no workspace id | A new line with hashed ids, only for saves that used the cut (D8, C5) |

## User-Brand Impact

**If this lands broken, the user experiences:** the "Not backed up yet" card at the next session start, and, after the working copy is reaped, a
chat whose unsaved commits are gone. A fault in the push order could do this to saves that work today.

**If this leaks, the user's data is exposed via:** commit ids at most. The temporary file holds only those, has mode 0600 and is removed after the
push. Agent sessions run under the same user id, so the mode is not a secrecy control; the key file beside it has the same exposure today. The new log line carries the two hashed ids that failure rows already carry.

**Brand-survival threshold:** single-user incident

## Proposed Solution

### Terms

- **Held tip:** a commit that a ref of the store points to and that the workspace also has. Tags count as the commit they point to. A helper
  ref left over from a stopped save counts too.
- **New commits:** `rev-list <all refs of this save> --not <held tips>`.
- **Edge:** a parent of a new commit that is not new itself (`--boundary`). It is a held tip or, usually, an old fork point.
- **Own boundary:** a line of the workspace's own `.git/shallow`.
- **Old ref:** a ref of this save that adds no new commit, for example a tag on a commit older than the store.
- **The cut:** the commit ids in the temporary shallow file: held tips, edges and own boundaries.
- **Helper commit:** a commit whose parents are the commits this save sends, with the tree of its first parent. **Helper ref:**
  `refs/soleur/worktrees/<id>/carry`. In code the module and the report field are called `carrier`.
- **Rescue head:** today's branch that keeps a newer store tip before the head is moved. **Marker:** today's `backup-pending` file, which shows
  the "Not backed up yet" card and keeps the working copy.

### When a save needs the helper

Two local git calls over all refs of the save decide it. The helper is pushed when there are new commits and at least one of these holds:

- an edge is not the object of a ref in the member's **own** store namespace. A peer's ref can move between our listing and our push, and
  git leaves nothing out for an annotated tag whose object the workspace lacks;
- the new commits include one of the workspace's own boundaries **and** the save has two or more refs. One such ref alone lands today (M8), so the usual
  first save of one branch stays as it is.

Own boundaries must be in the cut, because the file replaces `.git/shallow` for that git process. Only commit ids go in: a tag or tree id
makes git fail. When the workspace holds **none** of the store's tips, peers' included, there is nothing to cut: the helper goes without a file and the
workspace's own `.git/shallow` applies.

### The order of one save

1. The pre-push check, as today. Its listing now covers every ref of the store. If that listing is too large for the 10 MiB limit, list again with
   today's two patterns and count the cut as "cannot be computed", so one member's many refs cannot stop another member's save.
2. The helper push, only if needed: one ref, alone, with the file. Its parents are the commits this save sends (at most 1,024 refs plus the rescue
   heads, as today). Tags on a blob or a tree are skipped.
3. Today's step 1 (rescue heads) and step 2 (heads, then tags, in groups of 256), with the same arguments and leases. They send almost
   nothing, because the store has the commits.
4. After the marker is cleared, the helper ref is deleted. In a shallow workspace git breaks off this delete unless it runs with an empty shallow file (M14), so the delete
   always carries one. A failed delete is a warning, never a failed save. A leftover helper ref seen in the listing is deleted the same way, also when nothing
   else needs pushing.

**Lease of the helper ref.** Every helper push and the delete are forced with a lease, and carry the save's push options. The expected value is always
the one in the **newest** listing (or what this save pushed last), empty if absent. This is the one exception: heads and tags keep the value of the first listing, so a newer
store tip is never overwritten. A lease miss on the helper ref is a failed helper, never `store_moved`.

### When a push fails

Classify in this order. The first two rows stop the save, as today.

1. A refused `.git` shape, a fence, sign-in or connection error: stop. No retry, no helper.
2. A moved head or tag (`store_moved`): stop.
3. A refusal the repair can cure: `unresolved delta`, `missing necessary objects`, `Could not read <40 hex characters>`, `unpacker error`, or a lock text (`shallow file
   has changed since we read it`, `shallow.lock': File exists`). Not when git also says `pack exceeds maximum allowed size` or a local `unable to read`.
4. Everything else: as today, including today's retry for `remote failure`.

A save has **one repair**. It is used at the first failure, and always starts by listing the store again:

| First failure | Repair |
|---|---|
| a push of step 3 is refused (row 3 above) | one helper for **all** refs of this save still missing, later groups included (old refs up to the cap below); then the failed group's missing refs once more, without the old refs left out of the helper |
| the helper push is refused with a lock text | the same helper once more |
| the helper push is refused otherwise, times out, or the helper cannot be computed or built | a helper for **one** head; then the rescue heads; then that head alone, without a retry; then today's groups for the rest |

- **Which head.** The missing heads, the checked-out branch first and then by name, take turns: the index is the number of failed saves of this worktree
  since the last complete one. The counter lives in the shared `saveState`. After a restart the checked-out branch has the first turn again (known limit).
- **Old refs.** The repair names an old ref's own commit in the file, so each one sends a whole snapshot. At most 100 go into one repair, after the heads. The
  rest are then pushed plainly in groups of their own, never together with a head or a carried ref, because a full store takes them. A refusal there does not stop later groups; the save then ends as
  `push_backlog`, and the next save takes the next 100. Known limit: 100 large snapshots can still time out. The heads have landed by then.
- If the repair fails too, the save goes on as today. The store checks every ref it accepts, so that is never worse than today. One report is sent for the helper.

**Time.** The longest time one save can hold its slot goes from 1,110 s to 1,410 s: helper, listing, repair, single head and delete, 60 s each, plus
the local git calls (15 s limit each) and one more listing in the rare too-large case.

**Settings of the workspace.** `gitWithPrivateKeyAuth` adds `push.recurseSubmodules=no`, `push.followTags=false` and `push.gpgSign=false` to every store push. The
first one, set to `only` in a workspace, makes git push nothing and exit 0, so today's save would report success. The others add refs the hook refuses, or fail.
The app's push to the user's own GitHub is not touched.

**A deploy during the save.** Today a save that has begun its store check leaves no marker if the process stops (#14713). A save that uses the helper takes longer, so
it is covered here:

- Just before its first helper push it goes back into `unpushedSaves`. If the shutdown has already begun, it is marked at once.
- It leaves the set in the same tick as the marker clear, or when it fails. So a shutdown during the delete does not mark a save that has landed.
- A save that was marked this way **never clears the marker itself**, not even when it completes. A second save that started during the shutdown may rely on
  it. The cost is one card and one kept copy until the next save.
- All other saves stay as they are; #14713 keeps that part.

### Cost on an ordinary save

Two local git calls. `rev-list --no-walk --ignore-missing` finds the held tips, and `rev-list --boundary` finds new commits and edges (14 ms on the
real commits). Nothing is checked ref by ref. The store is not dialled more often: the existing `ls-remote` only loses its two patterns, and the server
sends the full list either way. How often production needs the helper is not known; a first save of several branches from a shallow clone does.

## Interaction with the pre-push check and later reads

- **The check itself is unaffected.** It compares the member's own refs, lists the store, and may fetch a missing tip. It runs before any
  cut exists, and its fetch never gets the file (the option is refused for any verb but `push`).
- **Its fetch and its `--refetch` path, run against a store that gained a boundary,** do not shorten a full-history workspace: no `shallow`
  file, same commit count, `fsck` clean (M7).
- **A fetched tip is a held tip.** The held tips are therefore read after the check, not before.
- **Restore:** a depth-1 clone, the overlay fetch with `--update-shallow` and the deepen step give the same tree, a clean `fsck` and a working
  next save (M7). Commits below a fork point are not in the store. They are normally on GitHub, as today for everything below the store's start.
- **A leftover helper of another host.** Host A stops after its helper landed, and the next session runs on host B, which does not hold those commits. Host B's save
  deletes or replaces the helper ref; the store's maintenance keeps the commits for two more weeks. Host A's working copy still has them, with a marker unless the process was
  killed hard. Accepted (G2): before this fix they would not be in the store at all.
- **DSAR export and the unsaved-work count** read tips and trees from the store, and every tip's tree is complete. One gap: after a stop in the
  middle of a save, commits that only the leftover helper ref holds are not in the export. Before this fix they would not be in the store at all. The CLO
  ruled that a runbook note is enough.
- **Other readers of the namespace:** the pre-receive hook accepts the helper ref, the unsaved-work count does not take it for a saved ref
  (correct), and restore fetches only heads and tags. `git-data-refs-assert.sh` refuses a store with any other ref name. It runs only by hand, and it
  already refuses production's store because that holds four repositories; the exception goes into the follow-up issue (Phase 6).
- **The store's weekly maintenance** keeps what refs reach down to the boundaries. Growth is one snapshot per old fork point (about 2.5 MB for
  one commit of this repository).
- **A store with full history** keeps it, on one condition: no store ref is moved or removed unless its commits stay reachable. If a peer's ref left a tip that the cut names
  and nothing else held that tip, git would cut the store there (M15). The app meets the condition: it keeps every replaced tip on a rescue head. git leaves an empty `shallow` file there, so `--is-shallow-repository` then says true.

## Implementation Phases

Write each test before the code it covers.

### Phase 0: preconditions

1. Fetch `origin/main` and read the state of PR 15091. If it has merged, merge `main` in first and reconcile the three shared files.
2. Re-read the functions this plan names. Line numbers are left out on purpose.
3. Create this plan's tests in new files where possible, to stay clear of PR 15091's test edits.
4. The commit of this plan makes `preflight-discoverability-test.test.ts` fail until its list names the plan. Add that line first.

### Phase 1: the failing test (RED)

`apps/web-platform/test/git-data-replication-old-fork-real-git.test.ts` (new), on real git through the existing local transport helper:

1. **Fixture.** At C1, `lib.txt` is about 8 KB of fixed, incompressible text. C3 replaces it with unrelated text. A branch forked at C1 changes a few bytes of the C1
   version and is merged on top of C9 with `-s ours`. The store is filled from a `--depth 5` clone, so its history starts at C5. The workspace is a full clone. Build the
   history with one `git fast-import`.
2. **Assert the fixture first:** the store's `shallow` is exactly C5, the store has neither C1 nor its blob, the workspace has no `shallow` file.
3. **(a) Permanent control,** green before and after the fix: today's leased push without a cut is refused with `unresolved delta`, and no store ref
   moved. It also shows if a later git stops making that delta.
4. **(b) The save resolves as `replicated`.** This is the RED row. Commit it failing, before any fix.
5. Run both with the store's `receive.unpackLimit` at its default and at 1: small packs take another path in git than production's 7,082 objects.

### Phase 2: the typed option

`apps/web-platform/server/host-git.ts`: new option `pushShallowFile?: string` on `HostGitOpts`. It sets `GIT_SHALLOW_FILE` only when the subcommand is `push`, `cwd` is set
and the path is absolute. Anything else throws `HostGitRefusedError("extra-env")`. `GIT_SHALLOW_FILE` stays out of `ALLOWED_EXTRA_ENV`.

`apps/web-platform/server/git-auth.ts`, `gitWithPrivateKeyAuth`:

- New option `shallowBoundaries?: readonly string[]`, commit ids and not a path, in a type that only this function takes. Destructure it
  out of `opts` so it never reaches `execFile`. Test it with `!== undefined`.
- An empty list writes an empty file. It is accepted only when every refspec of the push is a delete; otherwise it throws, because it would hide the
  workspace's own boundaries without a word.
- Each id must be 40 hex characters; remove duplicates.
- Write `.git-transport-<uuid>.shallow` (mode 0600) in the existing `try`, beside the key file, and add it to the list the existing `finally`
  removes.
- The three `-c push.*` settings, for `push` only.

### Phase 3: the helper module

`apps/web-platform/server/git-data-push-carrier.ts` (new). It takes a local-git runner as an argument, so it has no import from
`git-data-replication.ts`:

- `planCarrier(git, { gitDir, listing, ownPrefix, refs, withOldRefs })` returns `{ kind: "not-needed" }` or `{ kind: "carry", parents, boundaries? }`. `boundaries` is
  absent when no file is needed.
- Ids go in without duplicates. Only the `--no-walk` lookup may run in batches. The `--boundary` query runs once, over at most 20,000 ids; above that it
  fails, because a split query gives false new commits.
- It reads the own boundaries with the existing `readShallow` (`git-isolated-push-dir.ts`: 64 KiB cap, full ids only).
- `makeCarrier(git, parents)` is one call, `commit-tree <first parent>^{tree} -p <id>... -m <fixed text>`, with `-c author.name`, `author.email`, `committer.name` and
  `committer.email` set to fixed neutral values, never the user's. The local-git runner takes no extra variables and has no stdin, and `user.name` alone loses against a
  planted `committer.name`. No new tree is written. The commit has no ref in the workspace, so the workspace's own gc removes it. Check that the output is 40 hex characters.
- Both run with `-c core.commitGraph=false -c i18n.commitEncoding=UTF-8`: a planted commit-graph or encoding must not change the result.
- Failures are reported as `plan_failed`, `push_failed` or `store_shallow_locked`, with the existing `gitErrorFacts`. `HostGitRefusedError` is thrown on.

### Phase 4: the save

`apps/web-platform/server/git-data-replication.ts`:

- `ls-remote` without patterns in `prePushStoreCheck` and in the retry, with the fallback for a too-large answer. `parseStoreListing` already filters by prefix and ignores the
  helper ref. The plan object also carries the raw listing.
- `Transport` gains an optional second argument with the boundaries. New builders `gitDataCarrierPushArgv` and `gitDataCarrierDeleteArgv`, both with the push options and the lease.
- The helper push before step 1, the classification and the single repair in `replicateUnderChain` (not in `pushStep`, which knows only its own refs), the delete after the marker
  clear. Keep `gitDataRescuePushArgv`, `gitDataLeasedPushArgv`, the grouping and the limits unchanged.
- The timeout class is `killed === true && code === null`, which is how `execFile` reports it.
- The `unpushedSaves` change described above. Log how many saves the shutdown marked.
- Failure reports carry two closed fields. `carrier`: `none`, `landed_with_cut`, `landed_without_cut` or `failed`. `refusal`: `missing_objects`, `shallow_lock`, `timeout`,
  `connection` or `other`. Never a ref name, a path or a peer's id in them.
- New op `git_data_push_cut_failed` for a helper that failed while the save went on: a null error, the closed reason and `gitErrorFacts` only.
- Update the slot-time comment to 1,410 s.

### Phase 5: proof per workspace

- One WARN line, text `git-data store save confirmed`, with both hashed ids and nothing else. No raw id, user hash, ref, commit id or marker state (CLO). It is written when a
  save completed and either its helper **with a file** landed, or the save began with a leftover helper ref whose commit the workspace holds. Without the second case a
  recovery in two steps would leave no proof. It must not contain `git_data_replication_success=` or any phrase of `UFC_PHRASES` in `scripts/jump-flip-preflight.sh`.
- `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh` and its `.test.sh` (new). One SQL query over the hot table and the archive, from
  2026-12-29, on decoded fields (container and host name, as its sibling does), grouped by the **pair** of workspace and worktree hash. It takes as refused the
  push-failed rows with `unresolved delta`, `missing necessary objects` or `Could not read <40 hex characters>`, and as recovered the pairs whose newest confirmed line
  is newer than their newest refusal. It prints `refused=<n> recovered=<m> hosts_refused=<n> hosts_confirmed=<m>` and no hash.

| Exit | Meaning |
|---|---|
| 0 | at least one refused pair, and every one has recovered |
| 2 | at least one pair has not recovered yet |
| 3 | a read failed, no refused row was found, or a hash is `pepper_unset` |
| 5 | from 2027-03-15: any result that would be 2 or 3; from 2027-03-27: always, because refused rows may have expired |

- A row in `git-data-replication.test.ts` reads the script's pattern and matches it against the line the code really emits.

### Phase 6: records

- ADR-068 addendum and a short ADR-050 addendum (see Architecture Decision); the two descriptions in `model.c4`, then
  `scripts/regenerate-c4-model.sh`.
- Runbook `git-data-luks-cutover-5274.md`, "Outage flow":
  - one companion query for these refusals, and how to read `carrier`;
  - `store_shallow_locked` in two saves an hour apart, together with a failed weekly maintenance, means a lock file was left in the store. No SSH step;
  - an access request by e-mail covers the whole store copy, so also read a leftover helper ref in the requester's own namespace;
  - a leftover helper ref stays while some ref of that workspace fails on every save; maintenance keeps its commits for two weeks after it is gone.
- File one follow-up issue (label `domain/engineering`) for the next change to the git-data host: `git-data-gc.sh` removes a `shallow.lock` older than one day, and
  `git-data-refs-assert.sh` accepts exactly the name `carry`, not counted as a head. Both files are under `apps/web-platform/infra/`, where a merge
  starts a production apply, so they are not in this PR (ruling C7). The issue must say: ship the exception before any run of that check on a store
  with one repository that could hold a leftover helper ref; until then exit 27 there may mean only that.
- Comment on #13350: the register's line that the app "pushes only heads and tags" needs a correction after this merge (CLO). Comment on #14713: after a hard kill a helper save may have no marker (G2).

### Phase 7: verification before review

1. The new and the existing suites that touch these files, then the affected gate and `tsc --noEmit`.
2. The new real-git rows with the client on the image's git 2.47.3 and the store side on 2.53.0, in throwaway containers. Two saves at the
   same moment are tested here, not in vitest, whose transport helper runs one push at a time.
3. Time a repair with 100 old tags of this repository on git 2.47.3. Lower the cap if it takes more than about 30 s.
4. The follow-through script once, read-only, against the live rows: it must print
   `refused=1 recovered=0 hosts_refused=2 hosts_confirmed=0` and exit 2.

### After the merge (each production act waits for the typed go)

1. The merge. It starts the web-platform release. Ask for the go with the exact command; never arm auto-merge.
2. After the release, read the deployed version from `/health`.
3. Enrol the follow-through script on #15060 (directive in the issue body with `autoclose=never`, label `follow-through`). The daily sweeper runs it and comments. The agent
   reads the result from telemetry; nobody is asked to check anything.
4. #15060 stays open until every refused pair has saved again. That needs a real session of that user, so the date is open. Limits of this proof:
   - A save from a fresh clone needs no cut and prints no line, so exit 2 does not prove that the workspace is still refused. The refused working
     copy is kept by its marker, so its next save normally does need the cut.
   - The two refusals came from two hosts. At exit 0 the agent closes the issue only when `hosts_confirmed` equals `hosts_refused`. Otherwise it first opens an issue that keeps
     the limits below for the other host's copy.
   - The refused rows leave Better Stack about 2027-03-29. At exit 5 the agent records the last result on the issue and removes the
     label. The remaining limits are then a decision for the user. A missing proof is never recorded as a pass.
5. When the script has passed, remove the confirmed line from the code (CLO: its purpose is then met).

Until then the limits of the issue stay: no replace of web-2, git-data or the bastion, no wiping of workspace volumes or the store, no
deletion of kept generations, no serve mode for web-2. Each host's kept copy counts on its own: a save from one host does not prove the other's copy.

## Files to Edit

- `apps/web-platform/server/git-data-replication.ts`
- `apps/web-platform/server/git-auth.ts`
- `apps/web-platform/server/host-git.ts`
- `apps/web-platform/test/host-git.test.ts`
- `apps/web-platform/test/git-auth.test.ts`
- `apps/web-platform/test/git-data-replication-prepush-check.test.ts` (the four rows named in Research Insights; its transport must pass the boundaries on)
- `apps/web-platform/test/git-data-replication.test.ts` (its transport, the `ls-remote` arguments, the parity row). Its fake local git must answer `rev-list` and
  `commit-tree`, or no helper is ever planned and a new row tests nothing
- `apps/web-platform/test/git-data-session-end-mint-retry.test.ts` (the shutdown rows; the same change to its fake)
- `apps/web-platform/test/ensure-workspace-repo-ancestry-real-git.test.ts`, `apps/web-platform/test/git-data-url-guard-entry-points-real-git.test.ts` (their
  transports must pass the boundaries on)
- `apps/web-platform/test/helpers/git-data-local-transport.ts` (takes production's whole
  fourth argument, typed from `gitWithPrivateKeyAuth`, and throws on a key other than `cwd`, `timeout` and `shallowBoundaries`)
- `apps/web-platform/test/census-git-push-sites.test.ts` (one reviewed row: `host-git.ts` now compares with `push`; rows for the two new push sites)
- `apps/web-platform/test/repo-wide-suites.ts` (the new real-git suite)
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (this plan's line in `BASELINE_DECLARED_PROBES`)
- `scripts/lint-betterstack-emitter-read.sh` (an `ALLOW` entry for the new reader)
- `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`, `scripts/lib/test-affected-paths.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`
- `knowledge-base/engineering/architecture/decisions/ADR-050-likec4-runtime-rerender-via-out-of-process-cli.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `knowledge-base/engineering/architecture/diagrams/model.likec4.json`
- `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md`

## Files to Create

- `apps/web-platform/server/git-data-push-carrier.ts`
- `apps/web-platform/test/git-data-push-carrier.test.ts`
- `apps/web-platform/test/git-data-replication-old-fork-real-git.test.ts`
- `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh`
- `scripts/followthroughs/git-data-refused-saves-recovered-15060.test.sh`

## Open Code-Review Overlap

None. 107 open `code-review` issues were searched for every planned file.

## Coordination with PR 15091

That draft (another live session) edits the same three server files. This plan does not touch its branch and does not repeat its work.

| File | Its change | Ours | Expected conflict |
|---|---|---|---|
| `git-data-replication.ts` | one line in each of two `fetch` calls | `ls-remote`, calls before and after the push steps, the retry | small |
| `git-auth.ts` | the option type, `const { noLazyFetch, ...execOpts } = opts`, `storeDestination(args)` | one more name in the same type and the same destructuring | small, in two places |
| `host-git.ts` | `noLazyFetch` after `allowProtocol` | `pushShallowFile`, placed after `globalConfig` | none expected |
| ADR-068, `model.c4` and its JSON, the runbook | text at other places | an addendum, two descriptions, one section | both keep theirs; regenerate the JSON |
| `repo-wide-suites.ts`, `census-git-push-sites.test.ts`, the server suites both change | new rows | new rows | both keep theirs |

The helper push and the delete name one address like every other store call, so its check that a store call names exactly one address still passes. The PR that merges second runs the
other's real-git suite.

## Architecture Decision (ADR/C4)

### ADR

- **ADR-068, addendum 2027-01-01:** a save may add a boundary to the store; the cut is the held tips plus the edges; all boundaries come in through one helper ref, and
  why (`receive-pack` stores only the first ref that adds one, also the cause behind #8211's "2+ refs" fault); the life of the helper ref, that a cut keeps a full store full only while every replaced tip stays reachable, and that `git-data-refs-assert.sh` does not know it yet. Rejected: tips only (too
  slow), one push per ref (cost grows with the refs), `--no-thin` (fails), retry only after a refusal (pays a failed upload each time),
  `--unshallow` of the store (ADR-099).
- **ADR-050, addendum 2027-01-01:** `GIT_SHALLOW_FILE` is reachable only through a typed option for `push`, never through `extraEnv`.

### C4 views

No change of structure. All three model files were read: this plan adds no person, no outside system, no container or data store, and changes nobody's
access. The store element, its relations with the app, the agent, the web hosts, GitHub, Cloudflare, Doppler, Sentry, Better Stack and the bastion stay as
they are. Two descriptions become incomplete and are updated: `hetzner -> betterstack` (the save marker there is called counts-only; the new line carries
two hashed ids) and `github -> betterstack` (the new script is one more reader, run by the sweeper).

## Observability

```yaml
liveness_signal:
  what: "git-data store save confirmed, with workspaceIdHash and worktreeIdHash"
  cadence: once per completed save that used the cut, or that began with a leftover helper it holds
  alert_target: none of its own; the follow-through on #15060 reads it daily
  configured_in: apps/web-platform/server/git-data-replication.ts
error_reporting:
  destination: Sentry through reportSilentFallback, and Better Stack through the container log shipper
  fail_loud: "the git-data-unavailable event (sentry_alert.git_data_unavailable pages on it) for every failed save; the companion row carries the closed fields carrier and refusal"
failure_modes:
  - mode: a save is refused although the cut was used (would disprove the diagnosis)
    detection: carrier landed_with_cut together with refusal missing_objects; any other pair does not disprove it
    alert_route: Sentry alert git-data-unavailable
  - mode: the helper push failed and the save went on without it
    detection: op git_data_push_cut_failed with a closed reason
    alert_route: Sentry issue; a refusal after it pages as above
  - mode: a lock file left in the store blocks every cut
    detection: op git_data_push_cut_failed with reason store_shallow_locked, twice an hour apart
    alert_route: Sentry issue; the failed save pages as above
  - mode: the helper ref could not be deleted
    detection: a WARN line with a closed reason; the next complete save deletes it
    alert_route: none needed
logs:
  where: Better Stack, WARN and above from the web containers
  retention: 90 days
discoverability_test:
  command: bash scripts/followthroughs/git-data-refused-saves-recovered-15060.sh
  expected_output: "refused="
  credentials_required: "Better Stack read-only query credentials (Doppler prd_terraform) - the saves happen on private hosts and no public endpoint shows them"
```

### Follow-Through Enrollment

- Script: `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh`.
- Directive on #15060, unfenced at column 0, with `earliest` one day after the release, `autoclose=never` (so a partial-host exit 0 reports without closing #15060 before the remaining host's working copy is confirmed), and
  `secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD`. The sweeper already has all three.

## Guard Contract

### Guard 1 — a false view of history reaches `push` only

**Property.** No git process the server starts gets `GIT_SHALLOW_FILE` unless it is a `push` in a workspace, with a file this call wrote and removes. Only a delete may have an empty one.

**Assembly.** Every server git call gets its environment from `hostGitInvocation`. Only `extraEnv` and the new option can add a variable
there. `gitWithPrivateKeyAuth` is the only writer of the file, and its `finally` is the only remover.

**Threat model.** Accidental drift by a later caller. Accepted: an agent can already write its own `.git/shallow`, so the file gives it no new
power; a killed server process can leave one 0600 file of commit ids in its home directory, as it can leave the key file today.

**Mutation matrix** (the PR records for every row of all three guards which test title went red):

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `GIT_SHALLOW_FILE` to `ALLOWED_EXTRA_ENV` | RED |
| 2 | Drop the subcommand test, so `fetch` accepts the option | RED |
| 3 | Accept a relative path or a call without `cwd` | RED |
| 4 | Move the file write before the `try` and make the next write throw | RED |
| 5 | Remove the file name from the `finally` list | RED |
| 6 | Accept an empty list on a push that is not a delete | RED |
| 7 | Treat an empty list as "not given" | RED (delete from a shallow workspace into a full store fails every time, M14) |
| 8 | Suite: make the refused-verb row loop over an empty list | RED (the row asserts how many verbs it tried) |
| 9 | Must pass: a `push` with leading `-c key=value` arguments and the option | GREEN |

### Guard 2 — boundaries enter the store through one ref

**Property.** A push with a shallow file carries exactly one ref, the helper ref, and a save that would add a boundary always pushes the helper first.

**Assembly.** Every store push goes through the one `transport` closure in `replicateUnderChain`: the helper, the rescue step, the grouped step, the retry and the
delete. `planCarrier` is the only place that decides.

**Threat model.** Accidental drift in the order, the decision or the lease.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Give the grouped step the file and skip the helper | RED (the third head is missing, and a grouped push had a file) |
| 2 | Count an edge at a peer's tip as known | RED (no helper in the exact push sequence; the edge is the peer's tip itself) |
| 3 | Leave own boundaries out of the cut | RED |
| 4 | Leave a held tip out of the cut | RED (a new head forked at C1 and not merged with C9) |
| 5 | Take a head's lease value from the second listing | RED (another session moves `main` after the first push failed with the lock text; its tip must survive) |
| 6 | Take the helper ref's lease from the first listing | RED (repair after a landed helper) |
| 7 | Allow a second repair | RED (the second group fails with an injected lock text; exactly two helper pushes in total) |
| 8 | Always pick the checked-out branch for the single head | RED (it always fails; a second head must land on the next save) |
| 9 | Never delete the helper ref | RED |
| 10 | Suite: the transport helper drops the boundaries | RED (the basic row fails again) |
| 11 | Must pass: a linear save, whose push arguments and options equal today's | GREEN |

### Guard 3 — the follow-through script passes only on proof

**Property.** Exit 0 means that every workspace and worktree pair with a refused save has a confirmed save newer than its last refusal.

**Assembly.** One query, one comparison in SQL, one exit table.

**Threat model.** Accidental drift, and rows that expire.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | No refused row found gives exit 0 | RED |
| 2 | Compare with the first refusal and not the last | RED |
| 3 | Match the workspace hash only, so another member's save counts | RED |
| 4 | A failed read counts as "no rows" | RED |
| 5 | Drop one of the three refusal texts | RED |
| 6 | Match the bare words `Could not read`, so an ssh outage counts as a refusal | RED |
| 7 | Two pairs, the older and unrecovered one has expired: exit 0 | RED |
| 8 | Must pass: two pairs, both recovered, rows out of order | GREEN |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | [brief] "(1) a failing real-git test first: a merge from a fork older than the store's tip" | Phase 1 | mapped |
| 2 | [brief] "(2) the fix" | Phases 2 to 4 | mapped |
| 3 | [brief] "a store with full history is not shortened" | AC5 | mapped |
| 4 | [brief] "the workspace's own shallow state is untouched (including a workspace that is itself shallow: the temp file must then also carry its existing boundaries)" | AC6 | mapped |
| 5 | [brief] "the temp file is removed on every exit" | AC8, Guard 1 | mapped |
| 6 | [brief] "several store tips are handled" | AC4 | mapped |
| 7 | [brief] "`git fsck` on the store is clean" | AC2 and every real-git row | mapped |
| 8 | [brief] "proof that the affected workspace saves again, pulled from telemetry by the agent, never from the operator" | Phase 5, after the merge 3 and 4, AC24 | mapped |
| 9 | [brief] "Examine whether prePushStoreCheck and its refetch path interact with the fix, and what happens on a later fetch/restore" | "Interaction with the pre-push check and later reads", AC11 | mapped |
| 10 | [brief] "Try to close that gap during planning with a throwaway replay … and say plainly if it stays open" | Overview, M2 to M4, M10 | mapped; the gap stays open |
| 11 | [brief] "the plan must not include an automatic merge" | Overview, after the merge 1 | mapped |
| 12 | [brief] "Keep this diff small around those places, do not duplicate that work, never push to that branch" | Coordination with PR 15091 | mapped |
| 13 | [issue #15060] "The affected workspace saves again" | AC24 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `git-data-replication.ts`, `host-git.ts` | "in `apps/web-platform/server/git-data-replication.ts`, for the push only … `apps/web-platform/server/host-git.ts` allowlists the caller's variables, so a reviewed exception is needed" | asked |
| `git-auth.ts` | — | inferred — justification: it builds the environment of every store push and owns the temporary files |
| `git-data-push-carrier.ts` and its test | — | inferred — justification: rulings D1 and C1; its own file keeps the overlap with PR 15091 small |
| The helper ref, its delete and the single repair | — | inferred — justification: without it the fix loses refs in any save of two or more (M8) |
| Marker for a helper save when the process stops | — | inferred — justification: ruling C4 and the CPO's condition; the helper makes the unprotected time longer |
| The three `push.*` settings | — | inferred — justification: one of them makes git send nothing and report success, which would fake the recovery proof (G5) |
| Confirmed-save line, follow-through script and suite registration | asks 8 and 13 | asked |
| ADR-068, ADR-050 addenda | "so a reviewed exception is needed" | asked |
| Runbook lines, `model.c4` descriptions | — | inferred — justification: the paged refusal has no companion query today, and two descriptions become incomplete |
| Changes to existing tests and the transport helper | ask 1 | asked |
| Registration files (`test-all.sh`, lists, lint entries) | — | inferred — justification: CI fails without them |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `scripts`, `knowledge-base`, `plugins/soleur/test` (one line)
- Planned files: 29 | Estimated changed lines: about 1,500, of which about 350 are production code
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. Both the file count and the line count are over the threshold, because of tests and one-line registrations. The possible seam
  (the follow-through script and the proof line in a second PR) is rejected: the proof line must be in the release that carries the fix, or the first good
  save of the affected workspace leaves no trace.

## Acceptance Criteria

### Before merge

Every row below that expects a landed save, except AC9, AC10 and AC13, asserts the exact push sequence (one helper push with its exact set of ids, today's pushes without a file, one
delete), no second listing, `transient_retried=0` and no report. Without that the repair would hide a broken first helper.

- [ ] AC1. Row (b) of Phase 1 is committed failing while control (a) passes, in a commit before the fix.
- [ ] AC2. Row (b) passes: the save lands, `git fsck --full --strict` on the store is clean, the store gained one boundary, the fork point, and the
  helper ref is gone.
- [ ] AC3. One save with three heads, each with its own distinct boundary, plus a branch on top of one of them and an unrelated linear branch: all land.
- [ ] AC4. Several store tips: the edge is a peer member's tip itself, and that peer ref moves to a commit the workspace lacks between listing and push; also through a peer's
  annotated tag whose object the workspace lacks. Both saves land. In a full store the peer's move leaves no `shallow` line.
- [ ] AC5. A store with full history still has every commit after such a save. A fork inside the store's range adds no boundary.
- [ ] AC6. A workspace with its own boundary inside the new range saves, and `.git/shallow` is byte-identical before and after. A first save of
  5 branches with 5 distinct boundaries (`--depth 1 --no-single-branch`) lands in one save. So does the first save of a second member whose workspace holds only a peer's tip.
- [ ] AC7. A linear save has the same push arguments and exactly the options `cwd` and `timeout`, and no helper push. In `git-auth.test.ts` the child's environment has the same keys as today.
- [ ] AC8. The temporary file is gone after success, after a refused push, after a timeout and after a failed write. `GIT_SHALLOW_FILE` is
  refused through `extraEnv`, for `fetch` and `ls-remote`, without `cwd` and with a relative path.
- [ ] AC9. `main` and 300 tags on distinct old commits: in a shallow store `main` and 100 tags land in the first save, which ends as `push_backlog`; the third save is complete. In a full
  store all land with no helper. When the 100 snapshots time out, `main` has still landed. A tag on a blob stays as today.
- [ ] AC10. Lock in the store: when it goes away before the retry, the save lands; when it stays, the save ends as today and the report says
  `store_shallow_locked`. A stubbed `shallow file has changed` is retried once. The lock is created and removed from transport hooks, never with a sleep.
- [ ] AC11. After a save with a cut: the pre-push check's fetch, also with `--refetch`, leaves a full-history workspace without a `shallow` file;
  a fresh clone with the overlay and the deepen step has the same tree and can save again.
- [ ] AC12. A stop after the helper push leaves the helper ref. The next save lands and removes it, also when it needs a new helper with unrelated parents, and also when nothing else
  needs pushing. A failed delete keeps the save successful. A delete from a shallow workspace into a full store works, with no warning.
- [ ] AC13. One row per class of "When a push fails", each with the exact push sequence:
  - `ssh: connect to host … / fatal: Could not read from remote repository.` gives no retry, no helper and no second listing;
  - a helper that fails in planning (timeout, too much output, a `.git/shallow` line that git accepts but `readShallow` refuses), in building and in pushing: one head lands alone, one report, no path in it;
  - a helper that landed although the client timed out (`killed: true`, `code: null`); a helper ref that another session moved: neither ends as `store_moved`;
  - a checked-out head that always fails: the second head lands on the next save, and rescue heads land before any single head.
- [ ] AC14. A shutdown during the helper push leaves the marker and one page, and the marker stays when that save completes. A shutdown before the first helper push marks the save at once. A
  shutdown during the delete writes no marker. A second save that starts during the shutdown keeps its protection. An erased workspace gets no marker. The existing rows 13 stay green.
- [ ] AC15. The confirmed line appears only in the two cases of Phase 5, and its fields are the two hashes.
- [ ] AC16. Row (b) passes end to end through the real `gitWithPrivateKeyAuth`, with a stub `ssh` on `PATH` that runs the real `git-receive-pack` on the local store.
- [ ] AC17. Planted settings: with each of the three `push.*` settings in the workspace, the refs are in the store after the save (the exit code alone proves nothing). A planted `committer.name`, commit encoding
  and commit-graph do not reach the helper commit. A planted branch name appears in no new report.
- [ ] AC18. A peer namespace whose listing exceeds 10 MiB does not stop another member's save.
- [ ] AC19. 25 random histories with fixed seeds, pushed for real: every ref lands, `fsck` is clean, no retry and no report. No time limit inside the test.
- [ ] AC20. The follow-through suite covers Guard 3. Every guard mutation was applied once, after a green unmutated run, and the named test went red.
- [ ] AC21. Phase 7 is done: `tsc --noEmit`, the affected gate, the two git versions, the timing, and the script's read of the live rows.
- [ ] AC22. No file under `apps/web-platform/infra/` changes. The follow-up issue and the comments on #13350 and #14713 exist.
- [ ] AC23. The PR body says `Ref #15060`, names the merge command that waits for the typed go, and no auto-merge is armed.

### After merge

- [ ] AC24. The follow-through script answers 0: every refused pair has a confirmed save. The agent reads the result, handles the host difference as written above, and closes the issue.

## Domain Review

**Domains relevant:** engineering, legal, product

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on 2027-01-01 in two rounds. Round one (D1 to D9, F1, F2) found the one-ref limit on its own. Round two (C1 to C7) replaced the
push order with the helper commit after its own replay (M13). Round three (E1 to E5, G1, G2, G5) settled the repair, the shutdown rule and the git settings found in the second review.

### Legal

**Status:** reviewed
**Assessment:** The CLO agent allows the confirmed line under the existing basis, with two hashes, only for saves that used the cut, and without the state of
the `backup-pending` marker. No register or document change in this PR. The gap of a leftover helper ref in the export needs a runbook note and a comment on #13350.

### Product

**Status:** reviewed
**Assessment:** The CPO agent signs off with two conditions, both built in: a save that holds its slot longer leaves a marker when the process stops (AC14), and the
proof matches workspace and worktree, not the workspace alone (Guard 3). No message to the affected user: the card clears after a good save. Think again if a refusal
comes with the cut in use, or if kept work cannot be recovered.

No user interface changes: no page, component or text a user sees.

## Test Scenarios

- Given a store that starts at C5 and a merge from a fork at C1, when the session ends, then the save lands and `fsck` is clean (integration).
- Given two heads that each add a boundary, when the session ends, then both land (integration).
- Given a peer's tip that leads to the old fork and moves during the save, when the session ends, then the save lands (integration).
- Given a process that stops after the helper push, when the next session ends, then everything lands and the helper ref is gone (integration).
- Given random histories with fixed seeds, when each is saved, then every ref lands without a retry (integration).
- Given an unreadable checked-out head beside `main`, when two saves run, then `main` lands in one of them (integration).
- Given `push.recurseSubmodules=only` in the workspace, when the session ends, then the refs are in the store (integration).
- Given a planted `.git/shallow`, when the cut cannot be computed, then today's pushes still go out and one report is sent (integration).
- Given two refused hashes of which one recovered, when the script runs, then it exits 2 (unit, offline).

## Alternatives Considered

| Alternative | Why not |
|---|---|
| Store tips only, as ruled on 2026-12-31 | 109 s on the real commits, 60 s limit; grows with the repository's age |
| `git push --no-thin` | fails with `missing necessary objects` |
| One push per ref that adds a boundary, in six steps with limits | works, but the cost grows with the number of refs, and a save could hold its slot for 1,470 s (replaced by ruling C1) |
| Keep the helper ref in the store | pins rewritten history and breaks one reader |
| Retry with the cut only after a refusal | pays a failed upload of about 20 s on each such save, and the refusal text differs between cases |
| Raise the 60 s limit | hides the cost, and holds one of two save slots longer |
| Give the store full history | rejected in ADR-099 |

## Dependencies & Risks

- **Push time.** The helper push took 20 to 35 s on a busy machine for 164 commits. A much larger backlog can still pass 60 s. Then one head gets
  a turn alone; if that also fails, the save goes on as today and pages.
- **The diagnosis is inferred.** A refusal with `carrier: landed_with_cut` and `refusal: missing_objects` would show that it is wrong.
- **A longer slot.** A save can hold its slot for up to 1,410 s (today 1,110 s). The queue window of 120 s is unchanged, so a third session may be shed, as today.
- **A leftover lock in the store** blocks every cut until someone removes it, and nothing on the client side can. How often this happens is not known. The
  follow-up issue covers the cure.
- **The repair after a failed helper is not replayed yet.** The normal path and the grouped repair were (M12, M13). The one-head turn and the cap of 100 come from the second review;
  AC9, AC13 and AC19 are their first test.
- **Precedent.** The temporary file follows the key file in `gitWithPrivateKeyAuth`, and the script follows `git-data-replication-signal.sh`. A helper ref has no precedent in this
  repository, so reviewers should look hardest there.
- **git changes.** The one-ref limit was measured on three versions. A version without it makes the helper unnecessary but not wrong.

## References

- Issue #15060; draft PR #15119; related #14013, #11737, #8211, #13891, #14713, #13350; coordination PR #15091.
- [measurements.md](../../specs/feat-one-shot-15060-store-shallow-push/measurements.md), [decision-challenges.md](../../specs/feat-one-shot-15060-store-shallow-push/decision-challenges.md)
