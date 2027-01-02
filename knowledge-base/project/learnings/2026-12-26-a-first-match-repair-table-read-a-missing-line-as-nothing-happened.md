---
title: "A first-match repair table was wrong in three passes, once because it read a missing line as nothing happened"
date: 2026-12-26
category: integration-issues
module: factory-runner-access-token
tags: [runbook, repair-table, cloudflare-access, service-token-rotation, terraform, doppler, review]
related_issues: [14450, 14460, 14501, 14503, 14327]
related_prs: [14742]
---

# Learning: A first-match repair table was wrong in three passes, once because it read a missing line as nothing happened

## Problem

The rotation procedure of the runner's Access token ends with a table: "when it does not end with `secret=changed` and
`exit=0`, the first row that fits counts". A wrong row costs a production change: bump a token that is good, or stop on a
token that is dead. The table had a defect in each of three passes:

1. Panel: no row for a signal after a good rotation, and none for a refusal before the apply.
2. Fix round 1: the new row for refusals also matched a run whose result file was **gone**. A reboot or a logout removes
   the result file, and a killed run leaves it without an `exit=` line; in each case the token may have been rotated, but
   the row said "nothing was applied".
3. Verification pass: "a refusal in the output" also matches the refusal that reports an earlier killed run, and a condition
   that never stops being true ("`/rotate` was called") hides the row below it.

## Solution

- A row that says "nothing was applied" needs positive evidence: a refusal of this run (not the ones that report an earlier
  run — `another run already used this plan` and `errored.tfstate`), or a result file of this run that has an `exit=` line
  and no "apply started" line. A missing file goes to the row "may have been rotated".
- The rows can rely on the file because the wrapper already wrote each line there before it printed it: a closed terminal does
  not remove the evidence.
- Fixed in the rehearsal PR (#15156, Ref #14503): the two table points of the last pass, the `errored.tfstate` exception,
  and the cutover runbook §3.4 sentence that the same pass found.

## Key Insight

Fixing one row of a first-match table changes what every row below it receives. Do not check the new row alone. Write the end
states down once (good run, signal after it, refusal, early signal, closed pipe before and during, killed run, reboot, 4xx,
lost answer, unchanged, changed but not live), and walk **all** of them from the top after **each** edit. For each row ask:

- Does it match on something that is absent? Absence is also what a crash leaves, so its action must be safe after a crash.
- Can its condition become false again? If not, the rows below it are dead from then on.

## What the providers do (measured offline, 2026-12-26)

Cloudflare 5.30.0 and Doppler 1.24.0 against a local mock, on Terraform 1.10.5 and 1.17.3:

- `client_secret_version` and `previous_client_secret_expires_at` are valid only together. By our choice (ruling D1)
  neither is set at creation, and the provider then sends version 1 by itself; both are literals from the first bump on.
- A version bump plans the token and the Doppler copy in one plan, so one apply carries both.
- Not provable offline: whether the real API returns the new secret in the answer to the update. The wrapper compares the
  secret in the state before and after for that reason.

## Session Errors

1. **The table defect came back in the fix round and in the verification pass.** Recovery: rows rewritten on positive
   evidence; the last pass's three wording points moved to #14503. **Prevention:** the walk above, now part of a bullet in `plan-sharp-edges.md`.
2. **Three repo-wide ratchets were red only in CI** (credential census, `fixture-relative-assert`, `grep-q-pipe-guard`).
   Recovery: fixed in `7d1b5734ad`. The local timeout of the repo-wide ratchets was recorded for an earlier tree; no local
   run of them was recorded for the fix commits CI found red. **Prevention:** CI covers them; a local timeout is "not
   measured", never a pass.
3. **The ratchet-lane launcher was refused by the harness**, because its text removes its own old status files. Recovery: not
   run and not worked around; the owner was asked. **Prevention:** ask for that approval when the review starts, not at ready.
4. **A reboot stopped nine review seats and cleared the scratch folder.** Recovery: the seats were resumed with their
   context. **Prevention:** keep seat reports and briefs in the run directory of the worktree, as done here.
5. **`main.test.sh` had three false failures after the reboot**: provider links in `.terraform` pointed into the cleared
   folder. Recovery: `terraform init -backend=false`. **Prevention:** never link a provider directory into a temporary folder.
6. **The brief asked for a literal `client_secret_version = 1`**, which fails `terraform validate` alone. Recovery: CTO ruling
   D1. **Prevention:** validate an attribute named by a brief against the locked provider before planning around it.
7. **Two hook refusals**: a heredoc that held the word "commit", and a push in the same call as the evidence comment.
   Recovery: a script file, and separate calls. **Prevention:** already enforced by hooks.
