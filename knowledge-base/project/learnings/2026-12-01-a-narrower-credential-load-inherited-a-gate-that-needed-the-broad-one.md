---
title: A narrower credential load inherited a gate that needed the broad one
date: 2026-12-01
category: integration-issues
module: infra-credentials
tags: [deploy, credentials, fail-closed-gate, static-guard, mutation-testing]
issue: 9294
pr: 13239
---

# Learning: a narrower credential load inherited a gate that needed the broad one

## Problem

#13006 moved ten deploy jobs onto a narrow Doppler project (`soleur-deploy-channel`). The shared loader ends with the Cloudflare
account-migration gate, which reads Terraform state. The narrow load carries no state credential, so the gate exited 2 with
`no-credentials-none` and every web-platform deploy failed from 2026-11-30T23:06Z. The PR's own CI was green: no suite drove a
caller's real inputs through the load and then the gate.

## Solution

`cfam_scope` skips, last, a load whose `source` is the narrow arm, that passed no broad token and has none of seven named
credentials set. The static half (check 12) classifies every loader call, pins the deploy-channel token to a narrow load's input
and closes the job's secret list. The caller drive runs each caller's parsed inputs through the action's real load and gate.

## Key Insight

1. When a shared step ends in a gate, a new narrower mode of that step needs the gate's own credential, or a decision that says
   why not. List the gate's reads before adding the mode.
2. A static guard that finds members by a text filter is open to every spelling the parser decodes. Pin the credential the member
   cannot work without, and parse every file; a fallback to raw text on a parse error reopens the same hole.
3. A condition that gates a fail-closed step must name which condition refused it. `no-credentials-none` told the reader to add a
   state credential to a job that held one too many.
4. Two targeted rounds found siblings of one shape. Stating the contract and the residuals in the check's header ended it, and the
   last sibling was ruled P3 because it gives its author nothing that a workflow skipping the loader does not already have.

## Session Errors

1. **A tally call ran after the shell directory reset and counted 10 seats on another branch's ledger.** Recovery: counted again
   in the worktree. **Prevention:** start every ledger command with `cd <worktree>`.
2. **`lint-supabase-deprecated-endpoints` failed in CI on a secret name in a test.** Recovery: a dated allowlist row.
   **Prevention:** run the repo-wide lints when a diff adds a secret name (already in the work skill's repo-global ratchet rule).
3. **A computed `MIN_ASSERTIONS` broke `guard-vacuity-floor`.** Recovery: literal floor, skip added to the total.
   **Prevention:** keep the floor a literal.
4. **The fixture-relative baseline moved by one.** Recovery: re-pinned in the same commit. **Prevention:** the guard caught it.
5. **Two mutation rows went red for another reason and several clauses had no row.** Recovery: rows moved or added; a kill table
   per clause. **Prevention:** remove each clause once and require exactly its row to fail.
6. **The first fix kept a raw-text fallback for files that do not parse.** Recovery: ruled P3, closed in a follow-up PR.
   **Prevention:** treat "could not parse" as red in a guard that enumerates members.
7. **`cf-account-migrate-job.test.sh` timed out locally at load average 46.** Recovery: CI is the authority. **Prevention:** none,
   host load.
8. **`soleur-sandbox.sh new` copies the whole tree (141 MB), which the seat brief forbade.** Recovery: seats removed it.
   **Prevention:** brief seats to use a `mktemp` directory when only a few files are needed.

## Related Issues

- See also: `2026-12-01-a-fail-closed-gate-must-census-the-callers-that-can-never-satisfy-it.md` for the reverse-census design rule that generalizes this incident.
- PR #13277 — parallel probe/job-exemption hotfix closed as superseded by this load-level fix; its review seat caught the zero-Terraform mutation blind spot captured in `2026-12-01-the-obvious-hotfix-still-needed-a-review-seat.md`.
