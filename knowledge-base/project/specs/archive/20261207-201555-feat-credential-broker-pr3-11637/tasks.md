# Tasks: Credential broker PR-3a0 and PR-3a (#11637, epic #9842)

Plan: `knowledge-base/project/plans/2026-12-04-feat-credential-broker-pr3-session-topology-plan.md`
PR-3b plan (branch `feat-credential-broker-pr3b-11637`): `knowledge-base/project/plans/2026-12-05-feat-credential-broker-pr3b-topology-plan.md`
Rulings: `decision-challenges.md` (CTO F1-F35). Threshold: single-user incident. Ref #11637 (no Closes).
Legend: [x] done · [~] partial · [ ] todo.

## Gate 0 — before any implementation

- [x] 0.1 DONE 2026-12-05 (cleared with conditions AC-L1..L12; diff re-screen of PR-3b still owed) — CLO re-screen of memo s13 item 5 on both plans (A-6 allow arm, A-5 approach, r9 hook custody per F13/F26, approval-free push discovery per F20, obligations 7/8 ordering, obligation 10 "met by construction" per F31, F30 stores). Record the verdict in the plan's Domain Review → Legal.
- [x] 0.2 DONE 2026-12-07 (frames 06 and 24-28 drawn by ux-design-lead, commit f4561b9cd1; deck gained the FORCE-PUSH chip label) — Operator reconnects the Pencil MCP connection; ux-design-lead draws frame 06 and redraws frames 24-28 to the copy deck (1 h countdowns, amber under 10 min, 04B denied line, force-push chip). Owed before Phase A2 (CPO C1).
- [x] 0.3 DONE 2026-12-06 as #13618 — File the C4 tracking issue (copywriter sign-off on final strings + B-2 cards-per-task figure), blocking the flag-on PR.

## PR-3a0 — signing (own branch off main, merged first; F22)

- [x] 1.1 RED: static identity-pin test for `--certificate-identity` and the OIDC issuer; rehearse row proving refusal of an unsigned index.
- [x] 1.2 Mirror workflow + engine cosign-sign at GHCR and zot; `id-token: write` on `mirror`; `verify` pins the identity.
- [x] 1.3 Update consumers: `infra/inngest-bootstrap-mirror-only.test.sh`, `infra/registry-zot-inventory-workflow-guard.test.sh`, the image-pin test, `scripts/pr-fanout-ledger.txt` row.
- [x] 1.4 Ship (AC-A15). PR #13625 (merged, 5c3dac9fdc). Its review moved two apps/web-platform/infra edits (the provenance Signature section and the zot retention comment) onto this branch (commit d1873bfa5e, CTO F50 placement); they ship with PR-3a. Hold: mirror and verify dispatches only on the operator's go-ahead.
  - Carried from PR-3a0 review (2026-12-06): change the C4 `github -> sigstore` edge text in `knowledge-base/engineering/architecture/diagrams/model.c4` from "once per digest" to "only while no signature verifies" and regenerate `model.likec4.json` (`bash scripts/regenerate-c4-model.sh`); the renderer timed out on a contended machine during PR-3a0.
  - Carried from the PR-3a0 mirror run 47706845678 (2026-12-06): cosign v3.1.1 `sign` does not name the transparency-log entry (it prints "Generating ephemeral keys… Signing artifact… Pushing signature to: …"). Correct the `sign()` comment in the mirror engine ("where the log entry is expected to be named") and append the measurement to the archived F45 row (`knowledge-base/project/specs/archive/20261206-184125-feat-credential-broker-pr3a0-11637/decision-challenges.md`).

## PR-3a — approval surfaces (this branch)

### Phase A0 — canonical form first

- [x] 2.1 DONE 2026-12-07 (commit after e52a8bf65c; tests written first, not run locally (machine contended), CI is the gate) — RED then GREEN: `capabilities` sorted set (code-unit order, duplicates refused), `push_options` order kept; `.max(n, { abort: true })` on vend `path` and `query` (AC-A7).

### Phase A1 — migration 198 and decide paths

- [x] 3.1 DONE 2026-12-07 (198 free on origin/main, every origin/* ref, every worktree and the dev ledger) — Re-probe all `origin/*` refs for migration ordinal 198 at the last rebase.
- [x] 3.2 DONE 2026-12-07 (29 live-DB rows in test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts, all green on rls-authz-fuzz dispatch run 47778084945 on the branch before any PR; written in the same commit as 198, so no separate RED run was observed) — RED shape and behaviour rows on the throwaway local Supabase from `rls-authz-fuzz.yml` (never dev before green): CHECK with `IS NOT NULL` (Guard 1 rows 1, 6 under the GUC, SQLSTATE 23514), guard-trigger set-once rule (row 4c), one `decide_approval` with its grants, 22023 on a non-vend hash, AP431 from `COALESCE(revoked_at, decided_at)`, 3600 s TTL not settable, `notify_sent_at` 60-min cap, NULL requester refused, tool-call parity rows (AC-A1, A2, A4, A5, A22, A23, A27, A28).
- [x] 3.3 DONE 2026-12-07 (commit 1f0dad2447 with verify/198; verify/180 decide rows moved to the three-argument signature, verify/189 count row excludes the vend shown-hash CHECK by name) — Write mig 198 + down once: column, CHECK `NOT VALID` then `VALIDATE`, guard-trigger rule, DROP + recreate `decide_approval` with grants, `create_approval_request` refuses vend, `create_vend_approval_request` (service_role, pinned search_path), per-class caps and coalescing, AP431, `notify_sent_at`, own `lock_timeout`, `LAWFUL_BASIS` annotation (AC-A17).
- [x] 3.4 DONE 2026-12-07 (decide.ts, route.ts 409 and WS; the landing page and chat send the hash since 4.1) — Decide paths: `decide.ts` sends the shown hash only when non-null; `route.ts` 409 mapping; WS `approval_decide`; landing page sends the hash (AC-A2, A19).
- [x] 3.5 DONE 2026-12-07 (approvalRequestFrame in server/approval/card-frame.ts; gate flow and reattach use it) — WS `approval_request` gains `actionSha256` (required iff vend); one shared card-emission function in gate-flow (AC-A24).
- [x] 3.6 DONE 2026-12-07 (23 G198-* rows on 198 and Guards 1-2, killed by the 198 shape test; 180 rows kept on 180's file; floors 397/391; --check-anchors all 397 apply; full battery is CI's test-webplat-mutations) — Retarget `test/approval-guard1-mutation.test.sh` to mig 198 and the edited TS anchors; add Guards 1-2 mutants; `--check-anchors` zero mismatches (AC-A25).

### Phase A2 — card, copy, agent text (after 0.2)

- [x] 4.1 DONE 2026-12-07 (render.ts `renderVendView`, view-model and reattach read verified vend rows, card echoes the hash on Approve only; landing and chat wired; tests in test/components/approval-vend-card.test.tsx and approval-landing.test.tsx; not run locally (machine contended), CI is the gate) — Vend view-model branch and phrase map; card with hash echo (Button primitive, `usePendingAction`); generic card and landing page never send a hash for non-vend rows (AC-A3, Guard 1 rows 4, 4b).
- [x] 4.2 DONE 2026-12-07 (`VEND_CARD_COPY` in lib/approval-copy.ts; the expiry nudge is the card's expired line: the sweep posts no thread line for any tool; force-push 'unknown' line added per CTO F51, copywriter sign-off owed C4) — Strings from the copy deck: outcome-first title, force-push / deletion / DELETE warnings, branch-creation chip, 409 copy, decided states, inbox rows, expiry nudge, deny confirmation, Owner-only approve, redacted member view (AC-A6, A19, A21).
- [x] 4.3 DONE 2026-12-07 (test/approval/vend-view-completeness.test.tsx: 17 push + 7 REST mutations through the real card, plus a field-list pin) — View-completeness test: each hashed vend field changes the rendered view (AC-A24).
- [x] 4.4 DONE 2026-12-07 (server/credential-broker/vend-agent-text.ts; test written first, not run locally (machine contended), CI is the gate) — `VEND_REASONS` 13 → 18 with agent text (exhaustiveness test); closed-set pins move together (AC-A20, A26).

### Phase A3 — vend core and test preconditions

- [x] 5.1 DONE 2026-12-07 (vend-limits.ts: 3 MiB body cap, 3 s list and consume deadlines; list-timeout / consume-timeout subreasons) — RPC deadlines on `listLive` and `consume` → `approval-unavailable` (AC-A9); body-cap constant.
- [x] 5.2 DONE 2026-12-07 (server/credential-broker/vend-create.ts, dark; unit contract against the migration's parameter list and a live rls-fuzz case in named notation) — Vend RPC contract test with exactly the fields PR-3b's dispatcher will send.
- [x] 5.3 DONE 2026-12-07 (Guard 1 rows G1-CV1..CV15, each seen RED on its mutant by a single-file run; the sweep found the REST query accepted bracketed, uppercase and trailing-byte `_method` keys, closed in canonical.ts by isMethodOverrideKey with refusal rows and G1-CV15) — F31/F33/P3 test rows, each seen RED against its mutant (AC-A13).

### Phase A4 — 409 op, DSAR, ADR-309

- [x] 6.1 DONE 2026-12-07 (op approval-vend-unshown, reported by the route and the WS handler with the approval id) — 409 mapping's `reportSilentFallback` op (no Sentry rule in PR-3a, F23).
- [ ] 6.2 MOVED 2026-12-07 to 9.1 (CLO ruling, decision-challenges.md "DSAR reason edit" row): the edit tripped the legal-doc cross-document CI gate, which needs docs/legal edits this PR may not make. The entry stays as on main; while the flag is off no vend row can exist (Gate A-3), so it stays true.
- [x] 6.3 DONE 2026-12-07 (also records F51 fast_forward) — ADR-309 addendum (vend create RPC, per-class caps, shown-hash CHECK, adapter trigger moved to the follow-up PR).
- [x] 6.4 Image-pin Guard 3 CI job green; no new file names the registry proxy image (AC-A14). Green in ci.yml run 47881585837 (234 tests).

### Ship

- [x] 7.1 Review, QA, compound; gdpr-gate on the diff; user-impact-reviewer. Review DONE 2026-12-07 (15/15 seats incl. user-impact-reviewer and a re-run test-design seat; forks ruled F52-F65; fixes 91d0fa248f, 3b8bd5813c, d8abaede25, dde731f2ec; CI run 47858827674 green, flake #13380 re-run; #13683 filed). gdpr-gate on the diff: 0 findings. QA skipped (prose-only Test Scenarios; CI e2e green). Compound done (dc5b3908a1). PR #13692 opened as draft.
- [x] 7.2 Hold: operator authorizes merging PR-3a (go typed 2026-12-07) (merge applies mig 198 to prd). PR body's first line says so; `Ref #11637`.

## Follow-up PR (before any flip; F25)

- [ ] 8.1 Mig-180 P3s (inbox settle fyi, `lock_timeout` on 180 items, anonymise count), rollback docs for 189/198, adapter consolidation (AC-A12, A16).

## Gate C-5 PR (before the flag goes on in any workspace Jikigai does not own)

- [ ] 9.1 DPIA re-screen Gate C-5 (`knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`): amend Privacy Policy 4.15 (its closed action list has no credentialed REST request; check "What is stored" and the notification sentence against the vend card and notify paths), GDPR Policy 3.17 and section 9, and DPD 2.3(ah), canonical and mirror; update the compliance-posture.md Active Items row. Same PR: AC-A11, the `approval_request` reason in `DSAR_TABLE_EXCLUSIONS` plus its pin in `dsar-allowlist-completeness.test.ts` (needles: "migration 198", "credential-broker flag", "repository", "commit shas", "push options", "REST method", "SHA-256 of the body", "never the body"). It edits all four files the legal-doc gate requires. Not task 8.1: that PR does not touch docs/legal. Drafted reason text, to insert after "(scrubbed 30 days after the terminal state)." word for word:
  "Since migration 198 (#11637) it also holds credential vend rows (the credential vend tool), dark behind the credential-broker flag: their canonical_action names the GitHub host and repository and either the pushed refs with their old and new commit shas, fast-forward state, capabilities and push options, or the REST method, path, query and the SHA-256 of the body (never the body or any token); same erasure and 30-day scrub."
