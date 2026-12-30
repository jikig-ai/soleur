# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-security-pr-readable-state-bucket-and-pr-b-list-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-14331-pr-b-pr-readable-bucket-20261230T093509Z
- cto_spawns=2 (F1 to F8 during planning, F9 to F14 during the review)

run_health_dir: .soleur/runs/feat-one-shot-14331-pr-b-pr-readable-bucket-20261230T093509Z

### Errors

- Row lk.2 of the flip-read suite fails under a hex TMPDIR on the unchanged tree. This is PAT-12, which the plan fixes.
- A pre-command hook twice read plan text in a heredoc as a merge command. The text was written with the Write tool instead.
- collision-precheck.sh exited 10: the hits were PR 14986 itself and test runs of another worktree.

### Decisions

- F1: the ship bullet goes into ship/references/unattended-waits.md, because ship/SKILL.md has 118 bytes left.
- F2, F3, F4, F7: the comparison script uses a closed list per file, and one helper names the file and a way out.
- F5: variables.tf stays unedited, because a change starts the registry host-replace workflow.
- F8: the drift condition is read right before enqueueing and held until the merge.

### Components Invoked

- soleur:plan, soleur:deepen-plan, and the agents listed in the plan's Enhancement Summary

## Review Phase

- Panel: 14 seats on `c9d5aa455e`, all returned. No P1. Tier `single-user incident`, class code, no design risk. Both scan gates `ok`.
- Differences from the plan, found while building: `state-after-no-newline` stands in a module, because the import strip already ends top-level files with a newline; and
  `G2.14-code-unlisted` needed a new expected list.

### Findings and what became of them

| Finding (seats) | Level | Result |
|---|---|---|
| Seven mutants run, never graded (test design, simplicity) | P2 | fixed: seven `red` rows, and a row that names any ungraded mutant |
| Y6 hold missing from the section every replace route reads (user impact, agent-native, pattern) | P2 | fixed, F13; hold issue #15009 opened |
| "No secret may enter it" is not the rule (architecture) | P2 | fixed, F12 |
| Destroy-marker bullet forbids what two checks demand (agent-native, architecture) | P2 | fixed, F13 |
| Drift bullet names one stack's issue (agent-native) | P2 | fixed, F13 |
| "False on main tests the wrong thing" is untrue for a change (agent-native, simplicity) | P2 | fixed in the skill text and in the learning |
| Links, late override file, `*/` in an import block (security, structure, code quality) | P3 | fixed, F9 and F10 |
| Census spellings, escaped JSON key, other data sources, modules outside `modules/` (security, structure) | P3 | accepted, F9; listed for PR C |
| Refusals without file, root or full way out; write error blamed on the author (code quality, agent-native) | P3 | fixed |
| Version check keeps `TF_CLI_ARGS` (structure) | P3 | fixed, F11 |
| `lk.2` passes when its scan does not run; bucket count written twice (test design) | P3 | fixed |
| Rollback text, bucket without state, AC 12 evidence, comparison miss (data integrity, user impact) | P3 | fixed in the bucket file and the plan, F14 |
| Redundant case and file, repeated texts, dates (simplicity, history) | P3 | fixed |
| Two `find` walks into one (simplicity) | P3 | not done: the paths would become glob patterns of a directory name that the caller gives |
| Nested `sentry` root would be refused for a description string (code quality) | P3 | note for #14331; not in the matrix |
| `inngest-key-rotate.sh` and `doppler-read.sh tfapply` keep `TF_CLI_ARGS*`; stale claims in `infra-privileged-environment.tf` and ADR-241 (pattern) | P3 | outside this PR; listed on #14331 (AC 14) |
| Relays inherit `TF_CLI_CONFIG_FILE` and similar names (security) | P3 | accepted in the plan (Guard 4) |
| Old weights in `suite-durations.tsv` (performance) | P3 | older than this PR; no change |

## Operator Constraints

- constraint: Do NOT run cleanup-merged across other sessions worktrees.
- constraint: Technical questions go to the CTO agent, not to the operator.
- constraint: PR B needs its own fresh drift reading. Check the scheduled runs, about 06.00 and 18.00 UTC, before asking for a dispatch.
- constraint: No relay stage, host replace, op resume, op rollback or workflow dispatch without a typed go naming the exact command.
- constraint: No inngest-host-replace before section 4 of the design ruling is done.
- constraint: No 14331 merge that moves, rotates or destroys a credential or state without a typed go.
- constraint: Export PU_TIERB 0 for local tests.
- constraint: PRs use Ref, never Closes, for 14331, 12158, 9927 and 10390.
