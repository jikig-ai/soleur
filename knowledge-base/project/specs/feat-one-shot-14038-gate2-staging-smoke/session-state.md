# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14038-gate2-staging-smoke/knowledge-base/project/plans/2026-12-15-feat-adr-344-gate2-staging-dispatch-smoke-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14038-gate2-staging-smoke-20261215T130726Z

### Errors
None

### Decisions
- CTO T1: Dedicated stateless staging dispatch sink Worker (`soleur-factory-dispatch-sink-staging` in `apps/factory-orchestrator/infra/dispatch-sink.tf`) behind `cloudflare_workers_custom_domain` (`dispatch-staging.soleur.ai`, `zone_id = 951ce525552201ec6c696b24251abed7`), `workers.dev` disabled (`enabled = false, previews_enabled = false`), `depends_on` Access app/policy, least-privilege 3 bindings only.
- CTO T2: Fail-closed request validation sequence (`DISPATCH_ORIGIN`, `POST /v1/dispatch`, `Cf-Access-Jwt-Assertion` `aud`/`exp`, streaming 64 KiB `readCapped`, 9-field directional `worker-to-runner` HMAC-SHA256 with module-scoped `BoundedNonceStore(10_000)`, `assertMinimalOrchestratorPayload`, header/body parity -> HTTP 202 `cache-control: no-store`).
- CTO T3: Encryption posture ledger `connections[]` (`classical-exception`, `#14038`, `expires_on: 2027-03-06`) + `soleur_endpoints[]` (`not-yet-deployed`) + `scripts/lib/test-affected-paths.sh` `PQC-PARITY` wiring; fail closed on any `403/10000` during live apply.
- R2 lifecycle rule order fixed in `storage.tf` (`stage-manifests-90d` before `structured-evidence-90d`) and locked via `M16` in `main.test.sh`.
- CPO sign-off (`APPROVED WITH CONDITIONS CPO-1..CPO-6`, Product/UX tier `NONE`) and GDPR advisory PASS; live apply, smoke, and receipts remain gated on explicit per-command go-ahead (`hr-menu-option-ack-not-prod-write-auth`).

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`
- `soleur:engineering:cto`
- `soleur:product:cpo`
- `soleur:gdpr-gate` (advisory)

## Operator Constraints

- constraint: Do not touch apps/web-platform/infra/tunnel.tf, docs/legal, Soleur Keyward, or retiring legacy account; L1a remains pre-Gate-3 on 14053.
