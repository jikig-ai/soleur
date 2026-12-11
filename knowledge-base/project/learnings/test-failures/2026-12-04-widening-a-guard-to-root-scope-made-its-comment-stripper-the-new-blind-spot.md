---
title: Widening a guard to root scope made its comment stripper the new blind spot
date: 2026-12-04
category: test-failures
module: apps/web-platform/infra (r2-soleur-account.test.sh)
tags: [guard-scope, stand-in-parser, hcl, fix-rounds, positive-control, review]
issues: ["#13199", "#12931", "#13505"]
pr: 13416
---

# Learning: widening a guard to root scope made its comment stripper the new blind spot

## Problem

The review of PR #13416 (#13199 P2, three empty R2 buckets on the Soleur account) found a P2. The shape
guard `r2-soleur-account.test.sh` stated a property for the whole Terraform root, but its predicates read
one file. The structural seat built 18 sandbox edits that kept it green.

The fix widened the guard to every top-level `*.tf` (G4). That reached files the old `sed` stripper had
never needed to handle, and the stripper became the new defect:

1. **Fix round 1 (four seats, P2).** The new multi-line `/* */` stripper looked for `/*` before checking
   for `#` comments and strings. Glob text such as `# ... /etc/default/*` and `"/api/shared/*"` opened a
   comment that never closed, so seven real files were blank from that line on (server.tf went from 1691
   code lines to 8). G4 was green while blind to them. Every G4 mutation row added a NEW file, and none
   appended to an existing one, so no row could see it.
2. **Fix round 2 (P2).** The string-aware lexer still treated a string nested inside `${...}` as code
   (`"${f("/*")}"`), and it printed heredoc bodies as code. An `api_token =` line inside a heredoc
   satisfied G3.
3. **Verification pass (P2).** The new identifier census left `variables.tf` unpinned. A second provider
   block reusing the Soleur token under another alias passed every check when placed there.

## Solution

- `strip_comments` became a small HCL lexer:
  - a stack of string, interpolation and brace states, reset at each line end;
  - heredoc bodies blanked;
  - a fail-closed `@@UNTERMINATED@@` sentinel that every predicate refuses.
- **L1 positive control over the real tree:** for every top-level `*.tf`, each column-0 block header and
  each `name =` assignment line found by a comment- and heredoc-aware raw count survives the lexer. It is
  red under both earlier lexers (measured). This is the row that would have caught round 1.
- **G4 mutation rows now append to existing files** (server.tf, cache.tf), below their real stray globs,
  and are no longer only new-file rows.
- **Identifier census.** With strings blanked, every `r2_soleur` token outside the bucket file must be
  `var.cf_api_token_r2_soleur`: exactly once in main.tf and once in variables.tf. G3 also refuses any
  other provider block that names the token.
- **The suite header states the lexer's residuals.** `terraform validate` and the CI plan are the engine
  of record. A newly found mis-read shape becomes a G4 row, not a new lexer.

## Key Insight

When a fix widens what a guard reads, the guard's own input normaliser (a comment stripper or a
stand-in parser) becomes its newest and least-tested surface. The rows you add to prove the widening
almost always exercise new inputs (a new file), never the real inputs the normaliser now has to digest.
Pin the normaliser in the same fix with a positive control over the REAL population: every line class the
predicates read survives normalisation on every real file. Then write down what the stand-in still
cannot see. Without that, each round finds the next sibling shape. Here that was `/*` in comments, then
nested strings and heredocs, then an unpinned file.

## Session Errors

1. **The fix commit introduced the lexer blinding (`/*` inside comments and strings).** Recovery: four fix-round seats found it, and a string-aware lexer fixed it. **Prevention:** a positive control over the real tree in the same fix as any widened normaliser (routed to `review/references/risk-tier-and-fix-rounds.md`).
2. **The second lexer missed strings nested in `${...}` and heredoc bodies.** Recovery: an interpolation stack, blanked heredocs, and L1 extended to assignment lines. **Prevention:** same as 1. The L1 assignment-line count turned it red under the round-2 lexer.
3. **The identifier census left variables.tf unpinned (verification pass).** Recovery: variables.tf pinned to one reference, and G3 refuses token reuse under any alias. **Prevention:** when a census exempts a file, pin the exempt file's count rather than skipping it. An exemption with no count is an unguarded file.
4. **The ledger edit joined two sentences with no full stop ("bytes rest The ...").** Recovery: fixed in fix round 1. **Prevention:** when appending prose to an existing string field, assert the joined text (`grep 'rest. The'`) and not only the appended text.
5. **Several fix-commit sentences overclaimed.** Examples: "never soleur-infra-privileged" (false under the DOPPLER_PROJECT override), "provider 4.x" (only 4.52.7 was checked), "every Tier-B job" (the deploy-channel arm is excluded), a one-line `removed {}` recipe that is not valid HCL, and a parity-row comment claiming placement in the push apply. Recovery: all reworded in fix round 1. **Prevention:** existing rule. For each causal or universal sentence a fix adds, name the falsifying command and run it (review SKILL.md, the "check every claim the diff's prose asserts" paragraph).
6. **A python edit script aborted on an assertion because the header text differed from memory.** Recovery: re-read the file and re-applied. **Prevention:** one-off. The assert-count guard worked as intended.
7. **The scan gate was first run with paths on stdin and returned `skip ... files=0`.** Recovery: re-ran it with the paths as arguments. **Prevention:** one-off. The `skip` token was correctly not read as SAST-clean.
8. **The first ledger edit assumed the JSON root was a list (AttributeError).** Recovery: walked the dict. **Prevention:** one-off.
9. **Forwarded from session-state:** a write-guard hook block, lint-infra-no-human-steps hits and bad-ruling-shape rows. Each was recovered in its own phase (see session-state.md).

## Tags
category: test-failures
module: apps/web-platform/infra
