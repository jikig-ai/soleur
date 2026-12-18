---
title: Classify a fault in the shared resolver, answer it at the route
date: 2026-12-18
category: logic-errors
tags: [authorization, resolver, uniform-refusal, review-fix-round, vitest-mocks, mutation-testing]
module: Repo connect (setup, install, detect, cron backfill, re-check script)
component: authentication
problem_type: logic_error
symptoms:
  - a review fix made the shared resolver return a refusal outcome for a transient GitHub fault
  - the cron backfill and the binding re-check script, which share that resolver, then read a transient fault as a final answer
resolution_type: code_fix
root_cause: logic_error
severity: high
---

# Classify a fault in the shared resolver, answer it at the route

Context: authorization hardening on the repo-setup path (PR #14353).

## Problem

A review finding asked that a fault on one internal check be answered exactly like an ordinary refusal at the
API, so that the answer's status cannot carry information. The first fix did that inside the shared resolver: a
fault became the refusal outcome. That resolver has five consumers, though. Three of them (setup, install,
detect) answer a caller. The other two (the nightly backfill and the post-deploy re-check script) do not, and
they must keep treating a fault as transient: one retries next run, the other reports INDETERMINATE rather than
FAIL. Collapsing in the resolver silently converted their transients into terminal answers. The second review
round caught it in four seats at once.

## Solution

- The resolver returns a distinct indeterminate stage for the fault (`indeterminate/covered-probe`), defined in a
  module with no runtime imports so route tests that mock the resolver still get the real predicate.
- Every route that answers a caller maps that stage to the uniform refusal through one helper
  (`isCoveredProbeFault`), with the same builder, status, headers and body as the ordinary case, and reports the
  fault to Sentry with the stage tag.
- Non-caller consumers keep their existing transient handling, unchanged.
- The uniform body carries one fixed retry sentence for every reason, so a legitimate user hit by a transient
  fault has a next step and the body still says nothing about the cause.

## Key insight

Uniformity is a property of the caller-facing answer, not of the domain outcome. Before changing what a shared
function returns to satisfy one consumer's presentation need, list every consumer (`grep` the function name) and
ask which ones need the distinction you are about to erase. Classify in the shared layer; erase at the boundary
that owns the presentation.

## Session Errors

1. **Planning phase: Context7 quota exceeded; the neutral-wording check matched itself; markdownlint MD038/MD032.**
   Recovery: web-fetch docs; tightened the check; fixed the lint. **Prevention:** none needed (one-off).
2. **`tsc` ran out of memory at the default 2 GB heap.** Recovery: `NODE_OPTIONS=--max-old-space-size=8192`.
   **Prevention:** use that flag for `apps/web-platform` typechecks.
3. **Seven tests asserted the old unconditional write after round 1.** Recovery: updated them.
   **Prevention:** none needed (expected test update for a deliberate behaviour change).
4. **The issue-filing hook rejected two filings (body not a literal file; no `User-Impact:`/`Mandated-By:` line).**
   Recovery: wrote bodies with the Write tool and added the lines. **Prevention:** already hook-enforced.
5. **The commit did not regenerate the compiled C4 JSON after editing `model.c4`.** Recovery: ran
   `bash scripts/regenerate-c4-model.sh` and committed it separately. **Prevention:** run the regenerate script
   in the same commit as any `model.c4` edit.
6. **`vi.mock` factories for the resolver module lacked a newly exported predicate, and `importOriginal` failed.**
   Recovery: moved the predicate to a module with no runtime imports. **Prevention:** a pure predicate that
   callers of a commonly mocked module need belongs in its own dependency-free module.
7. **A new deadline test raised an unhandled AbortError rejection.** Recovery: attached the `.then` handlers
   before `vi.runAllTimersAsync()`. **Prevention:** settle-handle a promise before advancing fake timers that
   can reject it.
8. **A mutation check edited the first of five `abortableDelay(…, signal)` sites, not the 401 backoff, and its
   surviving mutant was misread for a moment.** Recovery: re-ran on the right line, the test killed it.
   **Prevention:** pin a mutant by line number and print the mutated line before running the suite.
9. **The round-1 fix collapsed the fault inside the shared resolver (the subject of this learning).** Recovery:
   round 2 moved the collapse to the route boundary. **Prevention:** grep every consumer of a shared function
   before changing its return for one consumer's presentation need.
