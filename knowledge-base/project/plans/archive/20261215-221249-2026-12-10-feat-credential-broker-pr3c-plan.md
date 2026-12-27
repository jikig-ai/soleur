---
title: "feat(credential-broker): PR-3c - the B-1 and B-11 stores, production channel deps, and chain-refused alert"
type: feat
date: 2026-12-10
updated: 2026-12-15
slug: feat-credential-broker-pr3c
branch: feat-credential-broker-pr3c-11637
issue: 11637
closes: none
status: ready
priority: P1
domain: engineering
lane: cross-domain
source: "Moved from the PR-3b2 chain plan (knowledge-base/project/plans/2026-12-09-feat-credential-broker-pr3b2-chain-plan.md, section 'PR-3c - B-1 and B-11 stores') in PR-3b2 Phase 0 (task 0.1), so the PR-3c text is not archived when PR-3b2 ships (CTO F93 precedent); completed, deepened, and reviewed on 2026-12-15 after PR-3b2 (#13857) merged to main (7a62a5a61b)."
requires_cpo_signoff: true
brand_survival_threshold: single-user incident
---

# Credential broker PR-3c — the B-1 and B-11 stores, production channel deps, and `chain-refused` alert

## Enhancement Summary

**Deepened on:** 2026-12-15
**Sections enhanced:** All sections (Schema & Retention, B-1 Seam & Guard 12, Production `channelDepsFactory` & Vend Card Emission, Socketpair In-Flight Cap, Sentry `egress-chain-refused` Alert, Gate B-3 Item 13(a)/(b), DSAR/Art. 17/Lockstep Legal Disclosures, ADR-325 & C4, Guard Contracts, Observability, Encryption Posture, Task Design, Scope Check)
**Research & ruling agents used:** CTO Technical Ruler (`T1`–`T7`), CLO Legal Ruler (`L-3c-1`–`L-3c-8`), CPO Product Signoff (`P-3c-1`–`P-3c-3`), Security & Data-Integrity Reviewer (`S-3c-1`–`S-3c-4`)

### Key Improvements
1. **Closed 5 P0 security/data-integrity gaps before code:** (a) vacuous-truth admission on 0-member workspaces (explicit `member_count >= 1` + `p_requester_user_id` membership check in one atomic `SECURITY DEFINER` RPC); (b) out-of-allowlist repository smuggling in `createVend` (dispatcher enforces `admission.scope.repositories.includes(action.fields.repository)` on the canonicalized action before `create_vend_approval_request`); (c) transient-blip permanent latching in `readWebAccess` (wired to `resolveWebEgressStrict`, never `resolveWebEgress`); (d) per-stage Sentry fingerprint `["egress-chain-refused", stage]` in `reportEgressChainRefused` so non-paging `b1-refused` cannot starve the `mint-failed`/`spawn-failed` alert throttle; (e) multi-workspace / de-list / rejoin edge cases in B-11 2-year retention sweep (`L.1471-1`) plus solo-workspace Art. 17 cleanup of `credential_broker_b1_workspaces`.
2. **Resolved the DSAR lockstep vs Gate A-4 / ADR-311 Decision 6 tension:** CLO `L-3c-1` grants a narrow Gate A-4 exception (PA-40 precedent) to satisfy `.github/workflows/pr-quality-guards.yml` (`enforce-legal-lockstep`) with conditioned-on-first-row disclosures of the two internal Jikigai-personnel stores ONLY (zero claim that credential brokering is live; `TC_VERSION` stays `2.6.2`; `LEGAL_DOC_SHAS` re-pinned; standalone LIA + PA-43 + Register Maintenance item 20 committed in-PR).
3. **Caught memo §15 item 13(a)/(b) merge-condition trigger:** Because PR-3c supplies the production `channelDepsFactory` and real `b1Admit` reads, PR-3c makes production chain spawn reachable once rows and the flag are set. Both item 13(b) (already in `session-rows.ts:581-593` `core-dump-limits`, plus a new unit pin against `--heapsnapshot-*`/`--report-*`/`NODE_OPTIONS`) and item 13(a) (new `ROWS["b3-real-output-scrub"]` driving the real `iron-proxy` binary through `pipeScrubbedLines` + `server/logger.ts`) are mandatory merge conditions of PR-3c.
4. **Verified zero UI surface (`wg-ui-feature-requires-pen-wireframe`):** CPO `P-3c-1` and CLO `L-3c-3` confirmed PR-3c touches zero `.tsx`/page/layout/UI-component files; vend card emission wires into the already-built `approvalRequestFrame`/`renderApprovalView` (`ApprovalRequestCard`/`approval-landing.tsx`) with `agentWaiting: false` and live `consumed` status updates (`P-3c-2`).

### New Considerations Discovered
- `service_role` MUST hold `SELECT` (and ONLY `SELECT`) on `credential_broker_b1_personnel` and `credential_broker_b11_notices` so `dsar-export.ts` reads both without breaking Art. 15 DSAR exports for all users on migration-apply day (CPO `C-1`, `approval_request` exclusion precedent).
- Three CI structural guards must be co-updated in PR-3c without weakening their invariants: `scripts/check-tom4-rls-posture.sh` (`NOT_CUSTOMER_DATA`), `apps/web-platform/test/rls-fuzz/targets.ts` (`EXCLUDED_ISOLATION`), and `apps/web-platform/test/approval/render-sink-scan.test.ts` + `apps/web-platform/test/credential-broker/dark-boundary.test.ts` + `apps/web-platform/.service-role-allowlist`.
- Next free root-wide Sentry `frequency_minutes` is `54` (`5`–`53` are all taken). Next free Article 30 register number is `PA-43` (`PA-40` = `legal_acceptance`, `PA-41` = `beta_applications`, `PA-42` = Factory Loop Orchestrator). Next free migration ordinal on branch is `202` (re-check against `origin/main` before merge).

---

## Overview

This plan defines Credential Broker **PR-3c** (`Ref #11637`, draft PR `#13948`), which lands after PR-3b2 (`#13857`, merged to `main` at `7a62a5a61bb61e6000f4a21267afe7ad6dad43ee`) and before PR-4 starts the B-2 production measurement run.

PR-3c ships **dark** (`FLAG_CREDENTIAL_BROKER=0` in Doppler `soleur/dev` and `soleur/prd`; zero Flagsmith overrides enabled; zero seed rows inserted by the migration), while delivering the complete server-side admission, notice, channel-dependency, DSAR/Art. 17, legal-record, Gate B-3, and Sentry alerting substrate required before State-B (Jikigai-owned workspace) testing can begin:

1. **B-1 lists & B-11 notice record store** (migration `202_credential_broker_b1_b11_stores.sql` + `.down.sql` + `verify/202_*.sql`): per-workspace Jikigai-owned eligibility + repository allowlist, server-side Jikigai personnel `user_id` list, and per-(member, workspace) B-11 prior-information notice record store — all with inline `-- LAWFUL_BASIS:` annotations, RLS enabled with zero `anon`/`authenticated` access, atomic `SECURITY DEFINER` RPCs, automated `pg_cron` 2-year retention purge (`Code du travail L.1471-1`), explicit Art. 17 erasure step in `account-delete.ts` + `ON DELETE CASCADE`, and Art. 15 self-serve DSAR export.
2. **Async B-1 admission seam & Guard 12 / AC-L10 anti-stub invariant** (`b1-store.ts`, `b1-seam.ts`, `b1-notice-version.ts`): replaces `b1Admit`'s unconditional `STORE_ABSENT` with real atomic RPC reads (0 DB reads when flag or web access is off), passes only for fully eligible listed sessions, refuses with closed-set `B1_REFUSAL_CONDITIONS` when any store is absent/unreadable or any B-1/B-11 condition fails, and proves by AST + full-tree scan that no CI pass-stub is reachable from production.
3. **Production `channelDepsFactory`, vend approval card emission, and socketpair hardening** (`channel-deps.ts`, `vend-card-emit.ts`, `vend-create.ts`, `egress-chain.ts`, `cc-dispatcher.ts`): wires all five socketpair requests (`readFlag`, `readWebAccess` via `resolveWebEgressStrict`, L28(b)-bound `listLive`, `consume` + live `consumed` WS frame, S-F4/L31(b)-canonicalized `createVend` + allowlist check + WS card/notification from the exact hashed canonical object), L31(a) `session` overwrite on `audit.vended`/`audit.refused`, per-dep non-timeout failure reporting (CTO fix-round R6), and `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64` socketpair concurrency cap (S-F4 / L31(c)).
4. **Gate B-3 merge-condition tests** (DPIA memo §15 item 13(a) & 13(b)): adds `ROWS["b3-real-output-scrub"]` driving real `iron-proxy` output (including an upstream error with path/query sentinels) through `pipeScrubbedLines` + `server/logger.ts`, paired with the existing `core-dump-limits` `/proc/<pid>/limits` row and a unit pin forbidding `--heapsnapshot-*`/`--report-*`/`NODE_OPTIONS`.
5. **Sentry `egress-chain-refused` alert rule + runbook** (`#13946` item 6): adds per-stage fingerprint `["egress-chain-refused", stage]`, Terraform `sentry_alert.egress_chain_refused` (`frequency_minutes = 54`, `stage in {mint-failed, spawn-failed}`), `alert-reference.json`, Sentry README count update, op-contract test, and runbook section.
6. **Legal records, B-11 notice text, ADR-325 amendment, and C4 update**: versioned CLO-reviewed B-11 internal notice (`knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `b11-v1`) covering both L.1222-4 and Art. 13 for both stores; Article 30 register `PA-43` (conditioned on first row, stores only) + Register Maintenance item 20; standalone Art. 6(1)(f) LIA; narrow Gate A-4 lockstep updates across Privacy Policy §4.19, GDPR Policy §3.21/§5.3, DPD §2.3(am)/§5.3(a)/§10.3(m), mirrors, `compliance-posture.md`, and `LEGAL_DOC_SHAS` (`TC_VERSION` unchanged at `2.6.2`); DPIA memo §16 addendum + §15 item 13 marker; ADR-325 amendment; and C4 `model.c4`/`views.c4`/`model.likec4.json` refresh.

## What PR-3b2 leaves for PR-3c

These points come from the PR-3b2 plan (`knowledge-base/project/plans/archive/20261211-192328-2026-12-10-feat-credential-broker-pr3b2-iron-proxy-carrier-plan.md`), its rulings (`knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/decision-challenges.md`), PR `#13948` review checklists, and `#13946` item 6:

- PR-3b2's B-1 seam refuses every session until PR-3c lands the stores (CTO R14: no stub that production can reach; the measure harness calls spawn directly). With the flag on and no chain, a session gets the mint-failed posture and the F1 `refused` notice (CTO F2, CLO L12).
- `chain-refused` (`feature: egress-chain`, tag `stage` in `{b1-refused, scope-empty, mint-failed, spawn-failed}`; `scope-empty`, `web-off`, and `flag-unreadable` are pino only) goes to Sentry in PR-3b2 with no alert rule. The `mint-failed` and `spawn-failed` alert rule lands with PR-3c (`#13946` item 6).
- PR `#13948` carries binding review obligations from PR `#13857`: CLO L28(b) (`listLive` bound to `binding.conversationId` and `credential-vend` rows only), CLO L31(a) (`audit.vended`/`audit.refused` overwrite `session` from `binding.conversationId` before `safeVendFields`), and S-F4 / CLO L31(b)–(c) / CTO fix-round R6 (dispatcher-side re-canonicalization with card rendered from the exact hashed object, socketpair in-flight request cap, and per-dep deadlines + non-timeout failure reporting).
- Merging PR-3c needs its own operator hold: `Operator-authorizes: merging PR-3c` (new personal-data stores reach `prd` + Tier 1 non-T&C legal-doc lockstep).
- Memo section 15 item 6 (CLO L3): the store activity of AC-L10 (`PA-43`) is written in PR-3c. The rest of Gate B-8 stays after B-2.
- Memo section 15 item 13 (CLO L-3c-5, CTO T6): because PR-3c makes production hook/injector spawn reachable, item 13(a) (real `iron-proxy` output scrub test) and item 13(b) (`/proc/<pid>/limits` core-size=0 + no heap/diagnostic flags) are merge conditions of PR-3c.

---

## Research Insights

### Premise Validation (Plan Phase 0.6)

Checked live on 2026-12-15 in worktree `feat-credential-broker-pr3c-11637`:
- **Cited issues/PRs:** `#11637` is `OPEN` (Milestone `Phase 4: Validate + Scale`); `#13946` is `OPEN` (item 6 assigns the `chain-refused` mint/spawn alert rule + runbook to PR-3c `#13948`); `#13948` is `OPEN` (draft PR for this branch, carrying L28(b), L31(a), and S-F4/R6 checklists in its comments); PR `#13857` (PR-3b2) is `MERGED` to `main` (`7a62a5a61bb61e6000f4a21267afe7ad6dad43ee`) and merged into this branch.
- **Collision pre-check:** `collision-precheck.sh 11637` returned only PR `#13948` (this branch's own draft PR, `foreign=none`); `collision-precheck.sh 13946` returned `prs=none foreign=none`.
- **Codebase state verified:**
  - `b1-seam.ts` holds synchronous `b1Admit` returning `STORE_ABSENT` (`B1_REFUSAL_CONDITIONS = ["store-absent"]`) and `startBrokerChain` refusing `no-channel-deps` when `channelDepsFactory` is omitted.
  - `vend-create.ts` (`createVendApprovalRequest`) ALREADY calls `canonicalizeVendAction(r.kind, r.host, r.fields)` on the dispatcher side before `computeActionHashWithKey` and passes `p_canonical_action: action` to `create_vend_approval_request`, but does NOT yet check `action.fields.repository` against `admission.scope.repositories` and does not return `(action, hash)` for immediate card emission.
  - `egress-chain.ts` `onHookMessage` dispatches `void answer(rec, rt, m)` with zero in-flight concurrency cap; `reportEgressChainRefused` emits `chain-refused` with no `fingerprint`; `spawnEgressChain` already launches the hook via `PRLIMIT_BIN --core=0` with `HOOK_ENV_KEYS = ["PATH"]`, and `test/infra/egress-chain/session-rows.ts:581-593` already has `ROWS["core-dump-limits"]` (item 13(b)), while item 13(a) (real `iron-proxy` output scrub through production logger) is NOT yet implemented.
  - Latest migration ordinal on branch is `201_beta_applications_constraints.sql`; verify scripts live in `apps/web-platform/supabase/verify/`.
  - Highest taken Article 30 PA is `PA-42` (next free: `PA-43`); highest Register Maintenance item is `19` (next: `20`); `TC_VERSION` is `2.6.2`.
  - Taken Sentry `frequency_minutes` in `apps/web-platform/infra/sentry/*.tf`: `5`–`53`, `60`–`63`, `120`, `180`, `240`, `360`, `720`, `1440`–`1442` (next free root-wide: `54`). Total `sentry_alert` rules in `README.md`: `68` (`67` in `issue-alerts.tf` + `1` in `cron-monitor-alerts.tf`).
  - `scripts/lint-legal-registers.sh` passes (`11 assertion(s), 0 failed`); `plugins/soleur/test/c4-count-parity.test.sh` passes (`13/13`).
- **ADR corpus check:** Checked `ADR-309`, `ADR-311` (Decision 6), `ADR-325` (amendments through 2026-12-11), `ADR-319` (`PA-40` lockstep precedent), `ADR-345` (`beta_applications` migration 200 precedent). No proposed PR-3c mechanism appears in any ADR's rejected-alternatives table.

### Property List & Cut List (Plan Phase 0.6b)

**Property List (observable outcomes required):**
1. A cold-dispatched repo-lifecycle session with `credential-broker` flag ON and web access ON is admitted if and only if its workspace is on the B-1 allowlist, has >=1 member including the requester, every member is on the server-side Jikigai personnel list and holds a current-version B-11 notice record, and every session repository is in the workspace's B-1 allowlist; any missing/unreadable/malformed store fails closed to `b1-refused` with closed-set condition only.
2. Zero production code paths can bypass `b1Admit` or reach a CI pass-stub; zero DB reads occur when the broker flag or web access is off.
3. Both personal-data stores (`credential_broker_b1_personnel`, `credential_broker_b11_notices`) carry `-- LAWFUL_BASIS:` Art. 6(1)(f) annotations, enforceable retention (`offboarding` for B-1; `membership + 2 years` per L.1471-1 via trigger + daily `pg_cron` reconciliation for B-11), Art. 17 erasure wired into `account-delete.ts` + `ON DELETE CASCADE`, and Art. 15 self-serve DSAR export without breaking DSAR for non-personnel users.
4. A versioned, CLO-reviewed internal B-11 notice under `knowledge-base/legal/` gives both L.1222-4 prior information and Art. 13 notice for both stores, pinned by CI to `B11_NOTICE_VERSION` so only the version token is stored in Postgres.
5. Article 30 `PA-43` (conditioned on first row, stores only), standalone LIA, Register Maintenance item 20, lockstep `docs/legal/**` + mirrors + `LEGAL_DOC_SHAS` (`TC_VERSION` unchanged, zero broker-live claims), and DPIA memo §16 keep the legal corpus and CI gates consistent.
6. Production `channelDepsFactory` enforces B-7 binding isolation, L28(b) `listLive` conversation+tool scoping, L31(a) `audit.*` `session` overwrite, S-F4/L31(b) dispatcher-side canonicalization + allowlist check + card emission from the exact hashed canonical action, R6 per-dep deadlines and failure reporting, and S-F4/L31(c) socketpair in-flight request cap (`64`).
7. Gate B-3 item 13(a) (real `iron-proxy` output scrubbed through production logger) and item 13(b) (`/proc/<pid>/limits` core-size=0 + no heap/diagnostic flags) are verified by automated tests before merge.
8. `chain-refused` emits per-stage fingerprints and pages via Sentry `egress-chain-refused` (`frequency_minutes = 54`) on `stage in {mint-failed, spawn-failed}` only, with runbook triage steps and op-contract test.

**Cut List (mechanisms cut before implementation):**
- **Separate in-app B-11 notice acceptance UI/modal** → Property 4 (prior written notice for internal State-B personnel) → already covered by CLO-reviewed versioned markdown doc + guarded `record_credential_broker_b11_notice` RPC/runbook (CPO `P-3c-1`, CLO `L-3c-3`); customer opt-in UI belongs to State C (Gate C-3).
- **WORM `no_delete` trigger on B-11 notices** → Property 3 (retention integrity) → cut because AC-L10 requires immediate `ON DELETE CASCADE` on account deletion, and a WORM trigger would deadlock `auth.admin.deleteUser` and trip `check-tom4-rls-posture.sh` Assertion 17 (`len(worm_fns) == 20`).
- **Second `canonicalizeVendAction` call in `channel-deps.ts`** → Property 6 (L31(b) card-matches-hash) → cut because `vend-create.ts` already canonicalizes and hashes in one place; refactoring `createVendApprovalRequestForDispatch` to return the exact `(canonicalAction, actionSha256)` guarantees single-object parity by construction.
- **New standalone ADR** → ADR/C4 deliverable → cut in favor of amending `ADR-325` (matching PR-2/3a0/3b1/3b2 precedent, CTO `T7`).

### Precedent-Diffs (Deepen-Plan §4.4)

| Pattern | Repo Precedent | PR-3c Alignment / Intentional Delta |
|---|---|---|
| `-- LAWFUL_BASIS:` per-column SQL + deny-all RLS | `200_beta_applications.sql` (`ENABLE ROW LEVEL SECURITY`, zero policies, `REVOKE ALL FROM PUBLIC, anon, authenticated`, `NOT_CUSTOMER_DATA` in `check-tom4-rls-posture.sh`) | Identical RLS/revoke posture; **intentional delta:** grant `SELECT` ONLY to `service_role` on `credential_broker_b1_personnel` and `credential_broker_b11_notices` (zero `INSERT`/`UPDATE`/`DELETE` grants) so `dsar-export.ts` satisfies AC-L10 without failing `42501` (`approval_request` exclusion lesson), while `credential_broker_b1_workspaces` holds zero table grants even for `service_role`. |
| `SECURITY DEFINER` RPCs | `180_approval_request.sql`, `182_git_data_erasure_pending.sql`, `198_approval_request_vend_surfaces.sql` | Identical: `SECURITY DEFINER SET search_path = public, pg_temp`, `REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role`, `GRANT EXECUTE ... TO service_role`, `IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION ... USING ERRCODE = '42501'`. |
| `pg_cron` retention sweep | `162_workspace_egress_audit_rollup.sql:402` (`cron.unschedule` if exists -> `cron.schedule`) | Identical idempotent DO-block schedule (`0 4 * * *`, job `credential_broker_b11_retention_purge`), plus `cron.unschedule` in `.down.sql`. |
| Art. 17 saga step + memberless solo workspace cleanup | `server/account-delete.ts` steps `5.15` (`erase_egress_audit_rollup`) and `5.16` (`anonymise_approval_request`) | Identical ordering: step `5.17` (`erase_credential_broker_b1_b11_user`) runs after step `5.7` (`anonymise_workspace_members`) and before step `6` (`auth.admin.deleteUser`), erasing `b1_personnel`, `b11_notices`, and memberless solo `b1_workspaces` (`workspace_id = p_user_id`), with `ON DELETE CASCADE` as DB backstop. |
| DSAR lockstep with dark internal store | `PA-40` (`legal_acceptance`, migration 184, PR-B `#12011`) | Identical: short, conditioned-on-first-row sections in Privacy Policy / GDPR Policy / DPD + Eleventy mirrors + `compliance-posture.md` + `LEGAL_DOC_SHAS` refresh, zero `TC_VERSION` bump, zero broker-live claims. |
| Sentry `sentry_alert` + op-contract test | `egress_chain_dead` (`issue-alerts.tf`, `sentry-egress-chain-dead-alert-op-contract.test.ts`, `credential-broker-alerts.md`) | Identical `trigger_conditions = []`, per-stage fingerprint, root-wide unique `frequency_minutes = 54`, `alert-reference.json` parity, and `match = "in"` on `stage` (`mint-failed,spawn-failed`, proven at `issue-alerts.tf:3699,3745,3755`). |
| Approval card render sink | `server/approval/gate-flow.ts` + `test/approval/render-sink-scan.test.ts` | New `server/approval/vend-card-emit.ts` in `server/approval/` with injected `sendToClient`, `renderApprovalView` once, `approvalRequestFrame` once, `isVerifiedRequester` + `REQUESTER_SELF` behind `agentWaiting: false`, zero `ws-handler`/`decide` imports (`decide-boundary.test.ts` untouched). |

### Verify-the-Negative Audit (Deepen-Plan §4.45)

| Negative Claim | Target Code / File | Result |
|---|---|---|
| "No DB reads when broker flag or web access is off (Gate A-1)" | `b1-seam.ts` `resolveBrokerPosture` | **Confirms** — `reads.flag.on !== true` and `reads.webEntitled !== true` both return before `await b1Admit(...)`. |
| "No CI pass-stub of `b1Admit` is reachable from production (AC-L10, R14)" | `b1-seam.ts`, `b1-store.ts`, `b1-seam.test.ts` | **Confirms** — `b1Admit` takes 1 arg, `b1-seam.ts` has zero `admit: true` literal or `process.env`/`globalThis` reads, `b1-store.ts` has zero env/CI bypasses, and Guard 12 scans the entire production tree for `spawnEgressChain`. |
| "No member `user_id`, email, repo name, or DB error text reaches Sentry on B-1 refusal (CLO L8, B-4)" | `b1-seam.ts`, `b1-store.ts`, `egress-chain.ts` | **Confirms** — `check_credential_broker_b1_admission` returns only `{admit: true}` or `{admit: false, condition}` from closed `B1_REFUSAL_CONDITIONS`; `reportEgressChainRefused` passes only `{conversationId, workspaceId, condition}`. |
| "No foreign conversation id sent by hook is emitted by `audit.vended`/`audit.refused` (CLO L31(a))" | `channel-deps.ts` | **Confirms** — `{ ...fields, session: binding.conversationId }` overwrites `session` unconditionally before `safeVendFields`. |
| "No non-`credential-vend` or foreign-conversation row reaches hook via `listLive` (CLO L28(b))" | `channel-deps.ts` | **Confirms** — calls `listLiveApprovals(rpc, binding.conversationId)`, filters `tool_name === CREDENTIAL_VEND_TOOL && conversation_id === binding.conversationId && workspace_id === binding.workspaceId`, and projects via `projectLiveApproval`. |
| "No `docs/legal/**` edit claims credential brokering is live (ADR-311 Decision 6)" | `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + mirrors | **Confirms** — narrow Gate A-4 exception (CLO `L-3c-1`) describes only the empty internal Jikigai-personnel PA-43 stores and their Art. 15 export, conditioned on first row; `PUSH_DISCLOSURE`, `GH_DISCLOSURE`, DPA item 18, T&C, and GDPR Policy §9 stay untouched. |
| "No UI surface is added or modified (`wg-ui-feature-requires-pen-wireframe`)" | `## Files to Create` / `## Files to Edit` | **Confirms** — zero `.tsx`, `app/**/page.tsx`, `layout.tsx`, `components/**`, or `*.njk` edits (CPO `P-3c-1`). |

---

## Proposed Solution & Architecture

### 1. B-1 and B-11 Database Schema, Retention & Art. 17 Erasure (`T1`, `L-3c-1`–`L-3c-4`, `S-3c-1`–`S-3c-2`)

Migration `apps/web-platform/supabase/migrations/202_credential_broker_b1_b11_stores.sql` (with paired `.down.sql` and `apps/web-platform/supabase/verify/202_credential_broker_b1_b11_stores.sql`; **zero seed rows inserted**):

- **`public.credential_broker_b1_workspaces`** (internal-test workspace & Jikigai-owned repo allowlist; every column annotated `-- LAWFUL_BASIS: Art. 6(1)(f) GDPR — confine internal-test credential broker to Jikigai-owned workspaces and repositories (PA-43)`):
  - `workspace_id uuid PRIMARY KEY REFERENCES public.workspaces(id) ON DELETE CASCADE`
  - `allowed_repositories text[] NOT NULL` with `CHECK (cardinality(allowed_repositories) BETWEEN 1 AND 64)` AND a table-level `IMMUTABLE` validator function `public.credential_broker_repos_valid(text[])` used in a `CHECK` constraint enforcing zero `NULL` elements, all lowercase, distinct, and every element matching `^[a-z0-9](../[a-z0-9-]{0,38})/[a-z0-9._-]{1,100}$` with repo segment `NOT IN ('.', '..')` and `right(repo, 4) <> '.git'` (exact parity with `REPOSITORY_RE` in `session-scope.ts:57`).
  - `added_at timestamptz NOT NULL DEFAULT now()`
  - RLS enabled (never `FORCE`), zero policies, `REVOKE ALL FROM PUBLIC, anon, authenticated, service_role` (zero table grants even for `service_role`; all reads/writes via `SECURITY DEFINER` RPCs).
- **`public.credential_broker_b1_personnel`** (server-side Jikigai personnel `user_id` list — never an email domain; every column annotated `-- LAWFUL_BASIS: Art. 6(1)(f) GDPR — confine internal-test feature to Jikigai personnel (PA-43)`):
  - `user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE CASCADE`
  - `added_at timestamptz NOT NULL DEFAULT now()`
  - RLS enabled (never `FORCE`), zero policies, `REVOKE ALL FROM PUBLIC, anon, authenticated, service_role`, `GRANT SELECT ON TABLE public.credential_broker_b1_personnel TO service_role` (DSAR worker read only; mutations strictly via RPC).
- **`public.credential_broker_b11_notices`** (prior-information notice evidence; version token only, never prose; every column annotated `-- LAWFUL_BASIS: Art. 6(1)(f) GDPR — evidence of Art. 13 notice and Code du travail L.1222-4 prior information (PA-43)`):
  - `user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE`
  - `workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE CASCADE`
  - `notice_version text NOT NULL CHECK (notice_version ~ '^b11-v[0-9]+(\.[0-9]+)?$')`
  - `recorded_at timestamptz NOT NULL DEFAULT now()`
  - `member_left_at timestamptz NULL`
  - `PRIMARY KEY (user_id, workspace_id)`
  - Partial index `credential_broker_b11_notices_purge_idx ON public.credential_broker_b11_notices (member_left_at) WHERE member_left_at IS NOT NULL`.
  - RLS enabled (never `FORCE`), zero policies, `REVOKE ALL FROM PUBLIC, anon, authenticated, service_role`, `GRANT SELECT ON TABLE public.credential_broker_b11_notices TO service_role` (DSAR worker read only; mutations strictly via RPC).

- **Membership & B-11 Retention Lifecycle (`Code du travail L.1471-1` — while member of a flag-on workspace + 2 years, then deleted):**
  - `AFTER INSERT OR DELETE ON public.workspace_members FOR EACH ROW` trigger `credential_broker_b11_sync_membership` (`SECURITY DEFINER SET search_path = public, pg_temp`): stamps `member_left_at = now()` on `DELETE` (where `member_left_at IS NULL`) and clears `member_left_at = NULL` on `INSERT` (only when `workspace_id` is in `credential_broker_b1_workspaces`).
  - `remove_credential_broker_b1_workspace(p_workspace_id)` ALSO stamps `member_left_at = now()` on that workspace's active B-11 rows when a workspace leaves the B-1 allowlist (closing the over-retention edge case when a workspace is de-listed while members remain).
  - Daily `pg_cron` job `credential_broker_b11_retention_purge` (`0 4 * * *`) calls `public.purge_credential_broker_b11_notices()` in three guarded steps:
    1. Clear `member_left_at = NULL` where the user is currently in `workspace_members` for an active `credential_broker_b1_workspaces` row (prevents premature deletion on rejoin/re-list).
    2. Stamp `member_left_at = now()` where `member_left_at IS NULL` and no active `(workspace_members ⋈ credential_broker_b1_workspaces)` row exists (catches `session_replication_role = 'replica'` deletes and out-of-band workspace de-lists).
    3. `DELETE FROM public.credential_broker_b11_notices WHERE member_left_at IS NOT NULL AND member_left_at <= now() - interval '2 years'` AND no active `(workspace_members ⋈ credential_broker_b1_workspaces)` row exists.

- **Atomic `SECURITY DEFINER` RPCs (all `SET search_path = public, pg_temp`, `REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role`, `GRANT EXECUTE ... TO service_role`, and `IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'service role only' USING ERRCODE = '42501'; END IF;`):**
  - `public.check_credential_broker_b1_admission(p_workspace_id uuid, p_requester_user_id uuid, p_repositories text[], p_expected_notice_version text) RETURNS jsonb`:
    1. Workspace in `credential_broker_b1_workspaces` -> else `{"admit":false,"condition":"workspace-not-listed"}`.
    2. Workspace has `>= 1` member in `public.workspace_members` AND `p_requester_user_id` is a current member -> else `{"admit":false,"condition":"no-members"}` (prevents vacuous truth on 0-member workspaces and non-member requesters).
    3. Every current member of `p_workspace_id` exists in `credential_broker_b1_personnel` -> else `{"admit":false,"condition":"non-personnel-member"}`.
    4. Every current member of `p_workspace_id` has a row in `credential_broker_b11_notices` for `(user_id, p_workspace_id)` with `notice_version = p_expected_notice_version AND member_left_at IS NULL` -> else `{"admit":false,"condition":"notice-missing"}`.
    5. When `coalesce(cardinality(p_repositories), 0) > 0`: require zero `NULL` elements AND `p_repositories <@ v_allowed_repos` -> else `{"admit":false,"condition":"repo-not-allowlisted"}`.
    6. Returns `{"admit":true}` (never echoes any user id, member count, or repo name).
  - Operator/lifecycle RPCs: `upsert_credential_broker_b1_workspace`, `remove_credential_broker_b1_workspace`, `add_credential_broker_b1_personnel`, `remove_credential_broker_b1_personnel` (offboarding), `record_credential_broker_b11_notice` (requires active `workspace_members` row, upserts `(user_id, workspace_id)` with `recorded_at = now(), member_left_at = NULL`).
  - Art. 17 RPC: `public.erase_credential_broker_b1_b11_user(p_user_id uuid) RETURNS jsonb` — deletes the user's rows from `credential_broker_b1_personnel` and `credential_broker_b11_notices`, AND deletes `credential_broker_b1_workspaces WHERE workspace_id = p_user_id AND NOT EXISTS (SELECT 1 FROM public.workspace_members WHERE workspace_id = p_user_id)` (cleans memberless solo workspace UUID, mirroring `erase_egress_audit_rollup` step 5.15). **Wired explicitly in `apps/web-platform/server/account-delete.ts` as step 5.17** (after step 5.16, before step 6 `auth.admin.deleteUser`), with `ON DELETE CASCADE` on both `user_id` FKs as DB backstop.
  - Down migration (`202_credential_broker_b1_b11_stores.down.sql`): under `SET LOCAL lock_timeout = '5s'`, refuses if any row exists in any of the three tables (`198` precedent), unschedules `credential_broker_b11_retention_purge`, drops trigger + RPCs, and drops tables in reverse FK order (dropping user-FK tables last to minimize hot-table lock hold).

### 2. Async B-1 Seam, Notice Version Pin & Guard 12 / AC-L10 Anti-Stub (`T2`, `L-3c-3`, `L-3c-6`)

- **`apps/web-platform/server/credential-broker/b1-notice-version.ts`** (import-free leaf): exports `export const B11_NOTICE_VERSION = "b11-v1" as const;`. Pinned by `test/credential-broker/b11-notice-version.test.ts` to the YAML frontmatter `notice_version` of `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md` and to the SQL `CHECK` regex `^b11-v[0-9]+(\.[0-9]+)?$`.
- **`apps/web-platform/server/credential-broker/b1-store.ts`** (added to `.service-role-allowlist`): exports `B1_ADMIT_DEADLINE_MS = 3_000` and `readB1Admission(...)`, calling `check_credential_broker_b1_admission` inside `within(..., B1_ADMIT_DEADLINE_MS)`. Maps `42883`/`42P01`/`PGRST202` -> `"store-absent"`; timeout, error, throw, unknown condition, or non-boolean `admit` -> `"store-unreadable"`. Zero env/global/CI bypasses (pinned by AST test).
- **`apps/web-platform/server/credential-broker/b1-seam.ts`**:
  - Closed `B1_REFUSAL_CONDITIONS`: `["store-absent", "store-unreadable", "workspace-not-listed", "no-members", "non-personnel-member", "notice-missing", "repo-not-allowlisted"]`.
  - `b1Admit(session: { workspaceId: string; requesterUserId: string; repositories: readonly string[] }): Promise<B1Decision>` — 1 parameter, delegates unconditionally to `readB1Admission` with `B11_NOTICE_VERSION`; zero `admit: true` literal or env/supabase imports in `b1-seam.ts`.
  - `resolveBrokerPosture(s, reads): Promise<BrokerPosture>`:
    1. `reads.flag.on !== true` -> `OFF` or `flag-unreadable` (0 DB reads).
    2. `reads.webEntitled !== true` -> `web-off` (0 DB reads).
    3. Pure `const scope = sessionRepoScope(s.repoUrl)`.
    4. `const decision = await b1Admit({ workspaceId: s.workspaceId, requesterUserId: s.requesterUserId, repositories: scope?.repositories ?? [] })`.
    5. `!decision.admit` -> `refused(s.conversationId, "b1-refused", { workspaceId: s.workspaceId, condition: decision.condition })`.
    6. `sessionScopeOrRefuse(s)` -> `scope-empty` (preserving CPO P4 / CTO R8 `repoNotConnected` marker) or mints single-use `BrokerAdmission` in `admissions` `WeakSet`.
  - Re-exports `createBrokerChannelDepsFactory` from `./channel-deps` so `cc-dispatcher.ts` keeps its single sanctioned broker import (`./credential-broker/b1-seam`).
  - `cc-dispatcher.ts`: `await resolveBrokerPosture(...)` and passes `channelDepsFactory` to `startBrokerChain(...)`.

### 3. Production `channelDepsFactory`, Vend Card Emission & Socketpair Cap (`T3`, `T4`, `P-3c-2`, `L-3c-6`, `S-3c-4`)

- **`apps/web-platform/server/credential-broker/vend-create.ts`**: extract `createVendApprovalRequestForDispatch(client, binding, request, actionHashKey, opts?: { allowedRepositories?: readonly string[] })` returning `{ outcome: VendCreateOutcome; canonicalAction?: VendCanonicalAction; actionSha256?: string }`. After `canonicalizeVendAction` succeeds, if `opts?.allowedRepositories` is provided and the canonical action carries a `repository` not in `opts.allowedRepositories`, refuse `{ ok: false, reason: "invalid-action", subreason: "outside-allowlist" }` BEFORE any RPC (closes Security P0 repository smuggling). Existing `createVendApprovalRequest` delegates and returns `.outcome`, keeping `VendCreateOutcome` and `protocol.ts` `_create`/`_createBack` byte-identical.
- **`apps/web-platform/server/approval/vend-card-emit.ts`** (no `ws-handler`, `decide`, or `createServiceClient` imports):
  - `emitVendApprovalCardAndNotify(args)`: resolves `viewerRole` failing closed to `"member"`, verifies `isVerifiedRequester(a.userId, a.requestedByUserId)` for `REQUESTER_SELF`, calls `renderApprovalView(args.action)` once and `approvalRequestFrame(...)` once with `toolName: CREDENTIAL_VEND_TOOL`, `actionSha256`, `status: "pending"`, `agentWaiting: false` (CPO `P-3c-2` invariant 1), sends via injected `sendToClient(a.userId, ...)`, emits `logApprovalMarker("SOLEUR_APPROVAL_REQUESTED", ...)`, and when `created && notify` calls `notifyApprovalRequested` bounded by `ON_REQUESTED_DEADLINE_MS` (reporting `reportApprovalOp("notifyFailed", ...)` on error/timeout).
  - `emitVendApprovalConsumed(args)`: best-effort non-blocking `sendToClient(a.userId, { type: "approval_status", approvalId, conversationId, status: "consumed", agentWaiting: false })` (CPO `P-3c-2` invariant 5).
- **`apps/web-platform/server/credential-broker/channel-deps.ts`** (added to `.service-role-allowlist` and `VEND` list in `dark-boundary.test.ts`):
  - Closed-set per-dep failure reporter (`op: "channel-dep-failed"`, debounced per `(conversationId, request)` per `MIRROR_DEBOUNCE_MS`, tags `{ request, code }` from closed sets only, never DB text; skips `VendDeadlineError` because `egress-chain.ts` logs `channel-dep-timeout`).
  - `readFlag()`: `within(resolveCredentialBrokerFlag({ workspaceId: binding.workspaceId }), VEND_FLAG_READ_DEADLINE_MS)`.
  - `readWebAccess()`: `within(resolveWebEgressStrict(binding.requesterUserId, binding.workspaceId), VEND_WEB_READ_DEADLINE_MS)` — reports non-timeout error via `channel-dep-failed` and rethrows static error so transient DB blips refuse `web-read-failed` without latching `web-off`.
  - `listLive()` (CLO L28(b)): `within(listLiveApprovals(rpc, binding.conversationId), VEND_LIST_DEADLINE_MS)`, filtered strictly to `tool_name === CREDENTIAL_VEND_TOOL && conversation_id === binding.conversationId && workspace_id === binding.workspaceId`, projected via `projectLiveApproval`. Reports non-timeout error before rethrowing `ApprovalServiceError`.
  - `consume(approvalId, hash)`: validates UUID + 64-hex hash, runs `within(consumeApproval(rpc, { id: approvalId, hash, conversationId: binding.conversationId }), VEND_CONSUME_DEADLINE_MS)`, reports `channel-dep-failed` on `reason === "rpc_error"`, and on `consumed === true` fires non-blocking `emitVendApprovalConsumed`.
  - `createVend(request)`: calls `createVendApprovalRequestForDispatch(rpc, binding, request, deriveApprovalHashKey, { allowedRepositories: admission.scope.repositories })`. On `outcome.ok && outcome.status === "pending"` with `canonicalAction` + `actionSha256`, fires non-blocking `void emitVendApprovalCardAndNotify(...)` using that EXACT hashed `canonicalAction` and `actionSha256` (CLO L31(b) state-C invariant; never fires on CTO R4 `status: "approved"` hash-divergence). Reports `channel-dep-failed` on non-timeout `approval-unavailable`.
  - `audit.vended(fields)` & `audit.refused(fields)` (CLO L31(a)): unconditionally overwrite `{ ...fields, session: binding.conversationId }` BEFORE calling `emitCredentialVendLine` / `reportVendRefusal` (which run `safeVendFields`).
- **`apps/web-platform/server/egress-chain.ts` in-flight cap (CTO `T4`, S-F4 / L31(c))**:
  - `export const MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64;`
  - Track `inFlightRequests`, `inFlightCapLogged`, `inFlightCapHits` on `ChainRuntime`.
  - In `onHookMessage` before `answer`: if `rt.inFlightRequests >= MAX_CHANNEL_IN_FLIGHT_REQUESTS`, immediately reply `{ v: 1, type: "error.res", id: m.id, code: "too_many_requests" }` (zero dep calls, zero extra timers, chain stays live), log first hit per chain (`op: "channel-in-flight-cap"`), and count subsequent hits into `in_flight_cap_hits` on `endCounts(rt)`. Otherwise increment synchronously and decrement in `answer`'s `finally`.
  - Add `fingerprint: ["egress-chain-refused", stage]` to `reportEgressChainRefused` (`T5`).

### 4. Gate B-3 Item 13(a) & 13(b) Merge-Condition Verification (`T6`, `L-3c-5`)

- **Item 13(b):** Already implemented (`PRLIMIT_BIN --core=0`, `HOOK_ENV_KEYS = ["PATH"]`, `ROWS["core-dump-limits"]` in `session-rows.ts:581-593`). Add unit pin in `test/egress-chain.test.ts` asserting spawned argv carries zero `--heapsnapshot-*`, `--report-*`, or `--diagnostic-report*` flags and `HOOK_ENV_KEYS` excludes `NODE_OPTIONS`.
- **Item 13(a):** Add `ROWS["b3-real-output-scrub"]` to `MAIN_ROWS` in `apps/web-platform/test/infra/egress-chain/session-rows.ts`. Tap the production dispatcher logger stream at `debug` level, drive real `iron-proxy` traffic carrying unique path/query sentinels (`B3REALPATH<hex>`, `B3REALQUERY<hex>`) across an allowlisted read, a refused off-allowlist request, and a stub upstream error (502 / socket reset), and assert non-vacuously `>= 1` `op: "child-line"` captured, zero records at any level containing the path/query sentinels, decoy token, or stand-in, and every `child-line` carrying only closed B-4 keys. Cite the green `egress-chain-measure.yml` run URL on PR-3c's head in the PR body.

### 5. DSAR, Lockstep Legal Docs, B-11 Notice, PA-43, Standalone LIA & DPIA Memo §16 (`L-3c-1`–`L-3c-8`)

- `apps/web-platform/server/dsar-export-allowlist.ts`: add `credential_broker_b1_personnel: { ownerField: "user_id", article: "15" }` and `credential_broker_b11_notices: { ownerField: "user_id", article: "15" }` to `DSAR_TABLE_ALLOWLIST`; add `credential_broker_b1_workspaces` to `DSAR_TABLE_EXCLUSIONS` with >20-char rationale.
- `apps/web-platform/server/dsar-export.ts`: add explicit `service.from("credential_broker_b1_personnel").select("user_id, added_at").eq("user_id", expectedUserId)` and `service.from("credential_broker_b11_notices").select("user_id, workspace_id, notice_version, recorded_at, member_left_at").eq("user_id", expectedUserId)` chains with `assertReadScope`, abort checks, and fail-loud error handling.
- `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`: versioned (`notice_version: "b11-v1"`), CLO-reviewed internal notice giving complete L.1222-4 prior information (decryption scope, exact memo §2/B-4/§15-item-4 fields, non-monitoring/non-evaluation covenant, R6 stale-toggle caveat) AND GDPR Art. 13 information for BOTH stores.
- `knowledge-base/legal/article-30-register.md`: add **Processing Activity 43** (conditioned in-cell on first row written, describing the B-1 and B-11 stores ONLY; PA-2/8/37/38 untouched) and **Register Maintenance item 20**.
- `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`: standalone Art. 6(1)(f) LIA for both stores (conditioned on merge / first row).
- Lockstep legal updates (CLO `L-3c-1` narrow Gate A-4 exception preserving ADR-311 Decision 6 — stores only, conditioned on first row, zero claim that credential brokering is live, `TC_VERSION` stays `2.6.2`):
  - `docs/legal/privacy-policy.md` (+ mirror): §4.19, §7 retention bullet, Last Updated note.
  - `docs/legal/gdpr-policy.md` (+ mirror): §3.21 (pointing to PA-43 LIA), §5.3 Art. 15 export bullet (§9 untouched).
  - `docs/legal/data-protection-disclosure.md` (+ mirror): §2.3(am), §5.3(a), §10.3(m).
  - `knowledge-base/legal/compliance-posture.md`: dated merge-conditioned header + Active Compliance Items entry.
  - `apps/web-platform/lib/legal/legal-doc-shas.ts`: re-pin all three edited legal doc SHAs.
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`: append **Section 16** (frontmatter `addendum_2026_12_15`, conditioned on PR `#13948` merge) + `Superseded` marker under §15 item 13 recording expanded `B1_REFUSAL_CONDITIONS`, `channel-dep-failed`, `channel-in-flight-cap`/`in_flight_cap_hits`, item 13(a)/(b) discharge, PA-43, and the narrow Gate A-4 exception.

### 6. Sentry `egress-chain-refused` Alert, Runbook, ADR-325 & C4 (`T5`, `T7`)

- `apps/web-platform/infra/sentry/issue-alerts.tf`: add `sentry_alert.egress_chain_refused` (`frequency_minutes = 54`, `trigger_conditions = []`, single `all` group: `feature eq egress-chain`, `op eq chain-refused`, `stage in mint-failed,spawn-failed`), update header count comment.
- `apps/web-platform/infra/sentry/alert-reference.json` & `apps/web-platform/infra/sentry/README.md`: add rule entry and update totals (`68 -> 69` total, `67 -> 68` in `issue-alerts.tf`).
- `apps/web-platform/test/sentry-egress-chain-refused-alert-op-contract.test.ts`: full op-contract + negative controls.
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`: promote `chain-refused` (`mint-failed`/`spawn-failed`) into the alert table and add dedicated `## egress-chain-refused` triage section.
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`: append dated PR-3c amendment (status remains `adopting` until B-2).
- `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}`: update stale `"until PR-3c"` descriptions, add dispatcher -> Supabase B-1/B-11 read edge, update `egressChainFlagOn` dynamic view, regenerate `model.likec4.json`.

---

## Implementation Phases

### Phase 1 — Migration `202`, Verify Script, RLS/TOM-4 Posture & Art. 17 / DSAR Plumbing
- Write failing migration/schema/DSAR/TOM-4 tests first (`202-credential-broker-b1-b11-stores.test.ts`, `dsar-allowlist-completeness`, `dsar-worker-per-row-where`, `account-delete` step 5.17 test).
- Author `202_credential_broker_b1_b11_stores.sql`, `.down.sql`, and `supabase/verify/202_credential_broker_b1_b11_stores.sql`.
- Update `dsar-export-allowlist.ts`, `dsar-export.ts`, `account-delete.ts` (step 5.17), `scripts/check-tom4-rls-posture.sh` (`NOT_CUSTOMER_DATA`), and `apps/web-platform/test/rls-fuzz/targets.ts` (`EXCLUDED_ISOLATION`).
- Add live-DB `test/rls-fuzz/credential-broker-b1-b11.integration.test.ts` (testing RLS deny for `anon`/`authenticated`, `service_role` SELECT-only, RPC admission 0-member/non-personnel/notice-missing/repo-not-allowlisted/happy-path, B-11 retention 3-step sweep including rejoin & workspace de-list, and Art. 17 erasure cascade + solo workspace cleanup) and wire its non-skipped pass floor into `.github/workflows/rls-authz-fuzz.yml`.

### Phase 2 — Versioned B-11 Notice, `b1-notice-version.ts`, `b1-store.ts` & Async `b1-seam.ts`
- Write `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md` (`notice_version: "b11-v1"`) and `server/credential-broker/b1-notice-version.ts` + CI parity test `test/credential-broker/b11-notice-version.test.ts`.
- Write failing tests for `b1-store.ts` and async `b1-seam.ts` (including Guard 12 / AC-L10 anti-stub AST scans and zero-DB-read A-1 dormancy tests).
- Implement `server/credential-broker/b1-store.ts` (add to `.service-role-allowlist`) and update `server/credential-broker/b1-seam.ts` (closed 7-member `B1_REFUSAL_CONDITIONS`, async `b1Admit` & `resolveBrokerPosture`) + `cc-dispatcher.ts` (`await resolveBrokerPosture(...)`).

### Phase 3 — Production `channelDepsFactory`, Vend Card Emission & `egress-chain.ts` Hardening
- Write failing tests covering L28(b) `listLive` binding+tool filter, L31(a) `audit.*` `session` overwrite, S-F4/L31(b) dispatcher canonicalization + allowlist repository check + exact-object card emission (`agentWaiting: false`, fail-closed `viewerRole`, live `consumed` status frame), R6 per-dep deadlines + `channel-dep-failed` reporting, `resolveWebEgressStrict` anti-latching, and S-F4/L31(c) `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`.
- Implement `vend-create.ts` (`createVendApprovalRequestForDispatch` + `allowedRepositories`), `server/approval/vend-card-emit.ts`, `server/credential-broker/channel-deps.ts` (add to `.service-role-allowlist`), `server/egress-chain.ts` (in-flight cap + per-stage `chain-refused` fingerprint), and wire `channelDepsFactory` in `server/cc-dispatcher.ts`.
- Update structural pins in `test/approval/render-sink-scan.test.ts` and `test/credential-broker/dark-boundary.test.ts`; verify `decide-boundary.test.ts` and `transport-boundary.test.ts` stay green.

### Phase 4 — Gate B-3 Item 13(a) & 13(b) Verification
- Add unit pin in `test/egress-chain.test.ts` for zero `--heapsnapshot-*`/`--report-*`/`--diagnostic-report*` flags and `HOOK_ENV_KEYS` excluding `NODE_OPTIONS` (complementing existing `core-dump-limits` row).
- Add `ROWS["b3-real-output-scrub"]` to `MAIN_ROWS` in `apps/web-platform/test/infra/egress-chain/session-rows.ts` driving real `iron-proxy` output (allowlisted read, off-allowlist refusal, upstream error) through `pipeScrubbedLines` + `server/logger.ts`.

### Phase 5 — Sentry `egress-chain-refused` Alert & Runbook (`#13946` item 6)
- Write `test/sentry-egress-chain-refused-alert-op-contract.test.ts` first (RED).
- Update `apps/web-platform/infra/sentry/issue-alerts.tf` (`frequency_minutes = 54`), `alert-reference.json`, `apps/web-platform/infra/sentry/README.md`, and `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`.

### Phase 6 — Legal Corpus Lockstep, PA-43, Standalone LIA & DPIA Memo §16
- Add `PA-43` and Register Maintenance item `20` to `knowledge-base/legal/article-30-register.md`.
- Author `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`.
- Apply narrow Gate A-4 lockstep edits to `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, Eleventy mirrors under `plugins/soleur/docs/pages/legal/`, `knowledge-base/legal/compliance-posture.md`, and re-pin `apps/web-platform/lib/legal/legal-doc-shas.ts` (`TC_VERSION` stays `2.6.2`).
- Append Section 16 + §15 item 13 marker to `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`.
- Run all five legal CI lints locally (`lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `check-tc-document-sha.sh`, `lint-legal-registers.sh`, `legal-doc-consistency.test.ts`).

### Phase 7 — ADR-325 Amendment, C4 Refresh & Counsel Review Attestation
- Append dated PR-3c amendment to `ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`.
- Update `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4}`, regenerate `model.likec4.json`, and run `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`.
- Run CLO Counsel Review Attestation (`knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3c.md`) on the reviewed head before removing draft status, verify `egress-chain-measure.yml` green run URL, and stop at `Operator-authorizes: merging PR-3c`.

---

## Files to Create

- `apps/web-platform/supabase/migrations/202_credential_broker_b1_b11_stores.sql`
- `apps/web-platform/supabase/migrations/202_credential_broker_b1_b11_stores.down.sql`
- `apps/web-platform/supabase/verify/202_credential_broker_b1_b11_stores.sql`
- `apps/web-platform/server/credential-broker/b1-notice-version.ts`
- `apps/web-platform/server/credential-broker/b1-store.ts`
- `apps/web-platform/server/credential-broker/channel-deps.ts`
- `apps/web-platform/server/approval/vend-card-emit.ts`
- `apps/web-platform/test/supabase-migrations/202-credential-broker-b1-b11-stores.test.ts`
- `apps/web-platform/test/rls-fuzz/credential-broker-b1-b11.integration.test.ts`
- `apps/web-platform/test/credential-broker/b11-notice-version.test.ts`
- `apps/web-platform/test/credential-broker/b1-store.test.ts`
- `apps/web-platform/test/credential-broker/channel-deps.test.ts`
- `apps/web-platform/test/approval/vend-card-emit.test.ts`
- `apps/web-platform/test/sentry-egress-chain-refused-alert-op-contract.test.ts`
- `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`
- `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`
- `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3c.md`

## Files to Edit

- `apps/web-platform/server/credential-broker/b1-seam.ts`
- `apps/web-platform/server/credential-broker/vend-create.ts`
- `apps/web-platform/server/egress-chain.ts`
- `apps/web-platform/server/cc-dispatcher.ts`
- `apps/web-platform/server/dsar-export-allowlist.ts`
- `apps/web-platform/server/dsar-export.ts`
- `apps/web-platform/server/account-delete.ts`
- `apps/web-platform/.service-role-allowlist`
- `apps/web-platform/infra/sentry/issue-alerts.tf`
- `apps/web-platform/infra/sentry/alert-reference.json`
- `apps/web-platform/infra/sentry/README.md`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`
- `apps/web-platform/test/credential-broker/b1-seam.test.ts`
- `apps/web-platform/test/credential-broker/dark-boundary.test.ts`
- `apps/web-platform/test/egress-chain.test.ts`
- `apps/web-platform/test/approval/render-sink-scan.test.ts`
- `apps/web-platform/test/rls-fuzz/targets.ts`
- `apps/web-platform/test/infra/egress-chain/session-rows.ts`
- `.github/workflows/rls-authz-fuzz.yml`
- `scripts/check-tom4-rls-posture.sh`
- `docs/legal/privacy-policy.md`
- `docs/legal/gdpr-policy.md`
- `docs/legal/data-protection-disclosure.md`
- `plugins/soleur/docs/pages/legal/privacy-policy.md`
- `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`
- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json`

---

## User-Brand Impact

- **If this lands broken, the user experiences:**
  1. **Live at merge (flag 0):** Any user requesting a self-serve Art. 15 DSAR data export (`POST /api/account/export`) fails if `service_role` lacks `SELECT` on the two newly allowlisted tables, or an account deletion (`DELETE /api/account`) fails if step `5.17` / FK cascades break. (Explicit live-at-merge surface declared per CPO `C-1` / PR-3b2 CPO `Q4` precedent.)
  2. **Armed at flag-on:** A misconfigured `b1Admit` failing open admits a non-Jikigai workspace into TLS-terminating MITM without a full Art. 35 DPIA or notice; a broken `channelDepsFactory` drops pending vend approval cards, falsely latches `web-off` on a transient DB blip, or silently breaks GitHub writes; an unalerted `chain-refused` hides `mint-failed`/`spawn-failed` outages.
- **If this leaks, the user's data / workflow is exposed via:** (1) cross-conversation or non-vend approval rows leaking to a compromised hook via an unscoped `listLive`; (2) a forged `session` field corrupting accountability records in `audit.vended`/`audit.refused`; (3) an out-of-allowlist repository smuggled through `createVend`; (4) a member `user_id` or repository name leaking into `chain-refused` Sentry tags/extra; or (5) a non-Jikigai user's GitHub traffic decrypted if B-1 fails open.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single non-Jikigai workspace admitted to TLS-terminating interception, a single cross-conversation approval leak, or a broken Art. 15 DSAR export affecting any account holder is an immediate trust and regulatory incident.
- **CPO sign-off (`requires_cpo_signoff: true`):** **APPROVED WITH BINDING CONDITIONS** by CPO agent on 2026-12-15 (`P-3c-1`–`P-3c-3`; recorded in `decision-challenges.md`). `soleur:engineering:review:user-impact-reviewer` will run at review time.

---

## Observability

```yaml
liveness_signal:
  what: "Sentry issue alert egress-chain-refused on mint-failed and spawn-failed stages (plus existing egress-chain-dead, credential-vend-refused, approval-vend-unshown alerts) and daily pg_cron job credential_broker_b11_retention_purge"
  cadence: "per-event (Sentry alerts, frequency_minutes = 54) and daily at 04:00 UTC (pg_cron B-11 retention sweep)"
  alert_target: "issue_owners -> ActiveMembers email via Sentry workflow alert"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf (resource sentry_alert.egress_chain_refused) and apps/web-platform/supabase/migrations/202_credential_broker_b1_b11_stores.sql"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (feature: egress-chain, ops: chain-refused, channel-dep-failed; feature: account-delete for Art. 17 step 5.17; feature: approval-queue for vend card notifyFailed)"
  fail_loud: "chain-refused (mint-failed, spawn-failed) pages via egress-chain-refused; b1-refused records closed-set condition without paging; channel-dep-failed reports closed-set (request, code) debounced; channel-in-flight-cap logs warn + end-line count; DSAR/account-delete throw fail-loud errors"

failure_modes:
  - mode: "B-1 store absent, unreadable, or timed out at cold dispatch (cc-dispatcher.ts)"
    detection: "In-surface emitter reportEgressChainRefused emits Sentry feature:egress-chain op:chain-refused tag stage:b1-refused with extra {conversationId, workspaceId, condition} discriminating store-absent vs store-unreadable vs policy conditions"
    alert_route: "Sentry issue (non-paging by design; visible via sentry-issue-read.md query op:chain-refused)"
  - mode: "Scoped token mint or egress chain spawn fails for a B-1-admitted session (cc-dispatcher.ts / egress-chain.ts)"
    detection: "In-surface emitter reportEgressChainRefused emits Sentry feature:egress-chain op:chain-refused with tag stage:mint-failed or stage:spawn-failed, per-stage fingerprint [egress-chain-refused, stage], and pre-spawn extra.step or Better Stack warn spawn-step-failed"
    alert_route: "Sentry issue alert egress-chain-refused (frequency_minutes = 54) -> issue_owners email"
  - mode: "Channel dep (readFlag, readWebAccess, listLive, consume, createVend) rejects or hangs on the socketpair"
    detection: "In-surface channel-deps.ts emits debounced Sentry feature:egress-chain op:channel-dep-failed with closed-set tags {request, code} for non-timeout failures and createVend RPC timeouts (code: create-timeout); egress-chain.ts emits Better Stack warn op:channel-dep-timeout at HOOK_SIDE_DEADLINE_MS and end-line dep_timeouts counts"
    alert_route: "Sentry issue (channel-dep-failed) + Better Stack warn (channel-dep-timeout) + existing credential-vend-refused alert"
  - mode: "Compromised or bursty hook exceeds socketpair concurrency cap (64 in-flight requests)"
    detection: "In-surface egress-chain.ts onHookMessage emits Better Stack warn feature:egress-chain op:channel-in-flight-cap with {session, generation, cap} and counts subsequent hits in in_flight_cap_hits on chain end line"
    alert_route: "Better Stack warn log (triage via credential-broker-alerts.md)"
  - mode: "DSAR export fails reading credential_broker_b1_personnel or credential_broker_b11_notices"
    detection: "dsar-export.ts throws fail-loud DB error, marks dsar_export_jobs failed, and reports existing dsar-export Sentry error"
    alert_route: "Existing DSAR export Sentry alert -> issue_owners email"

logs:
  where: "App container journald (host-local, Storage=persistent, SystemMaxUse=1G) + Better Stack Logs via Vector app_container_warn_filter (warn level and above)"
  retention: "Host journald capacity-bounded (1 GB); Better Stack Logs 90 days; Sentry events 90 days"

discoverability_test:
  command: "grep -c 'egress_chain_refused' apps/web-platform/infra/sentry/issue-alerts.tf"
  expected_output: "1"
```

---

## Encryption Posture

```yaml
at_rest:
  - store: "supabase.prd (tables public.credential_broker_b1_workspaces, public.credential_broker_b1_personnel, public.credential_broker_b11_notices)"
    mechanism: "provider-managed:supabase-postgres-aes256"
    evidence: "Supabase encrypts Postgres data at rest with AES-256 (Supabase security documentation; https://supabase.com/docs/guides/security; retrieved_on: 2026-07-24; mirrored in scripts/encryption-posture-ledger.json store supabase.prd)"
    defends_against: "physical-media compromise of the managed Postgres storage"
    does_not_defend: "a leaked service-role key, an RLS bypass, or any query via a legitimate connection; the encryption key is provider-managed"
    disclosed_as: "docs/legal/data-protection-disclosure.md §2.3(am)"
    live_verification: "unavailable:named SOC 2 attestation formalization pending; tracked #6911"

in_transit:
  - connection: "web-platform server (b1-store.ts, channel-deps.ts, dsar-export.ts, account-delete.ts) -> Supabase Postgres/PostgREST"
    enforced_at: "apps/web-platform/lib/supabase/service.ts"
    tls: "https (Supabase REST) / TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a leaked service-role key; TLS protects the transport channel, not credential misuse"
    disclosed_as: "docs/legal/data-protection-disclosure.md §2.3(am)"
  - connection: "web-platform dispatcher (egress-chain.ts) <-> per-session hook (infra/egress-hook.mjs)"
    enforced_at: "apps/web-platform/server/egress-chain.ts (stdio fd-3 kernel pipe pair inside the same container/host, never crossing a network)"
    tls: "none — kernel anonymous pipe (stdio[3]) between parent dispatcher and child hook in same OS user namespace; zero network transit"
    cert_verification: "on"
    does_not_defend: "compromise of the dispatcher OS user (accepted residual DPIA §8 R1); mTLS on hook.sock separately protects injector <-> hook"
    disclosed_as: "not-publicly-claimed"
```

---

## Task Design

Migration `202_credential_broker_b1_b11_stores.sql` introduces one new `pg_cron` scheduled job (`cron.schedule` trigger per `task-design-gate.md`):

```yaml
tasks:
  - task: "credential_broker_b11_retention_purge"
    trigger: "pg_cron daily schedule '0 4 * * *' (04:00 UTC) invoking public.purge_credential_broker_b11_notices()"
    services: "reads public.workspace_members and public.credential_broker_b1_workspaces; updates member_left_at and deletes expired rows in public.credential_broker_b11_notices"
    next: "nothing (terminal retention purge returning deleted row count)"
    human_reentry: "Operator can inspect pg_cron cron.job_run_details, pause via SELECT cron.unschedule('credential_broker_b11_retention_purge'), or invoke SELECT public.purge_credential_broker_b11_notices() manually via service_role/postgres"
    dedupe: "Idempotent SQL set-based reconciliation and deletion keyed on (user_id, workspace_id) primary key + member_left_at IS NOT NULL AND member_left_at <= now() - interval '2 years' predicate; re-running twice in one day deletes 0 extra rows and preserves active members by re-checking live workspace_members join"
    source_dedupe: "not a ticket source"
```

---

## Guard Contract

### Guard 1 — B-1 Anti-Stub & Single Production Spawn Chokepoint (Guard 12 / AC-L10)

**Property.** No production code path can admit a session without the live Postgres B-1/B-11 RPC returning `{ admit: true }`, and no production code path can invoke `spawnEgressChain` except `b1-seam.ts:startBrokerChain` behind a single-use `WeakSet` admission issued by `resolveBrokerPosture`.

**Assembly.** Full tracked production file walk under `apps/web-platform/` (`.ts/.tsx/.mts/.cts/.js/.jsx/.mjs/.cjs`, excluding test paths) parsed via TypeScript AST (`b1-seam.test.ts`), inspecting both the `spawnEgressChain` call chokepoint and the `b1-seam.ts` + `b1-store.ts` ASTs for any env/global/stub bypass or unguarded `admit: true` literal.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a `process.env.ALLOW_B1_STUB` or `globalThis.__b1Stub` branch returning `{ admit: true }` in `b1-seam.ts` or `b1-store.ts` | RED |
| 2 | Narrow the production file walk so it scans 0 files (or only `cc-dispatcher.ts`) and misses `b1-seam.ts` | RED |
| 3 | Add a second `spawnEgressChain(...)` call in `b1-seam.ts` or another production file after the compliant first call | RED |
| 4 | Remove `admissions.has(admission)` or `admissions.delete(admission)` from `startBrokerChain`, or make `readB1Admission` return `{ admit: true }` on RPC error `PGRST202` | RED |

### Guard 2 — Channel Deps Isolation, `session` Overwrite & Canonical Card Parity (CLO L28(b), L31(a), L31(b), S-F4)

**Property.** Production `channelDepsFactory` binds `listLive` exclusively to `binding.conversationId` + `CREDENTIAL_VEND_TOOL`, overwrites `session` from `binding.conversationId` on every `audit.vended`/`audit.refused` before `safeVendFields`, rejects out-of-allowlist `createVend` repositories, and renders the Owner's approval card exclusively from the exact canonicalized action object hashed for `create_vend_approval_request`.

**Assembly.** Structural + behavioral test suite (`channel-deps.test.ts`, `vend-card-emit.test.ts`) paired with the AST sink scanner (`test/approval/render-sink-scan.test.ts`) and dark-boundary scanner (`test/credential-broker/dark-boundary.test.ts`) over all tracked production files under `server/`, `app/`, `lib/`, `components/`, and `hooks/`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `tool_name === CREDENTIAL_VEND_TOOL` or `conversation_id === binding.conversationId` filter in `channel-deps.ts` `listLive` | RED |
| 2 | Reverse spread order to `{ session: binding.conversationId, ...fields }` in `audit.vended` or `audit.refused` so a hook-sent foreign UUID survives | RED |
| 3 | Add a second uncounted `renderApprovalView(...)` or `approvalRequestFrame(...)` call in `channel-deps.ts` or another file after the compliant call in `vend-card-emit.ts` | RED |
| 4 | Pass a `createVend` request whose `repository` is outside `admission.scope.repositories` or drop the `FILES_FLOOR` / conservation check so the sink scanner walks 0 files | RED |

### Guard 3 — DSAR Allowlist Completeness, Per-Row WHERE & TOM-4 RLS Posture

**Property.** Every user-FK or workspace-FK table added in migration `202` is classified in `DSAR_TABLE_ALLOWLIST` or `DSAR_TABLE_EXCLUSIONS`, every allowlisted table is queried in `dsar-export.ts` with `.eq("user_id", expectedUserId)` + `assertReadScope` and holds `service_role` `SELECT` only, and zero `anon`/`authenticated` table privileges or RLS policies exist.

**Assembly.** Static migration + worker parsers (`dsar-allowlist-completeness.test.ts`, `dsar-worker-per-row-where.test.ts`), TOM-4 posture verifier (`scripts/check-tom4-rls-posture.sh`), live-DB verify script (`supabase/verify/202_credential_broker_b1_b11_stores.sql`), and live-DB fuzz suite (`test/rls-fuzz/credential-broker-b1-b11.integration.test.ts`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Omit `credential_broker_b1_personnel`, `credential_broker_b11_notices`, or `credential_broker_b1_workspaces` from both `DSAR_TABLE_ALLOWLIST` and `DSAR_TABLE_EXCLUSIONS` | RED |
| 2 | Drop `.eq("user_id", expectedUserId)` on the second allowlisted table (`credential_broker_b11_notices`) in `dsar-export.ts` while leaving the first compliant | RED |
| 3 | Revoke `SELECT` from `service_role` on `credential_broker_b1_personnel`, or grant `SELECT` to `authenticated`, or add `FORCE ROW LEVEL SECURITY` in migration `202` | RED |
| 4 | Skip the live-DB `rls-fuzz` test suite (`numPassedTests == 0` / pending) in `.github/workflows/rls-authz-fuzz.yml` | RED |

### Guard 4 — Sentry `egress-chain-refused` Op-Contract & Alert Parity (`#13946` item 6)

**Property.** `reportEgressChainRefused` emits `feature: "egress-chain"`, `op: "chain-refused"`, tag `stage`, and `fingerprint: ["egress-chain-refused", stage]` with a literal `null` first arg, and `sentry_alert.egress_chain_refused` in `issue-alerts.tf` + `alert-reference.json` routes `mint-failed` and `spawn-failed` only (never `b1-refused`) at root-wide unique `frequency_minutes = 54` with `trigger_conditions = []`.

**Assembly.** Cross-artifact contract test `apps/web-platform/test/sentry-egress-chain-refused-alert-op-contract.test.ts` parsing `server/egress-chain.ts`, all `apps/web-platform/infra/sentry/*.tf`, and `alert-reference.json`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Feed an empty `.tf` string (dispatch/parse vacuity check) or change `trigger_conditions` to lifecycle-only (`first_seen_event`) | RED |
| 2 | Include `b1-refused` in or drop `spawn-failed` from the `stage` `in` filter, or remove `fingerprint: ["egress-chain-refused", stage]` from `reportEgressChainRefused` | RED |
| 3 | Add a second `sentry_alert` sharing `frequency_minutes = 54` in any `apps/web-platform/infra/sentry/*.tf` file, or drift `alert-reference.json` from `issue-alerts.tf` | RED |

### Guard 5 — B-11 Notice Version Pin & Gate B-3 Real-Output Scrub (`AC-L10`, Memo §15 item 13(a)/(b))

**Property.** `B11_NOTICE_VERSION` in code equals the YAML frontmatter `notice_version` of the committed B-11 notice document under `knowledge-base/legal/notices/`, and real `iron-proxy` output traversing `pipeScrubbedLines` + `server/logger.ts` emits at least one scrubbed `child-line` with zero path/query/token leakage while both hook and injector run with `RLIMIT_CORE = 0` and zero heap/diagnostic flags.

**Assembly.** `test/credential-broker/b11-notice-version.test.ts`, `test/egress-chain.test.ts`, and `test/infra/egress-chain/session-rows.ts` (`ROWS["b3-real-output-scrub"]` + `ROWS["core-dump-limits"]`, executed by `.github/workflows/egress-chain-measure.yml`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Bump `notice_version` in `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md` without updating `B11_NOTICE_VERSION` in `b1-notice-version.ts` | RED |
| 2 | Have the logger tap in `ROWS["b3-real-output-scrub"]` capture 0 `child-line` records (vacuity check) | RED |
| 3 | Pass a second request carrying an upstream error with `B3REALPATH...`/`B3REALQUERY...` through an unscrubbed `log.warn` line after a clean first request | RED |
| 4 | Add `--heapsnapshot-signal=SIGUSR2` to hook argv or remove `--core=0` from `PRLIMIT_BIN` args in `egress-chain.ts` | RED |

---

## Architecture Decision (ADR/C4)

### ADR
- **Amend `ADR-325`** (`knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`) by appending `## Amendment — 2026-12-15 (#11637, PR-3c): B-1/B-11 stores, production channel deps, and vend card emission` (`status: adopting` retained until Gate B-2 production measurement passes; CTO `T7`). No new ADR ordinal is claimed.

### C4 views
All three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read in full and `plugins/soleur/test/c4-count-parity.test.sh` ran green (`13/13`):
- **External human actors checked:** `founder` (workspace Owner / Jikigai operator — already modeled), no new external customer actor (State B is internal Jikigai personnel only).
- **External systems checked:** `github`, `sentry`, `betterstack`, `flagsmith`, `resend`, `pushService` — all already modeled; no new external system or sub-processor.
- **Containers/stores & relationships changing:**
  - `model.c4`: update `egressForwarder`, `egressInjector`, and `egressHook` descriptions to remove stale `"the B-1 seam refuses every chain until PR-3c"` / `"dark until the flag and PR-3c"` phrasing and record PR-3c's B-1/B-11 stores, production `channelDepsFactory` (`MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`), and `vend-card-emit.ts`; add/update the `platform.webapp.api -> platform.infra.supabase` edge description to note the B-1/B-11 admission RPC and Art. 15 DSAR read (still dark at merge with `FLAG_CREDENTIAL_BROKER=0` and empty tables).
  - `views.c4`: update `dynamic view egressChainFlagOn` to include the cold-dispatch B-1/B-11 admission check prior to chain spawn and `createVend` -> approval card emission.
  - Regenerate `model.likec4.json` and verify `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh` all pass.

### Sequencing
- All ADR-325 and C4 updates land in PR-3c itself (Phase 7), never deferred.

---

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Security & Data-Integrity, Product (CPO — `requires_cpo_signoff: true`; UI gate `NONE`)

### Engineering (CTO)
**Status:** reviewed
**Assessment:** Binding rulings `T1`–`T7` issued on 2026-12-15 (`decision-challenges.md`): migration `202` schema/RPCs/trigger+`pg_cron` retention, async `b1Admit` + `b1-store.ts` + `b1-notice-version.ts` + Guard 12 AST scans, `channel-deps.ts` + `vend-card-emit.ts` + `resolveWebEgressStrict` + `createVendApprovalRequestForDispatch`, `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`, Sentry `egress-chain-refused` (`frequency_minutes = 54`, `match = "in"`, per-stage fingerprint), Gate B-3 item 13(a)/(b) merge-condition tests, and ADR-325 + C4 updates.

### Legal (CLO)
**Status:** reviewed
**Assessment:** Binding rulings `L-3c-1`–`L-3c-8` issued on 2026-12-15 (`decision-challenges.md`): Art. 15-only `DSAR_TABLE_ALLOWLIST` with `service_role` `SELECT`; narrow Gate A-4 exception for `enforce-legal-lockstep` preserving ADR-311 Decision 6 (stores only, conditioned on first row, zero broker-live claims, `TC_VERSION` stays `2.6.2`, `LEGAL_DOC_SHAS` re-pinned); `PA-43` + Register Maintenance item `20`; standalone Art. 6(1)(f) LIA in-PR; versioned B-11 notice `b11-v1` at `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`; L.1471-1 2-year retention + immediate Art. 17 cascade; memo §15 item 13(a)/(b) as mandatory merge conditions; DPIA memo §16 addendum; `Operator-authorizes: merging PR-3c` hold + CLO Counsel Review Attestation before merge.

### Security & Data-Integrity
**Status:** reviewed
**Assessment:** Identified and mitigated 5 P0/P1 traps (`S-3c-1`–`S-3c-4` in `decision-challenges.md`): 0-member vacuous truth + requester membership in admission RPC, normalized repository `CHECK` validation, `createVend` `allowedRepositories` check, `resolveWebEgressStrict` anti-latching, solo-workspace `b1_workspaces` Art. 17 cleanup, 3-step B-11 retention reconciliation handling workspace de-list/rejoin, and per-stage `chain-refused` fingerprint.

### Product/UX Gate
**Tier:** none (`requires_cpo_signoff: true` satisfied via CPO plan-time sign-off `P-3c-1`–`P-3c-3`)
**Decision:** reviewed — CPO plan-time sign-off GRANTED WITH BINDING CONDITIONS (`C-1`–`C-4`, `P-3c-2` invariants 1–5)
**Agents invoked:** `soleur:product:cpo`
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface — verified against `ui-surface-terms.md`; zero `.tsx`/page/layout/component/copy-deck files touched; `wg-ui-feature-requires-pen-wireframe` does not fire)

---

## Open Code-Review Overlap

Queried `gh issue list --label code-review --state open --limit 200` against all candidate paths in `## Files to Edit` / `## Files to Create`. Six matches returned:

- **`#13887` (consolidate import-graph walkers onto `test/helpers/ts-import-graph.ts`)** — **Acknowledge:** distinct test-infra refactor touching multiple suites; PR-3c keeps `b1-seam.test.ts` and `render-sink-scan.test.ts` consistent with their current walkers so PR-3c stays focused on broker B-1/B-11 and channel deps.
- **`#11825` (harden `extractTfMonitorNames()` parse + self-pinning arm)** — **Acknowledge:** concerns cron-monitor drift guards; PR-3c adds an issue alert (`egress_chain_refused`) in `issue-alerts.tf` with its own op-contract test and does not touch cron monitors.
- **`#4254` (template_id NOT NULL fixture drift in tenant-iso suites)** — **Acknowledge:** unrelated legacy fixture issue on `template_authorizations`; PR-3c adds its own new RLS-fuzz suite and does not touch `template_authorizations`.
- **`#3820` (safe-bash allowlist for KB exploration)** — **Acknowledge:** unrelated CLI Bash allowlist concern; does not overlap PR-3c's credential broker scope.
- **`#3243` (decompose `cc-dispatcher.ts` into focused modules)** — **Acknowledge:** PR-3c makes only two targeted wiring edits in `cc-dispatcher.ts` (`await resolveBrokerPosture` and passing `channelDepsFactory`), keeping all new broker logic cleanly separated in `b1-store.ts`, `channel-deps.ts`, and `vend-card-emit.ts`.
- **`#3242` (`tool_use` WS event lacks raw name field)** — **Acknowledge:** unrelated `tool_use` WS payload concern; PR-3c emits only `approval_request` and `approval_status` frames via `approvalRequestFrame`.

---

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[plan draft] B-1 lists: the per-org list and the server-side Jikigai personnel list the session-start check reads; with them present the seam passes for listed sessions and still refuses when a list is absent or unreadable (P14)." | Phases 1–2 / `202_credential_broker_b1_b11_stores.sql`, `b1-store.ts`, `b1-seam.ts` / AC-C1 | mapped |
| 2 | "[plan draft] B-11 notice record store." + "[AC-L10] The B-11 notice is versioned, CLO-reviewed text under `knowledge-base/legal/` that also gives Art. 13 information for both stores, and the store keeps only the version." | Phases 1–2 / `credential_broker_b11_notices`, `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `b1-notice-version.ts` / AC-L10 | mapped |
| 3 | "[plan draft / AC-C1 / AC-L10] Data decisions for both (P15): a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR) and a DSAR allowlist decision for each; ... A new register PA (next free number), conditioned in-cell on the first row written, describes the stores only." | Phases 1, 6 / `202_*.sql`, `account-delete.ts` step 5.17, `dsar-export-allowlist.ts`, `dsar-export.ts`, `article-30-register.md` PA-43, standalone LIA, lockstep `docs/legal/**` / AC-C1, AC-L10, AC-DSAR-Lockstep | mapped |
| 4 | "[AC-L10] The CI pass-stub of the B-1 seam cannot be reached from production (test)." | Phase 2 / Guard 1 (`b1-seam.test.ts` AST + full-tree scan) / AC-L10 | mapped |
| 5 | "[PR #13948 CLO L28(b)] The production `channelDepsFactory`'s `listLive` is bound to `binding.conversationId` and returns only `credential-vend` rows (data minimisation, memo section 15 item 2). A test pins both." | Phase 3 / `channel-deps.ts`, `channel-deps.test.ts` / AC-L28b | mapped |
| 6 | "[PR #13948 CLO L31(a)] The production `channelDepsFactory`'s `audit.vended` and `audit.refused` set `session` from `binding.conversationId`, overwriting any value the hook sent, before `safeVendFields` runs. ... A test pins that a foreign conversation id sent by the hook is never emitted." | Phase 3 / `channel-deps.ts`, `channel-deps.test.ts` / AC-L31a | mapped |
| 7 | "[PR #13948 S-F4 / CLO L31(b)] Re-canonicalise `createVend.fields` on the dispatcher side before hashing, or record why the hook's canonical form is trusted. The Owner's approval card must be rendered from the same fields object the dispatcher hashes (CLO L31, state C)." | Phase 3 / `vend-create.ts` (`createVendApprovalRequestForDispatch` + `allowedRepositories`), `vend-card-emit.ts`, `channel-deps.ts` / AC-L31b | mapped |
| 8 | "[PR #13948 S-F4 / CLO L31(c)] Cap the number of in-flight requests a hook may have open on the socketpair, so a compromised hook cannot queue unbounded store calls." | Phase 3 / `egress-chain.ts` (`MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`) / AC-SF4 | mapped |
| 9 | "[PR #13948 CTO R6] The deps' `listLive`, `consume` and `createVend` answer within `CHANNEL_DEP_DEADLINE_MS`. A dep that rejects reports its own failure: the chain logs only timeouts (`channel-dep-timeout`, CTO fix-round R6)." | Phase 3 / `channel-deps.ts` (`VEND_*_DEADLINE_MS` bounds + `channel-dep-failed` reporter) / AC-SF4 | mapped |
| 10 | "[Issue #13946 item 6] Add the issue alert for `stage` in `{mint-failed, spawn-failed}` with PR-3c (#13948), with its runbook section, before the flag can go on." | Phase 5 / `egress-chain.ts` (per-stage fingerprint), `issue-alerts.tf` (`frequency_minutes = 54`), `alert-reference.json`, `infra/sentry/README.md`, `sentry-egress-chain-refused-alert-op-contract.test.ts`, `credential-broker-alerts.md` / AC-S13946 | mapped |
| 11 | "[plan draft] Merging PR-3c needs its own operator hold: `Operator-authorizes: merging PR-3c` (new personal-data stores reach prd)." | `## Operator Holds & Merge Conditions` / `decision-challenges.md` `H-3c-1` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `202_credential_broker_b1_b11_stores.sql`, `.down.sql`, `verify/202_*.sql`, `202-*.test.ts`, `rls-fuzz/credential-broker-b1-b11.integration.test.ts`, `rls-authz-fuzz.yml` | asks 1–3 | asked |
| `b1-notice-version.ts`, `b1-store.ts`, `b1-seam.ts`, `b11-notice-version.test.ts`, `b1-store.test.ts`, `b1-seam.test.ts` | asks 1, 2, 4 | asked |
| `channel-deps.ts`, `vend-card-emit.ts`, `vend-create.ts`, `cc-dispatcher.ts`, `egress-chain.ts`, `channel-deps.test.ts`, `vend-card-emit.test.ts`, `egress-chain.test.ts` | asks 5–9 | asked |
| `dsar-export-allowlist.ts`, `dsar-export.ts`, `account-delete.ts` | ask 3 | asked |
| `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `article-30-register.md` PA-43 | asks 2, 3 | asked |
| `issue-alerts.tf`, `alert-reference.json`, `infra/sentry/README.md`, `sentry-egress-chain-refused-alert-op-contract.test.ts`, `credential-broker-alerts.md` | ask 10 | asked |
| `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, Eleventy mirrors, `compliance-posture.md`, `legal-doc-shas.ts` | — | inferred — justification: mandatory CI `enforce-legal-lockstep` gate (`pr-quality-guards.yml`) fires whenever `dsar-export.ts`/`dsar-export-allowlist.ts` is edited; CLO `L-3c-1` narrow Gate A-4 exception keeps ADR-311 Decision 6 intact |
| `2026-12-credential-broker-b1-b11-stores-lia.md`, `2026-12-counsel-review-11637-pr3c.md`, DPIA memo §16 addendum | — | inferred — justification: CLO `L-3c-6`/`L-3c-7`/`L-3c-8` binding legal conditions for Art. 6(1)(f) stores, r3 re-screen of new ops/conditions, and `single-user incident` ship Phase 5.5 counsel attestation |
| `ROWS["b3-real-output-scrub"]` in `test/infra/egress-chain/session-rows.ts` + heap-flag unit pin | — | inferred — justification: binding merge condition under DPIA memo §15 item 13 (CLO `L-3c-5`, CTO `T6`) triggered because PR-3c makes production hook/injector spawn reachable |
| `.service-role-allowlist`, `check-tom4-rls-posture.sh`, `test/rls-fuzz/targets.ts`, `render-sink-scan.test.ts`, `dark-boundary.test.ts` | — | inferred — justification: required CI enforcement contracts that fail closed on new `createServiceClient` importers, zero-policy tables, workspace-FK tables, and approval card render sinks |
| `ADR-325` amendment + C4 `model.c4`/`views.c4`/`model.likec4.json` | — | inferred — justification: required by plan Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`, CTO `T7`) because `model.c4` currently states stale `"until PR-3c"` claims |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `docs`, `knowledge-base`, `scripts` (plus `.github` workflow line and `plugins/soleur` legal mirrors)
- Planned files: 51 (17 create, 34 edit — including 14 test/verify files and 13 lockstep legal/doc/C4 files) | Estimated changed lines: ~2,200
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — despite exceeding the numeric thresholds due to mandatory lockstep legal mirrors, verify/test files, and CI guard updates, all 7 phases form one atomic dependency unit: `dsar-export.ts` cannot merge without lockstep `docs/legal/**` (`pr-quality-guards.yml`); `b1Admit` + `channelDepsFactory` cannot merge without memo §15 item 13(a)/(b) (CLO `L-3c-5`); and splitting the DB migration from `account-delete.ts` / `dsar-export.ts` would violate AC-C1 ("wired to a caller in the same PR") and AC-L10. Single PR with one `Operator-authorizes: merging PR-3c` hold is the cleanest, safest boundary.

---

## Operator Holds & Merge Conditions

- **Standing operator hold (operator: production-mutating):** `Operator-authorizes: merging PR-3c` — required before merging PR `#13948` because new personal-data tables reach `prd`, `.service-role-allowlist` is CODEOWNERS-pinned, and Tier 1 non-T&C `docs/legal/**` disclosures update.
- **Dark-at-merge verification:** Before merge, verify read-only that `FLAG_CREDENTIAL_BROKER=0` in Doppler `soleur/dev` and `soleur/prd`, zero Flagsmith overrides exist for `credential-broker`, and migration `202` inserts zero seed rows.
- **CLO Counsel Review Attestation:** `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3c.md` signed off on the reviewed head before removing draft status (`L-3c-7`).
- **Gate B-3 measurement run:** Green `.github/workflows/egress-chain-measure.yml` run URL on PR-3c's reviewed head (covering `b3-real-output-scrub` and `core-dump-limits`) cited in the PR body (`T6`, `L-3c-5`).

---

## Acceptance Criteria

### PR-3c — Functional & Data Integrity
- [ ] **AC-C1:** `public.credential_broker_b1_workspaces`, `public.credential_broker_b1_personnel`, and `public.credential_broker_b11_notices` (migration `202` + `.down.sql` + `verify/202_*.sql`) each carry inline `-- LAWFUL_BASIS:` Art. 6(1)(f) annotations, retention metadata + automated 2-year `pg_cron` sweep (`purge_credential_broker_b11_notices`), an Art. 17 path wired into `account-delete.ts` step `5.17` (`erase_credential_broker_b1_b11_user`) plus `ON DELETE CASCADE`, and DSAR classification (`DSAR_TABLE_ALLOWLIST` with `article: "15"` + `service_role` `SELECT` for both personal-data tables; `DSAR_TABLE_EXCLUSIONS` for `b1_workspaces`). `b1Admit` passes for fully eligible listed sessions (workspace listed, >=1 member including requester, all members in `b1_personnel` with current `B11_NOTICE_VERSION` and `member_left_at IS NULL`, session repos subset of `allowed_repositories`) and refuses with closed-set `B1_REFUSAL_CONDITIONS` when any store is absent, unreadable, timed out, or fails any condition (P14, P15, T1, T2). Zero DB reads occur when broker flag or web access is off (Gate A-1).

### PR-3c — Legal Conditions
- [ ] **AC-L10:** Both personal-data stores match AC-L10 verbatim: B-1 personnel list (Art. 6(1)(f), offboarding delete RPC `remove_credential_broker_b1_personnel`, cascades on account deletion, exported in DSAR Art. 15) and B-11 notice records (Art. 6(1)(f), kept while member of a flag-on workspace + 2 years per L.1471-1 via trigger + daily `pg_cron` 3-step reconciliation, cascades on account deletion, exported in DSAR Art. 15). Article 30 register **PA-43** (conditioned in-cell on first row written, describing the stores only) + Register Maintenance item `20` + standalone LIA `2026-12-credential-broker-b1-b11-stores-lia.md` are committed. `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md` (`notice_version: "b11-v1"`) gives L.1222-4 prior information and Art. 13 information for both stores, pinned by CI to `B11_NOTICE_VERSION`; Postgres stores only the version token. Guard 1 (`b1-seam.test.ts`) proves no CI pass-stub of the B-1 seam can be reached from production.
- [ ] **AC-DSAR-Lockstep:** `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, Eleventy mirrors under `plugins/soleur/docs/pages/legal/`, `knowledge-base/legal/compliance-posture.md`, and `apps/web-platform/lib/legal/legal-doc-shas.ts` are updated in lockstep (stores only, conditioned on first row, zero broker-live claims; `TC_VERSION` stays `2.6.2`; `PUSH_DISCLOSURE`, `GH_DISCLOSURE`, DPA item 18, T&C, and GDPR Policy §9 untouched). All five legal CI checks pass. DPIA memo §16 + §15 item 13 marker and CLO Counsel Review Attestation (`2026-12-counsel-review-11637-pr3c.md`) are committed.

### PR-3c — Production `channelDepsFactory`, Socketpair & Gate B-3
- [ ] **AC-L28b:** Production `channelDepsFactory.listLive` is bound to `binding.conversationId` (and `binding.workspaceId`), returns only `CREDENTIAL_VEND_TOOL` rows projected via `projectLiveApproval`, and a unit test pins both conversation isolation and tool filtering.
- [ ] **AC-L31a:** Production `channelDepsFactory.audit.vended` and `audit.refused` overwrite `session` from `binding.conversationId` BEFORE `safeVendFields` runs, and a unit test pins that a hook-sent foreign conversation UUID is never emitted.
- [ ] **AC-L31b:** `createVend` re-canonicalizes `request.fields` on the dispatcher side via `canonicalizeVendAction` (`createVendApprovalRequestForDispatch`), enforces `admission.scope.repositories` allowlist membership before the RPC, and emits the Owner's WS `approval_request` card (`vend-card-emit.ts`, `agentWaiting: false`, fail-closed `viewerRole`, `isVerifiedRequester` + `REQUESTER_SELF`) from the EXACT canonicalized object and hash persisted to `approval_request` (plus bounded `notifyApprovalRequested` when `created && notify`, and non-blocking `approval_status: "consumed"` on successful `consume`). `render-sink-scan.test.ts`, `dark-boundary.test.ts`, `decide-boundary.test.ts`, and `transport-boundary.test.ts` all pass.
- [ ] **AC-SF4:** `egress-chain.ts` caps concurrent in-flight hook requests at `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64` (immediate `error.res` with `code: "too_many_requests"`, warn `channel-in-flight-cap`, end-line `in_flight_cap_hits`, zero extra dep calls/timers). `readWebAccess` uses `resolveWebEgressStrict` (never latches `web-off` on transient DB fault). `listLive`, `consume`, and `createVend` each answer inside `CHANNEL_DEP_DEADLINE_MS` (`VEND_*_DEADLINE_MS`) and report non-timeout failures via closed-set debounced `channel-dep-failed`.
- [ ] **AC-B3-13:** Memo §15 item 13(a) (`ROWS["b3-real-output-scrub"]` driving real `iron-proxy` output + upstream error through `pipeScrubbedLines` + `server/logger.ts` with `>= 1` `child-line` captured and zero sentinel leakage) and item 13(b) (`ROWS["core-dump-limits"]` + unit pin against `--heapsnapshot-*`/`--report-*`/`NODE_OPTIONS`) pass in CI (`egress-chain-measure.yml` run URL cited in PR body).

### PR-3c — Sentry Alert & Architecture
- [ ] **AC-S13946:** `reportEgressChainRefused` sets `fingerprint: ["egress-chain-refused", stage]`; `sentry_alert.egress_chain_refused` lands in `issue-alerts.tf` (`frequency_minutes = 54`, `trigger_conditions = []`, `feature eq egress-chain`, `op eq chain-refused`, `stage in mint-failed,spawn-failed`) with matching `alert-reference.json`, updated Sentry `README.md` totals (`69` / `68`), passing `sentry-egress-chain-refused-alert-op-contract.test.ts`, and `egress-chain-refused` triage section in `credential-broker-alerts.md`.
- [ ] **AC-ADR-C4:** `ADR-325` carries its dated PR-3c amendment; `model.c4`, `views.c4`, and regenerated `model.likec4.json` reflect PR-3c cleanly with `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `c4-count-parity.test.sh` passing.

---

## Test Scenarios

- **`[unit]` B-1 admission fail-closed & dormancy (`b1-store.test.ts`, `b1-seam.test.ts`):**
  - Given `flag.on === false` or `webEntitled === false`, when `resolveBrokerPosture` runs, then `readB1Admission` is called 0 times and posture is `off` / `web-off` / `flag-unreadable`.
  - Given `check_credential_broker_b1_admission` returns `42883`/`PGRST202`, times out at `3_000 ms`, throws, or returns an unknown condition, when `b1Admit` runs, then it returns `{ admit: false, condition: "store-absent" | "store-unreadable" }` and emits zero member IDs, repo names, or DB text.
  - Given an unlisted workspace with no repo connected, when `resolveBrokerPosture` runs with flag ON and web ON, then it refuses `b1-refused` (seam precedes scope); given a listed eligible workspace with no repo connected (`repoNotConnected: true`), then it refuses `scope-empty` with the `repoNotConnected` notice marker.
- **`[unit]` Channel deps & vend card parity (`channel-deps.test.ts`, `vend-card-emit.test.ts`, `egress-chain.test.ts`):**
  - Given `listLiveApprovals` returns mixed `github_push_branch`, foreign-conversation `credential-vend`, and same-conversation `credential-vend` rows, when `channelDeps.listLive()` runs, then only same-conversation same-workspace `credential-vend` rows projected via `projectLiveApproval` are returned.
  - Given a hook sends `audit.vended` or `audit.refused` with `session: <foreignUuid>`, when `channelDeps.audit.*` runs, then emitted pino/Sentry `session` equals `binding.conversationId` and never `<foreignUuid>`.
  - Given a hook sends `createVend` for a repository outside `admission.scope.repositories`, when `channelDeps.createVend` runs, then it returns `{ ok: false, reason: "invalid-action", subreason: "outside-allowlist" }` with 0 RPC calls and 0 WS cards.
  - Given `createVend` succeeds with `status: "pending"`, when `emitVendApprovalCardAndNotify` runs, then `approval_request` carries `agentWaiting: false`, `actionSha256` equal to the hashed action, `view` rendered from that exact `VendCanonicalAction`, `viewerRole` failing closed to `"member"`, and `notifyApprovalRequested` called iff `created && notify`; when `status === "approved"` (hash-divergence), 0 cards and 0 pushes are emitted.
  - Given `resolveWebEgressStrict` throws a DB error, when `channelDeps.readWebAccess()` runs, then `channel-dep-failed` is reported and the promise rejects (never returning `false`).
  - Given 65 concurrent requests arrive on the socketpair while 64 are pending, when the 65th arrives, then `egress-chain.ts` immediately returns `error.res` with `code: "too_many_requests"` without invoking the dep, logs `channel-in-flight-cap` once, and keeps the chain live.
- **`[integration]` Live Postgres RLS, B-1 RPC, B-11 retention & Art. 17 (`credential-broker-b1-b11.integration.test.ts`, `supabase/verify/202_*.sql`):**
  - Given `anon` or `authenticated` role, when querying or invoking any B-1/B-11 table or RPC, then Postgres denies with `42501`.
  - Given a workspace with 0 members, a non-member requester, a member missing from `b1_personnel`, a member with stale/missing B-11 notice, or an unallowlisted repo, when `check_credential_broker_b1_admission` runs, then it returns `{ admit: false, condition: <exact> }`; when all conditions hold, it returns `{ admit: true }`.
  - Given user U is in flag-on workspaces W1 and W2, leaves W1 (clock starts on W1 only), rejoins W1 before 2 years (clock clears; sweep past 2 years keeps row), or W1 is removed from `b1_workspaces` (clock starts; sweep past 2 years deletes W1 while keeping W2), when `purge_credential_broker_b11_notices()` runs, then retention obeys `L.1471-1` in every branch.
  - Given user U has rows in `b1_personnel`, `b11_notices`, and a memberless solo `b1_workspaces` row, when `deleteAccount` (`account-delete.ts`) runs, then step `5.17` + `ON DELETE CASCADE` delete all three cleanly while leaving any multi-member `b1_workspaces` row intact; and DSAR export (`dsar-export.ts`) succeeds for both 0-row non-personnel users and listed personnel users.
- **`[integration]` Gate B-3 real `iron-proxy` scrub & core limits (`egress-chain-measure.yml` `session-rows.ts`):**
  - Given a live chain driven with unique path/query sentinels across an allowlisted read, an off-allowlist refusal, and a 502/reset upstream error, when `ROWS["b3-real-output-scrub"]` and `ROWS["core-dump-limits"]` run, then `>= 1` `child-line` is captured with closed B-4 keys and zero sentinel/token leakage, and `/proc/<pid>/limits` shows `Max core file size 0 0` for both hook and injector.
