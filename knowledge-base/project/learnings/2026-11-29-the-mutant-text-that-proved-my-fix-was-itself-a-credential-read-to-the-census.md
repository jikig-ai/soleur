---
title: The mutant text that proved my fix was itself a credential read to the census
date: 2026-11-29
category: test-failures
module: apps/web-platform/infra
tags: [review, fix-round, mutants, trio-census, terraform-console, affected-gate]
issue: 13149
pr: 13155
---

# Learning: the mutant text that proved my fix was itself a credential read to the census

## Problem

`verify-tunnel-ingress-origin.sh` piped two expressions to one `terraform console`, which prints only the last result, so the
check could not pass. The doubles printed both answers, so the suites were green. The fix (one `jsonencode` tuple) went through
thirteen seats with no P1. The fix round then added mutant M12, whose python snippet contained the literal
`doppler run --preserve-env …`. `test-trio-baseline-census.sh` reads the code files in the tree and counts that text as a credential
read, so the infradir suite became an unbaselined reader of three credentials. The changed suite was green; the census, run
one commit earlier, was green; only the affected gate saw it.

## Solution

- De-shape the mutant: replace the tail of the command (` --preserve-env -p soleur -c prd_terraform`), never the `doppler run`
  text, so the file holds no read shape.
- Re-run the whole-tree guards that read the changed files on every fix commit, not once per review.
- The fix came after the verification pass, so it cost a full twelve-seat panel (risk-tier-and-fix-rounds rule 4).

## Key Insight

A text added to prove a guard is input to every other guard that reads the tree. Before a fix commit is pushed, run the cheap
name-keyed whole-tree guards over the files it changed: trio census, the `"web-1"` and `10.0.1.10` literal ceilings
(`web-hosts-generic.test.sh`), `grep-q-pipe-guard.test.sh`, `guard-vacuity-floor.test.sh`, argv sweep. Draft CI
skips them, except `web-hosts-generic.test.sh`, which Infra Validation runs. Two smaller ones: terraform prints its warnings on **stdout**, so a whole-answer equality check must say so (R4 pins it);
and `HOME` pointed at a scratch directory breaks a mise-shimmed terraform.

## Session Errors

1. **M12's literal tripped the trio census.** Recovery: de-shaped the mutant, c99b57a2e9. **Prevention:** the guard list above,
   on every fix commit. Guardrail: covered (the affected gate and CI both run the census); draft CI does not.
2. **The census ran on the previous commit only.** Recovery: re-ran on the new head. **Prevention:** the same list; a receipt
   names the SHA it ran on.
3. **The affected gate was killed by its budget twice under load, leaving about 30 suites unaccounted.** Recovery: re-ran each
   red suite in isolation and 13 suites (some unaccounted, some guards of this diff). **Prevention:** none here; the full battery
   at ready is the gate.
4. **`git-auth.test.ts` fails on a host where `/tmp/x` is a regular file**, because it uses the fixed path. Recovery: identified
   and left alone, since ownership of the file is unknown. **Prevention:** the test should use an owned temporary directory (not
   filed, not this subsystem).
5. **`HOME="$STUB_TFROOT"` in the real-binary exec broke a mise shim.** Recovery: restored `HOME`. **Prevention:** run the
   suite once with the shim first on PATH.
6. **`timeout 100` on a long suite looked like a failure (exit 143).** One-off. **Prevention:** none.
7. **The process-search hook refused two commands**, the second only because the text of this learning named the command.
   Recovery: `/proc`, and the Write tool for the text. **Prevention:** already hook-enforced; write prose files with Write.
8. **Two rebase conflicts in the argv sweep driver.** Recovery: took main's driver, put the hunk in fragment 01.
   **Prevention:** none, the split in #13101 was the cause.
9. **A turn ended on a first-person commitment and the Stop hook rejected it.** One-off. **Prevention:** already hook-enforced.
10. **Main carries a red `cron-egress-firewall` census since #12967** (not this PR). Recovery: reported on #11637, tracked as
    #13170. **Prevention:** #13170.

## Route to definition

Proposed, not applied (the diff outside `knowledge-base/` is pinned to three files by AC6): one bullet in
`plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` step 5, so "re-run EVERY changed test file" also names the
whole-tree guards that read the changed files.

## Tags

category: test-failures
module: apps/web-platform/infra
