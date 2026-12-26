# Decision challenges: #14478 full shard re-price

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Pricing source for the regen (R1) | technical | Ruled by CTO agent, 2026-12-26: price from 5 `workflow_dispatch` runs of one frozen commit S on this branch (`ci.yml`, with the `main-health-monitor.yml` dry run as a second lane), minimum 3, and amend ADR-240 - merge_group runs time the code before this PR; dispatch runs are serial, complete and show no visible bias (3-run dispatch median / 9-run merge_group median is 1.03 at p50 over 231 suites above 10 s) |
| Registry battery mechanism (R2) | technical | Ruled by CTO agent, 2026-12-26: cheaper stubs plus stop at the first FAIL, no `--rows` split - the battery reads only the exit code, and stubs alone leave too little room under 600 s |
| Growth acknowledgement (R3) | technical | Ruled by CTO agent, 2026-12-26: only rows whose coverage grew may be acknowledged; the list is fixed before the first dispatch as `r2-state-move`, `pre-push-ratchet-lane`, `lint-encryption-posture` - `--allow-growth` acknowledges every violation in a write, so the list has to be checked against the refusal first |
| Always-on labels over 10 s (R4) | technical | Ruled by CTO agent, 2026-12-26: speed up; if `worktree-manager-bare` still prices over 10 s move it to edge-selection as `rename-guard` was, never raise the cap - a demotion keeps the label, so the timing window stays valid |
| Consumer-census budget (R5) | technical | Ruled by CTO agent, 2026-12-26: if the final table is still over either limit, move the heaviest non-`--pr-gated` `live-tree` row to `exclude` with its cost, one at a time - documented remedy, raises no cap, CI still runs the suite. Planning then found three census suites that parse YAML in pure Python, so the C loader comes first and the move is the fallback |
| Coverage equivalence of the reduced-work changes (R6) | technical | Ruled by CTO agent, 2026-12-26: accept all, each with the condition listed in the plan's Guard Contract - each keeps its verdict logic. After review on the same day three of those changes were dropped as unneeded (`R2_WORLD`, `RLF_ENUM`, the `r2-state-move` needle scan), so their conditions no longer apply, and two were tightened (`worktree-manager-bare` M1, the `generator` secret-scan install) |
| Light/heavy leg counts 13/2 (R7) | technical | Ruled by CTO agent, 2026-12-26: not in this PR, file a follow-up - about 100 s per light leg, but it touches workflow matrices, fixtures and censuses |
| One PR although the split thresholds are exceeded | operator (scope) | Settled by the brief: "One PR for this issue only" |
