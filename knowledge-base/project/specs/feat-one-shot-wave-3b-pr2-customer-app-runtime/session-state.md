# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-wave-3b-pr2-customer-app-runtime/knowledge-base/project/plans/2026-12-17-feat-wave-3b-pr2-customer-app-runtime-split-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-wave-3b-pr2-customer-app-runtime-20261217T134748Z

### Errors
- D1: live bind-route identity gap (email-only callers) — CTO ruled separate hotfix PR off main merged first + draft private advisory.
- Wireframe .pen committed under specs/.../design/; work Phase 0 moves it to knowledge-base/product/design/.
- Suspended-installation lookup semantics undocumented; both readings fail closed.
- Context7 quota error; docs fetched directly.

### Decisions
- D2 session gate at agent-runner entry, cc-dispatcher before warm/cold branch, agent-on-spawn-requested before messages.create.
- Mint gate before tokenCache read; binding lookup on customer JWT; 403/other -> unknown (refused, never cached).
- D4 webhook hardening (shared verifyWebhookSignature, byte-counted cap, equal-secret 500, Sentry fingerprint).
- D3 offboarding: within 10 min per process or at redeploy.
- Census/sentinel fixes; CSRF exempt list; six-slice commit order.

### Components Invoked
- soleur:plan, soleur:deepen-plan, security-sentinel, learnings-researcher, framework-docs-researcher, soleur:engineering:cto (D1-D4)
run_health_dir: .soleur/runs/feat-one-shot-wave-3b-pr2-customer-app-runtime-20261217T134748Z
cto_spawns=1

## Operator Constraints

- constraint: Keep public text neutral; historical binding counts and identifiers stay private.
- constraint: Do not widen DOGFOOD_ACCOUNT_IDS.
- constraint: Operator holds F1b and G2a block PR-ready.
