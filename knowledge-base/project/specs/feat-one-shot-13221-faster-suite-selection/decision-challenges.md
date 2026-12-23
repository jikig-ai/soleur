# Decisions: feat-one-shot-13221-faster-suite-selection

All rows below are technical and were ruled during planning (2026-12-23). Nothing here waits on the operator.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 cheaper derive, shared cache tier, or both | technical | Ruled by CTO agent, 2026-12-23: (a) cheaper derive only; (b) shared tier and (c) both are rejected - (a) gives about 4x in the scratch prototype with one code path; (b) is flushed by the common edits to the paths lib, reverses ADR-242 decision 21 and weakens test T15 |
| D2 which levers are in | technical | Ruled by CTO agent, 2026-12-23: in are append-only probe recording, verified variable index, verified memo index, fork-free normpath and necessary-condition prefilters; out are the hand-written assignment parser (fallback only if D3 is missed), the exec-grep change, skipping `$(` tokens, and any change to `_AC_ESET`, `_ADC_REC_RSET` or `_affected_in_list` - smallest set that should meet the target, and skipping `$(` tokens would narrow selection |
| D3 acceptance target | technical | Ruled by CTO agent, 2026-12-23: two binding ratios and no absolute CPU-seconds; CI `select+enum / tail` at most 2.2 on the PR head, and local base/head CPU at least 3.0x over the same registrations, cold, recording on, slices alternated - CPU-seconds move about 3x with host frequency and both ratios cancel it |
| D4 regression test for the cost | technical | Ruled by CTO agent, 2026-12-23: a work count on a synthetic fixture (trace lines at N and 2N, growth at most 2.5x) plus the removal of `_ADC_REC_PSET`; never wall time - a trace cannot see bytes scanned, so the removal is asserted separately |
| D5 identity proof in place of the full local bench | technical | Ruled by CTO agent, 2026-12-23: function-level differential, one stream comparison in two worktrees, and bash 3.2.57 differential replace the full bench for this PR, with ADR-242 decision 16 amended to say when the full bench is still the contract; one unexplained difference reverses this and the full bench runs before merge - the per-file probe-set comparison checks more than the bench does |
| D6 the under-recorded probe slice | technical | Ruled by CTO agent, 2026-12-23: in scope with its own failing-first tests, including the poisoned-extraction route - it can serve a stale, narrower selection and the recording change rewrites exactly those lines |
| D7 closing #13221 | technical | Ruled by CTO agent, 2026-12-23: `Closes #13221` if the PR's own CI run shows ratio at most 2.2 and `select+enum` at most 135 s and D5 passes; ratio met but seconds not met means `Ref #13221` and the issue stays open; ratio not met means the PR does not merge - the issue is about CI headroom, so a CI reading closes it |
| D8 the uncommitted shared-tier prototype | technical | Ruled by CTO agent, 2026-12-23: revert it in the working tree before the first implementation commit; the patch stays saved in `.soleur/prof/prototype-shared-tier.patch` - follows from D1 |
