---
title: An unmerged migration is frozen once the dev lane applied it, and an audit tied to a fake sink proves nothing about the real one
date: 2026-11-29
category: workflow-issues
tags: [migrations, dev-ledger, fix-round, audit, zod]
---

# An unmerged migration is frozen once the dev lane applied it

## Problem

PR #12967's panel asked for a better shape of `189_approval_request_credential_vend.sql`. The fix round rewrote the up file.
CI's `tenant-integration` had already applied the first version to shared dev, and the runner never re-applies a name that is
in the ledger, so dev ran one text while the branch carried another. The byte-identity check went red. The edit was ruled,
tested and committed before anybody asked whether the file could still change.

## Root cause

"Not merged" was read as "not applied". The dev lane applies a branch's migration on the first green run of the branch, and
from then on the file is frozen byte for byte, comments included. A regex with a backslash in the down has the same property
one level up: `dev-ledger-reconcile.sh` pairs every blob the branch history carried, so a later cleaner down clears nothing.

## Solution

The up file was restored from its applied blob (`git show <blob>`), the test's frozen text was reset from it, and the
improvements moved to the files that are not applied: the down, the verify sentinel, the plan and the ADR. A wrong sentence in
the frozen header is corrected in the ADR, not in place.

## Key insight

- Before a fix round edits a migration, read the ledger side: `gh pr checks` for the tenant-integration job, and the blob
  recorded for that name. If it ran, the up file is not a fix target.
- A test that replaces the audit sink with a stub proves what the decision emits, not what the real validator keeps. One line
  in the shared refusal helper (`expect(safeVendFields(a)).toEqual(...)`) ties the two, and it found no defect only because it
  was added: five edits to the closed sets passed the whole suite before it.
- A schema parse reads inherited properties and a canonical serializer reads own ones. When a hash covers the serializer's text
  and the check covers the parser's view, compare the two texts before hashing.

## Session Errors

1. **The up file of an applied migration was edited in a fix round.** Recovery: restored from the applied blob.
   **Prevention:** the risk-tier-and-fix-rounds bullet on applied migrations.
2. **A decision row was classed `mechanical`, which the ruling gate refuses, and stayed so for ten days.** Recovery: ruled by the CTO.
   **Prevention:** run `technical-ruling-gate.sh --branch` when a row is added, not first at ship.
3. **`gh pr edit --title` was never run although the state notes said it was.** Recovery: titles set and read back.
   **Prevention:** read the title back in the same call.
4. **A body sentence "stays at 0.3.321" matched the soak gate.** Recovery: reworded. One-off.
5. **A brief that quoted a process-killing command was blocked by the hook that matches command text.** Recovery: written with the
   Write tool. One-off.
