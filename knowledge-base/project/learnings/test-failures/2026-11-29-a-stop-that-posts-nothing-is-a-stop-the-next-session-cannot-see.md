---
title: "A stop that posts nothing is a stop the next session cannot see"
date: 2026-11-29
category: test-failures
module: cloudflare-old-login-token-remint
issue: 13137
pr: 13138
tags: [runbook, state-machine, mutation-testing, cloudflare, review]
---

# Learning: a stop that posts nothing is a stop the next session cannot see

## Problem

Cloudflare answers 400 with code 1011 when a Page Rules endpoint is called with an account-owned token. The Phase 5
tooling minted account-owned tokens for every consumer, so on 2026-11-28 a swap put a token its consumer refuses on a
live key, and it was rolled back. The fix
proves the staged token against its consumer endpoint before the swap and ties a retire to the live old token.

Nine seats, two fix rounds and one verifier found no P1. Most findings had one of three shapes.

## Solution

- **A stop that must hold across sessions writes a durable record.** A multi-session runbook routes a fresh session from posted records only. A
  refusal that posts nothing routes as if it never happened, and a later mint on another day passes. The records are
  `P5-REFUSED` (the owner was refused) and `P5-UNHELD` (a token may exist that nothing holds). `P5-REFUSED` stops the next
  same-owner mint and `P5-UNHELD` any mint until a later ruling, and a `P5-UNHELD` whose ruling names an id also needs that retire's `success:true` post.
- **A read-back belongs to one mode.** The returns table sent a retire to the revoke's read-back, which reads the old
  token. After a retire it confirmed or denied a deletion nobody observed. A row that serves two modes is split by mode.
- **A rule lives where the route lands.** The `http=000` exception and the `verdict=none` bound sat in the marker table
  while section 1 sent the agent to section 12. Six seats reported the same gap. A route that skips a table skips the
  limits in it.

## Key Insight

When a runbook spans sessions, ask of every stop: which posted line does the next session read to know it happened? When
it has none, the stop holds for one sitting.

For the suites: a mutant that expects a string the row's own `want` prints is killed by any failure of that row, a crash
included. Expect the `want ... got ...` form. The control is one run in which every mutant body crashes: 0 of 98 scored.
Each verdict class also needs two members; one 503 fixture is green when `5??` narrows to `503`.

## Session Errors

1. **Local full battery started while a sibling session ran its own.** Recovery: stopped on the operator's question, CI
   covers it once the PR is ready. **Prevention:** run the changed suites and their mutants locally; leave the repo-wide
   battery to CI.
2. **Affected gate returned rc 4 (refused).** Recovery: not counted as a pass. **Prevention:** already covered, rc 4 is
   refused by definition.
3. **The review trailer was emitted with `--findings 0`, so its subject read "review: no findings".** Recovery: the two
   unpushed empty commits were reset and re-emitted with `--summary`. **Prevention:** `--findings` counts findings
   found, not findings open; pass the found count or a `--summary`.
4. **A final mutation run was started before the verifier returned, and had to be stopped twice.** Recovery: re-run on
   the final tree. **Prevention:** start the closing mutation run after the last report that can change the files.
5. **A whole-repo paraphrase sweep and a `find /` by reviewers timed out.** Recovery: the sweep was scoped to the files
   that name the records. **Prevention:** scope a sweep by the files naming the subject first.
6. **A hook blocked an edit whose fixture held `secrets set` with no redirect, and a read-only grep whose pattern held
   the secrets-delete text.** Recovery: redirect added, pattern changed. **Prevention:** none needed, the hook did its
   job.
7. **Overlap preflight with `--files` returned exit 2.** Recovery: retried once at ship, otherwise reported as not
   checked. **Prevention:** none proposed, cause not measured.

## Related

- The [tautological-assertion learning](../2026-09-10-every-assertion-i-wrote-to-prove-the-fix-could-be-satisfied-while-the-defect-was-live.md)
- Runbook: `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
