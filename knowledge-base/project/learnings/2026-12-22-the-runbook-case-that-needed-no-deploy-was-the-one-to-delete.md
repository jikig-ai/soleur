---
title: "The runbook case that needed no deploy was the one to delete, and a check on PATH never proved the shim ran"
date: 2026-12-22
category: security-issues
module: apps/web-platform
tags:
  - sandbox
  - bwrap
  - claude-cli-upgrade
  - runbook
  - review
pr: 14533
issue: 14551
---

# Learning: the runbook case that needed no deploy was the one to delete

## Problem

Preparing Soleur for Claude Opus 5.6 and Sonnet 5.6 needed a newer Claude CLI. Two problems came out of that.

1. **A silent loss of isolation.** Our hardened sandbox is a `bwrap` shim that the CLI found through `PATH`. From CLI 2.1.346 the CLI starts the system `bwrap` and ignores `PATH`. Bash keeps working, so nothing looks broken. Our checks asked whether the shim was first on `PATH`, and that stays true after the loss.
2. **A runbook that would not settle.** The rollback section for a bypassed shim drew new findings in two fix rounds and again in the verification pass. Each fix added a signal or a case. The last two findings were both about one case: "the flag was changed, so change it back, no deploy". Followed as written, it could reopen sessions while others still ran without isolation.

## Solution

1. **Measure the effect from inside the sandbox.** The probe runs two Bash calls and reads, inside each, whether a nested user namespace is denied and how many process directories are visible. A pass reads `ok evidence=in_sandbox`; a loss reads `shim_bypassed`. Without the shim both fields must flip; two more control arms keep the shim and break one property each, so each field also flips alone. A root-owned `/etc/claude-code/managed-settings.json` with `sandbox.bwrapPath` selects the shim on both CLI versions, and a production session is refused if that file is wrong.
2. **Remove the case instead of repairing it.** A filter that fails is part of the image, so the container is always replaced. Two cases are left, and both replace it. The only open question is what to deploy: a revert, or `main` again after an intrusion. The escalated panel (16 seats) then found no P1 or P2.
3. **Put the deciding field in the row.** The runbook could not tell a wrong image from a changed container until the check's own log row carried `container=`.

## Key Insight

- When the same runbook section draws findings round after round, list its cases by **remedy**. A case that ends the incident without replacing the faulty thing is the suspect. Ask whether it can be deleted before you add a condition to it.
- A check on how something is found (`PATH`, a config value) goes stale when the caller changes how it looks. A check on the effect does not.

## Session Errors

1. **A cyber safeguard stopped the settings-precedence measurement.** Recovery: not reworded or retried; it is unmeasured and blocks PR 1b as task 1b.1. **Prevention:** plan such a measurement as a separate task that can stay open, so the rest of the work does not depend on it.
2. **Two fix rounds and the verification pass each found new gaps in the runbook's case rules.** Recovery: the faulty case was deleted. **Prevention:** list the cases by remedy after the first repeat finding (see Key Insight).
3. **Two general-purpose review seats were briefed `guard-scope: yes` and stopped at the canary.** Recovery: corrected by message and resumed with their context. **Prevention:** set `guard-scope` per seat from its agent type. `seat-brief-base.md` names only the structural seat; the `nextjs-react` seat is general-purpose too.
4. **A fix added three unguarded fixture writes.** Recovery: guarded. **Prevention:** already covered by `scripts/pre-push-ratchet-lane.sh`; run it before the review seats.
5. **A `Reviewed-Fix-Round` trailer was written for a commit that no seat had read.** Recovery: the unpushed empty commit was removed. **Prevention:** write the trailer only after the seats return, and compare its `Reviewed-Commit` with the head in their brief.
6. **Two P2 findings were first deferred to a later PR.** Recovery: undone and fixed here. **Prevention:** the merge check accepts only `unresolved-P1-P2=0`, so only a P3 can be deferred.
7. **`npx vitest` in reviews briefed "no network" printed an npm update notice, so it probably contacted the registry.** Recovery: none needed, nothing was installed. **Prevention:** add `NO_UPDATE_NOTIFIER=1 npm_config_update_notifier=false` to the seat brief, which has no test command today.
8. **Hooks denied four commands:** a piped script beside a heredoc, `gh pr` with unpushed commits, the flag script's name, and `ps` piped to `grep`. Recovery: split, pushed first, or used the approved helper. **Prevention:** none needed; the hooks did their job.
9. **`tsc` ran out of memory, and the linter found missing blank lines in the ledger and the plan.** Recovery: `NODE_OPTIONS=--max-old-space-size=8192`; blank lines added. **Prevention:** lint a ledger before staging it.
10. **The affected-tests gate waited behind another session, and its 40-minute limit counts the wait.** Recovery: the result is read from its own `RC=` line; a timeout is not a pass. **Prevention:** check `scripts/test-all.sh --capacity` before starting the gate.

## Related

- [ADR-075](../../engineering/architecture/decisions/ADR-075-agent-sandbox-tenant-read-isolation.md), addendum 2026-12-22
- [ADR-079](../../engineering/architecture/decisions/ADR-079-faithful-sandbox-canary-and-profile-redeploy-verification.md)
- [Runbook: canary probe set](../../engineering/operations/runbooks/canary-probe-set.md)
- [Shared seccomp filter and descriptor hygiene](./security-issues/bwrap-shared-seccomp-filter-fd-hygiene-20261006.md)
- [Masking `/proc` in the shim](./security-issues/bwrap-masked-proc-drop-not-cover-shim-20261011.md)
