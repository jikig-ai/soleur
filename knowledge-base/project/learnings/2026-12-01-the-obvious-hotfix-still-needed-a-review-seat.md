---
title: The obvious hotfix still needed a review seat
date: 2026-12-01
category: best-practices
module: workflow/review
tags: [review, hotfix, mutation-testing, fixture-shape, incident-response]
issue: 9294
pr: 13277
---

# Learning: the obvious hotfix still needed a review seat

## Problem

PR #13277 was an “obvious” production hotfix: exempt deploy-channel probe jobs that could never read Terraform state from the CF-account-migration gate. The hotfix even added the missing reverse-census row A7 so the incident shape could not recur silently.

The first implementation still carried a real defect. A7's analyzer prefiltered workflow files that contained no literal `terraform` mention. That meant it silently skipped exactly the zero-Terraform probe workflows the row existed to census. The chosen mutation target happened to contain prose `terraform` mentions, so the mutation suite never exercised the blind spot.

A fresh-eyes review seat caught it. The seat independently scanned the exempted callers, reported the A7 blind spot as blocking, and forced the fix before merge.

## Solution

The hotfix changed A7 to parse gated callers on demand rather than trusting the prefiltered population. Its mutation moved to `canary-status.yml`, a genuinely zero-Terraform workflow, so the mutation now discriminates the incident shape instead of reproducing the author's original assumption.

The non-blocking depth residual was not hidden: mode-separation for shared scripts was documented in #13279 rather than folded into an unbounded hotfix.

## Key Insight

Incident pressure changes review depth, not review necessity. The more obvious the fix feels, the more important the independent seat is, because author and incident responder share the same mental model that produced the blind spot.

For negative-shape logic, mutation fixtures must use the discriminating negative shape. “Remove an exemption from a file” is not enough when the defect is in how files without the trigger token are parsed or skipped. Choose the target whose defining property is the absence being tested.

## Session Errors

**The first A7 mutation did not exercise the property it claimed to test.** Recovery: the review seat's defect was fixed in `b967bc519c`, then the scope and runtime suites were re-run green. Prevention: every mutation brief names the discriminating property of the target fixture, not only the edit to make.

**A broader credential shortcut was considered during incident response.** Recovery: it was reverted before merge because it violated the pinned least-privilege invariant. Prevention: during hotfix design, state the invariant that must survive the incident before comparing fixes; a gate readability fix that widens credentials is not a repair of least-privilege architecture.

## Related Issues

- PR #13277 — hotfix whose review seat caught the blind spot.
- Issue #13279 — non-blocking residual for mode-separation depth.
- See also: `2026-12-01-a-fail-closed-gate-must-census-the-callers-that-can-never-satisfy-it.md`.
