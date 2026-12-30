---
title: "Counsel review audit — #11637 PR-3c (credential broker B-1/B-11 stores, production channel deps, Gate B-3 scrub, dark): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-15
issue: 11637
pr: 13948
epic: 9842
head_read: "3e75b6535a870ef311a9f0a64645a8e982c94ee2"
merge_base: "7a62a5a61bb61e6000f4a21267afe7ad6dad43ee (the PR-3b2 merge)"
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-15
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; operator retains veto)"
disposition: "CLEAR for merge of PR #13948 (PR-3c of #11637) at head 3e75b6535a870ef311a9f0a64645a8e982c94ee2 once the pushed final head (3e75b6535a plus this attestation commit) records green CI (including Egress chain measure, RLS authz fuzz over migrations 202 and 203, PR quality guards, Sentry Audit Gate, and CodeQL) and the standing operator hold H-3c-1 (`Operator-authorizes: merging PR-3c`) is satisfied. No code, schema, or legal-text defect remains; no re-attestation is required for pushing 3e75b6535a and committing this audit. PR-3c ships dark: Doppler FLAG_CREDENTIAL_BROKER reads 0 in dev and prd, Flagsmith `credential-broker` (id 317934) reads default_enabled false with zero dev and prd overrides, and migrations 202 and 203 insert zero seed rows. Narrow Gate A-4 exception (L-3c-1 / ADR-311 Decision 6) holds cleanly (`TC_VERSION` unchanged at 2.6.2). Not external legal advice; CLO agent function attestation for Soleur-as-tenant-zero v1 posture; operator retains veto."
in_pr_conditions:
  - "C1 — Push head 3e75b6535a870ef311a9f0a64645a8e982c94ee2 together with this attestation file to PR #13948 and verify green CI on the pushed final head — specifically `Egress chain measure` (DPIA memo section 16 item 2 / CLO L-3c-5; prior green run 49644534861 on 309da34fdb), `RLS authz fuzz` (verifying both migration 202 and additive migration 203; prior green run 49644535219), `PR quality guards` (49644534997), `Sentry Audit Gate` (49644535048), and `CodeQL` (49644523830) — and cite the final green `Egress chain measure` run URL in the PR body. No code or legal-text edit; requires no re-attestation."
  - "C2 — Standing operator merge hold `H-3c-1` (`Operator-authorizes: merging PR-3c`, CLO L-3c-7) remains intact and must be satisfied before merge."
non_blocking:
  - "N1 — Head delta between pushed `headRefOid` 309da34fdb6683ba44f11e19f5e460e8e2ff292c and reviewed worktree head 3e75b6535a870ef311a9f0a64645a8e982c94ee2 is purely the immutable-dev-migration split: it restores dev-ledgered `202_credential_broker_b1_b11_stores.sql` and applies the `STABLE` single-CTE MVCC snapshot and 1D `array_ndims` guard in additive `203_credential_broker_b1_admission_stable_cte.sql` (with paired `.down.sql`, `verify/203_*.sql`, and migration test update). It changes no refusal condition, no grant or RLS posture, no emitted field, and no legal text."
  - "N2 — `apps/web-platform/test/legal-doc-consistency.test.ts`, `scripts/lint-legal-registers.sh`, `scripts/lint-legal-scope-block-placement.sh --base origin/main`, `apps/web-platform/scripts/service-role-allowlist-gate.sh`, and `scripts/check-tom4-rls-posture.sh` all passed at head 3e75b6535a870ef311a9f0a64645a8e982c94ee2 before sign-off."
re_evaluation_triggers: "1. Any commit after 3e75b6535a870ef311a9f0a64645a8e982c94ee2 (other than committing this attestation file and mechanical PR-body updates) that modifies any file under `apps/web-platform/supabase/migrations/202_*`, `203_*`, `apps/web-platform/server/credential-broker/`, `apps/web-platform/server/approval/vend-card-emit.ts`, `apps/web-platform/server/egress-chain.ts`, `apps/web-platform/server/account-delete.ts`, `apps/web-platform/server/dsar-export*.ts`, `apps/web-platform/lib/legal/`, `docs/legal/`, `plugins/soleur/docs/pages/legal/`, or `knowledge-base/legal/` re-opens this attestation if it widens admission, emits an unlisted field, weakens retention/erasure/RLS posture, or alters public/internal legal disclosures. OR 2. Setting `FLAG_CREDENTIAL_BROKER` to anything other than 0, enabling any Flagsmith override for `credential-broker`, or inserting any seed row into the PA-43 tables before PR-3c merges and Gate B-1/B-11 operational prerequisites are executed (including host `/proc/sys/kernel/core_pattern` verification tracked on #13946 before Gate B-2). OR 3. Any change to `docs/legal/terms-and-conditions.md`, `TC_VERSION`, `apps/web-platform/lib/web-egress-disclosure.ts`, DPA Schedule 4 item 18, or GDPR Policy section 9 before Gate B-2 measurement completes (Gate A-4 / ADR-311 Decision 6). OR 4. Expanding State B beyond Jikigai operators, bumping `B11_NOTICE_VERSION` beyond `b11-v1`, or proposing any non-Jikigai workspace or external customer account (State C requires a full Art. 35 DPIA, outside-counsel Q-1 resolution, and Gates C-1 through C-9)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-14596.md (2026-12-24; trigger 1 above (a file under knowledge-base/legal/) fires on the merge of PR #14613 (Ref #14596), for the approval-queue row of compliance-posture.md only, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14595.md (2026-12-25, PR #14681 (#14595); trigger 1 above is answered there for that merge); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (PR #14745 (#11637); triggers 1 and 4 above fire on the merge of that PR and are answered there. It also corrects the words 'reads included' in the credential-vend vended bullet of this audit: that line is written only after an approval is used, so a read writes none); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-29, PR #14924 (#11637): trigger 1 above, on the merge of that PR, for the unreadable-flag rule and the legal texts that go with it; answered there); knowledge-base/legal/audits/2026-12-counsel-review-14892-pr4.md (2026-12-29, PR #14894 (#14892): triggers 1 and 4 above fire on the merge of that PR, for the internal legal records and notice version `b11-v4`, and are answered there); knowledge-base/legal/audits/2026-12-counsel-review-14893-phase1.md (2026-12-29, PR #14940 (#14893): trigger 1 above fires on the merge of that PR, for a handshake field and a report that memo section 15 does not list, and is answered there)"
---

# Counsel review audit — #11637 PR-3c (PR #13948): CLO Counsel Review Attestation

This is the CLO Counsel Review Attestation required by binding condition `L-3c-7` (`knowledge-base/project/specs/feat-credential-broker-pr3c-11637/decision-challenges.md`) and ship Phase 5.5 for `brand_survival_threshold: single-user incident` on Credential Broker PR-3c (`#13948`, Ref `#11637`). It covers CLO rulings `L-3c-1` through `L-3c-8`, CTO rulings `T1`–`T7` and `S-3c-1`–`S-3c-2`, CPO ruling `P-3c-2` where it intersects privacy and telemetry boundaries, and resolution of all prior Seat 5 CLO review items.

**Disclaimer:** Not external legal advice; CLO agent function attestation for Soleur-as-tenant-zero v1 posture; operator retains veto. External counsel review remains reserved for the triggers in frontmatter and Register Maintenance item `20`.

## 1. Method and verification baseline

- **Head and merge base read.** `git rev-parse HEAD` in the PR-3c worktree returned `3e75b6535a870ef311a9f0a64645a8e982c94ee2`. `git merge-base HEAD origin/main` returned `7a62a5a61bb61e6000f4a21267afe7ad6dad43ee` (the PR-3b2 merge). At the time of this read, `gh pr view` on `#13948` (OPEN, draft) reports `headRefOid` `309da34fdb6683ba44f11e19f5e460e8e2ff292c`; commit `3e75b6535a` is the immutable-dev-migration split restoring `202_credential_broker_b1_b11_stores.sql` and applying the `STABLE` single-CTE MVCC snapshot and 1D `array_ndims` guard in additive `203_credential_broker_b1_admission_stable_cte.sql`.
- **Issue states.** Confirmed on `2026-12-15` via `gh issue view`: `#11637` and `#13948` are OPEN.
- **Citations.** All code, migrations, and tests are cited by symbol, function, constant, RPC name, or test title — never by line number.
- **Targeted local suites run at head `3e75b6535a`:**
  - `apps/web-platform/test/legal-doc-consistency.test.ts` — passed;
  - `apps/web-platform/test/credential-broker/b1-seam.test.ts` (`51` tests) — passed;
  - `apps/web-platform/test/credential-broker/b1-store.test.ts` — passed;
  - `apps/web-platform/test/credential-broker/b11-notice-version.test.ts` — passed;
  - `apps/web-platform/test/credential-broker/channel-deps.test.ts` (`14` tests) — passed;
  - `apps/web-platform/test/credential-broker/dark-boundary.test.ts` (`18` tests) — passed;
  - `apps/web-platform/test/credential-broker/vend-audit.test.ts` (`72` tests) — passed;
  - `apps/web-platform/test/approval/vend-card-emit.test.ts` (`14` tests) — passed;
  - `apps/web-platform/test/approval/render-sink-scan.test.ts` (`63` tests) — passed;
  - `apps/web-platform/test/account-delete.test.ts` — passed;
  - `apps/web-platform/test/dsar-export.test.ts` (`17` tests) — passed;
  - `apps/web-platform/test/egress-chain.test.ts` (`93` tests) — passed;
  - `apps/web-platform/test/sentry-egress-chain-refused-alert-op-contract.test.ts` (`18` tests) — passed;
  - `apps/web-platform/test/supabase-migrations/202-credential-broker-b1-b11-stores.test.ts` (`29` tests) — passed.
- **Repo gates run at head `3e75b6535a`:**
  - `bash apps/web-platform/scripts/service-role-allowlist-gate.sh` — `47 importer(s) — all enumerated. OK.`;
  - `bash scripts/check-tom4-rls-posture.sh` — `22/22 assertions PASS`;
  - `bash scripts/lint-legal-registers.sh`, `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`, and `./node_modules/.bin/markdownlint` on this file — all exit `0`.
- **Register-lint discipline.** This document avoids any determination-shaped pattern checked by `scripts/lint-legal-registers.sh` because PR-3c ships dark with empty stores and assesses no security incident or fact pattern.

## 2. Live dark-posture verification (CLO `L-3c-7`, ADR-311 Decision 6) — MET

All live checks were read-only and verified directly on `2026-12-15` (re-confirmed at `2026-12-15T21:10:26Z`):

| Control | Read source | Observed state |
|---|---|---|
| Doppler `FLAG_CREDENTIAL_BROKER` (`dev`) | `doppler secrets get FLAG_CREDENTIAL_BROKER --project soleur --config dev --plain` | `0` |
| Doppler `FLAG_CREDENTIAL_BROKER` (`prd`) | `doppler secrets get FLAG_CREDENTIAL_BROKER --project soleur --config prd --plain` | `0` |
| Flagsmith `credential-broker` feature | Project `39082`, feature `flagsmith_id: 317934` (`list.sh --json` + direct read-only Flagsmith API read) | `default_enabled: false`, `code_wired: true` (`RUNTIME_FLAGS["credential-broker"]` in `apps/web-platform/lib/feature-flags/server.ts`) |
| Flagsmith `dev` overrides | Env `90722` (live version `a6f98553-4cda-4906-8846-0151ff0ce4af`) | Single env-default featurestate (`enabled: false`, `feature_segment: null`, `identity: null`); `segments.dev: []` (zero overrides) |
| Flagsmith `prd` overrides | Env `90721` (live version `50536dd4-71a6-496d-94ce-00f881a28cd0`) | Single env-default featurestate (`enabled: false`, `feature_segment: null`, `identity: null`); `segments.prd: []` (zero overrides) |
| Migration seed rows | `202_credential_broker_b1_b11_stores.sql` and `203_credential_broker_b1_admission_stable_cte.sql` | Zero `INSERT` statements outside `SECURITY DEFINER` RPC definitions; pinned by `inserts zero seed rows outside function definitions` in `202-credential-broker-b1-b11-stores.test.ts` |

Because the flag reads off in both environments and zero rows exist in the PA-43 stores, `resolveBrokerPosture` resolves `off` with zero database reads at merge (Gate A-1), and even if the flag were flipped without populated B-1/B-11 rows, `check_credential_broker_b1_admission` fails closed (`workspace-not-listed`).

## 3. Resolution of prior Seat 5 CLO review items at `3e75b6535a` — ALL CONFIRMED

1. **Service-role allowlist hygiene (`service-role-allowlist-gate.sh`).** Confirmed PASS (`47 importer(s) — all enumerated. OK.`). `apps/web-platform/.service-role-allowlist` adds only `apps/web-platform/server/credential-broker/b1-store.ts` and `apps/web-platform/server/credential-broker/channel-deps.ts` with permanent RPC-only rationale. `apps/web-platform/server/approval/vend-card-emit.ts` is **not** allowlisted, its JSDoc no longer trips the scanner, and `vend-card-emit.test.ts` pins `has zero ws-handler, decide, or createServiceClient imports`.
2. **DPIA memo section 16 item 1 completeness (`2026-11-18-dpia-rescreen-egress-credential-injector.md`).** Confirmed that section 16 item 1 enumerates all five `HOOK_REQUEST_TYPES` (`readFlag`, `readWebAccess`, `listLive`, `consume`, `createVend`) on `channel-dep-failed` — explicitly recording `createVend` RPC timeouts (`code: "create-timeout"`) alongside `channel-dep-timeout` for the other deps — plus the expanded 7-member `B1_REFUSAL_CONDITIONS`, per-stage Sentry fingerprint `["egress-chain-refused", stage]`, `egress-chain-refused` alert (`frequency_minutes = 54`), and socketpair concurrency-cap telemetry (`MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`, `channel-in-flight-cap`, `in_flight_cap_hits`).
3. **B-11 internal notice section 1.2 parity (`knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `notice_version: "b11-v1"`).** Confirmed against production emitters:
   - `VEND_AUDIT_KEYS` (`apps/web-platform/server/credential-broker/vend-audit-keys.ts`): exact 11-key closed allowlist (`session`, `request_id`, `source`, `host`, `method`, `class`, `reason`, `subreason`, `outcome`, `approval_id`, `action_sha256` truncated to 12 hex characters);
   - `"credential-vend vended"` (`VEND_VENDED_MESSAGE`, `info`, journald only, omitting `action_sha256`, `reason`, `subreason`, reads included) and `"credential-vend refused"` (`VEND_REFUSED_MESSAGE`, `warn`, journald + Better Stack + debounced Sentry warning);
   - Forwarder chain-route events (`egress-forwarder-event <op>` and `route-events-suppressed`);
   - Scrubbed child output (`pipeScrubbedLines` in `server/egress-chain/line-scrub.ts` retaining strictly `{ level, host, status, method }` and dropping all Gate B-4 ceiling extras);
   - PA-38 approval-card telemetry in `server/approval/vend-card-emit.ts`: `SOLEUR_APPROVAL_REQUESTED` warn marker (`approval_id`, `tool`, `conversation_id`, `created`, `request_count`), bounded Workspace Owner Web Push and fixed-text Resend email on `created && notify`, and Sentry `approval-viewer-role-failed` / `approval-notify-failed` carrying keyed `userIdHash` only.
   - `B11_NOTICE_VERSION` (`apps/web-platform/server/credential-broker/b1-notice-version.ts`) is an import-free leaf pinned to `notice_version: "b11-v1"` and migration `202`'s SQL `CHECK` regex by `b11-notice-version.test.ts`.
   - Non-monitoring/non-evaluation covenant (section 1.3), R6 stale toggle-copy caveat (section 1.4), and complete GDPR Art. 13 disclosures for PA-43 (Part 2) are present.
4. **`knowledge-base/legal/compliance-posture.md` Legal Documents table dates.** Confirmed aligned to `2026-12-15` for Privacy Policy, Article 30 Register, GDPR Policy, and Data Protection Disclosure, while Terms & Conditions (`2.6.2`), Cookie Policy, and Acceptable Use Policy remain untouched at `2026-12-13`.

## 4. Narrow Gate A-4 exception, Article 30 PA-43, and LIA (`L-3c-1`, `L-3c-2`, `L-3c-8`) — MET

- **Narrow Gate A-4 exception (`L-3c-1` / ADR-311 Decision 6) preserved.** Verified via `git diff --name-only 7a62a5a61bb61e6000f4a21267afe7ad6dad43ee..HEAD`:
  - `TC_VERSION` in `apps/web-platform/lib/legal/tc-version.ts` is unchanged at `"2.6.2"`.
  - Zero changes to `docs/legal/terms-and-conditions.md`, `apps/web-platform/lib/web-egress-disclosure.ts` (`PUSH_DISCLOSURE` / `GH_DISCLOSURE`), DPA Schedule 4 item 18, or GDPR Policy section 9.
  - Published edits are strictly limited to `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, their Eleventy mirrors under `plugins/soleur/docs/pages/legal/`, and the corresponding three hashes in `LEGAL_DOC_SHAS` (`apps/web-platform/lib/legal/legal-doc-shas.ts`), disclosing strictly the two empty internal Jikigai-personnel PA-43 stores (Privacy Policy §4.19 & §7, GDPR Policy §3.21 & §5.3, Data Protection Disclosure §2.3(am), §5.3(a), & §10.3(m)), explicitly conditioned on the first row written and making zero claim that credential brokering is live.
- **Article 30 Register `PA-43` and Register Maintenance item `20` (`L-3c-2`, `L-3c-8`).** `knowledge-base/legal/article-30-register.md` adds `Processing Activity 43`, conditioned in-cell on PR `#13948` merge and first row written, covering strictly the B-1/B-11 stores under Art. 6(1)(f) without amending PA-2, PA-8, PA-37, or PA-38 (which remain deferred to Gate B-8 after Gate B-2). Register Maintenance item `20` captures all five external-counsel confirmation items ahead of expanding State B beyond Jikigai operators or any State-C transition.
- **Standalone Art. 6(1)(f) LIA (`L-3c-8`).** `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md` documents the three-part purpose, necessity, and balancing test (explicitly addressing WP248 criterion 7 employer–staff imbalance, Art. 15/17/21 handling, named residuals including Supabase `#7670` and unmeasured backup retention, and re-evaluation triggers), conditioned on merge and first row written.

## 5. Schema, retention, erasure, DSAR, and runtime invariants (`L-3c-4`, `L-3c-6`, `T1`–`T5`, `S-3c-1`–`S-3c-2`) — MET

- **Migrations `202` and `203` (`202_credential_broker_b1_b11_stores.sql` + `203_credential_broker_b1_admission_stable_cte.sql`).**
  - Every column on `credential_broker_b1_workspaces`, `credential_broker_b1_personnel`, and `credential_broker_b11_notices` carries an inline `-- LAWFUL_BASIS: Art. 6(1)(f)` annotation.
  - RLS is enabled (never `FORCE`), zero policies exist, and `PUBLIC`, `anon`, `authenticated`, and `service_role` are revoked; `service_role` holds `SELECT`-only on `credential_broker_b1_personnel` and `credential_broker_b11_notices` strictly for self-serve Art. 15 DSAR export, and zero table grants on `credential_broker_b1_workspaces`. Confirmed by `check-tom4-rls-posture.sh` (`22/22 assertions PASS`) and RLS-fuzz registry entries (`table-grants.ts`, `targets.ts`).
  - All `SECURITY DEFINER` RPCs pin `SET search_path = public, pg_temp`, guard `IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION ... USING ERRCODE = '42501'`, and grant `EXECUTE` to `service_role` only.
  - Migration `203` adds `array_ndims(p_repos) IS DISTINCT FROM 1` to `credential_broker_repos_valid` (rejecting multi-dimensional arrays) and marks `check_credential_broker_b1_admission` `STABLE` with Steps 1–4 evaluated in a single CTE statement so concurrent membership, allowlist, or notice mutations cannot split across MVCC snapshots under `READ COMMITTED`. Both `member_count >= 1` and `p_requester_user_id` current-member checks prevent 0-member vacuous truth.
- **Retention (`Code du travail` art. L.1471-1, `L-3c-4`).** `credential_broker_b11_notices` enforces active membership plus a 2-year post-membership/post-delist ceiling via `credential_broker_b11_sync_membership` (`AFTER INSERT OR DELETE ON public.workspace_members`), workspace de-list (`remove_credential_broker_b1_workspace`), and the daily `04:00 UTC` `pg_cron` job `credential_broker_b11_retention_purge` calling the 3-step `purge_credential_broker_b11_notices()` reconciliation (clear on rejoin/re-list, stamp on leave/de-list, purge past 2 years while inactive).
- **Art. 17 erasure (`account-delete.ts` step `5.17`, `L-3c-4`).** `deleteAccount` calls `erase_credential_broker_b1_b11_user` explicitly at step `5.17` (before `auth.admin.deleteUser`, aborting fail-closed on error) — deleting rows from `credential_broker_b1_personnel`, `credential_broker_b11_notices`, and any memberless solo `credential_broker_b1_workspaces` row (`workspace_id = p_user_id`) — backed by `ON DELETE CASCADE` on both `user_id` FKs. Because L.1471-1 is a civil prescription period rather than a statutory retention mandate under Art. 17(3)(b), immediate erasure on account deletion satisfies AC-L10 without conflict.
- **Art. 15 DSAR export (`L-3c-1`).** `DSAR_TABLE_ALLOWLIST` (`server/dsar-export-allowlist.ts`) registers `credential_broker_b1_personnel` and `credential_broker_b11_notices` under `article: "15"` (not `"15+20"`, matching Art. 6(1)(f)), while `credential_broker_b1_workspaces` is excluded as internal workspace configuration (`DSAR_TABLE_EXCLUSIONS`).
- **Guard 12 / AC-L10 anti-stub and production channel-dep invariants (`L-3c-6`):**
  - **Guard 12 / AC-L10:** `b1Admit` (`server/credential-broker/b1-seam.ts`) delegates unconditionally to `readB1Admission` (`server/credential-broker/b1-store.ts`, `B1_ADMIT_DEADLINE_MS = 3_000`, closed 7-member `B1_REFUSAL_CONDITIONS`). Both `b1-store.test.ts` (`b1-store.ts reads no process.env, process.argv, or globalThis and has at most one gated { admit: true } literal`) and `b1-seam.test.ts` (`Guard 12: no production caller of the spawn bypasses the seam`) verify zero bypass or CI pass-stub reachability.
  - **CLO L28(b) `listLive`:** `createBrokerChannelDepsFactory` (`server/credential-broker/channel-deps.ts`) binds `listLiveApprovals` to `binding.conversationId` and filters strictly to `tool_name === CREDENTIAL_VEND_TOOL && conversation_id === binding.conversationId && workspace_id === binding.workspaceId && requested_by_user_id === binding.requesterUserId` before `projectLiveApproval`. Verified by `filters out non-vend tools, foreign conversations, foreign workspaces, and foreign requested_by_user_id, and projects via projectLiveApproval`.
  - **CLO L31(a) `session` overwrite:** `audit.vended` and `audit.refused` unconditionally overwrite `session: binding.conversationId` before `emitCredentialVendLine` / `reportVendRefusal`. Verified by `replaces a hook-sent foreign conversation UUID with binding.conversationId on both vended and refused`.
  - **CLO L31(b) single-object canonicalization + `allowedRepositories`:** `createVendApprovalRequestForDispatch` (`server/credential-broker/vend-create.ts`) canonicalizes once via `canonicalizeVendAction`, rejects any repository outside `opts.allowedRepositories` before any RPC, hashes once under `actionHashKey`, persists via `create_vend_approval_request`, and returns the exact `(canonicalAction, actionSha256)` to `emitVendApprovalCardAndNotify` (pending-only, `agentWaiting: false`, fail-closed `viewerRole` -> `"member"`, `REQUESTER_SELF` behind `isVerifiedRequester`, never emitted on CTO R4 `status === "approved"`). Verified by `refuses off-allowlist repository BEFORE any RPC and emits zero WS cards` and `emits WS approval_request card from the EXACT canonicalized action and hash persisted on status === 'pending'`.
  - **CLO L31(c) socketpair in-flight cap:** `egress-chain.ts` enforces `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`, immediately answering excess requests with `{ v: 1, type: "error.res", id, code: "too_many_requests" }`, logging first hit as `channel-in-flight-cap`, and counting subsequent hits in `in_flight_cap_hits` on `endCounts`.

## 6. Gate B-3 item 13(a) & 13(b) and CI evidence (`L-3c-5`, `T6`) — MET (re-verify green on pushed final head)

- **Item 13(a) (`ROWS["b3-real-output-scrub"]` in `apps/web-platform/test/infra/egress-chain/session-rows.ts`).** Drives real `iron-proxy` traffic across an allowlisted read (`200`), an off-allowlist refusal (`!== 200`), a forced `502` upstream error, and a forced stream/socket reset (`errResetStatus !== 200`), each carrying unique path and query sentinels, tapping `server/logger.ts` at `debug` level through `pipeScrubbedLines`. Non-vacuously requires `childLines.length >= 1`, strictly closed `ALLOWED_CHILD_LINE_KEYS`, allowed `host` values only, and `leakedCount === 0` via case-insensitive needle scanning across `[pathSentinel, querySentinel, c.decoy, c.standIn]`.
- **Item 13(b) (`ROWS["core-dump-limits"]` + heap-flag unit pin).** Pairs `ROWS["core-dump-limits"]` (`/proc/<pid>/limits` asserting `Max core file size 0 0` for both hook and injector) with `spawned hook argv carries --core=0 and zero --heapsnapshot-*/--report-*/--diagnostic-report* flags, and HOOK_ENV_KEYS excludes NODE_OPTIONS` in `apps/web-platform/test/egress-chain.test.ts` (passed at `3e75b6535a`). Host-level `/proc/sys/kernel/core_pattern` verification remains tracked on `#13946` before Gate B-2.
- **Verified green CI runs on `309da34fdb` (confirmed via `gh run view` on `2026-12-15`):**

| Workflow | Run ID / URL | Conclusion | Head SHA |
|---|---|---|---|
| Egress chain measure | [49644534861](https://github.com/jikig-ai/soleur/actions/runs/49644534861) | `success` | `309da34fdb` |
| RLS authz fuzz | [49644535219](https://github.com/jikig-ai/soleur/actions/runs/49644535219) | `success` | `309da34fdb` |
| PR quality guards (#2905) | [49644534997](https://github.com/jikig-ai/soleur/actions/runs/49644534997) | `success` | `309da34fdb` |
| Sentry Audit Gate | [49644535048](https://github.com/jikig-ai/soleur/actions/runs/49644535048) | `success` | `309da34fdb` |
| CodeQL | [49644523830](https://github.com/jikig-ai/soleur/actions/runs/49644523830) | `success` | `309da34fdb` |

Per Condition `C1`, pushing `3e75b6535a` and this attestation commit must record green CI across these workflows on the final head (citing the final green `Egress chain measure` run URL in the PR body) before merge; no re-attestation is needed.

## 7. Per-artifact verdicts

| Artifact | Verdict |
|---|---|
| Migrations `202_credential_broker_b1_b11_stores.sql` & `203_credential_broker_b1_admission_stable_cte.sql` (paired `.down.sql`, `verify/`, tests, RLS-fuzz harness) | APPROVED (zero seed rows, deny-all RLS, `STABLE` single-CTE MVCC snapshot, 1D array guard, L.1471-1 3-step retention, Art. 17 RPC + cascade) |
| Production runtime (`b1-store.ts`, `b1-seam.ts`, `b1-notice-version.ts`, `channel-deps.ts`, `vend-create.ts`, `vend-card-emit.ts`, `egress-chain.ts`, `account-delete.ts`, `dsar-export*.ts`, `cc-dispatcher.ts`) | APPROVED (dark at merge, Guard 12 / AC-L10 anti-stub, L28(b), L31(a)-(c), `service-role-allowlist-gate.sh` 47 importers OK) |
| Gate B-3 verification (`session-rows.ts` `ROWS["b3-real-output-scrub"]`, `ROWS["core-dump-limits"]`, `egress-chain.test.ts` heap-flag pin) | APPROVED (discharges memo §15 item 13(a)–(b); C1 re-verifies green `Egress chain measure` on final pushed head) |
| DPIA memo section 16 & section 15 item 13 `Superseded` marker (`2026-11-18-dpia-rescreen-egress-credential-injector.md`) | APPROVED as written (all five `HOOK_REQUEST_TYPES` + `create-timeout` + r3 re-screen accurate) |
| Versioned B-11 internal notice (`knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `b11-v1`) | APPROVED as written (matches `VEND_AUDIT_KEYS`, emitters, `pipeScrubbedLines`, PA-38 telemetry, L.1222-4 & Art. 13) |
| Article 30 Register `PA-43` & Maintenance item `20`; standalone LIA `2026-12-credential-broker-b1-b11-stores-lia.md` | APPROVED as written (conditioned on merge and first row written; PA-2/8/37/38 untouched) |
| Narrow Gate A-4 public lockstep (`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, Eleventy mirrors, `LEGAL_DOC_SHAS`, `compliance-posture.md`) | APPROVED as written (`TC_VERSION` unchanged at `2.6.2`; T&C, `web-egress-disclosure.ts`, DPA Schedule 4 item 18, GDPR Policy §9 untouched; dates aligned to `2026-12-15`) |
| Sentry `egress-chain-refused` alert (`issue-alerts.tf`, `alert-reference.json`, runbook, contract test) | APPROVED (closed-set tags only, per-stage fingerprint, zero member PII) |

**Overall:** CLEAR for merge of PR `#13948` at head `3e75b6535a870ef311a9f0a64645a8e982c94ee2` subject to `C1` (green CI including `Egress chain measure` and `RLS authz fuzz` on the pushed final head) and `C2` (standing operator hold `H-3c-1`: `Operator-authorizes: merging PR-3c`, which remains intact and unaffected). Neither condition requires re-attestation.

Verdict: CLEAR for merge — subject to C1 (green CI on the pushed final head `3e75b6535a` + this audit, citing final `Egress chain measure` run URL) and C2 (standing operator hold `Operator-authorizes: merging PR-3c`); no code or legal-text defects remain, and no re-attestation is needed.
