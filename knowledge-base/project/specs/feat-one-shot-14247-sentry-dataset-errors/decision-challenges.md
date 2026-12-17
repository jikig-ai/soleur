# Decision Challenges — feat-one-shot-14247-sentry-dataset-errors

Headless plan-review output (2026-12-16). Mechanical findings were applied to the plan and `tasks.md`. The rows below preserve Taste or minor challenge items without silently changing the operator-approved scope; `ship` can surface them in the PR body.

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Whether to drop the new `dashboard-cold-tiers-8978.sh` runtime harness and rely on static URL plus jq-token pins instead | taste | Plan default retained: keep the compact runtime harness because this caller has no existing behavior harness and its jq response keys change. Dissent recorded from code-simplicity review: strict ask-minimality could fold jq-key checks into the static pins suite and omit the harness. |
| Whether to file a separate lifecycle-review issue for dormant closed-tracker probes rather than only migrating them here | taste | Plan default retained: this PR migrates the audited callers and does not expand into probe retirement. Dissent recorded from CTO/devex review: file a follow-up issue so the dormant-probe maintenance question is not lost. |
| Whether the first-query-parameter convention for migrated direct URLs is worth introducing while compliant controls keep mid-query `dataset=errors` | taste | Plan default retained: use the first-parameter convention only for migrated direct URLs because it anchors the new pins, while pinning the two compliant controls as-is. Dissent recorded from architecture review: the repository will carry two query-parameter ordering conventions. |

## PC1-R1 constraint-first ledger

| Field | Decision |
|-------|----------|
| Property | A credentialed fixed-corpus Sentry organization-events request must not carry the bearer to a rewritten host, and a compliant exact producer must not witness a sibling rewritten request. |
| Assembly/chokepoint | The finite 20-row scanned manifest, its curl/helper invocation forms, producer variables, and constructor-input host variables. There is no single existing runtime chokepoint shared by all 20 callers. |
| Structural rewrite considered | Migrate every caller to a shared credential-owning Sentry constructor/validator (for example a Sentry-specific layer over `scripts/lib/bearer-curl.sh`) that validates scheme/host/org immediately before the request. This is the preferred eventual class closure, but it is materially disproportionate as part of this already-capped bugfix: it would rewrite heterogeneous operational scripts and their runtime harnesses far beyond the dataset migration. |
| Chosen path | Keep the scanner as a deliberately constrained fixed-corpus prefilter, not a security boundary; seal constructor host inputs and recognize only the measured runtime destination-pin shapes already present in env-overridable callers. |
| Residual channels | Eval, aliases, indirect expansion, generated printf keys, runtime-computed control flow, external sourced-file behavior, and deliberate generated concealment remain outside the claimed subset and are now named in the scanner contract. |
| Stop rule | If the verification round finds another sibling ordinary-shell escape in this family, do not continue one-pattern-at-a-time scanner hardening; escalate to the shared runtime constructor/validator rewrite or obtain an explicit operator/CTO ruling accepting the residual. |
