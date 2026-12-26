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

## Operator Constraints

- constraint: prepare and verify only (issue 14503): no terraform apply, no plan against real state, no Hetzner resources, no Doppler secret reads without the explicit per-command go of the operator.
- constraint: keep local runs light (systemd-run, 2 cores, 4 GB); never drop a test to save time.
- constraint: run the ratchet lane only through the launcher in ship's ready-run-wait.md; run scripts/battery-tag-authorship.test.sh before marking the PR ready; post Review-Evidence in the machine format.
- constraint: technical forks go to soleur:engineering:cto; review seats run no gh, doppler or ssh; issues 14440 and 14327 are out of scope.
- ci-is-the-gate: the machine is contended, so rely on CI for the full battery and keep local runs light
