---
title: "Stage-3 Dark Prep Brainstorm: Verify REVOKE-ALL Read-Back Grants and Policy-to-Wireframe Drift Before Locking Scope"
date: 2026-12-24
category: workflow-patterns
tags: [opencode, openrouter, brainstorm, postgres, rls, wireframes, stage-3]
issue: 14404
pr: 14629
---

# Stage-3 Dark Prep Brainstorm: Verify REVOKE-ALL Read-Back Grants and Policy-to-Wireframe Drift Before Locking Scope

## Problem

During the `§Stage-2.5b` dark-prep brainstorm for `#14404` (`W31`, `W38`, `W39`, `W40`), two subtle cross-stage premises surfaced that would have broken planning if accepted unverified:

1. **Assumed zero-migration read-back on `REVOKE ALL` tables:** Initial engineering advisory proposed building `W38` offboarding and `W31` status read-back purely in the application layer without a new database migration. Repo research verified that migrations `208_opencode_residency_policy.sql`, `209_opencode_customer_authorization.sql`, `211_opencode_request_cap_ledger.sql`, and `207_opencode_credential_lifecycle.sql` (`api_key_leases` / `api_key_lifecycle_events`) execute `REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role` with zero read RPCs, and both `readActivePolicy` and `readGrant` still return stub `{ data: null, error: null }`.
2. **Committed Gate 4 `.pen` wireframe copy drift & API internal-stage leak:** `openrouter-connection-and-managed-onboarding-delta-v2.pen` (`2026-12-21`) predated the `2026-12-22` T48 model swap (`mistralai/mistral-5-flash` → GA MIT `openrouter/deepseek/deepseek-v4.1-flash` on `google-vertex/global` Verified ZDR) and `2026-12-23` Stage-2.5a (`w17-outbox-v2` `512 MiB` + verified `OD-12` 7d Supabase / 0 Hetzner backups). Separately, `apps/web-platform/app/api/services/candidates/[credentialId]/route.ts` returned `"Broker validation execution requires PR D provider qualification enablement"` (`broker_validation_not_armed`), leaking an internal stage label to customer-reachable UI.

## Solution

Reconciled leader advisories against live repo research and obtained binding CTO rulings before finalizing the spec:

1. **Additive dark-at-merge migration `212_opencode_offboarding_state.sql`:** Persist `W38` offboarding state, 300-second customer-revocation checkpoints, and CLO legal-hold pauses (`GDPR Art. 17(3)(e)`), add `service_role`-only `STABLE` `SECURITY DEFINER` read-back RPCs across `207`–`212` (zero ciphertext, zero WAL writes on GET), and wire reverse-topological `account-delete.ts` (`212 -> 211 -> 209 -> 208 -> 207`).
2. **Single server-owned copy/policy projection contract + `.pen` reuse:** Derive all `W31` model, outbox-cap, and backup-window copy from server constants (`opencode-route-config.ts`, `opencode-telemetry-outbox.ts`), scrub `"PR D"` from `broker_validation_not_armed`, enforce a deterministic JSX literal-ban test, and reuse committed `delta-v2.pen` with documented text errata until one post-`2027-01-10` sync + live WCAG 2.2 AA QA pass.
3. **Asymmetric dark vs `safe_lifecycle` API boundary:** Keep create/configure/policy-write routes flag-gated (`403 provider_rollout_hidden`) while keeping consolidated `GET /api/services/opencode/status` and local teardown (`POST .../revoke`, `POST /api/services/opencode/offboard`) flag-independent with a zero-row dark-at-merge guard.

## Prevention

- Whenever a follow-on stage proposes reading prior-stage Postgres tables without a migration, grep those migrations for `REVOKE ALL` and verify concrete `SELECT` grants or read-back RPCs before locking the architecture.
- Whenever a committed `.pen` wireframe predates subsequent backend/policy PRs, check its copy against current server policy constants and route runtime UI copy through a single server-owned projection contract rather than duplicating literals in JSX.

## Session Errors

1. **Root checkout lagged `origin/main` at detached HEAD `3c687a1945` (`read_file` returned missing for Stage-2.5a references)** — Recovery: ran `git fetch origin main`, read both Stage-2.5a references via `git show origin/main:<path>`, and branched the feature worktree from `origin/main` (`5b10ef14aa`). — **Prevention:** In detached/bare-root checkouts, read canonical references from `origin/main:<path>` or inside a freshly created worktree before concluding files are absent.
2. **`git rev-parse --short main` exited non-zero (`fatal: Needed a single revision`) because no local `main` branch existed** — Recovery: relied on `origin/main` directly via `worktree-manager.sh feature`. — **Prevention:** Probe `origin/main` rather than assuming a local `main` branch ref exists in detached root checkouts.
3. **Initial CTO advisory assumed zero-migration `W38` read-back before `REVOKE ALL` grant verification** — Recovery: reconciled parallel Repo Research against the CTO advisory and spawned the CTO binding Rule interface (`Item 1`), locking additive migration `212` and `STABLE` read-back RPCs before writing `spec.md`. — **Prevention:** Always reconcile fast-returning domain-leader advisories against direct migration/code grep before locking brainstorm architecture decisions.
