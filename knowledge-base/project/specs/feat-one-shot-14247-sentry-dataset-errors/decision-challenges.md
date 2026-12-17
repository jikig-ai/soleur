# Decision Challenges — feat-one-shot-14247-sentry-dataset-errors

Headless plan-review output (2026-12-16). Mechanical findings were applied to the plan and `tasks.md`. The rows below preserve Taste or minor challenge items without silently changing the operator-approved scope; `ship` can surface them in the PR body.

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Whether to drop the new `dashboard-cold-tiers-8978.sh` runtime harness and rely on static URL plus jq-token pins instead | taste | Plan default retained: keep the compact runtime harness because this caller has no existing behavior harness and its jq response keys change. Dissent recorded from code-simplicity review: strict ask-minimality could fold jq-key checks into the static pins suite and omit the harness. |
| Whether to file a separate lifecycle-review issue for dormant closed-tracker probes rather than only migrating them here | taste | Plan default retained: this PR migrates the audited callers and does not expand into probe retirement. Dissent recorded from CTO/devex review: file a follow-up issue so the dormant-probe maintenance question is not lost. |
| Whether the first-query-parameter convention for migrated direct URLs is worth introducing while compliant controls keep mid-query `dataset=errors` | taste | Plan default retained: use the first-parameter convention only for migrated direct URLs because it anchors the new pins, while pinning the two compliant controls as-is. Dissent recorded from architecture review: the repository will carry two query-parameter ordering conventions. |

## PC1-R1 constraint-first ledger

> Superseded in part by the PC1-R2 operator residual ruling below. This table preserves the round-1 decision history; it is not the current scanner contract.

| Field | Decision |
|-------|----------|
| Property | A credentialed fixed-corpus Sentry organization-events request must not carry the bearer to a rewritten host, and a compliant exact producer must not witness a sibling rewritten request. |
| Assembly/chokepoint | The finite 20-row scanned manifest, its curl/helper invocation forms, producer variables, and constructor-input host variables. There is no single existing runtime chokepoint shared by all 20 callers. |
| Structural rewrite considered | Migrate every caller to a shared credential-owning Sentry constructor/validator (for example a Sentry-specific layer over `scripts/lib/bearer-curl.sh`) that validates scheme/host/org immediately before the request. This is the preferred eventual class closure, but it is materially disproportionate as part of this already-capped bugfix: it would rewrite heterogeneous operational scripts and their runtime harnesses far beyond the dataset migration. |
| Chosen path | Keep the scanner as a deliberately constrained fixed-corpus prefilter, not a security boundary; seal constructor host inputs and recognize only the measured runtime destination-pin shapes already present in env-overridable callers. |
| Residual channels | Eval, aliases, indirect expansion, generated printf keys, runtime-computed control flow, external sourced-file behavior, and deliberate generated concealment remain outside the claimed subset and are now named in the scanner contract. |
| Stop rule | If the verification round finds another sibling ordinary-shell escape in this family, do not continue one-pattern-at-a-time scanner hardening; escalate to the shared runtime constructor/validator rewrite or obtain an explicit operator/CTO ruling accepting the residual. |

## PC1-R2 operator residual ruling (2026-12-17)

`class=hand-written lexer round=2 class-fix=not run-time-binding=yes — runtime enforcement is feasible through a credential-owning Sentry constructor/validator, but the heterogeneous fixed-corpus migration is deferred by explicit operator ruling to #14301`

| Field | Ruling |
|-------|--------|
| Trigger | The escalated PC1-R1 review found additional ordinary-shell siblings after the round-1 scanner hardening. The stop rule in the round-1 ledger therefore fired; no further one-pattern scanner hardening is authorized in this PR. |
| Deduped scanner/security family | ARCH-P1-01/SE-R17 (`scan_sentry` host sealing), ARCH-P1-02 (bearer config-channel concatenation), CQA-1/BLD-1 (post-guard helper/nameref host retargeting), ROT-1 (rotate for-list rewritten probe arrays), SE-R16 (guard-body refusal shadowing/subshelling), PC1-R2 (opaque `QARGS` expansion and `printf` lookup), and TD-22 (independent credentialed sibling curl) are one credential-host confinement family, not independent spelling fixes. |
| Operator ruling | The operator selected **scope back and ship** on 2026-12-17: keep the dataset migration, explicitly narrow the scanner to a fixed-corpus migration regression prefilter, do not claim credential-host confinement, and defer the shared runtime constructor/validator to #14301. |
| Property now owned by this PR | Each finite manifest row keeps the intended organization-events constructor shape and dataset cardinality in the compliant source. The scanner's host, dataflow, and curl rejection rows are best-effort regression coverage only; they do not prove credential-host confinement. |
| Accepted residual | Credential/host confinement is outside the owned property. Independent credentialed sibling commands, mutation of opaque accepted argv array elements, runtime command/function/builtin lookup, runtime guard behavior, unmodeled curl configuration semantics, and unmodeled host/dataflow rewrites may evade the scanner even when the migration dataset pin stays correct. Deliberate concealment is also outside the migration prefilter: eval, aliases, indirect expansion, generated printf keys, generated or runtime-computed control flow used for concealment, behavior hidden inside external sourced files, and deliberately generated opaque text. Ordinary shell/curl forms the lexer does not explicitly model are outside the accepted subset rather than silently claimed as covered. |
| Structural follow-up | #14301 (`security: move Sentry credentialed events callers behind a shared runtime constructor`) is the owner-override tracking issue. Closing it requires runtime enforcement in the process that holds the credential, or an explicit CTO-approved equivalent; more lexical regexes are not closure. |
| Workflow contract resolution | AN-1/AN-2/TS-1 were fixed inline because they were defects in this PR's new constraint-first guidance and its pins: the plan-time design fork, pre-resolver one-shot routing, review-time class ledger, sentinel checklist, and whole-sentence tests were made consistent. |
| Deferred non-blocking test findings | SH-2F29-1 is deduplicated into #14298 with a comment; SH-2F29-2 is deduplicated into #14300 with a comment. They remain deferred under the post-cap rule and are not fixed in this PR. |
