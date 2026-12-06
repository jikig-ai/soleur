# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-05-fix-retro-13543-five-proposals-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-retro-13543-five-proposals-20261205T182448Z
- cto_spawns=1 (planning subagent, rulings F1-F8 and G1-G9)

### Errors
- gh issue create refused twice by hook (variable body path; missing consequence); third filed 13583 (MAX_POLL_MIN alignment).
- First deepen splice failed (scratchpad dir absent); re-run.
- Rows 10-12 of decision-challenges first failed the ruling gate; CTO ratified as G6.

### Decisions
- Queue position: sync-pr-behind.sh --queue-state appends pos=<N|->; 4-field reads take a _ sink (G1, G2).
- Archive check: standalone archive-commit-check.sh --evidence-line <line> <H>; first-parent no-merges count 1; mode compare; exact archive-kb link rewrite with parity row; archive-kb.sh unedited (G4, G7); referenced-path failure (G8).
- Poll: one st_read owns a consecutive fetch-error counter breaking at 3, shared by the post-sync re-read; heartbeat 15 while queued, 3 otherwise (F2-F4, F7).
- Byte budget: trims from four unpinned fence comments in ship/SKILL.md.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, learnings-researcher, dhh/kieran/simplicity/test-design reviewers, security-sentinel.

## Operator Constraints

- constraint: ship/SKILL.md is at 273855 of 273955 bytes, items 4 and 5 must be funded by trims in the same edit, run lint-skill-body-budget.py with each edit.
- constraint: Ship and merge-pr poll mirrors must stay in parity, the fixture runs both.
- constraint: Operator holds still apply and are out of scope, no inngest-host-replace and no op=resume without the operators go, do not touch the cancelled Inngest Health Watchdog run, do not touch the main checkouts .mcp.json edit.
