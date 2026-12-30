---
title: CTO ruling, second review of PR 1b-2 (C13 to C18)
date: 2026-12-30
type: ruling
issue: 14806
---

By the CTO agent, 2026-12-30, on PR #14944 at e60cb45361, after the review of the fixes. Filed as returned. It amends `cto-ruling-pr-1b-2-review.md` and the
rulings before it; where they differ, this file wins.

> **Amended 2026-12-30** by `cto-ruling-pr-1b-2-final.md` (C19 to C23): what `carry-older` means for the other copies of the workspace (C13), markers are read from the folder's
> list (C14), and the rights of the two root containers.

# CTO ruling: second review of PR 1b-2 (binding)

**One rule closes Q2, Q3, Q7 and half of Q6.** With `true` or `keep`, before `CARRY_MARKED`, the helper marks every copy that must stay and writes its name. A move that succeeds takes the name away. So every copy left behind is named, or nothing is deleted and `carry_reap_skipped` alerts.

## C13 (Q1): lasting marker, option (a)

**Reason.** Option (b) shows a user old files as current, which C11 forbids. The marker costs one empty file.

**Build:**
- Keep a list `seen`: ids found in generations earlier in the order. `held` cannot serve, because with `CARRY_MOUNTED=all` it also holds the newest copy.
- With `true`, a copy that gets a mark or has `backup-pending`, and whose id is in `seen`, also gets `.soleur-markers/<id>/carry-older` in its own generation. Write it with the mark; failure is `exit 5`.
- A copy with `carry-older` counts as `conflict` in every later deploy, even as the only one. Verdicts `saved`, `gone` and `disconnected` still come first.
- Test order: `keep`, then conflict (`held` or `carry-older`), then `stay`/`blind`.
- `carry-older` protects nothing in the reap. The B9 return procedure removes it.
- With `all`, the newest copy does not get it, so it can move in the next deploy.

**Changes:** C11 now lasts across deploys.

**Red if reverted:**
- Two deploys with the real reap: newest saved, older with edits, no session. The second must give `moved=0 conflict=1`.
- The same with `stay=1`, and with `backup-pending` on the older copy.
- With `all`, the newest copy has no `carry-older`.

**Residual:** if a link or file stands where the marker folder belongs, `carry-older` cannot be written. Nothing moves from that generation until someone repairs it; the runbook tells them to add the marker.

## C14 (Q2): a failed read stops the reap

**Reason.** The reap reads later and may succeed where the helper failed.

**Build:**
- `state` returns `bad` only for a link or an existing non-directory. Every other failure, including a failed `stat`, returns `lost`. Existing `= bad` tests treat both alike.
- A `lost` marker root or `<id>` folder in the copy loop sets a new flag, `nomark=1`. `CARRY_MARKED` needs `unmarked=0` and `nomark=0`.
- Do not reuse `unmarked`: it would also hold back every older generation, although the ids are known.
- An unreadable `.erased` folder keeps today's behaviour (`blind`).
- DI2-3: with `all`, the first pass calls `state` on each `worktrees` folder; anything but `ok` or `none` sets `unmarked=1`.

**Changes:** the "What cannot be read" line under "Other findings" now includes marker folders.

**Red if reverted:** `ls` fails once for each of the two folders, then the real reap runs and both copies survive. With `all`, an unreadable older generation means no move.

## C15 (Q3): name first, then move

**Build:**
- Before `CARRY_MARKED`, unless `report`, write `carry-stranded` in the new generation for every `conflict`, `kept`, `backup_pending` and planned-move id. An existing regular file is success; any failure is `exit 5`; check `late` (`exit 6`).
- After a successful move, remove the name unless the same id has another copy that stays.
- `carry_move_failed` fires with `true` when `failed`, `conflict` or `kept` is not 0. Fields: `failed=F conflict=C kept=K`.
- `keep` also writes names; its host alert is unchanged.

**Runbook:**
- Exits 5, 6, 125, any other code, or `no_folder`: nothing was deleted, and names are missing or incomplete. Start another deploy of that host the same day; it moves or names the copies. If it ends the same way: P1.
- After 124 or 137, one name may belong to a copy that did move.
- In `keep`, names include saved copies. Correct the setting first; write to owners if that takes over one working day.

**Changes:** `carry-stranded` was for failed moves and conflicts only.

**Red if reverted:**
- `kept=1` gives a name and an alert.
- A kill at the first move leaves names for all copies not moved.
- Newest moves, older conflicts: the name stays.
- A name that cannot be written: no `CARRY_MARKED`.

## C16 (Q4, Q6): limits

**Build:**

| Docker call during the outage | Limit |
|---|---|
| Second look, all generations | `timeout -k 2 "$hard" docker run`, `hard=secs+3`: 15 s in total |
| Move | 20/23/30 s unchanged, plus 2 s kill |
| `docker rm -f` after the move | `timeout -k 2 5`, only without `CARRY_ENDED` |
| **Sum** | **54 s** |

- Remove both `docker rm -f` calls that come before these runs. Instead, `carry_prepare` runs one `timeout -k 2 10 docker rm -f` for both names right after its `off` return, while the old app serves. A name still taken gives 125, which keeps everything.
- In the move loop, ask `late` before `first=`. Once late, set a flag and count the rest as failed without starting a process.
- `docker-run-tuple.py`: add the exact recheck prefix and require equality. Use the variable, because the prefix is split at spaces. Equality is already in the uncommitted tree.

**ADR-358:** "Every Docker call of this step during the outage has a limit on the host. Together at most about 55 s, reached only if Docker hangs; normally about 35 s at most, plus container starts."

**Runbook:** `outage_s` is the part this step adds. 124 means a command hung or there were too many copies. The 15 s condition for `true` stays.

**Red if reverted:** a hanging second look ends and the new app starts; tuple mutants without either prefix; many copies after the limit still print `CARRY_COUNTS`.

## C17 (Q5): the proposed sentence is not enough

**Reason.** The erasure can fall inside that last `true` deploy, which still ends with `check=finished`.

**Runbook:** before `false`, the last `true` deploy on each host must show `check=finished` and `backup_pending=0`, without `carry_reap_skipped`. If `backup_pending` stays above 0, the CLO decides before the go. The emergency stop (removing the setting) is not affected.

**Changes:** adds a condition to the go for `false`. No code, no test.

## C18 (Q7): what still has no name

With `true` or `keep`:
1. The step did not start, or ended before all marks and names were written.
2. A generation, folder or entry could not be read, so its ids are unknown.
3. The new app did not start; the next deploy names the copies.
4. The app cannot read the marker folder: `carry_review_unfinished`.

In 1 and 2 nothing is deleted, and `carry_reap_skipped` fires unless the script itself is killed.

**One CLO read is needed, before merge,** covering:
- the new file `carry-older` and its purpose;
- the wider meaning of `carry-stranded` (also kept and `backup-pending` copies);
- "A later redeploy can move it…": no longer true for a copy that another one took precedence over. It stays until it is returned, deleted, proven saved, or its owner or repository connection is gone;
- the alert sentence, with the exceptions above;
- the `backup_pending` condition in C17.

Correct ADR-358, the plan and the runbook to match.

## Not verified

- I ran no suite, reproduced no hang, and tried none of these changes.
- The extra time per copy for writing names is not measured. If `report` shows many copies per host, measure before `true`.
- I did not check that `docker run --rm` always frees the name before the next generation's look.
- The worktree had uncommitted edits while I read. I saw only the diffs of `docker-run-tuple.py` and `server/`, and the edited test file.

## Notes by the lead

- In C13, `held` is now filled only when the mounted generation is not known, and `seen` does the rest. Either one makes a copy a conflict.
- The name that `docker run --rm` frees: with `--rm`, the command returns once the container is removed. If the host's limit ends the command first, the name can stay
  taken; the next look then answers 125, which keeps the copies.
