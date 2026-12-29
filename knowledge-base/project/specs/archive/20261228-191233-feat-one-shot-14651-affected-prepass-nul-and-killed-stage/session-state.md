# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-27-fix-affected-prepass-nul-and-killed-stage-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

run_health_dir: .soleur/runs/feat-one-shot-14651-affected-prepass-nul-and-killed-stage-20261227T205013Z

### Errors

- Reduced deepen review: test design, observability and a claim check ran, because five reviewers had already read the plan.
- Issue text corrected: four suites reach a NUL file, not two. The merge commit gives 149 files, not 148; 28d3d8c79c is not on main.
- The 506-file, 902 against 967 edge figures come from the issue and were not re-measured.
- Bash 3.2 was tried only for listing the 923 registrations.

### Decisions

- A failed read gives AFFECTED_FALLBACK reason=extraction-failed, runs everything and stores nothing.
- Two code commits: the first changes nothing on a healthy run, the second adds -a and the unquoted cd fix with a pre-committed difference list.
- The same fault in tr, sed, the runner-in-diff checks, the glob loops and a truncated cached selection is fixed here; the rest goes to a follow-up issue.
- No edit under apps/web-platform/infra, to the shard duration tables or to scripts/lib/test-affected-paths.sh.
- 14 technical questions ruled by the CTO agent, recorded in decision-challenges.md.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto and the review agents named in the plan.

## Operator Constraints

- constraint: The machine is contended, so rely on CI for the full battery and keep local runs light, systemd-run, 2 cores, 4 GB. Never drop a test to save time.
- constraint: CI pins Terraform 1.10.5.
- constraint: Post Review-Evidence in the machine format.
- constraint: Technical forks go to soleur engineering cto.
- constraint: Review seats run no gh, doppler or ssh.
- constraint: When a PR ahead leaves the merge queue, check whether it merged or failed before reporting progress.
- constraint: Do not touch the branch or worktree of PR 14706.
- constraint: A push of a PR touching apps/web-platform/infra starts an automatic plan with Doppler reads, ask first.
- constraint: No terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads without an explicit per-command go.
- ci-is-the-gate: rely on CI for the full battery and keep local runs light
- constraint: 2026-12-28, operator asked to rely on CI in place of local runs while the machine is contended: no more local suite runs; the scan gate and the review seats stay.

## Review Phase

- Panel head: `d6b5347e6e`, class code, tier none (plan), design-risk yes. 12 of 12 seats returned: code-simplicity-reviewer and architecture-strategist (design pass), then git-history-analyzer, pattern-recognition-specialist, security-sentinel, code-quality-analyst, performance-oracle, agent-native-reviewer, test-design-reviewer, semgrep-sast, structural-enumeration, shellcheck.
- Scan gate: both copies `ok engine=shellcheck files=14 findings=426 scanned=14 unscannable=0`; 18 rows on added lines, none a defect.
- cto_spawns=2 (planning 2026-12-27, review 2026-12-28); the cap for the whole run is reached.

### Dedup ledger (panel)

| raw finding | canonical defect key | reporting seat(s) | planned fix |
|---|---|---|---|
| SE-1 (P1, older) | a failed write certifies a narrower derive record | structural-enumeration | per CTO ruling |
| PR-1, CQ3 (P2) | invalid byte: `sed` in feed 1 loses the edge; the `-a` comment is wrong | pattern, code-quality | per CTO ruling |
| SE-4, PR-2 (P2/P3, older) | `_infra_trigger_hit` reads a failed here-string as "no match" | structural-enumeration, pattern | per CTO ruling |
| SE-2, TD2 (P2) | census row B19 claims more than it sees | structural-enumeration, test-design | per CTO ruling |
| CQ1 (P2) | memory shortage can end as status 2 or 127, called permanent | code-quality | per CTO ruling |
| CQ2, ANR-1 (P2) | "run again" does not say that this run goes on | code-quality, agent-native | per CTO ruling |
| ANR-2, ANR-3, ANR-4, A2 (P2/P3) | next step missing or contradicted in the refusal text and skill texts | agent-native, architecture | per CTO ruling, then texts |
| TD1 (P2) | no row with a module of two dots | test-design | one `tok_row` |
| TD3 (P2, older) | fanout floor 11 below the count | test-design | floor to the measured count |
| SE-3, SE-5, SE-6 (P2, older) | reads outside the guard: `webplat_related_files`, no pipe, cut-short lib | structural-enumeration | per CTO ruling |
| CQ5, A3, ANR-5 (P3) | the wait script ignores `status=` | code-quality, architecture, agent-native | per CTO ruling |
| A1, PR-3, CQ4 (P3) | ADR-242 "What remains" leaves out three E8 limits | architecture, pattern, code-quality | ADR text |
| A4, A5, S4 (P3) | ADR-242 and runner note: stale or missing pointers | architecture, simplicity | ADR text, one note |
| S1, S2, S3, S5, S6 (P3) | simplifications | simplicity | S5: one of its four comments cut, the rest left; others per CTO ruling |
| PR-4, SE-8, PR-7, SEC-2, SE-7 (P3, older) | small unread statuses outside the window | pattern, structural-enumeration, security | per CTO ruling |
| TD4 to TD8, PR-5, PR-6, SC-1, ANR-6 (P3) | test rows, names, comments, label wording | test-design, pattern, shellcheck, agent-native | in the batch |
| P3-1 to P3-3 (git history) | "again" in a pushed commit message; an old commit cites ADR-249; issue numbers to confirm | git-history-analyzer | no change: pushed history stays; the numbers are issues |
| SEC-1, PERF-1 (P3) | cost of a large binary file; one extra subshell per lone-grep feed | security, performance | none: within the noise, no tracked file near the size |

### Dedup ledger (fix round 1, head `4e9d751d81`, 9 of 9 seats, P1 0, P2 1)

`class=several readers of one rule (the next step after extraction-failed) round=2 class-fix=landed run-time-binding=n/a`: the contract has one step per case, and every other text points to it.

| raw finding | canonical defect key | reporting seat(s) | fix |
|---|---|---|---|
| ANR-F1 (P2), ANR-F2, ANR-F3, FR-3 | next step after `extraction-failed` contradicted between texts | agent-native, pattern | one list in the contract, pointers elsewhere |
| SEF-1, SEC-F1 (P3, older) | probe list lost with status 0 still certified | structural-enumeration, security | refused, row T30. Narrows the limit of ruling SE-5 at one site by the test that ruling F2-r upheld; the limit itself stands |
| SEC-F2 (P3, older) | shell options lost from the key | security | read without `tr`, empty turns the cache off, row T29c |
| SEF-3, FR-1 (P3, older) | invalid byte: feed for invocations, path `sed` | structural-enumeration, pattern | C locale, rows NB3 and N13 |
| FR-2 (P3) | a Unicode blank behind a load word | pattern | stated in the comment |
| SEF-2, FA2, TF1, TF2 (P3) | B19 claims more than it sees | structural-enumeration, architecture, test-design | claim cut to what it finds; `((cmd); cmd)` seen again |
| CQ3-r, CQ6, FS-2 (P3) | `-a` comment; staged line without a commit; form of the "goes on" sentence | code-quality, simplicity | text and one `elif` |
| TF3, TF4, TF5, FS-3, FS-5, FS-6, FA1, FA3, FR-4 (P3) | test fixtures, names, records, ruling names | test-design, simplicity, architecture, pattern | corrected |
| FS-1, FS-4 (P3) | three comments; the checked `cat` of the libs | simplicity | ledger cell corrected; both stay as they are (FS-4 is ruled, and harmless) |

### Verification pass (head `50f51ade88`, 1 of 1 seat, P1 0, P2 0, P3 4)

`fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`

| finding | fix (text or comment only) |
|---|---|
| V1 (older): an invalid byte in an assigned value still loses the edge in a UTF-8 locale | ADR-242 names the exception |
| V2: the C locale costs a line with U+3000 right before or behind an invocation word its edges | runner comment and ADR-242 |
| V3: "where an empty answer is never right it is refused" is not true of the label `tr` | ADR-242 names the four places and says the limit stands elsewhere |
| V4: the contract's list, `SOLEUR_SUBAGENT=1` together with a sibling run, and `--print-selection` | two bullets reworded |

A fix after this pass gets the full class panel over the whole fix diff.

### Escalated round (head `d28ac12e86`, 12 of 12 seats, P1 0, P2 0, nine distinct P3)

After the round's attestation: `fix-round-cap: escalate escalations=1 cap=2 source=tally shas=cec59c0f6f post_cap=0`

| finding | reporting seat(s) | fix (no runner or lib code) |
|---|---|---|
| CS-3, CQ7, PRE-2, SEC-E1, AS-1: more than four places refuse an empty answer | simplicity, code-quality, pattern, security, architecture | ADR-242 gives examples instead of a count |
| PRE-1 (older): two more places lose an invalid byte | pattern | ADR-242 gives examples instead of a count |
| SEE-1 (older): a redirect without a descriptor drops edges | structural-enumeration | named in the ADR's limit |
| AS-2: `check-declared.sh` refuses a declared 0 to 1 bit | architecture | stated in ADR-242 decision 16; not used here |
| ANR-G1, ANR-G2: a refused commit hook fits two steps; a second signal at another file fits none | agent-native | contract reworded |
| ANR-G3: "whatever its status" is untrue with `command not found` in the log | agent-native | ADR-196 and the wait script's header |
| TDE-1: T30 could stay green without its check when `printf` died of SIGPIPE | test-design | the stand-in reads its input; red 3 of 3 with the check removed |
| TDE-2: no row held "If a commit hook started this run" | test-design | row 26, red with the words removed |
| CS-1, CS-2: unused argument and a second locale search | simplicity | removed; 20 of 20 changed rows pass on their own |

**Owner override, 2026-12-28:** the rule asks for another 12-seat panel on `d28b8b248e` (8 files, texts, comments and tests, no runner or library code). The operator
approved one fresh reviewer instead. The round is attested as `escalated 1/12 agents`, never as full.

### Last fix commit and its record (`d28ac12e86..9f53eb4653`, 1 of 12 seats, P1 0, P2 0, P3 4)

The trailer on `2382098907` says `degraded 1/12 agents` with `Reviewed-Fix-Panel: escalated`. After it: `fix-round-cap: capped escalations=2 cap=2 source=tally shas=2382098907,cec59c0f6f post_cap=0`

| finding | what happens |
|---|---|
| R1, R2: a running commit hook fits two steps; status 2 at another file fits none | filed, #14837 items 8 and 9 (after the cap a P3 is filed) |
| R3: "the shell options in the key" is true of the derive cache only | filed, #14837 item 10 |
| R4: task 5.4g ticked before the report | settled by the report |

QA: skipped, the plan has no test scenarios section. Learning written; the archive step is left to ship, which still reads this directory.

### Ship, before the archive

- Preflight: no FAIL. Check 4 (two Doppler reads) was not run: the operator allows no Doppler read without a go.
- Advisor consult: `VERDICT: complete`, one P3: with no free file descriptor, a feed whose outer redirect fails keeps the text of the one before it. Checked on bash 5.3.20: true there too, while ADR-242 names bash 3.2 only. Filed, #14837 item 12.
- `plugins/soleur/skills/ship/SKILL.md` was 24 bytes under its ceiling and a budgeted file that grows needs 50. Two phrases of this PR were shortened: 273904 bytes, 51 spare. After it: `ship-battery-refusal-wait.test.sh` 246 of 246, and the 12 plugin test files that name the ship skill, 2222 pass.
