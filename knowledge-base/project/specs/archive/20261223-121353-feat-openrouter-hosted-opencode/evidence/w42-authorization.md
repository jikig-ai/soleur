---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
package: W42
status: stage2-prc-unit-and-route-verified
created: 2026-12-22
updated: 2026-12-22
---

# W42 Customer Authorization, Boundary Matrix & Withdrawal Evidence

> **Scope:** Stage-2 PR C synthetic/unit/route verification of W42 (`server/customer-authorization.ts`, `migrations/209_opencode_customer_authorization.sql`, and dynamic routes under `app/api/services/candidates/**` & `app/api/services/grants/[grantId]/withdraw`). Flag-off by default; zero real credentials or customer data.

## 1. Two-Scope Model & ARCH-03 / ARCH-04 Enforcement

- **Scopes permitted in v1:** `credential_validation` and `inference` only (`customer_authorization_grants` CHECK constraint).
- **Excluded scope (`credential_lifecycle`):** Credential-bearing provider admin operations and automated server-side rollback return closed error code `credential_lifecycle_required` (`opencode-credential-lifecycle.ts` › `requestAutomatedRollback()`, `opencode-broker-contract.ts` closed union).
- **Pre-body assertion (`ARCH-03` / `TS M2`):** `app/api/services/candidates/[credentialId]/route.ts` authenticates the caller, awaits Next.js 16 `context.params`, and asserts `credential_validation` via `assertCustomerAuthorization` **before** calling `request.json()`. Proven by `test/api-services-candidates.test.ts` (`bodyRead === false` on 403 refusal).
- **Distinct inference instruction (`ARCH-03`):** `app/api/services/candidates/[credentialId]/inference-authorization/route.ts` rejects client-supplied `termsVersion`/`termsDigestSha256`, derives server terms digest, checks fresh membership, and commits a WORM `INFERENCE_INSTRUCTION` receipt via `record_customer_inference_instruction`.
- **Safe-lifecycle withdrawal (`Security MECH-1`):** `app/api/services/grants/[grantId]/withdraw/route.ts` stays reachable with rollout flags OFF, returns `Cache-Control: no-store`, and irreversibly sets `withdrawn_at` (guarded by `guard_customer_authorization_grant_monotonic` trigger in migration `209`).

## 2. Seven Executable Content Boundaries (`DS-01` / `F18`)

All 7 boundaries (`content_read`, `content_dispatch`, `prompt_construction`, `tool_execution`, `persistence`, `telemetry`, `content_transmission`) are enumerated in `OPENCODE_CONTENT_BOUNDARIES` and enforced by `assertCustomerAuthorization` together with uncached `readFreshWorkspaceMembershipRole`:
- Membership lookup failure or revoked membership returns `MEMBERSHIP_UNKNOWN` and mirrors to Sentry before effect.
- Withdrawn (`grant_withdrawn`), expired (`grant_expired`), wrong-scope (`grant_scope_mismatch`), wrong-tuple (`grant_tuple_mismatch`), changed-terms (`terms_changed`), and unauthorized-boundary (`boundary_not_authorized`) cases are all verified in `apps/web-platform/test/customer-authorization.test.ts`.
