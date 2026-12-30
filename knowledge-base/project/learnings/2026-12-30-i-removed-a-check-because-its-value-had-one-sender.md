---
title: I removed a check because its value had one sender
date: 2026-12-30
category: logic-errors
module: apps/web-platform cc-dispatcher, review fix rounds
tags: [race, redundant-check, fix-commit, review, held-files]
issue: '#14806'
pr: '#14945'
---

# Learning: I removed a check because its value had one sender

## Problem

A Concierge session that is stopped because its workspace copy is about to be deleted must not refresh the held-files count from that copy. The close hook tested
`heldRefresh && reason !== "workspace-stale"` for that.

A later fix let `stop` delete the held-files entry itself, because the same `stop` can also close with another reason. With that in place the check looked redundant: `stop` is
the only sender of `workspace-stale`, and `stop` now deletes the entry. The CTO agent ruled that the check goes, and the commit removed it **and the one test that pinned it**.

The premise was true and the conclusion was false. A session that is still being built has no entry yet. `stop` deletes nothing, the factory sets the entry later, and the
runner then closes the cancelled start with `workspace-stale`. The count was refreshed from the folder being deleted.

The affected tests, the type check and 8 of 8 mutants were green, because the only test for that order had been deleted in the same commit. The next full panel found it: nearly
every seat reported it, and one proved it with a run (1 refresh at the head, 0 with the check back).

## Solution

- Both stay: the deletion in `stop` (covers an open session, whatever the close reason) and the check at close (covers a start whose entry is set after the `stop`).
- The removed test is back unchanged. It failed before the fix and passes after it.
- The comment now names both orders, so the next reader does not see one of them as redundant.

## Key Insight

"Only X sends this value" says who sends it. It does not say **when**. Before a check is removed because the state it guards is now cleared earlier, list the orders in which
the state is set **after** the clearing: a start still under way, a retry, a second caller. If one exists, the clearing and the check cover different orders.

A second sign is cheaper to see: a fix commit that deletes a test together with the code it pins. The deleted test names the case that is given up. State in the commit why that
case can no longer occur, and prove it with a test of the replacement in that same order, or keep the check.

## Session Errors

1. **A check was removed on a true premise and a wrong conclusion** — Recovery: the check and its test were put back in `b4dfac1e22`. **Prevention:** the bullet added to
   `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`.
2. **The same fix commit made a second fault easier to reach** (a refused message ends the open session's approvals, #14972) — Recovery: filed. **Prevention:** follow a new
   `throw` to the last line of every handler that catches it, not only to the text the user sees.
3. **The legal-register check went red on this PR's own ruling file**, neither indexed nor waived — Recovery: the CLO agent wrote the register row. **Prevention:** already covered
   by `scripts/lint-legal-registers.sh` in CI; run it when a file under `knowledge-base/legal/audits/` is added.
4. **Two pinned counts failed only in the full CI run** — Recovery: fixed in `55da2b1724`. **Prevention:** already covered: a selected suite set cannot see a repo-wide ratchet, so
   dispatch the full CI on the branch before the panel.
5. **The scan gate refused several times under host load** (`unscannable-timeout-high-load`: one suite needs about 22 s of CPU against a 30 s limit) — Recovery: waited for a load
   under 14 and ran the two copies one after the other. **Prevention:** set `SOLEUR_SCAN_GATE_LOAD_WAIT_S` and wait for a quiet host before the first try.
6. **Background checks were killed for low memory** — Recovery: moved to CI. **Prevention:** one-off; a killed run is no result, never a pass.
7. **Commands refused by hooks, or run from the wrong folder** (a GitHub command while a commit was unpushed, a body file written in the same call) — Recovery: split into separate
   steps. **Prevention:** already hook-enforced.

## Tags

category: logic-errors
module: cc-dispatcher
