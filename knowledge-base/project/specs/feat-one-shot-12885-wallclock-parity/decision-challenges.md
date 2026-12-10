# Decision Challenges — feat-one-shot-12885-wallclock-parity

Headless one-shot planning run for issue #12885. This harness exposes no
Agent/Task spawning tool, so the plan-review panel, domain-leader fan-out, and
`soleur:engineering:cto` rulings could not be spawned in-process. Per the
technical-ruling-delegation contract, technical rows are recorded as
`pending - assumed: <default>` for the parent pipeline's batched CTO consult;
they are not operator questions. The cautious defaults below are the ones the
plan is written against.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Extend `plugins/soleur/test/required-checks-canonical-parity.test.sh` vs create a new parity suite | technical | Ruled by CTO agent, 2026-12-10: extend the existing canonical-parity suite - it already owns required-checks drift, Test 13 is a behavioral committed-file assertion with mutation fixtures, the suite is auto-globbed into the CI test-scripts lane, and aggregate test requires that lane. Dissent: the anti-vacuity floor is suite-global rather than block-specific, but that established pattern does not justify fragmenting ownership. |
| Include vs descope the wallclock-watch log-injection hardening | technical | Ruled by CTO agent, 2026-12-10: include the hardening - the issue explicitly names the unsanitized check-name output class, the implementation is bounded to the watch and its behavioral suite, and it does not claim a new trust boundary. Dissent: a committer can still edit the workflow or script directly, an accepted limitation of display hardening. |
| Sanitization policy for check names at emit boundaries | technical | Ruled by CTO agent, 2026-12-10: keep the Unicode-category emit-boundary sanitizer - explicit byte streams with replacement decoding and Cc/Cf/Zl/Zp neutralization cover the demonstrated classes while raw internal keys preserve measurement and sentinel identity. Dissent: workflow-command mode percent-escapes CR/LF rather than flattening them, so multiline rendered annotations would require a stricter future ruling if deemed unacceptable. |
| Required-population parser semantics for the parity guard | technical | Ruled by CTO agent, 2026-12-10: keep the shared raw parser plus explicit comparator grammar - it preserves quotes, inline #, interior spaces, and CLA rows for the watch population while avoiding Unicode strip and splitlines false-green semantics. Dissent: a residual locale-sensitive Unicode-whitespace divergence exists for classes such as U+2000, fail-closed for mixed populations and absent from committed production rows. |
| Treatment of malformed or duplicate wallclock-bounds rows in the parity guard | technical | Ruled by CTO agent, 2026-12-10: fail closed on malformed or duplicate rows - the comparator mirrors the watch cannot-establish validation, fixtures pin the failure classes, and committed production data satisfies the strict grammar at 14 rows. Dissent: schema policy is deliberately duplicated and future schema relaxation must keep watch and comparator aligned. |
| Pre-merge insertion point | technical | Ruled by CTO agent, 2026-12-10: keep the no-workflow insertion and visible repo-relative operand shape - the existing suite reaches the required aggregate test lane, and the measured print-selection receipt proves the bounds-TSV edge selects the suite. Dissent: the operand shape is intentionally brittle because it serves a static extractor; if the receipt becomes unstable, declare the dependency in derivation data instead. |
| Workflow-command `%` escape policy | technical | Ruled by CTO agent, 2026-12-10: percent-encode percent, CR, and LF only in workflow-command diagnostics - this matches the runner escape grammar, fixtures pin encoded %250A and absent raw %0A, and ordinary report output keeps percent readable. Dissent: none material. |
| Tab-bearing required-check names | technical | Ruled by CTO agent, 2026-12-10: reject tab-bearing names at ingestion as cannot-establish - measurement rows, findings, and sentinel identity are TSV-shaped, and the rejection happens before the first API call. Dissent: authoritative evidence that tab-bearing names are valid and operationally required would flip this away from rejection, but never to output-only sanitization. |
| Brand-survival threshold `none` | taste | assumed: none — repository CI machinery and weekly operational diagnostics only; no user-facing artifact, production data path, regulated data, or tenant-visible behavior. The worst broken outcome is a false-red or false-green engineering check. |

## Residual Risk Accepted In The Cautious Default

The hardening is display/log hardening, not a trust boundary. A committer who
can modify workflow or script contents can already produce misleading output
by other means. The patch removes injection through check-name data values at
the watch's existing emit sites; it does not attempt to make all committer-controlled
CI output trustworthy.
