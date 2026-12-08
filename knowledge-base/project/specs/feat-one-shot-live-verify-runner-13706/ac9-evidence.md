# AC-9 evidence: #10082 stack fix (2026-12-08)

Host: `ulimit -H -s` = `unlimited`. semgrep 1.188.0. Target: `apps/web-platform/scripts/live-verify/run.ts`. The `.ts` target is deliberate: the #10082 symptom was a segfault on `.ts` input.

| Run | Soft stack | semgrep rc | Result |
|---|---|---|---|
| (a) gate, `( ulimit -S -s 16384; bash plugins/soleur/skills/review/scripts/review-scan-gate.sh run.ts review-scan-gate.sh )` | raised to unlimited by the gate | 2 | receipt `SOLEUR_REVIEW_SCAN_GATE refuse engine=mixed files=2 rules=0 findings=0 scanned=0 unscannable=0`; stderr `review-scan-gate: semgrep rc=2 stack soft=unlimited` (no finite `stack soft=` line) |
| (b) direct, five gate configs, `--json` | unlimited | 2 | `Ran 219 rules on 1 file`, `Scan completed successfully`; the only `errors[]` entry is `Rule parse error in rule ...soleur.tls-cert-verification-defeated: Invalid pattern for Bash` (#13241); no `exited with -11` or `Segmentation` |
| (c) negative control, (b) at a finite limit | 16384 | 2 | stderr `semgrep-core exited with -11!`; JSON `errors[]`: `the engine was killed` |

What this shows: the stack raise removes the segfault. The gate's remaining refusal is caused by #13241, not by this PR. `--metrics=off` was not used, because semgrep refuses `--config=auto` with metrics off.
