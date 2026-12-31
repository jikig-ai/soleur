---
title: CTO ruling, third escalated panel on PR 1b-2 (C44 to C56)
date: 2026-12-30
type: ruling
issue: 14806
---

# CTO ruling: third escalated panel on PR 1b-2 (binding)

By the CTO agent, 2026-12-30, on PR #14944 at af6efbc326. Filed as returned. It amends `cto-ruling-pr-1b-2-panel-2.md` and the rulings before it; where they
differ, this file wins. On C56, the CLO's stricter answer holds: B9 is due before the first value other than absent or `false` (audit, Addendum 10).

**With the setting absent:** none of the code below is reached, except C46's `|| true` in `carry_clean`, which changes nothing there.

**C44 (L1): FIX NOW, as proposed.** Only `lost` sets `nomark=1`; for a link or a file in place of `.erased`, the reap reads nothing either. The cost is accepted: a permanently unreadable `.erased` is damage, and it alerts.
- *Red:* `ls` of `.erased` fails once, on a copy with `backup-pending`, a tombstone and a live verdict: no `CARRY_MARKED`.
- *CLO:* no.

**C45 (L2): FIX NOW, as proposed.** Use `mkdir` without `-p` for `verdicts` only.
- *Red:* a leftover folder that cannot be removed, holding an old `saved` line for a copy changed since: with `true` and with an invalid value, `cause=no_folder`, and the copy stays.
- *CLO:* no.

**C46 (L3): FIX NOW.** Add `|| true` there and after the same `rm -f` in `carry_clean`, where a failure in the exit trap would skip the rest of the clean-up.
- *Red:* the files cannot be deleted; `carry_prepare` returns 0 and the deploy goes on.
- *CLO:* no.

**C47 (L4): TEXT ONLY now; the word is LATER and blocks `true`.** The alert already fires, and the action is the same for every cause.
- *Runbook now:* "`carry_reap_skipped` alone can also mean that the second list failed or did not match. Then everything else may be marked, named and moved. The log does not say which."
- *Later:* derive the word once at the end, from `unmarked`, `nomark`, a failed `find` and `dealt`. Do not touch the places that set the flags. If the helper exits early, use `cause=unfinished`.
- *Normal state that alerts for good:* none found. The word adds no alert; it only explains one.
- *CLO:* no.

**C48 (L5): FIX NOW, in this form.** At the top of `verdict()`: `state "$v/$1"`; `none` returns `unproven`; `lost` returns `unread`. Then the `-L` test, without `-f`, because `-f` can fail too. I tried it in dash: absent, empty and linked files give `unproven`; a failed `stat` gives `unread`.
- **C40 now reads:** "Without a verdict file, a copy is `unproven`, and a tombstone decides. A file that could not be looked up or read gives `unread`."
- Correct ADR-358 and both comments to match.
- *Red:* `stat` fails on the verdict file of a live copy with a tombstone: it is kept. *Green:* absent file with a tombstone: `gone`.
- *CLO:* only whether E1's "cannot be read" covers "cannot be looked up".

**C49 (L6): FIX NOW, as proposed.** I tried the loop: the order is right for all three cases of the mounted generation, an empty root gives an empty list, and a missing root fails.
- *Red:* `find` or `sort` fails: `not_listed`. *Green:* a failing `grep` changes nothing.
- *CLO:* no.

**C50 (L7): FIX NOW, both.**
- *Red:* the C34 mutant, with the tombstone in another generation: `delete_failed_count` is above 0 and the tombstone stays. For `-z "$wl"`: a mutant with `-e` false and a failing first `ls`: the copy stays.
- *CLO:* no.

**C51 (L8): FIX NOW.** With `report`, `exit 5` before the move loop when either flag is 1. The second list stays out of `report`.
- *Normal state that stops for good:* none found. Missing folders, plain files and links with UUID names do not set the flags. A link or file in place of `worktrees` does; that is damage.
- *Red:* an unreadable generation: no counts, `rc=5`, and the reap still runs. *Green:* a tree with a file named like a UUID prints counts.
- *CLO:* no.

**C52 (L9): TEXT ONLY, as three cases that replace the passage.**
1. The stored value is `report`, and the newest line of both hosts says `mode=report`: nothing is kept; remove it at any time on the owner's go. Drop "no earlier invalid value": that `report` deploy's clean-up already ignored old marks.
2. Both hosts say `recorded=1`, and each has a `mode=true` line within 90 days, with no later `setting=false` and no new volume: protected.
3. Anything else, a missing line included: treat both as 0.
- *CLO:* yes, it replaces F1 and F2.

**C53 (L10): TEXT ONLY.** Use: "with `mounted=unknown` or no line, if since the replacement no earlier line of that host names a generation in `mounted=` and has counts". "No earlier line" alone would clear a host after one unfinished deploy. Name only the `web-host-replace` run; `web1-host-replace.yml` changes nothing, as its header says. Add the required inputs. *Amends C43.*
- *CLO:* no.

**C54 (L11):** no objection.

**C55 (L12): ACCEPT both.** Entries that are not UUID folders are not workspace copies and are treated as on origin/main. After `not_listed` in the first check no copy has a verdict, so none counts as saved.

**C56 (L13): engineering does not need B9 before `report`.** Waiting would prolong today's deletions and delay the counts. Instead:
- Read the value back exactly before the first deploy.
- If an invalid value is deployed anyway, B9 is due within 30 days of the first alert, and the value stays until then.
- *CLO:* yes. B9 is the CLO's condition; a stricter answer wins.

**LATER, blocks nothing:** PAT4-5 (older code) goes into the housekeeping PR.

**Condition for `true` added:** the cause word of C47.

**Amends:** C14, C32, C40, C41, C43.

**Not verified:** no suite was run. I tried only C48, C49 and the `mkdir` of C45, on made-up files, not in the released image.
