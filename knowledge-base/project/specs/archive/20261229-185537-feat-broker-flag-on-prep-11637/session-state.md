# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-29-feat-broker-flag-on-prep-11637-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-broker-flag-on-prep-11637-20261229T102642Z

run_health_dir: .soleur/runs/feat-broker-flag-on-prep-11637-20261229T102642Z
cto_spawns=0

Not counted above: one CTO spawn for the audit rulings and two CTO rounds inside planning. The ruling gate itself needed none.

### Errors

- One command was blocked by an unpushed commit; scanned and pushed.
- No product test ran during planning (`node_modules` missing). The battery totals are computed, not run.
- deepen-plan ran with six reviewers instead of its full set.

### Decisions

- Migration 214 adds `used_before`; either deploy order works. Its database cases run on a throwaway database before the first push that contains it.
- Only the store's own `workspace-not-listed` for a well-formed id keeps today's session.
- 11 new battery rows, 554 in total, in one commit.
- One pull request (50 files) under the CTO's grouping; CLO texts M1 to M7 included.

### Components Invoked

- soleur:plan, soleur:deepen-plan; learnings-researcher, CLO, CPO, CTO, code-simplicity, data-integrity, security-sentinel

## Operator Constraints

- constraint: Rules: the broker stays off everywhere until I give a typed go for that exact step.
- constraint: Technical questions go to the CTO agent and legal ones to the CLO agent, not to me.
- constraint: Use Ref, not Closes, for #11637, #13946 and #13618.
- constraint: Never touch PR #9051 or its worktrees.
- constraint: PRs #14803 and #14811 stay postponed.
- constraint: Three other sessions own part of this. Do not redo their work or touch their branches; follow them on GitHub and message them if something overlaps.
- ci-is-the-gate: shall we rely on CI as the machine is contended?

## Work Phase

- Status: complete (plan phases 1 to 7), head after this commit
- Local affected gate: rc 6, budget of 2,400 s expired after 146 suites with no recorded red; NOT a pass. CI on 855e10d42f: 66 checks pass; `test` is red by design on a draft (`draft: full battery owed at ready`).
- CLO read of the legal diff: approved at 855e10d42f, withdrawn the same day; the corrected files are approved at 0a7647fbbe with one replacement, which is in

## Review Phase

- Panel: 18 seats at 7d5a38a514 (rebased as 9a781c4bed), all returned; the host restarted once and 17 seats were resumed from their transcripts
- Verdicts: 1 P1 (needs the flag on), 16 P2 and 58 P3, counted from the reports; dedup: 75 raw → 18 unique
- cto_spawns=1 (review rulings); CLO agent resumed once
- The CTO agent could not write its rulings file: a hook refused text that names the flag script. The rulings are rows of `decision-challenges.md`.

### Dedup ledger

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| ARCH-1, ARCH-2, UI-2, UI-4, ST-1, SEC-1 | switch-on order leaves out mirror, open sessions and delisting | architecture-strategist, user-impact-reviewer, structural-enumeration, security-sentinel | c21b8faa22 |
| DI-1, TD-1 | verify/214 pins only the end of the statement | data-integrity-guardian, test-design-reviewer | 7c5780b209 |
| DI-2, DI-3, SIMP-7 | rollback texts do not carry 214 | data-integrity-guardian, code-simplicity-reviewer | 7c5780b209 |
| CQ-1, CQ-2, CQ-4, PAT-1 | scan rule contradicts itself and misses the undo step | code-quality-analyst, pattern-recognition-specialist | c21b8faa22 |
| LEGAL-1 to LEGAL-7, UI-1 | legal texts miss what the lookup reads; met duties read as open | legal-compliance-auditor, user-impact-reviewer | f41757ce8e; UI-1 text in the third pull request |
| ST-3 | a workflow line can narrow the battery's arms | structural-enumeration | fb9a093d87 |
| ST-2 | the legacy runner's "no token" pin has no installation | structural-enumeration | third pull request (CTO ruling) |
| DV-1 to DV-6, UI-8 | acceptance criteria and rollback line cannot be used as written | deployment-verification-agent, user-impact-reviewer | plan and pull request text |
| PERF-1, PERF-2 | per-load bound and unsupported timing claim | performance-oracle | c21b8faa22 and pull request text |
| ARCH-3, ARCH-4, ARCH-5, CQ-5, PAT-5, SIMP-8 | ADR and diagram text overstated, unmarked or cut | architecture-strategist, code-quality-analyst, pattern-recognition-specialist, code-simplicity-reviewer | c21b8faa22 |
| CQ-6, NX-1, UI-6, SIMP-1, SIMP-4, SIMP-5, PAT-4 | comments and tests around the inbox and the posture | code-quality-analyst, general-purpose, code-simplicity-reviewer, pattern-recognition-specialist | c21b8faa22 |
| DM-1, DM-2, SIMP-2, SIMP-3, SIMP-6 | test cases for used_before, repeated assertions | data-migration-expert, code-simplicity-reviewer | 7c5780b209 |
| AN-1 to AN-4, UI-3, UI-5, DI-4 | what the agent is told after a use, a denial or a refusal | agent-native-reviewer, user-impact-reviewer, data-integrity-guardian | third pull request (its text files); limit stated in ADR-309 |
| CQ-3, PAT-2, PAT-3, PAT-6, UI-7, ST-4 | stale comments in files left to the third pull request | code-quality-analyst, pattern-recognition-specialist, user-impact-reviewer | third pull request |
| ST-5 | the sharding runbook does not say how to move an arm boundary | structural-enumeration | this commit |
| ST-6 | a user's own stored `GITHUB_TOKEN` stays in a flag-on session | structural-enumeration | third pull request, as a question for the CTO agent; older than this pull request |
| GH-1, GH-2, GH-4 | register facts without a source in git | git-history-analyzer | none: true at the image registry (v0.121.1 of 2026-06-11, our proxy image of 2026-12-29, v6 the newest) |
| PERF-3, PERF-4, GH-3, TD-2, TD-3 | accepted costs, a dated plan line, recorded dissents | performance-oracle, git-history-analyzer, test-design-reviewer | none |

### Fix round 1

16 of 16 seats at 0a7647fbbe over 9a781c4bed..a58e4d9906: 0 P1, 6 P2, 29 P3. cto_spawns stays 1 (the same agent was resumed once), CLO agent resumed once.
class=sibling shapes round=1 class-fix=landed run-time-binding=no — the workflow parser and the runner are not available locally; the step's text runs against a stub

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| DI-5 | the 198 rollback texts do not name verify/199 | data-integrity-guardian | fix round 1 |
| ARCH-6, PATF-1 | the DPIA memo repeats the old order | architecture-strategist, pattern-recognition-specialist | fix round 1 |
| CQ-7, CQ-8, ARCH-7, ARCH-9, PATF-4 | delisting: when, how and what it marks | code-quality-analyst, architecture-strategist, pattern-recognition-specialist | fix round 1 |
| STF-1, STF-3, TD-4 | the battery step check does not see the shape of the step | structural-enumeration, test-design-reviewer | fix round 1 |
| CQ-9, CQ-10, ARCH-8, UI-9, STF-2, SEC-2, DV-8 | gaps in the scan rule and the switch-on order | code-quality-analyst, architecture-strategist, user-impact-reviewer, structural-enumeration, security-sentinel, deployment-verification-agent | fix round 1; commands in the third pull request |
| AN-5 to AN-7, FP-1, TS-F1, CQ-11 to CQ-13, DI-6, DV-7, DV-9, PATF-2, PATF-3, LEGAL-8 to LEGAL-10, UI-10 | wording and records | several | fix round 1, or the list below |

### Verification pass

One fresh seat over a58e4d9906..63739d32b9: 0 P1, 0 P2, 5 P3, all wording. The seat stopped early (a guard refused one bundled search), so the same seat finished over the text with those five corrections (a58e4d9906..76a4fb2bfe): pass complete, 0 P1, 0 P2, 3 P3. VER-4 is corrected in this file. VER-6 and VER-7 are on the list below: they are two sentences of the procedure that the third pull request writes out, and a fix after this pass would owe another full panel.

### For the third pull request (added by the review)

- Migration with the early return in `check_credential_broker_b1_admission` (CTO ruling), live before the flip script runs. Keep the list check in the deciding statement and what verify/203 requires; compare scan counters with a listed workspace as control; add a verify file; never run its down while the mirror is 1
- Corrected public sentence on the internal-test tables (CLO ruling, UI-1), after that migration
- Switch-on order as steps with commands in `iron-proxy-rebuild.md`: `upsert_credential_broker_b1_workspace` and a read-back of the row, the flip, `web-platform-release.yml` by `workflow_dispatch` with `skip_deploy` false, then the log line of both hosts from Better Stack (`host_name` `soleur-web-platform` and `soleur-web-2`, later than the start of the `deploy` job). A pointer to it in the `flag-set-role` skill. Name the action when the release is green but a host logs `status=misconfigured` or a mirror other than 1: the broker does not count as on, switch off (VER-7)
- Agent texts: used approval on the pending, denied and cap answers (denied and cap raise before the database computes it, so a migration; pending needs a read); `flag-unreadable` says that a new conversation may work; `inbox_list` says that approval rows are shown without their action
- `iron-proxy-rebuild.md`, "New pin": with the flag off and the previous digest at `fix_state_unknown`, one sentence says undo and the next says that only a CTO ruling lifts it (VER-6)
- A user's own stored `GITHUB_TOKEN` in a flag-on or refused session (ST-6): keep or strip, a question for the CTO agent
- Connected fixture for the legacy runner's "no token" test
- The header of `canonical.ts` repeats the pepper sentence that ADR-309 marks as too narrow
- Comments in `issue-alerts.tf`, `flag.ts`, `lib/feature-flags/server.ts` and `egress-chain.ts` that still say every unreadable read at mirror 1 refuses

## QA

- The plan's scenarios are prose without browser or API steps, so no automated QA ran. The seven test files behind them pass on 027dfea09d (492 tests); the real-database cases pass in CI (`rls-fuzz` on 168b2be9d3, no test or SQL change since).
- AC1 to AC7 and AC9 to AC16 checked on that head. AC8 waits for the three battery arms, which CI runs once the pull request is ready.
- Live read: `credential-broker` off, no segment override, 0 in both Doppler configs.

## Ship phase (2026-12-29)

- Preflight on 006c5c2314: no FAIL. Migration 214 adds no column or table; dev and production use different databases; the plan's check command passed in the sandbox; no founder-stated check exists.
- CLO attestation of PR #14924: discharged, with three conditions. The pointers in three earlier audits are in. Green CI and the flag at 0 are checked at the merge.
- Completeness opinion: complete for its scope, three notes, no code change.
  - A workspace removed from the list before its flag goes off gets today's session without an error event while the flag cannot be read. That is the ruled behaviour (P-1); the switch-off order in ADR-325 (flag off, confirmed, then delist) prevents it.
  - A title that throws and a failed read share one Sentry op. Tell them apart by the extra field `cause` when the AC19 counts are read.
  - The branch is one commit behind main, without a conflict; the merge queue builds on main.
