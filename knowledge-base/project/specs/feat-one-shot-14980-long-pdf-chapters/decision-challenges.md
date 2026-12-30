# Decisions: #14980, long PDFs in the hosted chat

Technical forks were ruled by the CTO agent on 2026-12-30, in one spawn with two follow-ups (T3; T13 to T21 after the reviews). Legal points were ruled by the CLO agent the same day. The evidence is in the plan. The planner had listed the change of who pays for the pick as technical only; it was put to the operator as M1 before any code was written. T13 to T21 replace earlier rows where they differ: the pick's key in T2 and T10, the re-cut in T2, the opt-in for a cut range in T3, the visit limit in T4, and the latch in T9.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 when chapters are used | technical | Ruled by CTO agent, 2026-12-30: when the text was cut at 50,000 characters and the outline is usable; the runner's read gets the same 40 MiB limit, and the extractor returns the last page - file size was never the right signal |
| T2 a first message with no part picked, or a failed pick or read | technical | Ruled by CTO agent, 2026-12-30: pass it on with a note, like a follow-up; keep every report; reword the note - the pick runs on Soleur's key, so an outage of our account would otherwise end founders' first messages |
| T3 limits of one part | technical | Ruled by CTO agent, 2026-12-30: 300,000 characters, 40 pages, 150 entries; longest first; sub-entries, otherwise parts by pages; a cut is a logged backstop - a cut alone is a dead end (this replaces 60 pages in the first answer) |
| T4 repairs of the outline builder | technical | Ruled by CTO agent, 2026-12-30: all in scope, with a time and visit limit on the walk; rerun the eleven PDFs - each fault gives a founder a wrong or missing chapter on a real book |
| T5 file size limit | technical | Ruled by CTO agent, 2026-12-30: keep 40 MiB - three reads can run at once in one conversation, so a higher limit is a separate decision |
| T6 long PDF without an outline | technical | Ruled by CTO agent, 2026-12-30: opening pages plus the pages it has and has not, taken from the last page included |
| T7 where to copy the bytes | technical | Ruled by CTO agent, 2026-12-30: in `toPdfjsData`, for both input types; the leader test expects `too_many_pages` - a copy only in the Concierge leaves the trap for the next caller |
| T8 label and list numbers | technical | Ruled by CTO agent, 2026-12-30: title and attached PDF pages, no list numbers in prompts; the router accepts a number only as the whole reply |
| T9 the points in the comments | technical | Ruled by CTO agent, 2026-12-30: in: hash, extra replaced check, note wording, F10 line, comments, labels; left: double extraction and progress sign (one issue each, the progress sign next), latch |
| T10 rollout | technical | Ruled by CTO agent, 2026-12-30: no flag, plain revert; needs the measurement bar, log lines without document text, a check of our disclosures by the CLO, and the cost on Soleur's key stated in the PR |
| T11 record | technical | Ruled by CTO agent, 2026-12-30: dated addendum to ADR-287 that corrects item 6 |
| T12 bar for the merge | technical | Ruled by CTO agent, 2026-12-30: seven points, see the plan; "before" first; unfinished is not passed |
| T13 the pick's key | technical | Ruled by CTO agent, 2026-12-30: a new lease of the founder's key for each pick in `server/chapter-pick.ts`, given to the runner as a dependency; in this PR, as its own first commit - keeping the key on the session would defeat its wiping, and one revert should remove both |
| T14 environment and record of the pick | technical | Ruled by CTO agent, 2026-12-30: `buildAgentEnv` plus the relay, `persistSession: false`, one usage row per pick with source `chapter-pick` (the source is only in the log line, found later by the security review); remove `ownAccount` - today no usage row is written at all |
| T15 cut PDF without chapters | technical | Ruled by CTO agent, 2026-12-30: name pages 1 to N of M, no word about Read - the image has no `pdftoppm`; over 40 MB is unchanged and gets an issue |
| T16 a restart that loses the document | technical | Ruled by CTO agent, 2026-12-30: an issue, both routes - short PDFs have it too (it exists already: #14978, cases 2 to 4) |
| T17 a second resolve without chapters | technical | Ruled by CTO agent, 2026-12-30: remove `chaptersGone` - the hash finds real changes |
| T18 several parts of one chapter | technical | Ruled by CTO agent, 2026-12-30: the pick takes the first part and is told the part sent last - our own note offers "the next part" |
| T19 attached pages, old text, replaced note, cost after a pause | technical | Ruled by CTO agent, 2026-12-30: store the attached pages; one fixed line on older text; "archive this conversation and open the document again"; calculate the cost after a pause |
| T20 deleted file | technical | Ruled by CTO agent, 2026-12-30: pass every message on with the missing note - the opening pages are still in the prompt |
| T21 simpler parts | technical | Ruled by CTO agent, 2026-12-30: no switch for a cut range, no visit counter, no second cut, no outline branch in the leader resolver; the agent names only page ranges - it cannot see page breaks |
| T22 a stray entry in the table of contents | technical | Planner's choice inside ruling T4, not put to the CTO again: drop the one entry that does not fit. The reviewer's "longest rising run" was tried on the eleven books and lost the chapters of the Dietary Guidelines |
| L1 disclosures for the pick | operator (legal-risk) | Ruled by CLO agent, 2026-12-30: no merge while the pick runs on Soleur's key; the mechanism of T13 and T14 is confirmed; no notice, policy or register changes in this PR |
| L2 book for the measurement | operator (legal-risk) | Ruled by CLO agent, 2026-12-30: not Pro Git (non-commercial licence); IRS Publication 17 - this also replaces the CTO's suggestion in T12 |
| L3 Article 30 register | operator (legal-risk) | Ruled by CLO agent, 2026-12-30: own issue, not blocking: "Article 30 register PA-2(d) does not name Anthropic as recipient of hosted-chat content sent under the founder's or a delegated key, and PA-2(e) says 'No transfer of message bodies or attachment bytes'; correct both cells and check the published notices for the same gap." |
| M1 founders pay for the pick (see T13, L1) | operator (money) | Operator, 2026-12-30: "Founder's key, in this PR". Authorises: the call that picks a chapter runs on the founder's or delegated key, about $0.003 to $0.02 a message, and is added to the scope of #14980. No stored key, secret or setting is changed |
| P1 wording of the label | taste | CPO: `[Pages given for this answer: "<title>", PDF pages a-b]`, not "Answering from" - the server knows what it attached, not what the answer used |
| P2 waiting time on follow-ups | taste | CPO: the progress sign may come in a later PR if the median pick and read on follow-ups is at most 10 s; otherwise it joins this one |
