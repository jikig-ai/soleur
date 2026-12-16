# Decision Challenges — feat-one-shot-14247-sentry-dataset-errors

Headless plan-review output (2026-12-16). Mechanical findings were applied to the plan and `tasks.md`. The rows below preserve Taste or minor challenge items without silently changing the operator-approved scope; `ship` can surface them in the PR body.

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Whether to drop the new `dashboard-cold-tiers-8978.sh` runtime harness and rely on static URL plus jq-token pins instead | taste | Plan default retained: keep the compact runtime harness because this caller has no existing behavior harness and its jq response keys change. Dissent recorded from code-simplicity review: strict ask-minimality could fold jq-key checks into the static pins suite and omit the harness. |
| Whether to file a separate lifecycle-review issue for dormant closed-tracker probes rather than only migrating them here | taste | Plan default retained: this PR migrates the audited callers and does not expand into probe retirement. Dissent recorded from CTO/devex review: file a follow-up issue so the dormant-probe maintenance question is not lost. |
| Whether the first-query-parameter convention for migrated direct URLs is worth introducing while compliant controls keep mid-query `dataset=errors` | taste | Plan default retained: use the first-parameter convention only for migrated direct URLs because it anchors the new pins, while pinning the two compliant controls as-is. Dissent recorded from architecture review: the repository will carry two query-parameter ordering conventions. |
