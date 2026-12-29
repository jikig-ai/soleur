---
title: Stage-2 PR C review & CI lessons — SECURITY DEFINER RPC auth, identity sequence revokes, Dockerignore build scripts, and tmpfs benchmark traps
date: 2026-12-23
category: security-issues
tags:
  - opencode
  - postgres
  - rls-fuzz
  - security-definer
  - dockerignore
  - capacity-benchmark
  - observability
related_issues:
  - 14404
related_prs:
  - 14403
---

# Stage-2 PR C Review & CI Lessons (OpenRouter Hosted OpenCode)

## Context

During the 4-seat independent code review (`Security Sentinel`, `Data Integrity Guardian`, `TypeScript Architecture`, `Test & Observability`) and initial CI pass on Stage-2 PR C (`fb04a79075`), six recurring classes of failure surfaced across SQL migrations, API routes, Docker builds, CI ratchets, and capacity benchmarking.

## Root Causes & Fixes

1. **`SECURITY DEFINER` RPCs granted to `authenticated` with conditional `auth.uid()` checks allow direct PostgREST IDOR:**
   - **Cause:** Migration `209` granted `EXECUTE` to `authenticated` on `withdraw_customer_authorization_grant` and guarded `is_workspace_member` only when `auth.uid() IS NOT NULL`. Any authenticated PostgREST caller could withdraw another tenant's grant or forge parameters.
   - **Fix:** Restrict all 4 migration-209 RPCs exclusively to `service_role`, enforce unconditional `is_workspace_member(..., p_actor_user_id)` + grant-owner/workspace-owner checks, verify `workspaces.organization_id` and cross-table tenant FKs inside SQL, and compute hash-chained `event_sha256` inside Postgres (`encode(sha256(convert_to(...)), 'hex')`).

2. **`GENERATED ALWAYS AS IDENTITY` sequences require explicit `REVOKE ALL ON SEQUENCE` and `table-grants.ts` classification:**
   - **Cause:** `REVOKE ALL ON TABLE` does not revoke default privileges on the implicit `*_id_seq` sequence created by `GENERATED ALWAYS AS IDENTITY`, and `rls-grants.integration.test.ts` checks every `public` table and sequence against `TABLE_GRANT_REGISTRY` (plus asserts `EXPOSED` entries hold at least one table OR column privilege via `columnPrivileges`).
   - **Fix:** Pair every `GENERATED ALWAYS AS IDENTITY` table in `207`/`208`/`209`/`211` with `REVOKE ALL ON SEQUENCE public.<tbl>_id_seq FROM PUBLIC, anon, authenticated, service_role;`, register every new `workspace_id` table in `test/rls-fuzz/targets.ts` (`EXCLUDED_ISOLATION`), and include `columnPrivileges` in the `EXPOSED` non-vacuity assertion.

3. **Client-supplied `organizationId` and un-gated routes create flag-off / cross-tenant bypasses:**
   - **Cause:** New `/api/admin/*` and `/api/services/candidates*` routes accepted `organizationId` from request payloads/headers and did not consistently gate on `isOpencodeOpenRouterByokEnabled(organizationId)` (while `isOpencodeOpenRouterByokEnabled` read `process.env.FLAG_OPENCODE_OPENROUTER_BYOK` directly, tripping `lint-integration-env-gates.sh`).
   - **Fix:** Derive `organizationId` server-side via `resolveWorkspaceOrganizationIdFromDb(workspaceId)`, route env lookup through `envIsOn("FLAG_OPENCODE_OPENROUTER_BYOK")` with `_fallbackSnapshots.has(snap)` fail-closed semantics, and enforce the flag gate before DB membership lookup and before `request.json()`.

4. **`.dockerignore` blocks new `Dockerfile` build scripts (`scripts/build-*.mjs`):**
   - **Cause:** `apps/web-platform/.dockerignore` ignores `scripts/` by default; adding `RUN node scripts/build-opencode-broker-bundles.mjs` without `!scripts/build-opencode-broker-bundles.mjs` broke `CI/web-platform-build`.
   - **Fix:** Add explicit allowlist entry `!scripts/build-opencode-broker-bundles.mjs` in `apps/web-platform/.dockerignore` whenever a new script is invoked inside `Dockerfile`.

5. **Benchmarking `fsync()` on `/tmp` measures `tmpfs` (RAM) instead of block storage:**
   - **Cause:** On Linux hosts where `/tmp` is mounted `tmpfs`, a host-local `fsync` benchmark targeting `/tmp` produces artificially low RAM latencies (`p99 ~ 5.9 ms`) and proves nothing about real block-device flush latency.
   - **Fix:** Require `--outbox-dir=<abs-path>` in `opencode-capacity-measure.mts`, check `stat -f -c %T` fail-closed (exit `2` on `tmpfs`/`ramfs`), measure real `ext4`/LUKS (`p99 = 11.912 ms < 60 ms`), test exact `64 MiB` overflow refusal, and make `--mode=supabase-ebs` exit `3` unconditionally until the DB driver is wired.

6. **Repo ratchets require upfront registration (`scripts/test-all.sh` and `lint-trap-tempfile-ownership.py`):**
   - **Cause:** `scripts/*.test.sh` is not auto-globbed (`lint-orphan-test-suites.sh`), and literal `"/tmp"` in TS tests trips `lint-trap-tempfile-ownership.py --check-highwater` (rule `e`).
   - **Fix:** Register every new `scripts/*.test.sh` explicitly in `scripts/test-all.sh`, use `os.tmpdir()` instead of literal `"/tmp"` in TS tests, and run `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater` + `bash scripts/lint-orphan-test-suites.sh` + `bash scripts/lint-integration-env-gates.sh` locally before every push.

## Prevention Checklist

- Before pushing any migration PR: verify `REVOKE ALL ON SEQUENCE` for every identity column, `service_role`-only grants for privileged RPCs, `targets.ts` (`EXCLUDED_ISOLATION`), and `lint-migration-api-grants.mjs`.
- Before pushing any `Dockerfile` or script PR: check `.dockerignore`, `lint-trap-tempfile-ownership.py --check-highwater`, `lint-integration-env-gates.sh`, and `lint-orphan-test-suites.sh`.
- Before publishing any `fsync` capacity reading: verify `stat -f -c %T` is real block storage, never `tmpfs`.
