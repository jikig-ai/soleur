# AC-9 evidence: #10082 stack fix (2026-12-08)

Host: `ulimit -H -s` = `unlimited`. semgrep 1.188.0. Target: `apps/web-platform/scripts/live-verify/run.ts`. The `.ts` target is deliberate: the #10082 symptom was a segfault on `.ts` input.

| Run | Soft stack | semgrep rc | Result |
|---|---|---|---|
| (a) gate, `( ulimit -S -s 16384; bash plugins/soleur/skills/review/scripts/review-scan-gate.sh run.ts review-scan-gate.sh )` | raised to unlimited by the gate | 2 | receipt `SOLEUR_REVIEW_SCAN_GATE refuse engine=mixed files=2 rules=0 findings=0 scanned=0 unscannable=0`; stderr `review-scan-gate: semgrep rc=2 stack soft=unlimited` (no finite `stack soft=` line) |
| (b) direct, five gate configs, `--json` | unlimited | 2 | `Ran 219 rules on 1 file`, `Scan completed successfully`; the only `errors[]` entry is `Rule parse error in rule ...soleur.tls-cert-verification-defeated: Invalid pattern for Bash` (#13241); no `exited with -11` or `Segmentation` |
| (c) negative control, (b) at a finite limit | 16384 | 2 | stderr `semgrep-core exited with -11!`; JSON `errors[]`: `the engine was killed` |

What this shows: the stack raise removes the segfault. The gate's remaining refusal is caused by #13241, not by this PR. `--metrics=off` was not used, because semgrep refuses `--config=auto` with metrics off.

# AC-11 evidence: the PR's own scan (2026-12-08)

**Gate receipt** (review range, 20 paths, 10 source/shell files): `SOLEUR_REVIEW_SCAN_GATE refuse engine=mixed files=10 rules=0 findings=0 scanned=0 unscannable=0`. Its stderr: `review-scan-gate: semgrep rc=2 stack soft=unlimited`. The zero counts are not measurements: the gate refuses on semgrep's exit code before it parses output or starts its shellcheck pass.

**Manual rerun**, with an unlimited stack and the five gate configs on the same 10 files: `Ran 222 rules on 10 files`, 0 results, no `-11`. Its `errors[]` holds four entries, not one:

| Level | Type | Where | Status |
|---|---|---|---|
| error | Rule parse error | `soleur.tls-cert-verification-defeated` | #13241. It makes semgrep exit 2, so every custom `soleur.*` rule went unrun. |
| warn | Syntax error, line 1 | `scripts/test-all.sh` | Pre-existing: the same error on origin/main's copy. The whole file failed to parse, so no structural rule checked it. |
| warn | Timeout | `express-ssrf` on `plugins/soleur/test/preflight-discoverability-test.test.ts` | That file's diff is one constant and comments. |
| warn | PartialParsing | `review-scan-gate.sh`, the `10#` arithmetic lines | Pre-existing, outside this PR's changes. |

**Shellcheck**, run separately at `-S warning` on every changed shell file: 0 warnings on all of them except `scripts/test-all.sh`, which has 10 both on this branch and on origin/main.

**Deviations from AC-11 as written.**
1. The gate still refuses. The cause is #13241, which the CTO ruled out of this PR (Q12).
2. AC-11(2) expected errors[] to name only the #13241 rule. It also holds the three warnings above. None of them can cause the refusal: `--error` without the custom rules exits 0 on the same files.

No clean SAST claim is made for this PR. The gate's blindness to per-file `Timeout` and `Syntax error` entries predates this PR and is filed as #13781.
