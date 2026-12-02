---
title: fail-closed orchestration needs distinct evidence ownership states
date: 2026-12-02
category: bug-fixes
tags: [feature-orchestrator, fail-closed, evidence, pagination, crash-recovery, exactly-once]
module: plugins/soleur/skills/feature-orchestrator
pr_reference: '#13105'
problem_type: state_machine_contract
severity: P2
---

# Fail-closed orchestration needs distinct evidence ownership states

## Problem

The feature orchestrator's evidence model treated unlike kinds of uncertainty as if they were interchangeable:

1. Negative `production_health` or `live_verification` child testimony could contribute to immutable terminal failure even though those fields were documented as informational. A child assertion, without independently corroborated state evidence, could permanently close a node as failed.
2. Paginated workflow-run and check-run evidence was count-closed but not identity-closed. Page drift could duplicate one row and omit another while still satisfying `total_count`, allowing a failing row to be hidden behind a duplicated row.
3. Ambiguous issue creation was first reported as a generic internal error and had no explicit operator clearance path. A crash mid-batch also could not distinguish nodes that had been attempted from nodes never reached, making exactly-once recovery depend on memory rather than durable per-attempt progress.

## Root Cause

The state machine had only coarse terminal classes for evidence that differed in ownership and epistemic strength. Testimony, independently corroborated negative state, ambiguous write outcomes, and unattempted batch members were collapsed into the same failure channels. Count-based pagination validation likewise answered the wrong question: it proved how many rows were seen, not which rows were seen.

## Solution

The implementation now separates the classes explicitly:

- Negative `ci_on_main` evidence remains authoritative `negative-state` when independently corroborated.
- Negative `production_health` or `live_verification` testimony becomes `uncorroborated-negative-testimony`: it blocks success and leaves the node fail-closed as unaccounted, but cannot immutable-terminalize failure by itself.
- Paginated evidence rows must be objects with positive safe-integer unique ids. Duplicate ids, malformed rows, or pagination drift inconsistent with `total_count` fail closed with the detailed cause preserved.
- The first uncertain issue-write failure emits the closed machine class `ambiguous-issue-creation` immediately and records which batch nodes were not attempted.
- Batch crash recovery persists per-attempt progress. Missing or malformed progress fails closed rather than guessing.
- `clear-issue-creation-uncertainty --yes` is an explicit operator path, not an automatic retry. It requires a fresh exact-key search plus live-author absence proof; exact-key adoption can clear automatically, while correlated-but-non-exact issues or ownership collisions keep creation blocked.

Regression coverage now includes nonterminalizing testimony, hidden failing rows behind duplicate/drifted pagination, first-failure classification, absence-proof clearance, exactly-once recovery, and partial-batch crash semantics.

## Key Insight

Fail-closed is not a single terminal outcome. It is a requirement to preserve *why the system does not know*. When evidence ownership is ambiguous, the correct terminal state is often blocked/unaccounted rather than failed, and the correct recovery primitive is durable proof of absence rather than retry. For collections, count agreement is weaker than identity agreement: verify the population, not just its cardinality.

## Session Errors

1. Focused Devin review-subagent spawns failed with `Permission denied: no API providers are available`, so targeted evidence had to disclose the missing independent panel instead of claiming full coverage.
   **Prevention:** probe review execution capability before relying on harness subagents in a Devin-hosted session, and use an explicitly disclosed local CLI panel as the fallback rather than silently degrading evidence.
2. `claude agents` failed when its output was piped because the command requires an interactive terminal unless `--json` is used.
   **Prevention:** use `claude agents --json` for machine-readable inspection.
3. The first full-review panel was launched before the required compound artifact had been committed; it had to be stopped and relaunched so the reviewed head would include every foreseeable ship artifact.
   **Prevention:** run the ship learning probe before panel launch and batch all expected documentation commits before spawning reviewers.
4. Process cleanup using broad process-pattern matching pipelines was blocked by the self-match guard.
   **Prevention:** use captured PIDs or the repository's ownership-aware process helpers instead of matching command text.
5. The PR was behind main when ship began and required a merge-sync before review.
   **Prevention:** fetch and evaluate `mergeStateStatus` before assembling review evidence or spawning a panel.

## Recurring-vs-One-Off Triage

| item | recurring? | disposition |
|---|---:|---|
| Harness subagent provider unavailable | recurring in Devin-hosted sessions | documented here; no repo-inline fix in this PR |
| Interactive-only `claude agents` invocation | one-off | use `--json` |
| Compound after panel launch | recurring workflow risk | covered by ship ordering; no new rule needed |
| Self-matching process cleanup | recurring but already guarded | follow the hook's ownership-aware pattern |
| PR behind main at ship start | recurring workflow condition | ship already prescribes stop-and-sync |

## Cross-references

- PR #13105 — implementation and regression coverage.
- Tracking issue #13312.
- `plugins/soleur/skills/feature-orchestrator/references/graph-schema.md` — evidence-state contract.
