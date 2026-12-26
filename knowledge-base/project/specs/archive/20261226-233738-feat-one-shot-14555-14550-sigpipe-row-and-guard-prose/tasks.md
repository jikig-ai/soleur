---
lane: cross-domain
plan: knowledge-base/project/plans/archive/20261226-233738-2026-12-26-fix-sigpipe-mutation-row-and-guard-threat-model-plan.md
---

# Tasks: SIGPIPE mutation rows and the Guard Contract threat model

Edit only the files the plan lists. Never edit `runner-scripts.test.sh`, `runner-apply.sh` or `expenses.md`.

## Phase 0: Preconditions

- [x] 0.1 Lead only (`gh`): collision pre-check for 14555 and 14550; open code-review overlap query for the plan's files; re-read PR 14742 and PR 14706.

## Phase 1: SIGPIPE rows (#14555)

- [x] 1.1 `bastion-jump-log.test.sh`: write the `pipe_ok` rows on synthesized records. RED: exactly the one-record and three-record rows fail. Add the static row on the stub (Guard 1 row 8); RED on today's stub.
- [x] 1.2 Replace the stub's recorder with the single read.
- [x] 1.3 Replace `pipe_ok` with `pipe_state` plus `pipe_ok`; add the two state rows after the SIGPIPE mutants.
- [x] 1.4 Raise `MIN_CASES` from 178 by the rows added.
- [x] 1.5 `cf-access-deploy-token-rotate.test.sh`: single read in the `qmask=` probe.
- [x] 1.6 (not needed: the final recorder and judge are the measured code, unchanged) If the final code differs from the plan's block in more than comments, repeat the 60 runs with the control and update the "PR body facts" row.
- [x] 1.7 Commit with `[skip-web-platform-apply]` alone on its own line in the message.

## Phase 2: Threat-model field (#14550 comment, items 1 and 2)

- [x] 2.1 `lint-guard-contract.test.sh`: write the Guard 2 rows (RED; needle `**Threat model.**`; the template row uses the sweep, not explicit paths), raise `EXPECTED_MIN` from 28 by the rows added.
- [x] 2.2 `lint-guard-contract.py`: one check, `# MUT:threat` on every line of it, two modes, docstring.
- [x] 2.3 Plan SKILL.md 2.12: cut first, then add; run `lint-skill-body-budget.py`.
- [x] 2.4 `plan-issue-templates.md`: one line in each of the three blocks.
- [x] 2.5 Deepen-plan SKILL.md 4.11, Steps 2, 3 and 4 (under 600 bytes).
- [x] 2.6 `plan-sharp-edges.md`: the #14530 wording and the #13665 field list.
- [x] 2.7 ADR-180: append the amendment.

## Phase 3: Records (#14550 comment, items 4 and 5)

- [x] 3.1 Archived `tasks.md` 5.4 wording.
- [x] 3.2 `preflight-discoverability-test.test.ts`, archive path in the 124 -> 125 comment.
- [x] 3.3 Lead only (`gh`): file the `memory-backstop.sh` tracking issue. (14768)

## Phase 4: Verification

- [x] 4.1 Light local runs, each under `systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`: the two infra suites, `lint-guard-contract.test.sh`, `bun test plugins/soleur/test/review-tier-parity.test.ts`, shellcheck, `scripts/markdown-lint.sh` on the edited files.
- [x] 4.2 AC1 to AC8.
- [x] 4.3 PR body per AC9.
- [ ] 4.4 CI's required `test` check and the infra-validation jobs on the pushed head.
- [ ] 4.5 After the merge: AC11.
