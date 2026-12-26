# Session State

run_health_dir: .soleur/runs/feat-one-shot-14436-iron-proxy-repin-20261226T205114Z

## Operator Constraints

- constraint: The broker flag stays off everywhere.
- constraint: Ask before any production write other than the merge itself, the mirror run is one.
- constraint: Use Ref, not Closes, for 11637 and 13946. Keep 14436 open.
- constraint: Route the scheduled-egress-injector-watch alert only after one scheduled check-in reads ok, as a later, separate PR.
- constraint: The host has 16 cores and is shared.
- ci-is-the-gate: CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run.

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-26-fix-egress-injector-watcher-advisory-rule-plan.md
- Status: complete (plan and deepen-plan, 2026-12-26)
- Errors: none
- Decisions:
  - The CTO agent ruled three open details: how a scan row is placed, what unknown severity means, and which split
    fields to print. See `decision-challenges.md`.
  - The scan report must be exactly one JSON document. A prototype let a fixable critical pass in a broken first one.
  - The pin does not move and the watcher still fails after this PR.
- Review fan-out: sized to a three-file change, not every available agent.
