---
title: "Tasks: end a run with a closing summary after background agents finish"
branch: fix2-closing-summary-after-bg-agents
plan: knowledge-base/project/plans/2026-11-26-fix-closing-summary-after-background-agents-plan.md
lane: single-domain
---

# Tasks: closing summary after background agents

## Phase 1: Setup and tests first (RED)

- [x] 1.1 Add transcript fixture builders and the fixture directory (removed by the EXIT trap) to
  `plugins/soleur/test/unkept-promise-hook.test.sh`.
- [x] 1.2 Add closing-summary rows S1-S19 (BLOCK and ALLOW, each transcript row asserting its
  `SOLEUR_BG_STATE` value) and the transcript-reader parity row.
- [x] 1.3 Add the false-positive rows: the measured `after you` closing, the conditional-mood
  estimate, their twins, Kieran's five promise sentences, and the promise-reason paragraph row.
- [x] 1.4 Run the suite; confirm the new BLOCK rows and the false-positive ALLOW rows fail.

## Phase 2: Core implementation

- [x] 2.1 `bg_state` with the `async_launched` pre-filter, `BG_JQ`, the awk reduction and the
  trace line in `plugins/soleur/hooks/unkept-promise-hook.sh`.
- [x] 2.2 `bg_gate` (empty / carried, the outstanding-agent exemption) and `bg_block`, called
  once right after `last_assistant_message` is read.
- [x] 2.3 Header: `THE CLOSING-SUMMARY ARM` section and residuals 8-10.
- [x] 2.4 `CONDITIONAL_RE` gains `after you\b`; the `HYPOTHETICAL_RE` allow arm with the
  `PROMISE_RE` veto; the promise reason's answer/estimate paragraph.

## Phase 3: Testing

- [x] 3.1 Suite green; re-measure the literal floors from the green run.
- [x] 3.2 `bash scripts/guard-vacuity-floor.test.sh` green.
- [x] 3.3 Mutation checks from the Guard Contract (M1-M13, N1-N5) each turn a row red.
- [x] 3.4 Mode `100755` kept; AC6 diff check prints nothing.
- [ ] 3.5 Affected gate: `bash scripts/test-all.sh`.
