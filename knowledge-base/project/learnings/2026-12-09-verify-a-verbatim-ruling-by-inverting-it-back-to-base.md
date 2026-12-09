---
title: Verify a verbatim-ruling PR by inverting it back to the base file
date: 2026-12-09
category: best-practices
tags: [legal, verbatim, fidelity, review, ledger]
module: knowledge-base/legal/audits, scripts/encryption-posture-ledger.json
related: [13688, 10538, 13808]
---

# Learning: verify a verbatim-ruling PR by inverting it back to the base file

## Problem

PR #13808 applied a binding CLO ruling (ten fenced blocks) to five legal records and three cells of
`scripts/encryption-posture-ledger.json`, with the instruction "do not paraphrase". A forward check
("each block occurs exactly once in its target") proves the ruled text is PRESENT. It cannot prove
that NOTHING ELSE changed: a stray edit beside the block, a deleted dated sentence, or a ledger file
re-serialized with a different indent all pass a presence count.

## Solution

Check in both directions:

1. **Forward:** every ruling block occurs exactly once in its named target, and every old string the
   ruling replaces occurs zero times.
2. **Inverse:** strip each ruled insertion (with the separator the ruling prescribes) and restore each
   replaced string. Compare the result with `git show <merge-base>:<path>`. It must be
   **byte-identical**. For the ledger, apply the three raw substring replacements to the base TEXT,
   not to parsed JSON, and compare bytes. That proves the file was never re-serialized.

Any residue in the inverse diff is either an unruled edit (a finding) or a separator the ruling
prescribed (record it explicitly). On #13808 the only residue was one blank line in the 2026-11-17
record, which is the separator the CTO had ruled.

## Key Insight

For a change whose contract is "exactly this text and nothing else", presence is half the
property. The inverse is the other half, and it is cheap: one script, one byte comparison per file.
A JSON file edited "in place" should be edited as text. Parsing and re-dumping changes the bytes
even when the data does not, and a substring replacement keeps the diff to the lines the ruling names.

## Session Errors

1. **`test-all.sh --affected --print-selection` ran past 15 min on a 10-file docs diff, and was stopped.**
   Recovery: the plan's T5 named the four covering suites, and each was run by its registered command.
   **Prevention:** already tracked by #13221 (superlinear pre-pass) and #12013. For a docs or ledger
   diff, name the covering suites in the plan rather than waiting on the selection.
2. **A two-dot `git diff origin/main` listed a file from a commit landed on main after the branch point.**
   Recovery: the three-dot diff showed exactly the intended files.
   **Prevention:** covered by the review skill's three-dot rule. Use `origin/main...HEAD` for scope claims.
3. **The T5 battery passed the 120 s Bash limit and moved to the background.**
   Recovery: waited for its rc file; no second copy was started.
   **Prevention:** start known-slow suites (`test-argv-bearer-sweep.sh`) with `run_in_background` and an
   rc file from the start.
4. **A `ps | awk '/pattern/'` liveness probe was blocked by the self-match hook.**
   Recovery: `ps … | grep <pat> | grep -v grep`.
   **Prevention:** hook-enforced (`pkill-self-match-guard.sh`). No new rule needed.

## Tags

category: best-practices
module: legal-records

## Route-to-definition (deferred)

Proposed one-bullet addition to `plugins/soleur/skills/plan/references/plan-sharp-edges.md`: "a plan that applies
ruled text verbatim gives its fidelity script an inverse check (strip insertions, restore replacements, require
byte-identity with the merge-base file)". Not applied in #13808, whose scope is fixed by the CLO ruling to six
files outside `knowledge-base/project/`. Apply it in the next PR that touches the plan skill.
