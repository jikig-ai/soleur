---
title: The last answer hid what the card already knew, and the event replay stopped at the reducer
date: 2026-12-24
category: logic-errors
tags: [approval-queue, reducer, derived-state, event-order, review, runbook]
module: apps/web-platform/lib
problem_type: logic_error
severity: medium
synced_to: [nextjs-react]
---

# Learning: The last answer hid what the card already knew, and the event replay stopped at the reducer

PR #14613 (Ref #14596) sends an Owner's approval decision from the chat over HTTP. The card then hears about one request
from two channels: the answer to the click, and the server's frames. They arrive in any order.

## Problem

A request that was approved and then expired unused must say so. Four review rounds each found another way to lose that fact:

1. The reducer kept only the newest status, so `expired` erased `approved`.
2. A re-sent card started from a fresh object.
3. The HTTP answer carried `decided_at`, and the hook dropped it.
4. The reducer had the fact, but the function that picks the card's state returned early on this viewer's own answer
   ("Already decided"), so the fact was never shown.

The first three fixes were each right for the reported case. A test already played every order of up to three events, and it
stayed green through rounds 3 and 4: it checked the reducer's fields, not the state that the person sees, and its list of
outcomes left out `already_decided`.

## Solution

- The stored fact is read before the viewer's own answer when the state is picked.
- The hook passes on what the answer says about the past, as a field that exists in the browser only. The strict wire schema
  refuses a frame that carries it, and a test holds that.
- One reviewer replayed 657,714 orders through the reducer **and** the state function, with every outcome. It left one older
  case, filed as #14618.

## Key Insight

When a label is computed from several sources (stored status, history, the answer to this person's last click), an early
return on one source hides all the others. Write the precedence down once, facts about the request before facts about the
click. Then replay event orders through to the label. A replay that ends at the reducer proves only the reducer.

## Session Errors

1. **Three fixes closed an instance and not the class.** Recovery: precedence in the state function. **Prevention:** the
   review-checklist line added with this learning.
2. **A runbook sentence written in a fix was false.** It told the reader to match a failed click to a log line, but a failed
   click writes no line; a match belongs to another click. Recovery: rewritten. **Prevention:** for each "find the line that"
   sentence, open the code that writes the line and check that it runs in the case described.
3. **Two repo-wide counters went red in CI only:** the number of declared probes, and the number of quoted host names.
   Recovery: the first was raised with its reason, the second avoided by reading the host list from Terraform.
   **Prevention:** covered by the work skill's rule that a suite chosen by changed files cannot see a repo-wide counter.
4. **A text was replaced everywhere although the inbox uses it too.** Recovery: the type check and an inbox test failed, and
   the old key came back. **Prevention:** search the key's users before replacing it.
5. **Two sentences called a request "still undecided"** when it can be approved. Recovery: reworded. **Prevention:** a comment
   about a request's state must hold for a Revoke too.
6. **A hook that guards merges refused commands that held no merge,** about a dozen times. Recovery: short commands or a script
   file. **Prevention:** push checked commits early; the hook only looks when commits are unpushed.
7. **`gh issue create` refused a body file under `/tmp`.** Recovery: file under the worktree. One-off.
8. **An agent start was refused because another call in the same message changed.** Recovery: sent alone. One-off.
9. **Context7 was over its quota.** Recovery: vendor pages read directly. One-off.
10. **Two reviewers sent a Bash call before the guard check.** The guard denied it. **Prevention:** see
    `2026-12-23-my-live-function-test-read-a-dropped-migration-and-only-was-false-twice.md`, item 6.
