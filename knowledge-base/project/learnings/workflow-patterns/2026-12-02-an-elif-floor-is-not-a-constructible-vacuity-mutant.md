---
title: An elif assertion floor is not a constructible vacuity mutant
date: 2026-12-02
category: workflow-patterns
tags: [testing, mutation-testing, assertion-floors, shell]
module: CI
component: development_workflow
problem_type: workflow_issue
symptoms:
  - guard-vacuity-floor reported a promoted mutation battery as floor-does-not-fire
  - the same file also joined the mutant-construction-failure population
resolution_type: workflow_improvement
root_cause: invalid_shell_fragment
severity: medium
---

# An elif assertion floor is not a constructible vacuity mutant

## Problem

While splitting the approval mutation battery into rows arms, the full-run assertion floor became an `elif` branch of the rows-mode accounting conditional. The floor was still correct at runtime, but `scripts/guard-vacuity-floor.test.sh` constructs mutants by slicing a floor-shaped conditional into a standalone shell fragment. A fragment that begins with `elif` has no matching `if`, so the mutant cannot parse. The promoted-file pin then reported `floor-does-not-fire`, even though the production floor still fired.

## Solution

Keep mutation-testable assertion floors as standalone `if` statements, with their literal threshold binding directly above them in the sliced fragment. For a rows/full-mode split, put the unflagged floor inside the `else` branch as its own nested `if` rather than using `elif`.

## Key Insight

Anti-vacuity floors are not only runtime code; they are mutation-harness inputs. Their surface syntax must remain independently sliceable. A refactor that preserves runtime behavior can still invalidate the proof that the floor survives neutered assertion machinery.

## Prevention

When editing a floor-bearing test, preserve both invariants: the bound is a simple assignment directly above the conditional, and the conditional starts with `if`, not `elif`. Run `scripts/guard-vacuity-floor.test.sh` after restructuring branches around a promoted floor.
