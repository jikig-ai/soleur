---
title: CTO ruling, second escalated panel on PR 1b-2 (C32 to C43)
date: 2026-12-30
type: ruling
issue: 14806
---

# CTO ruling: second escalated panel on PR 1b-2 (binding)

By the CTO agent, 2026-12-30, on PR #14944 at fe4e8327df. Filed as returned. It amends `cto-ruling-pr-1b-2-panel.md` and the rulings before it; where they
differ, this file wins.

**C32 (K1): FIX NOW, with three changes.** The rule: the reap runs only on proof that every copy was dealt with.
- **List:** `find "$r" -mindepth 3 -maxdepth 3 -type d -path "$r/*/worktrees/*" -name "$uuid"`. With `! -type l`, a plain file named like a UUID would block the reap at every deploy. I ran both forms: mine skips files, links and `<uuid> foo`.
- **Skip** canaries and `$CARRY_NEW`.
- **`dealt`** holds `<generation>/<id>`, because one id can be in several generations. Add it at the top of each pass of the deciding loop; every path there decides or exits.
- **`verdict()`:** a `grep` exit code above 1 gives `unread`, not `unproven` (PAT3-2, second site).
- `sorted=… || exit 5` and the count form in `state`, as proposed.
- *Normal state that blocks for good:* none found. A damaged folder anywhere at that depth does block; that is intended and alerts.
- *Red:* `sort -r` fails; the same with the `sorted` guard removed (the list alone must hold); `grep` in `state` fails; `find` fails. *Green:* a file, a link and a canary copy with UUID names still give `CARRY_MARKED`.

**C33 (K2): FIX NOW, with your addition.** Decide "the parent exists" by `-e "$pm"` or by `.soleur-markers` in `$wl`. When a failed listing leads to "not erased", also raise `fl`. Otherwise a clean pass drops the tombstone while the copy stays.
- *Red:* live mark and tombstone, folder listing fails: kept. The parent listing fails too: kept, tombstone stays. *Green:* a tombstoned copy without a marker folder is deleted.
- *CLO:* one clause in the register: with a carry mark in use, a marker folder that cannot be read at that moment also keeps a tombstoned copy until a later redeploy.

**C34 (K3): FIX NOW, only when `CARRY_ID` is set.** Then nothing changes at merge. Compare only names of 36 characters; one that the loop did not visit is kept as `ws_probe_failed`.
- *Red:* a mutant whose glob yields only the bare pattern keeps the marked copy.
- *LATER, blocks nothing:* the same gap for `backup-pending` with the setting absent goes into the housekeeping PR.

**C35 (K4): FIX NOW, as proposed.** One `LC_ALL=C stat -- "$CARRY_RECORD"` replaces the whole function body, the `ls` included. I checked the messages: a missing file and a missing folder both say "No such file or directory"; a closed folder says "Permission denied".
- *Red:* record in a folder that may not be searched (non-root): recorded. *Green:* no folder: not recorded.

**C36 (K5): FIX NOW.** This passage failed twice, so delete the lists of exceptions.
- Call `carry_recorded` again at each log point: `true` writes the record after the first look.
- *Runbook:* "Go by `recorded=` in the host's newest carry line or alert. Only `recorded=1`, with no later `false` deploy or new volume, protects the copies when the value is removed or corrected. In every other case, treat it as 0: do not change the value until the copies are returned, and ask the CLO what to write to owners."
- *Red:* an invalid value without and with the record gives 0 and 1; a first `true` deploy logs 1.

**C37 (K6): FIX NOW.** Delete both temporary files at the end of `carry_prepare`; the trap keeps its call.
- *Red:* neither file exists when the old app stops.

**C38 (K7): FIX NOW.** No objection.
- *Red:* the name is in that `docker rm -f`.

**C39 (K8): TEXT ONLY.** Code would add an error path during the outage and need the files that C37 deletes. Runbook: "its message, for the first check only".
- *CLO:* the PA-8 sentence should say "the first check's container".

**C40 (K9): FIX NOW, on the host instead.** `carry_over` skips the second look for a generation without a verdict file. This needs no TypeScript and saves a container start in the outage. If the test for the file fails, the copies count as `unread` and are kept.
- *Red:* first check `store_disabled`: no recheck container and no `look=second` alert.

**C41 (K10): FIX NOW.** `grep` finding nothing is not a failure. The word is `not_listed`, in both callers and in the runbook.
- *Red:* `find` or `sort` fails: `check=unfinished`.

**C42 (K11): ACCEPT.**

**C43 (K12): TEXT ONLY, as proposed.** Add:
- Let a run in progress end; do not cancel it.
- A host also counts as just replaced if it has no carry line since its replacement run.
- The owner's go for `true` (C31, condition 2) also covers starting the two workflows once after the hold.

The approval gate that I had left open exists: the job runs in `web-platform-infra-apply`, whose only reviewer is the owner.

**If the round cap is reached:** what is still open becomes a condition for `true`, not a reason to hold the merge, as long as the path with the setting absent is unchanged.

**Amends:** C13, C14, C23, C25, C30.

**Not verified:** no suite was run. I tried only the `find`, `stat` and `grep` forms, on made-up files, not in the released image. C33 with `fl` and C34 are untested.
