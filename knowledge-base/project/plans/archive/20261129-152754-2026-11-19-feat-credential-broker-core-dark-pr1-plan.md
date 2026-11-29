---
title: "feat(egress): credential broker core, dark and flag-off (PR-1 of #11637)"
date: 2026-11-19
slug: feat-credential-broker-core-dark-pr1
branch: feat-one-shot-credential-broker-core-pr1
issue: 11635
closes: 11635
refs: [11637]
type: enhancement
priority: p1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
draft_pr: 12967
---

# Credential broker core, dark and flag-off (PR-1 of #11637)

PR body must carry `Closes #11635` and `Ref #11637` (body, not title).

## Enhancement Summary

**Deepened on:** 2026-11-19 (inline by the one-shot runner; the planning subagent ended before deepen-plan).
**Agents used:** a verify-the-negative pass (it returned no report), `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:code-simplicity-reviewer`.
**Mechanical halts:** 4.6, 4.7, 4.10, 4.11 (`lint-guard-contract.py` rc 0, 6 guards) and 4.12 pass; 4.5, 4.8, 4.9 and 4.13 do not apply.

### Deepen-Plan Amendments (binding; they supersede any conflicting text below)

1. **Type split, less churn (simplicity).** `ApprovalToolName` STAYS the eight tool-call names. `APPROVAL_TOOL_CALL_TOOLS` is the eight; `CREDENTIAL_VEND_TOOL` is new; `APPROVAL_REQUIRED_TOOLS = [...APPROVAL_TOOL_CALL_TOOLS, CREDENTIAL_VEND_TOOL]`; `ApprovalRequiredName = ApprovalToolName | typeof CREDENTIAL_VEND_TOOL`; `isApprovalRequiredTool(t): t is ApprovalRequiredName` (nine); new `isToolCallApprovalTool(t): t is ApprovalToolName` (eight). `SPECS`, `PHRASES`, `CanonicalAction.tool` and `grants.ts` keep their annotations. Swap `isToolCallApprovalTool` in at `canonicalizeAction`, `handlerArgsKey`, `computeActionHash`'s tool check, `reattach.ts` `asCanonical` and `view-model.ts` `readStoredApproval`. A separate `VendCanonicalAction` type `{ v, tool: typeof CREDENTIAL_VEND_TOOL, fields }`; `computeActionHash` accepts `CanonicalAction | VendCanonicalAction` and requires `toolName === action.tool`. `tsc --noEmit` enumerates any other site. Any reference to `ToolCallApprovalToolName` below reads as `ApprovalToolName`.
2. **`reemitLiveApprovals`**: a vend row is skipped with an explicit `tool_name === CREDENTIAL_VEND_TOOL` `continue` before `asCanonical`, so it never fires a `reattachFailed` op.
3. **Guard 1 is the default deny, `blocked` is the backstop (security P1-1).** The tier lookup in `permission-callback.ts` runs only for names in `platformToolNames`; the vend is never registered, so the primary control is the default deny (`canUseTool-deny-default`). The `cc-approval-fail-closed` vend describe has TWO arms on both runners: (a) the real setup (vend absent from `platformToolNames`) → denied; (b) the backstop (vend injected into `platformToolNames`) → denied as `blocked`, zero submit/consume/readStatus calls, no card. Guard 1 row 1 (re-tier to `gated`) must red on arm (b). `test/approval/permission-callback-gated-branch.test.ts` and `test/approval/cc-allow-source-pin.test.ts` spread `APPROVAL_REQUIRED_TOOLS` into fixtures; they iterate `APPROVAL_TOOL_CALL_TOOLS` instead (added to Files to Edit).
4. **Sentry scope leak (security P1-2).** `scrubSentryEvent` (`server/sentry-scrub.ts`, the `beforeSend` chokepoint) gains one branch: an event whose `message` equals the exported `VEND_REFUSED_MESSAGE` constant is REBUILT from an allowlist (`event_id`, `timestamp`, `platform`, `level`, `environment`, `release`, `message`, `tags` restricted to `reason`/`subreason`, `extra` restricted to the B-4 keys), dropping `user`, `request`, `breadcrumbs`, `contexts` and every other tag. The capture itself runs inside `Sentry.withScope` with `scope.clear()`. A test feeds `scrubSentryEvent` an event seeded with a user, a `workspace_id` tag, a request, contexts and a breadcrumb carrying a canary path and asserts none survive.
5. **No second emitter (security P2-1, simplicity).** `server/credential-broker/flag.ts` does NOT report read failures itself and does not call `reportApprovalOp`. The decision surfaces a read failure as the refusal `flag-off`/`read-failed` through `vend-audit.ts`, with no error text; the shared Flagsmith reader also reports a Flagsmith failure, as for every runtime flag (CLO L8). The flag identity is `role: "prd"`, `orgId: workspaceId`, and the constant `userId: "credential-broker"`, so no person id reaches Flagsmith.
6. **Audit line names (contradictions 1, 9; security P3-3).** The brief's action name is `credential-vend`. No `event` key and no `feature` tag (not on the B-4 list): the pino message string is the marker, `"credential-vend refused"` (warn) or `"credential-vend vended"` (info), and the Sentry message is the same `VEND_REFUSED_MESSAGE` constant. Sentry tags: `reason`, `subreason` only. The discoverability test becomes `grep -c '"credential-vend refused"' apps/web-platform/server/credential-broker/vend-audit-keys.ts` (the constant's import-free leaf; decision-challenges W3) with expected output `1` (the constant is declared once).
7. **Reason set, one canonical list (contradictions 2, 3).** Top-level `reason` ∈ `flag-off`, `binding-invalid`, `not-allowlisted`, `graphql-refused`, `read-not-supported`, `unclassified`, `invalid-action`, `approval-unavailable`, `no-approval`, `ambiguous-approval`, `pending`, `consume-failed`, `internal`. `expired` is a `consume-failed` subreason, never a top-level reason. A canonical throw with code `key_unavailable` → `approval-unavailable`/`key-unavailable`; any other canonicalize or hash throw → `invalid-action`. Host mismatch is not a canonicalize case: the request host is passed into `canonicalizeVendAction` as the only source of `fields.host` (contradiction 4).
8. **Fail closed on the unexpected (security P2-4).** `decideVend` wraps its body in an outer try/catch that refuses `internal` with no error passed to the audit; it allows only on `consumed === true` (strict). `canonicalizeVendAction` uses `safeParse` and throws only `ApprovalCanonicalError` (never a ZodError that could echo a path or query).
9. **Binding (security P3-1).** `consume_approval` re-checks id, status, expiry, hash and conversation atomically; tool and workspace are inside the HMAC input, so the list filter is a belt. The filter also requires `requested_by_user_id === binding.requesterUserId`, and more than one match refuses `ambiguous-approval`. No app-side expiry comparison and no `deps.now` (expiry is enforced in `list_live_approvals` and `consume_approval`).
10. **Migration 189 (security P2-2).** The up guard counts only `contype = 'c'` constraints. The down puts lock, count, RAISE, drop and re-add in ONE `DO` block (so a hand-run down without the runner's transaction still holds the lock), and the shape test pins that. The plan notes that `NOT VALID` + `VALIDATE` in one transaction gives no lock benefit on this small table, and a 5 s `lock_timeout` hit fails the deploy, which someone re-runs (readers queue for at most 5 s). The down (not the up, CTO F18) starts with `set_config('lock_timeout', '5s', true)`; the up keeps top-level `SET LOCAL` and separate statements because dev applied it, is atomic under `run-migrations.sh` only, and is never hand-run; its header's "the deploy is retried" means a person re-runs the deploy. The verify sentinel asserts that all nine names are admitted (CTO F9, 2026-11-29). Test Scenario 8's "and by the verify sentinel after apply" is struck (contradiction 6).
11. **Dark boundary (security P2-3).** The scan covers `server/`, `lib/`, `app/`, `components/`, `hooks/`, `scripts/`, `middleware.ts` and `instrumentation.ts`, and refuses ANY import/require/dynamic-import specifier containing `credential-broker` outside `server/credential-broker/` and `test/` (so relative specifiers are caught). It also pins that the `CREDENTIAL_VEND_TOOL` identifier and the `credential_vend` literal appear in non-test code only in `server/approval/tools.ts`, `server/approval/canonical.ts`, `server/approval/reattach.ts`, `server/approval/view-model.ts`, `server/tool-tiers.ts` and `server/credential-broker/` (so no code passes the vend to `create_approval_request`, security P3-4).
12. **Logger (security P3-6).** `vend-audit.ts` imports the root `logger` and never accepts a child logger from a caller.
13. **Simplifications adopted.** `isGithubInjectHost` is an exact, case-sensitive match (no case-folding or trailing-dot stripping; PR-1 has no raw input). `canonicalizeVendAction` is a two-member discriminated union (no explicit graphql branch). The runtime key allowlist drops unknown keys (no counting). Guard 5 row 3 ("sixth list") is replaced by "the iron-proxy `secrets` extractor returns a host outside the four → RED". The 189 vitest keeps one in-suite mutation row (the commented-out tenth name stays green).
14. **A-1 honesty (simplicity challenge).** In PR-1 nothing in the cc factory reads the broker flag, so the off / throws / fell-back paths exercise the same code; the test states that and additionally asserts the broker flag reader is called ZERO times while the SDK env is built, which is the property that keeps the paths byte-equal until PR-3. The approval-queue dimension of A-3 is meaningful in `cc-approval-fail-closed` (the tool-call path), not in `vend-decision.test.ts`, whose deps take no queue reader; the vend-decision A-3 table varies the flag subreason and the fake store's contents (no row, pending, approved matching).
15. **Planned-file counts.** Files to Edit gains `server/sentry-scrub.ts`, `test/approval/permission-callback-gated-branch.test.ts`, `test/approval/cc-allow-source-pin.test.ts` and a scrub test; the Split Assessment count is ~42 files.

### Precedent diff (Phase 4.4)

- Debounced Sentry mirror: precedent `server/approval/flag.ts` `reportReadFailure` (process-level timestamp, `FLAG_READ_FAILURE_REPORT_TTL_MS`); `vend-audit.ts` keys the same pattern by `(reason, subreason)`.
- CHECK widening by catalog lookup: precedent `180_approval_request.sql` section 4 (`pg_get_constraintdef(oid) ~ '\ysource\y'` drop loop on `inbox_item`); 189 adds the exactly-one RAISE and `contype = 'c'`.
- Lock-then-refuse down: precedent `184_legal_acceptance.down.sql`; 189 folds it into one `DO` block.
- Detailed flag reader: precedent `readAgentSandboxUnixDenyDetailed` (missing client ⇒ `fellBack: true`).

## Overview

PR-1 of the credential broker sequence the CTO ruled on #11637 (2026-11-19). It adds the parts of the broker that do not touch the network: a default-off broker flag, a vend tool name on the approval tool set, a CHECK-only migration that admits that name on `approval_request`, a vend-decision module that consumes an approved action-bound row outside the tool-call path, the refusal and audit signals, and one source for the four GitHub inject hosts. Nothing in production changes behaviour: no production module calls the decision module, and no CA, router, iron-proxy, mTLS hook, `NO_PROXY` change or `SandboxNetworkAccess` allow ships here (those are PR-3; the iron-proxy image mirror is PR-2).

It also finishes #11635: the last piece of that issue is census and fail-closed sweep coverage of the new vend name.

## Research Reconciliation — Spec vs. Codebase

| Brief or ADR claim | Reality on `main` (2026-11-19) | Plan response |
|---|---|---|
| ADR-311 D4: "a `credential-vend` tool name in `APPROVAL_REQUIRED_TOOLS`" | The set holds `mcp__soleur_platform__*` FQNs; `readCcMcpAllowlist` prefixes `mcp__soleur_platform__` before `isApprovalRequiredTool`, so only a prefixed name is refused by the cc throw. | Name is `mcp__soleur_platform__credential_vend` (CTO Q1). The audit line keeps the hyphenated action name `credential-vend`. |
| "the tools census ... must still refuse it as an MCP tool" | Every `APPROVAL_REQUIRED_TOOLS` member is asserted `gated`; a `gated` name on the legacy runner with the queue off falls to the in-memory Owner card (`permission-callback.ts`, the legacy no-verdict branch), where Approve is an allow. | `TOOL_TIER_MAP` entry is `blocked` (CTO Q1): denied before any approval or card code on both runners, with no edit to `permission-callback.ts`. Census reads "gated except the vend, which is blocked". |
| ADR-311 D4 also names "a proposal path that creates the pending row" | `create_approval_request` writes the row AND an `inbox_item`; without a vend card, Owners would see an `unverifiable` entry. | Deferred to PR-3 with the hook and the card (CTO Q4). PR-1 refuses `no-approval` and writes nothing. |
| "Per-class canonical_action is built through canonical.ts" | `canonical.ts` `SPECS` and `render.ts` `PHRASES` are `Record<ApprovalToolName, ...>`; a ninth member forces entries in both. | Split the set: `APPROVAL_TOOL_CALL_TOOLS` (the eight) plus `CREDENTIAL_VEND_TOOL`; `SPECS`/`PHRASES` typed over the eight; a separate `canonicalizeVendAction` (CTO Q2, Q3). |
| "a migration that widens ONLY the CHECK" | The CHECK is an inline column constraint in 180 (auto-named). Migrations are immutable (`scripts/lint-migration-immutability.sh`). `migration-180-approval-request.test.ts` loops `APPROVAL_REQUIRED_TOOLS` over 180's text. | New `189_*` migration; the 180 test is pinned to a frozen literal of the eight names (CTO F1). |
| "no unconsumed approval row bound to the action → refused" | No read-only "find live row by hash" RPC exists; `list_live_approvals(p_conversation)` + `consume_approval(id, hash, conversation)` do. | Lookup through those two existing RPCs; no new SQL function (CTO Q5). |
| "one source of truth for the four GitHub inject hosts" | The four hosts live only in the spike harness (`connect-router.mjs`, `policy.yaml`/`policy.mjs`, `iron-proxy.config.tmpl.yaml`, `lib/harness.sh`). | New `server/credential-broker/inject-hosts.ts`; a consistency test imports the `.mjs` exports and parses the YAML/sh as text (CTO Q10). Spike files are not edited. |
| CTO comment on #11637: "the CLO confirms this in the memo's addendum" (A-6) | No A-6 addendum exists on PR #12900's branch head (CLO L3). | Merge precondition: the A-6 addendum lands in PR #12900 before it merges (see Merge Preconditions). |
| `readRuntimeFlagDetailed` reports a fallback | It reports `fellBack: false` when no Flagsmith client is configured, so an env mirror alone could turn a flag on (CTO Q6). | New reader `readCredentialBrokerFlagDetailed` following the `readAgentSandboxUnixDenyDetailed` pattern: missing client also reads as fell-back, and fell-back means off. |

## Research Insights

### Premise Validation (Phase 0.6)

- #11635 is OPEN, no closing PR; its substance (cc gate, ExecutionGrants, fail-closed switch, runner census) is on `main` (ADR-309 addenda 2026-11-05). The remaining piece is census coverage of the vend name. Premise holds.
- #11637 is OPEN; CTO ruling of 2026-11-19 read in full. ADR-311 (adopting), ADR-325 (adopting), ADR-309 read (Decision, flag-off posture, sentinel discipline, "Adding a gated tool", #11635 addendum).
- PR #12897 (SandboxNetworkAccess arm) is OPEN. It edits `cc-dispatcher.ts`, `permission-callback.ts`, `agent-env.ts`, `sandbox-network-access.ts`, `test/cc-dispatcher-real-factory.test.ts`, ADR-325 and `model.c4`. This plan edits none of those except one literal in `test/cc-dispatcher-real-factory.test.ts` (rebase after #12897).
- PR #12900 (DPIA memo) is OPEN; memo read from `origin/feat-dpia-rescreen-egress-injector`.
- Collision pre-check: #11635 none; #11637 names #12897, #12899 (roadmap docs, no file overlap), #12900. No duplicate implementation in flight.
- Migration ordinal: highest on `main` is 188, so 189 is next. Provisional: re-check at ship (`workflow-patterns/2026-06-30-migration-number-collision-mid-pipeline.md`).

### Property List (Phase 0.6b)

- P1. With the broker flag off, unresolvable, or answered from the env mirror, no vend is ever allowed, and no approval row is read, created or consumed (A-2, A-3).
- P2. A vend is allowed only by consuming exactly one approved, unexpired, action-bound row whose hash equals the hash of exactly the request vended; a second consume of the same row fails (ADR-311 D4, D5).
- P3. The vend name can never run as an MCP tool: the cc env allowlist throws on it, no runner registers it, and a model tool call naming it is denied with no row and no card (#11635, ADR-309 sentinel discipline).
- P4. No persisted artifact of a vend carries a path, query, header value, body, workspace id or user id (B-3, B-4); `canonical_action` holds only the memo section 2 per-class fields with no body (B-5).
- P5. The four GitHub inject hosts have one source, and every list that names them agrees with it (B-10 precursor).
- P6. The SDK proxy and `NO_PROXY` variables are byte-equal to today's on the flag-off, flag-failed and unentitled paths, and no CA, router or proxy process is created (A-1).
- P7. The migration admits exactly one new tool name and is reversible without destroying approval records.

### Cut List (Phase 0.6b)

- Proposal path (create pending row on miss) → P2 does not need it in a dark PR → deferred to PR-3 (CTO Q4).
- GraphQL canonical schema → no property in PR-1 (GraphQL is refused, B-6) → cut (CTO Q7).
- Raw request classifier (path parsing, receive-pack parsing) → P2 is testable on pre-classified input; the classifier consumes iron-proxy plaintext (B-3 surface) → PR-3 (CTO F3).
- Vend approval card → no row can exist in PR-1 → PR-3 (CTO Q3).
- A dedicated "find live approval" RPC → `list_live_approvals` + atomic `consume_approval` already buy P2 → cut (CTO Q5).
- `emitWorkspaceActionContext` reuse → it carries `actor` and `workspaceId`, which B-4 forbids → a dedicated emitter instead (CTO Q8).
- `reportSilentFallback`/`warnSilentFallback` for refusals → they add `feature`, `op`, `err`, a second error line and a Sentry user scope, outside B-4 → a direct constant-message capture instead (CTO Q8).

### Relevant files (all under `apps/web-platform/` unless noted)

- `server/approval/tools.ts` — the set, `isApprovalRequiredTool`, the census (`classifyGatedTools`).
- `server/approval/canonical.ts` — `SPECS`, `canonicalizeAction`, `handlerArgsKey`, `computeActionHash` (HMAC via HKDF over `SENTRY_USERID_PEPPER`).
- `server/approval/render.ts` (`PHRASES`, `fieldRows`), `server/approval/view-model.ts` (`readStoredApproval`), `server/approval/reattach.ts` (`asCanonical`, `reemitLiveApprovals`).
- `server/approval/service.ts` — `listLiveApprovals`, `consumeApproval` (never throws; only DB `consumed: true` is a consume).
- `server/approval/flag.ts` — the `approval-queue` read pattern (identity `role: "prd"`, `orgId` = workspace; debounced read-failure report).
- `server/tool-tiers.ts` — `TOOL_TIER_MAP` (no `blocked` entry today).
- `server/cc-dispatcher.ts` `readCcMcpAllowlist` — the approval-required throw (unchanged).
- `lib/feature-flags/server.ts` — `RUNTIME_FLAGS`, `readRuntimeFlagDetailed`, `readAgentSandboxUnixDenyDetailed`.
- `server/logger.ts` — warn and above become Sentry breadcrumbs; error with `err` becomes an exception.
- `apps/web-platform/infra/vector.toml` `app_container_warn_filter` — JSON lines ship to Better Stack only at pino level >= 40.
- `supabase/migrations/180_approval_request.sql` — CHECK, guard trigger, `create_approval_request`, `consume_approval`, `list_live_approvals`, section 4 CHECK-widening loop.
- `supabase/migrations/184_legal_acceptance.down.sql` — lock-then-refuse down precedent; `188_*.sql` — `SET LOCAL lock_timeout = '5s'`.
- `test/approval/{tools-census,runner-census,cc-approval-fail-closed,migration-180-approval-request,legacy-push-owner-fallback,gate-flow}.test.ts`, `test/build-allowed-tools-census.test.ts`, `test/helpers/expected-tool-tiers.ts`, `test/approval-guard1-mutation.test.sh`, `test/cc-dispatcher-real-factory.test.ts`.
- Spike harness: `test/infra/egress-injector-spike/{connect-router.mjs,policy.mjs,policy.yaml,iron-proxy.config.tmpl.yaml,lib/harness.sh,approval-hook.mjs}`.
- `plugins/soleur/skills/flag-set-role/scripts/flip.sh` `FLAG_ENV_VARS`; `plugins/soleur/test/flip-flag-map-parity.test.sh`.

### Institutional learnings applied

- `2026-10-19-...-a-code-first-runtime-flag-needs-the-flip-map.md` — code-first `RUNTIME_FLAGS` entry needs its `FLAG_ENV_VARS` entry or the parity test reds in another shard.
- `2026-10-30-the-plan-said-the-audit-line-reaches-better-stack-and-the-shipper-drops-info.md` — info lines reach neither Better Stack nor Sentry; the Observability block below cites level per line.
- `2026-11-06-a-guard-on-the-registrar-result-is-not-a-guard-on-the-published-set...md` — assert the set the consumer reads.
- `2026-11-05-flipping-an-unwired-invariant-leaves-the-sibling-census-saying-unwired.md` — grep every test and doc by subject when changing an approval invariant.
- `best-practices/2026-06-22-union-widening-sweep-must-include-hardcoded-op-list-contract-tests.md`, `2026-05-07-tsc-not-source-grep-enumerates-exhaustiveness-rails.md` — run `tsc --noEmit` to enumerate exhaustiveness sites, not grep alone.
- `2026-09-24-editing-an-already-applied-migration-during-review-breaks-the-dev-ledger.md` — never edit an applied migration; review fixes go in a new file.
- `2026-05-13-mirror-with-debounce-vs-report-silent-fallback-for-high-cardinality-surfaces.md` — debounce the refusal mirror.
- `2026-07-19-a-self-graded-mutation-battery-went-vacuous-twice...md` — have the battery's positive control deleted by a reviewer to prove it reds.

### Functional overlap (Phase 1.5b)

`soleur:engineering:discovery:functional-discovery`: 3/3 registries answered, no tool with this function; nothing installed. Community discovery (1.5): no uncovered stack.

### External research decision (Phase 1.6)

Skipped: the mechanism is internal (approval RPCs, flag substrate, logger) and fully measured by ADR-325's spike; no third-party API is called in PR-1.

## Technical Rulings Summary

Full table in `knowledge-base/project/specs/feat-one-shot-credential-broker-core-pr1/decision-challenges.md`. Ruled by CTO agent and CLO agent, 2026-11-19; the load-bearing ones are restated where they bind an implementation phase below.

## Implementation Phases

TDD order (`cq-write-failing-tests-before`): each phase writes its tests first, sees them red, then implements.

### Phase 1 — Tool name, tier and census (closes #11635's remainder)

1. `server/approval/tools.ts`:
   - `APPROVAL_TOOL_CALL_TOOLS` = the existing eight (renamed constant; the eight literal lines keep their order so `approval-guard1-mutation.test.sh` G1-7a can be re-anchored on one line).
   - `CREDENTIAL_VEND_TOOL = "mcp__soleur_platform__credential_vend"`.
   - `APPROVAL_REQUIRED_TOOLS = [...APPROVAL_TOOL_CALL_TOOLS, CREDENTIAL_VEND_TOOL] as const`; types `ApprovalToolName` (nine) and `ToolCallApprovalToolName` (eight); `isApprovalRequiredTool` unchanged in shape (nine); add `isToolCallApprovalTool`.
   - Module comment: the vend is the one `blocked`-tier member, a non-tool name consumed only by `server/credential-broker/vend-decision.ts`; pointer to the ADR-309 addendum.
2. `server/tool-tiers.ts`: `"mcp__soleur_platform__credential_vend": "blocked"` with a comment (never registered; `blocked` denies before any approval or card code on both runners).
3. Tests:
   - `test/approval/tools-census.test.ts`: "exactly the nine" (eight tool-call + vend); tier assertion "every member is `gated` except `CREDENTIAL_VEND_TOOL`, which is `blocked`"; `classifyGatedTools` still fully classified (the vend is not gated so it is neither unclassified nor exempt); env-allowlist loop now covers nine names (literal `toHaveLength(9)`, vend included — `CC_MCP_ALLOWLIST=credential_vend` throws the static message); sweep: the vend in a registered list is `unexpectedRequired` (new self-test row); `CC_GRANT_WIRED_APPROVAL_TOOLS` still exactly `[push]`.
   - `test/approval/runner-census.test.ts`: `SHORT` already derives from the set, so the existing "cc-dispatcher registers no approval name by literal" loop covers the vend; add an explicit assertion that neither runner nor any builder in `BUILDERS` names `credential_vend`, plus a floor that `SHORT` has nine entries.
   - `test/approval/cc-approval-fail-closed.test.ts`: the `test.each` loops iterate `APPROVAL_TOOL_CALL_TOOLS` (floor: 8, and `APPROVAL_REQUIRED_TOOLS` 9); the non-vacuity tier test reads "gated except the vend, blocked"; new describe "the vend name as an MCP tool call" on BOTH runners (legacy and cc deps), approval-queue on AND off: `canUseTool("mcp__soleur_platform__credential_vend", {...})` is denied, `submit`/`consume`/`readStatus` are called zero times, `sendToClient` and `abortableReviewGate` are never called, no card (CLO L5 A-3 pin, CTO Q2).
   - `test/approval/legacy-push-owner-fallback.test.ts`, `test/approval/gate-flow.test.ts`: per-tool `test.each` and the `SAMPLES` presence check iterate `APPROVAL_TOOL_CALL_TOOLS`.
   - `test/build-allowed-tools-census.test.ts` + `test/helpers/expected-tool-tiers.ts`: add `EXPECTED_BLOCKED = ["credential_vend"]`, include it in `EXPECTED_TOOL_TIERS` and the key-count sum, keep it out of `expectedRegistered`; assert the vend is in no booted `platformToolNames` (legacy or cc) (CTO F2).
   - `test/cc-dispatcher-real-factory.test.ts`: the `toHaveLength(8)` literal near the "registered x crm-lead x c4 on" case becomes 9 (and its comment); the not-in-`allowedTools` loops already cover the vend.
   - `test/approval-guard1-mutation.test.sh`: re-anchor G1-7a on the `APPROVAL_TOOL_CALL_TOOLS` closing line; update test titles that say "eight"; add a row G1-7g: "vend name re-tiered to `gated`" must red arm (b) of the vend describe (amendment 3).

### Phase 2 — Canonical action for the vend (CLO B-5)

1. `server/approval/canonical.ts`:
   - `SPECS: Record<ToolCallApprovalToolName, ToolSpec>`; `canonicalizeAction` and `handlerArgsKey` throw `unsupported_tool` for `CREDENTIAL_VEND_TOOL` (tool-call entry points never canonicalize a vend).
   - `canonicalizeVendAction(kind, fields)` — the only vend builder. Strict per-class zod schemas (`.strict()`, no extra keys):
     - `git-push`: `{ kind: "git-push", host, repository, updates: [{ ref, old, new }] (min 1; shas match COMMIT_SHA_RE or the all-zero sha), capabilities: string[], push_options: string[] }`.
     - `rest`: `{ kind: "rest", method: "POST"|"PUT"|"PATCH"|"DELETE", host, repository, path, query, body_sha256 (64 hex) }`.
     - `graphql` and any other kind: throw `unsupported_tool` (refused upstream; no schema, CTO Q7).
     - `host` must be a member of `GITHUB_INJECT_HOSTS`. No body field exists in either schema.
   - Returns `{ v: 1, tool: CREDENTIAL_VEND_TOOL, fields }`. `computeActionHash` accepts the vend tool only when `action.fields.kind` is one of the two vend kinds (an action built by `canonicalizeVendAction`); a vend action shaped like a tool-call action throws `bad_hash_input`.
2. `server/approval/render.ts`: `PHRASES: Record<ToolCallApprovalToolName, Phrase>`; `renderApprovalView` throws a static error for the vend (no card in PR-1; PR-3 owns the copy-deck card that names the repository, B-6).
3. `server/approval/view-model.ts` and `server/approval/reattach.ts`: `asCanonical` / `readStoredApproval` treat a vend row as `unverifiable` without calling render; `reemitLiveApprovals` skips vend rows with `continue` (today a render throw lands in the outer catch and drops every later card in the conversation, CTO Q3).
4. Tests: `test/approval/canonical-vend.test.ts` (each field mutation flips the hash; extra key, host mismatch, non-member host, GET method, graphql kind, body field → throw; vend through `canonicalizeAction`/`handlerArgsKey` → `unsupported_tool`; known-answer hash with the test pepper); `test/approval/reattach-vend-row.test.ts` (a live vend row ahead of a live push row: the push card is still re-sent; the vend row reads `unverifiable`).

### Phase 3 — Migration 189 (CLO A-3 shape)

> **Amended (CTO F17-F22, 2026-11-29).** The up file is frozen byte for byte, comments included, at blob `be5ddc29d0ad372f41b8011dc65b9910e5711625`, which dev applied; a correction to it would need a new migration. Items 2-4 below describe the first draft: the down is one `DO` block, the verify sentinel asserts all nine names are mentioned, and the test compares the three files with frozen text.

1. `supabase/migrations/189_approval_request_credential_vend.sql` (one transaction, `SET LOCAL lock_timeout = '5s'`):
   - A `DO` block drops every CHECK on `public.approval_request` whose `pg_get_constraintdef` matches `\ytool_name\y`, and `RAISE`s unless it dropped exactly one (CTO F1(3)).
   - `ALTER TABLE public.approval_request ADD CONSTRAINT approval_request_tool_name_check CHECK (tool_name IN (<the eight>, 'mcp__soleur_platform__credential_vend')) NOT VALID;` then `VALIDATE CONSTRAINT`.
   - Technical comment only: the name is inert while the `credential-broker` flag is off; no processing claims (CLO L4). No other object changes.
2. `189_approval_request_credential_vend.down.sql`: `LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;` count rows with the vend name; if any, `RAISE` a static message with the count saying the broker's rollback is the `credential-broker` flag off, not this down; else drop the nine-name CHECK and restore the eight-name CHECK (`NOT VALID` + `VALIDATE`). Never deletes rows (CTO F1).
3. `supabase/verify/189_approval_request_credential_vend.sql`: catalog sentinel rows (`bad=1` on drift): exactly one CHECK on `approval_request` mentions `tool_name`; it is named `approval_request_tool_name_check`, is validated (`convalidated`), and admits the vend name.
4. Tests (`test/supabase-migrations/189-approval-request-credential-vend.test.ts`, comment-stripped SQL tokenized like the 180 test): the up CHECK name set equals `APPROVAL_REQUIRED_TOOLS` exactly (nine, as a set); the down CHECK set equals `APPROVAL_TOOL_CALL_TOOLS` (eight); the up file contains no `CREATE`, `DROP TABLE`, `GRANT`, `REVOKE`, `FUNCTION`, `POLICY` or `TRIGGER` token (widens ONLY the CHECK); the exactly-one guard and the down's lock-before-count and RAISE are present; mutation rows (drop the RAISE, add a tenth name, remove the lock) red the checker. `test/approval/migration-180-approval-request.test.ts`: the CHECK assertion pins a frozen literal of the eight names (180 is immutable) and the title keeps "eight".

### Phase 4 — Broker flag (CLO A-2)

1. `lib/feature-flags/server.ts`: `"credential-broker": "FLAG_CREDENTIAL_BROKER"` in `RUNTIME_FLAGS` with a comment (dark; read only through `server/credential-broker/flag.ts`; per-workspace identity; fail-closed: an env-mirror or missing-client answer never turns it on; creating the Flagsmith feature is an operator action). Add `readCredentialBrokerFlagDetailed(identity)` that returns `{ value, fellBack }` with `fellBack = client() === null || snapshot is a fallback snapshot` (the `readAgentSandboxUnixDenyDetailed` shape).
2. `.env.example`: `FLAG_CREDENTIAL_BROKER=0` with a comment ("do not set to 1 anywhere; the broker ignores the mirror").
3. `plugins/soleur/skills/flag-set-role/scripts/flip.sh`: `["credential-broker"]="FLAG_CREDENTIAL_BROKER"`.
4. `server/credential-broker/flag.ts`: `resolveCredentialBrokerFlag({ workspaceId, userId })` returns `{ on: true } | { on: false, subreason: "off" | "read-failed" | "fell-back" | "no-workspace" }`. Null workspace → `no-workspace` without a read. Read throws → `read-failed` (debounced report, as `approval/flag.ts`). `fellBack` → `fell-back`. Only `{ value: true, fellBack: false }` is on.
5. Flag-literal tests that enumerate `Record<FlagName, boolean>` gain the key (`lib/feature-flags/server.test.ts`, `test/feature-flag-provider.test.tsx`, `test/c4-workspace.test.tsx`; `tsc --noEmit` enumerates the rest).
6. Tests `test/credential-broker/flag.test.ts` (CLO L1(a)): each resolves off — feature absent in the Flagsmith answer; Flagsmith throws; no client configured with `FLAG_CREDENTIAL_BROKER=1`; Flagsmith failed and the mirror says `1`; null workspace. Only a live Flagsmith `true` is on.

### Phase 5 — Inject hosts, one source (B-10 precursor)

1. `server/credential-broker/inject-hosts.ts`: `GITHUB_INJECT_HOSTS = Object.freeze(["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"] as const)` and `isGithubInjectHost(host)` (exact, case-folded, trailing-dot stripped; no wildcard). Import-free.
2. `test/credential-broker/inject-hosts-consistency.test.ts`: exact set equality with the four, against `INJECT_HOSTS` imported from `connect-router.mjs`, the policy `inject_hosts` (via `policy.mjs`/`policy.yaml` as `test/egress-injector-policy.test.ts` does), the `allowlist` and `secrets` rule hosts parsed from `iron-proxy.config.tmpl.yaml`, and the `permitted;DNS:` name constraints parsed from `lib/harness.sh`. Any list differing, or naming a host outside the four, reds. A floor asserts each extractor found four entries (a broken extractor is red, not vacuously green). Spike files are not edited (CTO Q10); production code never imports from `test/`.

### Phase 6 — Vend decision and audit (P1, P2, P4)

1. `server/credential-broker/vend-audit.ts`: `emitCredentialVendLine(fields)` and `reportVendRefusal(fields)`.
   - Allowed keys only (a frozen allowlist enforced at runtime, unknown keys dropped and counted in a test): `session`, `request_id`, `source`, `host`, `method`, `class`, `reason`, `subreason`, `outcome`, `approval_id`, `action_sha256` (12 hex). Never `workspace_id`, a user id, path, query, header or body (B-4; CLO L2).
   - `host` goes through `isGithubInjectHost`; a non-member is logged as the fixed token `other`. `subreason` is from a closed union (consume reasons from `ConsumeRejectReason`, static codes, and `list-failed:` / `rpc_error:` with a code from the closed `VEND_RPC_CODES`, CTO F4); never a Postgres message, details or hint (CLO L2(1)).
   - Consumed: one pino `info` line, message `credential-vend vended`, with `outcome: "vended"`, carrying `approval_id`, no `action_sha256` (journal only).
   - Refused: one pino `warn` line, message `credential-vend refused`, with `outcome: "refused"` (ships to Better Stack; never a Sentry breadcrumb, CLO L7) plus one `Sentry.captureMessage("credential-vend refused", { level: "warning", tags: { reason, subreason }, extra: <allowlisted fields> })`, no `user`, no `request` context, debounced per `(reason, subreason)` with a TTL like `FLAG_READ_FAILURE_REPORT_TTL_MS`. Not `reportSilentFallback` (CTO Q8).
2. `server/credential-broker/vend-decision.ts`: `decideVend(deps, binding, request)`; pure apart from injected `deps` = `{ readFlag, listLive, consume, hashKey?, audit, now, randomId }`. `binding = { sessionId, workspaceId, conversationId, requesterUserId }` comes from the server-side session registry only, never from request fields (B-7). `request = { host, method, kind: "git-push" | "rest" | "graphql" | "unknown" | "read", fields }`, already classified. `request_id` is generated server-side by `deps.randomId()`.
   Order (CTO F3), each refusal emitting one audit refusal and returning `{ allow: false, reason, subreason? }`:
   0. Flag → `flag-off` (subreasons from Phase 4). Nothing else runs: no host check, no RPC.
   1. Binding: any missing or non-UUID field → `binding-invalid`.
   2. Host not in `GITHUB_INJECT_HOSTS` → `not-allowlisted`.
   3. Kind: `graphql` → `graphql-refused`; `read` → `read-not-supported`; `unknown` → `unclassified`.
   4. `canonicalizeVendAction` throws → `invalid-action`.
   5. `computeActionHash` throws → `approval-unavailable` / `key-unavailable` (or `bad-hash-input`).
   6. `listLive(conversationId)` throws → `approval-unavailable` / `list-failed`. Filter `tool_name === CREDENTIAL_VEND_TOOL && action_sha256 === hash && workspace_id === binding.workspaceId`. None → `no-approval`; `pending` → `pending` (carries `approval_id` and truncated hash); anything other than `approved` → `no-approval`.
   7. `consume({ id, hash, conversationId })`: `consumed: true` → `{ allow: true, approvalId }` and the info line; else → `consume-failed` with the consume reason as subreason (`expired` is one; amendment 7).
   PR-1 has exactly one allow: a consumed approval (CTO F3). `consumed` means "approval spent", not "write delivered" (ADR-325 R-list).
3. Tests `test/credential-broker/vend-decision.test.ts` (fake deps; synthesized ids only):
   - A-3: flag off / read-failed / fell-back, with approval-queue both on and off and a live APPROVED matching vend row present in the fake store → `flag-off`; `listLive` and `consume` called zero times; the flag read once.
   - No row → `no-approval`, zero `consume` calls, no row created (the deps expose no create).
   - Approved matching row → allow; a second identical call → refused (`consume-failed`/`already_consumed` from the fake that models the atomic UPDATE).
   - Hash binding: each field of the git-push action (repository, ref, old, new) mutated after approval → `no-approval`; a row for another conversation or workspace → `no-approval`.
   - Pending row → `pending`; GraphQL, read, unknown kinds → their reasons, zero RPCs; non-member host → `not-allowlisted`, zero RPCs; list throw → `approval-unavailable`.
4. Tests `test/credential-broker/vend-audit.test.ts` (CLO L2 test): for every refusal reason and for a vend, the pino object's key set and the captured Sentry event's `tags`/`extra` key sets are subsets of the allowlist; no `user`/`request` on the event; canary path, query, body and header strings passed in `fields` never appear in any captured payload; consumed lines have no `action_sha256`; debounce emits one Sentry event per `(reason, subreason)` window and still emits every pino line.
5. Tests `test/credential-broker/dark-boundary.test.ts` (CTO Q9): a comment-stripped source scan over `server/`, `lib/`, `app/` finds no import of `server/credential-broker/` outside that directory (so `agent-env.ts`, `cc-dispatcher.ts` and every runner stay untouched); a floor asserts the scan read at least N files; a fabricated importer string reds the scanner (self-test).

### Phase 7 — A-1 pin at the SDK-options boundary

`test/credential-broker/a1-env-parity.test.ts` (CTO Q12, CLO L5): drive the cc real factory (the `test/cc-dispatcher-real-factory.test.ts` harness pattern, in a new file to stay clear of #12897's edits) with the real `buildAgentEnv` and fixed synthetic inputs (workspace id, token, port), on four paths: broker flag off; broker flag read throws; broker flag fell-back; session unentitled with the broker flag ON. Assert:

- Entitled paths: the six variables (`HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`, and lower-case forms) in the SDK `options.env` equal a pinned golden literal (the proxy URL with the synthetic token, and `NO_PROXY` byte-equal to today's list, `github.com,*.github.com` included). Whichever of this PR and #12897 lands second regenerates the golden (this PR rebases after #12897, so it is written against post-#12897 `main`).
- Unentitled path: the six keys are absent (`Object.hasOwn` false), not merely undefined.
- No path spawns a child process beyond the forwarder the entitled path already spawns, and no file matching a CA/cert pattern is created (spawn and fs spies).

### Phase 8 — ADR addenda

- ADR-309 addendum (dated 2026-11-19, "fires on the merge of PR #12967"): the vend name `mcp__soleur_platform__credential_vend` joins `APPROVAL_REQUIRED_TOOLS` as its one `blocked`-tier, non-tool member; the non-tool consumer is `server/credential-broker/vend-decision.ts` (list + atomic consume, no proposal path yet); Option E stays deferred for tool payloads; the "Adding a gated tool" checklist gains a line recording the vend exception and why (steps 1-3 differ: `canonicalizeVendAction`, no card yet). Silent on hook placement and key custody (CLO L5 r9).
- ADR-311 addendum: open item 1 ("Can an approved ADR-309 row be consumed by a non-tool caller?") answered in part — yes, by the dark decision module; proposal path and card deferred to PR-3; Decisions 1 and 6 unchanged (no credential-bearing surface ships; no public wording).
- No ADR-325 edit (PR #12897 edits it); no new ADR (this extends ADR-309 and answers an ADR-311 open item).

## Files to Create

1. `apps/web-platform/server/credential-broker/flag.ts`
2. `apps/web-platform/server/credential-broker/inject-hosts.ts`
3. `apps/web-platform/server/credential-broker/vend-audit.ts`
4. `apps/web-platform/server/credential-broker/vend-decision.ts`
5. `apps/web-platform/supabase/migrations/189_approval_request_credential_vend.sql`
6. `apps/web-platform/supabase/migrations/189_approval_request_credential_vend.down.sql`
7. `apps/web-platform/supabase/verify/189_approval_request_credential_vend.sql`
8. `apps/web-platform/test/supabase-migrations/189-approval-request-credential-vend.test.ts`
9. `apps/web-platform/test/credential-broker/flag.test.ts`
10. `apps/web-platform/test/credential-broker/inject-hosts-consistency.test.ts`
11. `apps/web-platform/test/credential-broker/vend-decision.test.ts`
12. `apps/web-platform/test/credential-broker/vend-audit.test.ts`
13. `apps/web-platform/test/credential-broker/dark-boundary.test.ts`
14. `apps/web-platform/test/credential-broker/a1-env-parity.test.ts`
15. `apps/web-platform/test/approval/canonical-vend.test.ts`
16. `apps/web-platform/test/approval/reattach-vend-row.test.ts`

## Files to Edit

1. `apps/web-platform/server/approval/tools.ts`
2. `apps/web-platform/server/approval/canonical.ts`
3. `apps/web-platform/server/approval/render.ts`
4. `apps/web-platform/server/approval/view-model.ts`
5. `apps/web-platform/server/approval/reattach.ts`
6. `apps/web-platform/server/tool-tiers.ts`
7. `apps/web-platform/lib/feature-flags/server.ts`
8. `apps/web-platform/.env.example`
9. `plugins/soleur/skills/flag-set-role/scripts/flip.sh`
10. `apps/web-platform/test/approval/tools-census.test.ts`
11. `apps/web-platform/test/approval/runner-census.test.ts`
12. `apps/web-platform/test/approval/cc-approval-fail-closed.test.ts`
13. `apps/web-platform/test/approval/migration-180-approval-request.test.ts`
14. `apps/web-platform/test/approval/legacy-push-owner-fallback.test.ts`
15. `apps/web-platform/test/approval/gate-flow.test.ts`
16. `apps/web-platform/test/build-allowed-tools-census.test.ts`
17. `apps/web-platform/test/helpers/expected-tool-tiers.ts`
18. `apps/web-platform/test/cc-dispatcher-real-factory.test.ts` (one literal; rebase after #12897)
19. `apps/web-platform/test/approval-guard1-mutation.test.sh`
20. `apps/web-platform/lib/feature-flags/server.test.ts`, `apps/web-platform/test/feature-flag-provider.test.tsx`, `apps/web-platform/test/c4-workspace.test.tsx` (flag-literal records; `tsc --noEmit` is the enumerator)
21. `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`
22. `knowledge-base/engineering/architecture/decisions/ADR-311-credential-broker-mechanism-measured-before-built.md`

Explicitly NOT edited (A-4, #12897 collision): `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `apps/web-platform/components/settings/web-egress-toggle.tsx`, `apps/web-platform/lib/web-egress-disclosure.ts`, the DPA template, GDPR Policy, the Article 30 register, `server/permission-callback.ts`, `server/sandbox-network-access.ts`, `server/agent-env.ts`, `server/cc-dispatcher.ts`, ADR-325, `knowledge-base/engineering/architecture/diagrams/*.c4`, and every file under `test/infra/egress-injector-spike/`.

## Open Code-Review Overlap

Ran `gh issue list --label code-review --state open -L 200` and filtered bodies for every path above (2026-11-19). Matches: #3829 (CI gate for new Sentry monitor types in `sentry-scrub.ts`), #3740 (post-merge Sentry smoke workflow), #3739 (extract a `reportSilentFallbackWithUser` helper). Disposition: acknowledge all three. None is about the vend branch this PR adds to `scrubSentryEvent`, and folding any of them in would widen scope past the brief.

## Merge Preconditions (CLO A-6, L3)

- `gh pr view 12897 --json state` and `gh pr view 12900 --json state` both report `MERGED` before ship arms auto-merge. If either is OPEN, ship waits on it with `Monitor` (a bounded `until` loop over `gh pr view <N> --json state`), never a background poll loop.
- (CLO L6, 2026-11-29, supersedes L3's vehicle and marker) #12900 merged without the addendum, so it lands through the separate docs PR #13158, merged before this PR. Ship checks that `git show origin/main:knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md | grep -cF 'Superseded 2026-11-29 (#12897, merged 2026-11-19)'` prints 1. No comment on #12900 is needed.
- This branch is rebased on `main` after both merge, and CI is green with the arm present (the A-1 golden is regenerated against post-#12897 `main`).
- Migration 189's ordinal is re-checked against `origin/main` (next free number) before merge.

## Operator Actions (production writes; not done by this pipeline)

- ACTION 1 (before the first flag flip in ANY environment, including the dev B-0 synthetic flip; not merge-blocking): create the `credential-broker` Flagsmith feature, default off in every environment with no segment override, and set the mirror `FLAG_CREDENTIAL_BROKER=0` in Doppler `dev` and `prd`. Command, run by the operator at a terminal in this worktree: `cd /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-credential-broker-core-pr1 && bash /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-credential-broker-core-pr1/plugins/soleur/skills/flag-create/scripts/create.sh credential-broker --flagsmith-only --description "Credential broker vend decision (#11637). Dark."`, then the Doppler mirror through `soleur:flag-set-role credential-broker prd off`. Tracked on #11637 (CLO L1(d)); evidence with a `soleur:flag-list` read.

No other production write: no flag flip, no `gh workflow run` against prod. Migration 189 applies through the normal merge path; it is additive and reversible.

## User-Brand Impact

- **If this lands broken, the user experiences:** a founder's existing approval cards stop re-sending on reconnect (a vend row breaking `reemitLiveApprovals`), or an approval-required action is wrongly answered from the in-memory card because the vend name was mis-tiered. In the dark state no user can trigger a vend.
- **If this leaks, the user's data is exposed via:** a log line or Sentry event carrying a repository path, raw query or body from a vend request (B-3/B-4), or a credential vended without a consumed approval if a later PR wires a caller to a decision module that allows on a non-approval path.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one wrongly vended GitHub credential lets an agent push to one founder's repository without their approval, which is a single-user brand incident; ADR-311 carries the same threshold.

`requires_cpo_signoff: true` — CPO sign-off before `soleur:work` (Domain Review below). `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "no runtime liveness in PR-1: the decision module has no production caller. Build-time liveness is the census, dark-boundary and vend-decision suites in CI; runtime liveness arrives with the PR-3 hook."
  cadence: "per CI run"
  alert_target: "CI required check (vitest)"
  configured_in: "apps/web-platform/test/credential-broker/, apps/web-platform/test/approval/"

error_reporting:
  destination: "Sentry (SENTRY_DSN, web-platform project) via Sentry.captureMessage in server/credential-broker/vend-audit.ts; pino warn line shipped to Better Stack through vector.toml app_container_warn_filter (level >= 40)"
  fail_loud: "pino warn 'credential-vend refused' {outcome: refused, reason, subreason} and a Sentry warning 'credential-vend refused' tagged reason/subreason"

failure_modes:
  - mode: "vend refused (any reason: flag-off, binding-invalid, not-allowlisted, graphql-refused, read-not-supported, unclassified, invalid-action, approval-unavailable, no-approval, ambiguous-approval, pending, consume-failed, internal)"
    detection: "Sentry warning event (layer: Sentry) debounced per (reason, subreason); pino warn line (layer: pino -> Vector -> Better Stack)"
    alert_route: "Sentry issue 'credential-vend refused'; Better Stack log search for the message credential-vend refused"
  - mode: "broker flag read failed or answered from the env mirror"
    detection: "refusal flag-off with subreason read-failed / fell-back on the Sentry event (layer: Sentry, debounced per reason and subreason) and the pino warn line (layer: pino -> Vector -> Better Stack); a Flagsmith failure is also reported by the shared flag reader, as for every runtime flag (CLO L8)"
    alert_route: "Sentry issue 'credential-vend refused' with the subreason tag"
  - mode: "approval RPC failure during list or consume"
    detection: "PR-3 alert input (CTO F27, no caller in PR-1): consume-failed (rpc_error or unknown) and flag-off/read-failed. list: refusal approval-unavailable, subreason list-failed[:code]; consume: refusal consume-failed, subreason rpc_error[:code] with the approval id (the approval may or may not be spent); codes from the closed VEND_RPC_CODES, never DB text (layer: Sentry + pino warn)"
    alert_route: "Sentry issue 'credential-vend refused' with the subreason tag"
  - mode: "vended (approval consumed)"
    detection: "pino info line 'credential-vend vended' outcome=vended (layer: pino, host journal only, by design per CTO Q8 / CLO L2); durable record is the consumed approval_request row (consumed_at)"
    alert_route: "none (not an error); queried from approval_request"
  - mode: "migration 189 drift (CHECK missing, unvalidated, or a second tool_name CHECK)"
    detection: "supabase/verify/189_approval_request_credential_vend.sql catalog sentinel (bad=1) run through run-verify.sh; the up migration RAISEs unless exactly one CHECK is replaced"
    alert_route: "migration apply failure fails the deploy job (GitHub Actions)"

logs:
  where: "pino JSON on the web-platform container: warn and above shipped by Vector to Better Stack; info in the host journal (journald-soleur.conf)"
  retention: "Better Stack 90 days; host journal until the 1 GB SystemMaxUse cap rotates it; Sentry 90 days"

discoverability_test:
  command: "grep -c '\"credential-vend refused\"' apps/web-platform/server/credential-broker/vend-audit-keys.ts"
  expected_output: "1"
```

The discoverability command proves that the message string the Better Stack search and the Sentry issue key on is declared once, as a constant, in the one emitter; `expected_output` is the literal count printed.

## Encryption Posture

```yaml
at_rest:
  - store: "public.approval_request (existing Supabase Postgres table; migration 189 changes only a CHECK)"
    mechanism: "unchanged from migration 180: Supabase-managed Postgres storage encryption"
    evidence: "no new store; posture inherited from ADR-309 and migration 180 (canonical_action nulled 30 days after the terminal state by sweep_approvals)"
    defends_against: "disk or backup media theft at the provider"
    does_not_defend: "a service-role or SQL-level reader, who sees canonical_action (including a REST vend's path and raw query under B-5) in the live row for up to 30 days after the terminal state"
    disclosed_as: "PA-38 (unchanged in PR-1; broker rows are written only after B-8)"
    live_verification: "supabase/verify/180_approval_request.sql and verify/189 catalog sentinels"
in_transit:
  - connection: "none new; the decision module calls existing approval RPCs over the existing service-role Supabase client (TLS, certificate verification on)"
    tls: "unchanged"
    cert_verification: "on"
    does_not_defend: "a compromised server process, which holds the service-role key"
    disclosed_as: "unchanged"
```

## Guard Contract

### Guard 1 — Vend name refused as an MCP tool

**Property.** No path lets `mcp__soleur_platform__credential_vend` run, or create an approval row, as a tool call.

**Assembly.** Three chokepoints: `readCcMcpAllowlist` in `server/cc-dispatcher.ts` (env promotion); the cc registry function `soleurPlatformToolsForTests` plus the registrar output (registration); `createCanUseTool`'s tier branch in `server/permission-callback.ts` (a call), reached by both runners. Behind them, `canonicalizeAction`/`handlerArgsKey` refuse the vend as a second layer.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-tier the vend to `gated` in `TOOL_TIER_MAP` | RED (tools-census tier test, cc-approval-fail-closed vend describe) |
| 2 | Remove the vend from `APPROVAL_REQUIRED_TOOLS` (env throw no longer fires) | RED (tools-census env-allowlist loop with the nine-name floor) |
| 3 | Add the vend to `CC_GRANT_WIRED_APPROVAL_TOOLS` after the compliant push name | RED (`[...CC_GRANT_WIRED_APPROVAL_TOOLS]).toEqual([PUSH])` and sweep self-test) |
| 4 | Guard's own dispatch: the vend describe iterates an empty runner list | RED (floor: both runners exercised) |
| 5 | `canonicalizeAction` accepts the vend | RED (canonical-vend test) |

**Harness rows:** deleting the vend describe's `expect(submit).toHaveBeenCalledTimes(0)` leaves row 1 green only for the deny half, so the describe also asserts zero RPC calls separately; must-PASS: a gated tool-call tool (`email_send`) with the queue on still reaches the gate flow in the same harness.

### Guard 2 — Flag-off refuses before any approval read

**Property.** With the broker flag not live-on, `decideVend` performs no approval RPC and returns `flag-off`.

**Assembly.** One chokepoint: step 0 of `decideVend`, fed by `resolveCredentialBrokerFlag` over `readCredentialBrokerFlagDetailed`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move the flag check after the list call (reorder, not delete) | RED (listLive call count 0 with an approved row present) |
| 2 | Treat `fellBack` as on | RED (fell-back arm with mirror `1`) |
| 3 | Missing Flagsmith client reads as not fell-back | RED (no-client arm) |
| 4 | Guard's own dispatch: the A-3 table is empty | RED (floor on the number of flag arms x queue states) |

**Harness rows:** a must-PASS row with a live `true` and a matching approved row allows; removing the fake store's approved row makes that must-PASS row red, proving the allow arm is exercised.

### Guard 3 — Audit field allowlist (B-3, B-4)

**Property.** Every pino object and Sentry event the vend path emits carries only allowlisted keys and no request path, query, header or body text.

**Assembly.** Two emit sites, both in `vend-audit.ts` (`emitCredentialVendLine`, `reportVendRefusal`); `dark-boundary` and a grep assertion pin that no other file in `server/credential-broker/` calls `logger` or `Sentry`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `workspace_id` to the emitted object | RED |
| 2 | Pass `fields.path` through into `extra` | RED (canary string found) |
| 3 | A second emit call added in `vend-decision.ts` | RED (only-emitter grep) |
| 4 | Sentry `user` set on the event | RED |

**Harness rows:** the canary test fails if the canary is not actually passed into the inputs (assert the input contains it); must-PASS: a refusal with every allowlisted key set passes.

### Guard 4 — Migration widens only the CHECK

**Property.** Migration 189 replaces exactly one CHECK and admits exactly the nine names; its down restores exactly the eight without deleting rows.

**Assembly.** The three SQL files (up, down, verify), comments stripped and whitespace collapsed outside literals, each EQUAL to a frozen literal in the test (CTO F8, 2026-11-29). Rows 1-4 are RED by that equality; the newest migration that declares the CHECK is compared with `APPROVAL_REQUIRED_TOOLS`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a tenth name to the up CHECK | RED |
| 2 | Remove the exactly-one RAISE | RED |
| 3 | Down drops the lock or adds a DELETE | RED |
| 4 | Up adds a GRANT or a function | RED |

**Harness rows:** the checker run against the raw file with a commented-out tenth name stays green (comments stripped), proving the tokenizer is what is tested.

### Guard 5 — Inject-host consistency

**Property.** Every list naming the GitHub inject hosts equals `GITHUB_INJECT_HOSTS`.

**Assembly.** Five lists: `connect-router.mjs` `INJECT_HOSTS`, policy `inject_hosts`, iron-proxy `allowlist`, iron-proxy `secrets` rule hosts, harness CA name constraints.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `gist.github.com` to the source tuple | RED |
| 2 | Extractor for the YAML returns zero hosts | RED (per-extractor floor of four) |
| 3 | A second compliant list plus a sixth list that differs | RED |

**Harness rows:** must-PASS: the lists in a different order and case pass (set equality, case-folded).

### Guard 6 — Dark boundary

**Property.** No module outside `server/credential-broker/` (and tests) imports from it.

**Assembly.** Source scan over `apps/web-platform/{server,lib,app}`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `cc-dispatcher.ts` imports `decideVend` | RED |
| 2 | Scanner reads zero files | RED (file-count floor) |
| 3 | A dynamic `import("@/server/credential-broker/...")` in a second file after a compliant first | RED |

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-309 with a dated addendum (Phase 8): vend name, `blocked` tier, non-tool consumer, checklist exception.
- Amend ADR-311 with a dated addendum: open item 1 answered in part.
- No new ADR; ADR-325 untouched.

### C4 views

No C4 change. Checked against `model.c4`, `views.c4`, `spec.c4`: (a) external human actors — none new (the founder/Owner who approves is already modeled with the approval queue); (b) external systems — GitHub is already modeled, and PR-1 opens no new connection to it; (c) containers/data stores — `approval_request` lives in the existing Supabase container; the `egressInjector` container is ADR-325's pending element assigned to PR-3; (d) access relationships — none change (no caller of the decision module). Confirm with a green `plugins/soleur/test/c4-count-parity.test.sh` run at work time.

### Sequencing

ADR-325 stays `adopting`; it becomes `accepted` at PR-4 per the CTO order.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** CTO agent rulings Q1-Q12 and F1-F3 (2026-11-19) fixed the name, tier, canonical split, lookup, flag semantics, audit shape, module placement, migration up/down, test sweep and decision order. All are folded into the phases above.

### Legal

**Status:** reviewed
**Assessment:** CLO agent rulings L1-L5 (2026-11-19): A-2 met at merge with the feature absent under four conditions (tests incl. fell-back with mirror `1`; `.env.example` `0`; operator action before any flip; tracked on #11637); the B-4 subset is compliant with closed-set subreasons, normalized host, server-generated request id and no hash on consumed lines; merge only after #12897 and #12900 MERGED, with the A-6 addendum added to #12900; no LAWFUL_BASIS comment or register edit; run `soleur:gdpr-gate`. Nothing re-opens the screen if the addenda stay silent on hook placement and key custody.

### Product/UX Gate

**Tier:** none (no UI-surface file in Files to Create/Edit; the vend card is PR-3)
**Decision:** CPO sign-off requested for the `single-user incident` threshold (see decision-challenges.md)
**Agents invoked:** soleur:product:cpo (sign-off)
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "A broker runtime flag, default off in every environment" [brief] | Phase 4; Operator ACTION 1 | mapped |
| 2 | "A vend tool name in apps/web-platform/server/approval/tools.ts. The tools census and the cc dispatcher's approval-required throw must still refuse it as an MCP tool." [brief] | Phase 1; Guard 1 | mapped |
| 3 | "A migration that widens ONLY the approval_request.tool_name CHECK to add the vend name, with its .down.sql." [brief] | Phase 3; Guard 4 | mapped |
| 4 | "A pure vend-decision module: flag off → refused `flag-off` with no row. No unconsumed approval row bound to the action (repo, ref, commit) → refused. A matching row is consumed exactly once, by action hash. Per-class canonical_action is built through server/approval/canonical.ts, with no body stored (CLO gate B-5)." [brief] | Phases 2 and 6; Guard 2 | mapped |
| 5 | "Refusals mirrored to Sentry, and a `credential-vend` action line carrying ids only: no path, query, header value or body (CLO gates B-3/B-4)." [brief] | Phase 6 (vend-audit); Guard 3 | mapped |
| 6 | "One source of truth for the four GitHub inject hosts (github.com, api.github.com, uploads.github.com, codeload.github.com), with a consistency test." [brief] | Phase 5; Guard 5 | mapped |
| 7 | "#11635's remaining piece: census and fail-closed sweep coverage of the vend name (test/approval/cc-approval-fail-closed.test.ts, runner-census.test.ts, tools-census)." [brief] | Phase 1 tests | mapped |
| 8 | "A-1: the SDK proxy and NO_PROXY variables are byte-equal on the flag-off, flag-resolution-failed and unentitled paths, and no CA, router or iron-proxy is created. Pin it with a test." [brief] | Phase 7 | mapped |
| 9 | "A-2: the flag defaults off everywhere, and a resolution failure means off." [brief] | Phase 4 tests; ACTION 1 | mapped |
| 10 | "A-3: a vend is refused with the flag off whatever the approval-queue state, and refused when no row exists. Migration shape and down tests." [brief] | Phases 3 and 6 tests | mapped |
| 11 | "A-4: no edit to docs/legal/**, the published legal mirror, web-egress-toggle.tsx copy, DPA Schedule 4 or GDPR Policy section 9." [brief] | NOT-edited list; AC | mapped |
| 12 | "A-6: merge ONLY after PR #12897 ... and PR #12900 ... are MERGED on main." [brief] | Merge Preconditions | mapped |
| 13 | "Observability per hr-observability-as-plan-quality-gate: cite the Sentry and pino/Better Stack layer for every new error path." [brief] | Observability | mapped |
| 14 | "Production writes ... Do not do them; name each as one plain ACTION." [brief] | Operator Actions | mapped |
| 15 | "Use `Closes #11635` and `Ref #11637` in the PR body." [brief] | Header note; AC | mapped |
| 16 | "no session CA, router, iron-proxy, mTLS hook, NO_PROXY change or SandboxNetworkAccess allow ... and no reference to any iron-proxy image" [brief] | NOT-edited list; Guard 6; AC | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `server/credential-broker/flag.ts`, `lib/feature-flags/server.ts`, `.env.example`, `flip.sh` | asks 1, 9 | asked |
| `tools.ts`, `tool-tiers.ts`, census and sweep test edits | asks 2, 7 | asked |
| `canonical.ts`, `canonical-vend.test.ts` | ask 4 | asked |
| `render.ts`, `view-model.ts`, `reattach.ts`, `reattach-vend-row.test.ts` | — | inferred — justification: the type split in ask 4 forces `PHRASES`/`fieldRows` changes, and a vend row must not break card re-send for other tools (CTO Q3) |
| `legacy-push-owner-fallback`, `gate-flow`, `build-allowed-tools-census`, `expected-tool-tiers`, `cc-dispatcher-real-factory`, `approval-guard1-mutation`, flag-literal test edits | — | inferred — justification: existing contract tests break on the union widening (hr-type-widening-cross-consumer-grep); without these edits CI is red |
| Migration 189 up/down/verify and shape test; `migration-180` test pin | asks 3, 10 | asked |
| `vend-decision.ts`, `vend-decision.test.ts` | asks 4, 10 | asked |
| `vend-audit.ts`, `vend-audit.test.ts` | ask 5 | asked |
| `inject-hosts.ts`, consistency test | ask 6 | asked |
| `a1-env-parity.test.ts` | ask 8 | asked |
| `dark-boundary.test.ts` | ask 16 | asked |
| ADR-309, ADR-311 addenda | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; the vend name and non-tool consumer extend ADR-309 and answer ADR-311 open item 1 |
| Merge Preconditions (A-6 addendum check) | ask 12 | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `plugins/soleur`, `knowledge-base`
- Planned files: 38 (16 create + 22 edit entries, counting item 20 as three files) | Estimated changed lines: ~1,600 (tests dominate: ~1,000)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the file and line thresholds are exceeded, but the CTO ruled PR-1 as one unit (2026-11-19 comment on #11637), and the natural seam (tool name + migration vs decision module) would land a ninth approval name with no consumer, or a consumer of a name the CHECK refuses. Roughly half the edited files are one-line contract-test updates forced by the single union widening.

## Acceptance Criteria

### CLO legal gates

- [x] **A-1** `test/credential-broker/a1-env-parity.test.ts` passes on four paths (broker flag off, flag read throws, flag fell-back, unentitled with the flag on): the six proxy variables equal the pinned golden on entitled paths and are absent on the unentitled path; no extra child process and no CA/cert file is created.
- [x] **A-2** `test/credential-broker/flag.test.ts` passes: feature absent, Flagsmith error, no client with mirror `1`, fell-back with mirror `1`, and null workspace all resolve off; only a live Flagsmith `true` is on. `.env.example` has `FLAG_CREDENTIAL_BROKER=0`. Operator ACTION 1 is tracked on #11637 as due before any flip.
- [x] **A-3** `vend-decision.test.ts` passes the flag-off table with approval-queue on and off and a live approved matching row present: every case refused `flag-off` with zero list and zero consume calls; a missing row is refused `no-approval` with zero consume calls and no create capability in deps. The 189 shape test and its down test pass.
- [x] **A-4** `git diff --name-only origin/main...HEAD` lists no path under `docs/legal/`, `plugins/soleur/docs/pages/legal/`, nor `components/settings/web-egress-toggle.tsx`, `lib/web-egress-disclosure.ts`, the DPA template, GDPR Policy or the Article 30 register.
- [x] **A-5 (scope guard)** `git grep -nE "iron-proxy|ironproxy" -- apps/web-platform/server apps/web-platform/lib apps/web-platform/supabase` returns nothing new from this PR (no image reference; spike files under `test/infra/` are unchanged).
- [x] **A-6** At ship, `gh pr view 12897 --json state` and `gh pr view 12900 --json state` both report `"MERGED"` before auto-merge is armed; the memo on `origin/main` carries the A-6 addendum marker `Superseded 2026-11-29 (#12897, merged 2026-11-19)` exactly once (CLO L6, PR #13158); the branch is rebased after both and CI is green.
- [x] **B-3/B-4** `vend-audit.test.ts` passes: key sets are subsets of the allowlist; no `user`/`request` on Sentry events; canaries for path, query, header and body are absent from every captured payload; consumed lines carry no `action_sha256`.
- [x] **B-5** `canonical-vend.test.ts` passes: git-push and REST actions hold exactly the memo section 2 fields with `body_sha256` and no body key; extra keys, host mismatch and non-write methods throw.

### Functional

- [x] `CC_MCP_ALLOWLIST=credential_vend` throws the static approval-required message (tools-census).
- [x] The cc sweep reports the vend as `unexpectedRequired` if registered; no runner or builder source names it (runner-census).
- [x] A tool call naming the vend is denied on both runners with approval-queue on and off, with zero approval RPC calls and no card (cc-approval-fail-closed).
- [x] An approved matching row is consumed once and allows once; the second identical call is refused.
- [x] A live vend row does not stop `reemitLiveApprovals` from re-sending a later push card.
- [x] The inject-host consistency test passes with per-extractor floors.
- [x] `dark-boundary.test.ts` passes: nothing outside `server/credential-broker/` imports it.
- [x] `bash plugins/soleur/test/flip-flag-map-parity.test.sh` passes.
- [x] `bash apps/web-platform/test/approval-guard1-mutation.test.sh` passes with G1-7a re-anchored and G1-7g added.
- [x] `cd apps/web-platform && npx tsc --noEmit` is clean; the full `vitest` suite is green.
- [x] `bash plugins/soleur/test/c4-count-parity.test.sh` is green.
- [x] ADR-309 and ADR-311 addenda are present, dated 2026-11-19, worded "fires on the merge of PR #12967", silent on hook placement and key custody.
- [x] `soleur:gdpr-gate` has run on the diff (CLO L4).
- [x] The PR body contains `Closes #11635` and `Ref #11637`.

## Test Scenarios

1. Flag off (each subreason) x approval-queue {on, off} x {no row, pending row, approved matching row} → `flag-off`, zero RPCs.
2. Flag on, no row → `no-approval`; pending → `pending` with approval id; approved → allow; replay → refused.
3. Flag on, approved row for (repo, ref, old, new) and a request with one field changed → `no-approval`.
4. Flag on, row in another conversation or workspace with the same hash input → `no-approval`.
5. GraphQL, read, unknown kinds; non-member host; malformed binding → their reasons, zero RPCs.
6. Tool call `mcp__soleur_platform__credential_vend` on legacy and cc runners, queue on and off → denied, no RPC, no card.
7. `CC_MCP_ALLOWLIST` naming `credential_vend` alone and in mixed lists → throws.
8. Migration 189 up admits nine names; down restores eight; down with a vend row present raises (verified by the shape test's static assertion).
9. A-1 env parity on four paths.
10. Audit allowlist with canaries for every refusal reason.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. It is filled here; keep it filled.
- `consumed` means approval spent, not write delivered; do not word any log, ADR or comment as "pushed".
- The migration ordinal 189 and the ADR addenda dates are provisional until ship re-checks them against `origin/main`.
- `test/cc-dispatcher-real-factory.test.ts` and ADR-325 are edited by #12897; this PR touches only one literal in the former and nothing in the latter, and rebases after #12897.
