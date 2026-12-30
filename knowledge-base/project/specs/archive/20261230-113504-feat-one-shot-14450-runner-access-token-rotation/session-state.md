# Session State

- run_health_dir: .soleur/runs/feat-one-shot-14450-runner-access-token-rotation-20261226T135940Z

## Operator Constraints

- constraint: The machine is contended, so rely on CI for the full battery and keep local runs light (systemd-run, 2 cores, 4 GB); never drop a test to save time.
- constraint: Run the ratchet lane only through the launcher in ship's ready-run-wait.md.
- constraint: Run scripts/battery-tag-authorship.test.sh before marking a PR ready.
- constraint: CI pins Terraform 1.10.5.
- constraint: Post Review-Evidence in the machine format.
- constraint: Technical forks go to soleur:engineering:cto.
- constraint: Review seats run no gh, doppler or ssh.
- constraint: Holds of issue 14503 stand. Prepare and verify only; each production command needs its own explicit go in the session.
- constraint: A Doppler probe uses an invalid token (dp.st.invalid...) against a non-existent name.
- constraint: The full duration regeneration must merge before any PR that edits runner-scripts.test.sh.
- ci-is-the-gate: the machine is contended, so rely on CI for the full battery and keep local runs light

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-26-feat-factory-runner-access-token-rotation-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

### Errors
- None blocking. Not provable offline: whether the live PUT returns client_secret, whether it accepts a past expiry, whether /rotate moves the version counter.

### Decisions
- One apply is enough: a version bump plans two update rows (token and Doppler secret). Proven with the locked providers on Terraform 1.10.5 and 1.17.3 against a loopback mock.
- Neither version attribute is set at A1 (the brief's literal 1 fails terraform validate alone); ruled by the CTO agent.
- token-rotation is admitted at access, host and tunnel_up; the version must rise; the wrapper compares the secret after the apply.
- Merge gate: PR 14706 first. SHIP-3 is done as the brief lists it.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto (2 rounds), review and research seats

## Work Phase
- Status: complete at c7c689e2f4. Local battery NOT executed per operator constraint; CI test is the gate.
- Full local runs before the last comment fix: main.test.sh 345 of 345, runner-scripts.test.sh 532 of 534 (both failures were a comment word; census rows re-run green). Repo-wide ratchets timed out locally: unmeasured, CI decides.

## Review Phase
- Panel: 11 of 11 seats at c7c689e2f4 (class code, tier none). P1 0, P2 7 raw, P3 40 raw.
- dedup: 47 raw -> 39 unique (6 P2, 33 P3)

| canonical defect | reporting seat(s) | fix |
|---|---|---|
| repair table: a signal after a good rotation has no row (P2) | architecture-strategist, observability-coverage-reviewer, code-quality-analyst, pattern-recognition-specialist | runbook part 5, message of the wrapper |
| repair table: a refusal before the apply has no row (P2) | code-quality-analyst, observability-coverage-reviewer | runbook part 5 |
| repair table: the cause is lost with the output (P2) | observability-coverage-reviewer, code-quality-analyst | runbook part 5 |
| leak path points to a procedure that deletes the token (P2) | architecture-strategist | runbook part 4 (D18) |
| overlap promised to cover a repair (P2) | pattern-recognition-specialist | runbook part 2 |
| `steady` without the dispatch mode and without a hold (P2) | code-quality-analyst | runbook part 2 |
| a rotation may change other attributes (P3) | general-purpose, security-sentinel | runner-plan-shape.sh (D16) |
| the check is tied to the set name (P3) | general-purpose | runner-closed-sets.sh (D17) |
| `/rotate` without a command that hides the answer (P3) | security-sentinel, code-quality-analyst | runbook part 4 |
| early refusals write no result file (P3) | pattern-recognition-specialist, code-quality-analyst, observability-coverage-reviewer | runbooks, wrapper header |
| cut-off answer printed as a status (P3) | security-sentinel | lib/runner-http.sh |
| surviving test edits TD-1 to TD-6, TS-1 (P3) | test-design-reviewer, typescript-reviewer | both suites |
| simplifications SI-1, SI-3 to SI-6, PERF-1 (P3) | code-simplicity-reviewer, performance-oracle | wrapper, Workflow, suite, ADR |
| other runbook wording (P3) | architecture-strategist, pattern-recognition-specialist, observability-coverage-reviewer, code-quality-analyst, test-design-reviewer | runbooks |

- Not changed: SI-2 (the refusal keeps the two version numbers, plan phase 1 item 3); GH-1 to GH-3 (settled by D1 to D9 or disclosed).

### Fix round 1 (range c7c689e2f4..fd08f9f506, 9 seats)
| canonical defect | reporting seat(s) | fix |
|---|---|---|
| a missing result file read as "nothing was applied" (P2) | simplicity, architecture, observability, pattern, code-quality | part 5: decided on the file's content or a shown refusal; a lost file goes to the killed-run row, which now comes first |
| `callback-rotation` after a leak without the dispatch mode (P2) | code-quality | part 4 |
| a second, live dispatch secret not named (P2) | pattern | part 4 names both sides |
| a refused first plan copies the checkout (P2) | performance, test-design | `make_rotation` |
| `/rotate` reads `~/.curlrc`, no time limit, no id lookup (P3) | security, code-quality | part 4 |
| repair row after `/rotate`; A3 precondition too wide; no receipt yet; PR text (P3) | architecture, observability, pattern | runbooks, PR body |
| the AS-19 row passes "now" for the start of the apply in half of the runs (P3) | test-design | a hook of 1.1 s |

- class=repair-table row that reads absent evidence round=1 class-fix=landed run-time-binding=n/a
- CI on fd08f9f506 (run 51978726399): red only on the credential census, fixture-relative-assert and grep-q-pipe-guard; all three fixed in 7d1b5734ad and green locally.
- Not changed: TS-2 (pre-existing: the give-up event never names the cause of the last failed attempt).

### Verification pass (1 seat, c179ef0250)
- 0 P1, 0 P2, 3 P3. No fix is open; the full CI run 51991794938 on that head is green.
- VER-1 to VER-3 (wording of cutover §3.4 and of part 5, rows 2 and 6) are not changed here: they go to the rehearsal PR, the first user of that text, through a comment on #14503.
- The ratchet lane has not run: the harness refused its launcher (it holds an `rm`), which needs the owner's approval. It is owed before ready.
- Correction to the round-1 table: the killed-run row is the third row, after the refusal row.

## QA and Compound
- QA: skipped, the plan's scenarios are Given/When/Then prose without executable steps. Unit suites and full CI run 51991794938 cover them.
- Compound: learning 2026-12-26-a-first-match-repair-table-read-a-missing-line-as-nothing-happened.md, one bullet in plan-sharp-edges.md. Archival is left to ship (it still reads decision-challenges.md).

## Ship
- 2026-12-30: PR 14706 is merged. `main` was merged in (95c21b5872) after the owner approved the push, the ratchet lane and later pushes of this branch during ship. No production command is covered: the holds of issue 14503 stand.
- Second fix round (docs only, base c179ef0250, the head of the last seat): two report-only seats read 329151bc7e, 0c5edec5a6 and ac7a901e60. 0 P1, 2 P2 (one point), 10 P3, all fixed in the commit after ac7a901e60. The verification seat also reads d965823c2e, which no seat had read.
- Done on 95c21b5872: main.test.sh 349 of 349, runner-scripts.test.sh 535 of 535, battery-tag-authorship 15 of 15, preflight, net-issue-flow.
- Still owed on the final head: ready-run-wait guards, token sweep, ratchet lane (approved, not run), CI, a new Review-Evidence comment, then ready and arm.
