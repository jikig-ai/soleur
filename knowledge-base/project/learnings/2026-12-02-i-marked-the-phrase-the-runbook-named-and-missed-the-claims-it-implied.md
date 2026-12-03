---
title: I marked the phrase the runbook named and missed the claims it implied
date: 2026-12-02
category: compliance
module: legal-records
tags: [art-30, supersede-marker, load-balancer, web-2, review, sweep-by-subject]
issue: 12983
pr: 13396
---

# Learning: I marked the phrase the runbook named and missed the claims it implied

## Problem

Runbook step 6 (`cf-lb-a-record-gaplessness-verify.md`, "Fresh create on the Soleur account") gave a
verbatim marker and one phrase to sweep: "no DNS or load-balancer route". The PR marked all 7 placements
of that phrase and nothing else. The review found:

- **Live sentences the pool join made false, under other words.** "Held back from receiving any",
  "anti-pooling gate stays closed" and present-tense "out-of-band standby" sat in the register's PA-1 (d)
  and (e) cells, the replication row and the Hetzner row. None contained the swept phrase.
- **The prescribed marker missed a case.** It left out one of the three undocumented weight-0 paths its
  own source (the ADR-068 addendum of 2026-11-29) lists: web-2 as the pool's only healthy origin, which
  is the likeliest one.
- **"Since" read as first membership.** The marker said "since 2026-12-02T15:42:35Z" while the #13173
  audit records an earlier weight-0 pool membership, from 2026-11-01 to 2026-11-18. No marker recorded it.
- **The trigger went live with nothing watching it.** The pool armed ruling D32 (any request-driven row
  on web-2 at weight 0) the moment it was created. No alert or scheduled query exists, and no posture row
  recorded it.
- **The count rule found nothing.** The runbook said to count only text outside
  `[Superseded …]`/`[Updated …]` markers. All 7 targets sit inside #9372 markers, so the rule as written
  matches zero.

## Solution

- Grep by subject (web-2, pool, load balancer, weight 0, standby, out-of-band, anti-pooling). Read
  every hit outside a later marker's "as to" quote, a dated audit or a "Previous:" entry.
- Send every legal-wording finding to the CLO in one batch and apply its text verbatim. A fix-round CLO
  check then compared the applied text to the ruling.
- Do the read the trigger needs before merge: 0 request-driven rows on web-2 (#12983 comment
  7353632115). Record the trigger as an Active Items row (#13352).
- Replace the runbook count rule: count present-tense claims wherever they sit, and exclude only later
  "as to" quotes, dated audits and "Previous:" entries.

## Session Errors

1. **The marker time was the job's end (15:44:51Z), not Cloudflare's `created_on` (15:42:35Z).**
   Fixed in dbc7b7091e.
   **Prevention:** a "since" time for a resource comes from the resource's own `created_on`, never
   from the run that made it.
2. **A Python marker stripper was O(n²) and timed out.** It also scoped the count wrongly.
   **Prevention:** count raw occurrences, then classify each hit by its enclosing bracket span.
3. **Sweep keyed on the phrase, not the subject.** See Problem.
   **Prevention:** existing rule (compound Phase 0.5, "A CORRECTION sweep keyed on the claim's
   PHRASING"). It applies to runbook-prescribed sweeps too: a runbook naming a phrase does not narrow
   the subject.
4. **`betterstack-query.sh` raw SQL with `remote()` was refused** ("table function not permitted").
   **Prevention:** use the script's `--since/--grep` mode, which builds the allowed hot+archive union.
5. **The interrupted session left a merge and push of unknown outcome.**
   **Prevention:** after an interruption, check `git rev-parse HEAD origin/<branch>` before re-running.

## Triage

| item | recurring? | disposition |
|---|---|---|
| 1 created_on vs job end | recurring | covered by this learning |
| 2 O(n²) stripper | one-off | none |
| 3 phrase-keyed sweep | recurring | existing rule; the runbook count rule was fixed in this PR |
| 4 `remote()` refused | recurring | one-line note in this learning |
| 5 interrupted push | one-off | none |
