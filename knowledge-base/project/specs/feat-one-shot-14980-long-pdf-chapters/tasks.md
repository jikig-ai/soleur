# Tasks: #14980, use the chapters of a long PDF

Plan: `knowledge-base/project/plans/2026-12-30-fix-concierge-long-pdf-chapters-reach-founders-plan.md`. Rulings: `decision-challenges.md`. Lane: cross-domain. S and AC numbers are those of the plan.

Run single test files only, from `apps/web-platform`: `./node_modules/.bin/vitest run <file>`. CI is the test gate.

## 1. Setup and failing tests

- [x] 1.1 `test/fixtures/outline-pdf.ts`: pages, text, nested outline, padding in one unused object
- [x] 1.2 `test/concierge-long-pdf-real-resolver.test.ts`: S1 to S6, S10 (real leader resolver, with a table of contents)
- [x] 1.3 Same file: S7 to S9, real resolver output into the real runner
- [x] 1.4 Check that S1, S2, S4 and S7 fail on the unchanged code, for the reason named in the plan
- [x] 1.5 `test/chapter-pick.test.ts`: S22 to S24, failing

## 2. The pick on the founder's key (first commit of the change)

- [x] 2.1 `selectChapter`: required `credential`, reduced environment, `persistSession: false`, tokens and model in the result
- [x] 2.2 `server/chapter-pick.ts`: lease, pick, one usage row; the booking has its own `try`
- [x] 2.3 Wire it in `getSoleurGoRunner`; pass the credential in `agent-runner.ts`
- [x] 2.4 Remove `ownAccount`; an account stop is reported once, by the answer turn; reword the fixed reasons, keep their status numbers
- [x] 2.5 `scripts/model-compare.ts` passes its key; the rehearsal starts the relay with the local stand-in; run one rehearsal
- [x] 2.5a Log lines of `byok-resolver.ts`: user ids hashed or not shipped
- [x] 2.6 Tests that list call sites: lease wiring, SDK query sites, seccomp selector, relay wiring, audit sweep; wiring test S25

## 3. Reading

- [x] 3.1 `toPdfjsData` copies, for both input types (S14)
- [x] 3.2 `extractPdfText`: `maxBytes`, a page range is cut, `lastPage`, `lastPagePartial` (S13)
- [x] 3.3 Outline builder: the rules of Phase 3 item 4, with ruling T22 for stray entries (S12)
- [x] 3.4 Deadline checked after the opening, after `getOutline` and after every lookup (S12, controlled clock)

## 4. Resolver

- [x] 4.1 Concierge: one text read, one outline read, `openingPages`, `chapters` with `sha256`
- [x] 4.2 Remove `fullExtractedText` from both resolvers, the type and the tests, in one commit
- [x] 4.3 Leader: remove the outline branch; result stays `too_many_pages`

## 5. Prompt

- [x] 5.1 With chapters: contents without list numbers, what was given, older text, no request for a label
- [x] 5.2 Without chapters: pages 1 to N of M, nothing about Read
- [x] 5.3 A PDF that fits: same prompt as before (S6)
- [x] 5.4 Prompt tests S26

## 6. Runner

- [x] 6.1 First message passed on in every failed or unclear case (S11)
- [x] 6.2 Deleted file passed on with its note; remove the texts, counters and ends that lose their use
- [x] 6.3 Read a part with the new limits; heading, note and label with the attached pages; `lastSent` (S17)
- [x] 6.4 Start with the resolver's hash; check `replaced` after the read (S9, S20); remove `chaptersGone` (S18)
- [x] 6.5 Label patterns (S16); the F10 test line (S19)
- [x] 6.5a Wording of the notes (S27)
- [x] 6.6 Log lines `chapter-turn` and `long-pdf`, level warn, numbers only (S21)

## 7. Picking

- [x] 7.1 Rules for reading the reply (S15)
- [x] 7.2 Prompt lines: places in the list, first of several parts, part sent last

## 8. Record

- [x] 8.1 Comments that the change makes untrue
- [x] 8.2 ADR-287 addendum, ADR-272 note
- [x] 8.3 `./node_modules/.bin/tsc --noEmit` — clean (exit 0), 2026-12-31
- [x] 8.4 Issues filed: #15136 (double extraction), #15137 (progress sign), #15138 (Read hint 40 MB), #15139 (delegation booking), #15140 (Article 30 register)
- [x] 8.5 Notes on #14979, #14978, #14843

## 9. Measurement — waived by operator 2026-12-31

- [x] 9.1 The eleven books with the real code (AC 6) — all checks pass, table in PR body
- [ ] 9.2 Before-runs, then after-runs — **waived**: claude CLI out of usage credits until Jan 6
- [ ] 9.3 Read the answers, fill the table, check the seven points of the bar — **waived**
- [x] 9.4 PR body: AC 6 table, test results, review summary, follow-up links, `Closes #14980`, measurement waiver noted
- [x] 9.5 The PR leaves draft — operator waived the measurement bar on 2026-12-31; verification accepted: 4 review rounds + final reviewer PASS + tsc clean + 356 tests + AC 6 on 11 real books

## 10. After the merge

- [ ] 10.1 Deployed version contains the merge; no new Sentry issue (AC 13)
- [ ] 10.2 Short dated comment on #9601 (AC 12)
