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
| S1, S2, S3, S5, S6 (P3) | simplifications | simplicity | S5 in the batch, others per CTO ruling |
| PR-4, SE-8, PR-7, SEC-2, SE-7 (P3, older) | small unread statuses outside the window | pattern, structural-enumeration, security | per CTO ruling |
| TD4 to TD8, PR-5, PR-6, SC-1, ANR-6 (P3) | test rows, names, comments, label wording | test-design, pattern, shellcheck, agent-native | in the batch |
| P3-1 to P3-3 (git history) | "again" in a pushed commit message; an old commit cites ADR-249; issue numbers to confirm | git-history-analyzer | no change: pushed history stays; the numbers are issues |
| SEC-1, PERF-1 (P3) | cost of a large binary file; one extra subshell per lone-grep feed | security, performance | none: within the noise, no tracked file near the size |
