---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
package: W44
status: stage2-prc-static-and-unit-verified
created: 2026-12-22
updated: 2026-12-23
---

# W44 Migration & Expand/Contract Rollout Matrix (`207`–`211`)

> **Scope & Truthfulness:** This matrix records the topological ordering, expand/contract invariants, static/unit verification, and dark-at-merge posture for migrations `207`–`211` (CTO T44/T45/T47a). **Migrations `207`–`211` apply live via `.github/workflows/web-platform-release.yml` at merge with 0 rows and all flags OFF** (`FLAG_OPENCODE_OPENROUTER_BYOK` unset / `0`, `FLAG_OPENCODE_ENGINE` unset / `0`); zero live OpenRouter traffic, zero customer UI exposure, and zero production rows exist at merge.

## 1. Topological Ordering & Preconditions (CTO T47a)

| Ordinal | Forward Migration | Down Migration | Verify Sentinel | Topological Role | Preconditions (`to_regclass`) |
|---|---|---|---|---|---|
| `207` | `207_opencode_credential_lifecycle.sql` | `207_opencode_credential_lifecycle.down.sql` | `verify/207_opencode_credential_lifecycle.sql` | Leaf (`api_key_versions`, `api_key_leases`, `api_key_lifecycle_events`; zero `public.api_keys` edit per T44) | `organizations`, `workspaces`, `users`, `workspace_members` |
| `208` | `208_opencode_residency_policy.sql` | `208_opencode_residency_policy.down.sql` | `verify/208_opencode_residency_policy.sql` | Leaf (`opencode_residency_policies`, `opencode_residency_events`; default `eu_eligible = false`) | `organizations`, `workspaces`, `users` |
| `209` | `209_opencode_customer_authorization.sql` | `209_opencode_customer_authorization.down.sql` | `verify/209_opencode_customer_authorization.sql` | Depends on `207` + `208` (`customer_authorization_grants`, WORM `events`, WORM `receipts`) | `organizations`, `workspaces`, `users`, `api_key_versions`, `opencode_residency_policies` |
| `210` | `210_opencode_binding_provenance.sql` | `210_opencode_binding_provenance.down.sql` | `verify/210_opencode_binding_provenance.sql` | Depends on `138`, `141`, `208`, `209` (nullable `agent_engine_runs.binding`, `bind_agent_engine_run_v2` preserving mig 141 `soleur.engine_binding_rpc` guard + old RPC; `agent_engine_events` projection columns + `append_agent_engine_event_v2` preserving old RPC) | `agent_engine_runs`, `agent_engine_events`, `conversations`, `opencode_residency_policies`, `customer_authorization_grants` |
| `211` | `211_opencode_request_cap_ledger.sql` | `211_opencode_request_cap_ledger.down.sql` | `verify/211_opencode_request_cap_ledger.sql` | Depends on `207`, `209`, `210` (`opencode_budget_policies` default `0`, `opencode_cap_reservations`, WORM `opencode_cap_events`, sole financial WORM `opencode_usage_events`) | `organizations`, `workspaces`, `users`, `api_key_versions`, `customer_authorization_grants`, `agent_engine_runs` |

## 2. Expand/Contract & Rollback Compatibility Matrix

| Scenario | Expected Posture | Enforced By |
|---|---|---|
| **Old app + new schema (expand phase)** | Legacy `bind_agent_engine_run`, `append_agent_engine_event`, and `public.api_keys` (16-provider CHECK) remain completely untouched and callable. | `207` (no `api_keys` touch), `210` (coexisting `_v2` RPCs + nullable additive columns). |
| **New app + new schema (flag-off default)** | `FLAG_OPENCODE_OPENROUTER_BYOK` off denies candidate mint, validation, and inference authorization before live broker execution; owner `safe_lifecycle` (`DELETE /api/services`, `POST /api/services/grants/[grantId]/withdraw`, `revokeOrDeleteLocal`) stays reachable. | `app/api/services/route.ts`, `app/api/services/candidates/**/route.ts`, `app/api/services/grants/[grantId]/withdraw/route.ts`. |
| **Flag-off & destructive rollback** | Primary rollback is setting `FLAG_OPENCODE_OPENROUTER_BYOK=0` (leaving `207`–`211` schema intact). If a clean-slate schema teardown is required while all tables are empty, run `.down.sql` strictly in **reverse topological order (`211 → 210 → 209 → 208 → 207`) AFTER reverting `server/account-delete.ts` step `3.9997`**, while **keeping `migrations/207..211.sql` on disk** (so release migration ordering stays monotonic). Destructive `.down.sql` scripts refuse under `ACCESS EXCLUSIVE` lock whenever ANY history, version, grant, reservation, or usage row exists. | `207..211.down.sql` two-phase unlocked+locked refusal guards + `SET LOCAL lock_timeout = '5s'`. |
| **Art. 17 account erasure (`account-delete.ts`)** | Reverse topological order (`211` -> `209` -> `208` -> `207`) anonymises user identities under GUC-gated WORM carve-out `(to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id')`, revokes active leases/grants, NULLs ciphertext, and preserves immutable ARCH-06 tombstones. | `server/account-delete.ts` step 3.9997 + `anonymise_opencode_*` RPCs. |
| **ADR-303 / ADR-112 / AC8 / AC9** | Zero `anon` table/RPC grants; zero `authenticated` table grants; **0 `authenticated`-callable RPCs** — all RPCs in `207`–`211` are `service_role`-only (`bind_agent_engine_run_v2` and `append_agent_engine_event_v2` are excluded from `test/rls-fuzz/rpc-cases.ts` as `service_role`-only, with `authenticated`/`anon` denial verified by `supabase/verify/210_opencode_binding_provenance.sql` and `test/supabase-migrations/210-opencode-binding-provenance.test.ts`); `api_key_versions` ciphertext columns (`encrypted_key`, `iv`, `auth_tag`) are never selectable via PostgREST (`service_role` holds column-level SELECT on 20 non-ciphertext DSAR columns only); all 16 new tables/sequences are registered in `test/rls-fuzz/table-grants.ts`. | `lint-migration-api-grants.mjs` (0 violations), `test/migration-rpc-grants.test.ts`, `test/supabase-migrations/verify-sql-string-literals.test.ts`, `test/supabase-migrations/207..211-*.test.ts`. |
