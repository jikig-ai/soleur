# Decision challenges: #14806 task 1b.16

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| L1 form of the published text while the setting is absent and has no start date | operator (legal-risk) | Ruled by CLO agent, 2026-12-31: publish an advance notice without a date now, and the full rules in a later PR that states the start date - a dated text would become false, and the detailed rules describe a check that does not run yet (`clo-addendum-11.md`, answer 1) |
| L2 G1 and G2, which the brief asked for in this PR | operator (scope) | Departs from the brief: G1 and G2 are held for the start-date PR (task 1b.17). Ruled by CLO agent, 2026-12-31: published now they would loosen the erasure promise that is true today; text T of the ruling holds their content, corrected against the final code |
| L3 search-index sentences and the status-file sentence of DPD 5.3(a) | operator (legal-risk) | Ruled by CLO agent, 2026-12-31: publish both now - both are true with the setting absent |
| L4 status files in the GDPR Policy 5.3 and PP 8.1 and 4.7, beyond the sentence in DPD 5.3(a) | operator (legal-risk) | Ruled by CLO agent, 2026-12-31: add matching sentences - those sections otherwise promise a narrower manual export than the DPD (supplement, answer 2) |
| L5 release-note sentence on how to lower the risk of losing work (CPO condition 1) | operator (legal-risk) | Ruled by CLO agent, 2026-12-31: accepted, reworded - the save runs when the session closes, not after the reply, and can fail or be cut off (supplement, answer 1) |
| L6 the 18 wording points of the review panel (date of the keep rule, status files, conversation-resume record, pruning, PP 8.1 and 13, release note, blog post) | operator (legal-risk) | Ruled by CLO agent, 2026-12-31: ten fixes in this PR, three tasks for 1b.17, separate issues for W13 and W16, no change for W14 - `clo-addendum-11.md`, supplement 2; it is also the final read if applied exactly |
| T1 how staff provide the status files and the conversation-resume record on request | technical | Ruled by CTO agent, 2026-12-31: a runbook section now, a read-only tool in a separate issue - part of the facts can be read from the database and the logs without a server login, but nothing lists the files that exist |
| T2 the reminder to ask the CLO again by 2027-06-30 | technical | Ruled by CTO agent, 2026-12-31: three header lines in the runbook, read by `review-reminder.yml`, plus the date in the closing comment on #14806 - it files an issue on 2027-04-01 without a new script |
