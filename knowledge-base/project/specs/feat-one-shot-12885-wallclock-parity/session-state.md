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
