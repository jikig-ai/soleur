# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20270101-102105-2026-12-30-feat-iron-proxy-repin-v067-plan.md
- Status: complete
- run_health_dir: .soleur/runs/repin-v067
- Technical-ruling gate: pass, 25 rows, cto_spawns=0 after planning

### Errors

- The holds stand in PR 2's own plan, not in this one (CTO ruling Q8).
- The hold record of this clone was written on PR 1's branch by mistake; it is for the pin move. It is lifted there only on the owner's word.

### Decisions

- PR 1 carries the recipe and everything that runs on today's pin; PR 2 carries the pin and the rows of the new binary.
- Memory is measured first on the new binary. If nothing fits, there is no re-pin.
- No publishing go is asked for before 2027-01-02 06:31 UTC.
- The hook gets a stricter reply check; a chain start gets one narrow second attempt.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, soleur:product:cpo and seven reviewers

## Operator Constraints

- constraint: FLAG CREDENTIAL BROKER stays off everywhere until the owner types a go for that exact step.
- constraint: Ask the owner separately before publishing an image; the owner clicks the approve job.
- constraint: Ask separately before any apply that changes the web hosts, before each measurement of step 6, and before deleting old images.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent, product ones to the CPO agent.
- constraint: Use Ref, not Closes, for 11637, 13946 and 14436 until the switch is proven.
- constraint: Post nothing to the iron-proxy project until the owner has seen the exact text and account.
- constraint: This repository is public. For findings still open in the pin, write counts only, never advisory ids or module names.
- constraint: Keep the checklist on 11637 current after each merge.

## Review Phase, 2026-12-30: findings on `248c68c799`

Class code, tier single-user incident (from the plan), design risk no. 14 of 14 seats returned. Scan gate `ok` for both copies (21 files, 225 rules, 3 known findings in tests). One line per finding after merging duplicates.

| Finding | Seats and ids | Priority | Result |
|---|---|---|---|
| An approved write's own header list was not held by any row | structural S1 | P1 | fixed `60a5e81046` |
| Memory limit below the live heap; cost not measured | performance PERF-1, PERF-5 | P2 | fixed `92494f48de`, CTO's fifth ruling |
| The reply guard copied every body | PERF-2, TS-1, CQ-2 | P2 | fixed `92494f48de` |
| A chain on its second start: end of its hook, shared limit, wait for the old group, what the reaper finds | TD-1, TD-2, TD-5, TD-6, CQ-13 (limit) | P2 | fixed `92494f48de` |
| A start that has already failed waits for the probe; a broken channel passes at the arm | TS-2, PAT-6 | P3 | fixed `92494f48de` |
| New log fields kept out of Sentry | TD-3 | P3 | fixed `92494f48de` |
| Copies of production values in the harness: container cap, heap sizes, ports, header list, body cap | PAT-1, PAT-2, PAT-5, PAT-8 | P2 | fixed `92494f48de` |
| Text cut or printed before the scrub; weak scrub test | PAT-3, SEC-2, TD-4 | P3 | fixed `92494f48de` |
| The probe is green for an unknown verdict or no rows; the workflow's call is not pinned | structural S2, S3 | P2 | fixed `92494f48de` |
| A second hook start, or an answer past the guard, would go unseen | structural S4, S5 | P3 | fixed `92494f48de` |
| Real-injector rows check one replay header on the forward leg only | PAT-4 | P3 | fixed `92494f48de` |
| An odd entry in the deny file | SEC-4 | P3 | fixed `92494f48de` |
| Unused options; the start number kept twice | simplicity S1, S2 | P3 | fixed `92494f48de` |
| Comments that do not match the code | CQ-8, CQ-10, CQ-11, TS-3, PERF-4, TD-8, TD-9 | P3 | fixed `92494f48de` |
| `port-taken-once` depends on the runner's speed | TD-7 | P3 | fixed `92494f48de` |
| Trigger paths and the row count of the workflow | CQ-4, CQ-5 | P3 | fixed `26e354ab59` |
| Alert runbook: `chain-cap`, memory kills, `attempts` without `reason`, `reply-guard` causes, slot time | AN-1 to AN-5, CQ-3, CQ-7, A1, PAT-7, UI-4, structural S6 | P2 | fixed `6e8089ba72` |
| Switch-on list without the hard memory limit | UI-1 | P2 | fixed `6e8089ba72`; tasks section 7 |
| ADR-325, C4 comment, plan and measurements | A2, A3, CQ-1, CQ-6, CQ-9, GH-2, DI-2, SEC-3, UI-2, UI-3 | P2 | fixed `6e8089ba72` |
| CI memory numbers older than the code | PERF-3, CQ-2 | P3 | the final head's numbers replace them |
| Rulings file without markers | LA-1, LA-6 | P2 | fixed `6e8089ba72` |
| Legal wording | LA-2 to LA-5 | P3 | fixed in the commit that adds this ledger, in the words of the CLO agent (fourth ruling) |
| Request trailers; a chunked upload broken off | SEC-1, DI-3 | P3 | PR 2, tasks 4.9 |
| Lost error code; cap refusals beside faults; a long function | CQ-12, CQ-13 (length), A4 | P3 | PR 3, tasks 7.6 |
| "The pin on main has not moved" in an older audit | GH-1 | P2 | rejected: dated text, true on its date |
| Second start on an ambiguous code 0 | GH-3 | P3 | rejected: ruled by the CTO agent, and the text says that code 0 proves nothing |
| The injector's environment is no longer `PATH` only | GH-4 | P3 | rejected: the exact value is tested |
| Head placeholder in the PR-3e addendum | DI-1 | P2 | kept: the final CLO read fills it |
| Second checks in `groupGone` and `hookGone` | simplicity S3, S4 | P3 | rejected: they guard against a missed event |

**Structural causes.** (1) A value written twice with nothing that compares the copies: half of the harness findings. Fixed by one shared module per value, or a test that compares it with production's file. (2) A text that states a cause where the code only sees an effect: the runbook and ADR findings.

**Coverage check** (which class is absent?), after the panel: two leads, both confirmed by reading and fixed as P3.

| Finding | Result |
|---|---|
| The kernel may end a chain that did not cause the shortage; nothing written said so | runbook, ADR-325 item 5, tasks 7.4 |
| Once the recipe is on main, the workflow would publish it before the ruled conditions hold; they stood only in this plan | runbook, "3. Publish" |

## Fix round 1, 2026-12-31: findings on `248c68c799..5cea1fc475`

12 of 12 seats returned: no defect in the server's code. CI added one of its own.

| Finding | Seats and ids | Priority | Result |
|---|---|---|---|
| A name that the port change had left behind broke `memory-peak-container.mjs`; the unit tests do not run that script | CI: `lint-webplat`, `runner-build` | P1 | fixed; the script passes in the runner image |
| The measurement jobs could turn green although a row failed: neither the exit codes nor a missing `if` was pinned | structural S7 | P1 | fixed |
| Rows `23f`, `23g` and `56h` did not check all five removed headers | structural S8 | P2 | fixed |
| Log text cut before the scrub, or passed on without it; the container script did not scrub | S9, SECF-2, PATF-1, PATF-2, PATF-4, F1-5 | P2 | fixed: one log tap, one scrub; S9 (b) in full only after the verification pass |
| A second hook start, a second answer, or a row's own memory settings would go unseen | S10 | P3 | fixed |
| Exit codes of the two suites; port draw; the container script's limits | S11, TDF-1, TDF-2, PATF-2 | P3 | fixed |
| "Collections since the burst" did not say if the heap number is older than the full load | F1-1 | P3 | fixed |
| Alert runbook: the kernel calls every Node process `MainThread`, not `node` (measured in the image); a kill for lack of memory is no reason to roll back; `render` without `attempts` | AN-F1, AN-F3, AN-F5, AF-3, CQF-1, CQF-2, CQF-4, SECF-1, UIF-1, UIF-3 | P2 | fixed |
| Publish conditions without the ruled exception, the memory rows or a way to read the dates | AN-F2, AN-F4, AF-2, SECF-3 | P2 | fixed, CTO's sixth ruling |
| Switch-on list without the kill drill and `memory.peak` | AF-1, UIF-2 | P2 | fixed |
| The window of the second start was described too wide | LA-7, DI-F1 | P3 | fixed, CTO's sixth and CLO's fifth ruling |
| Rulings files without the texts or markers of later rulings | LA-8, LA-9, PATF-3 | P3 | fixed |
| Comments and measurement notes | CQF-3, F1-2, F1-3, F1-4 | P3 | fixed |
| CI memory numbers older than the code | F1-6 | P3 | replaced: run 52861470154 |

class=pin-the-wire round=1 class-fix=landed run-time-binding=no (S7: the test reads the workflow and `measure.test.sh`; CI runs both)
class=value-written-twice round=1 class-fix=landed run-time-binding=yes (the container script imports the shared constants)

Lead's error: `da884b0fa9` was pushed before the verdict of the ratchet lane was read. It was red: `lint-integration-env-gates.sh` took a text in `held-burst.test.ts` for an environment gate. Fixed in `f6a63fb3b2`, lane green there.

## Verification pass, 2026-12-31, on `f6a63fb3b2`

One seat: 0 P1, 1 P2, 3 P3. No defect in the server's code; the legal texts, ADR-325 and the runbook agree with the code on the second start.

| Finding | Id | Priority | Result |
|---|---|---|---|
| Nothing held the exit code of the container memory step: S7 was fixed for two of three steps | VER-1 | P2 | fixed for the class: a test over all jobs and steps of the workflow |
| A reset of the exit code in the middle of a line went unseen | VER-2 | P3 | fixed, one filter for both files |
| The logger was scrubbed only while a tap was on | VER-3 | P3 | fixed: scrubbed once, at the start of the suite |
| Two source checks also read comments | VER-4 | P3 | fixed |

`fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`: these fixes go to the full panel.

class=pin-the-wire round=2 class-fix=landed run-time-binding=no (the test covers every job and step, so a new one is covered too)

## Escalated round, 2026-12-31, on `8d28f40dbf`

14 of 14 seats: 0 P1, 3 P2, the rest P3. No defect in the server's code, no row that passes falsely, no credential in a log. Attested in `c124d23945`.

| Finding | Id | Priority | Result |
|---|---|---|---|
| The tests held the workflow's text and `worst`, not the links between a row and its job | ST-1, ETD-1, ETD-2, PATE-1 | P2 | fixed at run time: each suite prints `EGRESS_ROWS suite=... passed=n/total`, and a step of its own asks for all |
| The container step accepted a summary line with `verdict=fail` | ST-2, ETD-1 | P2 | fixed: the line has to say `verdict=pass` |
| A pipe in a one-line step, `needs` on a job | ETD-3, TSE-2, ST note | P3 | fixed |
| Two callers at the same time could get one port | TSE-1 | P3 | fixed: a port is reserved before the first wait |
| Three drawn values of the probe were not registered; its stand-in check knew one base64 form | PATE-2, PATE-3, ST-3 | P3 | fixed |
| An error in a callback was printed by Node, unscrubbed | ST-4 | P3 | fixed |
| `server/logger.ts` did not start the workflow | ST note | P3 | fixed |
| A kill for lack of memory during the start, and `SIGKILL` without a kernel line | AN-E1, AN-E2 | P3 | fixed, CTO seventh ruling |
| The module age could not be shown to hold; the live heap was read by nobody | AN-E3, AE-2, AE-4 | P3 | fixed, CTO seventh ruling |
| The publish section named one run only; the counts-only rule left out issues | AE-3, ESEC-1 | P3 | fixed |
| The plan and the third ruling kept replaced sentences; the decision index named one CLO ruling | PATE-4, DI-E1, AE-1, LA-10 | P3 | fixed |
| The switch-on list held two of the four parts of the CPO ruling | UIE-1 | P3 | fixed |
| Numbers and a file comment out of date | PATE-5, PERF-E1-1, SE-1, CQE-1 | P3 | fixed |

`fix-round-cap: escalate escalations=1 cap=2 source=tally shas=c124d23945 post_cap=0`: these fixes go to one more full panel, the last one under the cap.

class=pin-the-wire round=3 class-fix=landed run-time-binding=yes (the job reads what the suite did, not how its files are written)

## Second escalated round, 2026-12-31, on `1f075e4543`

14 of 14 seats: 0 P1, 0 P2, 21 P3. Attested in `d5f37a0445`. No defect in the server's code.

| Finding | Id | Priority | Result |
|---|---|---|---|
| The runbook read a missing kernel line as proof, and said as a fact that such lines reach Better Stack | UIE2-1, LA-E2-1, AN-E4, AE2-1 | P3 | fixed: no proof by itself, and the `hook-fault` event with `uncaught` is named as the positive sign |
| The new port test drew two fixed ports that an earlier test can have drawn, about one red run in 800 | CQE2-1, TD2-1 | P3 | fixed: ports outside the range |
| `process.exit` drops output over 64 KiB on a pipe, the `EGRESS_ROWS` line first; 32 KB today | TSE2-1, PERF-E2-1 | P3 | fixed in both suites |
| The owner's summary said that the binary ran in CI only | DI-G1, AE2-2 | P3 | fixed |
| 292 collections and the three outputs of the seventh ruling had no record; "rejected values" did not say which | DI-G2, AE2-3, GH-E2-1, GH-E2-2, PERF-E2-2 | P3 | fixed in `measurements.md` and the ruling |
| A heap reading of `null` with 0 collections passed both new limits | AN-E5 | P3 | fixed in the runbook |
| `session-rows.ts` kept a third copy of the token check, which knew one user name | PATE2-1 | P3 | fixed: one shared `carries` |
| "356 to 420 MiB in our runs" left out runs under other Go settings | PATE2-2 | P3 | fixed |
| Two older checks of the exit code are needless now | S2-1 | P3 | planned for PR 2, `tasks.md` |
| A second row under an old id would replace the first and leave the count as it is; three image rows would go green without their `exit 1` | ST2-1, ST2-2 | P3 | fixed, with tests |

`fix-round-cap: capped escalations=2 cap=2 source=tally shas=d5f37a0445,c124d23945 post_cap=0`: the cap is reached, so one seat reads these fixes.

class=pin-the-wire round=4 class-fix=landed run-time-binding=yes

## Capped round, 2026-12-31, on `23bfb4bae8`

One seat of one, over `d5f37a0445..23bfb4bae8`: 0 P1, 0 P2, 2 P3, both wording. CQC-1 (the ruling said 189, a recorded run has 184) and CQC-2 (a test comment named the wrong test): fixed.

After it, the wide local run (`scripts/test-all.sh --affected`) found one more: `test/infra/held-burst.test.ts` reads the workflow file, so it belongs on the list in `test/repo-wide-suites.ts`. CI on a draft skips that check. Fixed. The run itself was stopped for lack of memory on the computer, so it gives no result for the suites after `apps/web-platform`; CI runs them when the pull request leaves draft.

## Review Phase Complete, 2026-12-31

Last capped round (one seat over `23bfb4bae8..4fe78b8ec5`): no finding. Trailer `Reviewed-Coverage: full 14/14 agents` in `1da4e8febc`; evidence comment 8242304053 on the pull request. Next: QA, compound, the CLO's read of the whole diff.
