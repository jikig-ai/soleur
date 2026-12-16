# Tasks — Credential Broker PR-3c (`feat-credential-broker-pr3c-11637`)

Source plan: `knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3c-plan.md` (`Ref #11637`, draft PR `#13948`, `#13946` item 6)
Rulings: `knowledge-base/project/specs/feat-credential-broker-pr3c-11637/decision-challenges.md`

---

## Phase 1 — Migration `202`, Verify Script, RLS/TOM-4 Posture & Art. 17 / DSAR Plumbing

- [x] **1.1** Verify next free migration ordinal against freshly fetched `origin/main` (currently `202`; renumber across all PR-3c artifacts if claimed).
- [x] **1.2** Write failing unit/schema tests first in `apps/web-platform/test/supabase-migrations/202-credential-broker-b1-b11-stores.test.ts` asserting inline `-- LAWFUL_BASIS:` Art. 6(1)(f) annotations on every column, RLS enabled (never `FORCE`), zero policies, explicit `REVOKE ALL` from `PUBLIC, anon, authenticated, service_role`, `SELECT`-only `service_role` grants on `credential_broker_b1_personnel` and `credential_broker_b11_notices` (zero grants on `credential_broker_b1_workspaces`), `SECURITY DEFINER SET search_path = public, pg_temp` + `auth.uid() IS NOT NULL` guard on all RPCs, `ON DELETE CASCADE` on `user_id` FKs, zero seed rows, `^b11-v[0-9]+(\.[0-9]+)?$` CHECK, `credential_broker_repos_valid` CHECK, and `pg_cron` schedule `credential_broker_b11_retention_purge`.
- [x] **1.3** Author `apps/web-platform/supabase/migrations/202_credential_broker_b1_b11_stores.sql`:
  - Tables: `public.credential_broker_b1_workspaces`, `public.credential_broker_b1_personnel`, `public.credential_broker_b11_notices` (with partial purge index).
  - Trigger `credential_broker_b11_sync_membership` on `public.workspace_members` (`AFTER INSERT OR DELETE`).
  - RPCs: `check_credential_broker_b1_admission` (atomic 5-step check including `member_count >= 1`, `p_requester_user_id` membership, all members in `b1_personnel` + current `b11_notices`, and non-null `p_repositories <@ allowed_repositories`), `upsert_credential_broker_b1_workspace`, `remove_credential_broker_b1_workspace` (stamps `member_left_at` on de-listed workspace notices), `add_credential_broker_b1_personnel`, `remove_credential_broker_b1_personnel`, `record_credential_broker_b11_notice`, `erase_credential_broker_b1_b11_user` (deletes `b1_personnel`, `b11_notices`, and memberless solo `b1_workspaces` row), and `purge_credential_broker_b11_notices` (3-step reconciliation: clear on active rejoin/re-list, stamp on inactive, delete past 2 years when still inactive).
  - Daily `pg_cron` schedule `credential_broker_b11_retention_purge` (`0 4 * * *`).
- [x] **1.4** Author `apps/web-platform/supabase/migrations/202_credential_broker_b1_b11_stores.down.sql` (refuses non-empty tables under `lock_timeout = '5s'`, unschedules cron job, drops trigger/RPCs/tables in reverse FK order) and `apps/web-platform/supabase/verify/202_credential_broker_b1_b11_stores.sql`.
- [x] **1.5** Wire DSAR & Art. 17:
  - Update `apps/web-platform/server/dsar-export-allowlist.ts` (`credential_broker_b1_personnel` & `credential_broker_b11_notices` under `article: "15"`; `credential_broker_b1_workspaces` in `DSAR_TABLE_EXCLUSIONS`).
  - Update `apps/web-platform/server/dsar-export.ts` with explicit `service.from(...).select(...).eq("user_id", expectedUserId)` chains + `assertReadScope` + abort checks + fail-loud error handling.
  - Update `apps/web-platform/server/account-delete.ts` to add idempotent step `5.17` calling `erase_credential_broker_b1_b11_user` after step `5.16` and before step `6` (`auth.admin.deleteUser()`).
- [x] **1.6** Update CI posture gates:
  - Classify the three zero-policy tables under `NOT_CUSTOMER_DATA` in `scripts/check-tom4-rls-posture.sh`.
  - Add `credential_broker_b1_workspaces` and `credential_broker_b11_notices` to `EXCLUDED_ISOLATION` in `apps/web-platform/test/rls-fuzz/targets.ts`.
  - Add live-DB integration suite `apps/web-platform/test/rls-fuzz/credential-broker-b1-b11.integration.test.ts` (RLS deny, `service_role` SELECT-only, 0-member/non-member/non-personnel/notice-missing/repo-not-allowlisted/admit RPC rows, 3-step L.1471-1 retention sweep including rejoin & de-list, Art. 17 cascade + solo workspace cleanup, and DSAR 0-row vs listed-user export) and wire its non-skipped pass floor into `.github/workflows/rls-authz-fuzz.yml`.
- [x] **1.7** Run affected unit/script gates: `vitest run test/supabase-migrations/202-credential-broker-b1-b11-stores.test.ts test/dsar-allowlist-completeness.test.ts test/dsar-worker-per-row-where.test.ts test/dsar-export.test.ts` and `bash scripts/check-tom4-rls-posture.sh`.

---

## Phase 2 — Versioned B-11 Notice, `b1-notice-version.ts`, `b1-store.ts` & Async `b1-seam.ts`

- [x] **2.1** Author `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md` (`notice_version: "b11-v1"`, CLO-reviewed L.1222-4 prior information + exact memo §2/B-4/§15-item-4 fields + explicit non-monitoring/non-evaluation covenant + R6 stale-toggle caveat + complete GDPR Art. 13 information for both stores).
- [x] **2.2** Create `apps/web-platform/server/credential-broker/b1-notice-version.ts` (`B11_NOTICE_VERSION = "b11-v1"`) and `apps/web-platform/test/credential-broker/b11-notice-version.test.ts` pinning frontmatter `notice_version === B11_NOTICE_VERSION` and SQL CHECK regex parity.
- [x] **2.3** Write failing tests in `apps/web-platform/test/credential-broker/b1-store.test.ts` and update `apps/web-platform/test/credential-broker/b1-seam.test.ts` (async `b1Admit` / `resolveBrokerPosture`, zero DB reads on flag-off/web-off, `store-absent` on `42883`/`42P01`/`PGRST202`, `store-unreadable` on timeout/error/malformed/unknown condition, `scope-empty` `repoNotConnected` preserved for listed workspaces, and Guard 12 / AC-L10 AST anti-stub scan across `b1-seam.ts` and `b1-store.ts`).
- [x] **2.4** Implement `apps/web-platform/server/credential-broker/b1-store.ts` (`B1_ADMIT_DEADLINE_MS = 3_000`, `readB1Admission`) and add it to `apps/web-platform/.service-role-allowlist`.
- [x] **2.5** Update `apps/web-platform/server/credential-broker/b1-seam.ts` (7-member closed `B1_REFUSAL_CONDITIONS`, async 1-arg `b1Admit`, async `resolveBrokerPosture`, re-export `createBrokerChannelDepsFactory`) and update `apps/web-platform/server/cc-dispatcher.ts` to `await resolveBrokerPosture(...)`.
- [x] **2.6** Run affected tests: `vitest run test/credential-broker/b11-notice-version.test.ts test/credential-broker/b1-store.test.ts test/credential-broker/b1-seam.test.ts`.

---

## Phase 3 — Production `channelDepsFactory`, Vend Card Emission & `egress-chain.ts` Hardening

- [x] **3.1** Write failing tests first:
  - `apps/web-platform/test/credential-broker/channel-deps.test.ts`: CLO L28(b) `listLive` conversation+workspace+`CREDENTIAL_VEND_TOOL` filtering & projection; CLO L31(a) `audit.vended`/`audit.refused` `session` overwrite blocking foreign UUIDs; S-F4/L31(b) `createVend` dispatcher canonicalization, `allowedRepositories` allowlist check rejecting off-allowlist repos before RPC, single-object card emission on `status: "pending"` (and zero cards on CTO R4 `status: "approved"`), live `consumed` WS update; `resolveWebEgressStrict` rejecting on transient DB error without returning `false`; per-dep `VEND_*_DEADLINE_MS` bounds and closed-set debounced `channel-dep-failed` reporting.
  - `apps/web-platform/test/approval/vend-card-emit.test.ts`: CPO `P-3c-2` invariants (`agentWaiting: false`, fail-closed `viewerRole` -> `"member"`, `REQUESTER_SELF` behind `isVerifiedRequester`, bounded `notifyApprovalRequested` only on `created && notify`, `approval_status: "consumed"`).
  - Update `apps/web-platform/test/egress-chain.test.ts`: `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64` cap (65th gets immediate `error.res` `too_many_requests`, zero dep call, `channel-in-flight-cap` warn once, `in_flight_cap_hits` on `endCounts`, chain stays live), plus `reportEgressChainRefused` per-stage fingerprint `["egress-chain-refused", stage]`.
- [x] **3.2** Update `apps/web-platform/server/credential-broker/vend-create.ts` (`createVendApprovalRequestForDispatch` enforcing `allowedRepositories` and returning `{ outcome, canonicalAction, actionSha256 }` while `createVendApprovalRequest` remains byte-compatible).
- [x] **3.3** Implement `apps/web-platform/server/approval/vend-card-emit.ts` (`emitVendApprovalCardAndNotify`, `emitVendApprovalConsumed`) with injected `sendToClient` and zero `ws-handler`/`decide`/`createServiceClient` imports.
- [x] **3.4** Implement `apps/web-platform/server/credential-broker/channel-deps.ts` (`createBrokerChannelDepsFactory`), add it to `apps/web-platform/.service-role-allowlist`, and wire it into `startBrokerChain` in `apps/web-platform/server/cc-dispatcher.ts`.
- [x] **3.5** Update `apps/web-platform/server/egress-chain.ts` with `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64` concurrency cap + `channel-in-flight-cap`/`in_flight_cap_hits` and `fingerprint: ["egress-chain-refused", stage]` in `reportEgressChainRefused`.
- [x] **3.6** Update structural boundary pins in `apps/web-platform/test/approval/render-sink-scan.test.ts` (add `vend-card-emit.ts` exact counts + `gate-flow`-equivalent structural block) and `apps/web-platform/test/credential-broker/dark-boundary.test.ts` (`VEND` list for `channel-deps.ts` & `vend-card-emit.ts`).
- [x] **3.7** Run affected tests: `vitest run test/credential-broker/channel-deps.test.ts test/approval/vend-card-emit.test.ts test/egress-chain.test.ts test/approval/render-sink-scan.test.ts test/approval/decide-boundary.test.ts test/credential-broker/dark-boundary.test.ts test/credential-broker/transport-boundary.test.ts`.

---

## Phase 4 — Gate B-3 Item 13(a) & 13(b) Verification

- [x] **4.1** Add unit pin in `apps/web-platform/test/egress-chain.test.ts` asserting `spawnEgressChain` argv contains zero `--heapsnapshot-*`, `--report-*`, or `--diagnostic-report*` options and `HOOK_ENV_KEYS` excludes `NODE_OPTIONS` (complementing existing `ROWS["core-dump-limits"]`).
- [x] **4.2** Add `ROWS["b3-real-output-scrub"]` to `MAIN_ROWS` in `apps/web-platform/test/infra/egress-chain/session-rows.ts` tapping `server/logger.ts` at `debug` level, driving real `iron-proxy` output (allowlisted read, off-allowlist refusal, and 502/reset upstream error carrying unique path/query sentinels) through `pipeScrubbedLines`, and asserting `>= 1` `child-line` captured, closed B-4 keys only, and zero sentinel/token/stand-in leakage.
- [x] **4.3** Run `vitest run test/egress-chain.test.ts`; confirm `egress-chain-measure.yml` executes cleanly on the pushed PR head and record its green run URL for the PR body.

---

## Phase 5 — Sentry `egress-chain-refused` Alert & Runbook (`#13946` item 6)

- [x] **5.1** Re-verify `frequency_minutes = 54` is unused across all `apps/web-platform/infra/sentry/*.tf` after any `origin/main` sync.
- [x] **5.2** Write failing op-contract test `apps/web-platform/test/sentry-egress-chain-refused-alert-op-contract.test.ts` (asserting `feature=egress-chain`, `op=chain-refused`, `stage in mint-failed,spawn-failed`, `b1-refused` excluded, per-stage fingerprint, literal `null` first arg, unique `frequency_minutes = 54`, `alert-reference.json` parity, and negative controls).
- [x] **5.3** Add `sentry_alert.egress_chain_refused` to `apps/web-platform/infra/sentry/issue-alerts.tf` (updating header grep count), add entry to `apps/web-platform/infra/sentry/alert-reference.json`, update rule totals in `apps/web-platform/infra/sentry/README.md` (`69` total / `68` in `issue-alerts.tf`), and add the `## egress-chain-refused` triage section + summary-table row to `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`.
- [x] **5.4** Run affected tests: `vitest run test/sentry-egress-chain-refused-alert-op-contract.test.ts test/sentry-egress-chain-dead-alert-op-contract.test.ts`.

---

## Phase 6 — Legal Corpus Lockstep, PA-43, Standalone LIA & DPIA Memo §16

- [x] **6.1** Add **Processing Activity 43** (conditioned in-cell on merge + first row written, stores only) and **Register Maintenance item 20** to `knowledge-base/legal/article-30-register.md`.
- [x] **6.2** Author standalone LIA `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`.
- [x] **6.3** Apply narrow Gate A-4 lockstep edits (stores only, conditioned on first row, zero broker-live claims; `TC_VERSION` stays `2.6.2`; T&C, `PUSH_DISCLOSURE`/`GH_DISCLOSURE`, DPA item 18, and GDPR Policy §9 untouched):
  - `docs/legal/privacy-policy.md` (+ mirror `plugins/soleur/docs/pages/legal/privacy-policy.md`): §4.19, §7 retention bullet, Last Updated note.
  - `docs/legal/gdpr-policy.md` (+ mirror `plugins/soleur/docs/pages/legal/gdpr-policy.md`): §3.21 (citing PA-43 LIA), §5.3 bullet.
  - `docs/legal/data-protection-disclosure.md` (+ mirror `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`): §2.3(am), §5.3(a), §10.3(m).
  - `knowledge-base/legal/compliance-posture.md`: merge-conditioned dated header + Active Compliance Items entry.
  - Re-pin SHAs in `apps/web-platform/lib/legal/legal-doc-shas.ts`.
- [x] **6.4** Append **Section 16** (`addendum_2026_12_15`, conditioned on PR `#13948` merge) and §15 item 13 `Superseded` marker to `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`.
- [x] **6.5** Run all legal CI gates locally:
  - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`
  - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`
  - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
  - `bash scripts/lint-legal-registers.sh`
  - `vitest run test/legal-doc-consistency.test.ts`

---

## Phase 7 — ADR-325 Amendment, C4 Refresh & Pre-Ship Verification

- [x] **7.1** Append dated PR-3c amendment to `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md` (status remains `adopting`).
- [x] **7.2** Update `knowledge-base/engineering/architecture/diagrams/model.c4` and `views.c4`, regenerate `model.likec4.json`, and run `vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts` + `bash plugins/soleur/test/c4-count-parity.test.sh`.
- [x] **7.3** Verify `bash "${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/technical-ruling-gate.sh" --branch` and `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3c-plan.md` pass cleanly.
- [x] **7.4** Spawn CLO Counsel Review Attestation (`knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3c.md`) on the reviewed head (including live read-only Doppler check `FLAG_CREDENTIAL_BROKER=0` in dev and prd) and run CI required checks (`test`, `guards-ruleset`, `rls-authz-fuzz`, `egress-chain-measure.yml`) on the pushed head before stopping at the operator hold `Operator-authorizes: merging PR-3c`.
