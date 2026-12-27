# Decision Challenges: #12158 last cleanup PR, step 3 of 3 (Ref #12158, Ref #10390)

Branch `feat-one-shot-12158-last-cleanup`, draft PR #14793. Written during planning, 2026-12-27. Still in force and not re-opened: the CTO rulings on #12158
(comments 7967544516, 7990127342, 8035344645, 8036471455) and the rows of the four archived files for PRs #14562, #14647, #14686 and #14722.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Q1 Merge class of this PR | technical | Ruled by CTO agent, 2026-12-27: an ordinary merge, no typed go, if the five merge conditions in the plan all hold; if one fails, the owner's go is needed; after the merge the push apply must read 0/0/0 in both stages, else stop and report and never re-run an older apply - both addresses are out of config and state, run 52068351369 planned "No changes" with both lines present, and without the ack the destroy guard refuses an ordinary delete. Dissent: condition 2 was loosened, and the merge also runs the SSH stage. |
| Q2 `INTENDED_DESTROYS` | technical | Ruled by CTO agent, 2026-12-27: delete only the two arm entries, keep the structure, G4f and mutant g4-15, add nothing - mutants g4-6 and g4-7 depend on `ghcr_read_token`, and the `fr_s2_probe` pair belongs to #13946; census 973/0 in a scratch clone with g4-15 still red. |
| Q3 `A12-arm-token` | technical | Ruled by CTO agent, 2026-12-27: a permanent ban with no exception, exactly one new mutant that puts the secret's `-target` line back, `MIN_ASSERTIONS` 87 to 88, header and OK message corrected - trial 88/0, and with the exemption restored only the new row failed. Dissent: the ban does not match `doppler_service_token.inngest_arm_write`; acceptable, because the preflight suite refuses its declaration. |
| Q4 Which stale comments belong here | technical | Ruled by CTO agent, 2026-12-27: include the #12738 probe header and its comment in `test-all.sh`, three passages in the two runbooks and one comment in `inngest-host-replace-preflight.test.sh`; exclude `inngest-arm-write-token.tf` (its probe remark is noted on #12158 for the next PR that edits the file) and the ADRs - this PR makes the included ones false. Dissent: one dangling `.tf` comment stays, and the preflight edit also starts `mint-inngest-bootstrap-tag.yml`, expected `noop`, to be read after the merge. |
