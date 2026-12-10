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
