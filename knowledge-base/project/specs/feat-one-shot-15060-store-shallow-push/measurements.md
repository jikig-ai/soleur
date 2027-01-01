# Measurements for #15060 (planning, 2027-01-01)

All replays ran in fresh scratch directories, never in this repository's own git dir. Production was only read (Better Stack). Commits are
the real ones on GitHub `main`: store tip `8b0eb6366e`, refused commit `31f3b30460`, merge `229fb4e0f0`, fork point `15ce2469fa`.

"Store start" = the oldest commit the store holds on `main`. "Edge commit" = a commit outside the new range that is a parent of a commit in
it (`git rev-list --boundary <new> --not <store tips>`).

## M1. Shape of the refused save

| Fact | Value |
|---|---|
| New commits (`8b0eb6366e..31f3b30460`, full history) | 164 |
| Edge commits | `8b0eb6366e` (the store tip) and `15ce2469fa` (the fork point) |
| Push argv in both failures | one leased ref, `heads/main`, expected `8b0eb6366e` |
| Same pseudonymous user and workspace in both failures | yes (the hashes in the two log rows are equal) |

## M2. When the store started

Better Stack, `git_data_store=` and `git_data_replication_success=1`: the store was switched on 2026-11-05 (first `enabled` row 14:11 UTC).
The first saves are 2026-11-05 14:28, 21:01 and 21:05 UTC. The fork point `15ce2469fa` was committed 2026-11-05 15:16 UTC. So a store whose
first save came that afternoon or evening starts just after the fork point. The rows carry no workspace id, so which save was this
workspace's first is not known.

## M3. Unresolved deltas against the store start (real commits, full-history workspace)

The pack was built once, as `git push` builds it. Its missing bases were counted against the objects of `8b0eb6366e` cut at each store start.
The count equals the one a real push printed at both store starts where both were run (72 and 7). Real `index-pack` runs at five other
starts gave 66, 62, 59, 50 and 25, on the same curve.

| Store start | Unresolved deltas |
|---|---|
| `8b0eb6366e` (2026-12-21, a depth-1 store) | 72 |
| 2026-12-13 | 60 |
| 2026-11-09 | 25 to 26 |
| 2026-11-05 20:24 to 23:31 UTC | 7 |
| 2026-11-05 16:01 to 19:36 UTC | 5 |
| 2026-11-05 15:34 UTC | 0 |
| `15ce2469fa` itself or older | 0 (the store holds the fork point) |
| **Production** | **4** |

Same numbers with the image's git 2.47.3 and with 2.56.1. The earlier replay, which did not give 4, used a store that was too short. With a
store that starts where telemetry says saves began, the count is 5 or 7. The exact number depends on which deltas the workspace's own packs
hold, and those packs are not readable from here.

**The gap is narrowed, not closed: the production count of 4 was not reproduced.** See M10 for two more attempts.

## M4. A fresh clone plus the session-start deepen does not produce the fault

Path: depth-1 clone at `31f3b30460`, overlay fetch from the store, `fetch --deepen=200`, push. The cut hides the link from the store tip to
the fork point, so git sends 356 commits instead of 164 and the save succeeds. The link shows only at depth 851 or more. So the two
refusing workspaces held (almost) full history. How they got it is not known.

## M5. The two fix shapes, real commits, store starting 2026-11-05 20:24 UTC

`git push` end to end in the image's git 2.47.3, client and store sharing 2 CPUs on a busy machine.

| Shape | Commits added to the store | Pack | Push time | Result |
|---|---|---|---|---|
| Today | 0 | 43.9 MB, 7,082 objects | 20 s | refused, `pack has 7 unresolved deltas` |
| Ruled 2026-12-31: cut at the store tips only | 5,165 | 98.2 MB, 120,428 objects | **109 s** | accepted, `fsck` clean |
| Cut at the store tips and at the edge commits | 165 | 48.6 MB, 9,526 objects | 35 s | accepted, `fsck` clean |

The app stops a store push after 60 s (`TRANSPORT_TIMEOUT_MS`). With the store tips alone, git sends the whole history below the fork point.

## M6. Small synthesized repositories

git 2.56.1 for every row; rows 1 to 4 and 7 also on 2.47.3 (image) and 2.53.0 (Ubuntu 26.04, the store's release).

| # | Case | Today | Cut at tips and edge commits |
|---|---|---|---|
| 1 | Merge from a fork older than the store start | refused (`pack has 1 unresolved delta`, or `Could not read <sha>`) | accepted |
| 1b | The same with `--no-thin` | refused | n/a |
| 3 | Store with full history | accepted | accepted, history complete. git leaves an empty `shallow` file in the store, so `--is-shallow-repository` then says true |
| 4 | Fork inside the store's own range | accepted | accepted, the fork commit is not cut |
| 5 | Workspace with its own boundary inside the new commits | n/a | own boundary not carried: rc 128; carried: accepted |
| 6 | The link to the old fork runs through a **peer member's** tip in the same store | refused | accepted, when the peer's tip is cut too |
| 7 | A branch or tag on a commit older than the store start | that ref is refused (`missing necessary objects`), the others of the push land | accepted, one commit sent |
| 8 | Linear save after it, then merges from two more old forks | n/a | linear: no cut needed; then accepted |
| 11 | Rescue head pushed first, then `main` with tips listed before that push | refused | accepted when the pushed rescue head counts as a store tip |
| 12 | Workspace with a commit-graph file | n/a | accepted |

`git fsck --full --strict` on the store was clean after every accepted push. The workspace's `.git/shallow` was byte-identical every time.
Cutting a peer's tip can hide that the new commit descends from the old store tip; a push without a lease is then refused as
non-fast-forward. Step 2 always carries a lease (accepted), and step 1 only creates new names.

## M7. Reading back from a store with a new boundary

| Case | Result |
|---|---|
| Depth-1 clone, overlay fetch with `--update-shallow`, deepen 200, then a save | tree equal, `fsck` clean, save accepted |
| The store alone, fetched into an empty repository | `fsck` clean, all commits present down to the boundaries |
| Live full-history workspace, the pre-push check's fetch, plain and with `--refetch` | no `shallow` file appears, commit count unchanged |

## M8. One push stores only the first ref that adds a boundary

`receive-pack` stops handling refs after the first one that adds a boundary line to the store. Refs listed before it land, it lands itself,
and every later ref fails with `remote failed to report status`. Same result in every run on 2.47.3, 2.53.0 and 2.56.1 (found here and,
independently, by the CTO agent). `--atomic` does not help: the first ref still lands and the second does not.

| Refs of one push, in order | Landed |
|---|---|
| three merges that share one new boundary | the first only |
| two linear heads, then a merge | all three |
| a merge, then two linear heads | the merge only |
| three old tags, each with its own boundary | the first only |

This also explains the fault recorded in ADR-068 (#8211): a first push of two or more refs from a shallow clone. Its one retry carries one
more such ref, not a third.

Two saves with a cut into one store at the same moment: one is refused whole with `shallow file has changed since we read it` or
`Unable to create '.../shallow.lock': File exists` (measured by the CTO agent). Today's retry pattern matches neither.

## M9. Random histories

5 to 16 commits with random forks and merges, 1 to 5 refs per save, a store filled by 1 to 3 first saves cut at random depths (own and peer
refs), 35 % of the workspaces themselves shallow. git 2.56.1. A save counts as good when every ref landed, `fsck --full --strict` on the
store is clean, no store ref was lost and a full store was not shortened.

| Push order | Saves | Refused |
|---|---|---|
| Today (one retry) | 200 | 109 |
| The ruled order: plain heads together, each head that needs a cut alone, then old refs | 200 | 4 |
| The same, and a ref whose new range holds one of the workspace's own boundaries also goes alone | 198 (same seeds) | **0** |
| The same rule, other seeds | 199 | **0** |
| The same rule, git 2.47.3 | 219 | **0** (today: 99) |
| The same rule, git 2.53.0 | 211 | **0** (today: 110) |

These histories are built to be hard; the 109 is not a production rate. The four refusals were shallow workspaces that saved several refs.

## M10. Packs made by GitHub

Two attempts to get GitHub's own packs for the count did not finish: a full clone broke off after about 300 MB (`early EOF`), and a second
one limited to history since 2026-10-25 was stopped after 15 minutes. So the idea that the missing difference (4 against 5 or 7) comes from
the deltas in the workspace's own packs is **untested**.

## M11. What does not fit another cause

The store's weekly maintenance ran on 2026-12-27, between the last good save and the first refusal, with `repos=4 failures=0
complete=yes` (read by the CTO agent). It walks everything the store's refs reach, so a damaged store tip is very unlikely.

## M12. One helper commit instead of many single pushes

Idea (from the plan's advisor consult): before today's pushes, push one extra ref, `refs/soleur/worktrees/<id>/carry`, alone and with the
cut. It points at an empty-tree commit whose parents are the commits the save wants to send. All objects and all boundary lines then land
through one ref, and today's grouped pushes follow unchanged. The ref is deleted after the save.

Real commits, store start 2026-11-05 20:24 UTC, git 2.47.3, client and store on one machine:

| Step | Time |
|---|---|
| helper commit, alone, with the cut | 20 s |
| `main`, today's leased push | under 1 s |
| delete of the helper ref | under 1 s |

The store then holds 165 more commits on `main`, two boundary lines and one ref. `git fsck --connectivity-only` is clean.

Random histories, harder than M9: 1 to 6 refs per save, a quarter of the own and peer refs annotated tags, and in about a third of the saves
a peer's ref moves to a commit the workspace lacks between listing and push. A save counts as good when M9's conditions hold, the helper ref
is gone, and a fresh repository can fetch every ref from the store alone with a clean `fsck --strict`.

| git | Saves | Refused today | Refused with the helper commit |
|---|---|---|---|
| 2.56.1 | 301 | 126 | **0** |
| 2.47.3 (the image) | 307 | 117 | **0** |
| 2.53.0 (the store host's release) | 297 | 135 | **0** |

Two rules came out of failed earlier runs:

- An edge counts as known to the store only when it is the raw object of a ref in the member's **own** namespace. A peer's ref can move
  between listing and push. An annotated tag whose object the workspace lacks excludes nothing from the pack.
- In a shallow workspace the delete must run with `GIT_SHALLOW_FILE` empty. Otherwise git breaks off with `unexpected disconnect while
  reading sideband packet` (3 of 115 saves).

**Narrower condition.** An own boundary counts only when the save has two or more refs. Replayed again with that rule: 0 refused of 55 (2.56.1),
51 (2.47.3) and 50 (2.53.0) saves.

## M13. Independent replay by the CTO agent

Own scripts, same three git versions, helper commit and one repair: 0 refused of 1,402 saves. Today's push refused 172 of the same saves, and no save that
lands today failed.

## M14. Delete of the helper ref from a shallow workspace

Workspaces of depth 1, 2 and 3; git 2.56.1, 2.47.3 and 2.53.0.

| Store | Plain delete | Delete with an empty shallow file |
|---|---|---|
| full history | fails at all three depths, on all three versions | works |
| shallow, same boundary as the workspace | works | works |
| shallow, older boundary than the workspace | fails on all three versions | works |

The error is always `unexpected disconnect while reading sideband packet`. The fault is not limited to one git version, and it is not rare.

## M15. A full store whose peer ref moves, and push settings of the workspace

git 2.56.1 and 2.47.3, same results. The cut names a peer's tip; the peer's ref then moves before our push.

| Peer's ref | Our history in the store (7 commits) | Store `shallow` |
|---|---|---|
| stays, or moves forward | 7 | none |
| moves away, old tip kept on another ref (what the app does) | 7 | none |
| moves away, old tip on no ref | **2** | 1 line |

| Setting in the workspace | Plain `git push <store> main:refs/own/main` |
|---|---|
| `push.recurseSubmodules=only` | exit 0, **no ref in the store** |
| `push.followTags=true` | exit 0, adds `refs/tags/v1` |
