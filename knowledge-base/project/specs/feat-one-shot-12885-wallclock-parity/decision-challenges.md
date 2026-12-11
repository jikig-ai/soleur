# Decision Challenges — feat-one-shot-12885-wallclock-parity

Headless one-shot planning run for issue #12885. The planning pass initially
recorded the technical rows as cautious assumptions because it believed the
harness exposed no agent-spawning primitive. The parent pipeline subsequently
obtained the required batched CTO rulings through its generic subagent
mechanism; those rulings are recorded below. Post-ruling design review then
produced new evidence on three rows, and the amendments are recorded inline
rather than rewriting the ruling history.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Extend `plugins/soleur/test/required-checks-canonical-parity.test.sh` vs create a new parity suite | technical | Ruled by CTO agent, 2026-12-10: extend the existing canonical-parity suite - it already owns required-checks drift, Test 13 is a behavioral committed-file assertion with mutation fixtures, the suite is auto-globbed into the CI test-scripts lane, and aggregate test requires that lane. Dissent: the anti-vacuity floor is suite-global rather than block-specific, but that established pattern does not justify fragmenting ownership. |
| Include vs descope the wallclock-watch log-injection hardening | technical | Ruled by CTO agent, 2026-12-10: include the hardening - the issue explicitly names the unsanitized check-name output class, the implementation is bounded to the watch and its behavioral suite, and it does not claim a new trust boundary. Dissent: a committer can still edit the workflow or script directly, an accepted limitation of display hardening. |
| Sanitization policy for check names at emit boundaries | technical | Ruled by CTO agent, 2026-12-10: keep the Unicode-category emit-boundary sanitizer - explicit byte streams with replacement decoding and Cc/Cf/Zl/Zp neutralization cover the demonstrated classes while raw internal keys preserve measurement and sentinel identity. Dissent: the original ruling percent-escaped CR/LF rather than flattening them. Post-ruling review amendment, 2026-12-10: because the runner decodes those escapes back into control-rendered annotation structure, workflow-command display now flattens CR/LF to spaces while still percent-encoding literal `%`; the Unicode-category policy itself is unchanged. |
| Required-population parser semantics for the parity guard | technical | Ruled by CTO agent, 2026-12-10: keep the shared parser plus explicit comparator grammar - preserve inline #, interior spaces, and CLA rows while avoiding Unicode strip and splitlines false-green semantics. Dissent: a residual locale-sensitive Unicode-whitespace divergence was accepted in the original ruling. Post-ruling review amendment, 2026-12-10: design review produced contrary evidence that the lint and bot action define the simple surrounding-quote form as operator syntax, not name data. The watch and guard now strip that one form, pin LC_ALL=C for byte-oriented trim parity, and reject NUL-bearing or unterminated required input fail-closed. This amendment supersedes the original quote-preservation and locale-residual portions of the row. |
| Treatment of malformed or duplicate wallclock-bounds rows in the parity guard | technical | Ruled by CTO agent, 2026-12-10: fail closed on malformed or duplicate rows - the comparator mirrors the watch cannot-establish validation, fixtures pin the failure classes, and committed production data satisfies the strict grammar at 14 rows. Dissent: schema policy is deliberately duplicated and future schema relaxation must keep watch and comparator aligned. |
| Pre-merge insertion point | technical | Ruled by CTO agent, 2026-12-10: keep the no-workflow insertion and visible repo-relative operand shape - the existing suite reaches the required aggregate test lane, and the measured print-selection receipt proves the bounds-TSV edge selects the suite. Dissent: the operand shape is intentionally brittle because it serves a static extractor; if the receipt becomes unstable, declare the dependency in derivation data instead. |
| Workflow-command `%` escape policy | technical | Ruled by CTO agent, 2026-12-10: scope percent-encoding to workflow-command diagnostics rather than ordinary report output - literal `%` is encoded there so `%0A`/`%0D` digraphs cannot be smuggled as text, while ordinary report output keeps percent readable. Post-ruling review amendment, 2026-12-10: CR/LF are flattened to spaces before workflow-command emission instead of percent-encoded, because the runner decodes those escapes back into control-rendered annotation structure. |
| Tab-bearing required-check names | technical | Ruled by CTO agent, 2026-12-10: reject tab-bearing names at ingestion as cannot-establish - measurement rows, findings, and sentinel identity are TSV-shaped, and the rejection happens before the first API call. Dissent: authoritative evidence that tab-bearing names are valid and operationally required would flip this away from rejection, but never to output-only sanitization. |
| Brand-survival threshold `none` | taste | assumed: none — repository CI machinery and weekly operational diagnostics only; no user-facing artifact, production data path, regulated data, or tenant-visible behavior. The worst broken outcome is a false-red or false-green engineering check. |

## Residual Risk Accepted In The Cautious Default

The hardening is display/log hardening, not a trust boundary. A committer who
can modify workflow or script contents can already produce misleading output
by other means. The patch removes injection through check-name data values at
the watch's existing emit sites; it does not attempt to make all committer-controlled
CI output trustworthy.

## Escalated full-panel adjudications (2026-12-11, post-merge panel at 66cd16d049)

The escalated seven-seat panel produced convergent blocking findings and
several contested or divergent ones. The convergent blocking cluster —
affected-suite floors not raised with the merge-resolved rows, selection rows
discarding the real-runner exit status, the extraction seam and dead-deferred
-region holes, the lint folded-scalar false-skip, and raw hostile bytes in
test failure diagnostics — was fixed inline in the round-4 fix commit. The
divergent or contested findings are adjudicated here:

| finding | seats / severity | adjudication |
|---|---|---|
| Terminal control flow (`exit 0`) before the parser anchor defeats the extraction proof | test-design P1 | Accepted residual, not fixed as a blocking defect. An unconditional early exit means no synthetics post at all: bot PRs deadlock against their required checks, which is a fail-loud liveness break — the opposite of the silent fabrication the extraction machinery exists to prevent. Distinguishing a legitimate conditional `exit 0` (the no-changes exit the action already contains) from sabotage is not statically decidable, and the residual sits inside the accepted committer-trust boundary already recorded below. The fabrication-relevant holes the same panel found — the seam append and dead deferred regions — ARE closed in this round by the single-write invariant and the `bash -n` prefix oracle. |
| Copy-pasted production required-checks parser/preflight machinery across action, lint, watch | simplicity P3, code-quality P2 | Deferred to a follow-up issue. The row-parser duplication predates this branch; centralizing it is a production refactor of the composite action's self-containment shape (new repo-local helper, new invocation contract) inside an already 4k-line hardening diff, which multiplies review surface rather than reducing risk. The behavioral census, exact extraction/execution, and per-copy mutation matrices now pin the copies against drift — the mitigation the seats themselves credited. The independent comparator oracle is untouched per the settled ruling. |
| Stale bounds rows are pre-merge red but weekly warning-only | structural F2 | Documented design, unchanged — the plan explicitly requires pre-merge bidirectional parity precisely because the weekly watch warns rather than fails on stale rows; the weekly signal exists for bypass paths, not as a second gate. |
| Empty bounds input classified differently by watch (unbound rows) and comparator (empty population) | structural F3 | Accepted cosmetic divergence — both paths are red; the diagnostic class differs but neither produces a verdict. |
| Canonical ruleset JSON parsed line-wise after jq decoding; escaped control characters can multiply rows | structural F4 | Pre-existing adjacent-parser residual outside Test 13's committed-file property; recorded for follow-up rather than widened into this PR. |
| Tracker-discovery jq projection inside process substitution is fail-open | pattern PAT-1 | Pre-existing in main, unchanged by this branch; follow-up issue material. |
| Parallel synthetic populations (Inngest six-name subset, merge-queue CLA pair, dormant post-bot-statuses.sh) | structural F7 | Intentional subsets with documented reachability/earned-green reasoning; not owned by the required↔bounds parity property. |

## Round-2 fix-round adjudications (2026-12-11, targeted three-seat review of 43818cffc5)

The targeted fix-round panel (correctness, security, test-design — all three
NEEDS-FIX) broke the round-1 mechanisms themselves. The convergent blocking
cluster and its resolution:

| finding | severity | resolution |
|---|---|---|
| `bash -n` prefix oracle unsound: unterminated-heredoc cemeteries exit 0 (stderr warning only), and continuation glue (`true \` before an anchor) is valid shell no syntax oracle can reject — the converse implication does not hold | correctness P1, test-design P1 | Mechanism REPLACED. Textual reachability inference is abandoned entirely: the production run scalar is extracted with PyYAML and byte-compared against a checked-in golden fixture; behavioral fixtures execute spans derived from the byte-verified text. The binding is content-agnostic — wrappers, glue, seam writes, and un-invented shapes all fail the comparison. The seam-write invariant and prefix oracle are deleted rather than patched, because patching them is the same losing enumeration game. The learning file committed in round 1 codifying the oracle was rewritten (it now records the refutation). |
| Line-oriented lint scanner structurally evadable: zero-width token joins, valid non-adversarial `run:` spellings (`>2`, `run :`, quoted keys), YAML aliases, CRLF, whitespace-sensitive `gh api` predicate — plus a quadratic accumulator (1MB line = 40s+) introduced by round 1 | security P1 ×5, P2 | Scanner rewritten: PyYAML resolves the scalar layer (folding, chomping, indentation indicators, anchors/aliases, line-break normalization) and a single-pass linear shell tokenizer reconstructs the token stream (continuations, quote concatenation, comments) — shlex was measured quadratic at 59s/MB and mishandles continuation deletion. shlex differential-tested against the corpus: remaining token diffs are cases where the hand-rolled tokenizer is closer to real shell than shlex. Adversarial 1MB corpus now scans in ~4s. |
| MIN_CASES floor 249 vs independently counted 253 | correctness P2, test-design P2 | Floor tightened to 253; the inputs to the count (21 live census roots, loop iteration arithmetic) verified inline. |
| Vacuous `(zd)` continuation fixture; impossible-input `(z)` CR fixture; sanitizer untested on the failure path; incomplete hostile-output sweep | test-design P1/P2, security P2 | `(zd)` rewritten with a real trailing-backslash continuation (verified discriminating: mutant without normalization exits 0 vs correct rc=1). `(z)` rewritten honestly: a literal CR inside a block scalar is impossible input (YAML treats CR as a line break) and now pins fail-closed red; new `(z2)` is the honest positive control carrying the CR byte through the YAML double-quoted `\r` escape — green end to end. Direct subprocess tests (1f/1g) pin the sanitizer failure path and byte-exact comparison. Remaining raw failure-path echoes swept. |

New residuals accepted in round 2:

- **YAML parser differential**: PyYAML (YAML 1.1) is not byte-identical to GitHub's runner parser in all edge shapes, but literal block-scalar content semantics are stable across the dialects; the byte-pin comparison is fail-closed under any extraction divergence because the golden was generated from the same extractor.
- **Expansion-indirection in the lint scanner**: tokens hidden inside shell variables or command substitution (`$X`, `$(...)`) remain invisible to any lexical scan. The lint is a guardrail layer, not a proof; such a workflow is bizarre-shaped in review. Quote concatenation and continuations — the cheap lexical evasions — are now reconstructed exactly.
- **Golden regeneration trust**: a PR that weakens the parser AND regenerates the golden passes the binding; the behavioral parser fixtures (6d/6e/6e2+) are the independent semantic certification that catches the weakening. This is the intended division of labor: binding proves identity, behavior proves semantics.
- **Environment-dependent conditional wrappers** (round-1 finding): byte-binding covers text identity exactly, so the only residual is environmental divergence in production vs fixture execution of identical bytes — unchanged from the original adjudication.
