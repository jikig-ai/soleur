# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-14-feat-opencode-cloud-sandbox-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-cloud-harness-sandbox-eligibility-20261214T145443Z

### Errors
- Brief-vs-codebase contradiction corrected in plan: runner Dockerfile installs no Codex binary either (Stage 3 = Claude Code + LikeC4 only); OpenCode binary pin follows the Claude pin pattern.
- Plan-skill fan-outs run sequentially inline (depth-1), disclosed as Reviewed-Coverage: sequential-fallback. No product code edited by planner; only plan, tasks.md, decision-challenges.md written (untracked at return).

### Decisions
- OpenCode as third EngineAdapter factory behind default-OFF opencode-engine flag; route-config chokepoint is the single eligibility/residency/subscription-denial gate; default-deny on UNVERIFIED register cells.
- No-subscription by construction: no hosted-Zen/subscription route exists; denial set derived empirically by Phase 1 clean-HOME probe (opencode-go observed live) and pinned by enumeration test.
- Any-model freedom via pass-through provider/model#variant into opencode run -m; per-tenant BYOK or per-tenant Soleur-owned keys, proxy-first injection, no key file under tenant-readable roots.
- Honest sequencing: adapter/launcher/config/tests/Dockerfile land now behind gate with synthetic-only qualification; customer-data enablement per route requires CONFIRMED cell + gauntlet + ADR-030 addendum + #9773 Stage 1 or measured equivalent (DC-3 pending - assumed).
- Spec Non-Goal superseded for OpenCode only via explicit Phase 0 spec amendment; PR split recommended at synthetic-only qualification boundary.

### Components Invoked
- plan skill (inline sequential)
- deepen-plan skill (inline sequential)
- No subagents spawned (depth-1 constraint)

## Operator Constraints

- constraint: should not depend on OpenCode subscriptions and should enable us to run any models freely
- constraint: as part of 14165, allow opencode to run as one of the harnesses in our Cloud Sandboxes

cto_spawns=1 (one batched engineering/cto spawn ruled DC-2..DC-8, all assumed defaults confirmed)

## QA Phase
- Result: PASS (scenario suites at HEAD 444feeb846: 10 files / 110 tests, rc=0, lead-run)
- Automated browser QA: skipped per qa Step 1 — plan Test Scenarios are Given/When/Then prose with no Browser:/API verify: steps; covered by unit suites + manual cross-check here.
- Step 2.6 structural-UI gate: not triggered (no app/(dashboard)/**, components/dashboard/**, or layout.tsx in diff).
- Scenario 5 (real-sandbox decoy gauntlet): NOT RUN — recorded residual (#9773-blocked, synthetic-only qualification); CI-form gauntlet green with positive controls.
- Lead affected-gate: budget-deferred (rc=6, runner OOM-killed after completed suites all rc=0); CI is the authoritative gate at ship.
- Verification pass: 0 P1 / 2 P2 / 6 P3; P2s dispositioned (census next-shapes → #14187 filed; ADR/C4 honesty → lead docs fix 444feeb846).
