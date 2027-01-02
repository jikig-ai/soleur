# Session State

- run_health_dir: .soleur/runs/feat-one-shot-14127-proposals-bundle-20270102T082252Z
- cto_spawns: 1

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14127-proposals-bundle/knowledge-base/project/plans/2027-01-02-fix-14127-push-gate-ci-fail-fast-and-targeted-p2-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14127-proposals-bundle-20270102T082252Z

### Errors
None

### Decisions
- T1 (14958-01): Ruled by CTO agent — adopt single-use fail-closed `targeted-p2` (rc 3) with `Reviewed-Fix-P1: 0`, full-panel-only check, and path-map seat union.
- T2 (14839-03): Ruled by CTO agent — matrix-only `fail-fast: ${{ github.event_name == 'merge_group' }}` across all 6 matrix jobs in `ci.yml` + ADR-276 amendment (Part 2 checkout stall bound already shipped in PR #14920).
- T3 (#14127 / 14839-01): Ruled by CTO agent — surgical fixes in `ship-unpushed-commits-gate.sh` (quote-aware `brace_exp_seen` with `$SCAN`, scoped `first` glob, `gh_non_merge`, word-bounded `merge_evidence`, `MERGE_TRIGGER_ARM` prefix + incident `kind`), keeping lexer rc 3/2 fail-closed.

### Components Invoked
- `soleur:engineering:cto` (Rule interface, batched T1/T2/T3)

## Operator Constraints

- constraint: Rely on CI, not local test suites.
- ci-is-the-gate: Rely on CI, not local test suites.
- constraint: Do not touch the uncommitted files in the primary checkout; work in a worktree from fresh origin/main.
- constraint: Keep draft advisories out of anything public.
- constraint: #12589 stays open; its CI workflows stay on 5.5 on purpose.
