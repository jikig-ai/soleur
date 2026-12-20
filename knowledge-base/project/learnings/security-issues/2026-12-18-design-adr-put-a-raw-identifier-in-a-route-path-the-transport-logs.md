---
title: A design ADR put a raw identifier in a route path that the transport logs
date: 2026-12-18
category: security-issues
module: architecture
tags: [adr, wire-contract, logging, gdpr, art-17, cloudflared, retention]
issue: 14326
---

# Learning: a design ADR put a raw identifier in a route path that the transport logs

## Problem

ADR-352 (the factory runner design, PR #14360) defined the erasure call as `POST /v1/tenants/<id>/purge`. Its logging
decision (D12) said runner logs exclude raw tenant IDs and URL paths. But the runner host's cloudflared ships to
Better Stack by stream, not by field, and it logs the destination URL on origin errors. Purge retries during an
outage would therefore write an erased user's raw ID into a 90-day log. The application-level exclusion was true and
did not matter, because a different layer logged the path. Two review seats (user-impact, security) found it.

In the same ADR, one retention bound lived in two decisions and the two copies drifted: D6 pruned nonce rows at 600 s,
while D11's sweeper and the counsel brief kept them 30 days. A third case came from the fix itself: the first fix
round defined the purge `opKey` as `purge:<tenantIdHash>` in the new wire section, but left D5 binding the bare
`tenantIdHash`.

## Solution

- Purge became `POST /v1/purge` with only `{"tenantIdHash": ...}` in the signed body. Its canonical HMAC input is
  defined (`opKey` = `purge:<tenantIdHash>`, `executionEpoch` = `0`), and golden vectors pin the request and the
  signed `200`.
- Each retention bound is stated once, in D11's sweeper bullet, and the other sites point to it.
- After the fix, a grep for the identifier (`tenantIdHash`) across the ADR found the second definition in D5.

## Key Insight

"Logs exclude X" is a claim about every layer that sees the request, not just the application. Proxies, tunnels and
load balancers log the request line, so in any route that can reach a log, identifiers belong in the signed body and
never in the path or query string. When a fix gives an identifier a new form, grep every site that uses the
identifier, not only the sentence that was wrong.

## Session Errors

1. **A PreToolUse hook blocked Bash while commits were unpushed; the pipeline paused between phases.** Recovery:
   ran the secret scan and pushed, then continued. **Prevention:** already hook-enforced; in pipeline mode, push
   right after each commit batch, and never end a turn between phases.
2. **`review-scan-gate.sh` run from the scratchpad printed `cd: …/references: No such file`.** Recovery: none needed;
   the verdict line was still emitted. **Prevention:** run the gate from the repo root, as the review skill says.
3. **The design put a raw tenant ID in a URL path that the transport logs (review P1).** Recovery: moved the identifier
   into the signed body. **Prevention:** plan Sharp Edges bullet (route identifiers out of paths whenever a
   proxy logs the request line).
4. **One retention bound drifted between two decisions in one ADR.** Recovery: one owning decision, with pointers
   elsewhere. **Prevention:** the same Sharp Edges bullet: state each bound once.
5. **Fix round 1 defined the purge `opKey` two ways.** Recovery: the fix-round verification seat caught it, and fix
   round 2 aligned D5. **Prevention:** after changing an identifier's form, grep the identifier across the changed
   files before committing.

## Tags

category: security-issues
module: architecture
