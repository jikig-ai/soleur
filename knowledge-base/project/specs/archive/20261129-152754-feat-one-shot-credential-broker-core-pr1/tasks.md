# Tasks: credential broker core, dark (PR-1 of #11637)

Plan: `knowledge-base/project/plans/2026-11-19-feat-credential-broker-core-dark-pr1-plan.md`. The plan's "Deepen-Plan Amendments" section is binding where it differs from the phase text. TDD: each phase writes failing tests first.

## Phase 1: tool name, tier, census (closes #11635's remainder)

- [x] 1.1 `server/approval/tools.ts`: `APPROVAL_TOOL_CALL_TOOLS` (8), `CREDENTIAL_VEND_TOOL`, `APPROVAL_REQUIRED_TOOLS` (9), `ApprovalToolName` (8, unchanged), `ApprovalRequiredName` (9), `isToolCallApprovalTool`.
- [x] 1.2 `server/tool-tiers.ts`: vend = `blocked`.
- [x] 1.3 Census tests: tools-census (nine, tier "gated except the vend", env allowlist throws on `credential_vend`), runner-census (no runner names it, nine SHORT names), build-allowed-tools-census + expected-tool-tiers (`EXPECTED_BLOCKED`).
- [x] 1.4 cc-approval-fail-closed: loops over `APPROVAL_TOOL_CALL_TOOLS`; vend describe on both runners, queue on and off, arm (a) unregistered → default deny, arm (b) injected into `platformToolNames` → `blocked`, zero RPCs, no card.
- [x] 1.5 Sweep the other fixtures that spread the set: legacy-push-owner-fallback, gate-flow, permission-callback-gated-branch, cc-dispatcher-real-factory (`toHaveLength(9)`), approval-guard1-mutation.test.sh (re-anchor G1-7a, add G1-7g). `cc-allow-source-pin` needed no edit: it reads the stricter nine-name set.

## Phase 2: canonical vend action (B-5)

- [x] 2.1 `canonical.ts`: `isToolCallApprovalTool` at the tool-call entry points; `VendCanonicalAction`; `canonicalizeVendAction(kind, host, fields)` with strict safeParse schemas for git-push and rest, no body field; `computeActionHash` accepts both action types.
- [x] 2.2 `view-model.ts` and `reattach.ts`: vend rows read `unverifiable`; `reemitLiveApprovals` skips them with `continue`.
- [x] 2.3 Tests: canonical-vend.test.ts, reattach-vend-row.test.ts.

## Phase 3: migration 189 (A-3 shape)

- [x] 3.1 Re-check the next free ordinal against `origin/main`.
- [x] 3.2 Up: `lock_timeout 5s`, drop exactly one `contype='c'` CHECK on `tool_name` (RAISE otherwise), add the nine-name CHECK `NOT VALID` then `VALIDATE`.
- [x] 3.3 Down: one `DO` block that locks, counts vend rows, RAISEs if any, else restores the eight.
- [x] 3.4 `supabase/verify/189_*.sql` sentinel; shape test; pin the 180 test to a frozen eight-name literal.

## Phase 4: broker flag (A-2)

- [x] 4.1 `RUNTIME_FLAGS` `credential-broker`, `readCredentialBrokerFlagDetailed` (missing client ⇒ fell-back); `.env.example` `FLAG_CREDENTIAL_BROKER=0`; `flip.sh` map entry; flag-literal test records.
- [x] 4.2 `server/credential-broker/flag.ts` `resolveCredentialBrokerFlag` (no self-reporting).
- [x] 4.3 flag.test.ts: absent, throws, no client with mirror 1, fell-back with mirror 1, null workspace → off; live true → on.

## Phase 5: inject hosts

- [x] 5.1 `server/credential-broker/inject-hosts.ts` frozen tuple + exact `isGithubInjectHost`.
- [x] 5.2 Consistency test against the spike harness lists with per-extractor floors.

## Phase 6: vend decision and audit

- [x] 6.1 `vend-audit.ts`: root logger, B-4 key allowlist, `VEND_REFUSED_MESSAGE`, debounced Sentry capture in a cleared scope.
- [x] 6.2 `server/sentry-scrub.ts`: rebuild a vend-refused event from the allowlist.
- [x] 6.3 `vend-decision.ts` `decideVend` in the ruled order, outer try/catch → `internal`, strict `consumed === true`, requester filter, `ambiguous-approval`.
- [x] 6.4 Tests: vend-decision, vend-audit, sentry-scrub vend branch, dark-boundary (wide scan + vend identifier census).

## Phase 7: A-1 pin

- [x] 7.1 a1-env-parity.test.ts: golden six proxy vars on entitled paths, absent on unentitled, broker flag reader called zero times, no extra spawn and no CA file.

## Phase 8: ADR addenda and close-out

- [x] 8.1 ADR-309 and ADR-311 addenda ("fires on the merge of PR #12967"; silent on hook placement and key custody).
- [x] 8.2 `tsc --noEmit`, the touched vitest suites, flip-flag-map-parity, approval-guard1-mutation, c4-count-parity; `soleur:gdpr-gate` on the diff. (approval-guard1-mutation: local runs stopped under host load with every mutant so far killed; its receipt is CI `test-webplat-mutations`, operator ci-is-the-gate.)
