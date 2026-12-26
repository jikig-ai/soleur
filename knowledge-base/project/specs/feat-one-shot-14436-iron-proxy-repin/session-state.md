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

## Run notes

- The re-pin is held by CTO ruling 2026-12-26; this PR changes the watcher only. cto_spawns=2

## Work phase results (2026-12-26)

- Red run with only the page parameter added: 41 assertions failed, each on the behaviour it names, all of them new.
- Green run: 176 assertions, 0 failed. `MIN_TESTS` is 176.
- Mutations: every Guard 1, 2 and 3 row, each with its variants, 38 in all, run in scratch copies. The unmutated control
  was green, every edit landed, and every named case failed. Guard 3 row 7 printed `status=split_sum_mismatch`.
- Replay of the live advisory list and the saved scan: 0 open of 2 published; 2 critical, 55 high, 23 medium, 2 low,
  1 unknown; 58 gating, 15 in the binary and 43 in the base packages; `status=fail`.
- Identifier check: 0 of the 16 package names in the saved scan, and no real id, appear in the added lines.
