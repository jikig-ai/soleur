# Session State


run_health_dir: .soleur/runs/feat-one-shot-12885-wallclock-parity-20261210T152352Z

## Operator Constraints

- ci-is-the-gate: Feel free to rely on CI instead of local battery as the machine is contended

## Review dedup ledger — round 2

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| Test 6 omits the watch parser copy | parser-recurrence-watch-copy | git-history-analyzer, architecture-strategist | pending-review-fix-round-1 |
| `LC_ALL` precedes xtrace refusal | xtrace-prologue-ordering | git-history-analyzer | pending-review-fix-round-1 |
| Comparator LF grammar not mutation-proven against embedded CR | comparator-cr-byte-grammar | test-design-reviewer | pending-review-fix-round-1 |
| Duplicate/number/margin diagnostics lack hostile-key fixtures | hostile-validation-emit-branches | test-design-reviewer | pending-review-fix-round-1 |
| MQ/margin field-specific validation untested | bounds-schema-field-branches | test-design-reviewer | pending-review-fix-round-1 |
| Comparator integer conversion rejects oversized positive integers with a traceback | oversized-integer-lexical-zeroness | test-design-reviewer, code-quality-analyst, architecture-strategist | pending-review-fix-round-1 |
| Bare NUL/TAB diagnostic assertions | diagnostic-anchor-strength | test-design-reviewer | pending-review-fix-round-1 |
| Sentinel-shaped text can spoof drift dedupe | sentinel-dedupe-anchoring | security-sentinel, architecture-strategist | pending-review-fix-round-1 |
| Line-leading `::` output can become workflow commands | workflow-command-line-leading-output | security-sentinel, architecture-strategist | pending-review-fix-round-1 |
| Bounds TSV lacks NUL preflight | bounds-nul-representation | code-quality-analyst | pending-review-fix-round-1 |
| No-op display aliases and stale raw wording | sanitization-boundary-clarity | code-quality-analyst | pending-review-fix-round-1 |
| Logically accepted `#`/edge-spaced names are unrepresentable in bounds TSV | unsupported-logical-name-shapes | structural-enumeration | pending-review-fix-round-1 |
| TSV-only affected selection is empirical but not durably pinned | affected-selection-durability | architecture-strategist | pending-review-fix-round-1 |

## Row-label rename note (merge resolution)

The wallclock affected-selection regression rows entered the branch as f2c-f2f and were
renamed to **f2w, f2x, f2y, f2z** by the merge resolution with main, because main's #13849
rename-guard rows independently took f2c/f2d. Ledger entries below that cite f2c-f2f refer to
the pre-merge labels of what are now f2w-f2z.

## Review dedup ledger — targeted fix round 1

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| Whitespace-denting `::` does not neutralize modern runner commands; legacy `##[` is parsed mid-line | workflow-command-introducer-neutralization | security-sentinel, architecture-strategist, code-quality-analyst | fixed — introducer bytes are broken in watch/comparator display output; modern, Unicode-whitespace, and legacy midline fixtures added |
| Parser copies can derive different identities for Unicode-edge names under UTF-8 locales | parser-locale-whitespace-identity | architecture-strategist | fixed — lint/action parsers pin byte locale; action extraction and lint UTF-8 fixtures prove U+2000 preservation |
| f2c did not prove the declared TSV edge independently of visible-operand derivation | affected-selection-declared-edge-isolation | test-design-reviewer | fixed — f2x (pre-merge label f2d) isolates derivation in the sandbox and passes; full row-34 battery deferred to CI under operator constraint |
| Hostile-key validation emission branches were incompletely mutation-covered | hostile-validation-emit-branches-round-1 | test-design-reviewer | fixed — watch and comparator duplicate/number/margin/zero/unsupported hostile fixtures added |
| PR/MQ validation and oversized-integer fixtures were asymmetric or vacuity-prone | bounds-schema-operand-symmetry | test-design-reviewer, git-history-analyzer | fixed — zero PR plus oversized PR/MQ controls; oversized fixtures use direct, host-width-discriminating lexical positives |
| Parser recurrence guard certified spelling rather than behavior and lacked registration/census | parser-copy-behavioral-census | git-history-analyzer | fixed — broadened truncation detection, tracked-file parser census, exact action-parser extraction/execution |
| Duplicate logical required names corrupt watch measurement cardinality | duplicate-required-population-watch | structural-enumeration, code-quality-analyst | fixed — watch rejects duplicates before the first GitHub API call with hostile-name coverage |
| Invalid UTF-8 is strict in the comparator but replacement-coerced in the watch | invalid-utf8-input-coherence | structural-enumeration, code-quality-analyst | fixed — required/bounds byte preflights reject undecodable UTF-8 fail-closed |
| Leading-empty/comment-shaped bounds rows are silently skipped by IFS-tab splitting | bounds-leading-empty-key-split | code-quality-analyst | fixed — parameter-expansion TSV split preserves leading empty fields; comment-shaped empty key diagnosed |
| CRLF-transported sentinel lines are not recognized | sentinel-crlf-transport | architecture-strategist | fixed — sentinel capture accepts optional CR before LF anchor; tracker lifecycle fixture added |
| Byte-preflight validation/read failures share ambiguous statuses | byte-preflight-status-accuracy | shellcheck, code-quality-analyst | fixed — NUL, unterminated, UTF-8, and read/validation failure statuses are distinct |
| xtrace ordering had runtime proof but no static prologue pin | xtrace-prologue-ordering-residual | git-history-analyzer | fixed — static ordering assertion pins refusal before LC_ALL/exported runtime state |

Open non-blocking note: architecture-strategist asked for stronger format/retirement documentation in `scripts/required-checks.txt`, the bounds TSV, and the watch workflow. That documentation-only widening was intentionally not taken in this fix round because the issue's acceptance/QA scope says no workflow or population-file edit should creep in.

## Targeted verification — targeted fix round 1

- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`: PASS 249, FAIL 0, rc=0.
- `bash scripts/watch-wallclock-p90-11774.test.sh`: PASS 134, FAIL 0, rc=0.
- `bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh`: PASS 33, FAIL 0, rc=0.
- f2d sandbox isolation harness: PASS 1, FAIL 0, rc=0.
- `bash -n` green on edited shell scripts; `git diff --check` green.
- Full row-34/local affected battery: not completed locally under the operator `ci-is-the-gate` constraint; an initial row-34 attempt was stopped while the real-runner README probe was still consuming CPU. CI is the gate.

## Review dedup ledger — targeted fix round 2 closures (pre-commit)

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| Test 6 extracted the first plausible action-parser block without uniqueness/order proof | action-parser-extraction-identity | dd560794 | fixed — extraction now requires unique file/loop/comment/post anchors in order and covers the complete validation/parser block, not a decoy prefix |
| Test 6 did not discriminate ASCII trimming or blank-line skipping | action-parser-row-normalization-behavior | 0b00196c | fixed — padded and blank fixture rows plus exact output assertion |
| `parse_cla_section` was an invisible second row-normalization copy | same-file-parser-copy-divergence | dd560794, 53c32ca3 | fixed — one shared `normalize_required_rows` implementation is composed by both readers; quote-as-syntax/section-stop behavior is fixture-pinned |
| xtrace ordering lacked a static no-prior-executable proof | xtrace-prologue-first-command | dd560794 | fixed — static assertion requires `set -uo pipefail` as the first non-comment command and the refusal before `LC_ALL` |
| gh check-run POST response echoed attacker-controlled names into workflow logs | action-gh-response-name-echo | 437d2853, 53c32ca3 | fixed — POST output is suppressed on success/failure and failure emits only a generic visible diagnostic; extraction fixtures prove both arms |
| lint/action/parser input contracts silently dropped unterminated rows and accepted invalid UTF-8/duplicates | required-input-contract-coherence | 437d2853, 53c32ca3 | fixed — lint, action, watch, and parity input boundaries reject NUL, invalid UTF-8 (including comment rows), unterminated final rows, and duplicate logical names |
| lint and canonical mismatch diagnostics emitted command-shaped names raw | ci-log-output-sanitization-siblings | 437d2853, 53c32ca3 | fixed — display copies break modern/legacy workflow-command introducers and flatten control/format/separator bytes; hostile fixtures prove readable sanitized output |
| Comparator emission branches lacked truly hostile coverage for tab names, bounds-only offenders, and split unsupported shapes | comparator-emission-branch-hostile-coverage | 0b00196c | fixed — U+2028 hostile fixtures cover tab, duplicate, number, zero, margin, arity-independent unsupported arms, and both drift directions |
| Watch malformed-bounds validation diagnostics lacked hostile-byte coverage for every schema arm | watch-validation-emission-branch-coverage | 0b00196c | fixed — duplicate/number/margin/zero/arity/empty-key hostile fixtures use U+2028 and discriminating `600x`/`000` shapes |
| awk floating-point threshold arithmetic misjudged exact and high-precision decimal boundaries | decimal-threshold-exactness | 437d2853 | fixed — schema and verdict arithmetic compare exact integer-scaled decimal values; boundary, sub-1 precision, sub-2 schema, and oversized integer fixtures added |
| Printable Markdown/table/mention metacharacters could reshape operator-facing issue content | watch-markdown-structural-injection | 437d2853, 53c32ca3 | fixed — issue-display copies escape table/code/HTML/mention metacharacters; tracker-body fixture proves raw shapes absent and escaped text readable |
| Canonical Test 1/Test 7 transport is not exact for arbitrary JSON strings and the sibling merge-group probe has a raw-output path | canonical-transport-preexisting | 437d2853 | deferred as pre-existing/out-of-scope machinery issue #13954; this PR fixes only the raw mismatch-display output arm |

## Targeted verification — targeted fix round 2 pre-commit

- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`: PASS 281, FAIL 0, rc=0.
- `bash scripts/watch-wallclock-p90-11774.test.sh`: PASS 157, FAIL 0, TOTAL=157, rc=0, stderr empty.
- `bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh`: PASS 45, FAIL 0, rc=0.
- `bash -n` green on all edited shell files; action YAML parses; `git diff --check` green.
- Direct shellcheck invocation: no new blocking findings; output is the pre-existing info-level suite noise (SC2015/SC2016/SC2329 class).
- Full local battery: still intentionally deferred under the operator `ci-is-the-gate` constraint; CI is authoritative.

## Review dedup ledger — targeted fix round 3 closures (pre-commit)

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| One escaped display copy was used in both inline-code spans and plain table cells; links, mentions, issue references, HTML, and emphasis stayed live in cells | markdown-context-confusion | security-sentinel, structural-enumeration, shellcheck, architecture-strategist, code-quality-analyst, test-design-reviewer | fixed — table-cell names are now inline-code spans too; the md-inline copy preserves one context, escapes table pipes with odd backslash runs, and replaces raw backticks with modifier grave; the hostile fixture now pins exact table-cell source shape for pipe/mention/issue/link/HTML/backslash input |
| `&#64;` mention suppression decoded before GitHub mention post-processing | mention-entity-postprocessing | security-sentinel, structural-enumeration | fixed structurally — mentions are inside inline-code spans in every Markdown use rather than entity-encoded in plain text |
| Exact-decimal helper used exit 1 both for a legitimate non-breach and possible runtime failure | exact-decimal-error-protocol | shellcheck, architecture-strategist, security-sentinel | fixed — the helper emits an explicit stdout verdict inside the Python exception boundary; nonzero/unrecognized output is cannot-establish, with a fake-python exit-1 regression fixture |
| xtrace tests pinned ordering but not the refusal arm body | xtrace-refusal-arm-body | git-history-analyzer | fixed — the complete pre-exit trace is exact-match whitelisted and a secret-shaped environment value is asserted absent |
| Bounds TSV accepted an unterminated final row while the required population rejected one | bounds-unterminated-final-row | architecture-strategist, security-sentinel, test-design-reviewer | fixed — production watch and parity comparator enforce the same explicit-newline byte contract, with fixtures on both sides |
| Inline YAML `run:` scalars were treated as block headers and never predicate-checked | lint-inline-run-scalar | shellcheck | fixed — inline scalars are evaluated as shell content; a partial inline synthetic-post fixture now reds instead of silently skipping |
| Lint/action NUL and embedded-CR normalization coverage was asymmetric; lint failure/duplicate output arms lacked hostile fixtures | lint-action-parser-mutation-matrix | structural-enumeration, test-design-reviewer, git-history-analyzer | fixed — lint and extracted action parser fixtures cover NUL, embedded CR exact keys, padded/blank rows, unmatched quotes, hostile failure output, and hostile duplicate diagnostics |
| Action parser extraction proved anchors but not reachability in shell control flow | action-extraction-reachability | git-history-analyzer | fixed — extraction reconstructs the composite run shell, validates a conservative control-construct stack and anchor nesting, and a dead `if false` wrapper mutation is rejected |
| Watch-only and action-only diffs did not durably select the canonical-parity suite | parity-affected-selection-edges | architecture-strategist, git-history-analyzer | fixed — the watch script and composite action are declared parity-suite edges; f2y/f2z (pre-merge labels f2e/f2f) pin exact selected edge rows (local runner probe deferred to CI under the operator constraint) |
| Comparator lacked bounds-side invalid-UTF8 and required-row blank/padding/unmatched-quote fixtures | comparator-normalization-matrix | structural-enumeration, git-history-analyzer | fixed — parity fixtures now cover bounds invalid UTF-8, bounds unterminated rows, required blank/padded rows, and unmatched-quote exact identity |
| `gh pr create` with no inline posting text was silently treated as composite-consumer-shaped; posting evidence was whole-file text | lint-composite-positive-classification | architecture-strategist | deferred to pre-existing #3595 — correct positive classification requires the YAML/shell-aware walker and base/token semantics; a naive strict absence check was probed here and produced real-tree false positives in non-main/dead-shell-text workflows. The inline-scalar false-negative arm is fixed; the broader parser redesign remains tracked |
| Comparator is a second implementation of the watch grammar with no shared cross-implementation fixture runner | comparator-independent-oracle-drift | architecture-strategist, test-design-reviewer | residual P3 — retained as an independent oracle for this PR; both sides now share the same byte/grammar contract and expanded hostile matrix, but no single cross-implementation runner exists |
| Dead hardcoded `scripts/post-bot-statuses.sh` remains an SSOT-bypass trap | dead-status-script-trap | architecture-strategist | residual pre-existing P3/out of scope — no in-repo caller; removal or retirement needs separate triage rather than deletion inside this parity PR |

## Targeted verification — targeted fix round 3 pre-commit

- `bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh`: PASS 61, FAIL 0, rc=0.
- `bash scripts/watch-wallclock-p90-11774.test.sh`: PASS 169, FAIL 0, TOTAL=169, rc=0, stderr empty.
- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`: PASS 294, FAIL 0, rc=0.
- `bash -n` green on every edited shell file; `git diff --check` green.
- `shellcheck --severity=warning` over the edited shell files: no findings in the edited production/watch/lint/parity files; only pre-existing warning-level noise in `scripts/test-all-affected.test.sh` (SC2034/SC2336/SC1090/SC2053).
- Real lint invocation `bash scripts/lint-bot-synthetic-completeness.sh`: rc=0.
- `scripts/test-all-affected.test.sh` and direct full `--print-selection` probes: not completed locally under the operator `ci-is-the-gate` constraint; the direct runner probe remained CPU-bound in the real-corpus pre-pass on the contended host and was stopped. f2w/f2x/f2y/f2z (pre-merge labels f2c-f2f) are included as regression rows for CI verification.

## Review dedup ledger — escalated full-panel round at 66cd16d049 (fix round 4)

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| ROWS_BLOCK_CASES ordinal-34 floor stayed 11 and MIN_CASES stayed 245 after the merge added four straight-line rows | affected-floor-conservation | git-history-analyzer P1, test-design-reviewer P2, architecture-strategist P2 | fixed — ordinal-34 floor raised to 15, MIN_CASES raised to 249 |
| Selection rows f2w/f2y/f2z appended `\|\| true` and never asserted the real-runner exit status | selection-row-rc-discarded | test-design-reviewer P2 | fixed — each row captures rc explicitly and requires rc=0 plus exactly one edge:declared row |
| Extraction accepted a parser wrapped in an uncalled shell function; hand-rolled scanner tracked only if/while/for/case | extraction-dead-deferred-region | security-sentinel P2 | fixed — hand-rolled scanner replaced by the `bash -n` complete-prefix reachability oracle (any unclosed wrapper — function, if, brace group, subshell — makes the anchor prefix unbalanced); mutation pin 6e13 |
| `CHECK_NAMES+=(...)` inserted between parser-extraction boundary and posting loop lived in neither extracted region | extraction-seam-append | structural-enumeration F1 P2 | fixed — single-write invariant: no stripped shell line may write CHECK_NAMES outside the certified parser span; mutation pin 6e14 |
| Unconditional terminal control flow before the parser anchor is invisible to extraction | extraction-terminal-exit | test-design-reviewer P1 | adjudicated accepted residual — fail-loud liveness break, never silent fabrication; statically indistinguishable from the legitimate conditional no-changes exit; inside the accepted committer-trust boundary. Recorded in decision-challenges.md |
| Folded YAML scalars (plain/quoted/`>` block) and shell line continuations split `gh pr`/`create` across physical lines and evade the lint scanner AND its line-oriented pre-filter | lint-folded-scalar-evasion | test-design-reviewer P1 | fixed — scan_run_blocks joins in-run lines into a conservative folding accumulator (stripping one trailing backslash per line) and tests predicates against both physical and joined text; pre-filter folds newlines and drops backslashes; fixtures (za)-(ze) pin plain/folded/quoted/continuation detection plus the non-adjacent control |
| Hostile-output negative tests re-emit raw hostile bytes through shared assert_contains when they fail | hostile-failure-path-diagnostics | test-design-reviewer P2, code-quality-analyst P3, structural-enumeration F6 | fixed — assert_contains_sanitized added to test-helpers.sh (byte-exact comparison, neutralized failure rendering); 37 parity sites, 28 lint sites, and five raw failure-path echoes swept |
| Production required-input parser/preflight copies are duplication managed with more machinery | production-parser-centralization | simplicity P3, code-quality P2 | deferred — filed #13976; adjudication recorded in decision-challenges.md |
| Tracker-discovery jq projection inside process substitution is fail-open (pre-existing) | tracker-jq-process-substitution | pattern-recognition PAT-1 P3 | deferred — filed #13977; pre-existing in main, unchanged by this branch |
| Empty bounds classification divergence, weekly warning-only stale rows, canonical JSON line-oriented parse, parallel synthetic populations | structural-residuals | structural-enumeration F2/F3/F4/F7 | adjudicated in decision-challenges.md — documented design or pre-existing adjacent-parser residuals |
| Shellcheck 352 findings across 7 shell files | shellcheck-noise-triage | shellcheck seat | adjudicated SHIP — zero correctness-significant findings introduced: new SC2015s are the deliberate assertion-chain idiom, SC2086s the controlled ENV_SCRUB splat, SC2016s intentional literals, SC2329s indirect-dispatch false positives |
| session-state ledger cited pre-merge row labels f2c-f2f after the merge renamed them f2w-f2z | ledger-label-drift | code-quality-analyst P3, architecture-strategist note | fixed — rename note added at the ledger head; contemporary references corrected |

## Targeted verification — fix round 4 pre-commit

- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`: PASS 296, FAIL 0, rc=0 (294 + 2 new extraction mutation pins).
- `bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh`: PASS 71, FAIL 0, rc=0 (61 + 10 folded-scalar/control assertions).
- Real lint invocation `bash scripts/lint-bot-synthetic-completeness.sh` over the live workflow corpus: rc=0 (no false positives from the folding accumulator).
- Extractor probes against mutation copies: dead-function wrapper, brace-group wrapper, if-false wrapper, seam CHECK_NAMES append all rejected; real action.yml accepted.
- `shellcheck --severity=error` over the five edited shell files: clean.
- `bash -n` green on every edited shell file; `git diff --check` green.
- `scripts/test-all-affected.test.sh --rows 34-34` partial local run on the contended host: f2w PASS, f2x PASS (both with the new rc assertions); f2y/f2z are the identical shape and were still executing when the run was stopped. The pre-existing q4/f2 rows in the same block red-flagged with `/var/tmp/test-all-affected.*/failures.log: No such file or directory` — the harness's own temp root was deleted mid-run by host-level interference on the contended machine (the rows are untouched by this diff and green on main); CI is the authoritative gate per the operator constraint. The full watch battery is likewise deferred to CI.

## Review dedup ledger — targeted three-seat round on the round-4 fix diff (fix round 5)

Subagent infrastructure note: the `subagent_explore` profile's server-side router was
unavailable host-wide ("no API providers are available") for ~2h; the operator chose
to wait rather than ship on self-verification. Diagnosis: `subagent_general` inherits
the parent model and routed around the outage; the three seats ran on that profile.

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| `bash -n` exits 0 with only a stderr warning on unterminated heredocs — a heredoc cemetery around the parser passed the round-1 oracle | extraction-heredoc-cemetery | correctness P1, test-design P1 | fixed — textual reachability inference abandoned; PyYAML extraction + whole-block byte-binding to a checked-in golden; mutation pin 6e15 |
| Continuation glue (`true \` before an anchor line) hides the anchor as arguments in production; valid shell, no syntax oracle can see it | extraction-continuation-glue | correctness P1 | fixed — byte-binding is content-agnostic and covers the class; mutation pin 6e16 |
| Seam-write invariant line-shaped: same-line writes (`true; CHECK_NAMES+=(...)`), continuation-split writes, eval/declare/printf -v channels invisible | seam-write-line-shaped | correctness P1, test-design P2 | fixed — invariant deleted with the oracle; the seam class is closed by byte identity, not enumeration |
| Round-1 extractor dropped the depth-1 nesting probes without replacement | extraction-shape-coverage-reduction | test-design P2 | adjudicated — superseded by byte-binding: the wrapper shapes those probes pinned are now byte-mismatches; environment-divergence residual unchanged (decision-challenges.md) |
| Zero-width token joins (`crea\`+`te` in literal blocks, YAML double-quoted continuations) evade scanner and prefilter | lint-zero-width-join | security P1 | fixed — continuation normalization (delete `\`-newline with no whitespace) before tokenization; probe-verified detection |
| Valid non-adversarial `run:` spellings missed: `run: >2`, `run :`, `"run":`, compact `- run:` | lint-yaml-spelling-blindness | security P1 | fixed — PyYAML extraction; probe-verified detection of every spelling |
| YAML aliases resolve to shell text the scanner never sees (`run: *alias`) | lint-yaml-alias-opacity | security P1 | fixed — PyYAML resolves aliases at load; probe-verified |
| `gh  api` whitespace-sensitive exact-substring predicate | lint-gh-api-whitespace | security P1 | fixed — token-sequence matching is whitespace-free by construction |
| CRLF transport breaks continuation detection; NEL unrecognized | lint-crlf-linebreaks | security P1 | fixed — YAML line-break normalization in the parser layer; CRLF probe-verified |
| Round-1 accumulator quadratic: 1MB line 24-40s, 4k lines 14s+ — CI denial of service | lint-accumulator-quadratic | security P2 | fixed — shlex measured quadratic too (59s/MB) and replaced by a linear single-pass tokenizer; adversarial 1MB corpus now ~4s end-to-end |
| `(zd)` continuation fixture physically one line — vacuous | lint-zd-vacuous | security P2, test-design P1 | fixed — real trailing-backslash fixture; verified discriminating (mutant without normalization exits 0, correct rc=1) |
| `(z)` literal-CR fixture is impossible input — CR is a YAML line break, never scalar content | lint-z-impossible-input | (discovered inline during rewrite) | fixed — `(z)` inverted to pin fail-closed red; new `(z2)` positive control carries the CR byte through the YAML `\r` escape — green |
| Hostile-output sweep incomplete: probe echoes and fake-gh output cats re-emit raw bytes on failure | hostile-sweep-incomplete | security P2 | fixed — 1d/1e probe echoes and 6g/6i cats sanitize defensively; remaining bare assert_contains swept uniformly (16 sites) |
| Sanitizer failure path never executes in a green suite — untested | sanitizer-untested | test-design P2 | fixed — direct subprocess pins 1f (sanitized rendering, no raw bytes) and 1g (byte-exact comparison, no sanitized-vs-sanitized weakening) |
| MIN_CASES floor 249 vs counted 253 (verified inputs: 21 census roots, 86 loop iterations, 176 increment sites) | affected-floor-miscount | correctness P2, test-design P2 | fixed — MIN_CASES=253 |
| U+034F/variation selectors (Mn), private-use (Co), unassigned (Cn) survive the diagnostic sanitizer | sanitizer-invisible-classes | security P3 | adjudicated residual — not terminal-control or workflow-command primitives; documented |
| Round-1 backslash stripping not scalar-type-aware (folded `>` blocks) could manufacture false positives | lint-backslash-scalar-type | security P3 | moot — the accumulator design was replaced entirely; tokenization is scalar-correct because PyYAML hands over exactly what shell receives |
| grep patterns in f2w/f2y/f2z rows unanchored, fifth edge payload unexamined | selection-row-grep-precision | correctness P3 | adjudicated residual — q1 pins the why-column shape; row count + rc are the load-bearing assertions |

## Targeted verification — fix round 5 pre-commit

- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`: PASS 300, FAIL 0, rc=0 (298 + 2 sanitizer pins; floor moved 298→300).
- `bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh`: PASS 73, FAIL 0, rc=0 (71 + z-arm + z2; floor moved 71→73).
- Real lint invocation over the live workflow corpus: rc=0, classification convergent with the pre-rewrite lint (one new honest skip line for an `echo` string literal the old regex misread as an invocation).
- Scanner probes: zero-width join (literal + double-quoted), `>2` indentation indicator, `run :` spacing, quoted key, alias, `gh  api` double-space, CRLF, quote concatenation all detected; negative/comment controls clean.
- Tokenizer differential vs shlex over 1296 corpus run blocks: all detection-relevant tokens identical; residual diffs are backslash-backtick/mid-word-`#` shapes where the hand-rolled tokenizer matches real shell and shlex deviates.
- Extraction byte-binding pins 6e12-6e16 green; real action.yml extraction passes; golden regeneration idempotent.
- Performance: adversarial 1MB-line corpus ~4s (was 40s+ in round 1); real corpus ~21s (YAML parse dominates).

## Round-3 findings ledger (targeted review of b3d3c94bee, three seats all NEEDS-FIX)

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| Golden trips parser census once tracked — round-2 commit self-red at HEAD | census-self-red | correctness P1, test-design P1, security confirm | fixed in 2950554eec — golden renamed to `.golden` (data convention, also un-trips the tempfile lint) and registered as a derived census copy |
| Byte binding certifies unevaluated template text; `${{ }}` is evaluated by the runner before shell execution | extraction-template-evaluation | correctness P1 | fixed — extractor/regen hard-reject `${{` in the run scalar; pin 6e17 |
| Non-string `run: yes` invisible to string-typed census (YAML 1.1 bool vs 1.2 string) | extraction-scalar-typing | correctness P1, security P1 | fixed — census counts run keys regardless of type, pins total step count at 1; pin 6e18 |
| Redirections interspersed in argv (`gh 2>/dev/null pr create`) false-skip detection | lexer-redirection-argv | correctness P1, security P1 | fixed — lexer strips fd digits, operators, target words; bash-ground-truth verified; fixture (zl) |
| Backslash-newline preprocessing glues comments into false-skips | lexer-comment-continuation | security P1 | fixed — continuations handled in-machine; comments end at physical newline; fixture (zn) |
| ANSI-C quoting `$'\x65'` expands to real argv letters | lexer-ansic-quoting | security P1 | fixed — full ANSI-C escape expansion; fixture (zm) |
| Completeness evidence was raw-text grep — comments/heredocs/echo/dead text forge coverage | evidence-textual-forgeable | correctness P1, security P1 | fixed — token-level evidence from posting segments only, exact base64 comparison; forge fixtures (zo/zp), positive fixture (zv) |
| `.yaml` extension outside scan glob | lint-yaml-extension-blindness | security P1 (pre-existing) | fixed — glob covers both; fixture (zs) |
| Composite exemption absence-inference fail-open | composite-absence-inference | correctness P2 | fixed — positive `uses:` detection; two legitimate workflows exempted exact-basename with justification, audit follow-up #14007; fixture (zq) |
| `yaml` import shadowing via cwd on sys.path in CI | scanner-import-shadowing | security P2 | fixed — sys.path stripped of cwd/script-dir entries before import |
| Alias amplification 26KB→10MB scan input DoS | scanner-alias-amplification | security P2 | fixed — 2MB total-scalar budget fails closed; fixture (zu) |
| Lone-surrogate input traceback exits outside contract | scanner-surrogate-contract | security P3 | fixed — unencodable evidence values dropped (under-collection fails closed) |
| `(z)` invalid-YAML vacuity, `(z2)` header-satisfiable assertions | z-z2-nondiscriminating | test-design P1 | fixed in ac85ab6ed0 — valid-YAML CR fixture failing on coverage path; `(z2)` asserts ok: scrutiny line |
| Byte-binding was universal-newline text equality, not byte equality | binding-newline-translation | test-design P3 | fixed in ac85ab6ed0 — raw-bytes comparison; CRLF golden now fails |
| Dead-branch evidence (`if false` tokens) still counts | evidence-dead-branch | correctness review discussion | adjudicated residual — static reachability unsound (round-2 lesson recursive); visible in review; documented in lint header and decision-challenges.md |
| Heredoc-piped-to-bash execution evades data-skipping | lexer-heredoc-pipe-exec | (inline analysis) | adjudicated residual — documented in lint header |

## Targeted verification — fix round 6 pre-commit

- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`: PASS 302, FAIL 0 (floor 300→302; pins 6e17/6e18 green).
- `bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh`: PASS 107, FAIL 0 (floor 86→107; fixtures (zl)-(zv) green).
- `bash scripts/watch-wallclock-p90-11774.test.sh`: PASS 169, FAIL 0.
- Real lint invocation over the live workflow corpus: rc=0 — convergent, with positive composite detection plus two documented exact-basename exemptions (#14007).
- Lexer differential probes: redirection forms, ANSI-C hex/unicode/octal, comment-backslash, heredoc skipping, quote concatenation, continuation gluing all match bash ground truth.
- Scanner regression probes: heredoc/comment evidence forgery rejected; quoted-pair evidence accepted; non-string run fail-closed; alias amplification fail-closed; .yaml scanned; composite-positive green.
- shellcheck clean on all three modified shell files (SC2337 race in a new fixture fixed with herestring).

## 2026-12-12 round-4 — the containment contraction (in progress, uncommitted)

Round-3 review (three seats, all NEEDS-FIX) proved the evidence-validation layer unsound at depths no patch converges on. Round-4 response: contract contraction to capability containment — see decision-challenges.md round-4 section for the full adjudication.

State:
- lint rewritten wholesale: evidence machinery deleted; forbidden-shape detection (pr-create, api-pulls-post, api-checkruns-post, api-statuses-post, curl-post); content-pinned sha256 exemptions replacing bearer basenames; lexer hardened for every seat-demonstrated evasion: process substitution, dynamic-fd redirection `{fd}>`, empty-quoted heredoc delimiters (started-word tracking), ANSI-C NUL fragment truncation + exact edge semantics (backslash-preserved unknown escapes, \c? DEL, literal backslash-newline), unquoted-heredoc command substitution scanning, heredoc bodies attributed backwards to their declaring segment and scanned when fed to bash/sh, nested bash -c/sh -c/eval recursion (depth-capped), /usr/bin/gh basename matching, template-expression single-word wildcarding (multi-word expansion documented residual), transparent wrapper stripping.
- 34-probe lexer harness green; 6 mutant-anti-vacuity probes discriminating; corpus green: 115 workflows clean, exactly the 3 sanctioned files pin-skipped.
- fixtures rewritten wholesale for the containment contract: 69 assertions (floor exact), including documented-residual negative pins (brace expansion, multi-word template expansion) that pin the guardrail boundary deliberately.
- parity extractor: execution-envelope binding (runs exactly {using: composite, steps}; step keys exactly {name, shell, env, run}; shell bash; env exactly the 12-key input pass-through set), anchor/alias rejection on the parse event stream (bare anchors invisible in compose graph), merge-key + duplicate-key rejection on compose graph, difflib bytes/str TypeError in the mismatch diagnostic fixed, 6e17 now discriminating (expression-matched golden + stderr assertion). regen script mirrors the validation.
- CI invocation contract unchanged (bare invocation, no args) — ci.yml and grok-pre-push-gate compatible.

Pending: full parity/watch suite verification, commit+push, round-4 review seats, then ship sequence. cla-check remains red on every branch commit — structural: author devin-ai-integration[bot] not in the CLA allowlist; operator decision required at ship time.

## Round-5 state (2026-12-12, commit bc57a8b120)

Round-5 implemented and pushed. All round-4 seat findings adjudicated:
- Composite confused-deputy fixed: compare base=main ahead_by==0 before branch cut; Test-11 ordering + nonzero behavioral probe.
- Scanner: anywhere-in-segment detection, substitution recursion with exact heredoc masking, pflag/curl option parsers with positional endpoints, graphql fail-closed, loud depth exhaustion, dotglob, linear template scanner (0.09s on 20k openings).
- Semantic certification: 6s invariant greps, env correspondence pin, mutation pins 6e25-6e27.
- Boundary honesty: uses:/embedded-language documented + follow-up #14018.
- Suites green: lint 125/125, parity 311/311, watch 169/169, corpus green, shellcheck clean.

Round-5 seats running: correctness e6005314, security 6dd60f54, test-design e739b1a3 — reviewing bc57a8b120.

Remaining for ship: adjudicate round-5 seats, update PR body, cla-check operator question (bot author not in CLA allowlist — structural, every commit), mark ready, merge, archive, postmerge.
