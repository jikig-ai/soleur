# Decisions: Inngest system-disk ledger row (#8620, #14388)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Encrypt the Inngest system disk, or record why not | technical | Ruled by CTO agent, 2026-12-22: (confirms the 2026-11-07 ruling on #8620) record why not, in a narrow PR separate from #8626 - no mechanism exists and no unlock route available today is acceptable. |
| Ledger row id and catalogue entry | technical | Ruled by CTO agent, 2026-12-22: `inngest.baked_credentials_on_host`, no `non_iac_stores` entry - same shape as its two sibling rows; lint passes. |
| What the time-boxed exception covers | technical | Ruled by CTO agent, 2026-12-22: presence of the credentials on the disk, the passphrase included; reach to the store is recorded without expiry on the LUKS row as "recorded", never "accepted". |
| Tracker for the unmeasured Doppler fallback file | technical | Ruled by CTO agent, 2026-12-22: #14370, not #14371 - #14371 is git-data only; #14370 owns the image and the replace. |
| Row expiry | technical | Ruled by CTO agent, 2026-12-22: 2027-03-13 - inside the 90-day cap, one week after the git-data row. |
| Correct the stale passphrase-writer and key-copy claims in this PR | technical | Ruled by CTO agent, 2026-12-22: yes, in the LUKS row and PA-13 (g)(13) - otherwise the new row contradicts both; the CLO agent ruled the same on the register text. |
| Register text, PA-14 (f) marker, audit file | technical | Ruled by CLO agent, 2026-12-22: D3 text as rewritten; marker on PA-14 (f), none on PA-21 or PA-22; audit file required; no public disclosure needed. |
| Owner's written acceptance before merge | technical | Ruled by CLO agent, 2026-12-22: not needed - the PR records an existing risk and adds none; records must say "open, not accepted". Ruled again on the final diff; a "needed" ruling there stops the merge. |
| Owner's acceptance of the residual itself | operator (legal-risk) | Open, not blocking this PR; due by 2027-03-13. The sentence to put to the owner is in `knowledge-base/legal/audits/2026-12-counsel-review-14388.md`, section "Owner acceptance". |
| Take the passphrase off the disk with a post-network reopen | technical | Ruled by CTO agent, 2026-12-22: out of this PR's scope, stays with #8620 - it needs a `user_data` change. CTO dissent on record: this is the real fix for that part. |
| Wording changes after the independent fact check | technical | Ruled by CLO agent, 2026-12-22: (second round) two confirmed, three corrected, all applied - owner acceptance still not needed before merge. |
| Shorten D1 and D2 by moving repeated sentences | taste | Declined: the brief asks for the joint-seizure exposure to be stated plainly, and both texts are ruled. The CLO may trim at diff review. |
| Diff review of the committed records | technical | Ruled by CLO agent, 2026-12-22: approved with changes C1 to C3, then T1 to T4 on the code-review edits, all applied; the owner's written acceptance is not needed before merge and is needed by 2027-03-13 - the PR records an existing risk as open and adds none. |
