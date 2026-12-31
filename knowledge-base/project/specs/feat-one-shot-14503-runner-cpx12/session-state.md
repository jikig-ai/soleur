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

- Swap to cpx12 at hel1 with a companion change: container memory 1g, no swap, workspace tmpfs 512m, bootstrap work directory in /var/tmp.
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
