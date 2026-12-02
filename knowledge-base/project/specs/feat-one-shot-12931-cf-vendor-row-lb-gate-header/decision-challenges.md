# Decision challenges: feat-one-shot-12931-cf-vendor-row-lb-gate-header

Plan: `knowledge-base/project/plans/2026-12-02-docs-cloudflare-vendor-row-lb-gate-header-plan.md` (Ref #12931).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Wording "same DPA" when the zone now sits on a different Cloudflare account | technical | Ruled by CLO agent, 2026-12-02: not approved as worded; use "same processor (Cloudflare, Inc.) and the same standard Self-Serve terms, DPA and transfer mechanism" and state that the 2026-03-19 verification was made on the legacy account and has not been repeated for the Soleur account - the Self-Serve agreement and its DPA are accepted per account; no new disclosure obligation |
| Is Load Balancing "now in use" (new) or moved? | technical | Ruled by CLO agent, 2026-12-02: moved, not new - the legacy account was billed for Load Balancing from 2026-10-31 (expenses.md) and ADR-329 lists a legacy pool and monitor left behind; both markers say it moved to the Soleur account |
| Marker placement vs the #13199 P6 R2 boundary | technical | Ruled by CLO agent, 2026-12-02: boundary respected - marker A sits after `Global CDN`, marker B after `TLS termination + DDoS protection.`, both before and apart from the R2 text, and neither mentions R2 |
| Follow-up: confirm the Soleur Cloudflare account is held by the same controller and that Self-Serve terms and DPA were accepted on it | technical | Ruled by CLO agent, 2026-12-02: non-blocking; work phase tries a read-only check, otherwise files a tracking issue (plan Phase 4) |
| Gate wording: "only refuses a weight above 0" vs the rotation term | technical | Ruled by CTO agent, 2026-12-02: "refuses a serving weight above 0, or serving-rotation membership, unless Conditions A and B hold; it does not refuse pool membership at weight 0" - the top guard passes only on weight 0 AND not in rotation |
| Gate comment scope: header lines 2 and 11-14 only (A), whole header (B), or whole header plus body comment 170-171 (B+) | technical | Ruled by CTO agent, 2026-12-02: B+ - lines 21-25, 32-41 and 170-171 went stale with the same event; a partial fix leaves the file contradicting itself; still comment-only with no behaviour change |
| Keep "anti-pooling" as a former name on line 2 | technical | Ruled by CTO agent, 2026-12-02: keep it as "(named the anti-pooling gate before 2026-12-02)" - ADR-143, ADR-263, the 9372 runbook, a post-mortem and web-platform-release.yml still use the old name |
| Two accuracy edits to the CTO's draft comment text ("routed no traffic" and "one var change makes it serve") | technical | Applied by the planner as accuracy fixes, not a new ruling: "at weight 0, which Cloudflare documents as no pool traffic" (ADR-068 addendum 2026-11-29, weight 0 is not a wall) and "its weight is one variable away from serving" (the push apply excludes the LB trio per the cloudflare-lb.tf header); the CTO's B+ decision and risk point are unchanged |
| Register `last_reviewed:` frontmatter bump | taste | Not made - it keeps the register diff to one line and minimises conflict with draft PR #13387 |
| Reviewer P3: trim marker A to the move, Load Balancing and the no-new-processor statement | taste | Declined: the CLO agent approved the caveat sentences (Q1/Q2) as required for truthfulness, and the planner does not override a legal ruling on wording |
| Reviewer P3: limit lines 37-42 to the stale words ("pools" to "serves"), dropping "owed now" and "no longer bounded by Phase 6" | technical | Declined: these are the CTO agent's ruled text (Item 4, 2026-12-02), which surfaces a real ongoing gap (#6480) rather than stale wording |
| Reviewer P2: "pooling" still means serving at gate lines 173, 183-184 and 371 | technical | Applied as a mechanical consistency fix within the CTO's B+ scope: one definition sentence in the WHY block ("pooling" means weight above 0 or in rotation, never weight-0 membership) instead of editing three more body comments |
