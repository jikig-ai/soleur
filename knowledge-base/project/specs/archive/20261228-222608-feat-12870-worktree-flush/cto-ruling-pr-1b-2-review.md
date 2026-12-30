---
title: CTO ruling, review of PR 1b-2 (C1 to C12)
date: 2026-12-30
type: ruling
issue: 14806
---

By the CTO agent, 2026-12-30, on PR #14944 at 4b863cd0d9. Written down by the lead. It amends the three earlier CTO rulings in this folder; where they
differ, this file wins.

# CTO ruling: review of PR 1b-2 (binding)

> **Amended 2026-12-30** by `cto-ruling-pr-1b-2-fixes.md` (C13 to C18) and `cto-ruling-pr-1b-2-final.md` (C19 to C23): C11 lasts over later deploys, a marker folder that cannot be read stops the clean-up, and
> the limits under "Other findings" now include the second look.

| Item | Decision |
|---|---|
| C8 | The fast-forward leaves this PR. It gets its own PR, #15006, due 2027-01-12, and no switch |
| C1 to C7 | How that PR has to be built |
| C9, C10, C11 | The host step, in this PR |
| C12 | Accepted: one sentence in ADR-358 |

## C8. The fast-forward does not go live here

**Reason.** A user deletes a tracked file without committing. If the saved work changes that file, `git merge --ff-only` exits 0 and brings it back (git
2.56.1, and 2.47.3 as in the app's image). Together with C1 that makes two ways to return what a user removed. Until #15006 is live, users can
see old files, as today. Committed work is not lost.

**In this PR:** remove `store-catch-up.ts` and what only it used; keep `last-session`. Both dispatchers write it after the leftover step when the copy is
valid, whatever the store flag is. New condition for `true`: #15006 is live on both hosts.

## C1 to C7, for #15006

- **C1. What the user undid stays undone.** When the copy is behind, read `git log -g --format=%H refs/heads/<branch>`. It holds the saved tip: leave
  the copy, with no card or alert, and leave the marker. It holds another commit of `head..tip`: no merge, `copy_diverged`. Empty or incomplete:
  no merge, `copy_behind`. The reflog is incomplete when `rev-parse -q --verify refs/heads/<b>@{<entry count>}` exits 0 (a complete one exits 128).
  A path that is in `diff-files --diff-filter=D` and in `diff-tree -r HEAD <tip>`: refuse, `copy_behind`.
  Tests: each row; an uncommitted deletion, with and without a change to that file in the tip.
- **C2. Fetching more history.** `--deepen=200 --no-tags --no-recurse-submodules` from the address that the server resolved, into
  `refs/remotes/origin/*`, after `assertNoUrlRewrite`, and not if the config has any `http.*` key. A refusal is a failed deepen.
  Tests: a changed `remote.origin.url`, `insteadOf` and `http.proxy` never receive the token.
- **C3. No program from the copy's config runs.** Directly before the merge, refuse as `copy_behind` if a `filter.*.clean`, `smudge` or `process` key
  exists, also in an included file, with no exception for Git LFS. Put `MERGE_CONFIG_PINS`, `core.trustctime=true`, `core.checkStat=default` and
  `submodule.recurse=false` in front. The gap between check and merge goes into the ADR as an extension of D26(3).
  Tests: a filter in the config and in an included file never runs; the late-edit case of the review survives.
- **C4. One run per workspace and user.** A map on `globalThis`: parallel starts share a run, and its result is reused for 60 s (without touching the
  marker). It keeps the last pair that did not compare, so there is no second deepen for it. The live fetch gets 25 s; fetch, deepen and
  compare share 45 s; the merge is outside that.
  Tests: four parallel starts make one fetch; no retry within 60 s, and the card stays; an unchanged diverged copy deepens once.
- **C5. The marker.** Read the branch with `symbolic-ref -q HEAD`. A detached copy, one without a commit, or one without a stored branch leaves the
  marker alone. Clear it only after `current` or `forwarded`, with no rescue branch, and when no local branch is a strict ancestor of its stored one.
  Add `--prune` and `--no-recurse-submodules` to the live fetch: without `--prune`, one member's copy can be moved to another member's tip.
  Tests: a tag named like the branch; each state that is not compared; another branch behind; two members.
- **C6. What the agent is told**, for `copy_behind` only: "A local file is in the way of newer saved work. Nothing was changed. If the user asks, name the
  files that differ both locally and between HEAD and the saved work. Do not commit, stash, reset, move or delete them unless the user says so.
  Committing them does not load the saved work." The card's text goes to the CPO first.
- **C7. Alerts.** Copy reasons get their own fingerprint. A merge that exits 1 is `copy_behind`, anything else `copy_update_failed`. SIGTERM, then SIGKILL
  after 5 s; a lock that is left is never removed automatically. One info line for `forwarded`, without ids.
  Tests: a store outage still alerts after a copy reason; a killed merge has its own reason.

`ensure-workspace-repo.ts` reads the branch with `rev-parse --abbrev-ref HEAD`, which has the tag problem of C5 too. Correct it in the same PR.

Also note in ADR-358 with that PR: nothing prevents a fast-forward while another conversation works in the same copy. Accepted.

## C9. The leftover verdict names its folder

`<id> disconnected <creation time in seconds>.<inode>`, both and the age from one `lstat`. The helper compares them with `stat -c %W.%i`. A
mismatch or a malformed value counts as `unread`, and `backup-pending` stays. The old form proves nothing.

## C10. `gone` removes `backup-pending`

With `true`, the verdict `gone` removes that workspace's `backup-pending-*`, as `disconnected` does. Otherwise the copy of an erased owner stays for good
once the tombstone has been dropped. Keeping the tombstone instead was rejected: a live user can have an old one (#14712). The CLO confirms.

## C11. The newest copy decides

The first generation that holds an id decides for it, whatever its verdict, `saved` included. Order: the one the old app had mounted, then `prod-*` newest
first, then `first-boot`. An older copy that would have moved is a conflict: marked, reported, not moved. If the mounted one is not known, a
workspace with copies in several generations moves from none.

## C12. Work added to a leftover between the check and the stop

Accepted. It needs a session that kept the leftover open after two failed reads, and carrying the copy would not save the work.

## Other findings

- A hash that is not 64 characters ends the helper with 5.
- Three limits for the move: 20 s between two copies, 23 s inside the container, 30 s on the host. If the last one fires, the clean-up does not run.
- What cannot be read counts as unmarked only for a generation, or for an entry named like a workspace.

## What this changes in the earlier rulings

| Where | Change |
|---|---|
| `cto-ruling-phase-1b.md`, item 2 | `disconnected` names its folder (C9) |
| The same, item 3 | `backup-pending` no longer protects a copy whose owner is gone, with `true` (C10) |
| The same, item 6 | "Newest wins" also when the newest does not move (C11) |
| The same, item 8 | "A fast-forward never overwrites local changes" is false for a deletion that was not committed (C8) |
| `cto-ruling-pr-1b-1.md`, Q10 and Q11 | Q11 is replaced by C1 to C7. Q10 row 2 also covers `gone`; row 3 rests on #15006 |
| `cto-ruling-pr-1b-1-review.md`, "What else rested on the assumption" | Task 3 ships alone, as #15006 |

## Correction by the lead

The CTO also asked for an issue on the session-start `syncPull`, as older code that sends the token to an address from the copy's config. On this
tree it does not: it fetches from the literal address into a repository of its own (`server/kb-sync-pull.ts`, `fetchIntoIsolated`). None was filed.

## Not verified by the CTO

Creation times on both production volumes, the live store setting, and a submodule fetch.
