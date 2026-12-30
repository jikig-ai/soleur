---
title: CTO ruling, escalated panel on PR 1b-2 (C24 to C31)
date: 2026-12-30
type: ruling
issue: 14806
---

# CTO ruling: escalated panel on PR 1b-2 (binding)

By the CTO agent, 2026-12-30, on PR #14944 at 76a8e2b747. Filed as returned. It amends `cto-ruling-pr-1b-2-final.md` and the rulings before it; where they
differ, this file wins.

All code below goes into one commit with your own fixes, so it costs one panel.

**C24 (LC3-2, W1, DI5-1): FIX NOW, option (c), plus text.** With `true`, after the mount and link checks, make and `chmod` `$FLUSH_SCRATCH_ROOT` and write `carry-on`, then make the `carry` folders. Option (a) is rejected: after a typo, `report` would be impossible without a deleting `false`.
- *Red:* `mkdir` of `carry` fails under `true`, then the setting is absent: `mode=keep`, copy survives.
- *Runbook:* "The emergency stop protects only a host that has logged `mode=true` without `cause=no_folder`. On any other host, removing or correcting the value deletes the kept copies at the next deploy. Return them first, and do not write 'safe' to owners."
- *CLO:* limit "While the setting is not `false`, it stays" to hosts with the record file.

**C25 (AN2-1, AN2-2, UI2-1): TEXT ONLY.**
- "Start another deploy" becomes: `git-data-cutover.yml`, `mode=redeploy` (same version), or a release. Both restart both hosts; the cutover runbook's deploy rules apply. "Not on a host just replaced."
- Replaced host: disable `web-platform-release.yml` and `apply-deploy-pipeline-fix.yml`, check for runs already started, and dispatch no other deploy.
- Enable both again once the copies are returned, or after one working day. An older copy may then show; the newer one stays, is named, and is returned under B9.

**C26 (AN2-3): TEXT ONLY.** As proposed. Delete "None of these steps needs SSH."

**C27 (OBS-17): FIX NOW. (OBS-18): TEXT ONLY.**
- `carry_alert_later` also logs `WORKTREES_CARRY_ALERT: reason=… level=… <detail>` at once. The separate prefix leaves `worktrees_luks_emit` unchanged and counts nothing twice. In the trap, flush before `carry_clean`.
- *Red:* without the flush, the log still has that line; when the trap's first `docker rm` runs, Sentry already has `carry_move_failed`.
- *Runbook:* add the search, and "No `WORKTREES_CARRY:` line can also mean the script was stopped during the outage: see the deploy state. Copies may have moved; the next deploy carries them on."

**C28 (PERF-G1): FIX NOW.** The container's own limit already reaches `secs+10`, so use `timeout -k 5 "$hard"` with `hard=secs+20`. Put `timeout -k 2 10` before each `docker rm -f` in the check and `carry_clean`, and `timeout -k 2 20` before the clean-up run. Add prefix rows for both runs.
- *Red:* a hanging check returns `timed_out` (function-level, short margin); tuple mutants without each prefix.

**C29 (SEC-9, DI5-3): ACCEPT.** The proposed fix would miss most cases: verdict lines are appended one by one, so the file is usually newer than a tombstone written during the check. No live user loses data. Record the window in ADR-358.
- *CLO:* does "the first later redeploy that can delete it does so" cover an erasure during the check?

**C30: FIX NOW, three small edits.**
- PAT2-2: the reap's `find` also matches the two exact mark names; `tomb()` uses `isin` on the folder's `ls`. *Red:* a live mark that is a dangling link keeps its copy, with and without a tombstone.
- PAT2-3: a failed `ls` or a line `carry-on` counts as recorded. *Red:* record in a 0600 folder (non-root).
- PAT2-4: remove `carried-*` and `last-session` only if `$src` is still there. *Red:* `stat` of the target fails after the rename; the date stays.
- The `carried-*` glob: ACCEPT; the 30 days restart.

**C31 (DI5-2): TEXT ONLY.** Writing the marker back would recreate a folder for an erased workspace. Runbook: "Sent once. The next `true` deploy deletes the copy; until then the P1 issue tracks it." Do not name the orphan sweep: it only reports unless `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true`.

**Added conditions for `true`**
1. B9's procedure covers repairing a marker folder, removing `carry-older`, and returning a newer `first-boot` copy.
2. The owner's go for `true` also authorises the C25 hold.

**For `report`:** read the stored value back exactly before the first deploy.

**Not verified:** no suite run, no hang reproduced; the live sweep setting and any approval gate on `mode=redeploy` were not checked.
