# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-23-fix-probe-pinned-windows-range-overlap-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14545-probe-pinned-windows-20261223T075313Z

### Errors

- First correctness reviewer stalled for about 13 minutes and was replaced; the replacement completed.
- Community and overlap discovery and the external research agents were skipped to keep the plan proportionate.

### Decisions

- Green legs with fewer than 12 live artifacts past the cutoff exit 3 (P1-A). Parent check: 0 such runs in the newest 60 merge_group runs; docs-only runs skip the legs and are passed over.
- An uncompleted run holds the window at exit 2 (P1-B); both windows are selected before any verdict (P1-C); a resized matrix exits 3 (P1-E).
- P1 clarification posted on #14545 before the first look (comment 7985553434).
- cto_spawns=3 (one in the parent, two rounds in planning); all rows ruled.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, code-simplicity-reviewer, architecture-strategist

## Merge Hold

- No merge, queue entry or auto-merge until the unchanged probe's first 5v5 look on #14545 is recorded as exit 1. On exit 0, close PR #14577 unmerged.

## Operator Constraints

- constraint: never git stash in worktrees
- constraint: never pkill with the full command line flag
- constraint: leave the main checkout .mcp.json untouched
- constraint: run the prepush secret scan (Bash timeout 400000, continue only on 0/43) before every push
- constraint: issues need the meta/machinery label plus User-Impact, Fix-Size and Mandated-By lines, with bodies written under .soleur/runs/

## Work Phase
- Status: complete
- Suites: probe 40/40, regen 254/254, guard-vacuity-floor 32/32, fixture ratchets 63/63 and 71/71, kb-consumers 32/32, trace and capture lints clean
- Mutation matrix: 24 of 24 mutations red on the named row, both controls green
- Affected gate: NO VERDICT. The host's low-memory guard stopped it at 262 of 337 suites started, no failure recorded. Not restarted; the full CI run on the ready PR is the gate
