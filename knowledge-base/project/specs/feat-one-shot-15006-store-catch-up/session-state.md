# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-31-feat-bring-existing-copy-up-to-saved-work-plan.md
- Status: complete
- cto_spawns=0 (from the ruling gate; the three planning rulings are not counted)

run_health_dir: .soleur/runs/feat-one-shot-15006-store-catch-up-20261231T201753Z

### Errors
- git 2.47.3 (the app's version): the last batch of measurements ran on 2.56.1 only. The real-git tests must pass on 2.47.3.
- Not measured: what a killed merge leaves behind; S2 against the real store host; S1 against GitHub.
- Test-design, observability, performance and user-impact reviewers did not read the plan. User-impact runs at review.

### Decisions
- Network phase without a workspace lock (45 s), merge phase under both locks, only for a copy that is behind.
- An undo is never brought back and shows no card; recording it in the store is a separate issue.
- The GitHub token reads one repository; the SSH address is fixed on every store call.
- Three new alert reasons: copy_behind, copy_diverged, copy_update_failed.
- Cut: the event undo_kept, and the 60 s suppression of repeat alerts.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:gdpr-gate; agents CTO, CPO, CLO, spec-flow, architecture, simplicity, security

## Operator Constraints

- constraint: Binding changes C1 to C7: cto-ruling-pr-1b-2-review.md on main.
- constraint: WORKTREE_CARRY_UNSAVED is absent in production and must stay absent: report and true each need my typed go.
- constraint: Due 2027-01-12, and required before WORKTREE_CARRY_UNSAVED=true.
- constraint: Also dated: 14662 (2027-01-08) and 15069 (P1, 2027-01-15). After that: 1b.4, 1b.18, then 1b.17 of 14806.

## Review Phase (panel at ce51dd61c1, 2027-01-01)

Seats: 16 of 16 returned (2 design pass, 14 panel). Reports: `.soleur/runs/<run>/seats/<seat>-ce51dd6.md`; the legal seat reported in its reply only.

### Dedup ledger

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| D1 (P1) | nested-repo-folder-deleted-by-type-change | data-integrity-guardian | review fix 1 |
| D2, UI1, SE1 | failed-merge-leaves-files-and-is-forgotten | data-integrity-guardian, user-impact-reviewer, structural-enumeration | review fix 1 |
| CQ1, SE7, D4 | refusal-text-removed-by-merge-missed | code-quality-analyst, structural-enumeration, data-integrity-guardian | review fix 1 |
| SE2, D3 | undo-not-seen (log encoding; expired log) | structural-enumeration, data-integrity-guardian | review fix 1 |
| SEC1, SEC2, SE3, SEC3 | config-program-runs (odd filter name; hook on fetch; ref storage) | security-sentinel, structural-enumeration | review fix 1 |
| A1, A2, A7, UI3 | stale-result-or-fetch-before-the-lease | architecture-strategist, user-impact-reviewer | after CTO ruling |
| CQ2, UI5, A5, SE8 | card-cleared-early | code-quality-analyst, user-impact-reviewer, architecture-strategist, structural-enumeration | after CTO ruling |
| UI2 | partly-undone-gets-the-wrong-outcome | user-impact-reviewer | after CTO ruling |
| OB1, OB2 | alert-reason-wrong-or-missing | observability-coverage-reviewer | after CTO ruling |
| PERF-1, PERF-2 | outage-wait-repeats | performance-oracle | after CTO ruling |
| AN1 | warm-chat-has-no-agent-text | agent-native-reviewer | after CTO ruling |
| UI4, OB3, OB4, OB5 | runbook-gaps | user-impact-reviewer, observability-coverage-reviewer | records fix |
| A3, F5, A6, L1, L2, L3, L4 | records-not-true-or-incomplete | architecture-strategist, code-simplicity-reviewer, legal-compliance-auditor | records fix, CLO decides the wording |
| lead: repo-wide-suites list | test-registry-not-updated | lead (full web-platform run) | tests fix |
| T1 to T6 (test design), T2 (TypeScript) | test-gaps | test-design-reviewer, typescript-reviewer | tests fix |
| A4, F1 to F4, F6 to F9, T1, T3, T4 (TypeScript), PERF-3 to PERF-5, AN2 to AN5, OB6, UI6, SE4 to SE6, D5 to D7, GH-2 to GH-4, CQ3, CQ4 | small items | as named | after CTO ruling |

dedup: 78 raw → 16 rows above (the small items share one row)

### Rulings on the findings (2027-01-01)

- Ruled by CTO agent, 2027-01-01: V1 to V13 in `cto-ruling-review.md` - which findings are fixed, how, and what stays as text.
- CPO agent, 2027-01-01: `cpo-ruling-review.md` with its addendum - agent texts, runbook texts, the warm chat as a residual under #14011.
- CLO agent, 2027-01-01: `clo-review-read.md` - register edits E1 to E21, applied word for word.
- Found by the lead while fixing V1: a copy whose `.gitmodules` or config says `ignore = all` hides a removed nested repository from `git diff-tree` and `git diff --raw`
  (measured on 2.47.3). Both calls have `--ignore-submodules=none`; the CPO approved it in the agent text.
- Found by the lead in the last test run: when the timeout of `execFile` meets a git that has just ended, Node drops the output and reports exit 0 (25 of 1500 tries with
  1 to 6 ms). The step read that as "no branch" and showed no card. `runWorkspaceLocalGit` now rejects it as a timeout (`workspace-local-git-kill-real.test.ts`, M18).
- The same gap in two other runners (it was there before this PR; a third followed in fix round 1, and three are left, see `decision-challenges.md`) is fixed here too, for reads only, by the CTO's ruling of the same day: `git-cut-off-answer.test.ts`, and
  row M9 of `ensure-workspace-repo-ancestry-real-git.test.ts` for the fresh clone's `show-ref`.
- The merge of `main` at fe9b0704fb: its `scope` (#14893) replaces our `onlyRepository`, which V-row "CQ4, TS T3" still names.
- Change from V6: no issue of its own for "the card can go while a rescue branch exists only in the store". The filing gate wants a measured size, and there is no design to
  measure. It is a comment on #14011, which is open and about the same card.

## Fix round 1 (2027-01-01, 13 seats on ce51dd61c1..724e141b4e)

Result: P1 1, P2 7, P3 24 raw. The seats closed every earlier finding in code, by ruling or in text, except part of SE5 (one comment) and AN3 (one state).

| raw finding | canonical defect key | reporting seat(s) | goes to |
|---|---|---|---|
| E1 (P1) | staged-work-below-an-incoming-path-is-deleted | data-integrity-guardian | fix, form by the CTO |
| N1 (P2) | lease-freed-before-the-save-at-shutdown | architecture-strategist | CTO (V5) |
| N2 (P2) | planted-ref-changes-a-teammates-card | architecture-strategist | CTO (V6) |
| CQ5 (P2), E2, UI9, SE10, CQ6, CQ7, OB9 | what-a-failed-merge-leaves-and-is-called | code-quality-analyst, data-integrity-guardian, user-impact-reviewer, structural-enumeration, observability-coverage-reviewer | CTO (V2) |
| UI7 (P2), UI8 | card-without-missing-work | user-impact-reviewer | CTO (V4, V6), CPO for the runbook |
| TS2-1 (P2), SE9, E3 | cut-answer-in-the-other-runners | typescript-reviewer, structural-enumeration, data-integrity-guardian | CTO (scope) |
| TS2-2, SE11, OB10, E4 | comment-only-reads-ask | four seats | comment |
| LF1 (P2), LF2 | register-wording | legal-compliance-auditor | CLO |
| OB7 (P2), OB8 | runbook-and-alert-text-stale | observability-coverage-reviewer | text |
| AN6, AN7 | local-change-cause-is-lost | agent-native-reviewer | CTO (AN6), CPO (AN7) |
| N3, N4, PERF-6, PERF-7, SE5-rest, UI10 | adr-or-comment-not-exact | as named | text |
| T7, T8, T9, T10 | test-gaps | test-design-reviewer | tests |
| SG-1 | scan-gate-ok-misses-rows | semgrep-sast | comment on #13781, not this PR |

Class ledger:
- class=merge-deletes-what-no-commit-holds round=1 class-fix=landed run-time-binding=yes — real git, 13 shapes red before and green after. First instance V1 (a nested repository), second E1 (staged entries); the rule W1 replaces both.
