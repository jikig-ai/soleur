# Tasks: keep the chapter text of a long PDF on follow-up questions (#14871)

Plan: `knowledge-base/project/plans/archive/20261230-134238-2026-12-30-fix-concierge-long-pdf-followup-chapters-plan.md`

## 1. Failing tests

- [x] 1.1 Helper in `soleur-go-runner-chapter-chunked.test.ts`: document fields on the first message only, record the SDK input stream
- [x] 1.2 Cases F1 to F8
- [x] 1.3 Wire case in `cc-second-message-wire.test.ts`; busy-check row in `cc-dispatcher-warm-reclone-storage-notice.test.ts`
- [x] 1.4 Run the first two files on the unchanged runner; keep the output as the "before" evidence

## 2. Runner (`apps/web-platform/server/soleur-go-runner.ts`)

- [x] 2.1 `followUp` and `chaptersGone`; pass it to routing and to the release after a cap raise
- [x] 2.2 One pass-on step: AMBIGUOUS, routing error, index out of range, failed extraction, failed read; fixed note for the last two; shared parking helper; check `state.closed` first; `cost-cap-hit` keeps the larger total
- [x] 2.3 `lastSentIndex`: skip, set at push, reset on `compact_boundary` and on a failed turn
- [x] 2.4 `sentChapters` in place of `activeChapter`; `handleResultMessage` takes its `sent` list from it; filled in `pushStructuredUserMessage`, emptied only by settling
- [x] 2.5 `warmQueryStateIsIdle` counts a message being routed (`Pick` type, `idleState` in its test)
- [x] 2.6 `readKbFile` with `kbRoot`; no context and no path comparison without `workspacePath`; move the read mock in the two runner test files
- [x] 2.7 Comments in the runner, `pdf-chapter-router.ts` and `ws-handler.ts`
- [x] 2.8 Run the touched test files, at most two at a time; type check

## 3. Record

- [x] 3.1 ADR-287 addendum 2026-12-30
- [x] 3.2 PR body: before and after tables, cost table with assumptions, cap note; `Closes #14871`, `Ref #9601`, `Ref #10194`
- [x] 3.3 New issues: cold start without document fields (#14978); the leader's equivalent read (#14979). Comments on #14878 and #14843
- [ ] 3.4 CI's required `test` check green on the pushed head

## 4. After the merge

- [ ] 4.1 Sentry read of the ops named in AC15, result on the PR
- [ ] 4.2 Short dated comment on #9601
