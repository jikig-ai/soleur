---
title: CPO sign-off, Phase 1b (keep unsaved copies across a deploy)
date: 2026-12-29
type: ruling
issue: 14806
---

# CPO sign-off, Phase 1b

> **Note 2026-12-30:** the session-start fast-forward left PR 1b-2 and is #15006 now (`cto-ruling-pr-1b-2-review.md`, C8). The conditions on it, and on the stale-work card
> that stays, go with #15006.

By the CPO agent, 2026-12-29, for PR #14945 (1b-1) and PR #14944 (1b-2). Its merge and switch-on conditions bind the tasks in `tasks.md`.

## Decision: SIGNED OFF WITH CONDITIONS

- **PR 1b-1 and PR 1b-2:** code may start now. Each may merge once its conditions below hold.
- **Not covered:** `report` and `true`. Each needs its own conditions and the owner's typed go.

| Area | Status | Next action |
|---|---|---|
| #12870 | Open, Phase 4 milestone | None |
| #14806 | Open, P2, but in "Post-MVP / Later" while being built | Move to Phase 4 |
| Roadmap | No row found for #14806, #12870 or #9421 | Add one line |
| PR 1 (#14870) | Merged 2026-12-29; the count workflow has no runs | Run the count |
| Validation | Segment B is still an unvalidated hypothesis with no true design partners | Keep the scope at 1b, no extras |

## 1. Worst user experience

| | Worst case | Bounded? |
|---|---|---|
| **1b-1, silent** | A current copy is mistaken for a leftover and deleted with its unsaved work | **Not fully.** The trigger fires on any `repo_url` change. Migrations 031 and 163 rewrote that column in bulk. A similar one later would mark live copies as leftovers. |
| **1b-1, silent** | The fast-forward replaces a git-ignored file such as `.env` | **No.** The ruling says a fast-forward never overwrites local changes. I tested it: plain `git merge --ff-only` replaced an ignored file and exited 0. `--no-overwrite-ignore` refused. |
| **1b-1, loud** | The user's own new session is aborted by the cleanup | **No.** `agent-runner.ts` registers the session (line 1072) before the clone step (line 1329). "Abort, drain, delete" would hit the session that triggered it. |
| **1b-2, off** | Nothing changes | Yes, by A1 |
| **1b-2, on, silent** | A copy cannot be moved, so the user opens a workspace without their edits | **Partly.** The copy is kept and we are alerted, but the user is not told. |
| **1b-2, on, silent** | The setting is removed or turned off, and the next deploy deletes every carried copy | **By procedure only** (B5). No alert is specified. |
| **1b-2, on, loud** | Up to about 40 s more outage, or a failed start | Yes. The new generation is kept. |

The fast-forward does nothing until carry is on, because no code writes a `carried-*` marker yet. The leftover deletion is live on merge.

## 2. Deleting a leftover copy without telling the user: acceptable

- **The user was already told.** The disconnect dialog says "Your workspace files will be removed, including any code changes your agent made that are not on your repository's main branch yet." When a count of held files is shown, it warns that disconnecting deletes them.
- **The loss is not new.** The next deploy deletes that copy today. The change brings it forward by hours.
- **The alternative is worse.** The user could open the old repository after connecting a new one.

There are two gaps, both older than this work:
- Only the owner sees the dialog; other members are not warned.
- I found no such warning on `/connect-repo`, which a user can reach from the error state to pick another repository.

File one follow-up issue for both. It does not block.

## 3. UI and copy

**No new surface is needed, so no wireframe.** A kept copy simply looks as the user left it.

- **Stale-work card:** reuse it unchanged. It says "We've been alerted", so that must be true whenever it shows.
- **Failed move:** do not reuse that card. "Latest saved version" is wrong for work that was never saved. We write to the owner by hand instead. An in-app message for this would be a new surface and would need a wireframe. That belongs to task 3.3.
- **Release note and legal text:** as the CLO ruled.

## 4. Added downtime: acceptable, with a limit

- On 2026-12-28, 13 of 33 releases ran the deploy job.
- At 40 s each, that is about 9 minutes a day. At 5 s, it is about 1 minute.
- A deploy already stops the app and interrupts sessions, so a few seconds more is a fair price for keeping work. A regular 40 s is not.

## 5. Worth doing now: yes, but measure first

- The loss repeats at every deploy, about 13 times that day, and it is silent. For a product that sells taking care of someone's code, that is a trust failure.
- Phase 4 needs the marks, the reap change and the time budget anyway, so little is thrown away.
- With so few users, switching on is not urgent if the numbers are near zero.
- "Unsaved" also counts workspaces that were only opened, so a high number alone proves nothing.

## Conditions

**Before PR 1b-1 merges** (each with a test)
1. Rewriting `repo_url` to an equivalent form (case, trailing `/`, `.git`) does not stamp a disconnect.
2. A copy cloned by the same setup that changed the repository is never treated as a leftover, even with the host clock 5 s behind the database.
3. If the disconnect time or the folder's creation time cannot be read, nothing is deleted and we get a report.
4. The session that triggers the cleanup is not aborted and continues on the new clone. No other live session, in either dispatcher, still writes to the copy being deleted.
5. If the deletion fails, the session does not open the old copy.
6. The fast-forward leaves edited, staged, untracked and git-ignored files byte-identical, or it refuses.
7. A refused fast-forward shows the card and sends an alert. A copy level with or ahead of the store, or with nothing stored yet, shows no card.

**Before PR 1b-2 merges**
1. Every row of the CTO guard contract and CLO list A passes.
2. The deploy's log line separates copies with real edits or commits from copies that only lack a store entry. Totals only.
3. If the last deploy ran with `true` and this one finds the setting absent or `false`, an alert fires. A host that never ran `true` behaves exactly as today.
4. `carry_move_failed` and `carry_generation_kept` alerts let us find the affected workspace without SSH.

**Before switching on**
1. *Before `report`:* the CLO has confirmed it may run before the new text is live.
2. *Before `report`:* the count has run once, or the owner has chosen to skip it.
3. *Before `true`:* the `report` deploy shows `outage_s` of 15 or less. If it is higher, come back to me.
4. *Before `true`:* PR 1b-1 has completed a deploy on every serving host, and CLO list B is met.
5. *Before `true`:* the runbook covers these three cases:
   - Failed move: we write to the workspace owner within one working day and return the copy.
   - Stale-work card that stays: who resolves it. The card tells the user to wait for us.
   - Switching off, or rolling back `ci-deploy.sh`: both delete carried copies.

## Verified and assumed

**Verified:**
- The dialog, card and disconnect code, and the `repo_url` write sites.
- Session registration order and the current swap order.
- The 28 December deploy count and the absence of count runs.
- The fast-forward behaviour, in a throwaway repository with git 2.56.1, not the production image.

**Assumed:**
- web-2 takes no traffic (from the CTO ruling and committed config).
- The volume reports creation times.
- The added outage is a few seconds.
- The store is enabled in production.
- How many users have unsaved work is unknown.

## For the owner

No product decision is open. Three separate typed gos remain:
1. Run the read-only count, once the corrected legal pages from PR 1 are live. I recommend doing this first.
2. Set `report` for one deploy.
3. Set `true`.
