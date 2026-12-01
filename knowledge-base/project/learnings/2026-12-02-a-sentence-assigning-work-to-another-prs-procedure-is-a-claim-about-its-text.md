---
title: A sentence assigning work to another PR's procedure is a claim about that PR's text
date: 2026-12-02
category: workflow-issues
tags: [provenance-sidecar, inngest, review, prose-claims, attestation]
module: apps/web-platform/infra
---

# Learning: a sentence assigning work to another PR's procedure is a claim about that PR's text

## Problem

The inngest CLI provenance sidecar's `Capture date (UTC)` row aged past
`MAX_AGE_DAYS=60`, so `inngest-cli-staleness.test.sh` reddened every PR running
deploy-script-tests. The bump (#13153) was held by operator order until the
#12742 `inngest-host-replace` serves on v1.45.1. A CTO-agent ruling allowed a
re-stamp with the pin unchanged, recorded as a one-time exception paragraph.

That paragraph said "#13153's bump procedure (step 6) deletes this paragraph".
Four of five review seats falsified it: step 6 only re-stamps the header rows,
and a merge-tree simulation showed a rebase of #13153 keeps the paragraph
cleanly below the header conflict, with the staleness gate still 19/0 green over
a sidecar that would then call the pin "unchanged at v1.45.1" above a v1.53.0
header. Nothing would have caught it.

## Solution

- Reworded the sentence as an instruction to the bumping PR ("must delete it,
  because everything in it describes v1.45.1") and post that instruction on
  #13153 itself, where its owner will read it.
- Narrowed what the re-stamped date attests: the analysis was measured
  2026-09-29 against v1.45.1 and not re-measured; the binary is unchanged.
- Named the cost: the 60-day offline backstop is quiet through 2027-01-30.
- Sourced the 2026-12-11 lapse (the ruling, in the PR that adds the paragraph)
  and said no gate enforces it.

## Key Insight

A sentence that assigns future work to another PR, procedure or session ("X's
step N removes this", "the follow-up handles that") is a claim about text you
have not read. Grep that text before writing it; if it does not say so, write
an instruction and post it where that PR's owner reads it. A date row that
attests freshness, re-stamped without re-measuring, must say what it no longer
attests.

## Session Errors

1. **Preflight server-type awk matched the variable's description line.** Recovery: anchored on `^[[:space:]]*default[[:space:]]*=`. Prevention: anchor HCL extraction on the attribute assignment, never the variable block.
2. **mirror.hetzner.com scored FAIL from a workstation.** Recovery: reclassified INFO (Hetzner-network-only). Prevention: classify a probe by where it CAN be measured before scoring it.
3. **Cross-session message to the #13292 session expired undelivered** (permission-mode mismatch). Recovery: relay through a PR comment instead. Prevention: for cross-session coordination, post on the PR the other session watches.
4. **A turn ended without a Paused/Blocked line** (Stop hook). Recovery: end every stopping turn with one. Prevention: already hook-enforced.
5. **The paragraph claimed #13153 step 6 deletes it** (the subject of this learning). Recovery: review fix 59df8e6441. Prevention: grep the other PR's text before assigning it work.
6. **`emit-review-trailer.sh` rejected `--risk-tier routine` and `| tail -3; echo $?` printed 0.** Recovery: re-ran with `none`, captured rc before tailing. Prevention: capture `rc=$?` on the command itself, then display output from a file.
7. **A report-only review seat wrote a ref into the shared repo** (created then deleted `refs/remotes/origin/pr-13153-review`). Recovery: none needed. Prevention: brief seats to use `git merge-tree` on SHAs without creating refs.

## Tags
category: workflow-issues
module: apps/web-platform/infra
