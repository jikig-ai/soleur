---
title: "Stage-3 Dark Prep Work & Review Learnings — Service-Role Allowlist, Breach-Register Waiver, WS Reconnect Provenance & Modal AbortSignal"
date: 2026-12-24
category: workflow-patterns
tags: [opencode, service-role-allowlist, lint-legal-registers, ws-client, abort-signal, w38, w31]
issue: 14404
pr: 14629
---

# Stage-3 Dark Prep Work & Review Learnings (Ref `#14404`)

## Context

During implementation and multi-agent review of PR `#14629` (`§Stage-2.5b`: `W38` + `W31` + `W39` + `W40`), CI and four independent review seats caught five concrete defect classes that were resolved before merge.

## Key Technical Lessons

1. **Every new `server/*.ts` file importing `createServiceClient()` must be allowlisted in `apps/web-platform/.service-role-allowlist`:**
   - Creating `apps/web-platform/server/opencode-offboarding.ts` tripped CI `guards-ruleset` (`service-role-allowlist-gate`).
   - **Prevention:** Run `bash apps/web-platform/scripts/service-role-allowlist-gate.sh` locally before committing any new `apps/web-platform/{server,lib}/*.ts` module that imports `createServiceClient`.
2. **Every file under `knowledge-base/legal/audits/` mentioning `Art. 33` or `Art. 4(12)` triggers `scripts/lint-legal-registers.sh`:**
   - Mentioning `Art. 33` for the `W40` template STOP banner inside `knowledge-base/legal/audits/2026-12-counsel-review-14404-stage25b.md` matched `DETERMINATION_PATTERN` without a paired `NOT_TRANSCRIBED` waiver in `scripts/lint-legal-registers.sh` and `knowledge-base/legal/breach-register.md`.
   - **Prevention:** Run `bash scripts/lint-legal-registers.sh` locally whenever creating or editing any file under `knowledge-base/legal/audits/`.
3. **Socket reconnect (`connect()`) vs conversation switch in `lib/ws-client.ts`:**
   - Calling `setUsageData(null)` inside `connect()` cleared sticky `costProvenance: "unavailable"` and `seenUsageEventIds` on transient disconnects before `reconcileUsageWithHistory(prev, reconciledCost)` ran, while reused sidebar sockets missed resetting `usageData` when `session_started` / `session_resumed` resolved a new `conversationId`.
   - **Prevention:** Clear per-conversation state (`setUsageData(null)`) strictly on `conversationId` change and on `session_started`/`session_resumed` ID transitions — never inside transient `connect()`.
4. **Watchdog `AbortSignal.timeout(PENDING_WATCHDOG_MS)` must be forwarded end-to-end across every `fetch` inside a locked modal:**
   - `OpencodeDeleteDialog` created `AbortSignal.timeout(PENDING_WATCHDOG_MS)` and locked Escape/backdrop/Close while `pending`, but the parent callback `handleConfirmRevokeOrDelete` omitted the `signal` parameter and did not forward it to `fetch(...)` or its follow-up `checkSavedStatus(signal)`.
   - **Prevention:** Whenever a modal locks dismissal during an async `onConfirm(signal)` call, verify the caller forwards `signal` to every awaited `fetch` inside the callback.
5. **Under advisory locks in PostgreSQL RPCs, clamp state invariants from the locked row (`v_existing`), never from pre-lock reads:**
   - `upsert_opencode_offboarding_state` must clamp `layer4_retention_state = 'pending'` and non-`'failed'` `overall_status = 'pending'` when `v_existing.legal_hold_active = true` under `SELECT ... FOR UPDATE`, and clear `provider_revocation_confirmed_at` when `p_layer2_provider_state <> 'confirmed'`. Similarly, `POST /api/services/opencode/offboard` must never preserve stale `layer1_local_state = "confirmed"` when live credentials or `ACTIVE` grants exist.

## Session Errors

1. **9 local `mockRpc.mockImplementation` overrides failed in `test/account-delete.test.ts`:** Local mocks returned `{ data: 0, error: null }` instead of delegating to `defaultRpcResult(name)`, tripping the strict `typeof holdActive !== "boolean"` fail-closed guard at step `1.1`.
   - **Prevention:** When adding a fail-closed boolean RPC to `account-delete.ts`, grep `mockRpc.mockImplementation` across all `test/account-delete*.test.ts` files and ensure every fallback delegates to `defaultRpcResult(name)`.
2. **`guards-ruleset` failed on `service-role-allowlist-gate` (`server/opencode-offboarding.ts`):** New `createServiceClient` importer was omitted from `apps/web-platform/.service-role-allowlist`.
   - **Prevention:** Run `bash apps/web-platform/scripts/service-role-allowlist-gate.sh` in Phase 1 exit checks whenever adding a new Supabase server module.
3. **`scripts/lint-legal-registers.sh` failed on `2026-12-counsel-review-14404-stage25b.md`:** Mention of `Art. 33` matched `DETERMINATION_PATTERN` without a paired `NOT_TRANSCRIBED` waiver in `lint-legal-registers.sh` + `breach-register.md`.
   - **Prevention:** Run `bash scripts/lint-legal-registers.sh` in Phase 1 exit checks whenever authoring any document under `knowledge-base/legal/audits/`.
4. **Two `MD032` blank-line lint errors in `quality-guards`:** Lists lacked a preceding blank line in `opencode-byok-exception-unit-economics.md:45` and `opencode-byok-offboarding-multistate-readback.md:13`.
   - **Prevention:** Run `npx --yes markdownlint-cli2` over all changed `*.md` files before pushing Phase 4/5 commits.
5. **Review-caught P1/P2 defects (`ws-client.ts` reconnect reset, `AbortSignal` forwarding, `$0.00` unavailable cap fallback, negative currency formatting, SQL legal-hold TOCTOU, stale `layer1_local_state`):** Resolved inline in `db44327a0f` with regression assertions.
   - **Prevention:** Always run dedicated Security, TS/Arch, User-Impact/UX, and Legal/Finance/Support review lenses before shipping `single-user incident` PRs.
6. **Unrelated CI `test-bun` timeout flake (`apps/keyward/worker` `F32`):** Transient 5000ms runner timeout on untouched code.
   - **Prevention:** Re-verify green `test-bun` on the pushed review-fix head before enabling auto-merge.
