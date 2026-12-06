# Decision Challenges — Promote `run_kb_semantic_canary_probe` to Deploy-Blocking Gate

Branch: `feat-one-shot-promote-kb-semantic-canary-probe`
Date: `2026-12-06`
Plan: `knowledge-base/project/plans/2026-12-06-feat-promote-kb-semantic-canary-probe-plan.md`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T2 Promote `run_kb_semantic_canary_probe` in `apps/web-platform/infra/ci-deploy.sh` from non-blocking to deploy-blocking | technical | Ruled by CTO agent, 2026-12-06: promote `run_kb_semantic_canary_probe` to deploy-blocking (`CANARY_HEALTHY=false`, `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"`) in a dedicated follow-up PR AFTER `#13455` passes, keeping `pre_rc != 0` (`verdict=probe_absent`) and `#4941` infra exit codes (`124/125/126/127/137/143` as `verdict=infra_error`) non-blocking and placing the gate after `inngest_link_canary_check` and before `run_sdk_bash_smoke \|\| true` - `ci-deploy.sh:3504-3528` logs only to journald with zero Better Stack alert rules in `betterstack-logs-alerts.tf:1-2687`, while the probe checks deterministic zero-network Docker build invariants (`<15 MiB` RSS). Dissent: couples deploy promotion to a fail-closed feature's baked-image invariants before `role-prd` flips, acceptable only because those invariants are already Docker build-time invariants. |
| S1 Empty-string mock expansion style in `ci-deploy-test-01-bootstrap-and-mocks.sh` (`${MOCK_KB_SEMANTIC_PROBE_OUT-$_kb_probe_default}` vs `+x` branch) | taste | Recommended default: `${MOCK_KB_SEMANTIC_PROBE_OUT-$_kb_probe_default}` (1-character fix matching lines `:838` and `:1388` of the same file) |
| S2 Heading level for Layer 6 in `knowledge-base/engineering/operations/runbooks/canary-probe-set.md` (`### Registered: the KB semantic canary probe (Layer 6, #13311, ADR-337)` under `## Adding a new probe` vs new top-level `##`) | taste | Recommended default: `### Registered: the KB semantic canary probe (Layer 6, #13311, ADR-337)` matching Layers 4 and 5 |
