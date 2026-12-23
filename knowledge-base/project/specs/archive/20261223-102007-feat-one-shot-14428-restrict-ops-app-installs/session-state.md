# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14428-restrict-ops-app-installs/knowledge-base/project/plans/2026-12-23-fix-restrict-ops-app-direct-installs-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14428-restrict-ops-app-installs-20261223T074525Z

### Errors
None

### Decisions
- Live visibility and OAuth coupling verified read-only: soleur-ai is currently public, has external installations alongside jikig-ai (145963795), and still backs external user GitHub OAuth.
- CTO T1: Decouple user GitHub OAuth onto soleur-customer (public: true, Iv23lifGzTlhd7BKUF8c), moving 3 canonical callback URLs to github-app-customer-manifest.json, updating cron-oauth-probe.ts, and adding --github-oauth-only to configure-auth.sh.
- CTO T2: Add fail-closed server/github/ops-bindings.ts (OPS_ALLOWED_ACCOUNT_IDS = [145963795], disjoint from DOGFOOD_ACCOUNT_IDS) enforced across all ops mint chokepoints and discovery/ownership/reachability helpers.
- CTO T3 and T4: Add always-on unsuppressible ops_slug_mismatch, neutral ops_external_installation, and unauthenticated GET /apps/soleur-ai visibility checks to probeDriftGuard; move OAUTH_PROBE_GITHUB_CLIENT_ID to probeCustomerDriftGuard; ship dedicated scripts/restrict-ops-github-app.sh.
- CTO T5, CPO, and CLO sign-offs complete: ADR-350 amendment, model.c4 + model.likec4.json regeneration, runbooks updated; docs/legal/*, knowledge-base/legal/*, and P-4 remain untouched.

### Components Invoked
- soleur:plan
- soleur:deepen-plan
- soleur:typescript-node
- soleur:nextjs-react
- soleur:gdpr-gate
- soleur:engineering:cto
- soleur:product:cpo
- soleur:legal:clo
- Playwright MCP

## Operator Constraints

- constraint: Keep public PRs, issues, and committed files neutral, never writing historical binding counts, private binding identifiers, or non-public repo names into public text.
- constraint: Do not widen DOGFOOD_ACCOUNT_IDS.
- constraint: Do not weaken the customer App binding or introduce a cross-App credential fallback.
- constraint: Leave docs/legal, knowledge-base/legal, and P-4 untouched.

## Work Phase
- Status: complete
- Implemented all 5 phases: runtime ops installation allowlist guard (`server/github/ops-bindings.ts`, `installation-errors.ts`, `github-app.ts`, `reachable-installations.ts`, `app-client.ts`, `probe-octokit.ts`, `reproduce-gh-403.ts`), unsuppressible ops drift checks and customer OAuth client-ID drift decoupling (`cron-github-app-drift-guard.ts`), OAuth manifest + probe copy + `configure-auth.sh --github-oauth-only`, dedicated Tier-B `scripts/restrict-ops-github-app.sh` + 19-check hermetic `scripts/restrict-ops-github-app.test.sh` registered in all 4 test manifests, and ADR-350 amendment + C4 model regeneration + runbooks.
- Verification: 18/18 Phase 1 Vitest suites (322/322), 7/7 Phase 2+3 Vitest suites, 3/3 C4 Vitest suites (37/37), `npm run typecheck`, `npm run lint`, `scripts/restrict-ops-github-app.test.sh` (19/19), `fixture-relative-assert.test.sh` (63/63), `fixture-dir-operand-assert.test.sh` (71/71), `guard-vacuity-floor.test.sh` (32/32), `lint-orphan-test-suites.sh` (989 covered, 0 orphaned), `scripts-shard-totality.test.sh` (63/63), `c4-count-parity.test.sh` (13/13), `lint-shell-trace-credential-refusal.py` (0 violations), `lint-shell-capture-exit.py` (0 new findings), `shellcheck -x` (0 warnings), `lint-infra-no-human-steps.py --changed --base origin/main` (0 findings), `markdownlint-cli2` (0 issues), `soleur:gdpr-gate` (0 Critical, 0 Important), and boundary diff (0 lines).
