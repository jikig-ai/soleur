# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-25-fix-factory-worker-contract-runner-residuals-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14460-worker-runner-residuals-20261225T210959Z

- cto_spawns: 0 in this context after planning

### Errors
- Two deepening seats (data integrity, test design) hung on a final command and were stopped; both reported from what they had read.
- The conditional R2 write follows the Cloudflare docs and has not been tried against live R2.
- Not run: web-platform vitest, functional-discovery, advisor consult, spec-flow analyzer, the run-every-agent fan-out (five chosen seats ran instead).

### Decisions
- DI-4: an acknowledged purge receipt stands only for its own erasure; conditional write.
- PERF-1 and PERF-1r: 8 in-flight sends, earliest deadline first; slow-retry ceiling counts from stage completion; retry logs counted per reason.
- S-01 and A5: only the verifier refuses separators; one shared privacy vector (erase); web-platform reads the JSON only.
- GH-5: the duration rows already exist; only the reason is recorded.

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:engineering:cto, learnings-researcher, code-simplicity-reviewer, typescript-reviewer, data-integrity-guardian, security-sentinel, test-design-reviewer, observability-coverage-reviewer

run_health_dir: .soleur/runs/feat-one-shot-14460-worker-runner-residuals-20261225T210959Z

## Operator Constraints

- constraint: Technical forks go to soleur engineering cto. CI pins Terraform 1.10.5.
- constraint: Run scripts battery-tag-authorship.test.sh before marking a PR ready.
- constraint: Post Review-Evidence in the machine format. Review seats run no gh, doppler or ssh.
- constraint: Keep local runs light, cap the longer check with systemd-run at 2 cores and 4 GB, and never drop a test to save time.
- constraint: 14503 holds stand, prepare and verify only. No terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads without an explicit per-command go.
- constraint: A Doppler probe uses an invalid token against a non-existent name.

## Review Phase (panel on daf45a084db409fb18e23225c76d2ff163a181c1)

- 14 of 14 seats reported, no P1. dedup: 57 raw -> 40 unique. Risk tier none, class code, design-risk no.
- The fixes add rows to the plan's matrices. Where the plan says "floor" for the vector count, the count is now exact.

| raw finding | canonical defect | reporting seat(s) | planned fix commit |
|---|---|---|---|
| O-1 (P2), O-3, PRS-1, AS-2 | D1 Diagnosis query filters on a field that is not there | observability, pattern, architecture | first review fix commit |
| O-2 (P2), AS-4 | D2 `instanceResult` named as lower urgency in row (viii) | observability, architecture | first review fix commit |
| AS-1 (P2) | D3 No step exercises the conditional R2 write live | architecture | first review fix commit |
| DIG-1 (P2) | D4 Runbook does not say when an acknowledged receipt counts | data-integrity | first review fix commit |
| AS-3, DIG-4 | D5 No recovery step for `acknowledged_before_erase` | architecture, data-integrity | first review fix commit |
| AS-5 | D6 ADR says "the other fields", `direction` is not checked | architecture | first review fix commit |
| AS-6, O-4, SEC-2, H-2 | D7 `deadline_passed_unsent` read as "never sent" | architecture, observability, security, git-history | first review fix commit |
| O-5 | D8 No query for abandoned and retried callbacks | observability | first review fix commit |
| CQ-3, PRS-3, S2, H-1 | C1 Backoff parameter named for the wrong interval | code-quality, pattern, simplicity, git-history | first review fix commit |
| CQ-1, DIG-3 | C2 An attempt older than the erase replaces a receipt of the new cycle | code-quality, data-integrity | first review fix commit |
| CQ-2, DIG-2 | C3 The etag does not cover the tombstone; not stated | code-quality, data-integrity | first review fix commit |
| CQ-4 | C4 Workflow header on `storedResult` incomplete | code-quality | first review fix commit |
| CQ-5, SEC-1, H-3 | C5 `replaceFile` comment on failure, symlinks and temp files | code-quality, security, git-history | first review fix commit |
| TS-R1 | C6 Native `put` typed `unknown` | typescript | first review fix commit |
| TS-R2, PRS-2 | C7 Receipt fields undocumented, tombstone key built at three sites | typescript, pattern | first review fix commit |
| S1 | C8 `acquire` relies on its caller for an aborted signal | simplicity | first review fix commit |
| TDR-1 (P2) | T1 No test aborts one of several waiters | test-design | first review fix commit |
| TDR-2 (P2) | T2 No test replays the purge workflow | test-design | first review fix commit |
| TDR-3 (P2) | T3 No test reads `lastAt` after a second attempt | test-design | first review fix commit |
| TDR-4 | T4 T12 does not state its limit | test-design | first review fix commit |
| TDR-5 | T5 Modes of `HEAD` and `config` unchecked | test-design | first review fix commit |
| TDR-6 | T6 Conflict event `reason` unchecked | test-design | first review fix commit |
| TDR-7 | T7 1 s real-time bound in `settlesSoon` | test-design | first review fix commit |
| S3, PRS-5 | T8 Hanging transport and row seed written twice | simplicity, pattern | first review fix commit |
| S4 | T9 `seedReceipt` wider than its callers | simplicity | first review fix commit |
| PRS-4 | T10 Native bucket stubs ignore `onlyIf` | pattern | first review fix commit |
| SE-1 (P2) | G1 Bare `.ts` specifier accepted | structural-enumeration | first review fix commit |
| SE-2 (P2) | G2 Quote or semicolon before `from` hides an import | structural-enumeration | first review fix commit |
| SE-3 (P2) | G3 Import after other text on its line hidden | structural-enumeration | first review fix commit |
| SE-4 (P2) | G4 Floors do not show that every file was read | structural-enumeration | first review fix commit |
| SE-5 (P2) | G5 Vector count is a floor | structural-enumeration | first review fix commit |
| SE-6 (P2) | G6 tsconfig `exclude` not read | structural-enumeration | first review fix commit |
| SE-7 (P2) | G7 Subdirectories of `test/` not read | structural-enumeration | first review fix commit |
| SE-8 (P2) | G8 `.mts`/`.cts` ignored | structural-enumeration | first review fix commit |
| SE-9 (P2) | G9 Block-commented right line accepted | structural-enumeration | first review fix commit |
| SE-10 (P2) | G10 `direction:` check not tied to the privacy call | structural-enumeration | first review fix commit |
| SE-11 (P2) | G11 Quoted literals read from comments | structural-enumeration | first review fix commit |
| SE-12 (P2) | G12 Commented `SEGMENT_ID_RE` import accepted | structural-enumeration | first review fix commit |
| H-4 | False alarm: both reasons the runbook names exist in `runner-purge-workflow.ts` | git-history | none |
| TDR-8 | A Worker redaction timing test, not in this diff, can fail under load | test-design | none; recorded here |

Class ledger (P2 findings on guard tests):

- class=import-scan-window (SE-1 to SE-4) round=1 class-fix=landed run-time-binding=yes, Bun's parser reads every file and the file list is compared with an independent listing; residuals are in the scan's header
- class=vector-count-slack (SE-5) round=1 class-fix=landed run-time-binding=yes, exact count in all three consumers
- class=tsconfig-window (SE-6 to SE-8) round=1 class-fix=landed run-time-binding=yes, recursive listing, closed key set
- class=parity-reads-comments (SE-9 to SE-12) round=1 class-fix=landed run-time-binding=yes, the TypeScript parser blanks comments before every parity read
- class=single-element-tests (TDR-1 to TDR-3) round=1 class-fix=landed run-time-binding=n/a
