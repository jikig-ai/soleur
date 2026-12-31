---
title: "Tester message template: project history storage unavailable"
issue: 13891
owner: support
---

# Tester message template: project history storage unavailable

For the alpha testers' private Slack channels (`#alpha-tester-<company>`, see
`knowledge-base/engineering/operations/runbooks/alpha-tester-onboarding.md` § "Slack channel"). Copy approved by the
copywriter and the CPO on 2026-12-11 for #13891; the 3a operator note, pick-list R and the 3b action line were amended
by CPO ruling on 2026-12-11 (see approved-copy.md, "Amendment 2026-12-11"). The file name is internal; none of the
message text uses internal names.

> **Scope: availability outages only.** If data loss or exposure is suspected, stop: open an incident (PIR) and involve CLO (GDPR Art. 33/34 timing). Do not send any variant below.
>
> **Rules before sending:**
>
> - Placeholders only. Never commit a filled-in copy.
> - All times are in UTC.
> - Never guess a root cause.
> - Never promise a recovery time. "Next update by" is a promise to send an update, not a promise that things will be fixed.
> - Never use these messages to invite the tester back as a nudge.
> - Paste `{{what_to_do}}` from the fixed pick-list only. Do not write your own.

## When to send, and to whom (operator notes, not message text)

- **Trigger.** The Sentry alert `git-data-unavailable` (ops `git-data-unavailable` and `git-data-store-tip-rescued`)
  pages by email. Send variant 1 within about 30 minutes of the first page, to exposed testers only.
- **Not a trigger.** The reasons `copy_behind`, `copy_diverged` and `copy_update_failed` are about one project copy, not
  an outage: send none of these messages. See "A session start that could not load the saved work" in the runbook
  `unsaved-copies-at-a-redeploy.md`.
- **Who is exposed.** List the issue's `user_id_hash` tag values, then hash each tester's user id the same way and
  match. No SSH, no database read of tester data:
  - `doppler run -p soleur -c prd -- scripts/sentry-issue.sh --tag-values <issue-id> user_id_hash`
  - `doppler run -p soleur -c prd -- npm run --silent hash-user-id -- --sentry-tag <tester-user-uuid>` (from
    `apps/web-platform`)
- **Whose work was set aside.** Run the same lookup on the `git-data-store-tip-rescued` issue. A tester listed there
  gets R2 in variant 3a; a tester the lookup ran for and did not list gets R1.
- **All-clear.** Send 3a or 3b after storage has answered for about 15 minutes and at least one session has ended
  without a new page. Hold web redeploys until then (runbook `git-data-luks-cutover-5274.md`, "Hold web redeploys").
- **Logging.** Record each send as an `outage_notice_at` row in the "Outage notices log" of
  `alpha-tester-onboarding.md` (below the Recruitment mix tally; not a tally column), never as `nudged_at`.
- **"End one session" (3b), confirmed at build time.** A session's changes are backed up when its chat session ends:
  closing the browser tab ends it about 30 seconds later (`runDisconnectGraceAbort` then `handleCcCloseQuery` in the
  cc runner; the legacy runner backs up at the end of every reply). Opening a project without sending a message starts
  no session and backs nothing up, so 3b names the control: send one message, then close the tab once Soleur has
  replied.

## Placeholders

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
| `{{history_check}}` | From pick-list R below (variant 3a only) |

**Pick-list M: what is briefly unavailable (maintenance)**

- M1: `starting new sessions in Soleur`
- M2: `backups of project changes made in Soleur`
- M3: `starting new sessions and backing up project changes in Soleur`

**Pick-list W: what to do. Must match the in-app card the tester sees.**

- **W1 (default; matches the "Latest version not loaded" card):** `Keep working. If recent work looks missing, don't redo it yet: ask in the project's chat if an unsaved change there is in the way. If not, wait for us.`
- **W2 (matches the "Not backed up yet" card, when nothing is known to be missing):** `Nothing to do on your side. You can keep working.`
- **W3 (longer outages only, when the tester has done a lot of work since it started):** `Keep working. If you change something important, jot down what you changed so it's easy to check afterwards.`

**Pick-list S: status line for updates.** Use S2 only if the cause is confirmed. Even then, don't name it.

- S1: `We're still working on it.`
- S2: `We've found the cause and are working on a fix.`

**Pick-list R: what the set-aside lookup found (variant 3a).**

- R1 (the lookup ran and this tester is not listed on the `git-data-store-tip-rescued` issue): `We've checked our records and have not found any of your changes set aside during the issue. If you worked in a project during the issue, open it, send Soleur one message there, and close the tab once it has replied, so those changes get backed up.`
- R2 (this tester is listed on the `git-data-store-tip-rescued` issue): `We've checked our records: some of your changes saved before the issue were set aside, so that newer work didn't overwrite them. To see them, open each project you worked on during the issue and ask Soleur in chat to show you the work set aside during the outage. You decide whether to bring any of it back. If Soleur can't find it, tell us here and we'll help.`

## Variant 0: planned maintenance pre-notice

```
Hi {{tester_first_name}}, a heads-up on planned maintenance.

*When:* {{window_start_utc}} to {{window_end_utc}} (UTC)
*What's affected:* {{unavailable_during_window}} will be briefly unavailable during that window.
*What to do:* nothing is needed. We recommend ending any open sessions before the window starts.

Your GitHub repository is not affected.
```

## Variant 1: initial notice

```
Hi {{tester_first_name}}, a heads-up: since {{started_at_utc}} (UTC), Soleur can't reach the saved history of projects. We've been alerted and are working on it.

*What this means:*
- A project may open without its most recent saved changes.
- Changes made in Soleur since then may not be backed up yet.
- Your GitHub repository is not affected.

*What to do:* {{what_to_do}}

Next update by {{expected_update_by}} (UTC).
```

## Variant 2: update for long outages

```
Hi {{tester_first_name}}, an update on the issue that started at {{started_at_utc}} (UTC): it's still ongoing. {{status_line}}

Nothing has changed for you: {{what_to_do}}
Your GitHub repository is still not affected.

Next update by {{expected_update_by}} (UTC).
```

## Variant 3a: all-clear, confirmed

Send only after you have run the set-aside lookup (outage flow step 4) for this tester. Pick `{{history_check}}` from
pick-list R: R2 if the tester is listed on the `git-data-store-tip-rescued` issue, R1 if the lookup ran and they are not
listed. If the lookup could not run, send 3b instead. About an hour after sending R1, run the lookup again; if the
tester is now listed, send R2 as a follow-up.

```
Hi {{tester_first_name}}, all clear: since {{resolved_at_utc}} (UTC), Soleur can reach the saved history of projects again.

{{history_check}}

If anything still looks off, tell us here before redoing it.
```

## Variant 3b: all-clear, unconfirmed

Use when the set-aside lookup (outage flow step 4) could not run for this tester.

```
Hi {{tester_first_name}}, all clear: since {{resolved_at_utc}} (UTC), Soleur can reach the saved history of projects again.

One step so earlier changes get backed up: open each project you worked on during the issue, send Soleur one message there, and close the tab once it has replied.

If anything looks missing or off, tell us here before redoing it.
```

## Say / never say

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
