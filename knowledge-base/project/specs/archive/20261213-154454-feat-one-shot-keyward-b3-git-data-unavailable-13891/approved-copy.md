# B-3 (#13891) final copy: in-chat project-history status card + tester Slack template

Voice basis: brand guide "Error messages: Honest, actionable" plus the general register for non-technical founders (plain words, no jargon). One deliberate departure: the brand guide says not to hedge with "might/could". These cards use "may" only where we really do not know, because the honest-error rule outranks the no-hedging rule.

---

## Deliverable 1: in-chat status card

### Decision: no "Platform notice:" prefix

- **Where the precedent lives.** `BASH_UNAVAILABLE_NOTICE` is not in `components/chat/chat-copy.ts`. It is in `apps/web-platform/server/sandbox-startup-classifier.ts`.
- **Why that notice needs a prefix.** It replaces the text of a tool result, inside the agent's own output. Without the prefix, the user and the agent could read it as the command's output.
- **Why this card doesn't.** It is its own lifecycle card, like `context_reset`, which has no prefix. It has a visible title and its own styling. "Platform notice:" would make it read like a system error banner, which this card must not look like, and the word "platform" means little to a non-technical founder.
- **What we keep from the precedent.** The phrase "on our side", which tells the user the problem is ours and not in their project.

### Final strings (pin these verbatim; ASCII apostrophes `'`, no smart quotes, no emoji)

The order below is from strongest to weakest. Only the strongest variant that is true shows.

| Variant | Title (2-4 words) | Body |
|---|---|---|
| `stale_workspace` | `Latest version not loaded` | `We couldn't load the latest saved version of this project, so recent changes may be missing here. If so, wait for us before redoing them; we won't overwrite newer saved work. We've been alerted.` |
| `backup_failed` | `Not backed up yet` | `Recent changes in this project aren't backed up on our side yet. You can keep working. We've been alerted.` |
| `store_unavailable` | `Backups unavailable` | `Backups for this project are unavailable on our side right now, so changes made now may not be backed up yet. You can keep working. We've been alerted.` |

Suggested const shape for `chat-copy.ts` (exhaustive `Record`, same pattern as `CONTEXT_RESET_COPY`):

```ts
export const WORKSPACE_STORAGE_NOTICE_COPY: Record<
  WorkspaceStorageNoticeVariant,
  { title: string; body: string }
> = {
  stale_workspace: {
    title: "Latest version not loaded",
    body: "We couldn't load the latest saved version of this project, so recent changes may be missing here. If so, wait for us before redoing them; we won't overwrite newer saved work. We've been alerted.",
  },
  backup_failed: {
    title: "Not backed up yet",
    body: "Recent changes in this project aren't backed up on our side yet. You can keep working. We've been alerted.",
  },
  store_unavailable: {
    title: "Backups unavailable",
    body: "Backups for this project are unavailable on our side right now, so changes made now may not be backed up yet. You can keep working. We've been alerted.",
  },
};
```

### How each card meets the rules

| Rule | stale_workspace | backup_failed | store_unavailable |
|---|---|---|---|
| Opens with what we know for sure | We couldn't load the latest saved version | Recent changes aren't backed up | Backups are unavailable right now |
| "may" only where we don't know | Whether anything is actually missing | Not needed (this is known) | Whether changes made now get backed up |
| Action (at most one) | Wait before redoing | None ("You can keep working") | None ("You can keep working") |
| "We've been alerted" | Yes | Yes | Yes |
| Says "this project", never "your" | Yes | Yes | Yes |
| No "yet/until/once" promise of recovery | Yes (no "yet" in this card) | "yet" allowed here | "yet" allowed here |
| Title / body length | 25 / 194 chars | 17 / 106 chars | 19 / 151 chars |

**Mobile (375px).** A card about 343px wide with 16px side padding leaves about 311px for text, which at `text-sm` is roughly 42-46 characters a line. Every title fits on one line. The longest body (stale_workspace) wraps to about 5 lines. Keep the whole card in the normal message flow: no truncation and no "read more".

**Render and accessibility notes.**
- The container is `role="status"` with `aria-live="polite"`.
- The title is a styled `<p>` (font-medium), not a heading element, so it doesn't break the chat's heading outline.
- There is no icon in the error or warning color family. Use neutral border and surface tokens, like the `context_reset` card.
- There is no button and no close control.

### Notes for the implementer and the CPO

1. **"wait for us" has no in-app follow-up.** In-app, the card clears silently, so nothing ever tells the user the wait is over. For the two alpha testers, the Slack all-clear (3a or 3b below) closes the loop.
   - Before a general rollout, either add a follow-up surface or change the line to: `If so, check with us before redoing them; we won't overwrite newer saved work.`
   - I kept the CPO's wording for this slice.
2. **stale_workspace doesn't mention backups for the current session.** If storage is still down while this card shows, changes made now may not be backed up either, but this card doesn't say so. Adding that would exceed the two-sentence limit. I chose to show the stronger fact only. If the CPO wants both facts, the extra sentence that passes the banned-word list is: `Changes made now may not be backed up yet.` This sentence contains "yet", so it would break the no-"yet" rule for this card.
3. **backup_failed doesn't say where the changes are.** It deliberately avoids "they're still here" or "saved here". The changes sit on one machine and can be discarded, so any reassurance about where they are would mislead.

---

## Banned-word list for a test

Use a case-insensitive match that is anchored at the start of a word: `new RegExp("\\b" + escape(term), "i")`. This prefix match catches `safely`, `pushed`, `synced`, `hosted`, `servers`, `failed` and `encrypted`. Run it over `title + " " + body` for every variant.

**All variants:**

```
git, keyward, luks, encrypt, volume, store, replica, push, sync, graft, overlay,
worktree, host, server, safe, nothing was lost, data loss, breach, locked,
automatically, operator, cto, admin, your, error, fail, lost, corrupt,
platform notice
```

**`stale_workspace` only, also ban:**

```
yet, until, soon, restor, come back, once
```

**Other assertions:**
- Every body ends with `We've been alerted.`
- Every body contains `this project`.
- There is no non-ASCII character, which rules out emoji and smart quotes: `/[^\x00-\x7F]/` must not match.
- At most two sentences come before the alerted line, counting "You can keep working." as allowed extra.

Notes on the list:
- `store` is anchored at the start of a word, so it doesn't hit `storage`. That's fine, because "storage" isn't used either.
- `backed up` is allowed, but `backed up safely` is blocked by `safe`.
- All three final strings above pass this list. I checked them with a script.

---

## Deliverable 2: tester Slack message template

Suggested path: `knowledge-base/support/templates/git-data-unavailable-tester-message.md`. The file name is internal, and none of the message text uses internal names.

### Header (keep at the top of the template file)

> **Scope: availability outages only.** If data loss or exposure is suspected, stop: open an incident (PIR) and involve CLO (GDPR Art. 33/34 timing). Do not send any variant below.
>
> **Rules before sending:**
> - Placeholders only. Never commit a filled-in copy.
> - All times are in UTC.
> - Never guess a root cause.
> - Never promise a recovery time. "Next update by" is a promise to send an update, not a promise that things will be fixed.
> - Never use these messages to invite the tester back as a nudge.
> - Paste `{{what_to_do}}` from the fixed pick-list only. Do not write your own.

### Placeholders

| Placeholder | Meaning |
|---|---|
| `{{tester_first_name}}` | First name of the tester in this private channel |
| `{{window_start_utc}}` / `{{window_end_utc}}` | Planned maintenance window, for example `14:00 UTC, Tue 15 Dec` |
| `{{unavailable_during_window}}` | From pick-list M below |
| `{{started_at_utc}}` | When the outage started |
| `{{expected_update_by}}` | When the next message will be sent (UTC), not a fix time |
| `{{what_to_do}}` | From pick-list W below |
| `{{status_line}}` | From pick-list S below (update message only) |
| `{{resolved_at_utc}}` | When it was resolved |

**Pick-list M: what is briefly unavailable (maintenance)**
- M1: `starting new sessions in Soleur`
- M2: `backups of project changes made in Soleur`
- M3: `starting new sessions and backing up project changes in Soleur`

**Pick-list W: what to do. Must match the in-app card the tester sees.**
- **W1 (default; matches the stale_workspace card):** `Keep working. If recent work looks missing, wait for us before redoing it.`
- **W2 (matches the backup_failed and store_unavailable cards, when nothing is known to be missing):** `Nothing to do on your side. You can keep working.`
- **W3 (longer outages only, when the tester has done a lot of work since it started):** `Keep working. If you change something important, jot down what you changed so it's easy to check afterwards.`

**Pick-list S: status line for updates.** Use S2 only if the cause is confirmed. Even then, don't name it.
- S1: `We're still working on it.`
- S2: `We've found the cause and are working on a fix.`

### Variant 0: planned maintenance pre-notice

```
Hi {{tester_first_name}}, a heads-up on planned maintenance.

*When:* {{window_start_utc}} to {{window_end_utc}} (UTC)
*What's affected:* {{unavailable_during_window}} will be briefly unavailable during that window.
*What to do:* nothing is needed. We recommend ending any open sessions before the window starts.

Your GitHub repository is not affected.
```

### Variant 1: initial notice

```
Hi {{tester_first_name}}, a heads-up: since {{started_at_utc}} (UTC), Soleur can't reach the saved history of projects. We've been alerted and are working on it.

*What this means:*
- A project may open without its most recent saved changes.
- Changes made in Soleur since then may not be backed up yet.
- Your GitHub repository is not affected.

*What to do:* {{what_to_do}}

Next update by {{expected_update_by}} (UTC).
```

### Variant 2: update for long outages

```
Hi {{tester_first_name}}, an update on the issue that started at {{started_at_utc}} (UTC): it's still ongoing. {{status_line}}

Nothing has changed for you: {{what_to_do}}
Your GitHub repository is still not affected.

Next update by {{expected_update_by}} (UTC).
```

### Variant 3a: all-clear, confirmed

> **Superseded by Amendment 2026-12-11** (CPO ruling, C-T; see the end of this file). Kept for the record.

Send only after you have checked this tester's saved project history yourself.

```
Hi {{tester_first_name}}, all clear: since {{resolved_at_utc}} (UTC), Soleur can reach the saved history of projects again.

We've checked the saved history of your projects, and your recent changes are in it. There's nothing you need to do.

If anything still looks off, tell us here before redoing it.
```

### Variant 3b: all-clear, unconfirmed

> **Superseded by Amendment 2026-12-11** (CPO ruling, C-T; see the end of this file). Kept for the record.

Use when you have not checked this tester's history.

```
Hi {{tester_first_name}}, all clear: since {{resolved_at_utc}} (UTC), Soleur can reach the saved history of projects again.

One step so earlier changes get backed up: open each project you worked on during the issue, and end one session the usual way.

If anything looks missing or off, tell us here before redoing it.
```

Before first use, confirm what "end one session the usual way" means in the UI. If ending a session takes a specific control and closing the tab is not enough, name that control in plain words.

### Say / never say

| Say | Never say | Why |
|---|---|---|
| "We've been alerted" | "The operator / CTO / admin has been notified" | We speak as one team; roles mean nothing to the reader |
| "this project" (in-app) | "your project" (in-app) | The viewer may be a team member in someone else's project |
| "saved history", "backed up", "not backed up yet" | git, git-data, keyward, LUKS, encrypted, volume, store, replica, push, sync, graft, overlay, worktree, host, server | Internal names and jargon; they alarm or confuse non-technical founders |
| "may be missing", "may not be backed up yet" | "safe", "backed up safely", "nothing was lost", "everything was backed up" | We can't guarantee these; the "Your existing work is safe" maintenance message is the example not to repeat |
| "We won't overwrite newer saved work" | "It will sync automatically", "it'll come back soon" | Promises a recovery we can't guarantee |
| "Next update by {{expected_update_by}}" | "Fixed by 3pm", "a few minutes" | Commit to updating, never to a fix time |
| "We've found the cause" (only if confirmed) | Any guessed or named cause ("a disk issue", "the provider") | Never guess the cause; never expose internals |
| "Your GitHub repository is not affected" | "Data loss", "breach", "locked", "error" | Alarming; and if loss or exposure is suspected, this template is the wrong tool (see the header) |
| "If anything looks off, tell us here before redoing it" | "Come back and try it!", "Jump back in" | No nudges disguised as status updates |
| "Nothing to do on your side" | "Please be patient" | State it plainly; don't manage feelings |

---

## Amendment 2026-12-11 (CPO ruling, C-T)

Ruled by CPO agent, 2026-12-11: amend (taste). The original 3a and 3b blocks above are superseded, not deleted. 3a and
pick-list R are not reverted to the original text, because it claims a history check that cannot run without SSH. The
3b action line naming the tab-close control is kept. If the rescue-recoverability engineering fix slips, R2 must drop
its "To see them..." sentence (merge gate).

### Variant 3a operator note (replaces "Send only after you have checked...")

Send only after you have run the set-aside lookup (outage flow step 4) for this tester. Pick `{{history_check}}` from
pick-list R: R2 if the tester is listed on the `git-data-store-tip-rescued` issue, R1 if the lookup ran and they are not
listed. If the lookup could not run, send 3b instead. About an hour after sending R1, run the lookup again; if the
tester is now listed, send R2 as a follow-up.

### Variant 3a message block (kept word for word from the template)

```
Hi {{tester_first_name}}, all clear: since {{resolved_at_utc}} (UTC), Soleur can reach the saved history of projects again.

{{history_check}}

If anything still looks off, tell us here before redoing it.
```

### Pick-list R

R1 (the lookup ran and this tester is not listed on the `git-data-store-tip-rescued` issue):

```
We've checked our records and have not found any of your changes set aside during the issue. If you worked in a project during the issue, open it, send Soleur one message there, and close the tab once it has replied, so those changes get backed up.
```

R2 (this tester is listed on the `git-data-store-tip-rescued` issue):

```
We've checked our records: some of your changes saved before the issue were set aside, so that newer work didn't overwrite them. To see them, open each project you worked on during the issue and ask Soleur in chat to show you the work set aside during the outage. You decide whether to bring any of it back. If Soleur can't find it, tell us here and we'll help.
```

### Variant 3b (ratified verbatim as in the template)

```
Hi {{tester_first_name}}, all clear: since {{resolved_at_utc}} (UTC), Soleur can reach the saved history of projects again.

One step so earlier changes get backed up: open each project you worked on during the issue, send Soleur one message there, and close the tab once it has replied.

If anything looks missing or off, tell us here before redoing it.
```

### Template header and operator notes

- Header: "Copy approved by the copywriter and the CPO on 2026-12-11 for #13891; the 3a operator note, pick-list R and
  the 3b action line were amended by CPO ruling on 2026-12-11 (see approved-copy.md, "Amendment 2026-12-11")."
- "Whose work was set aside" bullet: a tester listed there "gets R2 in variant 3a; a tester the lookup ran for and did
  not list gets R1".
- Runbook outage-flow step 5: "send 3a (set-aside lookup ran) or 3b (it could not run)".
