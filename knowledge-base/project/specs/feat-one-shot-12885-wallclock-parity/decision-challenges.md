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

## Round-3 fix-round adjudications (2026-12-12, targeted three-seat review of b3d3c94bee)

The round-2 targeted panel (correctness, security, test-design — all three
NEEDS-FIX) broke the round-2 mechanisms at deeper layers. Resolutions:

| finding | severity | resolution |
|---|---|---|
| Byte binding certifies the UNEVALUATED YAML scalar, but GitHub evaluates `${{ }}` expressions in run blocks before invoking the shell — an injected expression line is shell-inert in fixtures yet template-evaluated in production | correctness P1 | Extraction and regeneration now hard-reject any `${{` inside the run scalar. The binding is only honest while unevaluated bytes == executed bytes, so expressions are forbidden in the pinned block outright. Mutation pin (6e17). |
| Non-string `run` scalars invisible to a string-typed census: `run: yes` is a bool under PyYAML 1.1 but a string under the runner's YAML 1.2 core schema — production executes a step the census cannot see | correctness P1, security P1 | Census counts every step carrying a `run` key regardless of value type, requires exactly one total step (uses: steps are outside the binding and therefore forbidden too), requires the value be a string. Mutation pin (6e18). This also closes the round-2 "parser differential" residual for scalar typing. |
| Redirections interspersed in a simple command (`gh 2>/dev/null pr create`) are legal shell and never reach argv — fd digits and target words in the token stream break contiguous-token detection | correctness P1, security P1 | Lexer rewritten: redirection operators consumed with fd digits and target words during lexing. Verified against bash ground truth. Regression fixture (zl). |
| Backslash-newline preprocessing glues comments: `# x \` + newline + command becomes one logical comment, but bash ends comments at the physical newline — proven false-skip | security P1 | Continuation handling moved into the lexer state machine, where comment recognition naturally precedes it. Regression fixture (zn). |
| ANSI-C quoting `$'\x65'` expands to real letters in bash argv | security P1 | Full ANSI-C escape expansion implemented (hex/unicode/octal/control/single-letter). Regression fixture (zm). |
| Completeness evidence was raw-text grep: comments, heredoc bodies, echo data, and dead text all count as coverage — a guardrail-theater hole in the availability direction | correctness P1, security P1 | Evidence is now token-level: collected only from command segments that are themselves check-runs postings, comparing exact base64-encoded argv values. Quoted-pair form `-f "name=x"` now correctly counts (the old regex missed it — safe-direction bug also fixed). Forge-resistance fixtures (zo/zp), positive fixture (zv). |
| `.yaml` workflows outside the scan glob entirely | security P1 (pre-existing) | Glob covers both extensions. Fixture (zs). |
| Composite exemption was absence-of-evidence inference — fail-open | correctness P2 | Positive step-level `uses:` detection with exact-path match. Two legitimate non-conforming workflows (unprotected target branch; draft-for-human recovery) exempted by exact-basename with inline justification and audit follow-up #14007. Fixture (zq). |
| `yaml` import shadowing: `python3 -` puts cwd on sys.path; CI runs from the checkout root | security P2 | cwd entries stripped from sys.path before import in the scanner and regeneration helper. |
| Alias amplification DoS: 26KB physical → 10MB+ logical scan input | security P2 | Total extracted-scalar budget (2MB, corpus is tens of KB) fails closed. Fixture (zu). |
| Lone-surrogate input crashes scanner outside its output contract | security P3 | Evidence encoding drops unencodable values (under-collection fails closed red); no traceback path remains. |

New residuals accepted in round 3:

- **Dead-branch evidence**: tokens inside `if false` branches still count as coverage evidence. Static reachability proof in shell is unsound (the round-2 lesson applied recursively), and the alternative — behavioral execution of arbitrary committed shell in CI — is strictly worse. The forgery requires visibly dead code in review; documented in the lint header.
- **Heredoc-piped execution**: a posting constructed entirely inside a heredoc piped to `bash` executes content the lexer correctly skips as data. Same review-visibility argument; documented in the lint header.
- **Expansion indirection** (carried from round 2, narrower now): `$VAR`/`$(...)` hiding remains invisible to lexical scanning in both directions.

Test-design smalls fixed in the same round: the `(z)` CR fixture rewritten as valid YAML whose scalar carries LF where the config requires CR — now discriminating on the coverage path rather than vacuously red through the parse path; `(z2)` hardened to assert the `ok:` scrutiny line; regression fixtures (zf)–(zk) committed for the round-2 probe-verified evasion classes; byte-binding comparison made byte-for-byte (universal-newline decoding would have hidden CRLF corruption); census registration of the golden as a derived parser copy (the round-2 commit was genuinely self-red once committed — caught independently by all three seats and CI).
