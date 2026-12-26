---
title: "An acknowledgement belongs to one erase, and the sentence I corrected was wrong again"
date: 2026-12-26
category: engineering
module: factory-orchestrator
tags: [cloudflare-workflows, r2, idempotency, code-review, test-guards, runbooks]
related_issues: [14460, 14501]
related_prs: [14707]
---

# Learning: an acknowledgement belongs to one erase, and the sentence I corrected was wrong again

## Problem

PR #14707 closed ten small findings in the factory runner and its Worker. Three of them hid more than their one-line titles:

1. **"Do not overwrite an acknowledged purge receipt" is not the full rule.** A plain "acknowledged always wins" keeps an old
   success after the same tenant is erased again in a new erasure cycle. The receipt then hides an erase nobody confirmed.
2. **A cap on concurrent sends changes who waits.** With 8 slots, a queue in insertion order lets rows with hours left block
   rows about to expire. A tenant purge that waits for a slot is held up by the sends it wants to cancel.
3. **A rename makes one write atomic, not a retry.** The old code skipped any target that already existed. A rename behind
   that same skip would still have kept a half-written object from an earlier attempt.

Review then found the same wrong sentence several times. The text said an older acknowledgement "is stored as
unacknowledged". That is false when the current cycle already has a receipt. The fix reached three of five places, and one
corrected comment made a new false claim.

## Solution

1. Tie the receipt to its erase: it stands while the tombstone's `erasedAtIso <= lastAt`, where `lastAt` is taken **before**
   the purge call. Write only if the etag that was read still holds, and let the Workflow step read again on a conflict.
   If the tombstone or the receipt cannot be read, the new result wins: losing a confirmation is safe, hiding a missing
   one is not. Limit: a repeated erase keeps `erasedAtIso` while the tombstone lives (30 days), so it belongs to the same
   cycle and the earlier acknowledgement stands.
2. Queue in order of arrival, but let startup recovery enqueue the earliest deadline first. A purge aborts the tenant's
   waiting and running sends and never takes a slot.
3. Write to a temporary file, then rename over the target, whether or not the target exists.

## Key Insight

- **"Keep the good result" needs the question "good for which request?".** A success flag without the time of the request it
  answers turns into a lie at the next request. Take that time before the call, not after it.
- **When a sentence about behaviour is wrong, list every place that states it, then check the new wording against the
  branch that decides it.** The rule stood in the ADR, two code comments, a test title and the plan, and that cost two
  review rounds. State it once and point to it.
- **Pin identities, not counts.** `18 vectors` stayed green when one vector was swapped for another; the list of ids did not.
- **A live check belongs where it can pass.** The conditional-write check stood among the preconditions, but needs a Worker
  that is deployed two stages later. Ask of each runbook step: what must already exist for this to succeed?

## Session Errors

1. **Two planning seats hung on a final command** (forwarded from `session-state.md`). Recovery: stopped them and used what
   they had reported. **Prevention:** give planning seats the foreground-with-timeout clause that review seats and fix
   agents already get. The plan skills do not have it yet.
2. **The local affected gate never finished**: once at its 2400 s budget, once stopped after 52 suites. The machine was busy
   and the run was capped at 2 cores. Recovery: the owner chose CI as the gate. **Prevention:** already covered by the
   host-load preflight in `soleur:work`; with a 2-core cap, name the CI option before starting the run.
3. **My watch on that gate reported "process gone" while it ran.** `systemd-run --scope` replaces itself with the command,
   so no process has that name. Recovery: watched the scope unit instead. **Prevention:** a line in
   `risk-tier-and-fix-rounds.md` beside the detached-gate rule.
4. **My mutation script had two bugs** (a local import hid the module; two mutants shared a handler name). Eight rows ended in
   an error instead of a verdict. Recovery: fixed the script and re-ran them until each was red. **Prevention:** treat an error row as not
   measured, never as red; the script already printed it apart from both verdicts.
5. **A corrected claim stayed wrong in one place and became wrong in another** (V-1, V-2). Recovery: recorded for PR 3 on
   #14460, since a fix after the verification pass needs a full panel. **Prevention:** already covered by the propagation
   rule in `soleur:work`; the second insight above adds the check against the deciding branch.
6. **Commands blocked by repository hooks** (unpushed commits, a changed shell variable in a commit call, an exported plugin
   root). Recovery: split the calls. **Prevention:** hook-enforced; each message names its repair.

## Related

- [A design ADR put a raw identifier in a route path that the transport logs](security-issues/2026-12-18-design-adr-put-a-raw-identifier-in-a-route-path-the-transport-logs.md)
- ADR-352, addendum 2026-12-25

## Tags

category: engineering
module: factory-orchestrator
