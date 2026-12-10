---
title: Jump flip evidence (#12867)
date: 2026-12-10
category: operations
tags: [bastion, jump, evidence, cattle]
---

# Jump flip evidence (#12867)

One `JB_ARM_RUN` line per `jump-dial-probe.yml` dispatch with `arm=via-web-2`, at column 0. The grammar and every
field's source are in the header of `scripts/jump-flip-preflight.sh` (JB-EVIDENCE). Lines are printed by
`bash scripts/jump-flip-preflight.sh --record-arm <run_id>` (read-only) and appended by J-b2's PR; hand-typed lines
do not pass, since `--act jb2-merge` re-derives every run-bound field from the run itself. The act reads this file
at J-b2's PR head. The breach runbook (`runbooks/breach-access-log-investigation.md`, "Rehearsal windows") matches
bastion jump lines to the `[started_at, completed_at]` windows recorded here.

No arm run has been dispatched yet.
