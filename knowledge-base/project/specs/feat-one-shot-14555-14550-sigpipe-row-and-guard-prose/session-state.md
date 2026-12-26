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

## Operator Constraints

- constraint: prepare and verify only (issue 14503): no terraform apply, no plan against real state, no Hetzner resources, no Doppler secret reads without the explicit per-command go of the operator.
- constraint: keep local runs light (systemd-run, 2 cores, 4 GB); never drop a test to save time.
- constraint: run the ratchet lane only through the launcher in ship's ready-run-wait.md; run scripts/battery-tag-authorship.test.sh before marking the PR ready; post Review-Evidence in the machine format.
- constraint: technical forks go to soleur:engineering:cto; review seats run no gh, doppler or ssh; issues 14440 and 14327 are out of scope.
- ci-is-the-gate: the machine is contended, so rely on CI for the full battery and keep local runs light
