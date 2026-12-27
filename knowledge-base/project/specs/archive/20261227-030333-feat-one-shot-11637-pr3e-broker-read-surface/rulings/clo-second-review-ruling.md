# CLO ruling, 2026-12-27: legal wording after the second review

Read at the trial merge `c6ecb6b0a4` (PR #14745 merged with PR #14747). The edits were applied word for word. This is not the attestation.

| Finding | Ruling | Applied to |
|---|---|---|
| LC-1 register entry for the egress gateway log | Ruled by CLO agent, 2026-12-27: amended - the raw log is recorded in PA-2 and PA-8, and PA-37 is only the database summary, with fewer fields and a reader the notice left out. | notice 1.2 item 3; memo section 18 item 2 |
| LC-2 the change lists leave out what the hook and the configuration file hold | Ruled by CLO agent, 2026-12-27: accepted - the item is new in `b11-v3` and concerns data about the session. | notice history; LIA section 9 |
| LC-3 "ids, status and hashes only" | Ruled by CLO agent, 2026-12-27: amended - corrected by a dated marker, not in place, because the sentence belongs to PR #14747. None of the replies carries the body text. | memo section 15 item 2; ADR-325 #13872 item 1 |
| LC-4 the frozen table also has three rows of PR #14747 | Ruled by CLO agent, 2026-12-27: accepted. | memo section 18 item 6 |
| LC-5 `b11-v1` as the pinned version | Ruled by CLO agent, 2026-12-27: amended - one marker for both steps, named in three lists. | memo section 16 item 4, section 18 opening; `compliance-posture.md` |
| LC-6 frontmatter list | Ruled by CLO agent, 2026-12-27: accepted. | memo frontmatter |
| LC-7 one copy of a Git LFS file per extension | Ruled by CLO agent, 2026-12-27: amended - reused only while its checksum matches. | memo section 18 item 3 |
| LC-8 `b11-v2` read as current in ADR-325 | Ruled by CLO agent, 2026-12-27: accepted - two markers, and the amendment names the places it marks. | ADR-325 |
| Refusal lines without a limit | Ruled by CLO agent, 2026-12-27: no objection, with three conditions. | plan `failure_modes`; #13946 |

**Conditions for the refusal lines.** (1) The entry says that only the Sentry warning is limited (10 minutes, `VEND_REFUSAL_REPORT_TTL_MS`) and that every refusal writes its own line to Better Stack, kept 90 days. (2) It is an item on #13946 to decide before the first flag-on. (3) A later limit that drops, merges or samples the line goes to the CLO first, because the line is the record of a refusal and the notice describes it.

**Before the merge.** `b11-v3` may not be edited after PR #14745 merges; a later change needs `b11-v4`. The notice version test and the legal lint gates run again on the new head. The attestation is owed on the final head and checks these strings.

**The word "also" in LC-3.** Ruled by CTO agent, 2026-12-27: amended by one word in ADR-325 ("the other replies also hold ..."), because the create reply also carries the approval id and status; the other three edits of ADR-325 are confirmed as written. Ruled by CLO agent, 2026-12-27: accepted in the memo too - the first wording replaced the old list by mistake, and the conclusion stands.
