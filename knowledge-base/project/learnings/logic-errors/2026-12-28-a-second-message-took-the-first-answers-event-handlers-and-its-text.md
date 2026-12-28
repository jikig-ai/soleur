---
title: "A second message took over the first answer's event handlers, and the text so far was lost"
date: 2026-12-28
category: logic-errors
module: hosted-chat
tags: [agent-sdk, streaming, turn-end, message-identity, accumulator, review-grading]
related_issues: [14551, 14878, 14879]
related_prs: [14839]
---

# Learning: which turn ends is a fact about messages, not about order

## Problem

A founder can send a second message while the hosted chat still answers the first. Three rounds of fixes in PR #14839 guessed from
order and flags which turn had ended. Each fix closed one interleaving and opened another. After that, a review seat found an older
defect in the same place: the second dispatch replaces the event handlers, and the handlers hold the answer's text so far. The new
handlers started empty, so the saved message lost everything written before the second message arrived.

## Solution

- **Decide by identity.** The SDK's result names the messages that it answered (`user_message_uuids`). The runner keeps a map of
  unanswered messages and settles those and any older sent one; a result without the list settles all that were sent. `queued_turn_count` looked like the right field and was always 0 in our runs.
- **Hand state over when the handler changes.** The runner now passes the text so far to the new handlers (`onTextSoFar`).
- **Say a side message beside the answer.** The "Which chapter?" replies share the bubble of a running answer. They now end their own
  bubble and put the answer's text back.
- A seat then drove 2000 random orders of messages, texts, results and chapter choices through the real dispatcher, runner and
  client. No text was lost.

## Key Insight

When a fix for a race asks "which came last?", look for the identifier that makes the question unnecessary. And when a callback object
can be swapped while work runs, list what the old object had accumulated: that state needs an explicit hand-over, or it goes with it.

## Session Errors

1. **The lead graded the lost answer P2, "not data loss".** The CTO overruled it. Recovery: raised to P1 and fixed here.
   **Prevention:** a saved record that ends up shorter than what the user saw is data loss, also when nothing crashes (added to the review
   reference on the escalation cap).
2. **A fix for a P3 (a cold start) caused two P2s.** Recovery: replaced by the identity rule. **Prevention:** in a class that has already
   needed two rounds, a small finding waits for the class fix.
3. **Finished review seats all read `crash` in the liveness sweep.** Recovery: swept again with the completed class.
   **Prevention:** already written down in `risk-tier-and-fix-rounds.md` (sweep each returned seat with `--stop-class completed`); it was
   skipped, not missing.
4. **A fixture had no writable HOME**, so a warning path ran against a mock without that function and the suite failed for a reason
   unrelated to the change. Recovery: run the suite with the normal HOME. **Prevention:** compare a surprising failure with the same command
   outside the sandboxed environment before reading the code.
5. **The browser gate failed under load** (load average 26 to 32 on 16 cores): one timeout, then the test server did not start twice.
   Recovery: the `e2e` job in CI passed on the same head. **Prevention:** read `uptime` before starting that gate.
6. **`net-issue-flow.sh --help` was read as a PR number** and logged a fail-open event. Recovery: ran it with the number.
   **Prevention:** none needed; one-off.
7. **The commit hook misreads a command that holds the word "commit" and also pipes a script to bash.** Recovery: separate calls.
   **Prevention:** commit in its own call, with `git -C <absolute path> commit -F <file>`.

## Tags

category: logic-errors
module: hosted-chat
