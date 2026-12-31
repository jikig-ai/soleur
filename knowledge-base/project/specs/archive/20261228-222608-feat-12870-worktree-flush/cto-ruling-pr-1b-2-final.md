---
title: CTO ruling, final verification of PR 1b-2 (C19 to C23)
date: 2026-12-30
type: ruling
issue: 14806
---

# CTO ruling: final verification of PR 1b-2 (binding)

By the CTO agent, 2026-12-30, on PR #14944 at b5fbaafcd5 with uncommitted changes. Filed as returned. It amends `cto-ruling-pr-1b-2-fixes.md` and the
rulings before it; where they differ, this file wins.

**C19 (DI3-2): FIX NOW, wider than proposed.**

The proposed change repairs the failed start. The marker can still land on the wrong copy: on a replaced host, `first-boot` is mounted and its copy stays (`backup-pending`), so `prod-*` gets `carry-older`. The next deploy orders by name and marks the `first-boot` copy too. I reproduced this at b5fbaafcd5, and again with only your change.

Build, with `true`:
- A copy with `carry-older` counts neither in the first pass nor in `seen`. It stays a conflict itself.
- Exception: in the known mounted generation, `carry-older` is removed (failure: `exit 5`) and the copy counts normally. The mounted copy decides (C11).
- A marker folder that is `bad` or `lost` counts as a rival.

Red if reverted:
- Failed start, then `all`: the newest copy moves.
- The `first-boot` case above, second deploy known and `all`: `first-boot` moves and gets no marker.
- `carry-older` on the mounted copy, unmarked `prod-*` copy: the mounted one moves, the other gets the marker.

All three passed in my prototype.

*Changes:* C11's last sentence, C13. CLO reads two register sentences before merge: "none of them is carried" (now: unless only one lacks `carry-older`) and "is no longer moved" (now: unless the app uses that generation again).

*Rejected:* the proposal alone; leaving it (manual returns).

*Residual, accepted:* if the step ends before its marks while `first-boot` was mounted, the next deploy orders by name and can move an older copy. Nothing is deleted. Runbook: check this before redeploying such a host.

**C20 (SEC-4): FIX NOW.**

- `soleur-worktree-carry`: `--cap-drop ALL`, `--cap-add` CHOWN, DAC_OVERRIDE, FOWNER, `no-new-privileges`.
- `soleur-worktree-carry-clean`: the same with DAC_OVERRIDE only.

*Reason:* I ran the helper in `debian:stable-slim` (coreutils 9.7), with files of uid 1001, mode 0600/0700. Your set gives the same result as the defaults. Without CHOWN: `exit 5`. Without DAC_OVERRIDE: nothing is found, no `CARRY_MARKED`. Without FOWNER: `last-session` silently loses its time.

*Red:* tuple rows for each option removed or added, both containers.

*Condition for `true`:* one run in the released image on a synthetic tree, `last-session` time included. `report` cannot show a wrong set, because it mounts read-only.

*LATER, blocks nothing:* the existing reap runs as root with default capabilities. File one issue for it and its sibling root helpers.

**C21 (SEC-5): ACCEPT.**

*Reason to record:* sub-folders would not separate users. One check process reads every workspace of a generation and could still forge verdicts there. It also holds the service-role key and the store's transport key (`FLUSH_ENV_NAMES`). No route to a compromise was found. The split would add mounts and failure paths for little.

*Would flip it:* a check container per workspace, or one that runs code from a copy.

**C22 (TF-9): FIX NOW, test only.**

Today only a signal or a later edit ends the script there, but the loss would be silent.

*Test:* a scenario on a script with `exit 9` inserted directly after the `carry_over` call, with an older conflict copy: `carry_move_failed` arrives exactly once. Mutant: the same without `carry_alerts_flush` in the trap; no alert, red.

**C23: your three fixes. DI3-3 and DI3-4: no objection. DI3-1: one addition.**

The uncommitted code still finds `backup-pending-*` by glob and `carry-older` by `-e`/`-L`. A failed read there means "not present", and a copy that must stay can move. Take both from the list that `state` returned for that marker folder.

*Red:* the folder lists `carry-older`, but the entry itself cannot be read: `conflict=1`, no move.

**Dissent:** C19 adds logic in the last round. I accept that because your change alone leaves the wrong marker permanent. The data-integrity seat should read the C19 diff once, and nothing else.

**Not verified:** no suite was run. The prototype changed the committed helper, not your uncommitted one. The production image, and how often hosts are replaced with their volume kept, were not checked.

## Notes by the lead

- In `report`, the marker in the used generation is ignored, not removed: that mode writes nothing.
- An entry with the name `carry-older` counts whatever it is, and the removal takes a folder too. One odd entry would otherwise end the step with 5 at every deploy (DI3-3).
- C20 was tried on 2026-12-30 in `soleur-web-platform:v0.478.7` with made-up files of uid 1001, modes 0600 and 0700: the copy moved, `last-session` kept its time, the owner stayed
  1001, and the verdict folder went. The condition for `true` stays, for the image that is released then.
- C20, the issue for the other root containers: the filing gate sends a change of this size into a PR, so it is task 1b.18 of the housekeeping PR.
- Last read of C19 by the data-integrity seat, at 05e24ec6fb: no P1 or P2, and no unsaved copy lost in 174 random sequences of deploys. Two P3:
  - DI4-1: the accepted residual of C19 is wider. A first deploy after a host replacement that keeps every copy, or that does not know the app's generation, has the same effect. The
    runbook says so, and the log line has `mounted=known|unknown`.
  - DI4-2, accepted: if the marker folder of a known older copy fails to list once, the newest `first-boot` copy can get `carry-older` too. Both then stay, named and with an alert, until
    somebody returns them. It takes a failed read on a replaced host, nothing is deleted, and a fix would be more logic in the last round.
