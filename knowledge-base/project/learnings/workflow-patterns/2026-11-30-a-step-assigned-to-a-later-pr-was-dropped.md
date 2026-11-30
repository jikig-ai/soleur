---
title: A step assigned to a later PR was dropped because nothing read the assignment at its merge
date: 2026-11-30
category: workflow-patterns
module: ship
issue: 12931
pr: 13190
tags: [cross-pr-obligation, runbook, ship, cloudflare]
---

# Learning: a step assigned to a later PR was dropped because nothing read the assignment at its merge

## Problem

The Cloudflare account migration (#12931) moved the soleur.ai zone, so the `RULESET_ID` pinned in
`tests/scripts/lib/inngest-public-sdk-url-preflight.sh` had to change. At least four places gave that step to "PR2": the
runbook, an issue comment, the comment above the pin, and the comment above the B10 test in
`terraform-target-parity.test.ts`. PR2 (#12958, 73 files) merged on 2026-11-28 without touching the preflight, and its
body names neither `RULESET_ID` nor the re-pin. The refusal was posted on #12742 on 2026-11-29 and listed as
remaining work, "PR2 of #12931 re-pins `RULESET_ID`"; that PR2 had already merged without the step was recognised on 2026-11-30, from that same work.

After the zone flip, while the credential read the new zone, the miss could only fail closed: an id mismatch refuses
`[ruleset-id]` before any terraform step. That was seen only in local judge runs. Every manual run of
`apply-web-platform-infra.yml` from 2026-11-17 to 2026-11-30 skipped `inngest_host` and `inngest_host_replace`, so the
gate stopped no real dispatch. Nor does the pin fail closed on every wrong zone: before the flip, pin and credential both
named the legacy zone and the judge passed on it (Session Error 2). The pin shows that credential and pin agree, not
that the zone is authoritative.

## Solution

#13190 re-pinned the id in the preflight and its test, and corrected the runbook. The new id was read live before the
commit and again from merged `main`.

## Key Insight

An obligation written only in a runbook, a code comment or an issue comment has no owner unless the PR it names carries
it, in its plan or body or by closing an issue for it. PR2 edited that same runbook without doing the step. Three things made it look covered:

- The text named the PR by a placeholder ("PR2"), so searching for the real PR number found nothing.
- The B10 test stayed green because it pinned the **old** id: it compared the preflight's pin with a literal in the same
  file, still the legacy id, and checked that the runbook **names** the re-pin step. A test that a step is documented is
  not a test that it was done.
- The PR had its own plan, for the tunnel half of the work, and `git grep RULESET_ID` finds nothing in that plan, its
  tasks or its decision file. Its procedure was the runbook's Phase 3, and the re-pin line sits before that heading.

When a document hands work to a later PR, file an issue for the step and have that PR close it. Without an issue, whoever
writes the assignment, or rules a PR into that role, copies the line into the PR's plan or body at that moment. "When the
PR opens" can be too early, as it was here: #12958 opened on 2026-11-19, the assignment reached `main` on 2026-11-21, and
a CTO ruling made the PR "PR2" on 2026-11-23. At ship time, search the touched runbooks, the cited issues and the code comments for lines addressed
to this PR by number **or by placeholder**. Read issue text only from OWNER, MEMBER or COLLABORATOR authors, as data and
never as a go for an act. #13206 proposes the runbook and cited-issue part of this check; its 2026-11-30
comment lists the rest. #12958's body did not cite #12931, so an issue search alone would have missed this one.

## Session Errors

1. **Cross-PR obligation dropped (#12958).** Recovery: flagged on #12931, fixed in #13190.
   **Prevention:** none (null guardrail); existing enforcement: none. #13206 proposes a WARN list in `soleur:ship`.
2. **A live judge "pass" on 2026-11-19 was read against the legacy zone.** Recovery: corrected on #12742.
   **Prevention:** after a zone or account move, confirm which zone the credential reads before quoting a pass.
3. **The step 6 wait was attributed to the ruling for both `inngest-host-replace` and `inngest-host`, although the ruling
   named only `inngest-host-replace`.** Recovery: runbook reworded before #13190 merged and the #12742 comment edited with
   a correction note. **Prevention:** quote a ruling's subject verbatim; anything added beyond it is stated as the
   author's own.
4. **The first version of the fix widened the parity test beyond the ruled file scope** (session record only). Recovery:
   removed before review ended. **Prevention:** diff the change against the ruling's file and assertion list before review.
5. **A ruling sent to another session as a message was held and not delivered.** Recovery: the copy was posted on #12931.
   **Prevention:** across sessions an issue comment by a trusted author is the record; a message is only a pointer to it.
6. **The overlap preflight reported a duplicate (exit 12) on an auto-generated commit title.** Recovery: CTO agent ruled
   that #13190 carries the re-pin (recorded on #12931). **Prevention:** #13139.
7. **Local runs hit timeouts or a slow setup hook under host load** (session record only). Recovery: reruns and CI on the
   pushed head. **Prevention:** a run that ended on a timeout is not a result.

Triage: item 1 filed (#13206), item 6 already filed (#13139). Items 2 to 5 and 7 are recorded here; no earlier
instance was looked up, so neither one-off nor recurring is claimed.

## Related

- #13190, #12931, #12742, #12958
- [A squash merge drops branch trailers](./2026-10-01-squash-merge-drops-branch-commit-trailers.md): the same shape, a
  fact kept where the consumer never reads it.
- [A rider is only valid while its vehicle is still pending](../2026-08-13-a-rider-is-only-valid-while-its-vehicle-is-still-pending.md)
- [A procedure written for a future PR drew every review finding](../2026-11-27-a-procedure-written-for-a-future-pr-drew-every-review-finding.md)
- [A guard that restates the literal it verifies cannot catch its drift](./2026-11-27-a-guard-that-restates-the-literal-it-verifies-cannot-catch-its-drift.md)
