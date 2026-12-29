# Decision challenges: legacy Cloudflare charge reminder (#13198)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Probe shape: unconditional exit 5 or ledger-aware; own date guard | technical | Ruled by CTO agent, 2026-11-30: unconditional exit 5, no date guard - a row set to `retired` without the invoice read must not soften the heading, and `earliest=` already gates both sweep modes |
| Learning: one new file or a recurrence section | technical | Ruled by CTO agent, 2026-11-30: one new file for the three errors plus a one-line pointer in the 2026-11-29 learning - running a stale copy is a different lesson from the defect |
| Workflow-fix issue for error (a) | technical | Ruled by CTO agent, 2026-11-30: file one issue, for (a) only - the learning alone does not meet wg-when-a-workflow-gap-causes-a-mistake-fix and the fix is outside this PR |
| ADR-329 sentence wording | technical | Ruled by CTO agent, 2026-11-30: "$112.90 in total per the expense ledger", neighbour line byte-identical - the ledger marks two renewals as inferred |
| A. ADR-329 wording, review dissent (one seat: "billed $112.90 through the 2026-11-21 charge") | technical | Ruled by CTO agent, 2026-11-30: uphold - the sentence carries the ledger's own lead clause and "per the expense ledger" points to the row that discloses the proration |
| B. `cron-follow-through-monitor` would mention the owner about 2026-12-08 | technical | Ruled by CTO agent, 2026-11-30: Phase 5 also appends a `## Verification` block with `sla_business_days: 20`, before the label - mitigation, not a guarantee |
| C. Add "stays open" to the issue body before the merge | technical | Ruled by CTO agent, 2026-11-30: no - the scope puts the whole body edit after the merge; comment 7282686344 already says it. If the PR is still held on 2026-12-21, its owner makes the read request from that comment |
| D. Gap between the two outcomes; read date | technical | Ruled by CTO agent, 2026-11-30: cutoff is the last recorded charge (2026-11-21), above $0.00; the read date stays 2026-12-21 (dissent: one seat, 2026-12-22) |
| E. kb-consumers ratchet: reword or baseline row | technical | Ruled by CTO agent, 2026-11-30: reword to `operations/expenses.md`, no baseline row - nothing here reads the file |
| F. ADR-329 lead "Neutral to slightly lower." | technical | Ruled by CTO agent, 2026-11-30: leave it; one comment on #13199 for its amendment |
| overlap vehicle for PR 13211 (preflight exit 12: shared trailer title `review-fix-round: targeted fix-commit round` with 12966, 13006 and 13216) | technical | Ruled by CTO agent, 2026-11-30: vehicle=this, false duplicate; the generic-title fix stays in 13139 |
