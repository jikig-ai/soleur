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

## Fix round 2 (2027-01-01, 13 seats on 724e141b4e..56e6eb71c3)

Result: P1 5 raw, P2 12 raw, P3 23 raw. Every finding of round 1 is closed, except the class of E1.

| raw finding | canonical defect key | reporting seat(s) | goes to |
|---|---|---|---|
| F1, SE12 (P1) | staged-folder-where-the-saved-work-deletes-the-file | data-integrity-guardian, structural-enumeration | CTO (W1) |
| F2 (P1), SE15 (P2) | staged-file-above-an-incoming-path | data-integrity-guardian, structural-enumeration | CTO (W1) |
| SE13 (P1) | file-in-the-place-of-a-recorded-repository | structural-enumeration | CTO (W1) |
| SE14 (P1) | untracked-file-in-a-sparse-copy-is-overwritten | structural-enumeration | CTO (W1) |
| F4 (P2), F5 | files-and-a-submodule-at-one-place | data-integrity-guardian | CTO (W1) |
| SEC4 (P2), PERF-9 | folder-walk-without-a-limit | security-sentinel, performance-oracle | CTO |
| F3 (P2), PERF-8 | list-of-new-files-above-10-MB | data-integrity-guardian, performance-oracle | CTO |
| CQ8, OB13, FA1 (P2) | adr-order-of-undo-and-broken-merge | three seats | text |
| UI11, UI12, OB12 (P2), TS3-1 | fresh-copy-before-the-work-is-saved | user-impact-reviewer, observability-coverage-reviewer, typescript-reviewer | CPO |
| OB11 (P2), OB14, UI13, FA2, SEC6 | runbook-rows-and-card-text-not-exact | as named | CPO, text |
| AN8 (P2), AN9, AN10, AN11 | way-out-for-staged-work | agent-native-reviewer | CPO |
| SEC5, SE16 | git-error-text-as-control-flow | security-sentinel, structural-enumeration | CTO |
| SEC7 | staged-between-check-and-merge | security-sentinel | CTO |
| CQ9, OB15, FA3, SEC8, TS3-2, LG1 | comments-and-one-log-message | as named | text |
| T11, T12, T13 | test-gaps | test-design-reviewer | tests |

Class ledger:
- class=merge-deletes-what-no-commit-holds round=2 class-fix=landed run-time-binding=yes — W1 was still a list of shapes. X1 looks around every changed path instead. Real git judged the final function: 3948 combinations and 3176 random pairs on git 2.56.1, 3948 and 3169 on 2.47.3, no harm in any.
- class=fresh-copy-before-the-work-is-saved round=2 class-fix=landed run-time-binding=n/a — one condition in the section instead of one per row (CPO item 7, limited by CLO E41).

Fixed: every row of the table. Rulings: `cto-ruling-fix-round-2.md` (X1 to X8), `cpo-ruling-review.md` item 7, `clo-review-read.md` E36 to E41.

Deliberate breakages of the new rules: 34. 29 turned a test red at once. Three showed a missing test, which was added and is red for them (a submodule that moves, a saved folder above the limit, the cause for a sparse copy). Two change no result: `--diff-filter=d` and the exclusion of recorded repositories from `committed`, because another condition of X1 already decides these states.

## Verification pass (2027-01-01, one fresh seat on f8badfc18f..09d87758c8)

Result: P1 0, P2 2, P3 0. All P1 and P2 findings of round 2 are closed, except the part of F4 that is VF2. No loss in about 19,000 more combinations.

| raw finding | canonical defect key | goes to | state |
|---|---|---|---|
| VF1 (P2) | register-says-the-step-never-hides-a-file | CTO (X10), CLO (E42 to E44) | text only; register, audit and ADR-358 changed |
| VF2 (P2) | broken-git-folder-where-a-new-submodule-comes | CTO (X9), CPO (item 8) | fixed: any `.git` there stops the step |

- class=merge-hides-or-breaks-what-git-shows round=3 class-fix=landed run-time-binding=yes: the map now also compares `git status` before and after the merge. Real git: no finding in 4708 combinations and 3205 random pairs on git 2.56.1, 4708 and 3222 on 2.47.3.

The CTO holds that X9 needs no reviewer, because it only removes an exemption. The review rules ask for the full class panel for a fix after the verification pass, so that panel runs.

## Escalated class panel (2027-01-01, 15 seats on ce51dd61c1..1a3d545b2e)

Result: P1 0, P2 5, P3 27. Cap line: `fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`. Thirteen seats would go live; security-sentinel after SEC9, structural-enumeration after SE17.

| raw finding | canonical defect key | reporting seat(s) | goes to |
|---|---|---|---|
| SEC9 (P2), PERF-10, PERF-11, CQ12 | folder-walk-without-a-limit | security-sentinel, performance-oracle, code-quality-analyst | CTO |
| SE17 (P2) | merge-setting-that-is-not-pinned | structural-enumeration | CTO |
| H1 (P2) | one-repository-guard-replaced-by-scope-in-the-merge | git-history-analyzer | CTO |
| AR1 (P2) | adr-order-with-a-filter | architecture-strategist | CTO |
| AN12 (P2), AN13 | moving-a-repository-aside-in-the-sandbox | agent-native-reviewer | CTO (run), CPO (text) |
| AR2, CQ10, S2 | records-do-not-name-the-rulings-that-win | architecture-strategist, code-quality-analyst, code-simplicity-reviewer | lead |
| S1 | two-conditions-without-effect | code-simplicity-reviewer | CTO |
| P3-1 | files-of-an-own-repository-become-unsaved-files | data-integrity-guardian | CTO |
| P3-2, SE18 | deleted-file-comes-back-under-a-new-name | data-integrity-guardian, structural-enumeration | CTO, CLO |
| SE19, SE20, SE21, CQ11, SEC10 | adr-and-comment-limits | structural-enumeration, code-quality-analyst, security-sentinel | CTO |
| SE22, OB16, UI14 | runbook-rows | structural-enumeration, observability-coverage-reviewer, user-impact-reviewer | CPO |
| LG2, LG3 | register-limits | legal-compliance-auditor | CLO |
| UI15 | plan-does-not-name-the-ignore-rule-limit | user-impact-reviewer | lead |
| T14 to T18 | protections-without-a-test | test-design-reviewer | lead |
| OB17 | failed-git-status-is-not-reported (also on main) | observability-coverage-reviewer | CTO |
| H2, H3, H4 | unverified questions | git-history-analyzer | lead |

Settled by the lead: H3 is refuted (`for-each-ref` and the others are not in `ALLOWED_GIT_SUBCOMMANDS`; every allowed command that only reads is in `READ_SUBCOMMANDS`). H4 is refuted (the stub still says when it starts, and now also when it is done). H2: the narrower pattern is ruling X5. UI15: the plan names both limits. T14 to T18: six protections, six new rows, and each row goes red when its protection is removed (ran).

Rulings: `cto-ruling-fix-round-3.md` (Y1 to Y11; #15110 filed for Y11), `cpo-ruling-review.md` item 9, `clo-review-read.md` E45 to E48.

Class ledger:
- class=folder-walk-blocks-the-process round=3 class-fix=landed run-time-binding=yes: every loop over paths pauses and ends with the deadline. Longest stall 14 ms (was 6.6 s); a test measures it.
- class=merge-strategy-from-the-config round=3 class-fix=landed run-time-binding=yes: both remaining sources are closed.
- class=merge-hides-or-breaks-what-git-shows round=4 class-fix=landed run-time-binding=yes: git itself answers whether a repository works. Map: 5,012 combinations and about 1,580 random pairs on each git version, no harm.

Checks on the fix: type check clean; 175 files, 5,903 tests green; on git 2.47.3, 316 of 317 in five files. The one is "matrix 2b (TD-forge)" in `session-sync-kb-only-push-real-git.test.ts`, and it fails in the same way with the code of `main`. It is safe: git 2.47.3 refuses the forged commit one step earlier, so nothing is pushed, and `syncPush` reports `local_git_failed` instead of `hash_mismatch`. Only the test expects the wording of a newer git. Not changed here.

Deliberate breakages of this round: 18 (six for T14 to T18, twelve for Y1 to Y3), all red. The first version of the SEC9 test did much real disk work and timed out on a busy machine, so two breakages were red for the wrong reason. Two tests on a controlled clock replaced it, in under a second each.

### The automatic commit and a user's own repository (Y12, 2027-01-01)

The CLO held the merge: once the saved work has a file below a folder that is a git repository of the user's own, the automatic commit took every file of that repository, excluded ones too, and the push sent them to GitHub. Y12 leaves new files below such a folder out. The CLO read the code and the test and no longer holds the merge (E54 to E56). The CPO asked for #15115 and a daily check, `scripts/followthroughs/left-out-files-15115.sh`.

Checks with Y12: type check clean; 186 files, 6,734 tests green; on git 2.47.3, 323 of 324 in six files, and the one is again "matrix 2b (TD-forge)". The new test on the old code: 5 of 7 red. Six breakages of the new rule by the CTO: all red.

#15115 has its directive and the label `follow-through`.

### Fix round 4 (Z1 to Z11, 2027-01-01)

The second escalated panel (15 seats on `5cb7427d90`) found Y12 open: files of a subfolder of the user's other repository, and all content of a folder in the place of a saved file, still reached GitHub, and a note that was moved there disappeared from it. Z1 to Z4 replace the rule (`cto-ruling-fix-round-4.md`). The CPO's item 11 adds the alert, a due date for #15115 and the words for the agent and the runbook.

- class=folder-name-takes-what-nobody-judged round=4 class-fix=landed run-time-binding=yes: `add` is no longer an allowed command of this runner, and `update-index` refuses a folder.
- Cap: `fix-round-cap: capped escalations=2 cap=2 source=tally shas=9c52fba047,cc26080041 post_cap=0`. This fix gets one verification seat.

### Post-cap verification seat 1 (2027-01-01, `data-integrity-guardian` on `9c52fba047..119ec83c1d`)

Attested at `8dc33e1c79` (`Reviewed-Fix-Round: capped 1/1 agents`). Result: P1 2, P2 1 (data loss → P1 under severity rubric), P3 0. No publication leak found; 8 suites green; 3/3 sampled mutants killed.

| raw finding | canonical defect key | severity | disposition |
|---|---|---|---|
| DI4-1 | working-repo-below-deleted-note-evicts-held-deletion | P1 | fixed: partition colliding repos, stage independent repos first, stage colliding repos in one atomic `update-index` run only when `leftOut === 0` |
| DI4-2 | unborn-repo-or-unreadable-dir-replaces-tracked-note-silently | P1 | fixed: track `xy[1] === "D"` directory replacements matching `isOtherRepository` / `inOtherRepository` and increment `leftOut` when `ls-files` lists nothing below them |
| DI4-3 | list-new-files-overflow-with-zero-new-drops-held-deletion | P1 (data loss) | fixed: `leftOut += Math.max(1, isNew)` on `listed === null` |

Also fixed three CI-red checks surfaced on `119ec83c1d`:
- `markdown-lint` (`MD034/no-bare-urls`): backticked `hello@soleur.ai` in `knowledge-base/engineering/operations/runbooks/unsaved-copies-at-a-redeploy.md`.
- `lint-shell-trace-credential-refusal`: split `START_ISO` and `END_ISO` onto separate lines in `scripts/followthroughs/left-out-files-15115.sh`.
- `web-hosts-generic.test.sh` (`"web-1"` literal ratchet 436 > 435): replaced synthetic `"web-1"`/`"web-2"` with `"web-3"`/`"web-4"` in `scripts/followthroughs/left-out-files-15115.test.sh` (#12910 convention).

Next: commit, push, and run post-cap verification seat 2 (`post_cap=1`) on the new fix range.
