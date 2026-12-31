# Runbook — manually supplying the four DSAR-excluded user-keyed tables

**Status:** active
**Owner:** operations
**Created:** 2026-08-12 (#7349, review of PR #7416)
**Tracked successor:** #7487 (promote these tables to the export allowlist and retire this runbook)

## Why this exists

`docs/legal/data-protection-disclosure.md` §5.3(a) — a **published** legal undertaking —
tells a data subject that four tables are excluded from the self-serve Art. 15 bundle
today, and that they may ask us by email and we will **supply them manually using the
documented queries**. This file is those queries.

Without it that sentence is an undertaking with nothing behind it, and the Art. 12(3)
deadline is one month from receipt. An operator receiving such a request must not have to
invent a query under a statutory clock.

The four tables and why each is currently excluded (`apps/web-platform/server/dsar-export-allowlist.ts`):

| Table | Owner column | What the subject gets |
|---|---|---|
| `workspace_activity` | `actor_user_id` | activity events they generated in shared workspaces |
| `kb_files` | `user_id` | knowledge-base uploads attributed to them (filename, path, timestamps) |
| `user_session_state` | `user_id` | their current-organisation interface preference |
| `routine_runs` | `actor_id`, `delegating_principal` | routine executions they initiated or delegated |

## Preconditions

- The requester's identity is verified to the same standard as the self-serve flow.
- You have the subject's `auth.users.id` (`:uid` below).
- Run against **prd** with the service-role key, read-only.

## The queries

Run each and attach the result as one JSON file per table, named `tables/<table>.json`, so
the manual bundle matches the shape of the self-serve one.

```sql
-- 1. workspace_activity
SELECT * FROM public.workspace_activity WHERE actor_user_id = :uid ORDER BY created_at;

-- 2. kb_files
SELECT * FROM public.kb_files WHERE user_id = :uid ORDER BY created_at;

-- 3. user_session_state  (0 or 1 row)
SELECT * FROM public.user_session_state WHERE user_id = :uid;

-- 4. routine_runs — TWO owner columns; a subject can appear as either, so
--    querying only actor_id under-supplies a delegated run.
SELECT * FROM public.routine_runs
WHERE actor_id = :uid OR delegating_principal = :uid
ORDER BY created_at;
```

A table returning zero rows becomes a statement in a statutory response, so confirm the
query actually reached prd before reporting it as "no data": `doppler run -p soleur -c prd --
scripts/supabase-logs-query.sh --ref ifsccnjhymdmidffkzhl --source postgres_logs --since <window>` shows
the read in the platform logs and answers with a coverage verdict rather than a bare zero.
**The ref is required and it is the APPLICATION project (`soleur-web-platform`)** — the
subject's data does not live in the Inngest backing project. Runbook:
`knowledge-base/engineering/operations/runbooks/supabase-log-query.md`.

## Art. 15(4) check before sending

`workspace_activity` and `kb_files` are **shared-workspace** tables: rows the subject
generated can name other people, and a co-member's `filename` can itself be personal data.
The self-serve bundle redacts foreign-authored content (`redactRow` / `pseudonymiseUserId`
in `apps/web-platform/server/dsar-export.ts`). A manual supply must apply the same
standard — otherwise the manual path discloses more about third parties than the automated
one, which is a fresh breach committed while answering a lawful request.

Concretely: return only rows whose owner column equals `:uid`, and do not widen to
"everything in the workspaces they belong to".

## Record the fulfilment

Append a row to the DSAR log with the request date, the tables supplied, and the Art. 15(4)
redactions applied, so the one-month clock and the redaction decision are both evidenced.

## Retire this runbook when

#7487 lands. Once the four tables are in `DSAR_TABLE_ALLOWLIST` with export chains, they
appear in the self-serve bundle, §5.3(a) moves them from the excluded list to the contained
list, and this manual path — along with the undertaking that requires it — goes away.

## The status files and the conversation-resume record (#14806)

Section 5.3(a) of the Data Protection Disclosure, Section 5.3 of the GDPR Policy and Section 8.1 of the Privacy Policy promise these on
request by e-mail. This section stays when #7487 lands.

The status files are empty. What the person gets is what their names and times say: when a session last started, whether the latest saved
work could not be loaded, whether a save did not complete, and whether a workspace was deleted. The record is what the agent keeps to resume
a conversation. **No tool reads either of them yet. It is due under #15066.**

**On the day a request arrives:** check the person's identity as above. The answer is due one month after receipt. Comment on #15066 that a
request is waiting, without a name or an id, and raise it to P1: the tool is then due within 7 days. A redeploy normally deletes the files
and the record, so read them on the day of the request once the tool exists.

**1. Sessions.** Run as above, against prd, read-only:

```sql
SELECT id, workspace_id, created_at, last_active FROM public.conversations WHERE user_id = :uid ORDER BY last_active DESC;
```

**2. Loads and saves that did not complete.** The log goes back 90 days. From the root of the repository, with the person's id in `UUID`:

```bash
set -o pipefail
TAG=$(cd apps/web-platform && doppler run -p soleur -c prd -- npm run --silent hash-user-id -- --sentry-tag "$UUID")
[[ "$TAG" =~ ^[0-9a-f]{16}$ ]] \
  && doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 90d --grep "$TAG" --limit 1000 \
  | jq -r --arg h "$TAG" '.raw | fromjson | .message | (if type == "string" then (fromjson? // empty) else . end)
      | select(type == "object" and .op == "git-data-unavailable" and .user_id_hash == $h)
      | "\(.time / 1000 | todate)  \(.phase)"' \
  || echo "STOP: the query did not run, this is not an answer"
```

`session_start` means that the latest saved work could not be loaded. `session_end` means that a save did not complete. No line is an
answer only if there is no STOP and the same query with `--grep git-data-unavailable`, without the `jq` part, can be
read. A few rare causes leave a file but no line here, so write "the failures we have a record of", never "all failures".

**3. The files and the record that exist now.** Use the tool of #15066 on every web host that serves users. For the files, include the older
storage that a redeploy kept. Until the tool exists, say in the answer that we could not read them. Never write that there are none.

- *Deleted workspace:* the file is named with the SHA-256 of the workspace id in small letters. For a personal workspace that id is the
  person's account id. Look for it also when the workspace or the account no longer exists.
- *Resume record:* until the tool exists, ask the person to run the self-serve export. Only they can: it needs a fresh sign-in. If they cannot
  sign in or do not want to, supply the tables `conversations` and `messages` by hand, with the Article 15(4) check above. The export already
  holds their conversations, messages and recorded tool calls (`conversations`, `messages`). It does not hold the record itself, which can
  contain more of the agent's working steps. Never copy a record into a log, an issue or a workflow run.

**4. Other people (Article 15(4)).** Give only what belongs to this person. The session file is shared by the whole workspace. If the
workspace has other members, do not give its time; give the person's own times from step 1. From a resume record, give only the person's own
conversations, with the text of other members removed as in the self-serve export. If you cannot tell whose a record is, do not send it; ask
`soleur:legal:clo`.

**5. The answer:**

> We keep small empty status files beside your workspace's working copy on our web servers. They hold no content.
> Your sessions: [times from step 1].
> Loads or saves that did not complete in the last 90 days and that we have a record of: [times and kind from step 2, or "none"].
> Status files that exist now: [kind and time of each from step 3], or "none", or "we cannot read these yet and will write to you again by [date]".
> The record that the agent keeps to resume a conversation: [attached], or "none exists now", or "we cannot read this yet and will write to you
> again by [date]. An update of our servers normally deletes it, so it may be gone by then". Your conversations are in the self-serve export.
> Some names contain a code that stands for your account, or your account identifier. We normally delete the files and the record when we
> update our servers. A file about a save that did not complete can stay longer, together with your working copy.
> Left out or not readable, and why: [each item, or "nothing"]. You can complain to a data protection authority (in France, the CNIL) or go to court.

The date in the answer is never later than one month after receipt. If step 3 is still not possible 14 days after receipt, ask
`soleur:legal:clo` that day how to answer. Then record the request as in "Record the fulfilment".
