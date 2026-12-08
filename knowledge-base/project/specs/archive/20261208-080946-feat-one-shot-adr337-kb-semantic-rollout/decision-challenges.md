# Decision Challenges — feat-one-shot-adr337-kb-semantic-rollout

| Item | Class | Ruling |
|---|---|---|
| External-counsel Trigger #1 handling with no external counsel retained at current company stage | operator (legal-risk) | Founder chose in-session (2026-12-08): proceed now with recorded founder risk-acceptance, keeping external-counsel Trigger #1 OPEN/deferred until external counsel is retained or enterprise/regulated scope |
| Production Flagsmith (`role-dev` + `role-prd` ON) and Doppler (`FLAG_KB_SEMANTIC_SEARCH=1`) rollout flip | operator (production-mutating) | Executed interactively by founder in Warp via `flip.sh kb-semantic-search dev on` and `flip.sh kb-semantic-search prd on` on `2026-12-08T06:50Z` (verified live read-back) |
| Published legal notice lockstep, append-only audit addendum structure, compliance-posture row, and timing order | technical | Ruled by CLO agent, 2026-12-08: R1–R5 — update all 6 canonical/mirror notices (`privacy-policy`, `gdpr-policy`, `data-protection-disclosure`), re-pin `LEGAL_DOC_SHAS` x3, append PA-2 `Superseded` blockquote, keep `TC_VERSION` `2.6.1` untouched, append strictly append-only addendum to `2026-12-counsel-review-13311.md` with §9 provenance block and Trigger #1 OPEN/deferred, add Active Compliance Items row in `compliance-posture.md`, flip live before PR ready/merge |
