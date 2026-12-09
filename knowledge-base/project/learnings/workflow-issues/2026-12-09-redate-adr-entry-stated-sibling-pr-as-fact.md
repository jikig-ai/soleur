---
title: A re-date ADR entry stated the sibling PR's unmerged mechanism as fact and claimed the rotation retires the rows
date: 2026-12-09
category: workflow-issues
tags: [census, trio-baseline, adr, re-date, prose-claims, review]
issues: [9294, 13756, 13800, 13805]
---

# Learning: a re-date ADR entry inherits the sibling plan's tense and its exit story

## Problem

PR #13800 (PR-0 of #9294) re-dated four trio-baseline rows and added an ADR-241 entry written in the same
sitting as #13756's plan. The entry (a) said the deploy token "rotates through" Cloudflare `/rotate` while
#13756 was an unmerged draft and the runbook still documents the two-PR swap; (b) said the rows "stay until
#13756 merges and the rotation runs", but census T2 retires a row only when the read shape leaves the file —
a rotation changes no file; (c) copied the plan's "a leaked token takes no grace window", which is a
mint-script limit (refuses expiry < 1h), not an API limit: omitting `previous_client_secret_expires_at`
revokes the old secret at once and keeps the token id.

## Solution

Fix round fccd1779b4: future/conditional tense with "until then the runbook's two-PR swap is the procedure";
Re-date reason names the actual exit (remove the literal `doppler secrets get` read shapes, or re-date again,
tracked in #13805); leaked-token sentence rewritten from Cloudflare's docs. Census 653/0; diff still two files.

## Key Insight

An ADR entry is a record of present truth. When it describes a mechanism owned by an unmerged sibling PR,
write it conditional on that PR's merge and name what governs until then. When it states how a census row
retires, derive the exit from the census's retirement predicate (T2: read shape gone), not from the plan's
narrative ("after the rotation runs").

## Session Errors

1. **ADR entry stated unmerged #13756 `/rotate` path in present tense** — Recovery: fix round fccd1779b4 — **Prevention:** for every sentence describing another PR's mechanism, check `gh pr view <N> --json state`; if not MERGED, write it conditional and name the current procedure.
2. **Re-date reason claimed the rotation retires the rows** — Recovery: reason now names T2's read-shape exit and #13805 — **Prevention:** derive any "rows retire when…" claim from the census predicate that retires rows (T2 in test-trio-baseline-census.sh), never from the plan.
3. **"Leaked token takes no grace window" copied from the plan** — Recovery: rewritten from Cloudflare rotate docs (omitted field = immediate revoke) — **Prevention:** a claim about an external API's behaviour gets a Context7/doc lookup before it enters a durable record; a script's own limit is not the API's.
4. **Stop hook blocked an end of turn ("names an action you have not taken")** — Recovery: invoked review immediately; ended paused turns with "Paused: …" — **Prevention:** already hook-enforced; one-off.
5. **`xxd` not installed on host** — Recovery: used `od -c` — **Prevention:** one-off; prefer `od`/`tail -c` for byte checks.
6. **Plan declared User-Brand threshold "aggregate pattern" while review ran tier none** — Recovery: corrected in the scratchpad plan at QA — **Prevention:** one-off; baseline/ADR-only plans declare `none`.

## Tags

category: workflow-issues
module: tests/scripts/trio-baseline, ADR-241
