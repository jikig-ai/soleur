---
title: A triage page needs one act per reading, and a fake resolver needs getent's shape
module: System
date: 2026-11-29
problem_type: workflow_issue
component: documentation
symptoms:
  - "Three review rounds in a row reported P2s on the runbook Heartbeat section, none on the beat script"
  - "Four mutants of the nft set fill survived a 219-row suite"
root_cause: missing_validation
resolution_type: test_fix
severity: medium
category: workflow-issues
tags: [bastion, heartbeat, runbook, triage, getent, nft, fixtures, review, fix-round]
issue: 13113
pr: 13154
synced_to: [plan]
---

# Learning: a triage page needs one act per reading, and a fake resolver needs getent's shape

## Problem

PR #13154 gives the bastion a Better Stack heartbeat. After the main panel, two fix rounds and an escalated panel kept
finding defects in two places:

1. **The runbook's triage.** Each fix corrected one step and left another reading with two acts or none: a persisting
   incident sent to a replace that could not cure it, "a plan refused" telling a later agent to create a monitor that
   already existed, zero rows read as a code.
2. **The egress test.** The fake `getent` printed one line per host. The real `getent ahostsv4` prints each address
   three times (STREAM, DGRAM, RAW), and Better Stack answers with several addresses. A fill that kept only the first
   answer, only the last, all duplicates, or leaked the second address into the shared set passed every row.

## Solution

- Runbook: name one **default act** (report to the owner with the readings, change nothing). List only the readings
  that justify a different act. Any reading not listed takes the default. Recreating the monitor, which no PR step
  needs, was cut to constraints on #13116.
- Test: the fake answers two addresses times three socket types, and the batch row pins the exact set. Four mutants
  went red:

```bash
# before
uptime.betterstack.com) echo "192.0.2.4 STREAM uptime.betterstack.com" ;;
# after: getent's real shape
uptime.betterstack.com) for a in 192.0.2.4 192.0.2.5; do
  printf '%s STREAM %s\n%s DGRAM\n%s RAW\n' "$a" "$2" "$a" "$a"; done ;;
```

## Key Insight

Prose that routes a reading to an act has the same defect class as a `case` without a `*)` arm. Give it a default
first, then let each listed reading justify its departure. A fake command proves the code only for the output shape
the fake prints, so copy the real command's output (line count per answer, number of answers) before writing the row.

## Related

- `2026-11-27-a-runbook-routing-table-is-a-state-machine-the-code-never-sees.md`
- `2026-11-27-a-procedure-written-for-a-future-pr-drew-every-review-finding.md`
- `2026-11-29-the-fixtures-agreed-with-a-ruling-the-provider-source-disproves.md`

## Session Errors

1. **The planning stream stalled once** (forwarded). Recovery: resumed from checkpoint commit 0fcf966e6a.
   **Prevention:** one-off; the checkpoint commit is the control.
2. **A nested heredoc reused its outer delimiter and broke an edit script.** Recovery: file untouched, redone.
   **Prevention:** give an inner heredoc a different delimiter.
3. **Three rounds of P2s on the runbook triage.** Recovery: default act plus listed exceptions.
   **Prevention:** the plan bullet routed below.
4. **The fake `getent` had the wrong cardinality.** Recovery: real shape, exact set pin, four mutants.
   **Prevention:** same plan bullet.
5. **The local affected gate gave no verdict** (files changed under it, then signal 143 at load 31). Recovery: no pass
   claimed; suites run one by one, full battery owed in CI. **Prevention:** start the gate only on a frozen head.
6. **`terraform validate` in an uninitialized directory printed an error tail I had asked to see only one line of.**
   Recovery: `init -backend=false` in a private `TF_DATA_DIR`, then read the verdict. **Prevention:** read the exit
   code, not the last line.
7. **An empty log read looked like a missing verdict.** `gh run view --log` refuses while the run is in progress, and
   `gh api .../logs` refuses terminal escapes (gh 2.106). Recovery: `--allow-escape-sequences` to a file, control
   bytes stripped. **Prevention:** check `rc` and byte count before reading absence from a log.
8. **`completion-floor --phase review` stays red although the branch carries the trailer.** It reads only the last
   commit, while `emit-review-trailer.sh` is branch-scoped and refuses to emit twice, so any later commit (a fix-round
   trailer, a main sync, a learning) reds it. Recovery: none; the branch-wide read (`Reviewed-Coverage: full 10/10
   agents`) is the evidence. **Prevention:** the floor should read `origin/main..HEAD`; until then read the branch.
9. **A cleanup `rm -rf "$D"` after `cd` was blocked by a hook.** Recovery: kept the scratch directory.
   **Prevention:** hook-enforced already.
10. **`deploy-script-tests (3/4)` is red on main** (inngest pin analysis 61 days old). Recovery: none here.
    **Prevention:** tracked by #12787 and PR #13153.
