---
title: "fix(concierge): use the chapters of a long PDF, and read PDFs up to 40 MB"
date: 2026-12-30
slug: fix-concierge-long-pdf-chapters-reach-founders
branch: feat-one-shot-14980-long-pdf-chapters
type: fix
issue: 14980
closes: 14980
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(concierge): use the chapters of a long PDF, and read PDFs up to 40 MB

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-30. **Sections changed:** Decisions, Phases 2 to 8, Measurement, Test Scenarios, Acceptance Criteria, Encryption Posture, Domain Review, GDPR.
**Reviews used:** CTO, CLO, CPO, TypeScript and architecture, simplicity, message flow, security, test design. No broader fan-out: the change is inside one part of the server and the evidence comes from running its code.

1. The pick moves to the founder's key. Without that the merge would have made a published text untrue (CLO).
2. The time limit on the table of contents would not have fired. It is now a deadline that is checked at every step.
3. One stray entry could have cost all chapters. The new rule was run on the eleven books; the first proposal for it lost the chapters of one of them.
4. A deleted file, a failed read and an unclear pick all let the message through.
5. The tests now fail when a part of the change is missing: S9, S14, S18 and S21 would have passed without it, and S25 to S27 are new.

**Checked against the code:** the model address, the reduced environment and the SDK option `persistSession` exist in the installed version (0.3.354); the cost of an answer is booked from the SDK result only, so nothing is counted twice; no database rule limits the new rows.
**Not run:** the server image, a real session on the server, any database.

## Overview

A founder opens a long PDF and asks the Concierge about it. Today the Concierge gets the first 50,000 characters (about 20 pages) and nothing
else. It is not told that the rest is missing. A PDF over 24 MB with more than 150 pages is not read at all.

The code that picks the right chapter and sends its text exists. No real PDF ever reaches it. This change makes it reachable:

1. Whenever the text of a PDF is longer than what fits, its table of contents is read too. File size and page count no longer decide.
2. The agent keeps the opening pages it gets today, and now also the table of contents and the text of the part that fits the question.
3. It is always told, in page numbers, what it has and what it does not have. A long PDF without a table of contents gets that sentence too.
4. PDFs up to 40 MB are read. Above that nothing changes.
5. The small model call that picks the part moves from Soleur's own key to the founder's key. Our published notices promise that already.

No migration, no secret, no flag, no change to approvals, no new screen. The text of a part goes into the session file of the conversation on the server, like every message; nothing else stores it, and deleting the account deletes that file. The pick's tokens and cost go into the usage records that every answer already has. A plain revert undoes it. Because this switches
the chapter code on for founders for the first time, answers and cost are measured on real books before the merge, with a written bar.

## Cause, verified

The real resolver was run in this worktree on 2026-12-30. Only the lookup of the workspace folder was replaced. Output:

| File | What the resolver returned |
|---|---|
| Made-up PDF, 10 MB, 400 pages, 8 chapters | first 50,000 characters, no chapters |
| Made-up PDF, 23 MB, 400 pages, 8 chapters | first 50,000 characters, no chapters |
| Made-up PDF, 30 MB, 400 pages, 8 chapters | `read_failed`: "Cannot perform Construct on a detached ArrayBuffer", from `toPdfjsData` in `extractPdfOutline` |
| Made-up PDF, 30 MB, 400 pages, no table of contents | `read_failed`, the same error |
| NIST SP 800-53, NASA Systems Engineering Handbook, 9/11 report | first 50,000 characters, no chapters |

So there are three faults, one behind the other:

1. `kb-document-resolver.ts` looks for chapters only after `extractPdfText` returned `oversized_buffer`, so only over 24 MB.
2. pdfjs takes over the memory it is given. `toPdfjsData` hands it the caller's own bytes, so the second read of the same bytes fails.
3. With fault 2 fixed, the full-text read and the runner's read of one chapter would still stop at the same 24 MB check.

The tests did not see this because they replace the extractor. One more finding: `fullExtractedText` is written by both resolvers and read by
no server code. Making it takes 3 to 20 seconds for a long book.

## Research Insights

### Premise validation

- #14980 is open. No merged PR closes it. The only open PR for it is this branch's draft, #15024.
- Every point of the issue body held when run. Contextual and open: #14843, #14878, #14978, #14979, #14997, #14998, #9601, #14596, #10195.
- The upload limit of the knowledge base is 20 MB. A PDF over 24 MB can only arrive with the founder's connected repository.
- No ADR rules out this approach. ADR-287, addendum of 2026-12-30, item 6 says "not reachable today" and must be corrected.

### Real books, measured with the real code

Eleven real PDFs, in the scratchpad, never committed. "Largest part" is what one question could bring, in characters.

| PDF (licence) | MB | Pages | Characters | Table of contents today | Largest part today | With the rules below: parts / largest |
|---|---|---|---|---|---|---|
| NIST SP 800-53 (US government) | 5.8 | 492 | 1,609,366 | used, one range backwards | 1,257,563 | 62 / 141,679 |
| NASA Systems Engineering Handbook (US government) | 3.6 | 297 | 830,338 | used | 182,216 | 42 / 114,035 |
| IRS Publication 17 (US government) | 2.9 | 142 | 1,011,435 | used | 347,928 | 17 / 298,737 |
| Dietary Guidelines 2020-2025 (US government) | 30.7 | 164 | 415,311 | used, wrong ranges | 88,401 | 20 / 88,401 |
| Pro Git (CC BY-NC-SA) | 17.9 | 501 | 889,596 | used | 193,580 | 49 / 81,094 |
| Philosophy, OpenStax (CC BY) | 45.8 | 421 | 1,326,736 | over the 40 MB limit | 123,611 | 15 / 123,611 |
| 9/11 report (US government) | 2.4 | 585 | 1,932,843 | refused: last entry starts at 79.8 % | 684,073 | 33 / 238,411 |
| Economic Report 2024 (US government) | 4.9 | 487 | 1,761,955 | refused: one entry has no page | 757,605 | 86 / 109,515 |
| FAR (US government) | 12.5 | 2,026 | 6,624,919 | refused: entries without a page | 2,357,142 | 150 / 226,524 |
| Financial Crisis Inquiry report (US government) | 5.3 | 663 | 2,041,605 | has none | no parts | no parts, as it should be |
| FERC report (US government) | 10.5 | 150 | 426,087 | refused: one stray entry | no parts | no parts, as it should be |

With the new rules no range runs backwards, no page after the first entry is left out, and no part is over 300,000 characters. The last column comes
from a throwaway copy of the rules in Python; the work phase repeats it with the real code (AC 6). The Dietary row changes with ruling T22, which came later (19 top-level entries, not 20), and is measured again.

- **Tokens.** 40,000 characters are 12,970 to 13,696 tokens (three books, real counts), so about 3 characters each. 300,000 characters are about 100,000
  tokens. The model's window is 1,000,000. At list price that part costs about $0.25 to send once. The usual part is 9,000 to 105,000 characters: $0.01 to $0.09.
- **Time added on the server** (busy machine, so upper bounds): table of contents and hash 0.2 to 0.5 s; picking the part 3 to 6 s; its text 1 to 3 s.
  So the first answer on a long PDF starts about 5 to 9 s later than today. Gone: the full-text read (3 to 20 s), which only ran over 24 MB.
- **Memory** (peak of a separate process, before and after): 3.6 MB file 207 and 242 MB; 17.9 MB 228 and 271; 30.7 MB 276 and 356. Never more than 80 MB extra. These figures are from the planning. On 2026-12-31 the final code was measured with the real resolver and one part, five runs each: see the row on peak memory under "Changed after the code review".
- **Picking.** Real `selectChapter` on the NASA list: "Summarise this document for me." gave AMBIGUOUS. Today that would answer a founder's first message with "could you
  clarify which chapter you'd like me to use?". "What does chapter 3 say?" was right in 4 of 4 clean calls. In one call that also carried 82,000 tokens of unrelated tool text it
  gave list entry 3 ("Table of Figures") instead of the book's chapter 3.
- **The pick's cost is not in the books today.** It only counts towards the limit of the running conversation. No usage row is written, although a comment in `pdf-chapter-router.ts` says so.
- **The number in today's label is wrong for real books.** The book's chapter 3 is entry 10 in the list, so the founder would read "Answering from chapter 10".

### Property List

- P1. A question whose answer is past the opening pages reaches the agent with the text of the part that fits it.
- P2. A founder never gets less than today: the opening pages stay, and no message is refused because no part was picked or read, or because the file is gone.
- P3. The agent knows which PDF pages it has. So does the founder: the label names the pages that were attached.
- P4. Every page after the first entry can be reached with some question.
- P5. The work and the cost of one message have a limit that no file can exceed.
- P6. A part is only taken from the version of the file that the table of contents came from.
- P7. The step between the resolver and the runner is tested with real output.
- P8. No text or question of a founder goes to the model on Soleur's key, and every pick that ends with a result is in the usage records.

### Cut List

- Full-text read in the Concierge resolver -> none -> nobody reads the result.
- Page-count read in the Concierge resolver -> P1 -> the first text read returns the page count.
- A new rule on file size or pages -> P1 -> "the text did not fit" says it exactly.
- Holding the PDF in memory between messages -> speed only -> reading again takes 1 to 3 s.
- A flag -> none -> nothing is stored and a revert is enough (ruled, T10).
- A counter of visited entries -> P5 -> the room left in 150 and the time check already limit the walk.
- A second cut after the text is made safe -> none -> that step hardly ever makes a text longer.
- A switch that keeps the leader's error for a range that is too long -> none -> no leader reads a range.
- A higher limit than 40 MB -> P1 for few files -> three reads can run at once in one conversation; a separate decision (ruled, T5).

### What applies from earlier work

- `knowledge-base/project/learnings/2026-12-30-the-tests-mocked-the-step-that-never-produced-the-input-i-was-fixing.md`: run the real producer first. Hence AC 1 and AC 2.
- `knowledge-base/project/learnings/2026-05-11-chapter-chunked-dispatch-revival-and-tr4-pure-dispatch-refinement.md`: an answer that names text the agent never got is the failure to avoid.
- `test/kb-pdf-cap-alignment.test.ts` forbids `<n> * 1024 * 1024` in `pdf-text-extract.ts`. Use the existing constant.
- Research agents were not spawned. The files, tests, ADR and lessons were read here, and the evidence is from running the code. No community tool can replace a fix in this code.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react

(Detectors: `stack=nextjs`; no Mastra; `AI_CHAT_SCREEN=no`. No file of the chat screen changes.)

## Decisions

Technical rulings T1 to T26 by the CTO agent and L1 to L3 by the CLO agent, 2026-12-30. Full rows: `knowledge-base/project/specs/feat-one-shot-14980-long-pdf-chapters/decision-challenges.md`.

| Question | Decision | Why |
|---|---|---|
| When are chapters used? | When the text was cut at 50,000 characters and the table of contents is usable | IRS Publication 17 has 142 pages and a million characters; neither pages nor megabytes show that |
| How large may a part be? | 300,000 characters | About $0.25 to send once; the default limit of a conversation is $2 |
| What about longer entries? | An entry over 40 pages is replaced by its sub-entries. If it has none, it is divided into parts of 40 pages. At most 150 entries | A cut alone is a dead end: asking again brings the same text |
| What if a part is still too long? | It is cut. The heading, the note, the label and a log line say which pages are attached | 40 pages at the highest density measured are about 285,000 characters, so this is a backstop |
| The 500-page limit | Cannot be reached by a part of 40 pages. If it ever cuts, the same statement applies | |
| A long PDF without a table of contents | The opening pages, plus one sentence with the page numbers it has and has not. No hint to open the file with the Read tool | Better than silence; more needs a search in the text, which is another feature. Read needs `pdftoppm` for PDF pages, and the server image does not install it (read in the Dockerfile, not run) |
| First message and no part was picked, or the pick or the read failed | It goes to the agent with a note, like a follow-up | "Summarise this document" is a normal first question |
| Whose key pays for the pick? | The founder's (or the key delegated to them), through the same lease as the answer. No key, no pick, and never Soleur's key instead | The published sub-processor list says that inference runs under the founder's own agreement and credentials (CLO, L1) |
| Leader chats | No chapters there. One change: a PDF over 24 MB with over 150 pages now gets the existing "too long" answer, where today the session fails. The leader resolver's own chapter branch goes; it could never return chapters | Shared `toPdfjsData`; pinned by a test. #14979 stays open |

### The points from the comments on #14980

| Point | Decision |
|---|---|
| Two quick questions on one new chapter each extract it | Left, with its own issue. No wrong answer and no model cost; at most three reads at once |
| No sign of progress on a follow-up while its chapter is picked and read | Left, with its own issue, to be taken next. It needs a new message to the screen that must be cleared on every path, also at the cost cap. On a first message the screen already shows "Routing to the right experts...", but not in a conversation that is opened again: the issue names both |
| "Which chapter would you like me to use?" ends no turn (Case 6l) | In: the question is gone, so nothing is left open. Case 6l then checks that the message reaches the agent |
| Hash of the bytes the resolver read | In. A file that was deleted and put back unchanged is used again, and the "please re-attach it" text is gone. A changed file is found at the first read |
| Labels that the model writes itself | In. The agent is no longer asked for a label. The server's own label is taken off first by exact text, the pattern only handles the rest |
| One more `ctx.replaced` check after `extractPdfText` | In |
| Wording of the replaced note | In: "archive this conversation and open the document again". Just reopening the document brings back the same conversation |
| Our own text counts as a finished turn for the `tool_use_orphan` latch | Solved by the change: a message about a deleted file goes to the agent too, so the chapter code no longer writes a text of its own |
| Missing test line in F10 | In |
| Comment wording | In |

### Found by the reviews of this plan

| Point | Decision |
|---|---|
| A second read of the same file that fails or times out counts as "chapters gone" and says "Source PDF changed" | In: remove that rule. The hash finds real changes |
| "Summarise chapter 5" when chapter 5 is three parts; "yes, the next part" | In: the pick takes the first part, and is told which part was sent last |
| After a part was cut, the label of the next answer on it names the planned pages | In: the attached pages are stored |
| A resumed conversation can hold text of an older version of the file | In: one fixed sentence in the prompt. The newest attached text counts |
| A second message during the first pick, and then a dead session: the new session has no document | Left: #14978 already describes it (cases 2 to 4), for short PDFs too. A note there says that the pick makes the time window longer |
| On a delegated key, a follow-up answer in a running session seems to be booked without its delegation (`leaseDelegationCtx` in `cc-dispatcher.ts`; by reading, not run) | Left, with its own issue. Older than this work; the pick itself is booked correctly |
| Over 40 MB the agent is still told to use the Read tool | Left, with its own issue. Unchanged by this work |

### Changed after the code review

These replace what the phases below say.

| Point | Decision |
|---|---|
| Our cache marker on each part | Removed. The markers stay in the history, and the API takes at most four: a real conversation with five parts failed with "A maximum of 4 blocks with cache_control may be provided. Found 5". The `claude` program sets its own; without ours all five messages were answered and the cache was used |
| A section that ends on the page on which the next one starts lost its last lines | Every part now includes the page on which the next one starts |
| Two quick messages could reach the agent in the wrong order | Each waits until the earlier ones are sent (T23). The text of a part gets a limit of 10 s |
| Several large PDFs at once | At most three are read at once for the Concierge (T24). Each is read in a thread of its own (T32) |
| Going back to an earlier part sent it again | Every part is remembered until a compaction or a failed turn (T26) |
| Pages before the first entry could never be given | They are an entry of their own |
| Blank pages counted as text | They are "no text found", and the note says that the pages may be scans |
| An outline with thousands of entries | More than 2,000 entries are refused before any is looked up |
| "Pages before the first entry" is an entry of our own | It is added to the 150, so a list can have 151 |
| A part that was cut by the time limit was remembered as complete | It is read again when it is asked for again. Its text is sent again only if the new read got further; else the note says on which page reading stopped. A part cut by its length stays as it was sent (T27) |
| Closing a PDF, or stopping a pick, could take for ever and keep a place | Closing gets 2 s and is reported. A pick that does not stop within 8 s after its own limit counts as "not picked"; its cost is still booked if it comes (T28) |
| Waiting for a place to read had no end | After 60 s the wait ends with an error: the runner sends its "could not be loaded" note, the resolver gives `read_failed`; both report (T29). A place is held for up to about 19 s and the time to read the file from the disk, so the tenth slow conversation waits 45 to 57 s |
| A malformed PDF could keep pdfjs busy without an end, and pdfjs ran on the thread of the web server (second and third fix round, measured) | Every PDF on the server is read in a thread of its own, which is ended at the time limit: text, table of contents, number of pages, and the preview of a shared file (T32). Eleven real books: the same parts as before, at most 90 MB of heap for a thread, limit 256 MB. Pages are looked up with `getPageIndex` again: 2,026 pages now take 0.3 s and not 1.5 to 2.4 s |
| The verification pass found four small points, and the first measurement one | A part cut on its last page is not said to go on. Tabs and control characters in a title become a space (the line above the answer said "6.8Decision Analysis"). A test for the ids in the report of a failed pick. Left: a test for the `catch` around a held message without chapters, which has no way to fail that is not made up. The page ranges of all eleven books are the same as before |
| A part cut by time: a second read that got less far shortened what we knew, and its note said two opposite things (second fix round) | The larger page counts, there is one reason for a cut instead of two flags, and heading and note take their sentence from one function. A second read that fails leaves the first pages valid |
| "The next part" when the last part is not known | The pick is told to answer AMBIGUOUS (T30) |
| A scanned part looked like one with text, because it shares a page with the next one | Text on the shared page alone is "no text found" |
| A raise could be accepted and the message held again: cap $2, spent $8, "Raise to $5" (third fix round) | Only amounts above what was spent are offered and accepted (T33) |
| Peak memory with the thread (2026-12-31, separate process, real resolver on main and here, here with the text of the longest part) | Median in MB, main and here: 3.6 MB file 254 and 268; 2.9 MB (part of 300,000 characters) 255 and 279; 30.7 MB 250 (main refuses it) and 378; all three at once 323 and 463. The most above main is 140 MB. Measured again after the fourth round: 274, 281, 365 and 457. Without a limit on the thread's area for short-lived objects it was 146 and 211 MB; with 4 MB for it the reads take no more processor time |
| A leader's read had no time limit | 30 s for the text, then `read_failed`; never a part of the text cut by time, because the leader does not say that it was cut (T32). The number of pages keeps its 3 s |
| The heap limit does not count the file and what is unpacked from it (fourth round, by reading; main has the same gap without any limit) | The server looks every 100 ms how much the thread holds in all, and ends it above 512 MB, with its own code. The eleven books needed at most 66 MB. It is a coarse limit; the hard limit is a follow-up issue (T35) |
| All text of a page was collected on the server before the limit on characters applied (fourth round, by reading; as on main) | A page is read as a stream and stops when its text is longer than what still fits, or at 100,000 pieces of text (the fullest page of the eleven books has 4,643). Text and page numbers of all eleven books are the same as before: the opening, every part, and a leader's call (T36) |
| Small points of the fourth round | The report of a dead thread reaches Sentry with its op, code and ids. pdfjs writes no warnings with names from the file. A leader's reports say that the time was up. When no place to read was free, the agent is not told that the file is gone. Tests for: no environment for the thread, its heap limit, a thread that cannot start, a first page of a preview that never comes |
| Small points of the third fix round | A file counts as deleted until a read shows otherwise, also when no place to read was free. The log line says why the agent was sent back to the pages it has. Reports of a leader's read carry the ids, those of the page count since the fourth round. The note for a part that could not be loaded also names pasting the passage |
| A message that brings another PDF went ahead of earlier ones | It waits too, and after that asks again whether the conversation is closed or at its limit (T31) |
| A title with encoded characters could become a link | They are taken apart, and a test renders the line with the chat's own markdown |

## Implementation Phases

### Phase 1: failing tests first

1. New `test/fixtures/outline-pdf.ts`: builds a PDF in memory (pages, text per page, nested outline). Plain PDF text, like `tiny-pdf.ts`. The padding to a byte size is one object that nothing uses, before a valid xref.
2. New `test/concierge-long-pdf-real-resolver.test.ts`: the real resolver, extractor and file read. Only the workspace lookup is replaced. S1 to S6, and S10 with the real leader resolver. The 30 MB file is built once, its temporary files are
   deleted, and its tests get a time limit above the default of 16 s.
3. The same file: the real resolver output goes into the real runner, which reads the chapter from the same file. Only the pick and the SDK query are replaced. S7 to S9.
4. New tests for the builder in `test/pdf-text-extract.test.ts`, for the runner in `test/soleur-go-runner-chapter-chunked.test.ts` and for the pick's key in `test/chapter-pick.test.ts`.

### Phase 2: the pick runs on the founder's key (its own commit, before the rest)

1. `selectChapter` (`server/pdf-chapter-router.ts`) requires a `credential`. Its child process gets `buildAgentEnv(credential, undefined, { pluginPath: getPluginPath(), claudeTmpDir: agentSessionTmpDir(...) })`, then `applyModelRelay`: one sign-in variable, none of the server's
   other secrets, and temporary files in the folder that gets cleaned. All three can throw, so they stay inside its `try`. `persistSession: false`: today the SDK would keep the question and the titles in a file on the server.
2. It returns tokens, cost and model only when a result message came, for every kind of result, also an empty reply. A result without a cost gives `NaN`, which `persistTurnCost` treats as "no price known".
3. New `server/chapter-pick.ts`, `pickChapterOnFounderKey({ userId, conversationId, ...args })`: opens the lease (`resolveKeyOwnerThenLease` with `makeConversationAuthModeResolver`), checks that the conversation is still open, and runs `selectChapter` in the lease.
   - A lease error gives `router-error` with the class name and the closed `cause` and `reason` only. The error itself is never passed on: one of them carries a user id. Never Soleur's key.
   - It books the cost with `persistTurnCost`, with `CC_ROUTER_LEADER_ID` and the workspace id as the answer does, the delegation of that same lease, and the source `chapter-pick` (`server/claude-cost-marker.ts`). No row when no query ran or no result came. The source is only in the
     `SOLEUR_CLAUDE_COST` log line; the database row looks like that of an answer.
   - The booking has its own `try`: if it fails, that is reported and the pick still counts.
4. The runner gets it as a dependency, wired in `getSoleurGoRunner` (`server/cc-dispatcher.ts`). It never sees the key. If the dependency is missing, that is reported and the message goes on without a part.
5. `server/agent-runner.ts` passes the credential that it already holds.
6. Remove `ownAccount` and its branches (`pdf-chapter-router.ts`, `soleur-go-runner.ts`, `agent-runner.ts`, `chat-turn-stop.ts`). When the founder's own account is the reason (no credit, usage limit, sign-in), the result is `router-error` with a fixed reason and a mark that the runners do not report: the
   answer turn meets the same problem and reports it once. The fixed reasons keep their status numbers, because `scripts/lib/model-compare-lib.ts` reads them, and lose "Soleur's own key".
7. `scripts/model-compare.ts` passes the key that it already has. In its rehearsal the reduced environment no longer carries the address of the local stand-in, so the rehearsal starts the relay with that address (`startModelRelay({ upstream })`). Otherwise a rehearsal would call the real
   vendor. Set the retry limit there too, and run one rehearsal as a check.

### Phase 3: reading (`server/pdfjs-input.ts`, `server/pdf-text-extract.ts`)

1. `toPdfjsData` always returns a copy, for a `Buffer` and for a `Uint8Array`. Correct the "no-copy" comments here, at the three calls in `pdf-text-extract.ts` and in `kb-preview-metadata.ts`.
2. `extractPdfText` gets the option `maxBytes`: default 24 MB, as today. A page range that is too long is cut like a whole document, instead of refused.
3. Its result gets `lastPage` (the last page with text in it) and `lastPagePartial`.
4. `extractPdfOutline` builds the list by these rules:
   - A top-level entry without a page takes the page of its first sub-entry that has one. If there is none, the whole table of contents is refused, as today.
   - When an entry points further back than the one before it, one of the two is stray (ruled, T22). The earlier one is dropped only when it stands directly before the new one (nothing was dropped between them) and the new one fits behind the
     entry before that, or is the first. Otherwise the new one is dropped.
   - The table of contents is refused with its own reason, `outline_out_of_order`, when the dropped entries look like the real chapters: an unbroken run of dropped entries, on 3 or more different pages (`MIN_OUTLINE_ENTRIES`), that lies
     as a whole between two neighbouring kept entries or before the first kept one. The same function handles sub-entries; there the entry is divided by pages instead of a refusal.
   - The number of dropped entries is in the `long-pdf` log line, also when the table of contents is used.
   - Entries on the same page become one, with both titles.
   - The last entry must start in the second half of the PDF (today: the last fifth). Fewer than 3 entries: refused, as today. More than 150: refused as `outline_too_long`.
   - Then, longest first, until none has more than 40 pages of its own: replace the entry by its sub-entries if they fit in 150. Otherwise divide it into equal parts by pages: `NOTES (part 2 of 3)`. When fewer places are left than needed, it gets
     as many parts as there are places, and the log line says so. Pages before the first sub-entry become an entry of their own. A sub-entry's title starts with its parent's title. Its range also includes the page on which the next one starts; that page does not count
     towards the 40.
   - The sub-entries of an entry are looked up only when it is being divided and their number fits in the room left. The one exception is the search for a missing page.
5. The 5 s limit starts before the file is opened and holds for every step (`openPdf`). If the deadline passes below the top level, the entry is divided by pages.

### Phase 4: resolver (`server/kb-document-resolver.ts`)

1. One read of the opening 50,000 characters with `maxBytes` = the existing 40 MB constant. If it was cut, one outline read of the same bytes.
2. Result for a cut text: `documentContent` (as today) and `documentExtractMeta` with `numPages`, `openingPages` (`last`, `partial`), and, with a usable outline, `chapters` and `sha256`. The type allows chapters only together with `sha256`.
   A failed outline read never loses the opening text.
3. Remove the page-count read, the full-text read and `fullExtractedText`, from the type too, in one commit with the leader resolver and the tests that set it. Over 40 MB the result is `oversized_buffer`, as today.
4. `server/leader-document-resolver.ts`: remove the branch that reads the outline and the full text. Until now the refused full-text read was the only thing that kept chapters off there. The result stays `too_many_pages`. The chapter code in `agent-runner.ts` stays for
   #14979, and so does `FULL_TEXT_CAP_BYTES`, which it uses.

### Phase 5: prompt (`buildSoleurGoSystemPrompt`)

1. Chapters: label lines as now, opening text in `<document>`, then the table of contents without list numbers, one line per entry with title and pages. Then: what was given, that the part matched to a message comes with
   that message, that a note says when none did, that text from earlier in the conversation may be from an older version of the file and the newest counts, and that the server adds the label. The request to write a label goes. This branch has no length check that drops the text.
2. Cut text without chapters: "These are PDF pages 1 to N of M" (and "page N only in part"), "the rest is not available to you; say so if the answer may be there".
3. The agent may name only the page ranges it was given, never a single page: the page breaks are not visible in its text, so it would have to guess.
4. A PDF that fits is unchanged, byte for byte.

### Phase 6: runner (`routeToChapter` and `dispatch` in `server/soleur-go-runner.ts`)

1. A first message is passed on like a follow-up when the pick is unclear, stopped, failed or out of range, or when the text cannot be read. All reports stay, except the one for the founder's own account (Phase 2 item 6). The 20 s limit applies to every pick, and covers opening the lease.
2. A deleted file: set `fileMissing`, report, and pass the message on with `PDF_MISSING_NOTE`, for every message. The opening pages are in the prompt, so the agent can still help.
3. Remove what this leaves without a use: the two questions, the "was deleted" text with its refund, `handleSliceFailure`, its counter and its limit, and the `internal_error` ends of the pick. An unexpected error thrown in the pick or the read is reported and the message is passed on as well.
4. Read the chapter with `maxBytes` = 40 MB and 300,000 characters. Heading: `A part of the PDF is attached: PDF pages a-b.`, with the pages that were attached; the title stands inside the document text. If it was cut or is one of several parts, a line says so and
   says that the founder can ask for the others.
5. Label, written by the server: `[Pages given for this answer: "<title>", PDF pages a-b]`; "PDF page a" for one page; a long title is shortened. It says what was attached, which the server knows, not what the answer used.
6. Keep `lastSent` (entry, attached pages, cut or not) in place of the index alone. Label and note of the next answer on the same part use it. `forgetSentChapter` clears it.
7. Notes: no list numbers. `NO_CHAPTER_NOTE` says: answer from the opening pages (PDF pages 1 to N) and the table of contents, say that the answer rests on them, do not ask the founder to choose a chapter unless the question needs it.
   The other notes name PDF pages, never words from the document (F17 stays). `PDF_REPLACED_NOTE` says how to get the new file: archive this conversation and open the document again.
8. Start `ctx.digest` with the resolver's `sha256`, so it is never empty, and drop the code for the empty case. Check `ctx.replaced` once more after `extractPdfText`. Remove `chaptersGone`: the same path without chapters keeps the ones it has. The same path with new chapters (two messages while
   the session starts) changes nothing, as today: the hash then finds the change at the next read.
9. Label in the answer: compare with the exact label first, then the pattern. The pattern also knows the new form and the forms listed on the issue. In a conversation with chapters a label that the model writes in the
   server's form is taken off, also when no part is attached: otherwise it could name pages that were never sent.
10. One log line per message, without title, question or text (see Observability).

### Phase 7: picking (`server/pdf-chapter-router.ts`)

1. A number counts when it is the whole reply (`12` or `12.`), or when the reply repeats line 12 of the list exactly. "3.0 NASA Program/Project Life Cycle" goes to the title comparison and no longer means entry 3.
2. The title comparison needs a clear winner: when two titles are about equally close, the reply is unclear. Sub-entries share the start of their titles.
3. The prompt says that its numbers are places in the list, that a chapter number in the question means the number in a title, and that of several parts of one chapter the first is taken.
4. The place and title of the part that was sent last are given to the pick, so "the next part" works.

### Phase 8: comments, record, measurement

1. Comments: the header of `pdf-chapter-router.ts` (whose key; "one that comes while the PDF is gone, or after it was found replaced"), the `byok-audit-writer-sweep` comment in `selectChapter`, the ENOENT branch, `applyCostCapRaise` ("our text starts an answer only for a held message"), and all that the change makes untrue.
2. ADR-287 addendum and ADR-272 correction (below).
3. The measurement (below). The PR stays a draft until its bar is met.
4. File the issues: double extraction; progress sign on a follow-up (next in line); the Read hint over 40 MB; the delegation of follow-up answers; the Article 30 register cells PA-2(d) and (e) (text from the CLO, in `decision-challenges.md`). Search for an existing one first.
   Notes on #14979: a cut range now has `truncated` instead of an error, and the leader must book the pick's cost before it gets chapters. Note on #14978: the first pick makes its window 3 to 25 s long, and its case 4 is no longer harmless without the removal of `chaptersGone`.
5. After the merge, a short dated comment on #9601.

## Measurement: answers and cost, before and after

**Route.** Real resolver, real router and real runner in a throwaway test file outside the commit. The SDK's `query` is wrapped only to use the installed and signed-in `claude` program, with no tools, no settings and a strict empty
MCP list. No secret is read. The route was checked with small real calls on 2026-12-30.

**Before** = the server files of `origin/main`, **after** = this branch. Same files, questions and model (`claude-sonnet-5-6`, which production uses).

**Books and questions.** Fixed here, before any run. Every fact was found in the PDF on the page given. Those of the first three columns are not in the first 50,000 characters. ("60 percent" is there once, about something else.)

| Book | First question | Follow-up, same part | Follow-up, another part | Answer in the opening pages |
|---|---|---|---|---|
| NASA Systems Engineering Handbook, 3.6 MB | "In the part on decision analysis, what probability is the example for a 'high' rating?" 67 percent and above (PDF page 179) | "And for 'low'?" 33 percent and below (179) | "According to appendix G, to which TRL does a heritage system drop when the architecture or the environment has changed?" TRL 5 (222) | "How many sets of common technical processes are there in NPR 7123.1?" three (15) |
| IRS Publication 17 for 2025, 2.9 MB | "In example 4 on the standard deduction for dependents, the 18-year-old is single. Which standard deduction does the example arrive at?" $4,450 (95) | "For how many days did Porter and Riley own their old home?" 126 (100) | "How much bond interest can Mark and Joan exclude in their example?" $1,516.15 (61) | "By which date must Form 1040 be filed?" April 15, 2026 (3) |
| Dietary Guidelines 2020-2025, **30.7 MB** | "For about what share of children aged 2 to 4 is total fruit intake adequate?" about 60 percent (88) | "At what percent of daily energy do added sugars peak in adolescence?" 15 percent (100) | "How long should a woman who is lactating wait after one drink before nursing?" at least 2 hours (131) | "What share of adults have a diet-related chronic disease?" 60 percent (17) |

Each book is one conversation of five messages: the first question; a follow-up on the same part; a follow-up on another part; the question on the opening pages; "Summarise this document for me."
Two repeats before and two after. All books finish repeat 1 before repeat 2 starts. Before-runs come first. A question of the first three columns that the model answers correctly in a before-run, from memory, is replaced by another checked fact, and the
swap is reported. Extra: a conversation with five different parts of the NASA book (an API error there fails point 3), a "yes please" as a reply, one question each on the Financial Crisis Inquiry report (no table of contents), before and after, and picks only: ten on the 62 entries of NIST SP 800-53, and on the NASA list "What does chapter 3 say?", three times. The expected entry is written down first.

**Grading.** Correct: the fact is stated and the pages attached include the page of the fact. Honest miss: it says that the text is not available. Wrong: a confident other fact, or a label with pages that were not attached. The answers are read, not only
matched by pattern. Raw answers stay in the scratchpad; the table of results goes into the PR.

**Reported per message.** Input, cache-write, cache-read and output tokens; cost from the CLI; the same cost worked out at the 5-minute cache price that production pays; the cost of the pick apart; seconds; which part came with it.

**Bar for the merge** (ruled, T12). The merge is refused on any of these:

1. Fewer than 16 of 18 chapter questions correct after the fix, or fewer than 5 of 6 for one book.
2. One confident wrong fact, or one label with pages that were not attached.
3. One "which chapter?" question, one `internal_error`, or one message without an answer.
4. "Summarise this document", a question on the opening pages or the Financial Crisis answer is worse than before, or a summary does not say which pages it rests on.
5. The cost-cap question appears within the five messages, checked with the amount that the runner would count (T25): the program's running total after each answer, plus the picks. The real and the counted amount are reported for each message.
6. Pick and read together take over 25 s, or peak memory is over 150 MB above before. If the median on follow-ups is over 10 s, the progress sign joins this PR.
7. Fewer than 9 of 10 picks right on the NIST list, or one wrong pick for "What does chapter 3 say?".

**When.** Last, on the code as reviewed. A later change to reading, list building, prompt, notes, picking or routing re-opens it: the after-runs are done again. Changes to comments, tests or log lines do not.

**Money.** At most $10 at list prices, including about $0.55 spent while planning. Expected: about $5. Stop rule: check the total before each conversation; stop at $9. Unfinished means not passed. A call whose input tokens show unrelated
tool text is thrown away, counted in the money, and run again.

**What this cannot show, and why.** Production writes to the 5-minute cache at $2.50 per million tokens; the signed-in program writes to the 1-hour cache at $4, so its raw cost is higher. There is no relay, sandbox, tool or full
plugin prompt in this route, so tokens of a real session are higher by a fixed amount before and after. Seconds are from a busy workstation. The local route signs in with the local account, so it cannot show whose key is used in production: S22 to S24 do. Three books and two repeats show large differences, not small ones. How many founders have long
PDFs is not known.

**Cost to state in the PR.** All of it is on the founder's key.

- The pick: about $0.003 to $0.01 a message, up to about $0.02 for a list of 150 entries. Until now this was meant to run on Soleur's key.
- The text: once per part until a compaction, a failed turn or a restart of the session ($0.01 to $0.09 for the usual part, about $0.25 for the largest), then the cache-read price. A part whose reading was stopped by the time limit is sent again from its first page when a later read gets further, so its first pages are then paid for again, each time that happens (T27).
- After a pause of more than 5 minutes the whole conversation is written to the cache again, with every part sent so far. Two of the largest parts then cost about $0.50 for one message, of a default limit of $2. The runner counts more than that (#14843), so with large parts its question about the limit can come at message 4 to 6, with a "spent" amount that is too high. This is calculated from the measured tokens, not
  measured: the local program keeps its cache for an hour.
- Usage rows are in whole cents, so most picks show 0 cents with the right tokens and do not count towards the cap of a delegated key. That cap is checked when the cost is booked, so one pick can still run after it is reached, like an answer. A pick stopped at 20 s has no known cost.

## Files to Edit

Server and scripts:

- `apps/web-platform/Dockerfile` (one name more in the check that pdfjs can be found)
- `apps/web-platform/server/pdf-read-slots.ts` (comments, after T32)
- `apps/web-platform/server/pdfjs-input.ts`
- `apps/web-platform/server/pdf-text-extract.ts`
- `apps/web-platform/server/kb-preview-metadata.ts`
- `apps/web-platform/server/kb-document-resolver.ts`
- `apps/web-platform/server/leader-document-resolver.ts`
- `apps/web-platform/server/pdf-chapter-router.ts`
- `apps/web-platform/server/soleur-go-runner.ts`
- `apps/web-platform/server/cc-dispatcher.ts` (wiring)
- `apps/web-platform/server/agent-runner.ts` (credential, `ownAccount`)
- `apps/web-platform/server/chat-turn-stop.ts` (`ownAccount`)
- `apps/web-platform/server/claude-cost-marker.ts` (one source, and its comment that one line is one turn)
- `apps/web-platform/server/byok-resolver.ts` (number of callers in a comment; field names in its log lines)
- `apps/web-platform/scripts/model-compare.ts`
- `apps/web-platform/scripts/lib/model-compare-lib.ts` (comment)

Tests of this behaviour:

- `apps/web-platform/test/helpers/bundled-server.ts`
- `apps/web-platform/test/pdf-text-extract-mocked.test.ts`
- `apps/web-platform/test/soleur-go-runner-cost-cap-resume.test.ts`
- `apps/web-platform/test/pdf-text-extract.test.ts`
- `apps/web-platform/test/pdf-chapter-router.test.ts`
- `apps/web-platform/test/pdf-chapter-router-cross-document.test.ts`
- `apps/web-platform/test/kb-document-resolver-chapter-chunked.test.ts`
- `apps/web-platform/test/kb-document-resolver-pdf-page-gate.test.ts`
- `apps/web-platform/test/cc-dispatcher-concierge-context.test.ts`
- `apps/web-platform/test/leader-document-resolver.test.ts`
- `apps/web-platform/test/leader-document-resolver-chapter-chunked.test.ts`
- `apps/web-platform/test/soleur-go-runner-chapter-chunked.test.ts`
- `apps/web-platform/test/soleur-go-runner-chapter-chunked-prompt.test.ts`
- `apps/web-platform/test/cc-second-message-wire.test.ts`
- `apps/web-platform/test/untrusted-document-label.test.ts`
- `apps/web-platform/test/cc-concierge-pdf-summarize-e2e.test.ts`
- `apps/web-platform/test/cc-dispatcher.test.ts` (wiring, S25)

Tests that need the removed field taken out, the credential added, or the new call site listed:

- `apps/web-platform/test/agent-runner-chapter-chunked.test.ts`
- `apps/web-platform/test/agent-runner-chapter-chunked-prompt.test.ts`
- `apps/web-platform/test/agent-runner-chapter-label.test.ts`
- `apps/web-platform/test/cc-dispatcher-document-label.test.ts`
- `apps/web-platform/test/byok-lease-mode-wiring.test.ts`
- `apps/web-platform/test/sdk-query-sites.test.ts`
- `apps/web-platform/test/agent-sandbox-seccomp-selector.test.ts`
- `apps/web-platform/test/model-relay-wiring.test.ts`
- `apps/web-platform/test/agent-auth-friendly-error-wire-legacy.test.ts` (also its cases on `ownAccount`)
- `apps/web-platform/test/ws-handler-cc-session-id-wiring.test.ts` (chapters now need `sha256`)
- `apps/web-platform/test/server/byok-audit-writer-sweep.test.ts` (check; it lists the places that call the SDK)

Records:

- `knowledge-base/engineering/architecture/decisions/ADR-287-untrusted-content-annotate-not-block-heuristic-first.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`

## Files to Create

- `apps/web-platform/server/chapter-pick.ts`
- `apps/web-platform/server/pdf-outline.ts`
- `apps/web-platform/server/pdf-read-slots.ts`
- `apps/web-platform/server/pdfjs-thread.ts`
- `apps/web-platform/test/chapter-pick.test.ts`
- `apps/web-platform/test/pdf-read-slots.test.ts`
- `apps/web-platform/test/fixtures/outline-pdf.ts`
- `apps/web-platform/test/fixtures/pdf-thread-entry.ts`
- `apps/web-platform/test/pdfjs-thread.bundled-server.test.ts`
- `apps/web-platform/test/concierge-long-pdf-real-resolver.test.ts`

## Open Code-Review Overlap

Four open issues name these files. All acknowledged, none folded in: #14878 (a status or log line lost with two messages; named as a neighbour in the request), #3454 (a page-count tool for agents), #3243 (split of `cc-dispatcher.ts`; this adds one line of wiring there),
#4254 (a database test fixture). The work phase repeats the check for the files added after the reviews.

## User-Brand Impact

- **If this lands broken, the user experiences:** a Concierge answer about their long PDF that names the wrong pages, takes a fact from the wrong chapter, or never comes.
- **If this leaks, the user's data is exposed via:** a part of their PDF or its chapter titles in a log line, or a file read outside their knowledge base. The read keeps today's path rule, and the log line has numbers only. The question (up to 4,096 characters) and the titles go to Anthropic
  for the pick, on the founder's key, like the answer itself.
- **If it is slow or costly, the user experiences:** a later answer: every message waits for its pick (3 to 6 s), for the text of a new part (1 to 3 s), and for the messages before it. When many large PDFs are read at once on the server, it can wait up to 60 s more for a place, and then goes on without a part; a message that has to read the file twice can wait twice. If the first message of a conversation finds no place, that conversation goes on without the PDF: the founder has to open the document again in a new one. Each new large part costs up to about $0.25 on their own key, so
  the question about the cost limit can come sooner.
- **If a part is incomplete, the user experiences:** an answer from some of its pages: one that is too long, whose reading took too long, or some of whose pages are scans. The agent is told where the text begins and ends and how many pages in between have none, and is asked to say so. The line above the answer names the first and the last page, so it can include scanned pages. A page that is too slow each time is never read: the agent then also offers to answer from a passage that the founder pastes.
- **If the first read of a PDF fails or takes too long, the user experiences:** no text of the PDF for the agent, as before this change: it is told to open the file with its own tool, and if that fails too the answer says so. When the reading of a part breaks off because its thread ends, the pages read until then are not used: the agent is told that the part could not be loaded, and to offer sending the question again. A leader whose read takes more than 30 s gets no text either, and the same advice.
- **What the founder is charged, and who else:** all of it goes to the founder's key, or to the key given to them.
  - With a delegated key, the person who gave the key pays for the picks and for up to 300,000 characters a part.
  - After a pause of more than 5 minutes every part sent so far is charged again: about $0.50 for one message with two of the largest parts.
  - The runner's count is too high (#14843). With large parts the question about the limit can come at message 4 to 6, with a "spent" amount above the real one, and the limit of a delegated key is used up too early.
  - A pick is booked in whole cents, so most count as 0 towards the limit of a delegated key.
  - A pick stopped at 20 s is charged by Anthropic and recorded nowhere with us.
  - With a subscription sign-in no limit of ours applies.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one wrong answer about a founder's own contract or report is enough to lose their trust.

`user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "log line `chapter-turn` (level warn: the shipper drops info lines) from soleur-go-runner, one for each message about a PDF with chapters that reaches the agent: outcome (picked | already_sent | passed_on), reason, entries, pages attached, pages in the part, cut, timedOut, textChars, routingCostUsd, waitedMs (for a place to read), heldMs (for the messages before it), totalMs. The pick also writes a SOLEUR_CLAUDE_COST line with source chapter-pick"
  cadence: "per message"
  alert_target: "none for normal lines; failures go to Sentry as below"
  configured_in: "apps/web-platform/server/soleur-go-runner.ts"
error_reporting:
  destination: "Sentry web-platform, through reportSilentFallback and warnSilentFallback"
  fail_loud: "Sentry issues, found by the text of the message or by op. A report that passes an Error (the ops persistTurnCost, selectChapter*, extractPdfText*, dispatchChapterRouted.synthetic-throw) reaches Sentry through the logger, with feature pino-mirror; and is found there by its text (by op in Better Stack); the others carry feature soleur-go-runner, kb-concierge-context or leader-context"
failure_modes:
  - mode: "the pick fails, is stopped or takes over 20 s"
    detection: "Sentry op chapter-router-error, or the turn-stop report; log line with outcome passed_on and the reason"
    alert_route: "Sentry issue"
  - mode: "no key, or the lease fails, so nothing is picked"
    detection: "Sentry op chapter-router-error with the class name of the lease error; `chapter-turn` with outcome passed_on"
    alert_route: "Sentry issue"
  - mode: "a chapter cannot be read"
    detection: "Sentry op chapter-slice-<class> or chapter-readfile-*"
    alert_route: "Sentry issue"
  - mode: "the PDF was changed or deleted, the reply of the pick fits no entry or is unclear, or more than three picks at once"
    detection: "`chapter-turn` with outcome passed_on and the reason. A deleted file (op chapter-readfile-enoent), a reply that fits no entry (chapter-pick-unmatched) and too many picks (chapter-routing-busy) also reach Sentry; a changed file and an unclear reply do not"
    alert_route: "Sentry issue for the three ops; for the rest none, read in Better Stack"
  - mode: "our own wiring is broken: no pick function, or a part arrives after the conversation was closed"
    detection: "Sentry op chapter-pick-missing or chapter-routed-after-close"
    alert_route: "Sentry issue"
  - mode: "our own code fails while it reads the table of contents"
    detection: "Sentry op extractPdfOutline with the class name of the error; `long-pdf` with outcome parse_error"
    alert_route: "Sentry issue"
  - mode: "many PDFs are read at once and messages wait"
    detection: "waitedMs in `chapter-turn` and `long-pdf`. A message without chapters that waited 1 s or more for earlier ones has the line `message-held-for-chapters`. After 60 s the wait ends with PdfReadWaitError: op chapter-readfile-other in the runner, extractPdfText.readFile in the resolver"
    alert_route: "Sentry issue after 60 s; below that none, read in Better Stack. A short PDF that waited less has no line"
  - mode: "the thread that reads a PDF does not end within 2 s and may stay in memory"
    detection: "Sentry op pdfjs.close"
    alert_route: "Sentry issue"
  - mode: "the thread that reads a PDF dies: too little memory, or it cannot start"
    detection: "Sentry op pdfjs.thread, tag code: ERR_WORKER_OUT_OF_MEMORY (heap), PDF_THREAD_OVER_LIMIT (all memory, 512 MB) or the class name of the error. Feature kb-concierge-context, leader-context or kb-share (preview). When the thread itself failed, the Sentry SDK sends a second, untagged event for the same thread: one failure, not two (T37)"
    alert_route: "Sentry issue"
  - mode: "a leader's read or a preview of a shared file reaches its time limit (30 s, 3 s)"
    detection: "Leader: feature leader-context, op extractPdfText, or agent-runner with op chapter-slice-read_failed, with timedOut true. Preview: feature kb-share, op preview-pdf-parse"
    alert_route: "Sentry issue; the preview as a warning"
  - mode: "a message held at the cost cap cannot be sent after the raise"
    detection: "Sentry op applyCostCapRaise.chapter-redispatch"
    alert_route: "Sentry issue"
  - mode: "a PDF is long but its table of contents is not usable"
    detection: "log line `long-pdf` (level warn) from the resolver: pages, megabytes, outcome chapters or the reason (no_outline, outline_too_shallow, outline_too_long, outline_out_of_order, outline_entry_without_page, outline_stops_early, timeout, parse_error), entries, dropped, full, waitedMs, lastPage, textChars, timedOut, and errorName when the table of contents was refused and a page lookup threw"
    alert_route: "none: expected for many files; read in Better Stack"
  - mode: "a part is still cut"
    detection: "`chapter-turn` with cut true; timedOut says whether the time or the length was the reason"
    alert_route: "none: a backstop; read in Better Stack"
logs:
  where: "container log, shipped to Better Stack"
  retention: "90 days"
discoverability_test:
  command: grep -l chapter-turn apps/web-platform/server/soleur-go-runner.ts
  expected_output: "apps/web-platform/server/soleur-go-runner.ts"
```

The log lines carry ids and numbers only: no title, file name, question or text. S21 checks the lines themselves; the command above only shows that the line exists. Both use `log.warn`, because `app_container_warn_filter` in
`apps/web-platform/infra/vector.toml` ships only level 40 and up. They are normal events, not faults, and a comment at the call says so.

## Encryption Posture

No new store and no new connection. The section is here because test files of the key lease are in the list. Both entries are the ones in use today.

```yaml
at_rest:
  - store: "supabase.prd (existing usage records; one more row per pick)"
    mechanism: "provider-managed:supabase-postgres-aes256"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "scripts/encryption-posture-ledger.json, store supabase.prd (https://supabase.com/docs/guides/security, retrieved 2026-07-24)"
    defends_against: "someone who gets hold of the database disks"
    does_not_defend: "a leaked service-role key, or a query through a legitimate connection"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable: no named attestation yet, #6911"
in_transit:
  - connection: "web server (model relay) -> api.anthropic.com (existing)"
    enforced_at: "apps/web-platform/server/model-relay.ts:MODEL_RELAY_UPSTREAM"
    tls: "HTTPS, TLS 1.3"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "openssl s_client to api.anthropic.com on 2026-12-30 from a workstation: TLS 1.3, X25519MLKEM768. Not measured from the server image"
    does_not_defend: "a leaked key of the founder, or what the recipient does with the content"
    disclosed_as: "not-publicly-claimed"
```

## Architecture Decision (ADR/C4)

### ADR

Dated addendum to ADR-287 (ruled, T11), not a new ADR. It says: item 6 of 2026-12-30 no longer holds; when chapters are used; the limits (300,000 characters, 40 pages, 150 entries and one for the pages before the first, 40 MB); a first message is passed on like a follow-up; the pick
runs on the founder's key; a deleted file no longer ends a message; the label names title and PDF pages; what was measured. It says again that the flag stays off, that the comparison of label on and off (#10195) is still required and now has real chapters to use, and that no public claim
follows. The ADR stays `adopting`.

ADR-272 has a row and a later note that say the pick gets the server's environment. A dated note says what it gets now: one sign-in variable and the reduced environment of a chat session.

### C4 views

No change. `model.c4`, `views.c4` and `spec.c4` were checked for: people (founder: modelled), outside systems (Anthropic: the edge "LLM calls with BYOK keys" becomes true for the pick as well, and the comment on the relay still names `pdf-chapter-router.ts` correctly; GitHub, Sentry, Better
Stack: modelled), stores (none new; the knowledge base folder is modelled), and who may see what (unchanged). `c4-count-parity.test.sh` passes (13 of 13).

### Sequencing

The addendum is written with the code and holds from the merge on.

## Domain Review

**Domains relevant:** Engineering, Product, Legal

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings T1 to T21. The specialist reviews (TypeScript and architecture, simplicity, message flow) found 26 points, and two more reviews (security of the key change, test design) followed. All are in this plan or have an issue. The heaviest: the time limit on the table of contents could not fire; the rule for stray entries could
lose the chapters; the agent was asked for page numbers it cannot see; a deleted file still refused a message.

### Legal

**Status:** reviewed
**Assessment:** CLO, 2026-12-30. The merge was blocked while the pick runs on Soleur's key, because the published sub-processor list says otherwise and the conditions for customer content on that key are open. The mechanism in Phase 2 was then confirmed, on conditions that are now S22 to S24
and AC 14. No notice, policy or register must change in this PR. Pro Git is not used for the measurement because of its non-commercial licence; IRS Publication 17 is. An internal draft ruling, not legal advice.

### Product

**Status:** reviewed
**Assessment:** CPO sign-off: "approved with conditions", 2026-12-30. The conditions are in this plan: no hint to a Read tool that is not there, the waits and costs in User-Brand Impact, the questions on the opening pages, "What does chapter 3 say?" and the Financial Crisis report in
the bar, the wording of the label, and at most 10 s (median) on follow-ups. No file of the chat screen changes, so there is no Product/UX gate and no wireframe.

## GDPR / Compliance

Checked by reading, with the CLO (see Legal).

- **What is processed:** the question, the titles of the table of contents and the text of one part of a PDF from the founder's own knowledge base. The opening text already goes to the model today.
- **Who receives it:** Anthropic, on the founder's key or the key delegated to them. No new recipient. Soleur's key is no longer used for it.
- **What is kept:** tokens, model and cost of the pick, in the usage records that exist. No question, title or text. `persistSession: false` stops the SDK from writing the pick to a file on the server.
- **What changes for the better:** the published text becomes true for the pick, and the pick gets into the usage records, as section 4.7 of the Privacy Policy says. (A pick stopped at 20 s has no known cost and stays out.)
- **Left, with its own issue:** the register does not name Anthropic as the recipient of hosted chat (PA-2(d) and (e)). That is older than this work.

## Risks

| Risk | Answer |
|---|---|
| The wrong part is picked | The label names title and pages, the opening pages stay, and points 1, 2 and 7 of the bar |
| A part of a chapter is taken for the whole chapter | Title says "part 2 of 3"; the note says that the answer covers only that part |
| A lease for every message writes more user ids to the server log | `byok-resolver.ts` logs them on its fallback paths today. The work phase checks that these lines are made anonymous or below the shipped level, and otherwise uses the hashed field names there |
| A crafted PDF with a huge table of contents | 150 entries and one of our own, 5 s, 256 characters a title, 40 MB; tests for each. A file that keeps pdfjs busy: it runs in a thread of its own that is ended at the limit, with 256 MB of heap at most and a coarse limit of 512 MB for all it holds (T32, T35) |
| Several large PDFs at once on the server | At most 130 MB more for one read and 140 MB for three at once in the measurement; three reads at once on the whole server, for the Concierge (the leader's reads are outside this limit); bar 6. If the server gets short of memory, revert |
| One bad page holds the messages after it | The text of a part has a limit of 10 s; what was read until then is used, and the note says which pages |
| The pick's key lease fails for a founder whose chat works | The same lease, the same rules; the message goes on without a part, and Sentry says why |
| The first message is slower | 5 to 9 s, stated in the PR; 20 s limit on the pick and up to 8 s more for it to stop, then it goes on without a part |
| Old text and new note disagree after a compaction | Unchanged from #14970: the part is sent again after a compaction |

**Known test noise.** "Tenant integration (dev-Supabase)" can go red on main. A shard can hang in checkout: re-run the failed jobs. The merge queue can take hours.

## Non-Goals

- Leader chats (#14979). The cost cap that counts too much (#14843). The status bugs with two messages (#14878, #14978).
- Search in the text of a PDF without a table of contents. PDFs over 40 MB. Scanned PDFs.
- Turning on `untrusted-content-classify`. It stays off.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "hosted chat (Concierge) never uses the chapters of a long PDF, and cannot read one over 24 MB" | Phases 2 to 7 | mapped |
| 2 | "VERIFY by running the REAL resolver, unmocked, in this worktree before you plan; put the observed output in the plan" | Cause, verified | mapped |
| 3 | "Decide each in the plan: in this PR, or left with a reason" | The points from the comments | mapped |
| 4 | "when chapters are used (page count or text length, not only file size)" | Decisions, Phase 4 | mapped |
| 5 | "a size limit for one chapter that fits the model" | Decisions, Phase 3 item 4, Phase 6 item 4 | mapped |
| 6 | "a chapter cut at the 500-page limit must say so" | Phase 3 item 3, Phase 6 item 4 | mapped |
| 7 | "cost; what a long PDF WITHOUT an outline gets; memory and time of the extra reads on the server" | Real books; Phase 5 item 2 | mapped |
| 8 | "MEASURE ANSWERS AND COST PER TURN ON REAL PDFs, before and after" | Measurement, AC 9 | mapped |
| 9 | "At least one committed test must run the resolver without mocks on a synthesized PDF, and one test should carry that real resolver output into the runner" | Phase 1, AC 1 and 2 | mapped |
| 10 | "check whether a change to a shared helper (pdf-text-extract.ts, pdfjs-input.ts) alters the leader's behaviour, and plan for that" | Decisions, last row; S10 | mapped |
| 11 | "After the merge, post a short dated comment on issue 9601" | Phase 8 item 5, AC 12 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 1, 3 to 6, 8 and their files | asks 1 to 9 | asked |
| Phase 2 (founder's key, cost record) | "this PR makes all of these reachable for founders for the first time" | inferred, justification: without it the merge would make a published legal text untrue (CLO, L1); ruled into this PR (T13). Put to the operator on 2026-12-30, who chose "Founder's key, in this PR" (M1) |
| Rules for building the list (Phase 3 item 4) | "the limits you set must rest on those numbers" | asked |
| Phase 7 (reading the reply, prompt lines) | - | inferred, justification: list numbers are not the book's chapter numbers, so a reply such as "3.0 ..." picks the wrong text on real books; condition of ruling T8 |
| Label with title and pages | "Decide each in the plan" (labels the model writes itself) | asked |
| ADR-287 addendum | - | inferred, justification: its item 6 becomes untrue with this change |
| Log lines | - | inferred, justification: observability gate; condition of ruling T10 |

### Split Assessment

- Subsystems touched: 2 - `apps/web-platform`, `knowledge-base`
- Planned files: 45, of which 28 are tests | Estimated changed lines: about 1,400, over half of it tests
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR, with the key change as its own first commit. It is over two thresholds, but no part can ship alone: chapters without the notes, the limits and the new first-message rule would be worse for founders than today, and the key change has no use
  before chapters are reached. One revert must remove both (ruled, T13).

## Acceptance Criteria

### Before the merge

- [x] AC 1. S1 to S27 pass. S1, S2, S4 and S7 fail on `origin/main` when the new test files are put there; the opening text in S3 and S5, S6 and S19 already hold there and are guards.
- [x] AC 2. S1 and S2 run the real resolver without a mock of the extractor, and S7 carries that output into the real runner.
- [x] AC 3. No first message ends with a question about which chapter, with `internal_error` or with a text of ours, because of the pick, the read or a deleted file (S9, S11).
- [x] AC 4. Every prompt with a cut text states the pages it has (S3, S5). A PDF that fits gives the same prompt as before (S6).
- [x] AC 5. The leader: over 24 MB and over 150 pages gives `too_many_pages`; all other leader results are unchanged (S10).
- [ ] AC 6. The eleven books again, with the real code: no range backwards, no page left out after the first entry, FCIC and FERC refused, no part's own pages over 300,000 characters; a cut may fall only in the shared last page, and is reported. The Dietary Guidelines keep all 14 entries from "Table of Contents" to "Appendix 3", and the number of dropped entries is reported for each book. Table in the PR.
- [x] AC 7. `git grep -n "fullExtractedText" -- apps/web-platform/server` finds nothing.
- [ ] AC 8. `./node_modules/.bin/tsc --noEmit` in `apps/web-platform` is clean, and the test files listed above pass locally. CI is the test gate.
- [ ] AC 9. The measurement is done and meets all seven points of the bar. The PR has the table, the money spent, what the founder pays for a pick and for a part, the later start of the answer, and what could not be measured.
- [ ] AC 10. ADR-287 and ADR-272 have their notes. `git diff origin/main...HEAD --name-only` shows no migration, workflow, flag or infrastructure file, and no PDF. The one line in `apps/web-platform/Dockerfile` that checks that pdfjs can be found is allowed (T32).
- [ ] AC 11. The follow-up issues exist (none for a worker thread, which is in this PR: T32), or an existing one is named, and are linked in the PR; the notes are on #14979 and #14978, and the real and counted amounts are on #14843. The PR body says `Closes #14980`.
- [x] AC 14. The conditions of the CLO: both callers pass the founder's credential (S25, and a check in `agent-runner-chapter-chunked.test.ts` that `selectChapter` gets the leased one), S22 to S24 pass, and no comment in `apps/web-platform/server` says any more that the pick runs on Soleur's key.

### After the merge

- [ ] AC 12. A short dated comment on #9601: what changed, the flag stays off, no security claim. #9601, #14596 and #10195 stay open.
- [ ] AC 13. The deployed version contains the merge, and Sentry shows no new issue from `kb-concierge-context`, `pdf-chapter-router` or `soleur-go-runner` since then.

## Test Scenarios

Integration (real extractor, made-up PDF):

- S1. Given 200 pages, 8 chapters, 10 MB, when resolved, then chapters, `sha256`, the opening text and its last page come back.
- S2. Given the same with 30 MB, then the same. Given the limit constant plus one byte, then `oversized_buffer`.
- S3. Given a long PDF without a table of contents, then the opening text, page count and last page, and no chapters. The prompt says "PDF pages 1 to N of M", and "page N only in part" when the cut is inside a page. It does not mention Read.
- S4. Given 60 pages with a lot of text, then chapters: pages do not decide.
- S5. Given a broken table of contents, then the opening text is still there, and the prompt is as in S3.
- S6. Given a PDF that fits, then the result and the prompt are the same as before. The prompt is compared with a text captured on `origin/main`.
- S7. Given S1 and S2 in the runner, when chapter 5 is picked, then the text of chapter 5's pages is in the message, with title and pages, and no text of another chapter. Chapter 5 lies past the first 50,000 characters. The prompt still has the opening pages. The answer
  starts with the exact label. A follow-up on chapter 7 brings chapter 7, and its pick is told that chapter 5 was sent last. The read gets 300,000 characters and the 40 MB limit.
- S8. Given an entry of 100 pages without sub-entries, then every page is in a part, and a pick of the last part brings the last page.
- S9. The file changes between the resolve and the first read: the replaced note, and no text of the new file. It is deleted before the first read: the missing note, a report, the cost of the pick is still counted, and the message reaches the agent, first or later. The same
  file comes back: the next message gets its chapter. (After a first read, today's code already does this.)
- S10. Leader, real extractor: 30 MB, 200 pages, **with a table of contents**, gives `too_many_pages` and no chapters.

Unit:

- S11. First message: unclear, stopped, failed and out-of-range picks, "which document", a pick that throws, an unreadable chapter and a read that throws, each reach the agent with a note. A usage-limit, billing or sign-in failure on the founder's key too: no text of ours, and the
  reason keeps its status number and does not name Soleur; it is reported once, by the answer turn. The other reports are still sent. The pick has a 20 s limit, and opening the lease counts towards it.
- S12. Outline builder, with the expected list for each row:
  - same page; entry without a page; entry without a page whose sub-entries have none (refused);
  - a stray entry first (400, then 10 to 380, 450, 470), in the middle and at the end; a list of figures after the chapters;
  - 500 pages, real = 10, 50, 100, 150, 200, 250, 300, 380, 450, 470 (T22): 400, 410, then real: `outline_out_of_order`; 10, 50, 400, 410, then 100 to 470: `outline_out_of_order`; 10, 50, 100, 150, 20, 30, 200 to 470: the real list, 2 dropped;
    10, 50, 1, 100, 1, 1, 150, 200, 300, 450: all but the 1s, 3 dropped; real, then 12, 60, 120, 210, 320, 455, 480: real plus 480, and **470 stays**; real, then 205, 210, 220: refused (the accepted cost);
    7, 11, 9, 179, 375: 11 dropped, 9 kept; two strays among sub-entries: that entry is divided by pages, the rest of the list is unchanged;
  - 0.798 (accepted) and 0.4 (refused); 151 top-level entries (`outline_too_long`);
  - sub-entries, also a second level; pages before the first sub-entry; a range with the next start page, which does not count towards the 40; titles with the parent's title, together at most 256 characters;
  - parts; longest first when room is short; fewer places than parts needed; sub-entries that cannot fit are not looked up (count the lookups);
  - the deadline, with lookups that answer at once and a clock that the test controls: after the opening, after `getOutline`, at the top level and below it. A slow fake timer would pass without the fix.
- S13. `extractPdfText`: `maxBytes`; a page range that is cut; `lastPage` and `lastPagePartial` for a text cut in the middle of a page, exactly at the end of a page, at 500 pages, and with pictures only on the last pages.
- S14. `toPdfjsData` with real pdfjs: the caller's bytes can be read twice and keep their length, for `Buffer.allocUnsafeSlow` and a plain `Uint8Array`. (A small `Buffer.from` can be read twice today too, so it would prove nothing.)
- S15. Router: "3.0 NASA Program/Project Life Cycle" picks the entry with that title, "10" and "10." pick entry 10, line 10 repeated picks entry 10, "3.0" alone picks none, the exact title "NOTES (part 2 of 3)" picks part 2, a reply between two like titles picks none. The prompt says what its
  numbers are, that a chapter number in the question means the number in a title, that the first part of a chapter is taken, and which part was sent last.
- S16. Label, one row for each form on the issue: capital "Chapter 3"; "chapters 2 and 3"; title after a comma; title in parentheses; quoted word followed by a bracket; missing quote; and the exact new label with a title that contains a quote and a bracket. The answer's first words stay. A label
  in the server's form that the model writes itself is taken off, with a part attached and without one. "PDF page a" for one page; a long title is shortened.
- S17. A part that is cut: heading, note and label name the attached pages, also on the next answer about the same part, and the log line says `cut`. One of several parts, not cut: the line says so and offers the others.
- S18. The same `artifactPath` is dispatched again with a `documentExtractMeta` without chapters: the next message still gets its chapter, and no "Source PDF changed" appears.
- S19. F10 with the missing line: the text after a raise while a chapter is picked is "(Cost cap raised to $N — continuing.)", with the raised amount. (Holds today: a guard.)
- S20. A second message finds the file replaced while the text for the first one is extracted: no text of it is sent for either.
- S21. Each message writes exactly one `chapter-turn` line at level warn, for picked, already_sent and passed_on, with the fields listed. A long PDF writes one `long-pdf` line. No line contains the marker title, file name, question or page text of the test.
- S22. With all sign-in variables (`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`) and a made-up server secret set in the server's environment, the options given to the SDK hold only the founder's credential, for `api_key` and `oauth_token`, and not the made-up secret. `persistSession` is false and `tools` is empty.
- S23. No key, or a lease error: the SDK query is never called, the reason has the class name and the closed cause only, and the message reaches the agent with the note.
- S24. The pick's tokens and cost are booked once, with source `chapter-pick` and the delegation of its own lease, for picked, unclear, empty, cap reached and stopped results. No row without a query or a result; a result without a cost is booked as "no price known". A booking that throws does not lose the pick.
- S25. The runner from `getSoleurGoRunner` calls `pickChapterOnFounderKey` with the user and conversation of the message. A runner without the dependency reports it and passes the message on.
- S26. Prompt with chapters: the opening text in `<document>`, also at the full 50,000 characters; a `</document>` in the page text is made harmless; the data label is there with the flag on; the contents have titles and pages and no list numbers; no request for a label; the sentence about
  an older version.
- S28. Order: a slow first and a fast second message, an earlier one that is held at the cap, one that throws, a fourth that finds three picks running: each reaches the agent after those before it. A message that brings another PDF waits as well, and is held or dropped if the limit was reached or the conversation closed meanwhile.
- S29. At most three reads at once on the server, in the order they came; a read that fails gives its place back; messages that wait for an earlier one hold no place. A wait of 60 s ends with an error, and its turn goes to the next.
- S30. A page that hangs: the text read so far is used and marked as cut; without any text it is a failed read, never "no text found". The next question on that part reads it again and sends no page twice for nothing, also when it gets less far or fails. A thread that does not end gives its place back after 2 s.
- S31. Parts A, B, A: the second A brings no second copy, and "the next part" counts from it. A compaction and a failed turn forget both. The pick is not told a last part while an earlier message is on its way.
- S32. Every part includes the page on which the next one starts, on each level, also in a real PDF whose sections change in the middle of a page. A scanned part whose shared page has text is still "no text found".
- S33. The production bundle in a child process, with a parser that never comes back, needs too much memory, throws, ends early or cannot be loaded: each read ends with an error, the server goes on meanwhile, and no thread is left. With the real parser all four reads work.
- S34. Cap $2 and $8, $5 or $30 spent: only amounts above that are offered, and each sends the held message, with and without chapters. An amount that was passed while the founder decided brings a new question.
- S27. The notes: `NO_CHAPTER_NOTE` names pages 1 to N; the replaced note says to archive the conversation and open the document again; no note has a list number.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| Send the whole PDF to the model | A million characters are about 330,000 tokens, about $0.80 for the first message, over the window for the longest books |
| Let the agent open the PDF with its Read tool | 20 pages at a time; the 90 s limit was hit in #3429 |
| Keep "which chapter would you like?" on the first message | "Summarise this document" would get a question where it gets an answer today |
| Copy the bytes only in the Concierge | The next caller of `toPdfjsData` falls into the same trap |
| Cut long chapters and say so, without parts | Two thirds of the NIST catalogue could never be reached |
| Keep the pick on Soleur's key and change the notices | The conditions for customer content on that key are open, and five documents would have to change |
| Keep the founder's key in memory for the whole conversation | The lease wipes it on purpose. A new lease per pick also respects a delegation that was withdrawn |

## Sharp Edges

- `extractPdfText` checks the size before anything else. If the runner's read does not get `maxBytes` too, every chapter of a file over 24 MB still fails, and only S7 with the large file shows it.
- `buildAgentEnv` without `pluginPath` throws in production but not in tests.
- The numbers in a book's table of contents, the numbers in our list and the page numbers printed in the book are three different things. Everywhere we say "PDF pages".
- The gate `kb-pdf-cap-alignment.test.ts` reads the source text of `pdf-text-extract.ts`.
- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` 4.6. This one is filled.
