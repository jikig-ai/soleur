---
title: "feat(egress): credential broker PR-3 — approval surfaces (PR-3a) then the dark per-session injection topology (PR-3b)"
type: feat
date: 2026-12-04
slug: feat-credential-broker-pr3-session-topology
branch: feat-credential-broker-pr3-11637
issue: 11637
closes: none
priority: p1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(egress): credential broker PR-3 — approval surfaces (PR-3a) then the dark per-session injection topology (PR-3b)

## Overview

PR-3 of the credential broker (#11637, epic #9842). PR-1 (#12967) shipped the dark broker core and
PR-2 (#13316) pinned and mirrored the registry proxy image. PR-3 is the production topology that
stays dark behind the `credential-broker` flag: a per-session certificate authority, a CONNECT
router, the injector process with its mTLS approval hook, the inject hosts leaving `NO_PROXY` only
when the flag is on, and a narrow flag-gated allow for the inject hosts in the
`SandboxNetworkAccess` arm.

The CTO ruled on 2026-12-04 (F1) that PR-3 ships as two PRs, and on 2026-12-05 (F22-F35) added a
signing PR before them, a B-1/B-11 PR after them and a housekeeping PR before any flip:

- **PR-3a0 (first):** mirror-workflow signing (old item 12, AC-A15); merge writes nothing to
  production (CTO F22).
- **PR-3a (this branch)** hardens every approval surface a vend row can reach, with no proposer
  (nothing creates a vend row) and no network change. It closes the CLO/CTO "before any proposer"
  preconditions of 2026-11-29 and ADR-309 #11534 trigger (b). Its merge applies mig 198 only; no
  Sentry write (CTO F23).
- **PR-3b (own plan file and branch, after PR-3a merges)** builds the topology, the proposer (the
  hook), the narrow allow, the B-gate mechanisms the B-2 run needs, the session-level CI measurement
  and the A-5 production reference. **The CLO re-screen of memo section 13 item 5 gates PR-3b.** See
  [Plan split (CTO F35)](#plan-split-cto-f35).
- **PR-3c (after PR-3b, before PR-4):** B-1 and B-11 stores (CTO F30).
- **Follow-up PR (before any flip):** #11534 housekeeping (CTO F25).

Every PR says `Ref #11637`; PR-4 closes it.

## Research Reconciliation — Spec vs. Codebase

| Claim (ruling, memo or brief) | Reality on main f47b83d2a4 | Plan response |
|---|---|---|
| "PR-3 changes `createApprovalRequest`'s vend refusal on purpose" (2026-11-29) | `service.ts:137` refuses the vend name; the DB does not (`create_approval_request`, mig 180:456-541, has no tool check; mig 189 admits the name) | CTO F11 supersedes: the DB refuses vend in `create_approval_request`; a new service-role-only RPC is the sole vend creator. `service.ts:137` keeps refusing; only its comment changes |
| "The narrow allow needs #12906" (ADR-325 note of 2026-11-18) | #12906 open; SDK still CACHES at 0.3.328 and 0.3.332 (ADR-278 addendum 2026-12-01) | CTO F4: revocation lives at the hook and the chain, never at the arm; a cached allow reaches only the router, and the credential exists only in the injector. PR-3b amends ADR-325 |
| A 2026-03-20 learning says `canUseTool` is not cached | Superseded: that learning carries a 2026-11-18 scope note deferring to ADR-278's measurement | No action (CTO F12.1) |
| "Narrow GitHub-host allow" covers GitHub | `github.com` and `api.github.com` are admitted by `allowedDomains` (`ENTITLED_EGRESS_DOMAINS`, `agent-runner-sandbox-config.ts:259-263`, set `:703` when a GitHub token is present) before the arm is asked; only `uploads.github.com` and `codeload.github.com` reach the arm | PR-3b tests both paths: the arm for the two hosts it sees, the session-level route for the two admitted ones (memo s13 items 3 and 5; CTO F5) |
| Census HIT on `inject-hosts.ts` (2026-11-29 comments) | Resolved on main by a one-literal permit (`cron-egress-firewall.test.sh:1532-1537`) | No action in PR-3a. PR-3b names no registry literal in `server/` (the binary is baked to a generic path, CTO F2) |
| Dependency review: obligations 7 (restore pin) and 8 (signing) "land together" | CTO F1 placed 8 in PR-3a and 7 in PR-3b; CTO F22 moves 8 to PR-3a0 | The coupling's reason is "restore refuses an unsigned image"; landing signing first and restore second never exposes restore to an unsigned image. Kept as ruled; recorded for the CLO re-screen |
| A-1 test is "a literal" (CTO F31) | `a1-env-parity.test.ts:365` derives the ambient set from `AGENT_ENV_ALLOWLIST` | PR-3a replaces it with a literal list |
| The hook holds "an HMAC key" (ADR-325) | The action-hash key is HKDF-derived from `SENTRY_USERID_PEPPER` (`canonical.ts:22, 336-342`) | Superseded by CTO F13: the hook holds no secret; the dispatcher derives the 32-byte action-hash subkey and passes only that over the socketpair |

## Research Insights

**Premise validation (Phase 0.6).** PR-1 (#12967) and PR-2 (#13316) merged; `server/credential-broker/{flag,inject-hosts,vend-decision,vend-audit,vend-audit-keys}.ts` exist. #12897 merged (deny-all arm), #12585 closed, #13158 merged (memo section 13), #12900 merged (memo). #12906 open (CACHES). ADR-325 `adopting`. A-5 mirror limb: mirror run 46832329854 and verify run 46861086688 (3 h 00 m 31 s apart) are green and recorded on #11637, not yet in the provenance file; CTO F9 rules them valid despite #13527 (token transport only; the image is digest-addressed; no zot replace since — runs 46880148502, 47103712494, 47292745947 logged "Not dispatching"). Signing (obligation 8) needs a newer signed mirror+verify pair before PR-3b. Collision pre-check for #11637: no open PR; the only hits were an unrelated #13559 worktree's test processes.

**Property List (Phase 0.6b).** P1-P13 cover the whole topology; the PR-3b plan owns P2-P5, P7-P12 and adds P14-P15 (B-1 check, B-1/B-11 store decisions).

- P1 Flag off, unresolvable or unentitled: the SDK-boundary proxy env is byte-equal to today's `buildAgentEnv`; no CA, router, injector or hook is created (A-1).
- P2 Flag on, entitled, chain live: traffic to the four inject hosts reaches the session's injector; no other host changes route.
- P3 No credential is attached to any request except by a hook decision (writes: an unconsumed action-bound approval row; reads: the allowlist rule).
- P4 The arm allows only the four inject hosts, only with the flag on and the chain live; unentitled is still denied (memo s13.5).
- P5 Flag-off, web-access-off, forwarder loss or chain loss stops new vend decisions within a stated bound despite SDK per-host caching and `allowedDomains` admission (memo s13.5; CTO F4).
- P6 No vend row reaches `approved` by any decide path unless the card that showed that row's action echoed its hash; deny and revoke work (LEGAL).
- P7 The hook fails closed: socket down, refusing or timed out means no credentialed request leaves (B-9); a body cap and RPC deadlines bound it.
- P8 One source generates the inject set for router, injector allowlist and secrets, policy and CA name constraints (B-10).
- P9 The session CA key and leaf certificates are destroyed at session end (B-10).
- P10 No persisted artifact carries path, query, body or header values beyond the B-4 fields (B-3, B-4).
- P11 Production config references the registry proxy image only by the mirrored, digest-pinned reference, with signed mirror+verify evidence recorded (A-5).
- P12 Vend refusals page someone (Sentry rule; PR-3b, CTO F23).
- P13 Vend rows cannot starve tool approvals or be swallowed by their notification window, and vice versa (CTO F7).

**Cut List (Phase 0.6b).**

- Per-host hook daemon → buys P7 and B-7 → cut: one hook per session (CTO F3) makes B-7 structural.
- Arm-level revocation / waiting on #12906 → buys P5 → cut: the hook's per-vend re-resolution plus the chain lifecycle cover it (CTO F4).
- Host container for the injector (cloud-init/systemd) → buys P2 → cut: baking the binary into the app image and spawning it like the forwarder covers it with no host change (CTO F2).
- Flagsmith client in the hook → buys P5 → cut: the hook asks the dispatcher over the socketpair (CTO F10), avoiding a third secret (r9).
- A separate "card shown" event table → buys P6 → cut: a column plus a CHECK on the row (CTO F6).
- A fresh verify dispatch for #13527 (#13549) → buys P11 → cut: not required (CTO F9). #13549 stays an optional operator choice.
- Per-requester vend cap (`AP432`) in mig 198 → buys P13 for multi-member workspaces → deferred: its own migration, a PR-4 precondition, sized from B-2 data (CTO F24).
- A second migration for the notify cap → buys P13 → cut: folded into mig 198 (CTO F25).

**Value-proposition measurement (Phase 0.6c).** Not a cost/performance plan; skipped.

**Relevant code (file:line on main).**

- Decide paths: HTTP `app/api/approvals/[id]/decide/route.ts:44`, WS `server/ws-handler.ts:2961`, both through `server/approval/decide.ts:38-53` (RPC at :46) to `decide_approval` (mig 180:597-714; approve write 699-705; idempotent approve 671-676). No cron or Inngest path writes `approved`.
- Card: one generic `ApprovalRequestCard` (`components/chat/approval-request-card.tsx:279`) driven by `server/approval/view-model.ts` (vend rows read `unverifiable`, :53-55) and `server/approval/render.ts` (`PHRASES` typed over the eight tool-call names, :55-85; `renderApprovalView` :120-170, 225-240). Detail page `app/(dashboard)/dashboard/approvals/[id]/page.tsx`.
- Caps and coalescing: AP429 5/conversation, AP430 20/workspace (mig 180:524-532), notify coalescing 10 min (180:552-554), mapping `server/approval/service.ts:122-152`; same-hash dedup 180:540.
- Copy: `lib/approval-copy.ts:98-100, 169-180`; `server/approval/notify.ts:41-44`; `server/cron-approval-expiry.ts:80-109`.
- DSAR: `approval_request` in `DSAR_TABLE_EXCLUSIONS` (`server/dsar-export-allowlist.ts:585-600`); the reason does not name the broker flag.
- Vend core: `vend-decision.ts:70-168` (awaits `listLive` :127 and `consume` :149 with no deadline); reasons `VEND_REASONS` (`vend-audit-keys.ts:14-29`); `reportVendRefusal` (`vend-audit.ts:34-50`, no caller).
- Canonical: `server/approval/canonical.ts` (`sortValue` keeps array order :101; `printable` :259; capabilities :286; push options :287; `_method` refusal :297, deleted by CTO F53: the REST endpoint allowlist `VEND_REST_ENDPOINTS` of F52 admits no query at all).
- Migrations: latest is `197_*`; the next is `198`. Mig 189's up file is frozen (dev applied it). Mig 198 sets `SET LOCAL lock_timeout = '5s'` as the existing migrations that take it do.
- PR-3b's code map (Sentry rules, env and arm, lifecycle, the spike to port, the image-pin test's Guard 3) is in the PR-3b plan.

**Institutional learnings applied.**

- `2026-11-09-an-egress-injector-plan-must-read-the-env-the-rpc-and-the-auth-scheme-before-the-topology.md`: replace the whole `Authorization` header; create-then-consume order; file tools run outside bwrap.
- `2026-11-18-a-revocation-fix-closed-the-window-i-named-...`: re-check a per-session epoch after registering and after binding, not only at spawn.
- `2026-11-29-an-unmerged-migration-is-frozen-once-the-dev-lane-applied-it.md`: write mig 198's up file once; fix rounds edit only the down, verify sentinel, plan and ADR.
- `2026-12-01-a-fail-closed-gate-must-census-the-callers-that-can-never-satisfy-it.md`: census both directions for the decide CHECK and the vend RPC grant.
- `2026-12-04-my-guard-named-a-property-and-checked-one-file.md`, `2026-12-01-my-guards-checked-the-rule-text-...`, `2026-11-30-my-closed-guards-pinned-counts-...`, `2026-11-05-a-backfill-scheduler-and-its-sidecar-needed-mutation-batteries...`: every guard gets a whole-tree assembly, a must-not-trigger input and mutation rows proven to land.
- `2026-12-02-a-token-guard-spelled-outside-every-census-...`: take token alphabets from `scripts/lib/bearer-curl.sh`; unconditional xtrace refusal (PR-3a0 signing step).
- `2026-11-02-three-hand-copied-lists-and-an-alert-claim-that-outran-its-emitter.md`: one source for the alert's reason set, and the alert comment must match the emitter (the reason the alerts move to PR-3b beside their emitter, CTO F23).
- `engineering/2026-12-03-kb-semantic-stage3-...-flagsmith-env-guard.md`: test the exact env var the flag library reads.

**Related issues.** #9842 (epic), #11637, #11534 (deferred approval hardening; the follow-up PR's tracker), #12906 (real allow arm, blocked), #13546 (bc_curl method-flag refusal; the signing step uses `bc_curl` read-only and is unaffected), #13549 (optional verify, not required), #9853 (owed legal corrections, out of scope by gate A-4).

**Conventions.** Client/server import boundary (`apps/web-platform/server/README.md`); Button primitives and `usePendingAction` for the card's approve action (`apps/web-platform/components/ui/README.md`, ADR-255); never spell the registry proxy image name in a new file outside the image-pin Guard 3 list.

**Functional overlap.** None in three registries; the nearest community items inject credentials with no approval gate.

## Problem Statement

The broker core is merged and dark, but nothing can safely create a vend row: `decide_approval` approves any pending row whatever its tool, vend rows share tool-call caps and notification windows, there is no card or copy for them, and the DB accepts the vend name on the tool-call create path. The mirrored registry proxy image is not signed. Separately, no production code builds the topology the spike measured, and no alert pages on vend refusals. ADR-325 cannot reach `accepted` and PR-4 cannot run the B-2 measurement until all of it exists.

## Proposed Solution

### PR-3a0 — signing

First PR, on its own branch off main, merged before PR-3a (CTO F22). Its merge writes nothing to production: it changes the mirror workflow, its engine and their tests; no production configuration references the image. The signed pair runs during PR-3a review (Phase B0).

1. **Signing step** (obligation 8): the mirror workflow and its engine cosign-sign the mirrored index at GHCR and zot (keyless, as the app image is signed); the `mirror` job gains `id-token: write`; `verify` mode pins `--certificate-identity` to exactly `…/.github/workflows/<proxy>-image-mirror.yml@refs/heads/main` and the GitHub OIDC issuer (not the app image's `COSIGN_IDENTITY_REGEXP`). The PR `rehearse` job has no OIDC, so it proves only refusal of an unsigned index; the first real signature is the operator-authorized dispatch. Consumers updated together: `infra/inngest-bootstrap-mirror-only.test.sh`, `infra/registry-zot-inventory-workflow-guard.test.sh`, the image-pin test, and the workflow's row in `scripts/pr-fanout-ledger.txt`.
2. **Static identity-pin test:** a test reads the workflow and the engine and pins the exact `--certificate-identity` string and the OIDC issuer string, so a typo fails at PR time, not after a dispatch and a 3 h wait.

- [ ] AC-A15 The mirror workflow signs the index at GHCR and zot and `verify` mode fails on an unsigned index (rehearse job green on the PR head, proving refusal of an unsigned index; `id-token: write` on `mirror`; `--certificate-identity` pinned to the mirror workflow on main; a static test pins that identity and the OIDC issuer string, so a typo fails at PR time, not after a dispatch and a 3 h wait).

### PR-3a — approval surfaces (no proposer, no network change)

1. **Migration 198** (`198_approval_request_vend_surfaces.sql` + `.down.sql`, written once):
   - `shown_action_sha256 text NULL` on `approval_request`, `^[0-9a-f]{64}$`; CHECK `tool_name <> '<vend>' OR status NOT IN ('approved','consumed') OR (shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256)` (the `IS NOT NULL` conjunct is load-bearing: a NULL CHECK passes in Postgres), added `NOT VALID` then `VALIDATE CONSTRAINT` as mig 189 does; `approval_request_guard()` lets `shown_action_sha256` be set only from NULL, only on the pending → approved transition, only on vend rows, and never changes it afterwards (following its `decided_at`/`decided_by` block). Adding the column to the trigger's identity (write-once) list would block every vend approve.
   - `decide_approval` replaced with a version taking `p_shown_action_sha256 text DEFAULT NULL`: approving a vend row without a matching hash raises a distinct SQLSTATE; deny and revoke need nothing; only this function writes the column. On a non-vend row a non-NULL `p_shown_action_sha256` is refused with SQLSTATE 22023 (must-pass row: a non-vend approve with no hash succeeds).
   - `create_approval_request` refuses the vend name; new `create_vend_approval_request(...)`, `SECURITY DEFINER`, `search_path` pinned to `pg_catalog, public, pg_temp` (`cq-pg-security-definer-search-path-pin-pg-temp`), EXECUTE granted to `service_role` only, the sole creator of vend rows, with vend-class caps.
   - Caps and coalescing counted per class (vend vs tool-call), keeping limits 5 and 20 and codes AP429/AP430 (CTO F7).
   - `DROP FUNCTION public.decide_approval(uuid, text)` (precedent: the DROP FUNCTION in `197_*.sql`), create the three-argument version, then `REVOKE ALL … FROM PUBLIC, anon, authenticated, service_role; GRANT EXECUTE … TO authenticated` on the new signature; the down restores the two-argument function and its grant; the shape test asserts exactly one `decide_approval` exists and its grants (advisor, 2026-12-04).
   - The vend RPC sets `expires_at = now() + 3600 s` and takes no TTL argument (CTO F19).
   - Deny stickiness, vend class only: a `rejected` (denied or revoked) vend row blocks new rows with the same `(conversation_id, action_sha256)` for 3600 s from `COALESCE(revoked_at, decided_at)`, SQLSTATE `AP431`, reason `denied-recently`; the lookup uses `approval_request_conv_hash_idx` (CTO F17; stays in 198 per CTO F24). No Owner override of the block (CTO F33).
   - AP432 (per-requester cap) deferred to its own migration, a PR-4 precondition for multi-member workspaces, sized from B-2 data (F24).
   - Notify cap and window fix (CTO F25, re-ruling F19): mig 198 adds write-once `notify_sent_at timestamptz NULL`, set when a notification goes out, so the 10-minute suppression applies only if the class notified within the last 60 minutes (suppression capped at 60 min per class), and fixes the sliding notify window so it is measured from the last sent notification and no longer slides with each new row.
   - Mig 198 sets its own `SET LOCAL lock_timeout = '5s'` (CTO F25), so lock contention fails the deploy instead of queueing readers. The `lock_timeout` on mig 180's items is the follow-up PR's.
   - Before writing 198, re-probe every `origin/*` ref (not only main) for the ordinal at the last rebase.
2. **Decide paths.** `decide.ts` passes `p_shown_action_sha256` only when non-null, so a tool-call approve sends exactly `{p_id, p_decision}` and an app rollback before a 198 down keeps working (test row); `route.ts` and the WS `approval_decide` accept it; the approvals landing page (`app/(dashboard)/dashboard/approvals/[id]/page.tsx`) sends it too, since owners approving from a notification land there; the new SQLSTATE maps to 409 with its own copy ("Reload to see the current request, then decide again") on the card and the landing page; the generic card never sends it (CTO F6 dissent → test). Deny stays available on a vend row the card cannot verify. The `approval_request` WS message (a `strictObject` in `ws-zod-schemas.ts`) gains `actionSha256`, required exactly when `toolName` is the vend name; gate-flow's card-emission block becomes one shared function the dispatcher also calls for vend rows (CTO F15, F16). The card echoes the row's hash and never recomputes it (CTO F15). PR-3a adds no new `as unknown as ApprovalRpcClient` cast (CTO F25).
3. **Vend card and copy** (stays in PR-3a, CTO F28). A vend view-model branch (`view-model.ts`) and phrase map (sibling of `PHRASES`, not widening the eight-name type); the card renders the vend action (repository, ref updates or method+path, capabilities, push options) and echoes `action_sha256` on approve; inbox row, expiry nudge, cron-sweep ops, deny and revoke copy; one reason→agent-text map for `VEND_REASONS`, widened with `denied`, `expired` and `cap` (a cap hit has its own agent text and does not page); the widening follows `cq-union-widening-grep-three-patterns` across `vend-audit-keys.ts` and the map (the Sentry reason set lands in PR-3b, CTO F23). The `pending` text tells the agent to retry the same push unchanged (no amend, no new commit), since a new commit changes the hash. A member's own agent is told it is waiting for a workspace Owner; members who are not the requester see a redacted card. A consumed approval whose push GitHub then rejects is explained as "already released", never "pushed", and its agent text says not to retry unchanged when GitHub's own error says the push was rejected. The deny confirmation tells the Owner "This exact push can't be requested again in this chat for 1 hour"; the `denied-recently` agent text gives the time the block lifts. Copy source: `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`. For vend rows the landing page's request count and newer-request banner key on repository and ref, not on the hash. A view-completeness test changes each hashed vend field and expects the rendered view to change (CTO F15). No vend `unusable` line: vend rows bind the conversation and stay usable by its next session within the TTL (CTO F32).
4. **Canonical form.** `capabilities` becomes a sorted set (code-unit order, duplicates refused), `push_options` stays ordered (CTO F8); `.max(n, { abort: true })` on vend `path` and `query`. The raw-request classifier moves to PR-3b item 8 (CTO F29).
5. **Vend core.** Per-RPC deadlines on `listLive` and `consume`; a body-cap constant shared with PR-3b's hook; a contract test that drives `create_vend_approval_request` with exactly the fields and binding PR-3b's hook will send (the B-4 list, workspace, conversation, requester), so the frozen RPC is proven against its real consumer before dev applies 198. Reasons `denied-recently` and `body-too-large` join `VEND_REASONS` (13 → 18 after PR-3a with `denied`, `expired`, `cap`; PR-3b adds `chain-dead`, `session-restart-required` and `push-not-vended` → 21, none declared early, CTO F34); `VEND_RPC_CODES` 18 → 19 (`AP431` only); every closed-set pin in `vend-decision.test.ts` (`VEND_REASONS` 13, `VEND_CONSUME_SUBREASONS` 11, `VEND_RPC_CODES` 18, which gains `AP431`) and the reason→agent-text map move together in one commit. PR-3b item 8 owns push-discovery, still held on the CLO (CTO F29).
6. **409 mapping and its `reportSilentFallback` op only**; both Sentry rules (`credential-vend-refused`, `approval-vend-unshown`), the runbook and Guard 3 move to PR-3b (F23). The op is `approval-vend-unshown` and carries the approval id, so PR-3b's per-row rule can count it.
7. **DSAR reason** names the `credential-broker` flag and the vend `canonical_action` contents.
8. **Mutation battery retarget.** `test/approval-guard1-mutation.test.sh` (374 content-anchored mutants, 28 on `180_approval_request.sql` including the `decide_approval` owner check G1-2b/G1-4/G1-4b and the caps; 19 on `canonical.ts`, 12 on `service.ts`, 2 on `decide.ts`, 7 on `ws-handler.ts`, 28 on `gate.ts`) is retargeted to mig 198's functions and the edited TS anchors; `--check-anchors` reports zero mismatches. G1-GD26's anchor is unchanged: the cast consolidation is the follow-up PR's. Guards 1-2 rows added as content-anchored mutants under --check-anchors (F27).
9. **Test preconditions and P3s** (CTO F31, F33, 2026-11-29 P3 list): literal A-1 ambient list; RED rows for push-option `printable`, 40-char owner, uppercase repository half, `%5C`/`%5c`, `%7F`/`%7f`; validator `outcome` rule and HASH anchors; inherited `v`/`tool` hash rows and equal-length text; a literal list of the 19 RPC codes (18 after CTO F57 removed AP431); bracketed `_method` rows plus a must-pass query row (after CTO F52/F53: any non-empty query is refused); a depth-2 traversal row (`..` at index 2); the 189 shape test's comment-stripping trade-off documented.

### Follow-up PR (before any flip) — #11534 housekeeping (CTO F25)

A separate PR, tracked on #11534, merged before any `credential-broker` flip. PR-3a's ADR-309 addendum moves the adapter trigger (a) here; PR-3a adds no new `as unknown as ApprovalRpcClient` cast.

1. **Rollback docs** (old item 8). `apps/web-platform/docs/migration-rollback.md` gains a 189 row overriding step 4 and stops claiming "no automated down-migrations"; the 189 down header and ADR-309 say "Order for a production down … after that release has passed verify-migrations"; the 189 down's `[[:<:]]` gets a reason comment (the down is not frozen); the 198 row states the order "app rollback before 198 down".
2. **#11534 adapters** (old item 10; ADR-309:718 trigger a): `isObj`, UUID regex, `SHA_RE`, 12-column select, `viewerRole`, status set and the six `as unknown as ApprovalRpcClient` casts consolidated into one adapter module. The rule that `decide.ts` sends the shown hash only when non-null survives the consolidation (test row).
3. **Mig-180 P3s** in a new migration (ordinal chosen at the time): inbox settle fyi on decided rows, `lock_timeout` on mig 180's items, anonymise return count.

- [ ] AC-A12 Rollback doc, 189 down header comment and ADR-309 wording agree on "keep the ledger row; order for a production down".
- [ ] AC-A16 #11534 adapter consolidation: one adapter module; `git grep -n 'as unknown as ApprovalRpcClient' -- apps/web-platform/server apps/web-platform/app` exits 1.

## Plan split (CTO F35)

The PR-3b sections (topology, proposer, narrow allow, B-gate mechanisms, CI measurement, A-5 record, Guards 3, 5, 6 and 7, Phases B1-B5, the PR-3b ACs, AC-A8 and AC-A10) moved to their own plan, so PR-3a's archive step does not take them:

- File: `knowledge-base/project/plans/2026-12-05-feat-credential-broker-pr3b-topology-plan.md`
- Branch: `feat-credential-broker-pr3b-11637`

**PR-3b in one paragraph.** PR-3b bakes the injector binary into the app image from the pinned zot digest and spawns, per entitled session with the flag on, a session CA, a CONNECT router, the injector and one approval hook beside the egress forwarder, under one lifecycle owner with an out-of-process watchdog. The hook talks to the injector over mTLS on the per-session unix socket, with separate per-session hook server and client roots destroyed with the CA (CTO F26), holds no secret and no database key, and reaches the approval store only through three typed socketpair requests to the dispatcher. With the flag on, the inject hosts leave `NO_PROXY`, `GH_TOKEN` becomes a placeholder and the arm allows exactly the four inject hosts while the chain is live. A dead chain is terminal for the session; vend rows bind the conversation and stay usable by its next session within the TTL (CTO F32). PR-3b adds the raw-request classifier and push-discovery (held on the CLO, CTO F29), both vend Sentry rules and their runbook (CTO F23), a fail-closed B-1 seam that refuses until PR-3c (CTO F30), the session-level CI measurement and the A-5 record. Obligation 10 is met by construction, subject to CLO confirmation (CTO F31). Revocation bound: no new vend decision more than 35 s after flag-off or web-access-off; none after forwarder or chain loss. PR-3c then ships the B-1 and B-11 stores before PR-4 starts B-2 (CTO F30).

## Technical Approach

The topology diagram and the revocation bound are in the PR-3b plan.

### Implementation Phases

#### Phase S — signing (PR-3a0, first)

The signing step and the static identity-pin test, RED first. Merge writes nothing to production (CTO F22).

#### Phase A0 — canonical form first (PR-3a)

The `capabilities` sorted-set change and the abort caps land before any hash fixture is written, so Phase A1's fixtures use the final canonical form (advisor, 2026-12-04).

#### Phase A1 — migration 198 and the decide paths (PR-3a)

Write the RED tests first (`cq-write-failing-tests-before`): mig 198 shape test, decide-path rows (vend approve without hash refused on HTTP, WS and a direct RPC; with a mismatched hash refused; with the matching hash approved; deny and revoke allowed; the generic card never sends a hash), create-path rows (tool-call create refuses vend; vend RPC refuses non-service roles; per-class caps; `AP431`; `notify_sent_at` cap and the non-sliding window). Then the migration, `decide.ts`, `route.ts`, `ws-handler.ts`. The mig 198 SQL rows, the Guard 1/2 mutants and the vend RPC contract test run on the throwaway local Supabase that `rls-authz-fuzz.yml` already starts. Dev applies 198 only after that job is green, so the up file freezes only after the tests have run.

#### Phase A2 — card, copy, agent text (PR-3a)

Vend view-model branch, phrase map, card variant with hash echo using the Button primitive and `usePendingAction`, inbox row, expiry nudge, cron-sweep ops, deny/revoke, reason→agent text.

#### Phase A3 — vend core and test preconditions (PR-3a)

RPC deadlines, body-cap constant, the vend RPC contract test, and every F31/F33/P3 test row.

#### Phase A4 — 409 op, DSAR, ADR-309 (PR-3a)

The 409 mapping and its `reportSilentFallback` op, DSAR reason, ADR-309 addendum (moving the adapter trigger to the follow-up PR).

#### Phase B0 — CLO re-screen and operator-authorized signing run

The re-screen of this plan runs before Phase A1 (see Operator Holds and the Legal domain review). The signed pair runs during PR-3a review: after PR-3a0 merges, the signing mirror dispatch and a verify ≥ 3 h later (operator go-ahead), then the CLO re-screen of A-5 against that pair.

#### Phases B1-B5 — PR-3b

In the PR-3b plan.

## Alternative Approaches Considered

| Alternative | Why not | Tracking |
|---|---|---|
| One PR for all of PR-3 | Too large to review; a surface defect would block on the topology (CTO F1) | n/a |
| TS-only card check | Any new RPC caller bypasses it (CTO F6) | n/a |
| Excluding vend rows from caps | Leaves them unbounded (CTO F7) | n/a |
| Vend Sentry rules in PR-3a | Latent with no emitter, and PR-3a's merge would write to Sentry (CTO F23) | PR-3b plan |
| Per-requester cap `AP432` in mig 198 | Sized before any B-2 data; single-member workspaces do not need it yet (CTO F24) | own migration, PR-4 precondition |
| A second migration for the notify cap | A second frozen file for two columns' worth of change (CTO F25) | folded into 198 |

The topology alternatives (host container, one hook per host, hook inside the dispatcher, waiting for #12906, Flagsmith client in the hook) are in the PR-3b plan. Deferred: `AP432` (its own migration, a PR-4 precondition, CTO F24); #11534 housekeeping (follow-up PR before any flip, CTO F25, tracked on #11534); B-1 and B-11 stores (PR-3c, CTO F30).

## User-Brand Impact

PR-3a is not fully dark: mig 198 replaces `create_approval_request` and `decide_approval` and changes notify coalescing for every live tool-call approval (AC-A28 parity rows). PR-3b's failure modes (topology, credential, logs) are in the PR-3b plan.

- **If this lands broken, the user experiences:** a tool-call approval refused or locked out because the per-class caps, the decide replacement or the deny window misfire; a tool-call notification suppressed for more than 60 minutes; a tool-call approve failing after an app rollback because the client sent a hash the old function does not take; or (once PR-3b creates vend rows) a vend card that cannot be approved or a 409 with no way forward.
- **If this leaks, the user's data and repositories are exposed via:** a vend row approved without its action shown (a push the owner never saw), or a card that shows the action but lets the owner misread it — a force-push shown as an ordinary push, a ref deletion, truncated push options or a truncated path (CPO, 2026-12-04). PR-3a creates no vend row, so these are reachable only once PR-3b's proposer exists; PR-3a's CHECK and card tests are the control.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one unapproved push to one user's repository, or one leaked installation token, is a single-user incident that ends trust in the product's core promise; it is not an aggregate-pattern risk.

CPO sign-off is required before `soleur:work` begins; `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

PR-3a's merge applies mig 198 only; no Sentry write (CTO F23). Both vend issue alerts, the runbook and the SOLEUR_EGRESS_* markers are in the PR-3b plan.

```yaml
liveness_signal:
  what: warnSilentFallback events (Sentry level warning) with op approval-vend-unshown (approval id attached) in the Sentry web-platform project; the existing approval alerts (e.g. approval-key-unavailable) unchanged
  cadence: per refused vend approve; none expected in PR-3a, because no proposer creates vend rows until PR-3b
  alert_target: Sentry event search in the web-platform project; the approval-vend-unshown issue alert is created in PR-3b beside its emitter (CTO F23), before any vend row can exist
  configured_in: apps/web-platform/server/approval (409 mapping and reportSilentFallback op)
error_reporting:
  destination: Sentry web-platform project (SENTRY_DSN)
  fail_loud: decide_approval raises a distinct SQLSTATE for vend-approve-without-shown-hash, mapped to a 409 with a reportSilentFallback op; mig 198's lock_timeout fails the migrate job instead of queueing readers
failure_modes:
  - mode: vend approve attempted without the shown hash (old client, generic card, direct RPC)
    detection: RPC refusal mapped to op approval-vend-unshown through warnSilentFallback (Sentry message event, level warning, tagged feature=approval-queue, op, approval_id) plus a pino warn mirrored as a breadcrumb (layer 2, Pino to Sentry breadcrumb mirror) and shipped by Vector to Better Stack; every event carries the release tag (layer 5)
    alert_route: Sentry event (no issue alert in PR-3a; PR-3b adds approval-vend-unshown, which must group or count per approval_id, since one static message lands in one issue)
  - mode: mig 198 changes a tool-call outcome (caps, decide, notify coalescing)
    detection: AC-A28 parity rows in CI before merge (layer 6, workflow-run log); after merge, the existing approval ops on the decide and create paths through reportSilentFallback / warnSilentFallback (layer 2, Pino to Sentry breadcrumb mirror and captureException), release-tagged for the regression window (layer 5)
    alert_route: CI failure on the PR; existing approval issue alerts in production
  - mode: mig 198 blocked on a lock at deploy
    detection: lock_timeout 5 s raises and the web-platform-release migrate job fails with the psql error in its log (layer 6, workflow-run log)
    alert_route: the web-platform-release workflow run's failure status and its migrate-job log
logs:
  where: app container stdout to journald, Vector to Better Stack (unchanged)
  retention: Better Stack retention of the web-platform source (existing); approval_request rows per ADR-309 (PA-38 30-day action-text removal)
discoverability_test:
  command: git grep -l "approval-vend-unshown" -- apps/web-platform/server
  expected_output: "apps/web-platform/server/approval/ops.ts"
```

## Encryption Posture

```yaml
at_rest:
  - store: supabase.prd (approval_request.shown_action_sha256 and approval_request.notify_sent_at, new columns on an existing table)
    mechanism: provider-managed:supabase-postgres-aes256
    evidence: ledger row `supabase.prd` in scripts/encryption-posture-ledger.json (attestation https://supabase.com/docs/guides/security)
    defends_against: physical-media compromise of the managed Postgres storage
    does_not_defend: a leaked service-role key, an RLS bypass, or any read through a legitimate connection; the columns hold a hash and a timestamp, not action text
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: tracked in #6911 (ledger row); no customer-side probe of provider disk encryption"
# PR-3a adds no connection; the decide and create paths reuse the existing server -> Supabase connection.
# The per-session CA key, the hook mTLS roots and the injector connections are in the PR-3b plan.
in_transit: []
```

## Infrastructure (IaC)

### Terraform changes

None in PR-3a or PR-3a0. The PR-3a merge applies mig 198 only; no Sentry write (CTO F23). The `credential-vend-refused` and `approval-vend-unshown` issue alerts are PR-3b's (see the PR-3b plan).

### Apply path

Mig 198: the existing `web-platform-release.yml` `migrate` job on merge. PR-3a0: workflow and test changes only; its merge writes nothing to production (CTO F22); the first signature is the operator-authorized dispatch.

### Host fan-out

No `terraform_data` SSH provisioners are touched.

### Distinctness / drift safeguards

`verify-migrations` checks mig 198 against the ledger; `scheduled-terraform-drift.yml` sees no change.

### Vendor-tier reality check

No vendor tier change.

## Task Design

None in PR-3a0 or PR-3a. PR-3b's scheduled tasks (injector freshness poll, GHCR visibility read) are in the PR-3b plan.

## Guard Contract

Guards 3, 5, 6 and 7 are in the PR-3b plan (CTO F23, F27, F35). Guards 1-2 also run as content-anchored mutants in `test/approval-guard1-mutation.test.sh` under `--check-anchors` (CTO F27).

### Guard 1 — vend approve requires the shown hash

**Property.** No `approval_request` row with the vend tool name is ever `approved` or `consumed` unless `shown_action_sha256 = action_sha256`.

**Assembly.** The table CHECK constraint is the chokepoint: every writer (`decide_approval`, `consume_approval`, any future RPC, a direct service-role UPDATE) passes through it. The TS paths (`decide.ts`, `route.ts`, `ws-handler.ts`, the card) are consumers, tested separately.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the CHECK in a scratch copy of mig 198 | RED (direct UPDATE to approved succeeds; the row first runs `set_config('app.approval_rpc','on',true)` as `approval-request.tenant-isolation.test.ts`'s `guc()` does, and asserts SQLSTATE 23514, not the trigger's P0001) |
| 2 | Make `decide_approval` skip the hash comparison | RED (approve without hash succeeds) |
| 3 | Approve a compliant vend row, then a second vend row with a hash for a different action | RED on the second |
| 4 | Generic `ApprovalRequestCard` sends `action_sha256` on approve | RED (card test) |
| 4b | The landing page sends a hash for a non-vend row | RED |
| 4c | `shown_action_sha256` added to the guard trigger's identity list | RED (a vend approve with the matching hash fails) |
| 5 | Shape test's dispatch: point it at a migration file with no CHECK | RED (the test reports zero constraints and fails) |
| 6 | Drop the `IS NOT NULL` conjunct from the CHECK | RED (direct UPDATE to approved with the shown hash NULL succeeds; same GUC setup as row 1, asserts 23514) |

**Harness rows.** Edit the suite to assert only `status != 'approved'` after a refused call → must still fail on row 2's mutant (it does not, so the suite asserts the SQLSTATE). Must-PASS: a non-vend tool row approved without any hash (the CHECK is vend-scoped).

**Anchor.** The CHECK lives in a migration whose up file is frozen once dev applies it; weakening needs a new migration, which `verify-migrations` and review see.

### Guard 2 — vend rows are created only by the vend RPC

**Property.** No path other than `create_vend_approval_request` (service role) can create a vend row, and that RPC creates nothing else.

**Assembly.** `create_approval_request` (refuses vend), `create_vend_approval_request` (refuses non-vend, grant service_role only), table grants (no INSERT to any role), and `service.ts:137`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the vend refusal from `create_approval_request` | RED |
| 2 | Grant EXECUTE on the vend RPC to `authenticated` | RED (grant census row) |
| 3 | Call the vend RPC with a tool-call name after a compliant vend create | RED on the second |
| 4 | The grant census reads zero functions | RED (floor on its own dispatch) |

**Harness rows.** A suite edit asserting only the error message → must still fail when the refusal moves (assert SQLSTATE). Must-PASS: a service-role vend create with a valid hash.

### Guard 4 — A-1 env parity (PR-3a literal list; PR-3b flag-on row)

**Property.** With the flag off, unresolvable or the session unentitled, the env the SDK receives is byte-equal to the literal golden, and no chain process starts; with the flag on and entitled, exactly the stated keys change.

**Assembly.** `buildAgentEnv`, the dispatcher spawn site, and the SDK-options boundary in `agent-runner-query-options.ts`; the test's literal ambient list (not imported). PR-3a lands the literal list and rows 1 and 4; rows 2, 3 and 5 run in PR-3b (AC-B1).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the GitHub hosts from `NO_PROXY` unconditionally | RED (off rows) |
| 2 | Spawn the chain with the flag off | RED (process rows) |
| 3 | With the flag on, also drop `api.anthropic.com` from `NO_PROXY` | RED (on row) |
| 4 | Import the ambient list from production | RED (literal-source assertion) |
| 5 | Reorder: read the flag after spawning the forwarder | RED (zero-read assertion on unentitled rows) |

**Harness rows.** Must-PASS: the unentitled session with the flag on (no proxy vars, no reads).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "PR-3 of #11637 (session CA, router, mTLS hook, NO_PROXY, SandboxNetworkAccess allow)" | PR-3b plan items 1-7 | mapped |
| 2 | "plan it" | this plan (PR-3a0, PR-3a, follow-up) + the PR-3b plan | mapped |
| 3 | "then get a CLO re-screen before implementing" | Operator Holds / Legal domain review; Phase B0 | mapped |
| 4 | "Production writes need my explicit go-ahead (#13549's verify dispatch included)" | Operator Holds | mapped |
| 5 | "Never spell the registry proxy image name in a new file outside the A-5 allowlist" | AC-A14 here; Guard 5 in the PR-3b plan | mapped |

### Plan-Item Provenance

| Plan item | User words cited | Verdict |
|---|---|---|
| PR-3a approval surfaces | "PR-3 of #11637" — carried by the CLO/CTO 2026-11-29 ruling's "preconditions on PR-3" | asked |
| Follow-up PR: #11534 adapters, rollback docs and mig-180 items | inferred: ADR-309:718 names PR-3 as the trigger; CTO F25 moves them before any flip | inferred (justified) |
| PR-3a0 signing step | inferred: CTO F1/F9/F22 — the A-5 record PR-3b needs requires a signed pair | inferred (justified) |
| PR-3b B-gate mechanisms | inferred: CTO F12.3 — B-2 needs every B-gate but B-2/B-8 | inferred (justified) |
| PR-3c B-1 and B-11 stores | inferred: CTO F30 — before PR-4 starts B-2 | inferred (justified) |
| PR-3b CI measurement | "SandboxNetworkAccess allow" + memo s13.5 | asked |

### Split Assessment

- Subsystems touched: PR-3a0 — `.github/workflows` and its infra tests; PR-3a — `supabase/migrations`, `server/approval`, `components`+`app`; the follow-up — `docs`, `server/approval`, `supabase/migrations`. PR-3b's are in its plan.
- Planned files: PR-3a about 30, PR-3a0 about 8. Estimated changed lines: PR-3a about 1,300, PR-3a0 about 300.
- Thresholds: exceeded by PR-3a.
- Recommendation: split as ruled (CTO F1, F22, F25, F30, F35). The migration, decide paths and card must land together (Guard 1 spans them).

## Operator Holds

- Done: merging PR-3a (PR #13692). The operator typed "go merge PR #13692" on 2026-12-07; the merge applies mig 198 to prd through `web-platform-release.yml`'s `migrate` job.
- PR-3a0's merge writes nothing to production (CTO F22) and needs no production-write hold.
- Done: the mirror workflow dispatched in mirror mode on main after PR-3a0 merged (run 47706845678, 2026-12-06, success), then a verify-mode run 3 hours later (run 47725888587, 2026-12-07, success); both run ids are posted on #11637.
- Done: the optional verify dispatch of #13549. The operator typed "go #13549 verify dispatch" on 2026-12-07; verify-mode run 47899732650 on main.
- Hold: Operator-reserved: create the Flagsmith feature `credential-broker`, off in every environment (needed before any flip, not at merge). The operator typed "create the credential-broker flag" on 2026-12-07; the agent set the Doppler mirror `FLAG_CREDENTIAL_BROKER=0` in dev and prd. The flag is already code-wired, so the remaining step is `create.sh credential-broker --flagsmith-only` run by the operator at a terminal (typed `yes`, ADR-249).

Gate (CLO): the re-screen of memo s13 item 5 on this plan before Phase A1, and on the PR-3b diff before PR-3b merges, with A-5 confirmed against the signed pair. PR-3b's own holds are in its plan.

## GDPR Gate (plan Phase 2.7, advisory)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

`gdpr-gate: path scan complete — 3 examined, 3 matched` (mig 198 up and down, `app/api/approvals/[id]/decide/route.ts`). Corpus 18 days since last-verified. No Critical finding.

- **`GDPR-Art-6` (Important)** — mig 198 `shown_action_sha256` has no `-- LAWFUL_BASIS:` annotation. Do: annotate it as mig 180 does (legitimate interest, Art. 6(1)(f): proof that the approver was shown the exact action approved). After CTO F25 mig 198 also adds `notify_sent_at` (operational metadata); annotate it alongside.
- **`GDPR-Art-5e` / `GDPR-Art-17` (Important)** — the B-11 notice-record store and the B-1 personnel list: moved to the PR-3b plan's PR-3c section (CTO F30).
- **`DL-04` (Suggestion)** — vend rows stay excluded from the DSAR export (PR-3a amends the reason); the memo requires the export path to be promoted before state C. Tracked by the memo, not this PR.
- **`GDPR-Art-17` (Suggestion)** — the existing `approval_request` anonymise path must cover vend rows created by the new RPC; PR-3a adds a test row.

## Architecture Decision (ADR/C4)

### ADR

- PR-3a: amend **ADR-309** (addendum: vend rows have their own create RPC, per-class caps, deny stickiness, the shown-hash CHECK and the 60-minute notify cap; #11534 trigger (b) discharged; trigger (a), the adapter consolidation, moved to the follow-up PR merged before any flip (CTO F25); the rollback wording lands with that follow-up).
- PR-3a0: no ADR change.
- PR-3b: the ADR-325 amendment is in the PR-3b plan.

### C4 views

- PR-3a and PR-3a0: no element change. Checked: actors (workspace owner approving on the card — modeled as the user actor), systems (Supabase `approvalStore`, Sentry — modeled), relationships (`webapp -> approvalStore`, `engine -> approvalStore` exist). PR-3a creates no Sentry alert, so the count prose on `github -> sentry` does not move; `plugins/soleur/test/c4-count-parity.test.sh` must stay green.
- PR-3b: the C4 components and edges are in the PR-3b plan.

### Sequencing

ADR-325 stays `adopting`; PR-4 sets `accepted` after B-2.

## Acceptance Criteria

AC-A15 is in the PR-3a0 section; AC-A12 and AC-A16 are in the follow-up PR section; AC-A8, AC-A10 and AC-B1-B13 are in the PR-3b plan. AC ids are stable and not renumbered.

### PR-3a — Functional

- [ ] AC-A1 Mig 198 adds `shown_action_sha256` and the vend CHECK; a direct service-role UPDATE of a vend row to `approved` without a matching hash fails, including with the shown hash NULL (Guard 1 rows 1-3, 5, 6). Exactly one `decide_approval` exists in `pg_proc` after the migration, with EXECUTE for `authenticated` only.
- [ ] AC-A2 `decide_approval` refuses vend approve without a matching hash on HTTP, WS and direct RPC with a distinct SQLSTATE mapped to 409; deny and revoke succeed for vend rows (`decide.ts`, `route.ts`, `ws-handler.ts`). Only the workspace Owner may approve a vend row, as for push approvals (#12567); a member's approve is refused (test row).
- [ ] AC-A3 The generic card never sends a hash; the vend card sends exactly the row's `action_sha256` (Guard 1 row 4).
- [ ] AC-A4 `create_approval_request` refuses the vend name; `create_vend_approval_request` is service-role only and refuses non-vend names (Guard 2).
- [ ] AC-A5 Caps and notify coalescing are per class; a vend burst does not return AP429 to a tool-call create, and the reverse.
- [ ] AC-A6 Vend inbox row, card, expiry nudge, cron-sweep ops, deny and revoke copy exist, plus vend versions of the late and expired lines (no vend `unusable` line, CTO F32); every `VEND_REASONS` value has agent-facing text (exhaustiveness test). The card leads with the outcome ("Push to `main` in owner/repo"; the bound action carries no commit count) and shows force-push, ref deletion and branch creation as separate warnings; push options and paths are never truncated without an expand control (test rows for force-push, ref deletion, long push options, a cut-off path and a REST `DELETE`; CTO F52 superseded the `DELETE` row: only `POST` to the pulls and issue-comments endpoints is admitted). Copy states nothing the A-4-frozen legal text does not already say.
- [ ] AC-A7 `capabilities` hashes as a sorted, duplicate-free set; `push_options` order is preserved (rows for both).
- [ ] AC-A9 `listLive`, `consume` and the vend create have deadlines (CTO F60: `VEND_CREATE_DEADLINE_MS`, one shared `within`); a hung RPC yields `approval-unavailable` within the deadline (fake timers), the create's as `create-timeout`.
- [ ] AC-A11 DSAR exclusion reason names `credential-broker` and the vend `canonical_action` fields. MOVED 2026-12-07 to the DPIA Gate C-5 PR (CLO ruling; tasks.md 9.1): the legal-doc cross-document CI gate needs docs/legal edits this PR may not make.
- [ ] AC-A28 With no vend rows, tool-call create, decide, caps and notify outcomes are unchanged on mig 198 (parity rows); AP429/AP430/AP431 map to `cap` or `denied-recently`, never to a paging reason.
- [ ] AC-A27 Revoke 50 min after approve, identical retry 20 min later → `AP431` (window starts at `revoked_at`); a non-vend approve carrying a hash → 22023.
- [ ] AC-A13 All F31/F33/P3 rows listed in Proposed Solution PR-3a item 9 exist and each was seen RED against its mutant before the fix.
- [ ] AC-A14 The CI job that runs `test/infra/<proxy>-image-pin.test.ts` (its Guard 3) is green on the PR head; any new file naming the registry proxy image is in its `ALLOWED_FILES`.
- [ ] AC-A17 Mig 198 annotates `shown_action_sha256` with `-- LAWFUL_BASIS:` (GDPR gate finding 1).
- [ ] AC-A18 A vend row created through the new RPC is anonymised by the existing `approval_request` anonymise path (test row).
- [ ] AC-A19 The landing page sends the shown hash; the 409 has dedicated copy on card and landing page; its `warnSilentFallback` op (Sentry level warning) carries the approval id, so PR-3b can count per row (its rule must fingerprint or count on approval_id: one static message is one Sentry issue).
- [ ] AC-A20 `VEND_REASONS` gains `cap`, `denied-recently` and `body-too-large`, each with agent text (exhaustiveness test; 16 reasons); a cap hit maps to `cap`, not `internal`. CTO F57 dropped `denied` and `expired`: no producer answers them (the retry reads `no-approval`, or `denied-recently` with the lift time from the create).
- [ ] AC-A21 QA row: one Owner approves on the card while another denies on the landing page; the loser sees "Already decided".
- [ ] AC-A22 Mig 198 rows: `AP431` (identical retry within 3600 s of a deny), vend `expires_at = now()+3600 s` and not settable.
- [ ] AC-A23 Mig 198 row: a steady drip of pending rows still notifies at least once per 60 minutes per class (`notify_sent_at`), and the suppression window does not slide with each new row.
- [ ] AC-A24 WS rows: `approval_request` without `actionSha256` for the vend name is refused by the schema, and with it for a non-vend name too; view-completeness test green.
- [ ] AC-A25 `test/approval-guard1-mutation.test.sh --check-anchors` reports zero mismatches after the retarget, including the Guards 1-2 rows.
- [ ] AC-A26 `vend-decision.test.ts` closed-set pins (`VEND_RPC_CODES` 18: AP431 is `denied-recently`, never a fault code, CTO F57) and the agent-text map agree on the widened sets.

### Legal conditions (CLO re-screen 2026-12-05)

- [ ] AC-L1 The landing page renders the full vend view, from the same view-model and covered by the view-completeness test, before Approve sends the hash.
- [ ] AC-L2 AC-A17 also annotates `notify_sent_at`. The DSAR reason keeps the manual Art. 15 route.
- [ ] AC-L8 (PR-3a0 + PR-3b record) The provenance record holds a signed mirror run on main after PR-3a0; a verify run at least 3 h later and newer than any zot recut; digest equal to the pin at both registries; GHCR private; `cosign verify` passing at both with the pinned identity and issuer. Restore refuses an unsigned or wrongly signed index (test).
- [ ] AC-L11 Copy deck: "was not used" becomes "was not used for this {push / request}"; the denied line adds "in this conversation"; `chain-dead` drops "protected"; "never receives your token" stays out until C-4 (applied to the deck 2026-12-05).

### Post-merge (operator)

- [ ] After PR-3a0 merges and the operator's go-ahead: the mirror run on main succeeds; `cosign verify` with the pinned identity passes at GHCR and zot; a verify run at least 3 h later passes; both run ids are posted on #11637.

### Non-Functional and Quality Gates

- [ ] CI green except the known flakes #13305, #13380, #13461 (suites rely on CI; no local battery).
- [ ] `soleur:gdpr-gate` run on the diff; CPO sign-off recorded; user-impact-reviewer at review.
- [ ] PR bodies say `Ref #11637` and state that no mirror, verify or flag dispatch ran without the operator's go-ahead.

## Test Scenarios

Covered by the Guard Contract matrices (run as mutants inside the suites) and the AC rows. Integration verification for `soleur:qa` (PR-3a): a dev workspace with `approval-queue` on and the broker flag absent shows no vend surfaces; the vend card renders from a seeded vend row in a test fixture only (synthesized fixtures, `cq-test-fixtures-synthesized-only`).

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO binding rulings F1-F12 of 2026-12-04 (split, placement, hook custody, revocation bound, CI measurement, shown-hash CHECK, per-class caps, capability set, A-5 pair validity, flag plumbing, create-path split, stale inputs), F13-F21 of 2026-12-04 (hook holds no DB key, dead chain terminal, echo not recompute, card emission via the dispatcher, deny stickiness, per-requester cap, notify cap and TTL, reachability, consumed stays spent) and F22-F35 of 2026-12-05 (signing first as PR-3a0, Sentry rules to PR-3b, AP432 deferred re-ruling F18, notify cap folded into mig 198 and #11534 housekeeping to a follow-up PR re-ruling F19, hook mTLS roots, guard batteries, card stays in PR-3a, classifier and discovery to PR-3b, B-1/B-11 to PR-3c, obligation 10 by construction, no unusable marking re-ruling F14, no deny override, no early reasons, plan split). F27, F31 and F33 in Proposed Solution item 9 are from the CTO's 2026-11-29 ruling on #11637. Rulings table: `knowledge-base/project/specs/feat-credential-broker-pr3-11637/decision-challenges.md`. Code comments written in work cite content anchors (`service.ts › createApprovalRequest()`), never this plan's line numbers (`cq-cite-content-anchor-not-line-number`).

### Legal

**Status:** reviewed (CLO re-screen 2026-12-05, cleared with conditions; the diff re-screen is still owed)
**Assessment:** Memo s13 item 5 cleared on the plans with conditions AC-L1 to AC-L12. A-6 is confirmed on the plan and will be confirmed again on the PR-3b diff. A-5 is confirmed against the signed pair when PR-3b records it. r9: no limb fires; PR-3b carries memo section 15. Push discovery is admitted as a read under AC-L7, so F20's fallback is not needed. Obligation 10 is met by construction, with the `warn` residual. PR-3c data decisions are as AC-L10. "Your agent never receives your token" is refused until the C-4 measurement. `docs/legal/**` stays frozen.

### Product/UX Gate

**Tier:** blocking (mechanical UI override: PR-3a edits `components/chat/approval-request-card.tsx`)
**Decision:** reviewed
**Agents invoked:** spec-flow-analyzer, cpo, ux-design-lead, copywriter
**Skipped specialists:** none
**Pencil available:** yes

#### Findings

- CPO sign-off granted 2026-12-04 with conditions C1-C4: C1 vend card and inbox frames committed before Phase A2; C2 this section and the Owner-only approver (AC-A2); C3 the misreading vector and its test rows (User-Brand Impact, AC-A6); C4 copywriter sign-off on the final strings and the cards-per-task figure from B-2, before flag-on (PR-4).
- Spec-flow: five P1 gaps, all folded in (vend card emission via the dispatcher, deny stickiness, 409 handling and the landing page, refusal reasons, PR-3b dead ends) through AC-A19-A26, AC-B10-B12 and CTO F13-F21.
- Wireframes: `knowledge-base/product/design/approvals/credential-vend-approval.pen`, frames 01-05 (screenshots 24-28) approved by the operator on 2026-12-05, plus frame 06 for force-push, branch-deletion, branch-creation and DELETE warnings, owed before Phase A2 (C1): its 2026-12-05 attempt failed because the Pencil MCP connection must be reconnected after a Node reinstall; labels come from the copy deck. Taste profile reinforced (`app-ui` / `dark-gold-consequence-first`).
- Precedence: the copy deck and this plan override frames 24-28 where they differ. Before Phase A2 the frames are redrawn: countdowns within 1 h with the amber chip under 10 minutes; frame 27's denied line becomes "The same push can't be asked again for an hour"; a distinct force-push label on frame 24's ref chips; frame 06 exported as screenshot 29. Reload copy everywhere: "Reload to see the current request, then decide again".
- C4 (copywriter sign-off on final strings and the B-2 cards-per-task figure) is tracked by an issue that blocks the flag-on PR.
- Copy deck: `knowledge-base/product/design/approvals/credential-vend-copy-deck.md` is the source for `lib/approval-copy.ts` vend strings in Phase A2. The wireframe placeholder names (`card_stale`, `vend-approve-stale`, `approval-expired`) are replaced by the plan's names: the vend-unshown SQLSTATE → 409, `approval-vend-unshown`, `expired`.

### Operator decisions (2026-12-05)

- Brand: the vend card's first mention on each surface says "the GitHub access you connected to Soleur" (the workspace's GitHub connection, not the Owner's personal account); later mentions say "your GitHub access". Applied in the copy deck.
- Scope: asked whether PR-3b ships if the legal re-screen does not clear approval-free push discovery, the operator deferred to the CTO, whose ruling F20 stands: PR-3b ships with GitHub API edits only and pushes stay on `github_push_branch` (reason `push-not-vended`).
- Wireframes 01-05 approved; frame 06 (destructive warnings) owed before Phase A2.

## Dependencies & Risks

- PR-3a0 merges first; the signed pair runs during PR-3a review. PR-3b depends on PR-3a, the signed pair and the CLO re-screen (PR-3b plan).
- Risk: mig 198's up file freezes once dev applies it; write it once, with its RED shape test first. After CTO F25 it also carries `notify_sent_at` and the window fix, so their RED rows run before dev applies it.
- Risk: the follow-up PR slips past a flip. Mitigation: it is a precondition of the flip PR, tracked on #11534.
- Dependency: the CLO rules whether approval-free push discovery (CTO F20, F29) is in memo scope and re-words the r9 hook-custody addendum (CTO F13).

## References & Research

See Research Insights. Memo: `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (sections 7, 9, 13, 14). Rulings: #11637 comments of 2026-11-19 and 2026-11-29; CTO rulings F1-F21 of 2026-12-04 and F22-F35 of 2026-12-05, recorded in `knowledge-base/project/specs/feat-credential-broker-pr3-11637/decision-challenges.md`. PR-3b plan: `knowledge-base/project/plans/2026-12-05-feat-credential-broker-pr3b-topology-plan.md` on branch `feat-credential-broker-pr3b-11637`.
