# Session State

run_health_dir: .soleur/runs/feat-one-shot-14503-runner-cpx12-20261231T140621Z

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-31-chore-factory-runner-cpx12-server-type-plan.md
- Status: complete
- cto_spawns=0 in the main context; the planning agent used three CTO rounds and one CLO round

### Errors

- The first local run of runner-scripts.test.sh in planning timed out in an incomplete scratch copy; the complete rerun passed 535 of 535.
- Planning ran a reduced review panel (architecture-strategist and code-simplicity-reviewer), not the full deepen-plan and plan-review fan-outs.

### Decisions

- Swap to cpx12 at hel1 with a companion change: container memory 1g, no swap, workspace tmpfs 512m, bootstrap work directory on disk (/var/cache since ruling R6).
- ADMISSION_CAP stays 4; only its comment changes.
- runner_commit_sha must contain PR #15077 at A2 and at every later pin change.
- PR #15061 corrects its own runbook text at its rebase.
- One dated marker in Article 30 PA-42 row (f); no other legal file changes.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, architecture-strategist, code-simplicity-reviewer

## Operator Constraints

- constraint: Holds, no terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads without my explicit per-command go.
- constraint: A Doppler probe uses an invalid token against a non-existent name.
- constraint: contended machine. CI is the gate for the full battery only, pre-ready checks and the ratchet lane run locally, systemd-run, 2 cores, 4 GB, lane only below load 16, one at a time.
- constraint: Never drop a test to save time.
- constraint: Terraform 1.10.5.
- constraint: Review-Evidence in the machine format, review seats run no gh, doppler or ssh.
- constraint: Technical forks go to soleur:engineering:cto.
- constraint: If a PR leaves the merge queue, check whether it merged or failed before reporting progress.
- ci-is-the-gate: CI is the gate for the full battery only

## Review Phase

- Panel head `a67825546907943e3debb0174d16f30b7413370b`, class `code`, tier `none` (plan, explicit scope-out reason), design-risk no, 11 of 11 seats returned.
- Before the panel, CI's `lint-bot-statuses` was red on `c3963e04f7` for this diff (a literal `/var/tmp` temp base); fixed in `a678255469`.
- cto_spawns=1 in review, resumed once (rulings R1 to R6 in `decision-challenges.md`).
- structural-cause roll-up: rows 3, 9 and 10 are one gap (the guard rows read one spelling and were named after the whole property); the structural-enumeration seat mapped it, and rulings R1 and R6 close it with two rows, a literal path, narrowed Properties and named residuals.
- dedup: 23 raw -> 14 unique

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| ADR and plan say memory use and `/run` size "are read" at A2 (P2) | false-claim/no-reader | pattern-recognition-specialist, code-quality-analyst, architecture-strategist | review fix 1 (R2) |
| `bootstrap.sh` comment says unpacking exceeds `/run` (P2) | false-claim/run-size | code-quality-analyst | review fix 1 |
| tmpfs sum row fails open on a missing or second `size=` (P2, older than this PR) | guard-window/spelling | test-design-reviewer, structural-enumeration | review fix 1 (R1 a) |
| `runner_server_type` description calls cpx12 the fallback (P2) | stale-claim/variable | git-history-analyzer | review fix 1 (R3; default upheld) |
| runbook pin check: after the merge step, wrong output text, silent from a subdirectory (P3) | runbook/pin-check | code-quality-analyst, architecture-strategist, git-history-analyzer, code-simplicity-reviewer | review fix 1 (R4) |
| five identical ADR pointers name no topic (P3) | adr/pointers | pattern-recognition-specialist, code-simplicity-reviewer | review fix 1 (R5) |
| `host.test.sh` header omits the new rows (P3) | stale-comment/header | pattern-recognition-specialist | review fix 1 |
| plan quotes the replaced `mktemp` literal (P3) | stale-claim/plan | pattern-recognition-specialist | review fix 1 |
| memory cap row misses `--memory=` and `-m` (P3) | guard-window/spelling | test-design-reviewer, structural-enumeration | review fix 1 (R1 b) |
| `TMPDIR=` above `WORK=` survives (P3) | guard-window/spelling | test-design-reviewer, structural-enumeration | review fix 1 (R6: literal path, no TMPDIR) |
| ADR addendum repeats the runbook; "Amends D14" is wrong (P3) | adr/trim | code-simplicity-reviewer | review fix 1 (R5) |
| history inside a runbook instruction (P3) | runbook/trim | code-simplicity-reviewer | review fix 1 |
| Article 30 marker could be shorter (P3) | legal/length | code-simplicity-reviewer | declined: legal-compliance-auditor found it true, in the register's convention and enough |
| expenses and cost-model values changed in place (P3) | ledger/in-place | git-history-analyzer | declined: both are living ledgers; the expenses row carries a dated "Updated" note |

- Refuted: git-history-analyzer reported the ADR sentence "`factory_dispatch_mode` is not added" as deleted. It is still there, moved to its own line.
- Mutants run by the lead in a sandbox on the final rows: control and a comment-only edit pass; ten edits (no size, two sizes, `50%`, `0m`, `--memory=3g`, `-m 3g`, `--memory 3g`, `--tmpfs=`, `--mount=`, `--shm-size`), `3g` on both flags and a `/run` or `TMPDIR` work directory all fail.
- Found by the lead after the panel: `fixture-relative-assert.test.sh` was red on the panel head (the `${TMPDIR:-/var/tmp}` form adds a site). Draft CI does not run it. Closed by R6.
- Coverage consult (3 leads): Node heap against the 1g cap and memory of the other host units are covered by rulings Q5 and R1; application limits sized for the 2g mount do not exist (the only size read is a percentage in `/health`). None added.

## Fix Round 1

- Range `a67825546907943e3debb0174d16f30b7413370b..f67052e586954b2f93141509640295c741a66d45`, report only, 8 of 8 agent seats returned plus the shellcheck receipt. 0 P1, 1 P2.
- cto_spawns=1, resumed once more (rulings R7 to R9).
- class=sibling shapes round=2 class-fix=landed run-time-binding=no: no runner host exists and the suite is hermetic, so `docker inspect` cannot be the judge. The denylist of flag spellings became an allowlist of ExecStart options.
- feeders=apps/factory-runner/host/host.test.sh (the row reads the committed unit only; no other suite feeds it).
- dedup: 20 raw -> 11 unique

| canonical defect key | reporting seat(s) | outcome |
|---|---|---|
| exit 134 is a second memory signal (P2) | code-quality-analyst | fixed (R7) |
| refused spellings miss quoted, bundled and braced tokens and `--ipc=host` (P3) | test-design-reviewer, structural-enumeration | fixed (R8) |
| a `--tmpfs` value without a colon passes (P3) | test-design-reviewer | fixed (R8) |
| two loops extract `size=` (P3) | code-simplicity-reviewer | fixed: one loop |
| runbook pin check does not explain empty output (P3) | security-sentinel, architecture-strategist, git-history-analyzer, code-quality-analyst | fixed |
| pin rule pointer covers one of three replace sets and is read late (P3) | architecture-strategist | fixed (R9) |
| plan item 6 and tasks 1.1 carry old counts (P3) | pattern-recognition-specialist, code-quality-analyst, code-simplicity-reviewer, test-design-reviewer | fixed |
| plan repeats the replaced pin check, pointer text and row text (P3) | code-simplicity-reviewer, pattern-recognition-specialist | fixed |
| "Both rows were prototyped" is out of date (P3) | code-quality-analyst | fixed |
| `/var/tmp` in the plan-phase decisions above (P3) | git-history-analyzer | fixed |
| unstated residuals of Guard 2: a tmpfs on `$WORK`, `/var/cache` as a link (P3) | structural-enumeration | fixed: stated |

### Verification pass

- One seat over `a67825546907943e3debb0174d16f30b7413370b..09a352f5eaf5b21dd7cac9e88feee60a7514c0e9`: 0 P1, 0 P2, 3 P3. 24 of 25 ledger rows hold; one is partly closed (first point below).
- Declined, all three are plan text only. The plan is a work record that is archived at ship, no code or runbook text depends on it, and a fix after this pass needs a full panel:
  - Phases step 1 and an acceptance line still say two new rows; there are four, and the ledger above has the final counts.
  - File item 11 asks for "since 2026-12-31" and "one added sentence"; the runbook has the shape that rulings R4 and R9 set.
  - The Guard 1 residual text omits an added `--memory 3g --memory-swap 3g` pair. The suite still fails on it, through the count floor.
- Mutants run by the lead on the final rows: control and `1024m` pass; 18 edits fail by the named row.

## QA Phase

- The plan has no `## Test Scenarios`, so automated QA was skipped: infra configuration only, no browser or API step. The acceptance commands were run instead and pass. Still open: CI's required `test` check.

## Ship Phase

- Preflight: no FAIL. Check 4 skipped, because it needs Doppler secret reads (owner hold).
- Documents check, one seat over `24eb8617e6..685b96de99`: 0 P1, 1 P2, 2 P3, all in the learning. All three corrected, together with the three plan wordings declined at the verification pass, because a full panel is owed anyway (ruling R10).
- `fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`
- Advisor consult (opinion only): no code defect. Its three points are settled: the hand-run pin check is rulings Q7 and R4; a container that does not recover is a heartbeat miss, which mails the owner; a synthetic stage writes a few KB, so four fit in 512 MiB, and a larger engine is a revisit trigger (Q5).
- Process gap for the retrospective: compound commits land after the verification pass, so a wording fix in a learning costs a full panel.

### Escalated panel

- Range `a67825546907943e3debb0174d16f30b7413370b..d65eaba846f2ba2fa259aa6e60477868bf0cabb5`, report only, 10 of 10 seats returned. 0 P1, 0 P2, 10 raw P3 -> 8 unique. No code finding.
- All eight are declined here: a further fix after this panel needs another one (ruling R10), and none misleads an operator. The first four are handed to PR #15061, which edits the same runbook.

| finding (P3) | seat(s) | outcome |
|---|---|---|
| runbook 2.2 item 2: `cpx12` sits undated inside a bracket dated 2026-12-20 | structural-enumeration | #15061 |
| learning: "a swap back needs no edit" holds for the limits only; two tests also pin the type | architecture-strategist, code-quality-analyst | #15061 |
| learning and sharp-edges bullet: "2 GB tmpfs" and "3 GB cap" are GiB values | code-quality-analyst, pattern-recognition-specialist | #15061 |
| sharp-edges bullet: also ask whether a fixed demand still fits, not only whether a cap binds | agent-native-reviewer | #15061 |
| `host.test.sh` header does not name the closed option list | test-design-reviewer | declined: incomplete, not false |
| tasks 4.1 is ticked while the CI line is open | pattern-recognition-specialist | declined: 4.2 carries the CI line |
| no ledger line for the sharp-edges bullet commit | git-history-analyzer | declined: this table names it |
| the two attestation commits are empty | git-history-analyzer | declined: that is their form |

Later the same day: `c272390f57` applied rows 2 to 5 of this table, because a red check needed a commit and so a second panel anyway. Only row 1 still goes to #15061 (rulings R4 and R9 set the shape of that sentence).

### Second escalated panel

- Cause: `deploy-script-tests (1/4)` held two failures, the known one of #15045 and one of this PR (`pr-plan-inert-tfvars.test.sh`). Auto-merge was switched off before the fix `c272390f57`.
- Range `a67825546907943e3debb0174d16f30b7413370b..c272390f5727b3a728e44eaa767156314ed70e77`, report only, 10 of 10 seats returned. 0 P1, 0 P2, 4 unique P3.

| finding (P3) | seat(s) | outcome |
|---|---|---|
| the table of the first panel is out of date | code-simplicity-reviewer, architecture-strategist, git-history-analyzer, security-sentinel, pattern-recognition-specialist, structural-enumeration | fixed by the line above |
| an empty attestation commit is not counted in the ledger | git-history-analyzer | declined: that is its form |
| learning, error 10: the suite also reads files outside the runner's infra directory | agent-native-reviewer | declined: true as written, only narrower than it could be |
| archived plan says `runner-variables.tf` is not edited; ruling R3 changed that later | structural-enumeration | declined: ruling R3 records it |

- The lead also ran the suites that test-design-reviewer named as nearest: C4 freshness and canonical form, the discoverability list, the anchor, Article 30, legal register and posture suites, all rc 0.
