---
title: The fixtures agreed with a ruling the provider source disproves
date: 2026-11-29
category: test-failures
module: terraform plan gates, review fix rounds
tags: [terraform, hcloud, plan-gate, fixtures, review, fix-round, escalation]
issue: 12879
pr: 13111
---

# Learning: the fixtures agreed with a ruling the provider source disproves

## Problem

PR #13111 adds a gate that reads a Terraform plan before replacing the bastion. Two review rulings (Q-R1, Q-R2) assumed
that a refresh empties `hcloud_firewall_attachment.server_ids`, and the hand-written fixtures assumed that a no-op
firewall plans `apply_to: []`. Every fixture matched the predicate, so 144 gate rows, the mutation rows and two fix rounds were green.

The locked provider (hcloud 1.63.0) does neither:

- the firewall's `Read` writes the live `applied_to` into `apply_to`, so a healthy bound firewall always has one entry;
- the attachment's `Read` starts from the state ids and appends the live ones, so `server_ids` never shrinks;
- the attachment's `Update` diffs the desired set against the live firewall, so a stale id removes nothing.

The gate refused every healthy replace and every recovery of a failed one. Both fail closed, so nothing would have been
destroyed, and the first production dispatch would have been the first test.

It was found only because the fix-round cap sent the diff to a full panel, and the security seat planned the real
provider against a fake local API instead of reading the fixtures.

## Solution

- Grade the live binding the plan already carries (`hcloud_firewall.bastion` `after.apply_to`): `[]` or exactly the pin on
  replace, `[]` on recovery. Keep the label and `firewall_id` pins.
- Take the fixture shapes from plans the real provider produced, synthetic ids only.
- Read the provider's `Read` and `Update` for each attribute the gate grades before ruling on it.

The plans came from Terraform 1.17.2 with the locked provider; the workflow pins Terraform 1.10.5, which was not run.

## Key Insight

A hand-written plan fixture records what the author believes the provider does. If the same belief wrote the predicate,
the suite tests the belief against itself, and no mutation row can see it. Produce at least one fixture per gated shape
(healthy, failed midway, recovery) with the locked provider against a fake API; it needs no credential.

## Session Errors

1. **A third fix round ran on lead-only checks, and the trailer claimed `full 4/4` over a commit no seat had read.**
   Recovery: ran the owed escalation panel and corrected the record. **Prevention:** the two-round cap is a routing rule,
   not a budget; a fix-round trailer covers only commits a seat has read (bullet in risk-tier-and-fix-rounds.md).
2. **Gate fixtures and two rulings encoded an unmeasured provider behaviour.** Recovery: live-binding rule, fixture shapes
   from real plans. **Prevention:** bullet in plan-sharp-edges.md.
3. **Three rounds each found siblings of a hand-written shell scan in the wiring suite.** Recovery: the scan is now a stated
   tripwire, with residuals. **Prevention:** apply the 2026-11-11 residuals learning at the second sibling round.
4. **The scan gate was fed paths on stdin and answered `skip files=0`.** Recovery: passed them as arguments, `ok files=13`.
   **Prevention:** compare `files=` with the classified count before reading the token.
5. **`core.hooksPath=/dev/null` in the shared `.git/config`: no local hook ran on this branch.** Recovery: lints run by hand.
   **Prevention:** null guardrail, unwired: the lefthook checks exist and nothing runs them locally until the owner
   confirms why the setting is there (recorded since at least 2026-10-07).
   The lead also passed `-c core.hooksPath=/dev/null` on two cherry-picks, which added nothing to the disabled state and
   should not have been typed.
6. **Three agents stalled or ended with an empty report.** Recovery: resumed. **Prevention:** tell agents to run suites in
   the foreground with `timeout`, and check the worktree before trusting an empty report.
7. **An estimated suite weight was labelled `measured`, and Z3 counted only `floor` rows.** Recovery: `estimate` label, Z3
   counts both. **Prevention:** label by how the number was obtained.
8. **`test-argv-bearer-sweep.sh` timed out locally (806 rows ok).** Recovery: left to CI. **Prevention:** a truncated run
   is unresolved, never a pass.
9. **Tool misuse recovered on the spot:** space-separated `--files` to fix-round-seats.sh, a missing `meta/machinery` label
   on issue creation, a process-name search by full command line (blocked; the hook also matches the phrase inside
   heredoc text), chained sleeps, a variable body-file path, `lint-encryption-posture.py` on a plan path, and
   `gate-or-skip.sh` rc=4. **Prevention:** read the script's usage line first, and use Monitor for waits.
10. **A one-line regex escape CodeQL flagged as high.** Recovery: the file's own `escapeRe`. **Prevention:** reuse the
    existing helper instead of a partial escape.

## Tags

category: test-failures
module: terraform plan gates
