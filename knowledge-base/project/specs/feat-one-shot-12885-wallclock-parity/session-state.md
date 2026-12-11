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

## Review dedup ledger — targeted fix round 1

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| Whitespace-denting `::` does not neutralize modern runner commands; legacy `##[` is parsed mid-line | workflow-command-introducer-neutralization | security-sentinel, architecture-strategist, code-quality-analyst | fixed — introducer bytes are broken in watch/comparator display output; modern, Unicode-whitespace, and legacy midline fixtures added |
| Parser copies can derive different identities for Unicode-edge names under UTF-8 locales | parser-locale-whitespace-identity | architecture-strategist | fixed — lint/action parsers pin byte locale; action extraction and lint UTF-8 fixtures prove U+2000 preservation |
| f2c did not prove the declared TSV edge independently of visible-operand derivation | affected-selection-declared-edge-isolation | test-design-reviewer | fixed — f2d isolates derivation in the sandbox and passes; full row-34 battery deferred to CI under operator constraint |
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
