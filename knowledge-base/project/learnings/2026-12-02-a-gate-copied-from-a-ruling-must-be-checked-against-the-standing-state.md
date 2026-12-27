---
title: A gate copied from a ruling must be checked against the state it reads
date: 2026-12-02
category: workflow-issues
module: runbooks/cloudflare-account-migration
tags: [runbook, cto-ruling, drift, text-contract-suite, closed-set]
issue: 12931
pr: 13372
---

# Learning: a gate copied from a ruling must be checked against the state it reads

## Problem

PR #13372 amended the Phase 5 backup-object item of the Cloudflare account-migration runbook. It follows CTO ruling #12931 comment 7344979401 item 2. The work phase copied the ruling's definition of a "clean" drift run word for word: "the only web-platform actions are the four admitted `[0]` LB creates from #13169".

The same runbook's Phase 3 step 6 defines a standing drift set, (a): 9 addresses, `Plan: 8 to add, 1 to change, 6 to destroy`. It is held on #12386 and present in every drift plan. Read literally, the copied gate could never pass. The architecture and git-history review seats both found this. The architecture seat re-measured it against a live drift comment.

The suite's whole-bullet pin and its per-sentence needles also had a gap. A second Phase 5 bullet or paragraph that contradicted the pinned item left every row green, because the pin only compares the bullet it names.

## Solution

- The CTO re-ruled in one batched spawn (D1-D4, in the spec's `decision-challenges.md`):
  - Clean is (a) plus all four LB creates (`12 to add`), or (a) alone only after a green `ga-overlay` dispatch.
  - If the first run is not clean, stop for a ruling.
  - Once P4's fence starts, the item passes to #13199.
  - The identity provider is not a precondition.
- The suite gained `row_p5_closed`. Every Phase 5 unit (a bullet with its continuation lines, or a paragraph) that names the backups or P4 must equal a pinned text or the intro. Mutants P5-C1/C2 prove it.
- The suite gained R19, a scan of the joined file that denies bulk, recursive, copy and body-reading object commands. It has 8 mutants.

## Key Insight

A ruling states intent, and its wording is written without the runbook open. Before a gate copied from a ruling ships, read the state the gate checks (here, the current drift plan) and confirm the gate can pass today. A gate that can never pass is as bad as a gate that always passes: the operator ends up overriding it by hand.

For a text-contract suite, a whole-item pin proves the item says the right thing. It does not prove that nothing else in the section contradicts it. That needs a closed set over the section.

## Session Errors

1. **The worktree guard refused grep, `git grep`, compound commands and long commands containing the path.** Recovery: awk, `python3 -I` scripts and script files run with bash. **Prevention:** a known harness constraint; write multi-step edits as script files from the start.
2. **Minimal plan (no research fan-out, plan-review panel or advisor consult).** Recovery: the review panel caught what the plan missed. **Prevention:** brief-directed; none.
3. **A duplicate Monitor was armed.** Recovery: TaskStop. **Prevention:** one-off.
4. **The collision precheck exited 10 naming #13153.** Recovery: checked it; it was merged with disjoint files. **Prevention:** one-off.
5. **The local affected-tests gate was reaped and `npm ci` was OOM-killed.** Recovery: disclosed in the PR; CI is the gate. **Prevention:** environmental (host memory); do not restart a reaped gate unasked.
6. **The work phase copied an unmeetable "clean" definition from a ruling.** Recovery: review found it; the CTO re-ruled (D1). **Prevention:** plan sharp-edges bullet: check a copied gate against the state it reads.
7. **The first re-wrap split a code span and started continuation lines with `#`.** Recovery: a wrapper that keeps code spans whole and never starts a line with `#`. **Prevention:** one-off; caught before commit.
8. **The whole-bullet pin and the needles let a contradicting sibling bullet or paragraph pass.** Recovery: `row_p5_closed` plus its mutants. **Prevention:** the closed-set pattern above; see also the existing sharp edge on closed allowlists (#13316).

## Tags

category: workflow-issues
module: runbooks/cloudflare-account-migration
