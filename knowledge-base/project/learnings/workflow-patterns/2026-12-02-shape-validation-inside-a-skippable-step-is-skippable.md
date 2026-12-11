---
title: Shape validation inside a skippable CI step is itself skippable
date: 2026-12-02
category: workflow-patterns
tags: [ci, matrix, skip-gates, fail-closed, mutation-testing]
module: CI
component: development_workflow
problem_type: workflow_issue
symptoms:
  - matrix-shape validation initially lived only inside the expensive battery step
  - a markdown-only skip would have bypassed that validation while the child still reported green
resolution_type: workflow_improvement
root_cause: missing_workflow_step
severity: medium
---

# Shape validation inside a skippable CI step is itself skippable

## Problem

While splitting `test-webplat-mutations` into rows arms, the matrix-shape validation was first placed in the same step that executes the expensive mutation battery. That looked fail-closed for normal runs, but the #12717 markdown-only applicability skip deliberately bypasses every expensive step. On such a PR, a malformed matrix shape could therefore avoid validation and still produce present green skipped children. Static guards reduce the likelihood of that regression, but runtime validation should not depend on the step whose execution is conditional.

## Solution

Move cheap matrix-shape validation into its own unconditional step before the applicability classifier: approval entries must carry rows, unsplit batteries must not, and invalid shape exits before either execution or skip recording. Keep the invocation-step validation as defense in depth. The valid markdown-only path still skips green; only malformed topology fails.

## Key Insight

A conditional skip changes the reachability of every control placed after it. When adding fail-closed validation to a skippable CI leg, first decide whether the property must hold even when the expensive work is legitimately skipped. If yes, the validation belongs in an unconditional cheap step, not inside the work step.

## Prevention

For every new skip gate, enumerate the controls downstream and classify them as either part of the expensive work (skippable) or part of the leg's structural contract (unconditional). Review the classification whenever the matrix topology changes.
