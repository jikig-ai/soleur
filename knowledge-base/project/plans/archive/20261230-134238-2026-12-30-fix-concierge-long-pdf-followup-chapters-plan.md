---
title: "fix(concierge): keep the chapter text of a long PDF on follow-up questions"
date: 2026-12-30
slug: fix-concierge-long-pdf-followup-chapters
branch: feat-one-shot-14871-pdf-followup-chapters
type: fix
issue: 14871
closes: 14871
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(concierge): keep the chapter text of a long PDF on follow-up questions

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-30, kept small on purpose: one second read of Phase 2 by the TypeScript reviewer, plus checks in the code by the planner. The full agent fan-out was not run.

- Clearing the label map outside settling would have left a running answer unsettled. Phase 2 item 4 now forbids it and F5 tests it.
- The pass-on step checks that the Query is still open before it parks or sends.
- `cc-second-message-wire.test.ts` does reach the runner with a workspace path: `ws-handler.ts` passes the one it fetched, and the test uses a real temporary workspace. This was the CTO's condition for item 6.
- **Precedent:** the resolver reads with `readKbFile(path.join(workspacePath, "knowledge-base"), path.relative("knowledge-base", contextPath))` (`kb-document-resolver.ts`). Item 6 follows
  that form. For the note on a chapter that could not be loaded, the precedent is `agent-runner.ts`. A chapter label per message has no precedent in the repo.
- Halts 4.6 to 4.13: user impact, observability and scope check pass; no token variable, UI, store, guard or new scheduled task is involved.
- All evidence about overlapping messages comes from reading. Tests F4 and F5 are the first run of it.

## Overview

A founder opens a long PDF (one that is split into chapters) and asks the Concierge a question. The first message reaches the agent with
the chapter that fits. Every later message in the same live conversation reaches it as the founder's words alone, and the next answer is
marked "(Source PDF changed)" although nothing changed.

Cause: on a follow-up the server deliberately resolves no document (the conversation already has a live Query). The runner reads that as
"the document is gone" and throws the cached chapters away.

The fix is in `apps/web-platform/server/soleur-go-runner.ts`:

1. "Nothing was resolved this turn" no longer counts as "the document is gone", so the cached chapters stay and routing runs again.
2. On a follow-up, a routing step that names no chapter, or fails, no longer stands between the founder and the agent. Without this, point 1
   alone would be a regression: in a small probe, 7 of 10 natural follow-ups got the canned "which chapter?" question instead of an answer.
3. On a follow-up about the chapter that was sent last, the text is not sent again. The agent already has it in the session.
4. The chapter label of an answer belongs to its message. Today one shared slot is enough because follow-ups are not routed; with routing
   on every follow-up, a second question could change the label of the answer that is still running.

No migration, no secret, no flag, no change to approvals, no change on the wire. A plain revert undoes it.

## Research Insights

### Premise validation

- #14871 is open; no merged PR closes it. The only open PR that names it is this branch's own draft, #14970.
- Verified on this branch (`3a229af71b`): `dispatchSoleurGoForConversation` in `ws-handler.ts` calls `resolveConciergeDocumentContext` only
  when `hasWarmCcQuery` is false; the constant `chaptersGone` in `soleur-go-runner.ts` is true whenever no chapters arrive.
- Reproduced with a throwaway runner test (deleted). Three messages, document fields on the first only: one routing call; messages 2 and 3
  carried no chapter text; answer 2 started with "(Source PDF changed ...)".
- **One correction to the issue.** It says the agent has only the table of contents to work from. The chapter text sent with the first
  message stays in the session history, so today a follow-up on the *same* chapter can still be answered from it, until the session is
  compacted. A follow-up on *another* chapter has no text at all. The fix therefore gains most when the founder moves to another chapter.
- The issue says a follow-up carries `workspacePath`. `ws-handler.ts` does not send it on a warm turn either; the dispatcher adds its own.
  This does not change the cause.
- `test/cc-second-message-wire.test.ts` did not catch the bug because it sends the document fields with every message, which production
  does only when a second message arrives while the first Query is still starting.
- Contextual, all open, none a work target: #9601, #10194, #10195, #14596. Not started: #9543, #10196.

### Property List

- P1. A follow-up about a chapter whose text the session does not hold reaches the agent with that chapter's text.
- P2. An answer is marked "(Source PDF changed)" only when a document was resolved this turn and it differs or has no chapters.
- P3. In a live conversation, a follow-up still reaches the agent when routing names no chapter or fails, or when the chapter cannot be read. The one
  exception is a deleted file, said once.
- P4. A follow-up on the chapter sent last does not pay for the same text again.
- P5. The label state is the same for the table of contents and for every chapter of one cached document.
- P6. An answer carries the chapter label of its own message, also when messages overlap.
- P7. Every read of the document follows the resolver's rule.

### Cut List

- A new field from `ws-handler.ts` that says "not resolved" -> P2 -> already told by an absent `artifactPath`.
- Resolving the document again on every warm turn -> P1 -> the cached outline covers it; it would add a workspace lookup and a parse per message.
- A set of all chapters sent -> P4 -> the last chapter is enough; a set leans on older text.
- A "none of these" answer for the routing prompt -> P3 -> passing the message on covers it, and a prompt change needs its own comparison.
- A new log line with chapter sizes -> measurement only -> see "What cannot be measured from here".

### What the runner can know on a warm turn

The client's `chat` frame carries only the text and attachments (`chatSchema`, a strict object). The document of a conversation is the
`context_path` on its row, written once at creation. So:

| Case | What happens | Effect after the fix |
|---|---|---|
| Closes the PDF panel | The socket closes; after a 30 s grace the Query is closed. No frame says "PDF closed" | Nothing to do: no message can arrive for it meanwhile |
| Reopens the same PDF within the grace | Same conversation (resumed by path), same live Query | Cached chapters are the right ones and are used |
| Reopens later | No live Query: a cold start resolves the document again | As today |
| Switches to another PDF | The panel closes on navigation; the other path has its own conversation and Query | The cached outline is never used for another document |
| A second message before the first Query is registered | Resolved a second time, so the document fields are present | As today: same path keeps the chapters; another path or no chapters clears them |
| A second message while the first message is being routed | The Query is registered, so nothing is resolved. The start-up barrier holds the message back until the first is sent | Treated as a follow-up |
| The file is deleted or renamed while the Query is live | Found out only when the file is read | On another chapter: the existing "was deleted" text, once; that message is not delivered. The chapters are kept, so later messages go on with a note while the file is missing, and get chapter text again when it is back. On the same chapter: no read, the message goes on |
| The file is replaced under the same name | Seen at the next read, by hash, once a chapter was read; no chapter is taken from it. A change before the runner's first read is seen only when a message found the file gone: the outline comes from the resolver's earlier read. Noted on #14980 |
| The active workspace changes while the Query is live | The Query keeps the workspace it was built in | The chapter comes from that same workspace, as the rest of the session does |
| Membership of the workspace ends while the Query is live | The same controls apply as to any message in a live conversation | This change adds none and removes none |

### Other cases around the fix

- **Unrelated follow-up** ("draft a LinkedIn post"). Routing has no "none" answer, so it says AMBIGUOUS (the message goes on without text)
  or picks a chapter that looks close (text is added and the answer carries that chapter's prefix). In the probe one unrelated message was
  given a chapter. The first message behaves like this today. Accepted; reword the routing prompt only with a comparison.
- **Parked message** (cost cap reached). After the founder raises the cap, a parked message is released as a follow-up: if routing names no chapter it is
  delivered, not questioned.
- **After about 10 minutes idle.** A cold start: the document is resolved again and the message is treated as a first one. If routing names a chapter, its
  text is sent once more; if it says AMBIGUOUS, the founder gets the "which chapter?" question, as today.
- **First question AMBIGUOUS, then "chapter 2".** The agent gets chapter 2 and the words "chapter 2"; it never saw the first question. The words are the same as today,
  the text is better than today.
- **Label state.** `labelAsData` is read once, before the Query starts, and is kept with the cached chapters. The table of contents was built
  with the same value, so P5 holds. A flag change reaches the next Query, not a live one. A read that failed or timed out means off for
  the whole Query. A follow-up adds no flag read: the dispatcher reads the flag only when chapters are passed in, so ADR-287 (addendum 2026-12-28,
  item 5) stays true.

### Relevant learnings

- `knowledge-base/project/learnings/logic-errors/2026-12-28-a-second-message-took-the-first-answers-event-handlers-and-its-text.md`: turns end by
  message identity. Every path here must push with the `messageId` that is already in `state.unanswered`.
- `knowledge-base/project/learnings/2026-05-11-chapter-chunked-dispatch-revival-and-tr4-pure-dispatch-refinement.md`: an answer that names a chapter
  the agent never received is the failure to avoid. This is why the note on a chapter that could not be loaded says not to name it.
- `knowledge-base/project/learnings/2026-04-17-kb-chat-stale-context-on-doc-switch.md`: the panel closes when the document changes.

## Stack Skills

- soleur:typescript-node

## Implementation Phases

### Phase 1: failing tests first

In `apps/web-platform/test/soleur-go-runner-chapter-chunked.test.ts`, add a helper that sends the first message with the document fields and
later ones without them, as production does, and records what reaches the SDK input stream. Add the cases under Test Scenarios.
In `apps/web-platform/test/cc-second-message-wire.test.ts`, add one case through the real dispatcher with the document on the first message only.

Before touching the runner, run the two files and keep the failing output: it is the "before" column of the measurement.

### Phase 2: the runner

In `apps/web-platform/server/soleur-go-runner.ts` unless another file is named.

1. **Follow-up and cache (P1, P2).** In `dispatch`, `const followUp = args.artifactPath === undefined`, and `chaptersGone` also requires `!followUp`. Comment
   the contract: the resolver returns `artifactPath` for every document it accepts, also when reading or extracting fails, so its absence
   means that nothing was resolved. Pass `followUp` through `dispatchChapterRouted` to `routeToChapter`. The release in
   `applyCostCapRaise` always passes `true`. (A cold start without `artifactPath` has no chapter context and never routes.)
2. **One pass-on step (P3).** A small helper used on follow-ups only, for `ambiguous`, every `router-error`, a chapter index out of range, a failed extraction and a
   read error other than `ENOENT`. The caller first charges the routing cost and keeps its report. The helper returns when `state.closed`
   (two of its callers have awaited since the last check), then parks the message
   if the cap is enforced and reached, else pushes `pushUserMessage(state, userMessage, messageId)`. `pushUserMessage` gets an optional `messageId`.
   - No stopped-turn text, no `emitWorkflowEnded`, no `settleMessages`. `cost-cap-hit` still parks. It sets the total from a value read before routing, so use the
     larger of the two: an answer that ends meanwhile, now an ordinary case, must not lose its cost.
   - All sites that park share one helper, including the "previous unsent message was replaced" notice.
   - For a failed extraction or read, a fixed note goes with the message, outside the wrapped user input and with no text from the document: the chapter text could
     not be loaded; do not name that chapter as the source or start with the chapter prefix; say so if the question needs the text. No refund, and
     `chapterExtractionFailures` is left alone (it only bounds refunds). Precedent: the "Chapter content unavailable (this turn)" note in `agent-runner.ts`.
   - Reports through `reportSilentFallback` get `followUp: true` in `extra`. `reportChatTurnStop` is not changed: its `also` type is closed.
   - A deleted file keeps its fixed text and refund.
3. **Do not send the same chapter twice (P4).** Add a required field `lastSentIndex: number | null` to `chapterChunkedContext`, so replacing or clearing the
   context drops it. Set it when a chapter is pushed. After routing and before the file is read: when `followUp` and
   `ctx.lastSentIndex === result.chapterIndex`, push the user's words with that chapter as their label. Reset it to `null` in `consumeStream` on a
   `system` message with subtype `compact_boundary` (new branch, null guard), and in `handleResultMessage` when `turnEnd.failed`. When unsure, the text is sent again.
4. **The label belongs to the message (P6).** Replace the `activeChapter` slot with `sentChapters: Map<messageId, chapter | null>`, filled at every push, in push order, with
   `null` when no chapter applies. Fill it in `pushStructuredUserMessage`, with a required chapter argument, and keep `prefixEmitted` per entry; the tool-answer push
   stays out, as it does for `unanswered`. The prefix reads the first entry. Only settling removes entries, by id: drop the two other resets of the old slot (stale-context
   check, deleted file) and do not turn them into a clear of the map, or a running answer loses its label and is never settled. `handleResultMessage` takes its `sent` list from the
   keys of this map, so messages that were routed out of order are settled in the order they were sent. `unanswered` stays in arrival order, because
   `settleMessages` needs that to find the newest message.
5. **A message being routed keeps the Query open.** `warmQueryStateIsIdle` also requires that no entry of `unanswered` is `"routing"`. Do not count `"sent"`. Add `unanswered` to
   its `Pick` type and to `idleState` in its test.
6. **One reader for the document (P7).** Read the PDF with `readKbFile` (`server/kb-open.ts`), as the resolver does, in place of the bare `readFile`; the read
   now also happens long after the resolver's. Keep `kbRoot` (`path.join(workspacePath, "knowledge-base")`) on the context as a required field and derive
   the relative path from `fullPath`, which stays because the path comparison uses it. At both build sites: without `workspacePath`, build no
   context and report it, and compare paths only when it is present, else the bare path gives a false "(Source PDF changed)". Remove the `readFile` import.
7. **Correct the comments** that are or become wrong: the "KD-5" block; the doc comments of `chapterChunkedContext` and of the old slot; the one above the
   chapter push that says a repeated chapter is served from the cache (a second copy is new content and is billed as such); in `pdf-chapter-router.ts`, what happens on
   AMBIGUOUS and whose key the routing step uses; in `ws-handler.ts`, one sentence next to the skip: the runner reads an absent `artifactPath` as "nothing resolved" (#14871).

### Phase 3: record

1. ADR-287: append a dated addendum (see Architecture Decision).
2. Fill the measurement tables in the PR body from the test run.
3. Follow-ups, in plain wording and with nothing about how a check could be got around: one new issue for the cold start without document fields, one for the
   leader's equivalent read; a comment on #14878 (its case 4 is covered here, by another route than it suggests; the order of quick messages is added), and
   one on #14843 (this change makes the over-counted cap more visible).
4. After the merge: a short dated comment on #9601 (operator constraint).

## Measurement

> **Correction 2026-12-30 (#14980), found at review.** This plan assumed that the first message of a live conversation gets chapter text. It does not: on real PDFs the
> resolver never returns chapters (10 MB and 23 MB: the first 50,000 characters; 30 MB: `read_failed`). The reproduction and the tests passed the chapters in by hand. All figures below
> describe the runner once it is given chapters. In production this change has no effect on answers or cost until #14980 is fixed.

### Answers: what text reaches the agent

How: the tests record every message on the SDK input stream, on the unchanged runner and on the changed one. Conversation used:
"chapter 2 question", "another chapter 2 question", "chapter 3 question", "Why?" (routing says AMBIGUOUS).

| Message | Before | After |
|---|---|---|
| 1, chapter 2 | chapter 2 text | chapter 2 text |
| 2, chapter 2 | words only (chapter 2 is in the session); false "(Source PDF changed)" on the answer | words and a note that chapter 2 came earlier; the prefix names chapter 2 |
| 3, chapter 3 | words only; chapter 3 is nowhere | chapter 3 text |
| 4, "Why?" | words only | words and a note that no chapter is attached |

The "before" column was observed in the throwaway reproduction for messages 1 to 3. Phase 1 and Phase 2 produce the committed evidence for all four.

Routing probe (2026-12-30, local, synthetic seven-chapter outline, the routing prompt copied from the code, `claude-sonnet-5-6` through the
local CLI, one run of ten messages): seven that lean on the previous answer ("Can you expand on that?", "Why?", "Yes, go ahead.") gave AMBIGUOUS, two chapter
questions were routed correctly, and one unrelated request got a chapter. It is a small sample that shows the case exists, not a rate.

### Cost per follow-up

Prices for Claude Sonnet 5.6, the default model of the session and of routing (vendor page read 2026-12-30): 5-minute cache write $2.50, cache read $0.10 per
million tokens. A routing call: $0.0019 to $0.0020 in the repo's recorded comparison (archived `comparison-results.md` of #14551, row 10); $0.004 to $0.005 in the
probe, which ran through the full CLI. Worked example: a 35-page chapter at about 1,000 tokens a page, so about 35,000 tokens. The page figure is an assumption.

| | Before | After |
|---|---|---|
| Routing calls per follow-up | 0 | 1 (about $0.002 to $0.005, and 1 to 3 s before the agent starts) |
| Chapter tokens added, same chapter as last sent | 0 | 0 |
| Chapter tokens added, another chapter | 0 | about 35,000 ($0.09), then read from the cache on later calls |
| Ten follow-ups on one chapter, added | $0 | about $0.02 to $0.05 |
| Ten follow-ups, each on a new chapter, added | $0 | about $1.05 to $1.45 with history reads; up to about $5.25 if every pause is over five minutes, because the history is then written to the cache again (one to three model calls per follow-up) |

Sending the text with every follow-up, which point 1 of the fix alone would do, would cost the last row's amount for one chapter too.
The committed test pins the two quantities that decide this: the number of routing calls and the number of characters of chapter text sent.

What already bounds it:

- The cost cap ($2 default, `cc-cost-caps.ts`) counts routing and answers for one live Query and parks the next message with a raise prompt. It is enforced
  only for sessions on the founder's own API key; managed sessions report once at $50. The cap over-counts, because the SDK's cost is a running total that is added every
  turn (#14843, open, not fixed here). So where it is enforced, a founder who asks about a new chapter each time can meet the prompt around the seventh chapter, or
  earlier once answers are counted. The usage page overstates spend for the same reason.
- The chapter slice cap is 5 MiB of text (`CHAPTER_SLICE_CAP_BYTES`), so it does not bound a normal chapter. Unchanged.
- The CLI's own compaction bounds the session size. After it, the next chapter question sends the text again.
- If the cached history has expired after a pause, the next call writes it again, and more chapters make that larger.
- The question in a routing call is capped; its table of contents grows with the outline. Unchanged.
- Routing uses the server's own credential; answers use the session's. Routing is in the runner's cap total, but not in the
  per-turn usage rows, which take only the answer's cost.

### What is honest without a production read

The text that reaches the SDK, the number of routing calls and the characters of chapter text are facts of the code, shown by tests before and after.
The dollar figures are list prices times an assumed chapter size and are labelled as such. The routing probe shows that a case exists.

### What cannot be measured from here

- How often founders ask follow-ups on long PDFs, how many change chapter, and real chapter sizes.
- Whether answers get better. Nothing here scores answers.
- The real rate of AMBIGUOUS, and of a wrong chapter, on real questions.
- The billed cache split of a live session. The usage rows hold token counts, but reading them is a production read and they do not mark chapter turns.
- Routing spend per conversation in production: it is not written to a row.
- The effect of the label (ADR-287, "Not measured"). The flag stays off.

## Changes made at review (2026-12-30)

The 13 review seats found no P1. Their common cause: follow-ups now wait for a chapter, so what was read before that wait must be read again after it. Added
to Phase 2, each with a test that fails without it (F9 to F20):

- The cap, a closed conversation and "the agent has this chapter" are checked again after picking and after reading.
- At the cap the newest message is held. The founder is told which one was not sent.
- Picking a chapter for a follow-up stops after 20 seconds, and for at most three messages at once; the message then goes on without one.
- Every follow-up without chapter text carries a fixed note: none attached, could not be loaded (chapter and pages), or already sent.
- A deleted PDF ends the founder's turn, and the chapters are kept in case the file comes back.
- The chapter label is on every text that starts the bubble, and replaces one that the model wrote. A compaction takes it off an answer whose text may be gone.
- Error reports no longer contain the path of the file. Reading the PDF gives way to other conversations after each page. The picker sees 4,096 characters of the question, not 256.

## Files to Edit

- `apps/web-platform/server/soleur-go-runner.ts`
- `apps/web-platform/server/ws-handler.ts` (comment only)
- `apps/web-platform/server/pdf-chapter-router.ts` (time limit, cost field, length of the question, comments)
- `apps/web-platform/server/pdf-text-extract.ts` (one pause per page)
- `apps/web-platform/server/chat-turn-stop.ts` (label ahead of a text that starts the bubble)
- the tests of these three, and `apps/web-platform/test/ws-handler-cc-session-id-wiring.test.ts`
- `apps/web-platform/test/soleur-go-runner-chapter-chunked.test.ts`
- `apps/web-platform/test/cc-second-message-wire.test.ts`
- `apps/web-platform/test/untrusted-document-label.test.ts` (its file-read mock moves to `@/server/kb-open`)
- `apps/web-platform/test/cc-dispatcher-warm-reclone-storage-notice.test.ts` (one row for the busy check)
- `knowledge-base/engineering/architecture/decisions/ADR-287-untrusted-content-annotate-not-block-heuristic-first.md`

## Files to Create

None in the product. Spec files only: `tasks.md`, `decision-challenges.md`.

## Open Code-Review Overlap

One open code-review issue names a file of this plan: #14878 (small losses around a second message during an answer). **Acknowledge:** its other
cases have their own cycle and it stays open. Phase 2 item 4 covers its case 4 (a message settled in the wrong order), because this change
would make that case ordinary. It also makes the "which chapter?" case rarer.

### After the first fix round

Twelve seats read the fixes. No P1. Changed since, each with a test that fails without it:

- A message sent while the first one was still starting has the document on it. It is now treated as live: a failed pick does not end the conversation, and it waits at the cap.
  The text of the same chapter is still sent again for such a message, as before: five existing cases pin that, and it is rare.
- A PDF that comes back, or changes, is compared by hash with the version that the runner read first. Another version gives no chapter, and the agent is told. The same when it was
  deleted before the runner read it at all. While the PDF is
  missing, no pick is paid for. This stays inside the ruling "a deleted file keeps its fixed text".
- The notes no longer tell the agent to read pages from the PDF. That always fails: its tools cannot open such a file.
- After a compaction, the label that the model writes by itself is taken off too, and only the label.
- Texts of ours that are all the founder gets now end the turn: keeping the cap, letting the question expire, raising it with no message held, and a chapter of the first message
  that cannot be extracted. Before, the first three were lost on a reload. That was live and older than this change.
- "(Source PDF changed)" is on every text that starts the bubble, until that answer ends. In the start-up window, the only one in which a live Query gets another document, that
  can be the answer to the message before it.
- A pick that runs out of time is reported as our limit, not as a stop by the user. A reply that came in time is used.
- Not changed: a message that is held at the cap after its pick leaves the conversation marked as active, as one that is held on arrival does today. Marking it as waiting would
  need a way back to active after the raise, for both cases. Noted on #14843.

## User-Brand Impact

- **If this lands broken, the user experiences:** a Concierge answer that names a chapter of their PDF but was written without its text, or a
  follow-up that gets a canned question or no answer. Three cases stay close to this and are named under Risks: a chapter that cannot be extracted, a
  PDF replaced under the same name (answers rest on the old text until the next read), and a same-chapter message that was queued when the session was compacted.
- **If this leaks, the user's data is exposed via:** a chapter of one document reaching a conversation about another. The cache lives in one
  Query, which belongs to one conversation, one document path and one workspace; the read stays inside that workspace's knowledge base.
- **If this costs more than expected, the founder's money is spent via:** chapter text on their own API key. Ten new chapters of 35 pages are about $1 to $1.50 while the
  cache is warm, and up to about $5.25 when every pause is over five minutes. The $2 cap holds the newest message and asks first; the founder is told when an earlier one was not sent. It is checked again after
  a chapter was picked and after it was read, so an answer that ends meanwhile cannot let a chapter through above the cap.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one wrong answer about a contract or manuscript is enough to lose a founder's trust; the earlier plan for this feature used the same tier.

CPO sign-off is required before work starts (recorded under Domain Review). `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "Existing: per-turn usage rows and the Concierge session events. This change adds no job or service, so no new heartbeat"
  cadence: "per answer"
  alert_target: "none for these ops: they show as Sentry issues, no alert rule pages on them; AC15 reads them after the deploy"
  configured_in: "apps/web-platform/server/soleur-go-runner.ts (reportSilentFallback, feature soleur-go-runner)"
error_reporting:
  destination: "Sentry web-platform via reportSilentFallback and reportChatTurnStop"
  fail_loud: "op chapter-router-error, chapter-slice-*, chapter-readfile-*, dispatchChapterRouted.synthetic-throw"
failure_modes:
  - mode: "routing fails on a follow-up; the message goes on without chapter text"
    detection: "emitted by the server process that routes: op chapter-router-error with followUp true, or the chat-turn stop report with routing true"
    alert_route: "Sentry web-platform"
  - mode: "the chapter of a follow-up cannot be read or extracted; the message goes on with a note"
    detection: "op chapter-slice-<class> or chapter-readfile-other, with followUp true; a deleted file is chapter-readfile-enoent, reported when it is first found missing"
    alert_route: "Sentry web-platform"
  - mode: "chapters are dropped again on a warm turn"
    detection: "test F1 and the wire case in CI; no production signal, because an absent chapter is also a normal case"
    alert_route: "CI required test check"
logs:
  where: "docker logs of the web app; WARN and above also in Better Stack"
  retention: "as configured for the web app; unchanged"
discoverability_test:
  command: grep -o -m1 "chapter-router-error" apps/web-platform/server/soleur-go-runner.ts
  expected_output: "chapter-router-error"
```

Layers: server process to Sentry. No SSH step.

## Architecture Decision (ADR/C4)

### ADR

Append `## Addendum 2026-12-30 (Ref #14871)` to ADR-287. No new ADR: same module, flag and rule (CTO ruling). It says:

- Item 6 of the 2026-12-28 addendum is settled. A follow-up is routed again; a chapter's text and its label reach the agent whenever routing picks a chapter other than
  the one sent last, and again after a compaction or a failed turn. The earlier entries are not rewritten.
- In the disposition table, "the Concierge normally only on the first turn" no longer holds.
- The label value is read once, before the Query starts, and kept for its follow-ups; there is no extra flag read.
- This clears only the "gap in item 6 is settled first" part of the third precondition on #10195. The comparison is still required, the flag
  stays off, and the ADR stays `adopting`. No public claim follows. That comparison should also cover follow-ups without chapter text, where the
  system prompt still promises an attached chapter.

### C4 views

No change. Checked in `model.c4`, `views.c4` and `spec.c4`: actors (the founder), external systems (Anthropic, reached through the loopback relay by both the
answers and `pdf-chapter-router.ts`; Supabase; GitHub), containers (web app, engine) and access relationships. All are modelled and none
changes: the same process makes the same kind of call to the same vendor, more often. `plugins/soleur/test/c4-count-parity.test.sh` is green (13 passed).

## Domain Review

**Domains relevant:** Engineering, Product

Legal: no new data category, recipient, store, log field or public statement. The chapter text goes to the same vendor for the same purpose as on the first
message. None of the GDPR gate's paths is touched. Its extra trigger (threshold `single-user incident`) was considered inline: no finding.
Marketing, Sales, Finance, Operations and Support: no implication beyond the cost shown above.

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled on every technical fork (see `decision-challenges.md` of this branch).

### Product

**Status:** reviewed
**Assessment:** the CPO withheld sign-off on the first draft and named two conditions that turn it into a sign-off without another review: a follow-up whose
chapter cannot be extracted must still reach the agent, with a note (now Phase 2 item 2, CTO ruling R1, test F5), and User-Brand Impact must name three more cases (done).
Both are met. The added wait and cost and a chapter label on an unrelated follow-up were accepted.

No page, component or copy is added or changed, so there is no Product/UX gate and no wireframe.

## Non-Goals

- **A warm conversation whose Query closes between the check in `ws-handler.ts` and the dispatch** starts cold without the document fields, so the agent lacks the whole
  document directive. Older than this change. Tracked by #14978.
- **Order of two messages sent within seconds.** Each is routed on its own, so the later one can reach the agent first. Today follow-ups are not routed, so this is new for them.
  Both are delivered, except that at the cost cap only the newest is held. Each answer keeps its own label. Serialising would let one slow routing call hold up later messages. Noted on #14878.
- **The over-counted cost cap and usage rows.** #14843.
- **The system prompt's wording** ("will be routed and attached on that user turn", "Prefix every reply"). It does not fit a follow-up without chapter text, today or after the fix.
  Changing it would affect every first message without a comparison.
- **The first question that was answered with "which chapter?"** is not repeated to the agent when the founder names one. That text also still ends without a saved row or a
  status, as before (existing Case 6l pins it). Noted on #14980, which has to be fixed before it can happen.
- **Two quick messages on one new chapter** each read it, although its text is sent once. Noted on #14980.
- **The leader runner's equivalent read.** Tracked by #14979.
- The routing prompt, the slice cap, the price of routing on Soleur's key, and the flag.

## Risks

- **A chapter that cannot be extracted.** The follow-up goes on with a note, so the answer rests on the table of contents and the session, as today. The first message keeps the fixed text.
- **A PDF replaced under the same name** while the Query is live: seen at the next read once a chapter was read, and no chapter is taken from it. A change before the first read is seen only when a message found the file gone.
  Until the next read, a question on the chapter that was
  sent last is answered from the old text.
- **A message queued when a compaction or a failure happens** goes without a resend. It loses its chapter label unless the text came with it. The next one sends the text again.
- **The system prompt still says that a chapter is attached to each message** ("already inlined above"). Each follow-up without chapter text therefore carries a note that says
  what it has. The wording itself is left alone (CTO ruling: a new wording needs a comparison).
- **The agent may write a chapter prefix by itself** on a follow-up without chapter text, because the system prompt asks for one. So it does today. Look at this in QA.
- **Size.** Items 4 and 5 widen a small fix, because the fix makes both faults reachable in ordinary use. If the shared map proves larger than expected, the label part of item 4 stays and
  the settling part can go back to #14878 (CTO ruling).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "tell \"nothing was resolved this turn\" apart from \"the document is gone\" and keep the cached chapters in the first case" | Phase 2 item 1 | mapped |
| 2 | "Add a runner test for the second message." | Phase 1; Test Scenarios | mapped |
| 3 | "measure both, before and after" | Measurement; AC2, AC3 | mapped |
| 4 | "what evidence is honest without a production read, and what cannot be measured from here" | Measurement, last two parts | mapped |
| 5 | "the user closes the PDF, switches to another PDF, or reopens one while the query is warm" | table "What the runner can know on a warm turn" | mapped |
| 6 | "a follow-up unrelated to the PDF" | Other cases; Phase 2 item 2 | mapped |
| 7 | "a follow-up answered from the same chapter as the last one (is the same text sent again?)" | Phase 2 item 3 | mapped |
| 8 | "parked or resumed turns" | Other cases; Phase 2 item 1; F6 | mapped |
| 9 | "the untrusted-content label state (labelAsData) kept with the cached chapters; and the flag-read timing described in that ADR addendum" | Other cases; F1; ADR addendum | mapped |
| 10 | "prefer the smallest change that is right" | Cut List; Phase 2 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 2 item 1 | asks 1, 8 | asked |
| Phase 2 item 2 | ask 6 | asked |
| Phase 2 item 3 | ask 7 | asked |
| Phase 2 items 4, 5, and in item 2 the larger-total line | none | inferred - justification: safety; routing every follow-up makes a wrong chapter label and a silently dropped message reachable in ordinary use (two reviewers, CTO rulings R2 to R4) |
| Phase 2 item 6 | none | inferred - justification: the change makes this read run long after the resolver's check, so both must follow one rule (CTO ruling) |
| Phase 2 item 7 | none | inferred - justification: the comments would otherwise state the opposite of the code |
| `untrusted-document-label.test.ts`, `cc-dispatcher-warm-reclone-storage-notice.test.ts` | none | inferred - justification: item 6 moves the read that the first one mocks; the second holds the per-clause test of the check in item 5 |
| `ws-handler.ts` comment | ask 1 | asked |
| ADR-287 addendum | "Read ADR-287, addendum 2026-12-28, item 6" | inferred - justification: item 6 states a gap that this change closes |

### Split Assessment

- Subsystems touched: 2 - apps/web-platform, knowledge-base
- Planned files: 8 | Estimated changed lines: about 500, most of them tests
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1. With the document fields on the first message only, a follow-up routed to another chapter reaches the SDK input stream with that chapter's text, and no answer contains "Source PDF changed" (F1, wire case).
- [x] AC2. The PR body shows, before and after, what reached the agent for the four-message conversation, taken from test output on both versions of the runner.
- [x] AC3. The PR body shows routing calls and characters of chapter text for that conversation, before and after, and the cost table with its assumptions, and says that founders who change chapters often reach the cap sooner.
- [x] AC4. On a follow-up, AMBIGUOUS and both kinds of routing error deliver the message, charge the routing cost and do not end the conversation; a routing error is still reported (F1, F2).
- [x] AC5. A follow-up on the chapter sent last adds no chapter text; after a `compact_boundary` message or a failed turn it does (F1, F3).
- [x] AC6. With two messages whose chapters differ and overlap, each answer carries its own chapter label, and each is settled by its own result, in both send orders (F4).
- [x] AC7. A follow-up whose chapter cannot be extracted or read reaches the agent with the note and without a chapter label (F5).
- [x] AC8. A follow-up that reaches the cap is parked, and after the raise it is delivered also when routing says AMBIGUOUS (F6).
- [x] AC9. With the label on for the first message, a later chapter carries the same label; with it off, none does (F1, both arms).
- [x] AC10. In `soleur-go-runner.ts` the PDF is read through `readKbFile`, and the file no longer imports `readFile`: `grep -c "node:fs/promises" apps/web-platform/server/soleur-go-runner.ts` prints 0.
- [x] AC11. The existing cases of the four test files pass with no change to their assertions, except those on how the file is read.
- [x] AC12. ADR-287 has the 2026-12-30 addendum, no earlier line of it is changed, and its status is still `adopting`.
- [x] AC13. The PR body has `Closes #14871`, and `Ref #9601` and `Ref #10194`, and makes no public security claim.
- [ ] AC14. The CI `test` check is green on the pushed head.

### Post-merge (automated)

- [ ] AC15. After the deploy, a Sentry read for `chapter-router-error`, `chapter-slice-*`, `chapter-readfile-*` and `dispatchChapterRouted.synthetic-throw` is made and its result is written on the PR.
- [ ] AC16. A short dated comment is posted on #9601.

## Test Scenarios

In `soleur-go-runner-chapter-chunked.test.ts`; the first message carries the document, later ones do not.

- F1. The measurement conversation (chapter 2, chapter 2, chapter 3, "Why?" as AMBIGUOUS), run with the label on and off. Per message: the exact text on the input stream, the outline
  given to routing, file reads, prefix, no "(Source PDF changed)", routing cost. Totals: routing calls and characters of chapter text.
- F2. Routing error on a follow-up, with `stopped` and without: message delivered, conversation open, report sent, no stopped-turn text. At the cap: parked instead.
- F3. Same chapter after `compact_boundary`, and after a failed turn: the text is sent again.
- F4. Two overlapping messages on different chapters: the running answer keeps its label, the next answer has its own; also with the second one sent first, where each result settles only its own message.
- F5. A follow-up whose chapter fails to extract, or whose read fails: delivered with the note, no label. A deleted file: fixed text once, and the message after it is delivered. The same while
  another answer runs: that answer keeps its label and settles.
- F6. A follow-up parked at the cap; the cap is raised; routing says AMBIGUOUS: delivered.
- F7. First message AMBIGUOUS: still asks. The next message is delivered also if routing says AMBIGUOUS again.
- F8. No `workspacePath`: no chapter context and a report.
- F9 to F22: the rules added at review; see "Changes made at review".

In `cc-dispatcher-warm-reclone-storage-notice.test.ts`: a message in stage "routing" makes the Query busy, one in stage "sent" alone does not.
In `cc-second-message-wire.test.ts`: the document on the first message only, second message on another chapter; both answers saved and shown.

Every new case must fail when its rule is removed. The existing cases 8a and 8b keep pinning the notice for a real change.

Local runs: at most two of these files at a time. Everything else is CI's.

## Sharp Edges

- `followUp` must be false when the document fields are present. Cases 6d to 6m depend on it.
- Use the `messageId` that is already in `state.unanswered`; a new id would leave the message in the "routing" stage and then drop it from the list.
- Check `state.closed` before any push after an `await`.
- `chapterChunkedContext` can be cleared while a routing call runs. Work on the captured `ctx`, and write `lastSentIndex` to that object.
- Two quick follow-ups on one new chapter: whether the agent has the text is asked again just before it is sent, so it is sent once. There is no lock.
- One result can answer several messages. The prefix then names the chapter of the oldest one, once; today it names the newest. How the CLI merges or orders overlapping messages
  was not measured, so look at one overlap in QA.
- A wrong order of `sentChapters` shows only when messages overlap, so F4 must drive both orders.
