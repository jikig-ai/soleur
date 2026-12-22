# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-21-ci-test-jobs-2-and-lane-comment-fix-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14252-test-jobs-2-and-lane-comment-fix-20261221T211832Z
- Plan artifact: complete (selector=branch)
- Post-planning re-probe: no linked/open collision; overlap preflight exit=13 (shared files with 14447 draft, 14495, 14442) - continue.

### Errors
- plan-sharp-edges.md too large to read whole; read headings + 13 entries.
- Initial claim "no push-triggered workflow matches PR-A files" was wrong; corrected with a post-land check.
- CTO ruling S5 partially superseded by D1.
- First draft put PR-B precondition directive on the work issue; S6 moved it to a separate tracker.

### Decisions
- Two PRs; this PR-A (Ref only): comment-only lock fix, jobs=N stamp, serial-only pricing, monitor timing upload, ADR-240 amendment. PR-B: the flip + A/B + post-rollout check (CTO R1).
- PR-B starts when a separate follow-through tracker closes (CTO S6/S4/D2).
- Monitor run qualifies on green test-scripts jobs + 12 timing files (CTO C1/C2).
- Comment check matches only full-line comments (CTO Q5/S1/S2).
- PR-B gates: paired >=15% median speedup; balance-ratio delta <=0.10 (CTO R2/Q2/R3/S5/C6).

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan; agents: cto (5 batches, 34 rulings), architecture-strategist, code-simplicity-reviewer, test-design-reviewer, repo-research-analyst, learnings-researcher, functional-discovery.

cto_spawns=1

## Work Phase Evidence (for the PR body)
- Lane census (8b): before locked=197 total=880; after locked=81 total=899.
- RED on unmodified classifier: section 6 `git-data-root-token-census:lock-masking(raw=[lock:test-all])`; section 8 comment-only/indented/tabbed got `[lock:test-all]`.
- --census-check wall: before 123,221 ms; after AC3 alone 143,210 ms (over 142,000); after CTO ruling W1 (free rows may take worker 0) 128,211 ms, rc 0.
- Branch dry run main-health-monitor 51029110268 (head 6cdc76d09e): 15/15 suite-timings-scripts* artifacts, all start rows `jobs=1`; drift report over 12 light dirs: `RUN_MODE light jobs=1 source=timings-dir files=12`, `GROUP_SHAPE light 876 12`. Legs 7/12 and 12/12 red on two PR defects (lint-shell-capture-exit S4 in a13_rows; test-affected-kb-consumers baseline rows for the runbook-path message) — fixed in 6dafed5b7c.
