# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-26-fix-sigpipe-mutation-row-and-guard-threat-model-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14555-14550-sigpipe-row-and-guard-prose-20261226T195021Z

### Errors
- A hook blocked a few long read-only commands of the planning agents because of an unpushed commit; shorter commands got the same facts.
- The CI log of the original #14555 failure was not read, so the root cause is inferred from the code and local runs.

### Decisions
- #14555: the recorder in the fake journalctl loses its SigIgn record; one read of /proc/$$/status and an exact count of two clean records fix both rows (CTO ruling T1).
- The endless stand-in writer of the brief is not built: measured, the rows stay flaky with it (row O1, operator scope item).
- #14550: comment items 1, 2, 4 and 5 are open; item 3 was already done (expenses.md reads 2026-12-25).
- The lint fails a missing threat model only on explicit plan paths, and a placeholder in every mode (CTO ruling T2).
- [skip-web-platform-apply] goes alone on its own line in the infra commit message and in the PR body.

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:product:spec-flow-analyzer, soleur:engineering:discovery:functional-discovery, soleur:engineering:review:test-design-reviewer

## Lead checks (task 0.1)
- Collision re-probe: no duplicate. PR 14742 edits plan-sharp-edges.md at another bullet; PR 6778 (old draft) shares plan and deepen-plan files.
- No open code-review issue overlaps the edited files. 7208 and 8008 concern memory-backstop, which this PR does not edit.
- cto_spawns=1 (planning).
- cto_spawns=2 (planning T1/T2; review T3/T4). No CTO spawn is left in this run.

## Review of 26909778e0 (11 seats, 0 P1 from the ten reviewers, plus the structural map)

class=anchor-not-bare-token round=1 class-fix=landed run-time-binding=yes (sandbox: the old line-by-line recorder, a clean mask for `unknown`, and an unshielded absolute-path call each turn exactly one row red)
class=silent-parser-accept round=1 class-fix=landed run-time-binding=yes (TS-30 to TS-37 red before the change; MB-10 to MB-12 delete each check)

dedup: 48 raw -> 25 unique (26 numbered findings from eight seats, plus the 22 map rows marked IN; typescript and semgrep reported none). All fixes go in the fix commits of round 1 unless the row says otherwise.

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| ARCH-1 | review-grades-named-residual-p1 | architecture | docs (T4) |
| SEC-1 | nobody-judges-residuals | security | docs (T4) |
| ARCH-2, AN-2 (verdict part) | misfit-has-no-verdict | architecture, agent-native | docs (T4) |
| AN-1 | step3-no-branch-without-lint | agent-native | docs |
| AN-2, AN-4 | item6-wording-and-label | agent-native | docs |
| AN-3 | lint-message-add-vs-replace | agent-native | lint |
| CQ-1, SEC-2, 1.31, 1.32, 1.33 | placeholder-variants-pass | code-quality, security, structural | lint (T3 a); a listed word or `<...>` fails, other wording is a residual |
| 1.18, 1.19, 1.20, 1.21, 1.24, 1.25, 1.29 | entry-or-section-not-recognised | structural | lint (T3 b, c) |
| 1.5, 1.7 | no-path-check-after-deepen-plan | structural | issue 14771 (T3 d) |
| 1.6, 1.8, 1.13, 1.14 | no-check-runs-on-the-file | structural | none: outside the narrowed Property, which speaks only of a plan passed by path or swept |
| ARCH-3 | docstring-lists-three-fields | architecture | lint |
| SEC-4 | non-utf8-traceback | security | lint |
| GH-3 | sweep-not-named | git-history | lint, ADR-180 |
| TD-1, PAT-2, 2.13 | static-row-matches-one-spelling | test-design, pattern, structural | bastion |
| 2.12 | unknown-fallback-unpinned | structural | bastion |
| 2.5, 2.6, 2.7 | unshielded-call-off-fixture-path | structural | bastion |
| TD-2, 2.20 | floor-slack-of-three | test-design, structural | bastion |
| S-2 | row-hides-state-on-failure | simplicity | bastion |
| S-3, PAT-3 | dead-redirect-in-pipe_rec | simplicity, pattern | bastion |
| S-4 | sharp-edge-restates-the-rule | simplicity | docs |
| CQ-2 | two-calls-comment-wrong | code-quality | bastion, plan |
| CQ-3, GH-1, GH-2 | stated-numbers-and-sources | code-quality, git-history | PR body, tasks.md |
| PAT-1 | cpuinfo-line-by-line | pattern | issue 14768 (comment) |
| S-1 | recorder-as-one-regex | simplicity | not taken: the present lines are the ones the 60-run jitter test and the 3000-record churn test measured |
| SEC-3 | skip-line-reaches-other-infra-pr | security | none: checked at the merge step |

## Fix round 1 (26909778e0..26034423bc, 10 seats, 0 P1)

class=anchor-not-bare-token round=2 class-fix=landed run-time-binding=yes (sandbox at the round 2 tree: a clean start value for `sig`, a clean mask for `unknown`, the old recorder, and an unshielded call with or without a reworded error text each turn the intended static row red) feeders=none
class=silent-parser-accept round=2 class-fix=landed run-time-binding=yes (TS-38 red before the change; MB-13 deletes the check) feeders=lint-guard-contract.test.sh; the sweep in test-all.sh (1,095 plans with a contract, no verdict changed)

dedup: 37 raw (36 new findings from nine seats, plus GH-1 from the panel) -> 16 unique. All fixes go in the round 2 commits unless the row says otherwise.

| raw finding | canonical defect key | reporting seat(s) | fix |
|---|---|---|---|
| ARCH-4, AN-6, FR1-PAT-1, CQ-5, SEC-7 | evasion-hole-without-ruling-passes-plan | architecture, agent-native, pattern, code-quality, security | plan item 6, deepen-plan Step 4 |
| SEC-5 | mislabelled-model-escapes-p1 | security | review line, ADR-180 |
| AN-5, SEC-6 | wrapped-template-placeholder-passes | agent-native, security | lint (`MUT:wrapped`), TS-38, MB-13 |
| CQ-4, ARCH-5, S-1 | residuals-not-in-ruling-row | code-quality, architecture, structural | row T3, plan, issue 14771 |
| TD-3, F1-3 | lint-clauses-without-rows | test-design, simplicity | TS-30.6 to TS-30.15, TS-33b, TS-35b, TS-39 |
| F1-1 | two-placeholder-paths | simplicity | lint, one function |
| F1-2, AN-7, FR1-PAT-2, CQ-6, SEC-9, TD-4, S-4 | todo-sentence-refused | seven seats | kept as ruled in T3 (a); the message now says it |
| F1-4, AN-8, FR1-PAT-5, S-5 | label-count-is-file-wide | simplicity, agent-native, pattern, structural | kept as ruled in T3 (b); the message now says it |
| SEC-10 | folded-entry-with-label-suffix | security | residual named; a prefix match would refuse one existing plan |
| S-2 (map row 1.33) | text-under-empty-label | structural | defined as the value in the lint docstring and the plan |
| SEC-8, S-3 | static-bastion-rows-loose | security, structural | bastion, both rows |
| FR1-PAT-4, CQ-8 | ci-without-catalog-blames-truncation | pattern, code-quality | bastion |
| ARCH-6, FR1-PAT-3 | reject-list-incomplete | architecture, pattern | plan 2.12 |
| CQ-7 | matrix-row-5-false | code-quality | plan |
| GH-1 | comment-without-source | git-history | bastion |
| GH-4, GH-5 | dropped-wording | git-history | plan item 6, review line |

## Operator Constraints

- constraint: prepare and verify only (issue 14503): no terraform apply, no plan against real state, no Hetzner resources, no Doppler secret reads without the explicit per-command go of the operator.
- constraint: keep local runs light (systemd-run, 2 cores, 4 GB); never drop a test to save time.
- constraint: run the ratchet lane only through the launcher in ship's ready-run-wait.md; run scripts/battery-tag-authorship.test.sh before marking the PR ready; post Review-Evidence in the machine format.
- constraint: technical forks go to soleur:engineering:cto; review seats run no gh, doppler or ssh; issues 14440 and 14327 are out of scope.
- ci-is-the-gate: the machine is contended, so rely on CI for the full battery and keep local runs light
