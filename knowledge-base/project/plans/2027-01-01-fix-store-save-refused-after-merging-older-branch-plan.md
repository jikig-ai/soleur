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

## Overview

When a session ends, the app pushes the workspace's history to the shared git-data store. The store is shallow on purpose: it holds
history only back to the first save. If a user merges a branch that forked before that point, git wrongly assumes the store has the fork
point. It sends a pack the store cannot complete, and the store refuses the save: `pack has N unresolved deltas`. Every later save of that
workspace is refused the same way.

The fix tells git, for one extra push only, where the store's history ends. A save that needs it first pushes one helper commit that has all
commits to be saved as its parents. That push runs with a temporary shallow file, which is removed afterwards. Then today's pushes run
unchanged, and the helper is deleted. A save that does not need this is pushed exactly as today.

Measuring during planning changed the ruled shape in two ways. All numbers are in
[measurements.md](../specs/feat-one-shot-15060-store-shallow-push/measurements.md).

1. **Naming the store tips alone is too slow.** On the real commits that push took 109 s, and the app stops a store push after 60 s. With the
   fork points named as well it took 20 to 35 s (M5, M12).
2. **A push stores only the first ref that adds a boundary.** git's `receive-pack` drops the refs after it (M8). The helper commit gives all
   boundaries to one ref, so the normal refs can follow together.

**What is proven and what is not.** The mechanism is proven: the real commits give the production error, and the fix makes the same save
pass. That production failed for this reason is inferred. The production count of 4 was **not reproduced, and this gap stays open**: the
replay gives 5 or 7 for a store that starts on the day production's first saves were made (M2, M3), and two attempts to repeat it with
GitHub's own packs did not finish (M10). How those two workspaces came to hold full history is not known either (M4). A refusal while the cut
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

- soleur:typescript-node (the app's own ESLint and `tsc --noEmit` win; named exports, `node:` imports, a discriminated union for the ref kinds
  with an exhaustive check, TSDoc on exports)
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

**If this leaks, the user's data is exposed via:** nothing new. The temporary file holds commit ids only, is readable by the server user
alone and is removed after the push. The new log line carries the two hashed ids that failure rows already carry.

**Brand-survival threshold:** single-user incident

## Proposed Solution

### Terms

- **Held tip:** a commit that a ref of the store points to and that the workspace also has. Tags count as the commit they point to. A helper
  ref left over from a stopped save counts too.
- **New commits:** `rev-list <all refs of this save> --not <held tips>`.
- **Edge:** a parent of a new commit that is not new itself (`--boundary`). It is a held tip or, usually, an old fork point.
- **Own boundary:** a line of the workspace's own `.git/shallow`.
- **Helper commit:** an empty-tree commit whose parents are the commits this save sends. **Helper ref:** `refs/soleur/worktrees/<id>/carry`.

### When a save needs the helper

One local git call over all refs of the save decides it. The helper is pushed when there are new commits and at least one of these holds:

- an edge is not the object of a ref in the member's **own** store namespace. A peer's ref can move between our listing and our push, and
  git leaves nothing out for an annotated tag whose object the workspace lacks;
- the new commits include one of the workspace's own boundaries **and** the save has two or more refs. One such ref alone lands today (M8), so the usual
  first save of one branch stays as it is.

The temporary file holds the held tips, the edges and the own boundaries. Own boundaries must be in it, because the file replaces
`.git/shallow` for that git process. Only commit ids go in: a tag or tree id makes git fail. When the store holds no tip of ours there is
nothing to cut, and the helper goes without a file.

### The order of one save

1. The pre-push check, as today. Its listing now covers every ref of the store.
2. The helper push, only if needed: one ref, alone, with the file. Its parents are the commits this save sends (at most 1,024 refs plus the rescue
   heads, as today). Tags on a blob or a tree are skipped.
3. Today's step 1 (rescue heads) and step 2 (heads, then tags, in groups of 256), with the same arguments and leases. They send almost
   nothing, because the store has the commits.
4. After the `backup-pending` marker is cleared, the helper ref is deleted, with a lease on its value. A failed delete is a warning, never a failed save.
   A leftover helper ref seen in the listing is deleted the same way, also when nothing else needs pushing.

**Repair.** A refused push in step 3 has one retry today, for one kind of error. The retry stays single but covers more: `unresolved delta`,
`missing necessary objects`, `Could not read`, `unpacker error`, `shallow file has changed since we read it` and `shallow.lock': File exists`.
Before it, the store is listed again and, **once per save**, a second helper is pushed for the refs still missing. In that helper, refs that add no commit
(tags on commits older than the store) also take part, and their own commit is named in the file. Each ref keeps the lease value of the first
listing, so a newer store tip is never overwritten.

**When the helper push fails:**

| Error | What happens |
|---|---|
| fence, sign-in, connection, moved ref, refused `.git` shape | stop at once, as today |
| refused, lock message, local git error, or the cut cannot be computed | push as today and report once. The store checks every ref it accepts, so this is never worse than today |
| timeout | use the repair at once, with a helper for the first missing head only. Two large heads could otherwise time out on every save |

**Time.** The longest time one save can hold its slot goes from 1,110 s to 1,290 s: two helper pushes and one delete of at most 60 s each, plus
the local git calls (15 s limit each).

**A deploy during the save.** Today a save that has begun its store check leaves no marker if the process stops (#14713). A save that uses the helper takes longer, so
it is covered here: it goes back into `unpushedSaves` just before its first helper push and comes out when it settles. The shutdown then writes the
marker and the page. If the save still completes, it may clear the marker when the only new epoch is its own. All other saves stay as
they are; #14713 keeps that part.

### Cost on an ordinary save

Two local git calls. `rev-list --no-walk --ignore-missing` finds the held tips, and `rev-list --boundary` finds new commits and edges (14 ms on the
real commits). Nothing is checked ref by ref. The store is not dialled more often: the existing `ls-remote` only loses its two patterns, and the server
sends the full list either way. The CTO notes that the helper may be common, since a first save from a shallow clone can need it; its count is
logged so this can be measured.

## Interaction with the pre-push check and later reads

- **The check itself is unaffected.** It compares the member's own refs, lists the store, and may fetch a missing tip. It runs before any
  cut exists, and its fetch never gets the file (the option is refused for any verb but `push`).
- **Its fetch and its `--refetch` path, run against a store that gained a boundary,** do not shorten a full-history workspace: no `shallow`
  file, same commit count, `fsck` clean (M7).
- **A fetched tip is a held tip.** The held tips are therefore read after the check, not before.
- **Restore:** a depth-1 clone, the overlay fetch with `--update-shallow` and the deepen step give the same tree, a clean `fsck` and a working
  next save (M7). Commits below a fork point are not in the store. They are on GitHub, as today for everything below the store's start.
- **DSAR export and the unsaved-work count** read tips and trees from the store, and every tip's tree is complete. One gap: after a stop in the
  middle of a save, commits that only the leftover helper ref holds are not in the export. Before this fix they would not be in the store at all. The CLO
  ruled that a runbook note is enough.
- **Other readers of the namespace:** the pre-receive hook accepts the helper ref, the unsaved-work count does not take it for a saved ref
  (correct), and restore fetches only heads and tags. `git-data-refs-assert.sh` refuses a store with any other ref name. It runs only by hand, and it
  already refuses production's store because that holds four repositories; the exception goes into the follow-up issue (Phase 6).
- **The store's weekly maintenance** keeps what refs reach down to the boundaries. Growth is one snapshot per old fork point (about 2.5 MB for
  one commit of this repository).
- **A store with full history** keeps it. git leaves an empty `shallow` file there, so `--is-shallow-repository` then says true.

## Implementation Phases

Write each test before the code it covers.

### Phase 0: preconditions

1. Fetch `origin/main` and read the state of PR 15091. If it has merged, merge `main` in first and reconcile the three shared files.
2. Re-read the functions this plan names. Line numbers are left out on purpose.
3. Create this plan's tests in new files where possible, to stay clear of PR 15091's test edits.
4. The commit of this plan makes `preflight-discoverability-test.test.ts` fail until its list names the plan. Add that line first.

### Phase 1: the failing test (RED)

`apps/web-platform/test/git-data-replication-old-fork-real-git.test.ts` (new), on real git through the existing local transport helper:

1. A store whose history starts at commit C5, a workspace with full history, a branch forked at C1 and merged on top of C9, then a save.
   Synthesize file contents so git makes a delta against the old version, and assert today's refusal text `unresolved delta` and that nothing
   landed. Commit this test failing, before any fix.

### Phase 2: the typed option

`apps/web-platform/server/host-git.ts`:

- New option `pushShallowFile?: string` on `HostGitOpts`. It sets `GIT_SHALLOW_FILE` only when the subcommand is `push`, `cwd` is set and the
  path is absolute. Anything else throws `HostGitRefusedError("extra-env")`. `GIT_SHALLOW_FILE` stays out of `ALLOWED_EXTRA_ENV`.
- The delete of the helper ref needs the variable set but empty: git 2.56 otherwise breaks off in a shallow workspace (M12). `""` is the one other
  accepted value.

`apps/web-platform/server/git-auth.ts`, `gitWithPrivateKeyAuth`:

- New option `shallowBoundaries?: readonly string[] | "none"`, commit ids and not a path, in a type that only this function takes. Destructure it
  out of `opts` so it never reaches `execFile`. `"none"` gives the empty value. An empty array throws: it would silently hide the workspace's own boundaries.
- Each id must be 40 hex characters; remove duplicates.
- Write `.git-transport-<uuid>.shallow` (mode 0600) in the existing `try`, beside the key file, and add it to the list the existing `finally`
  removes.

### Phase 3: the helper module

`apps/web-platform/server/git-data-push-carrier.ts` (new). It takes a local-git runner as an argument, so it has no import from
`git-data-replication.ts`:

- `planCarrier({ listing, ownPrefix, refs, withOldRefs })` returns `{ parents, boundaries } | null`, as defined under "When a save needs the
  helper". Ids go to `rev-list` without duplicates, in batches of at most 20,000, so the argument list cannot grow past the system limit.
- It reads the own boundaries with the existing `readShallow` (`git-isolated-push-dir.ts`: 64 KiB cap, full ids only).
- `makeCarrier(parents)` writes the empty tree and the commit with a fixed neutral name, address and message, through the author and committer
  variables `host-git.ts` already allows. Never the user's. The commit has no ref in the workspace, so the workspace's own gc removes it.
- A failure becomes one of `timeout`, `output_too_large`, `git_failed`, `shallow_invalid`, `shallow_unreadable`. `HostGitRefusedError` is thrown on
  before that mapping.

### Phase 4: the save

`apps/web-platform/server/git-data-replication.ts`:

- `ls-remote` without patterns in `prePushStoreCheck` and in the retry. `parseStoreListing` already filters by prefix. The plan object also carries the raw listing.
- `Transport` gains an optional second argument with the boundaries.
- Before step 1: the helper push. In `pushStep`: the wider retry with the single repair. After the marker clear: the delete. Keep
  `gitDataRescuePushArgv`, `gitDataLeasedPushArgv`, the grouping and the limits unchanged.
- The `unpushedSaves` change described above.
- Failure reports carry `carrier: "none" | "landed" | "failed"` and a closed reason. Never log a peer's ref name.
- New op `git_data_push_cut_failed` for a helper that failed while the save went on. It carries the closed reason, plus `store_shallow_locked` when
  the repair also met the lock.
- Update the slot-time comment to 1,290 s.

### Phase 5: proof per workspace

- When a helper **with a file** landed and the save completed, one WARN line: both hashed ids, `cut_pushes=<n>`, text
  `git-data store save confirmed`. No raw id, user hash, ref, commit id or marker state (CLO). It must not contain `git_data_replication_success=` or any
  phrase of `UFC_PHRASES` in `scripts/jump-flip-preflight.sh`.
- `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh` and its `.test.sh` (new). One SQL query over the hot table and the archive, from
  2026-12-29, on decoded fields (container and host name, as its sibling does), grouped by the **pair** of workspace and worktree hash. It takes as refused the
  push-failed rows with `unresolved delta`, `missing necessary objects` or `Could not read`, and as recovered the pairs whose newest confirmed line
  is newer than their newest refusal. It prints `refused=<n> recovered=<m>` and no hash.

| Exit | Meaning |
|---|---|
| 0 | at least one refused pair, and every one has recovered |
| 2 | at least one pair has not recovered yet |
| 3 | a read failed, no refused row was found, or a hash is `pepper_unset` |

- A row in `git-data-replication.test.ts` reads the script's pattern and matches it against the line the code really emits.

### Phase 6: records

- ADR-068 addendum and a short ADR-050 addendum (see Architecture Decision); the two descriptions in `model.c4`, then
  `scripts/regenerate-c4-model.sh`.
- Runbook `git-data-luks-cutover-5274.md`, "Outage flow":
  - one companion query for these refusals, and how to read `carrier`;
  - `store_shallow_locked` in two saves an hour apart, together with a failed weekly maintenance, means a lock file was left in the store. No SSH step;
  - an access request by e-mail covers the whole store copy, so also read a leftover helper ref in the requester's own namespace.
- File one follow-up issue (label `domain/engineering`) for the next change to the git-data host: `git-data-gc.sh` removes a `shallow.lock` older than one day, and
  `git-data-refs-assert.sh` accepts exactly the name `carry`, not counted as a head. Both files are under `apps/web-platform/infra/`, where a merge
  starts a production apply, so they are not in this PR (ruling C7). The issue must say: ship the exception before any run of that check on a store
  with one repository that could hold a leftover helper ref; until then exit 27 there may mean only that.
- Comment on #13350: the register's line that the app "pushes only heads and tags" needs a correction after this merge (CLO).

### Phase 7: verification before review

1. The new and the existing suites that touch these files, then the affected gate and `tsc --noEmit`.
2. The new real-git rows with the client on the image's git 2.47.3 and the store side on 2.53.0, in throwaway containers. Two saves at the
   same moment are tested here, not in vitest, whose transport helper runs one push at a time.
3. The random-history replay (M12) against the real module, from the scratch directory: no refused save.
4. The follow-through script once, read-only, against the live rows: it must print `refused=1 recovered=0` and exit 2 (two refusals, one pair).

### After the merge (each production act waits for the typed go)

1. The merge. It starts the web-platform release. Ask for the go with the exact command; never arm auto-merge.
2. After the release, read the deployed version from `/health`.
3. Enrol the follow-through script on #15060 (directive in the issue body, label `follow-through`). The daily sweeper runs it. The agent reads the result
   from telemetry; nobody is asked to check anything. At exit 0 the sweeper closes the issue.
4. #15060 stays open until every refused pair has saved again. That needs a real session of that user, so the date is open. Limits of this proof:
   - A save from a fresh clone needs no cut and prints no line, so exit 2 does not prove that the workspace is still refused. The refused working
     copy is kept by its `backup-pending` marker, so its next save normally does need the cut.
   - The refused rows leave Better Stack about 2027-03-29. Before that date the agent records the last result on the issue and removes the
     label; a missing proof is never recorded as a pass.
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
- `apps/web-platform/test/git-data-replication.test.ts` (its transport, the `ls-remote` arguments, the parity row, the shutdown rows)
- `apps/web-platform/test/ensure-workspace-repo-ancestry-real-git.test.ts`, `apps/web-platform/test/git-data-url-guard-entry-points-real-git.test.ts` (their
  transports must pass the boundaries on)
- `apps/web-platform/test/helpers/git-data-local-transport.ts` (a required field for the boundaries, so `tsc` finds every caller that forgets it)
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
| `repo-wide-suites.ts`, `census-git-push-sites.test.ts`, the four test files above | new rows | new rows | both keep theirs |

The helper push and the delete name one address like every other store call, so its check that a store call names exactly one address still passes. The PR that merges second runs the
other's real-git suite.

## Architecture Decision (ADR/C4)

### ADR

- **ADR-068, addendum 2027-01-01:** a save may add a boundary to the store; the cut is the held tips plus the edges; all boundaries come in through one helper ref, and
  why (`receive-pack` stores only the first ref that adds one, also the cause behind #8211's "2+ refs" fault); the life of the helper ref, and that `git-data-refs-assert.sh` does not know it yet. Rejected: tips only (too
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
  what: "git-data store save confirmed cut_pushes=<n>, with workspaceIdHash and worktreeIdHash"
  cadence: once per completed save that used the cut
  alert_target: none of its own; the follow-through on #15060 reads it daily
  configured_in: apps/web-platform/server/git-data-replication.ts
error_reporting:
  destination: Sentry through reportSilentFallback, and Better Stack through the container log shipper
  fail_loud: "the git-data-unavailable event (sentry_alert.git_data_unavailable pages on it) for every failed save; the companion row op git_data_replication_push says carrier none, landed or failed"
failure_modes:
  - mode: a save is refused although the cut was used (would disprove the diagnosis)
    detection: git_data_replication_push with carrier landed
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
- Directive on #15060, unfenced at column 0, with `earliest` one day after the release and
  `secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD`. The sweeper already has all three.

## Guard Contract

### Guard 1 — a false view of history reaches `push` only

**Property.** No git process the server starts gets `GIT_SHALLOW_FILE` unless it is a `push` in a workspace, with a file this call wrote and removes.

**Assembly.** Every server git call gets its environment from `hostGitInvocation`. Only `extraEnv` and the new option can add a variable
there. `gitWithPrivateKeyAuth` is the only writer of the file, and its `finally` is the only remover. The empty value exists for the delete of the helper ref.

**Threat model.** Accidental drift by a later caller. Accepted: an agent can already write its own `.git/shallow`, so the file gives it no new
power; a killed server process can leave one 0600 file of commit ids in its home directory, as it can leave the key file today.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `GIT_SHALLOW_FILE` to `ALLOWED_EXTRA_ENV` | RED |
| 2 | Drop the subcommand test, so `fetch` accepts the option | RED |
| 3 | Accept a relative path or a call without `cwd` | RED |
| 4 | Move the file write before the `try` and make the next write throw | RED |
| 5 | Remove the file name from the `finally` list | RED |
| 6 | Pass `shallowBoundaries` through to `execFile` | RED |
| 7 | Accept an empty array of boundaries | RED |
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
| 1 | Give the grouped step the file and skip the helper | RED (the second head is missing from the store) |
| 2 | Count an edge at a peer's tip as known | RED (peer ref moved between listing and push) |
| 3 | Leave own boundaries out of the file | RED |
| 4 | Leave a held tip out of the file | RED |
| 5 | Take the lease value from the second listing | RED (a second writer's tip is overwritten) |
| 6 | Allow a repair in every group | RED (300 old tags: the row counts the helper pushes) |
| 7 | Never delete the helper ref | RED |
| 8 | Suite: the transport helper drops the boundaries | RED (the basic row fails again) |
| 9 | Must pass: a linear save, whose push arguments and environment equal today's | GREEN |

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
| 6 | Must pass: two pairs, both recovered, rows out of order | GREEN |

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
| 8 | [brief] "proof that the affected workspace saves again, pulled from telemetry by the agent, never from the operator" | Phase 5, after the merge 3 and 4, AC21 | mapped |
| 9 | [brief] "Examine whether prePushStoreCheck and its refetch path interact with the fix, and what happens on a later fetch/restore" | "Interaction with the pre-push check and later reads", AC11 | mapped |
| 10 | [brief] "Try to close that gap during planning with a throwaway replay … and say plainly if it stays open" | Overview, M2 to M4, M10 | mapped; the gap stays open |
| 11 | [brief] "the plan must not include an automatic merge" | Overview, after the merge 1 | mapped |
| 12 | [brief] "Keep this diff small around those places, do not duplicate that work, never push to that branch" | Coordination with PR 15091 | mapped |
| 13 | [issue #15060] "The affected workspace saves again" | AC21 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `git-data-replication.ts`, `host-git.ts` | "in `apps/web-platform/server/git-data-replication.ts`, for the push only … `apps/web-platform/server/host-git.ts` allowlists the caller's variables, so a reviewed exception is needed" | asked |
| `git-auth.ts` | — | inferred — justification: it builds the environment of every store push and owns the temporary files |
| `git-data-push-carrier.ts` and its test | — | inferred — justification: rulings D1 and C1; its own file keeps the overlap with PR 15091 small |
| The helper ref, its delete and the single repair | — | inferred — justification: without it the fix loses refs in any save of two or more (M8) |
| Marker for a helper save when the process stops | — | inferred — justification: ruling C4 and the CPO's condition; the helper makes the unprotected time longer |
| Confirmed-save line, follow-through script and suite registration | asks 8 and 13 | asked |
| ADR-068, ADR-050 addenda | "so a reviewed exception is needed" | asked |
| Runbook lines, `model.c4` descriptions | — | inferred — justification: the paged refusal has no companion query today, and two descriptions become incomplete |
| Changes to existing tests and the transport helper | ask 1 | asked |
| Registration files (`test-all.sh`, lists, lint entries) | — | inferred — justification: CI fails without them |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `scripts`, `knowledge-base`, `plugins/soleur/test` (one line)
- Planned files: 30 | Estimated changed lines: about 1,300, of which about 300 are production code
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. Both the file count and the line count are over the threshold, because of tests and one-line registrations. The possible seam
  (the follow-through script and the proof line in a second PR) is rejected: the proof line must be in the release that carries the fix, or the first good
  save of the affected workspace leaves no trace.

## Acceptance Criteria

### Before merge

- [ ] AC1. The Phase 1 test is committed failing, with git's own `unresolved delta` text, in a commit before the fix.
- [ ] AC2. That test passes: the save lands, `git fsck --full --strict` on the store is clean, the store gained one boundary, the fork point, and the
  helper ref is gone.
- [ ] AC3. One save with two heads that each add a boundary, a branch on top of one of them, an unrelated linear branch and an old tag: all land, and only the
  helper push had a file.
- [ ] AC4. Several store tips: the link to the old fork runs through a peer member's tip, and that peer ref moves between listing and push; also through a peer's
  annotated tag whose object the workspace lacks. Both saves land.
- [ ] AC5. A store with full history still has every commit after such a save. A fork inside the store's range adds no boundary.
- [ ] AC6. A workspace with its own boundary inside the new range saves, and `.git/shallow` is byte-identical before and after. A first save of
  5 branches from a shallow clone lands in one save.
- [ ] AC7. A linear save has the same push arguments and environment as today, and no helper push.
- [ ] AC8. The temporary file is gone after success, after a refused push, after a timeout and after a failed write. `GIT_SHALLOW_FILE` is
  refused through `extraEnv`, for `fetch` and `ls-remote`, without `cwd` and with a relative path.
- [ ] AC9. 300 old tags and `main` in one save land in a shallow store with one repair, and in a full store with none. A tag on a blob stays as today.
- [ ] AC10. Lock in the store: when it goes away before the retry, the save lands; when it stays, refs that need no boundary land and the report says
  `store_shallow_locked`. A stubbed `shallow file has changed` is retried once.
- [ ] AC11. After a save with a cut: the pre-push check's fetch, also with `--refetch`, leaves a full-history workspace without a `shallow` file;
  a fresh clone with the overlay and the deepen step has the same tree and can save again.
- [ ] AC12. A stop after the helper push leaves the helper ref; the next save lands and removes it. A save with nothing else to push also removes it. A failed delete keeps
  the save successful. The delete works from a shallow workspace.
- [ ] AC13. Each error class of the helper push does what the table in Proposed Solution says, one row each. The cut that cannot be computed is tested with a timeout, too much
  output and a `.git/shallow` line that git accepts but `readShallow` refuses (a full id followed by text); each gives one report with no path. Two heads of which the helper
  times out: the first missing one still lands.
- [ ] AC14. A shutdown during the helper push leaves the marker and one page. The same save, if it completes, clears its marker. A sibling's marker stays. An
  erased workspace gets no marker.
- [ ] AC15. The confirmed line appears only after a completed save whose helper had a file, and its fields are the two hashes and the count.
- [ ] AC16. One row runs the real `gitWithPrivateKeyAuth` with a stub `ssh` on `PATH`, so the file and the variable are tested without the fake transport.
- [ ] AC17. The follow-through suite covers Guard 3, and every guard mutation above was applied once and went red.
- [ ] AC18. Phase 7 is done: `tsc --noEmit`, the affected gate, the two git versions, the replay, and the script's read of the live rows.
- [ ] AC19. No file under `apps/web-platform/infra/` changes. The follow-up issue and the comment on #13350 exist.
- [ ] AC20. The PR body says `Ref #15060`, names the merge command that waits for the typed go, and no auto-merge is armed.

### After merge

- [ ] AC21. The follow-through script answers 0: every refused pair has a confirmed save. The sweeper closes the issue; the agent reads the result and reports it.

## Domain Review

**Domains relevant:** engineering, legal, product

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on 2027-01-01 in two rounds. Round one (D1 to D9, F1, F2) found the one-ref limit on its own. Round two (C1 to C6) replaced the
push order with the helper commit after its own replay: 0 refused of 1,402 saves on three git versions, where today's push refused 172, and no save that
lands today failed. Its note: the helper may be common in production, so its count is logged.

### Legal

**Status:** reviewed
**Assessment:** The CLO agent allows the confirmed line under the existing basis, with two hashes and a count, only for saves that used the cut, and without the state of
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
- Given random histories, when the helper is planned, then a save without a helper has only edges at the member's own tips (unit, property-based,
  fixed seeds, bounded time).
- Given a planted `.git/shallow`, when the cut is computed, then the push goes out without a file and one report is sent (integration).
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

- **Push time.** The helper push took 20 to 35 s on a busy machine for 164 commits. A much larger backlog can still pass 60 s. The repair then sends the first
  missing head alone; if that also fails, the save is refused and paged as today.
- **The diagnosis is inferred.** If the next refusal has `carrier: landed`, it is wrong; the report shows it at once.
- **A longer slot.** A save can hold its slot for up to 1,290 s (today 1,110 s). The queue window of 120 s is unchanged, so a third session may be shed, as today.
- **A leftover lock in the store** blocks every cut until someone removes it, and nothing on the client side can. How often this happens is not known. The
  follow-up issue covers the cure.
- **git changes.** The one-ref limit was measured on three versions. A version without it makes the helper unnecessary but not wrong.

## References

- Issue #15060; draft PR #15119; related #14013, #11737, #8211, #13891, #14713, #13350; coordination PR #15091.
- [measurements.md](../specs/feat-one-shot-15060-store-shallow-push/measurements.md), [decision-challenges.md](../specs/feat-one-shot-15060-store-shallow-push/decision-challenges.md)
