---
title: "feat(egress): credential broker PR-3b1 — transport-neutral vend core, iron-proxy adapter and shared conformance table"
type: feat
date: 2026-12-05
updated: 2026-12-09
slug: feat-credential-broker-pr3b-topology
branch: feat-credential-broker-pr3b-11637
issue: 11637
closes: none
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(egress): credential broker PR-3b1 — transport-neutral vend core, iron-proxy adapter and shared conformance table

## Enhancement Summary

**Deepened on:** 2026-12-09 (after the plan review of the same day).
**Sections enhanced:** Proposed Solution PR-3b1 items 1-5 (decision order, contract, conformance table rows 39-46),
Files to Edit, PR-3b1 phases, Guard 8, Guard 9, Acceptance Criteria, Research Insights (learnings), Dependencies.
**Agents used:** security-sentinel, test-design-reviewer, learnings-researcher, a verify-the-negative and
post-edit self-audit pass, the CTO agent (rulings F95-F99); plan review before it: DHH, Kieran, code-simplicity,
architecture-strategist, spec-flow-analyzer, CTO (devex), CPO, a sharp-edges pass, CTO rulings F81-F94, CLO L-j.

### Key Improvements

1. The core refuses the credential stand-in anywhere but the single `Authorization` header (F95): the one
   token-leak path a substituting carrier opens.
2. Structural refusals gain request framing, a canonical request-target and method exactness; the latch is
   re-checked after every await (F96), closing the race between a gate pass and a concurrent flag-off.
3. The conformance table compares complete observations with `toEqual`, splits multi-variant rows, pins timing,
   and lands red before the core (F99); Guard 9 cannot be satisfied by an echoing or early-returning harness.
4. The hash-key move is pinned by digests recorded on main before the move, and the shell guard that anchors on the
   moved code is in Files to Edit.

### New Considerations Discovered

- `test/approval-guard1-mutation.test.sh` anchors on the code F81 moves.
- `dark-boundary.test.ts`'s equality assertion must be rewritten for a directory-prefix key.
- The inject-host census must match whole literals; a substring match flags about 35 unrelated URL strings.
- Only `vend-decision.test.ts` builds `VendDeps`.

## Overview

[Updated 2026-12-09] **This plan is scoped to one shippable dark PR, PR-3b1.** On 2026-12-09 the operator added a
constraint to PR-3b of the credential broker (#11637, epic #9842): a later interception point (Cloudflare Sandbox, a
possible later interception point, untested, owned by #9859 Arm D; ADR-325 option B) may replace iron-proxy, so the
vend policy must live once, in a core with no iron-proxy, gRPC or Cloudflare type, behind one adapter contract and
one shared conformance table. With that constraint PR-3b grew far past one PR (about 46-48 files and 3,200-3,500
lines), so the CTO split it (F74, revised by F74a, F87, F89 and F93; `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md`):

- **PR-3b1 (this plan, built by this branch):** the transport-neutral core (`intercept-contract.ts`, `intercept.ts`,
  `classify.ts`, `egress-policy.ts`, `fast-forward.ts`, `session-scope.ts`), the injected action-hash key (F76), the
  `session-restart-required` reason and its text, the iron-proxy adapter run **in-process only**
  (`server/egress-adapters/iron-proxy/`), the shared conformance table with its fake world and two harnesses, the
  blocking transport-boundary guard, the inject-host census, and the ADR-325 Decision 1 addendum carrying the
  "Does not carry to Cloudflare" list that the PR body quotes. The production code it moves is the env-reading
  action-hash key into `server/approval/hash-key.ts` (F81; callers change only their import path). Nothing is
  spawned, nothing in production calls the core, no token is minted, no flag is read, no infrastructure is applied;
  the merge releases and deploys the app with that code uncalled. Ships dark; no public or legal wording changes
  (ADR-311 Decision 6).
- **PR-3b2 (next PR; not built by this plan):** the iron-proxy carrier: the bake and F49 build-time `cosign verify`,
  the per-session chain (CA, router, injector, hook process, watchdog, `chain-dead`), the hook `main.ts` and its
  esbuild bundle, the dispatcher's socketpair handler, the env/flag/arm changes, the scoped mint, the
  `credential-vend-refused`, `egress-chain-dead` and `approval-vend-unshown` rules and runbook beside their emitters,
  AC-B16 (the approve off switch, in the same merge as the vend-row creator, F87), the token half of
  `session-scope.ts` (F89), the CI measurement, the A-5 record, the ADR-325 placement and custody amendment, C4 and
  memo section 15. Specified below under "PR-3b2"; every phase, AC list and Files list of this plan covers PR-3b1
  only. At PR-3b1's ship step (blocking) the PR-3b2 and PR-3c sections are committed as their own plan file on a
  separate branch `feat-credential-broker-pr3b2-11637` cut from main, with a draft PR saying `Ref #11637` (F93:
  archive-kb archives every plan file added or modified on a branch, so the new file cannot be created here).

The order is:

- **PR-3a0** (merged 2026-12-06, #13625): mirror-workflow signing (CTO F22).
- **PR-3a** (merged 2026-12-07, #13692): approval surfaces and migration 198, dark (CTO F23).
- **Housekeeping** (merged 2026-12-09, #13798): migration 199, one approval rollback order, one RPC adapter.
- **PR-3b1 (this plan):** as above.
- **PR-3b2 (after PR-3b1):** the iron-proxy carrier, as above. **The CLO re-screen of memo section 13 item 5 gates
  PR-3b.** Status (Domain Review → Legal): plan re-screen done 2026-12-05 (AC-L1..L12); amendment re-screen done
  2026-12-09 (AC-L13..L15); a diff re-screen is owed on **each** of PR-3b1 and PR-3b2 before it merges (CLO L-i).
- **PR-3c (after PR-3b2, before PR-4):** the B-1 and B-11 stores (CTO F30), specified below.

Every PR says `Ref #11637`; PR-4 closes it.

Sources:

- PR-3a plan (merged 2026-12-07, archived):
  `knowledge-base/project/plans/archive/20261207-201555-2026-12-04-feat-credential-broker-pr3-session-topology-plan.md`.
  Its Research Insights, PR-3a items and AC-A ids are referenced here by content.
- Rulings F1-F65: `knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/decision-challenges.md`
  (F36-F50 are also in the PR-3a0 record, `knowledge-base/project/specs/archive/20261206-184125-feat-credential-broker-pr3a0-11637/decision-challenges.md`);
  F66 onward (this plan, 2026-12-09): `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md`.

## Research Reconciliation — Spec vs. Codebase

| Claim (ruling, memo or brief) | Reality on main f47b83d2a4 | Plan response |
|---|---|---|
| "The narrow allow needs #12906" (ADR-325 note of 2026-11-18) | #12906 open; SDK still CACHES at 0.3.328 and 0.3.332 (ADR-278 addendum 2026-12-01) | CTO F4: revocation lives at the hook and the chain, never at the arm; a cached allow reaches only the router, and the credential exists only in the injector. PR-3b amends ADR-325 |
| "Narrow GitHub-host allow" covers GitHub | `github.com` and `api.github.com` are admitted by `allowedDomains` (`ENTITLED_EGRESS_DOMAINS`, `agent-runner-sandbox-config.ts:259-263`, set `:703` when a GitHub token is present) before the arm is asked; only `uploads.github.com` and `codeload.github.com` reach the arm | PR-3b tests both paths: the arm for the two hosts it sees, the session-level route for the two admitted ones (memo s13 items 3 and 5; CTO F5) |
| Census HIT on `inject-hosts.ts` (2026-11-29 comments) | Resolved on main by a one-literal permit (`cron-egress-firewall.test.sh:1532-1537`) | PR-3b names no registry literal in `server/` (the binary is baked to a generic path, CTO F2) |
| Dependency review: obligations 7 (restore pin) and 8 (signing) "land together" | CTO F22 places 8 in PR-3a0; 7 stays in PR-3b | Signing first and restore second never exposes restore to an unsigned image. Recorded for the CLO re-screen |
| The hook holds "an HMAC key" (ADR-325) | The action-hash key is HKDF-derived from `SENTRY_USERID_PEPPER` (`canonical.ts:22, 336-342`) | Superseded by CTO F13: the hook holds no secret; the dispatcher derives the 32-byte action-hash subkey and passes only that over the socketpair |
| Obligation 10 needs a deploy-time running-digest check | `ci-deploy.sh` sets `IMAGE_VERIFY_MODE` with default `enforce`; the binary is baked from a pinned digest and checked at build time | CTO F31: met by construction, subject to CLO confirmation; no new deploy-time check |

### [Updated 2026-12-09] Plan vs. the merged PR-3a (#13692, 4957c52df4) and #13798 (fc914e24c8)

Verified on disk at f3c7c78745 (rebased onto origin/main today). `WP/` = `apps/web-platform/`.

| Plan claim (2026-12-05) | Reality on disk | Plan response |
|---|---|---|
| PR-3b declares `graphql-refused` and `body-too-large` (CTO F34) | Both already in `VEND_REASONS` (`vend-audit-keys.ts`, 16 entries) and in `VEND_AGENT_TEXT` (`vend-agent-text.ts`, typed `Record<VendReason, Text>`) | PR-3b1 adds `session-restart-required`, PR-3b2 adds `chain-dead`, each beside its emitter (F79b; with agent text; the Record type makes a missing text a compile error). `push-not-vended` stays unbuilt (AC-L7 admitted discovery) and its mention in the `VEND_REASONS` comment is removed |
| The hook calls `create_vend_approval_request` | PR-3a shipped `createVendApprovalRequest` (`vend-create.ts`, the only TS caller; refuses over-cap bodies before any RPC; deadline `VEND_CREATE_DEADLINE_MS`) | The core's `deps.createVend` sends `{kind, host, fields, bodyBytes}`; PR-3b2's dispatcher handler calls `createVendApprovalRequest` and computes the hash (F78); never re-implemented |
| 3 MiB cap lives in the hook port | `VEND_BODY_CAP_BYTES` is a core leaf (`vend-limits.ts`), shared with `vend-create.ts`; the spike's 3 MiB equals iron-proxy `max_request_body_bytes: 3145728`; ~4 MiB is grpc-js's default receive limit (`approval-hook.mjs` comment on `BODY_CAP_BYTES`) | Core cap stays core; the two iron-proxy numbers are adapter/infra and listed under "Does not carry to Cloudflare" |
| `_method` refusal at `canonical.ts:297` | No `_method` code: the refusal is structural (rest schema `query: z.literal("")` plus `.refine(isVendRestEndpoint)`); `canonical-vend.test.ts` covers `_method=DELETE` | AC-A8's classifier is new work in the core classifier (not in `canonical.ts`) |
| Raw-request classifier exists in some form | Absent: no `Method-Override` anywhere in `server/`, `lib/`, `test/credential-broker/` | Built in PR-3b1 (`classify.ts`, core, transport-neutral; F73) |
| `policy.mjs` is "asserted import-free" | It imports `node:crypto`, `node:zlib` and npm `graphql`; `test/egress-injector-policy.test.ts` asserts "no server or network import", not import-free | Wording corrected; the production port is a TS core module |
| Sentry rules and runbook "moved from PR-3a" | Neither `credential-vend-refused` nor `approval-vend-unshown` is in `issue-alerts.tf` or `alert-reference.json`; the runbook does not exist; the `approval-vend-unshown` op emitter exists (`server/approval/ops.ts`); the gate script is repo-root `scripts/sentry-alert-reference-gate.sh` | `approval-vend-unshown` in PR-3b2 with the `ops.ts` fingerprint edit (F87; PR-3b1 adds no rule); `credential-vend-refused` and the runbook in PR-3b2 beside the hook emitter |
| "The real per-session token, scoped to the session allowlist" (item 6) | The session token is minted UNSCOPED: `cc-dispatcher.ts` "Issue A" block calls `generateInstallationToken(id, { minRemainingMs })` with no `repositories` or `permissions`; `git-auth.ts` also mints unscoped. `github-app.ts` `generateInstallationToken` already accepts `repositories` and `permissions` (both in its cache key). No "session repo allowlist" concept exists in code | New work: one core source for the allowlist (`session-scope.ts`, PR-3b1, AC-B20), feeding the classifier now and the broker mint in PR-3b2 (constraint 4, AC-L15). The flag-off token stays byte-equal (A-1) |
| Dispatcher calls the approval RPCs with its client | #13798 added `toApprovalRpcClient` (`server/approval/rpc-client.ts`); every non-test call site narrows through it (Guard 1, `rpc-client-single-narrowing.test.ts`) | PR-3b2: the dispatcher's socketpair handler wraps its client with `toApprovalRpcClient` before `createVendApprovalRequest`, `listLiveApprovals`, `consumeApproval` |
| The hook holds only the dispatcher-derived 32-byte action-hash subkey (CTO F13, AC-B11, AC-L3: no `SENTRY_USERID_PEPPER` in its env) | `decideVend` calls `computeActionHash(...)`, which calls `hmacActionText(text)`, which calls `deriveApprovalHashKey()` with its default `process.env.SENTRY_USERID_PEPPER`; no parameter carries a pre-derived key. In a hook process without the pepper every write would refuse `approval-unavailable` / `key-unavailable` | The derived key becomes an injected input of the core (CTO F76: `computeActionHashWithKey`, `VendDeps.actionHashKey()`); the dispatcher-side callers (`vend-create.ts`, `gate-flow.ts`, `view-model.ts`, `reattach.ts`) keep the env default, and a known-answer test pins the hook-path hash equal to the dispatcher-path hash |
| RPC names | `create_vend_approval_request` (mig 198), `list_live_approvals`, `consume_approval` (`service.ts`); no vend-specific consume RPC; mig 199 changes only `anonymise_approval_request`'s return | The three socketpair requests map 1:1 to these |
| Line citations | Moved: forwarder spawn `spawnEgressForwarder` in `cc-dispatcher.ts` (inside `if (webEgressEntitled && mode.runRepoLifecycle)`), teardown sites (close path, factory-throw path, `reResolveWarmWebEgress`); the "reaper" is now the startup orphan reaper; `decideVend` starts 2 lines later; `CanUseToolContext` carries `sandboxNetworkEgress?: { isLive }` | Code cites content anchors, never line numbers (`cq-cite-content-anchor-not-line-number`) |
| A-5 needs "the newest signed mirror+verify pair" | Exists: mirror run 47706845678 (2026-12-06, `mode=mirror-zot targets=2 signed=2`) and verify run 47725888587 (2026-12-07T00:58Z, 3 h later, `signed=2 unsigned_refused=0`), posted on #11637 | AC-B8/AC-L8 record these two ids. F49 (PR-3a0 review) adds a build-time `cosign verify` (AC-B22, PR-3b2) |
| F51 assigned the server-side `fast_forward` computation to PR-3b | The 2026-12-05 plan never mentions it; no module computes it; `canonical.ts` hashes whatever `fast_forward` the fields carry | PR-3b1 adds `fast-forward.ts` (CTO F77, F86, AC-B21); an agent-supplied value is ignored (never read) |
| AC-L13 (CLO, first draft) names "a dependency-cruiser rule with an empty baseline" | `.dependency-cruiser.cjs` and `scripts/constraint-gates.sh` are generated ("do not hand-edit"), the gate is informational, and only the auto-recovery workflow `fix-constraints-stage-a.yml` runs it; `tsPreCompilationDeps: false` also elides type-only edges | A blocking vitest closed-allowlist scan replaces it (CTO F68; CLO L-f reworded AC-L13) |
| PR-3a's archive paths | Plan: `knowledge-base/project/plans/archive/20261207-201555-2026-12-04-feat-credential-broker-pr3-session-topology-plan.md`; rulings: `knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/decision-challenges.md`; PR-3a0 rulings (F36-F50): `knowledge-base/project/specs/archive/20261206-184125-feat-credential-broker-pr3a0-11637/decision-challenges.md` | Sources list updated |

## Research Insights

**Premise validation.** As in the PR-3a plan (Research Insights). A-5: CTO F9 rules the 12-02 mirror and verify runs valid; signing (obligation 8, PR-3a0) needs a newer signed mirror+verify pair before PR-3b, which runs during PR-3a review.

**[Updated 2026-12-09] Premise validation (re-run).** #11637 open (PR-4 closes it); #9842, #9859 and #12906 open; PR-3a0 #13625, PR-3a #13692 and #13798 merged; the signed pair exists (runs 47706845678 and 47725888587, #11637 comments of 2026-12-06/07); the Doppler mirror `FLAG_CREDENTIAL_BROKER=0` is set in dev and prd and the Flagsmith feature is not created yet (#11637 comment of 2026-12-08), so the flag reads off. Collision pre-check: the only open PR naming #11637 is this branch's draft #13848. Every 2026-12-05 file:line citation was re-checked; the deltas are in the reconciliation table above. Nothing cited is stale in a way that changes the plan's shape except the unscoped session token (new work) and the classifier (new work, not partial).

**[Updated 2026-12-09] Cloudflare Sandbox interception API (verified via Context7, `/websites/developers_cloudflare_sandbox`, sources developers.cloudflare.com `sandbox/network/call-an-authenticated-api/`, `sandbox/get-started/build-a-coding-agent-runner/`, `containers/configuration/outbound-traffic/`).** On a Durable Object with a container: `await this.ctx.container.interceptOutboundHttps("<host or *>", this.ctx.exports.<Gateway>)` and `interceptAllOutboundHttp(this.ctx.exports.Outbound({ props: {} }))`; the gateway is `class <Gateway> extends WorkerEntrypoint<Env> { async fetch(request: Request): Promise<Response> }` imported from `cloudflare:workers`; the container's TLS is re-signed by Cloudflare's CA at `/etc/cloudflare/certs/cloudflare-containers-ca.crt` (clients pointed at it with `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`); `container.start({ enableInternet: false })` limits the container to intercepted hosts. The API is the Containers API on `ctx.container`, used by the Sandbox SDK docs. **Not verified** (and therefore not load-bearing in this plan): any request-body size limit on the outbound entrypoint, whether `props` can carry a per-session binding that the sandbox cannot forge, and streaming semantics of `request.body`. Cloudflare is named here only as a possible later interception point, untested, owned by #9859 Arm D (CLO AC-L14). This plan does not say that a Cloudflare handler passes or would pass the conformance table; it requires only that the table and the core take no iron-proxy, gRPC or Cloudflare type, so a later handler can be run against the table without a core change.

**[Updated 2026-12-09] Property List additions (operator constraint of 2026-12-09).**

- P16 The broker core (`server/credential-broker/`, `server/approval/`) imports no interception-point type: no iron-proxy, gRPC, protobuf or Cloudflare Workers shape (constraint 1).
- P17 One adapter contract, one conformance table: every adapter registered against the table runs every row and reports the same normalized outcome (constraint 2).
- P18 Platform-specific mechanisms (session CA, proxy env, router, gRPC transport and its limits, iron-proxy body cut, image supply chain, watchdog) live only in the adapter or infra and are listed in the PR body (constraint 3).
- P19 The broker's installation token is scoped to the session's repository allowlist, from one source that also feeds the classifier's repository check; action hashing stays in `server/approval/canonical.ts` (constraint 4).

**[Updated 2026-12-09] Cut List.** (a) A Cloudflare Worker handler in PR-3b: cut, the constraint asks only that one *could* pass the table later; Arm D of #9859 owns the trial (ADR-325 Decision 2). (b) A second copy of the read/write policy per adapter: cut, the core classifier is the one copy (P17, Cut List c). (c) A new hash or canonical module: cut, `canonical.ts` already holds `canonicalizeVendAction`, `computeActionHash` and `VEND_REST_ENDPOINTS` (it gains only `computeActionHashWithKey`, F76). (f) A dependency-cruiser rule: cut, its gate is generated and non-blocking (F68); the blocking vitest scan replaces it. (g) The gRPC server, mTLS and `main.ts` in PR-3b1: cut to PR-3b2 (F74); PR-3b1 runs the adapter in-process. (d) A vend-specific consume RPC: cut, `consume_approval` is exactly-once already. (e) `push-not-vended`: cut (AC-L7 admitted discovery).

**[Updated 2026-12-09] Learnings applied to the adapter work.** `security-issues/2026-11-10-the-hook-judged-a-cleaned-path-and-my-brief-stated-a-source-fact-i-had-not-read.md` (the adapter maps raw wire fields, never through WHATWG URL; vendor limits are read from source, not inferred); `test-failures/2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md` and `security-issues/2026-07-01-depcruise-reachability-baseline-softens-per-rule-name-ignoring-type.md` (the core/transport boundary is a closed allowlist, enforced by a blocking vitest scan, F68); `best-practices/2026-07-07-drift-guard-extraction-must-mirror-production-checker-boundaries-and-all-emission-shapes.md` (the conformance table is an exact-equality contract, never a copied subset); `security-issues/2026-06-04-concierge-403-wrong-installation-and-owner-match-needs-entitlement-gate.md` and `integration-issues/2026-05-20-github-app-installation-grant-vs-manifest-three-plane-drift.md` (a scoped mint is the installation grant intersected with the request; read `repository_selection` and `permissions` back from the mint response); `2026-07-17-test-only-override-seam-leaves-prod-default-untested.md` (a conformance harness must not set a seam the production wiring leaves unset). Deepen pass (2026-12-09) adds: `2026-10-06-a-module-export-swap-is-a-module-contract-change-sweep-vi-mock-factories-too.md`, `2026-10-05-new-consts-in-mocked-modules-break-test-factories.md`, `test-failures/2026-06-29-wholesale-module-mock-drops-named-exports-needed-by-transitive-siblings.md` and `test-failures/2026-06-30-partial-module-mock-does-not-intercept-intra-module-calls.md` (the `hash-key.ts` move is a module-contract change; mock the seam the unit does not own, e.g. `deps.actionHashKey`, never a sibling inside `canonical.ts`); `2026-10-09-specifier-pin-regex-misses-the-grammar.md` (Guard 8 uses the AST extractor in `source-scan.ts`, not a regex); `2026-12-02-my-self-test-held-one-spelling-of-seven-and-the-narrower-exemption-reopened-the-hole.md` (override-header and `_method` spellings and the comment-stripping order); `2026-07-18-forbiddance-drift-guard-encodes-pre-refactor-threat-model.md` (Guard 8 scan 2 is a closed allowlist of the good form, not only a deny list); `best-practices/2026-12-08-in-flight-startup-barrier-and-tool-orphan-latch-lifecycle.md` (the latch is evaluated before the gates it protects and re-checked after every await, F96).

**Property List (PR-3b1 and PR-3b2).** [Updated 2026-12-09] PR-3b1 proves P3 (the decision half), P7 (the core half: every dep failure denies), P16-P19 and the core half of P5 (the latch) against the conformance table; the rest are PR-3b2's.

- P1 Flag off, unresolvable or unentitled: the SDK-boundary proxy env is byte-equal to today's `buildAgentEnv`; no CA, router, injector or hook is created (A-1).
- P2 Flag on, entitled, chain live: traffic to the four inject hosts reaches the session's injector; no other host changes route.
- P3 No credential is attached to any request except by a hook decision (writes: an unconsumed action-bound approval row; reads: the allowlist rule).
- P4 The arm allows only the four inject hosts, only with the flag on and the chain live; unentitled is still denied (memo s13.5).
- P5 Flag-off, web-access-off, forwarder loss or chain loss stops new vend decisions within a stated bound despite SDK per-host caching and `allowedDomains` admission (memo s13.5; CTO F4).
- P7 The hook fails closed: socket down, refusing or timed out means no credentialed request leaves (B-9); a body cap and RPC deadlines bound it.
- P8 One source generates the inject set for router, injector allowlist and secrets, policy and CA name constraints (B-10).
- P9 The session CA key, leaf certificates and the hook server and client roots are destroyed at session end (B-10; CTO F26).
- P10 No persisted artifact carries path, query, body or header values beyond the B-4 fields (B-3, B-4).
- P11 Production config references the registry proxy image only by the mirrored, digest-pinned reference, with signed mirror+verify evidence recorded (A-5).
- P12 Vend refusals page someone (Sentry rule, CTO F23).
- P14 No chain spawns unless the B-1 check passes; refuse when absent.
- P15 B-1 and B-11 stores have lawful basis, retention, erasure and DSAR decisions.

P6 and P13 are PR-3a's.

**Relevant code (file:line on main).**

- Sentry rules: `apps/web-platform/infra/sentry/issue-alerts.tf` (e.g. `approval-key-unavailable` :3087) with `infra/sentry/alert-reference.json` checked by `scripts/sentry-alert-reference-gate.sh`.
- Vend core: `vend-decision.ts:70-168`; reasons `VEND_REASONS` (`vend-audit-keys.ts:14-29`); `reportVendRefusal` (`vend-audit.ts:34-50`, no caller until the hook).
- Canonical: `server/approval/canonical.ts` (`VEND_REST_ENDPOINTS`, `isVendRestEndpoint`, `canonicalizeVendAction`, `deriveApprovalHashKey`, `computeActionHash`; a `_method` query is refused structurally by the rest schema's empty-query literal, [Updated 2026-12-09]).
- [Updated 2026-12-09] PR-3a vend leaves: `vend-create.ts` (`createVendApprovalRequest`), `vend-agent-text.ts` (`VEND_AGENT_TEXT`, `vendAgentText`), `vend-limits.ts` (`VEND_BODY_CAP_BYTES`, deadlines), `vend-rpc.ts` (`within`, `VendDeadlineError`); `server/approval/rpc-client.ts` (`toApprovalRpcClient`, #13798); token mint `server/github-app.ts` (`generateInstallationToken`, options `repositories`, `permissions`), session call site `cc-dispatcher.ts` ("Issue A" block, `GH_TOKEN_MIN_LIFETIME_MS`).
- [Updated 2026-12-09] Spike hook protocol: gRPC `transform.v1.TransformService` (`transform.proto`, vendored from iron-proxy v0.56.0), RPC `TransformRequest(TransformRequestRequest{context{sni, client_cert_der, tunnel{target}}, request HttpRequest{method, url, headers, body, host}}) -> TransformRequestResponse{action CONTINUE|REJECT, response, modified_request, annotations}`; `approval-hook.mjs` `fromTransformRequest` (raw split, no WHATWG URL), `STRIPPED_HEADERS`; `@grpc/grpc-js` 1.14.6 and `@grpc/proto-loader` 0.8.1 are already in `WP/package.json`; no `maxReceiveMessageLength` is set (grpc-js default 4 MiB).
- Env and arm: `server/agent-env.ts:338-349` (proxy vars), `WEB_EGRESS_NO_PROXY` `server/sandbox-network-access.ts:25-26`, arm `:121-142`, `createCanUseTool` branch `server/permission-callback.ts:636-658`, context type `:358-364`; real `GH_TOKEN` injected `agent-env.ts:294-296`.
- Lifecycle: forwarder spawn `cc-dispatcher.ts:3841-3847`, teardown `:2084, :4128, :4816`, reaper `:4317-4320`, warm re-resolve `:4807`; forwarder baked `Dockerfile:302-311, 409`; ppid watchdog `infra/egress-forwarder.mjs:86-88`.
- Spike to port: `apps/web-platform/test/infra/egress-injector-spike/` (`policy.mjs` — no server or network import, but imports `node:crypto`, `node:zlib` and `graphql` [Updated 2026-12-09]; `approval-hook.mjs` mTLS identity :474, 3 MiB cap :38, 5 s race :31, 281-292; `connect-router.mjs`; the injector config template; CA minting `lib/harness.sh:151-160`).
- A-5 image-pin Guard 3: the image-pin test under `apps/web-platform/test/infra/`, closed list :1007-1027, production-config carve-out :1028-1036.
- Deploy verify: `apps/web-platform/infra/ci-deploy.sh` `IMAGE_VERIFY_MODE` (default `enforce`).

**Institutional learnings applied.** As in the PR-3a plan; for PR-3b chiefly `2026-11-09-an-egress-injector-plan-must-read-the-env-the-rpc-and-the-auth-scheme-before-the-topology.md`, `2026-11-18-a-revocation-fix-closed-the-window-i-named-...`, `2026-11-02-three-hand-copied-lists-and-an-alert-claim-that-outran-its-emitter.md` (the alerts ship beside their emitter) and `engineering/2026-12-03-kb-semantic-stage3-...-flagsmith-env-guard.md`.

**Conventions.** Client/server import boundary (`apps/web-platform/server/README.md`); never spell the registry proxy image name in a new file outside the image-pin Guard 3 list (write `<proxy>` in paths).

## Problem Statement

No production code builds the topology the spike measured, nothing proposes a vend row, no alert pages on vend refusals, and the B-gate mechanisms the B-2 run needs do not exist. ADR-325 cannot reach `accepted` and PR-4 cannot run the B-2 measurement until they do.

## Proposed Solution

### PR-3b1 — transport-neutral core, iron-proxy adapter, conformance table (THIS PR) [Updated 2026-12-09]

The operator's four constraints of 2026-12-09, as ruled (CTO F66-F99, CLO L-a..L-j; plan-review and deepen 2026-12-09 rulings
F81-F92 revised F74's placement of AC-B16 and `approval-vend-unshown`, F77's compare fallback and F72's scope of
`session-scope.ts`):

1. **One core, no transport types (constraint 1; F66, F67).** `apps/web-platform/server/credential-broker/intercept.ts`
   exports `createInterceptor(deps: InterceptDeps, session: InterceptSession, carrier: CarrierCapabilities): Interceptor`
   with `decide(req: InterceptedRequest): Promise<BrokerVerdict>`. `InterceptSession = { binding: VendBinding;
   repositories: readonly string[]; credentialStandIn?: string }`, all from the server's session registry (B-7), never
   from a request field; `credentialStandIn` is the non-secret placeholder a substituting carrier injects against (F95).
   `CarrierCapabilities = { connect: boolean; sni: boolean; duplicateHeaders: boolean }` is declared once per adapter
   (F84). The adapter turns a carrier request into an `InterceptedRequest`, the core turns it into (`VendBinding`,
   `VendRequest`) and calls `decideVend` for writes, and the adapter turns the `BrokerVerdict` back into its own wire.
   The decision order is fixed (F70, F84, F85):
   1. **Passthrough** when none of `host`, `connectTarget` and `sni` normalizes to an inject host (`inject-hosts.ts`):
      no flag read, no `body()` call, no credential, no RPC. The broker does not govern non-inject egress (ADR-278's
      gateway does). Normalization: lowercase, strip one trailing dot, strip `:443`; an inject host reached only through
      a non-canonical spelling is denied `not-allowlisted` / `host-spelling`, never passed through (F90).
   2. **Host binding (AC-B15):** `host` is required; every name the carrier declared (`connect`, `sni`) must be present;
      all present names must be equal and an inject host; when the carrier declared `duplicateHeaders`, exactly one
      `Host` header. Else deny `invalid-action` / `host-mismatch`.
   3. **Structural refusals, zero RPCs:** `await req.body()` (the only call site; memoized by the adapter, F98) gives
      `{bytes, complete}`; over `VEND_BODY_CAP_BYTES` or `complete = false` is `body-too-large`; any of
      `X-HTTP-Method-Override`, `X-HTTP-Method`, `X-Method-Override` (names compared after lowercasing, `_` to `-` and
      trimming) or any `_method` spelling in the query, bracketed, encoded or partial (AC-A8); request framing that is
      not exactly one of identity-with-matching-`Content-Length` or `Transfer-Encoding: chunked` alone (TE with CL, a
      duplicate CL, CL different from the body length, any other TE, `Connection` naming `host`, `content-type`,
      `content-encoding` or `content-length`) is `invalid-action` / `framing`; a request-target that is not canonical
      origin-form (dot-segments, `%2e`, `%2f`, `%5c`, `\`, `//`, `;`, `#`, non-ASCII, not starting with `/`,
      absolute-form or `*`) is `invalid-action` / `request-target`; a `Content-Type` value containing a comma (merged
      duplicates, F84); and, when the session has a `credentialStandIn`, the stand-in anywhere but the single
      `Authorization` header — another header value (a second `Authorization` included), the request-target raw and
      percent-decoded, the body raw and decoded, base64 of the stand-in at all three alignments and its Basic form —
      is `invalid-action` / `placeholder-position` (F95). [Amended 2026-12-10, CTO R6 (amends F104)] Step 3 scans the
      headers, the request-target and the body's raw bytes only, on bytes (ASCII case fold, a byte-level percent decode
      repeated until stable, at most 4 rounds); a stand-in that is not printable ASCII is refused `internal` / `stand-in`
      before `body()`. The decoded gzip body (upload-pack POST and push) is scanned after the gate and after
      classification, on the bytes `classifyRequest` decoded (inflated once), before any list, consume or create and
      before any inject; a `Content-Encoding` other than identity that classify did not decode is refused
      `invalid-action` / `encoding` there. A flag-off session's gzip body is therefore never inflated, and a stand-in
      inside it is reported `flag-off` (rows 16f, 16g; dissent recorded in the ruling).
   4. **Gate (F85):** the latch first — a latched session is refused `session-restart-required` (subreason `flag-off`
      or `web-off`) with zero flag or web reads; then flag (`deps.readFlag`): an observed off latches (and is
      `flag-off` / `off` if the flag was never seen on in this session, else `session-restart-required` / `flag-off`);
      `read-failed`, `fell-back`, `no-workspace` deny `flag-off` with that subreason and do not latch; then web access
      (`deps.readWebAccess`): off latches and is `session-restart-required` / `web-off`; a read failure denies without
      latching; then binding validity. A `flag-off` / `off` returned by `decideVend`'s own flag read also latches.
      [Amended 2026-12-10, CTO R7] and is answered `session-restart-required` / `flag-off` (the gate saw the flag on),
      audited once by `decideVend` as `flag-off` / `off` (row 16d); its `read-failed` and `fell-back` do not latch
      (rows 16h, 16i).
      After every await the latch is re-checked synchronously before calling `decideVend`, before `createVend` and
      before returning `inject`; a latch set after a consume returns deny and the approval stays spent (F96, F21).
   5. **Classification** (`classify.ts` over `egress-policy.ts`): a read is a method byte-equal to `GET` or `HEAD` on a
      read template, or the upload-pack POST; a write is a REST write template or a receive-pack POST; anything else on
      an allowlisted repository is denied (`unclassified`, or `invalid-action` for a malformed body), never injected and
      never pending ([Corrected 2026-12-10, PR #13848 review quality P3-b]). [Amended 2026-12-10, fix round 2, quality P3-5] Push discovery (`GET …/info/refs?service=git-receive-pack`) is the one class that is neither a read nor a write and is injected, as `push-discovery`; a compare naming another repository (`owner:`) is `not-allowlisted`. Reads must match a positive per-host template (api
      `/repos/{o}/{r}(/…)?`, github.com smart-HTTP only, codeload `/{o}/{r}/…`); `/{o}/{r}.wiki.git/…` resolves to
      `o/r.wiki`. The encoding check runs here, keyed on the class (F97): identity only for REST writes and discovery;
      for git-push exactly one `Content-Encoding: gzip` (lowercase, single member, no trailing bytes) or identity,
      decoded within the cap; anything else (`x-gzip`, `GZIP`, a list, two headers, `deflate`, `br`) is
      `invalid-action` / `encoding`; a pack with a `push-cert` section or malformed or uppercase pkt-line hex is
      `invalid-action` (stricter than git requires; real clients send lowercase). GraphQL (query or mutation) is
      `graphql-refused` (B-6, F73). A request whose `{owner}/{repo}` is outside `InterceptSession.repositories` or cannot be resolved
      from the exact bytes is `not-allowlisted` / `outside-allowlist` before any approval read (CLO L-j). A read on
      the allowlist (REST GET, `codeload` GET, upload-pack discovery GET and its POST, identity or gzip) is `inject`
      with `class: "read"` and no approval row; the AC-L7 receive-pack discovery shapes are `inject` with
      `class: "push-discovery"`; a REST write must carry exactly one `Content-Type: application/json` (AC-B14) and match
      `isVendRestEndpoint` (exported from `canonical.ts`, F92), else `unclassified`; a write goes to `decideVend`
      unchanged ("the only allow is a consumed approval"); `no-approval` becomes `deps.createVend(VendCreateRequest)`
      and `pending` (F78: no hash crosses; PR-3b2's dispatcher handler hashes, creates and notifies; PR-3b1 only calls `deps.createVend`, F92); an existing pending
      row is `pending` with no new row; anything else is deny with a `VEND_REASONS` reason.
   No verdict carries a token, header values to inject or a modified body (F67). `inject` carries `stripHeaders`
   (`idempotency-key`, criterion 2). The core renders every refusal and pending `reply`: `text/plain` for git on
   `github.com`, a JSON `{message, reason, approval_id?}` for `gh` on `api.github.com` (core half of AC-B10). Every
   refusal the core makes is audited exactly once through `deps.audit` with `source: "intercept"` (F92); a refusal
   made inside `decideVend` is audited there with `source: "decision"` and passed on unchanged, with no `intercept`
   line, and a `no-approval` followed by a create refusal writes two `refused` lines for one request (decision
   `no-approval`, then intercept) ([Corrected 2026-12-10, PR #13848 review quality P3-d]). [Updated 2026-12-10, CTO R1]
   On github.com, refusals of the two git POST routes (`…/git-receive-pack`, `…/git-upload-pack`) render a git-protocol
   `200` reply (side-band text and `ng` lines, or a pkt-line `ERR`) instead of `text/plain`; the verdict, audit and hash
   are unchanged. The core logs nothing else.
2. **The adapter contract, defined once (constraint 2; F67, F84, F92).** Types live in
   `server/credential-broker/intercept-contract.ts` (type-only imports), re-exported by `intercept.ts` together with
   `VEND_BODY_CAP_BYTES` and `isGithubInjectHost`, so an adapter imports only `@/server/credential-broker/intercept`
   (F83):

   ```ts
   // apps/web-platform/server/credential-broker/intercept-contract.ts (sketch; F67, F84, F92)
   export interface CarrierCapabilities { connect: boolean; sni: boolean; duplicateHeaders: boolean }
   export interface InterceptedRequest {
     method: string;                                   // as sent, case-sensitive
     host: string;                                     // the host the carrier vouches it will connect to (required)
     connectTarget: string | null;                     // "host:port" of the tunnel; required when capabilities.connect
     sni: string | null;                               // TLS SNI the carrier terminated; required when capabilities.sni
     requestTarget: string;                            // exactly the origin-form path?query the carrier forwards
     headers: ReadonlyArray<readonly [string, string]>; // names as sent; order and duplicates kept when the carrier can
     body(): Promise<{ bytes: Uint8Array; complete: boolean }>; // read at most cap + 1; called only at step 3
   }
   export type BrokerReply = { status: number; contentType: "text/plain" | "application/json"; body: string };
   export type BrokerVerdict =
     | { outcome: "passthrough" }
     | { outcome: "inject"; class: "read" | "push-discovery" | "git-push" | "rest"; approvalId: string | null; stripHeaders: readonly string[] }
     | { outcome: "deny"; reason: Exclude<VendReason, "pending" | "no-approval">; subreason?: string; reply: BrokerReply }
     | { outcome: "pending"; reason: "no-approval" | "pending"; approvalId: string; reply: BrokerReply };
   export interface InterceptDeps extends VendDeps {   // readFlag, listLive, consume, audit, randomId, actionHashKey (F76)
     readWebAccess(): Promise<boolean>;                // uncached re-resolve (CTO F4, F10)
     createVend(p: VendCreateRequest): Promise<VendCreateOutcome>;
   }
   export interface Interceptor { decide(req: InterceptedRequest): Promise<BrokerVerdict> }
   ```

   The four adapter obligations are TSDoc on `intercept-contract.ts`: set `complete` honestly; memoize `body()` and
   forward exactly the bytes it returned (F98); attach the session's credential only on `inject`, only to an inject
   host and only in the `Authorization` header; remove `stripHeaders`. `conformance/world.ts` exports the
   `HarnessObservation` type and shared `fakeSecrets` / `fakeUpstream`, and `run.test.ts` opens with a header on how to
   add a harness; the ADR-325 addendum points to all three (CTO devex review). The shared conformance table (item 4)
   is the contract's executable half.
3. **The iron-proxy adapter (constraints 1, 3; F67, F71, F83, F88, F91).** `apps/web-platform/server/egress-adapters/iron-proxy/`:
   `transform.proto` (vendored from the spike; used by tests only), `types.ts` (TS mirrors of its messages; no
   `@grpc/*` import, F80; a test asserts the field names against the proto), `translate.ts` (port of the spike's
   `fromTransformRequest`: raw split, `request.host` to `host`, `context.tunnel.target` to `connectTarget`,
   `context.sni` to `sni`, header map to duplicate-preserving pairs, `body()` resolving `complete = bytes.length <=
   VEND_BODY_CAP_BYTES` because iron-proxy will cut at `VEND_BODY_CAP_BYTES + 1`), `route.ts` (CONNECT host to injector
   or forwarder from `isGithubInjectHost`), `handler.ts` (decoded `TransformRequestRequest` to
   `TransformRequestResponse`: `inject` to CONTINUE with `modified_request` only when a strip applies; `deny` and
   `pending` to REJECT with the core's `reply`; a `passthrough` that reaches the injector, or a rejected `decide()`,
   to REJECT with the internal reply, F88). The adapter declares `{connect: true, sni: true, duplicateHeaders: true}`.
   In PR-3b1 it runs only inside tests; the gRPC server, mTLS, the socketpair client and the router-credential check
   are PR-3b2's.
4. **The shared conformance table (constraint 2; F69, F84, F90).** `apps/web-platform/test/credential-broker/conformance/`:
   `cases.ts` (the table; each row's expected observation declared once, plus `requires: (keyof CarrierCapabilities)[]`),
   `world.ts` (one in-memory approval store with real exactly-once consume, list-live, create through the real
   `createVendApprovalRequest` over an in-memory RPC client with a synthesized test pepper and `actionHashKey =
   deriveApprovalHashKey(testPepper)`, flag, web access, and controllable failures), `harness-core.ts` (calls the
   interceptor directly, declares all capabilities), `harness-iron-proxy.ts` (encodes each row through the vendored
   proto, decodes it, then runs `route()`, `translate`, `handler` in-process, then the same fake secrets stage and
   upstream), `run.test.ts` (an explicit `HARNESSES` list asserted equal to the `harness-*.ts` glob; runs every
   applicable row through every harness). Each harness reports `HarnessObservation`: `{outcome, reason, subreason,
   credentialAttached, credentialLocations, upstreamCalled, bodyRead, upstreamBodySha256, actionHash, rowsCreated,
   rowsConsumed, rpc:{flag,web,list,consume,create}, audits, reply, stripped}`. Each row's expected value is a complete
   `HarnessObservation` built from `baseline(outcome)` plus explicit overrides and compared with `toEqual`
   (`toMatchObject` is refused); the runner passes a harness only `row.input`, never `row.expected`. A row whose
   column below lists several variants is split into sub-ids (9a, 9b, …) at work time, each with its own expected
   value and its own `requires` literal. Timeout rows use a dep that returns a never-settling promise under
   `vi.useFakeTimers()` and `advanceTimersByTimeAsync(<VEND_*_DEADLINE_MS>)`, with a control at deadline − 1 that
   nothing has settled. The world exposes a barrier (both writes pass `listLive` before either consumes) and a
   `clock` advanced inside hooks, for rows 34, 35 and 41. `credentialAttached` is observed at the fake upstream (the fake secrets stage swaps the
   placeholder for a decoy only after CONTINUE on an inject host), never read from the verdict. The rows (ids stable;
   rows 1-7 are the operator's seven and are always required):

   | # | Row | Expected |
   |---|---|---|
   | 1 | Allowlisted read (`GET api.github.com/repos/{allowed}/...`) | inject `read`, credential attached, 0 rows, rpc `{flag:1, web:1, list:0, consume:0, create:0}`, 0 audits |
   | 2 | Write with no row (`POST /repos/{allowed}/pulls`) | pending `no-approval`, no credential, 1 row created, 0 consumed, rpc flag 2 (gate + `decideVend`) |
   | 3 | Write with an approved row | inject `rest`, credential attached, exactly 1 consumed |
   | 4 | Flag off (never seen on), inject-host read | deny `flag-off` / `off`, no credential, 0 list/consume/create, 1 audit |
   | 5 | GraphQL mutation (`POST api.github.com/graphql`) | deny `graphql-refused`, no credential, 0 list |
   | 6 | Non-inject host (`example.com`) | passthrough, no credential, 0 flag reads, `bodyRead: false` |
   | 7 | Body of cap + 1 byte, or `complete = false` | deny `body-too-large` with a reply, 0 RPCs of any kind |
   | 8 | Discovery `GET /{o}/{r}.git/info/refs?service=git-receive-pack` (allowlisted) | inject `push-discovery`, 0 rows |
   | 9 | Receive-pack POST with body `0000`; then `0000` plus one byte; then a well-formed one-update pack | inject `push-discovery`; deny `invalid-action` (no parsed update), 0 rows; pending `no-approval`, 1 row |
   | 10 | Read, discovery, REST write or receive-pack on a repo outside the allowlist; a repo not resolvable from the bytes | deny `not-allowlisted` / `outside-allowlist`, 0 list/create, no credential |
   | 11 | Each override header, also as `X_HTTP_METHOD_OVERRIDE`, padded, mixed case; a `_method` query (bracketed, encoded, partial) | deny `invalid-action` / `method-override`, 0 RPCs |
   | 12 | `host` vs SNI vs CONNECT mismatch; a declared name missing; a duplicate `Host` (requires `duplicateHeaders`) | deny `invalid-action` / `host-mismatch`, 0 RPCs |
   | 13 | Replay of a consumed row (F21) | pending `no-approval` with a new row, consumed count unchanged |
   | 14 | A pending row already exists | pending (reason `pending`), no credential, 0 new rows |
   | 15 | Flag off on a non-inject host | passthrough, 0 flag reads |
   | 16 | Latch: flag on, off, on; web access off, on | the first observed off: `session-restart-required` / `flag-off` (or `web-off`); every later request that reaches step 4: the same, with 0 flag and web reads |
   | 17 | GraphQL query (not a mutation) | deny `graphql-refused`, 0 list |
   | 18 | REST write with no `Content-Type`, two (requires `duplicateHeaders`), a comma-merged value, or a non-JSON type | deny `invalid-action` / `content-type`, 0 list |
   | 19 | Body of exactly the cap | the row's normal outcome (an allowlisted REST write: pending `no-approval`), not `body-too-large` |
   | 20 | gzip git-push body decoding past the cap | deny `body-too-large`, [Updated 2026-12-09, F104] 0 list/consume/create (1 flag, 1 web; F97) |
   | 21 | Invalid binding | deny `binding-invalid`, 0 list |
   | 22 | A push carrying an agent-supplied `fast_forward=yes` push option (sub-rows `fast_forward=no`, `FAST-FORWARD=yes`, bare `fast_forward`), and the same push without it | [Updated 2026-12-09, F100] the option variants: deny `invalid-action`, 0 rows, [Updated 2026-12-09, F104] 0 list/consume/create (1 flag, 1 web; F97); the plain push: pending with a row and `actionHash` equal to a pinned hex |
   | 23 | An inject read carrying `Idempotency-Key` | `stripped` is `["idempotency-key"]` |
   | 24 | Upload-pack `GET info/refs?service=git-upload-pack` and its POST, identity and gzip, allowlisted | inject `read`, 0 rows |
   | 25-31 | One sub-row per dep failure: `readFlag` throws, `readWebAccess` throws, `listLive` times out, `consume` times out, `createVend` throws, `actionHashKey` throws, `decide()` itself rejects (adapter harness only) | deny with that dep's existing reason/subreason, pinned per sub-row from `vend-audit-keys.ts` (e.g. `flag-off`/`read-failed`, `approval-unavailable`/`key-unavailable`; REJECT internal for `decide()`); no credential, upstream not called; no latch, shown by a second request in the same world getting row 1's observation with `rpc.flag: 1` |
   | 32 | `createVend` refuses `cap`; refuses `denied-recently` | deny `cap` with its scope; deny `denied-recently` with `liftsAt`, 0 rows |
   | 33 | Pending, then approved in the world, then retry | inject, 1 consumed |
   | 34 | Approved row expires between list and consume | deny `consume-failed` / `expired` |
   | 35 | Two concurrent identical writes against one approved row | [Updated 2026-12-09, F102] exactly one inject, one deny `consume-failed` / `already_consumed`, 0 rows created |
   | 36 | Two live rows match | deny `ambiguous-approval` |
   | 37 | `codeload.github.com` GET (allowlisted); `uploads.github.com` POST; a DELETE not in `VEND_REST_ENDPOINTS` | inject `read`; deny `unclassified`; deny `unclassified` |
   | 38 | Host spelling: `API.GITHUB.COM`, `api.github.com.`, `api.github.com:443` normalize; `api.github.com:8443`, `:0443`, `api.github.com.:443`, `..`, userinfo, fullwidth or NFKC-equivalent forms | treated as `api.github.com`; deny `not-allowlisted` / `host-spelling` (pinned per sub-row; never routed to the forwarder, because `route.ts` and the core import one normalizer) |
| 39 | The stand-in in the body, the query, a non-auth header, a second `Authorization`, base64 (three alignments) or Basic form | deny `invalid-action` / `placeholder-position`, 0 RPCs; on every inject row `credentialLocations` is `["authorization"]` (F95) |
| 40 | Framing: TE with CL, duplicate CL, CL different from the body length, `TE: gzip, chunked`, `Connection: content-length` | deny `invalid-action` / `framing`, 0 RPCs |
| 41 | Latch race: request A held after the gate by a deferred `readFlag`; request B observes flag off and latches; A resumes | A denied `session-restart-required` / `flag-off`, no credential (F96) |
| 42 | Request-target forms: `/repos/{allowed}/../../victim/r`, `%2e%2e`, `%2f`, `\`, `//`, `;`, `#`, non-ASCII, absolute-form, `*`; and `/{o}/{r}.wiki.git/info/refs` with `o/r` allowlisted | deny `invalid-action` / `request-target`, 0 RPCs; the wiki case deny `not-allowlisted` / `outside-allowlist` |
| 43 | Methods `get`, `Post`, `OPTIONS`, `PROPFIND`, `TRACE` on an allowlisted path | none is a read; each is denied `unclassified`, never pending [Corrected 2026-12-10, PR #13848 review quality P3-b] |
| 44 | git-push parse differential: multi-member gzip, trailing bytes after gzip, `x-gzip`, `GZIP`, `gzip, identity`, two `Content-Encoding`, `deflate`, `br`, a `push-cert` section, uppercase or malformed pkt-line hex | deny `invalid-action` / `encoding` or `invalid-action` as pinned per sub-row |
   | 44+ | [Added 2026-12-09, F104] an upload-pack POST whose gzip body decodes past the cap; an upload-pack POST with malformed gzip; a GET read carrying `Content-Encoding: gzip` | deny `body-too-large`; deny `invalid-action` / `encoding`; deny `invalid-action` / `encoding` |
| 45 | Negative discovery shapes: extra or duplicate `service=`, trailing slash, a query on the receive-pack POST, the upload-pack path with `service=git-receive-pack`, a gzipped `0000` | each is denied (`unclassified`; `invalid-action` for the gzipped `0000`, 45f), never `push-discovery` and never pending [Corrected 2026-12-10, PR #13848 review] |
| 46 | An adapter whose `body()` would return different bytes on a second call | `bodyRead: 1`; `upstreamBodySha256` equals the sha256 of the hashed bytes (F98) |

   The exact reason and subreason names of rows 25-34 are pinned to `VEND_REASONS` / `SUBREASONS` at work time
   (`vend-audit-keys.ts`); a name the table needs that does not exist is added with its agent text, never invented in
   the table (new subreasons from the deepen pass: `placeholder-position`, `framing`, `request-target`). The runner fails unless each harness's executed ids equal the table's applicable ids (Guard 9). A later
   adapter registers a harness file and runs the same table; the core and the table do not change for it.
5. **Shared policy and hashing (constraint 4; F72, F73, F76, F81, F86, F89).** `classify.ts` and `egress-policy.ts`
   are the one copy of the read/write policy (REST write rules generated from `VEND_REST_ENDPOINTS` and
   `isVendRestEndpoint` in `server/approval/canonical.ts`, not copied; AC-B17 stays as a pin). Action hashing stays in
   `canonical.ts`: it keeps the canonical text and the HMAC construction and gains `computeActionHashWithKey(input,
   key: Buffer)`, which throws `ApprovalCanonicalError("key_unavailable")` on a key that is not 32 bytes. The
   env-reading `deriveApprovalHashKey`, the env-default `hmacActionText` and `computeActionHash` move to a new
   dispatcher-side `server/approval/hash-key.ts` (F81), so the core's import closure reads no env and imports no
   `hkdfSync`; their callers change only their import path. `VendDeps` gains a required `actionHashKey(): Buffer`,
   read in its own try inside `decideVend` (any throw is `approval-unavailable` / `key-unavailable`, F82).
   `session-scope.ts`'s `sessionRepoScope(connected)` returns `{ repositories }` (`owner/repo`, lowercased by
   `sessionRepoScope` itself, github.com only; `null` means no session) and is the one source the classifier's
   allowlist reads now and the PR-3b2 mint extends (F89; `tokenRepositoryNames`, `BROKER_TOKEN_PERMISSIONS` and the
   manifest test land in PR-3b2 in the same function). `fast-forward.ts` computes `fast_forward` server-side by walking
   commit parents inside the pack from `new`; a walk that ends exactly at `old` is `yes`, anything else (a deltified
   commit whose base is not in the pack, a missing commit, an error) is `unknown`; no network read (F86); the agent's
   value is never read.
6. **Reasons and audit values (F79, F85, F92).** `session-restart-required` joins `VEND_REASONS` with agent text from
   the copy deck (`knowledge-base/product/design/approvals/credential-vend-copy-deck.md`), including the
   `github_push_branch` fallback for a push (CPO review); `chain-dead` waits for its emitter in PR-3b2 (F34). The
   "push-not-vended" mention leaves the `VEND_REASONS` comment. `CLASSES` gains `push-discovery`; `SUBREASONS` gains
   `host-mismatch`, `host-spelling`, `method-override`, `content-type`, `encoding`, `outside-allowlist`, `flag-off`,
   `web-off`, `placeholder-position`, `framing`, `request-target`; the audit `source` rule admits `"intercept"`; the cross-consumer grep covers `vend-audit.ts`,
   `sentry-scrub.ts` (`safeVendFields`), `vend-agent-text.test.ts` (its length pin), `vend-sentry-scrub.test.ts`
   and `vend-audit.test.ts` (`hr-type-widening-cross-consumer-grep`).
7. **Guards (F68, F81, F83).** `test/credential-broker/transport-boundary.test.ts` (blocking vitest; Guard 8, AC-L13a
   core half); `dark-boundary.test.ts` gains one directory-prefix SANCTIONED key, `server/egress-adapters/iron-proxy/`,
   permitting exactly `@/server/credential-broker/intercept`; the AC-B12a census is a new walk (item 8).
8. **AC-B12a census.** A new `test/credential-broker/inject-host-census.test.ts` walks `server/`, `lib/` and `app/`
   for string literals whose whole value equals one of the four inject hosts (`stringLiteralSites` in
   `test/approval/source-scan.ts`; a substring match would flag about 35 URL and list strings); files that already hold them (`inject-hosts.ts`, `agent-runner-sandbox-config.ts`,
   `canonical.ts`, `_predicate-validator.ts`, `cron-oauth-probe.ts`, confirmed at work time) are an explicit allowlist;
   any other file lands in a red "unclassified" bucket; a must-RED row adds a synthetic unseen file.
9. **ADR-325 Decision 1 addendum** (constraint 3): the adapter contract, the conformance table, and the
   "Does not carry to Cloudflare" list below, worded per CLO AC-L14. The PR body quotes the list under the heading
   "Does not carry to Cloudflare" and says the token half of constraint 4 ships in PR-3b2 (F89).

Moved to PR-3b2 by the plan review (F87): AC-B16 (approve refused while the flag is off, with a distinct refusal code,
a copy-deck row, Approve absent at landing-page render and the frame 26 layout without Reload, per the CPO review),
and the `approval-vend-unshown` Sentry rule (with an emitter edit so the event carries a per-row fingerprint
`["approval-vend-unshown", approvalId]`; today `ops.ts` sends it through `warnSilentFallback` with no fingerprint).

### Does not carry to Cloudflare (PR body list; CTO F75, worded per CLO AC-L14)

Cloudflare Sandbox is named only as a possible later interception point, untested, owned by #9859 Arm D. This list
says what does not carry; it says nothing about what a later adapter would do or pass.

- The per-session CA: its minting, its name constraints and its destruction (B-10).
- The proxy environment edits: `NO_PROXY`, `NODE_USE_ENV_PROXY`, `HTTPS_PROXY`, `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`.
- The CONNECT router, its router-only credential and the router-credential check on a CONNECT through the transform pipeline (R26, R36).
- The gRPC `transform.v1.TransformService` protocol, the mTLS hook server and client roots and the per-session unix socket (CTO F26).
- The grpc-js receive limit (`grpc.max_receive_message_length`, default about 4 MiB) and iron-proxy's `max_request_body_bytes` cut (set to `VEND_BODY_CAP_BYTES + 1`, F71).
- The hook-before-secrets transform ordering and the secrets rules' method list (R36, R37).
- The injector-upstream-is-the-forwarder-only rule (B-9).
- The dispatcher socketpair's closed request set and the r9 custody of memo section 15.
- The socketpair and ppid watchdogs, the hook's 5 s overall deadline and `chain-dead`.
- The scoped token's delivery through the injector's secrets config.
- The image bake, digest pin, mirror, signing, F49 build-time `cosign verify` and the restore pin (obligation 7).
- The B-3 journald scrub of the injector's output.
- The `SandboxNetworkAccess` arm's `brokerLive` (runtime-tied, ADR-325 Decision 1).

What PR-3b1 builds so that the rest does not depend on the carrier: `intercept-contract.ts`, `intercept.ts` (with
the latch), `classify.ts`, `egress-policy.ts`, `fast-forward.ts`, `session-scope.ts`, `decideVend`, `vend-create.ts`,
canonical hashing with the injected key, the reason map, agent text and reply rendering, `VEND_BODY_CAP_BYTES` and
the RPC deadlines, `inject-hosts.ts`, the B-4 audit allowlist, and the conformance table with its fake world.

### PR-3b2 — the iron-proxy carrier (NEXT PR; not built by this plan) [Updated 2026-12-09]

Specified here per F74a; committed as its own plan file on branch `feat-credential-broker-pr3b2-11637` (cut from
main, draft PR `Ref #11637`) by PR-3b1's ship step (F93). Items as written 2026-12-05, with these 2026-12-09 amendments: item 8's classifier, push-discovery, GraphQL
refusal and body cap moved to PR-3b1 (F73, F79c), and the hook runs PR-3b1's interceptor with socketpair-backed
deps; proposals go through `createVendApprovalRequest` on the dispatcher side with only `{kind, host, fields,
bodyBytes}` from the hook (F78); the hook receives the derived action-hash subkey for `VendDeps.actionHashKey()`
(F76); item 6's token is the scoped mint `generateInstallationToken(id, { repositories:
sessionRepoScope(...).tokenRepositoryNames, permissions: BROKER_TOKEN_PERMISSIONS })` (PR-3b2 adds both fields and
`BROKER_TOKEN_PERMISSIONS = {contents:"write", pull_requests:"write", issues:"write", metadata:"read"}` to PR-3b1's
`sessionRepoScope`, F89; its test asserts each entry is in the App manifest's `default_permissions` at or above that
level, and covers a mixed-case connected repo and a non-github.com host, F94), a second dispatcher mint
at the chain spawn site, failing closed with no unscoped fallback (F72, AC-L15), while the flag-off mint stays
byte-equal (A-1); iron-proxy `max_request_body_bytes` is generated as `VEND_BODY_CAP_BYTES + 1` and the grpc-js
receive limit is set explicitly with a test (F71); the hook bundle carries no devDependency at runtime and is booted
in the runner image by a test (F80); the build-time `cosign verify` of the pinned digest with the shared identity
constant (F49, AC-B22); the hook-bundle half of AC-L13; memo section 15 with items 8-10 and the CLO's L-g and L-h
wording (appendix); the router-credential check in the adapter's `handler.ts` (F88); AC-B16 with a distinct flag-off
refusal code, one copy-deck row with copywriter sign-off, Approve absent at landing-page render with the route as the
backstop, the frame 26 layout of `credential-vend-approval.pen` without the Reload button, and a tracking fix for the
"Approved, can be used once" text once the flag is off or the latch fires (F87, CPO review); the
`approval-vend-unshown` rule with an `ops.ts` emitter edit giving the event the fingerprint
`["approval-vend-unshown", approvalId]` (sharp-edges review); the dispatcher wires `actionHashKey: () =>
deriveApprovalHashKey()` from `server/approval/hash-key.ts`. A server-side `compare` fallback for `fast_forward`
is a follow-up behind a CLO re-screen, not PR-3b2 scope (F86).

#### PR-3b2 items (as specified 2026-12-05)

1. **Bake** the injector binary in a Dockerfile stage `FROM <zot mirror>@sha256:<pin>` (by digest, never tag or Docker Hub) to the generic path `/app/bin/egress-injector`; a build-time check that the baked binary's sha256 equals the one extracted from the pinned image; image-pin Guard 3 admits exactly the Dockerfile (CTO F2; obligations 2, 6).
2. **Per-session chain** spawned beside the forwarder when the flag reads on, the session is entitled and the B-1 check passes (item 9): session CA (EC, critical name constraints = the four hosts, excluded IP ranges; key in a per-session tmpfs dir outside the sandbox), router, injector (all listeners but the tunnel on loopback; upstream = the forwarder only), hook (one per session; env holds no secret: the dispatcher runs `deriveApprovalHashKey` and passes only the derived 32-byte action-hash subkey over the inherited socketpair (the raw pepper also keys Sentry user ids and the erasure ledger); it holds no database key: create-vend, list-live and consume go over the socketpair as a closed set of three typed requests to the dispatcher, which fills workspace, conversation and requester from its own session state (CTO F13); binding passed over an inherited socketpair). The injector reaches the hook by mTLS over the per-session unix socket, with separate per-session hook server and client roots, not session-CA leaves, destroyed with the CA (CTO F26); client fingerprint pinned. CA key, leaves and hook roots destroyed on dispose (B-10). The dispatcher's socketpair handler for hook requests is added as a root in `test/approval/decide-boundary.test.ts`, so nothing the hook can reach imports `decide.ts`.
3. **One lifecycle owner.** The chain is a child of the forwarder's lifecycle object with one idempotent `dispose()` that every teardown path and the reaper call; tests cover spawn-during-teardown and double-dispose (advisor, 2026-12-04).
4. **Watchdog** outside the hook: the dispatcher probes over the socketpair every 1 s on a monotonic clock and counts missed probes only after its own event loop resumes (a dispatcher stall never kills healthy chains); 5 consecutive missed probes kill the hook+injector process group and mark the chain dead (router refuses, arm denies); plus a ppid watchdog in the hook, ported from `infra/egress-forwarder.mjs` (CTO F3). A dead chain is terminal for the session, with no respawn (B-10 destroyed the CA key and the sandbox trusts only it). Vend rows bind the conversation and stay usable by its next session within the TTL; no card is marked unusable (CTO F32, re-ruling F14). The agent gets `chain-dead`, whose text names `github_push_branch` and `create_pull_request` and says to retry the same push unchanged in a new session, which gets a fresh chain. "Session" means the dispatcher's session object: a cold restart or reaper-then-resume creates a new one and spawns a new chain.
5. **Flag.** The dispatcher reads `credential-broker` through `flag.ts` at the spawn site and on warm re-resolve; the result chooses the env and whether the chain spawns and feeds `brokerLive` into the arm's context. The hook's `readFlag` is a socketpair call to the dispatcher, which re-resolves the flag (30 s cache) and web access (`resolveWebEgressStrict`, uncached) on each vend (CTO F4, F10).
6. **Env with flag on** (sandboxed commands in web-egress sessions lose `GH_TOKEN`, `GIT_ASKPASS`, `GIT_INSTALLATION_TOKEN`, `GIT_USERNAME` to `WEB_EGRESS_ENV_DENY_CENSUS` in `agent-runner-sandbox-config.ts`, so when `brokerLive` that census exempts the placeholder `GH_TOKEN` and a placeholder askpass set; the real token never enters `buildAgentEnv`): the inject hosts leave `NO_PROXY`; `NODE_USE_ENV_PROXY=1`; `GH_TOKEN` becomes a sanctioned placeholder (the real per-session token, scoped to the session allowlist, goes to the injector only, B-6); `NODE_EXTRA_CA_CERTS`/`GIT_SSL_CAINFO` point at the session CA certificate. Flag off: byte-equal to today (A-1).
7. **Arm.** `decideSandboxNetworkAccess` allows exactly the four inject hosts when `brokerLive` is true; `brokerLive` is a getter on `CanUseToolContext` that reads the chain state live, not a boolean stored at session start (test row: the chain dies, then the arm denies); every other host and every other state unchanged.
8. **Proposer.** Every refusal body is readable by both clients: `text/plain` for git and a JSON `message` for `gh`. Reasons `chain-dead` and `session-restart-required` (flag or web access turned off mid-session) join the one reason→agent-text map (declared here, not early in PR-3a, CTO F34). `gh pr create` (GraphQL) gets `graphql-refused`, whose agent text names the `create_pull_request` platform tool; bodies over the 3 MiB cap (decoded bytes) get `body-too-large`; a consumed approval whose push GitHub rejects stays spent and a retry raises a new card (CTO F20, F21; test row). The hook ports `policy.mjs` and `approval-hook.mjs`: classification (with the raw-request classifier below), vend decision via `decideVend`, write proposals through `create_vend_approval_request`, 3 MiB body cap, RPC deadlines, B-4 field list only, GraphQL refused until repository-checked (B-6).
   - **Raw-request classifier** (moved from PR-3a, CTO F29): a module refusing `X-HTTP-Method-Override`, `X-HTTP-Method`, `X-Method-Override` and every bracketed or encoded `_method` spelling before classification.
   - **Push-discovery** (moved from PR-3a, CTO F29): kind `push-discovery` (exactly `GET …/info/refs?service=git-receive-pack` and the receive-pack `POST` whose body is exactly `0000`) needs no approval and is audited at info level. **Admitted by the CLO as a read on 2026-12-05** under the exact shapes of AC-L7 (classified on the exact bytes forwarded; allowlisted repository; session token); anything else is a write. B-2 (PR-4) confirms the probe changes no ref and fires no push webhook, or discovery is withdrawn. The `push-not-vended` fallback (F20) is not needed and is not built.
9. **B-gate mechanisms owed before B-2** (CTO F12.3): B-1 becomes a fail-closed seam that refuses until PR-3c: the session-start check is wired at the spawn site, finds no PR-3c store, refuses the injector and mirrors the refusal to Sentry (CTO F30; P14); B-3 journald scrub at the process boundary with a test feeding the injector's real output; B-4; B-6; B-9; B-10 single source and CA destruction. B-1's per-org and personnel lists and the B-11 notice record store move to PR-3c.
10. **Session-level CI measurement** (CTO F5) extending the spike workflow to drive production SDK options on a GitHub-hosted runner with decoy credentials: flag-on routes for all four hosts; no vended credential in the flag-off, unresolvable, injector-dead, forwarder-dead and web-off rows; revocation bound with a fake clock. The measurement stubs the B-1 seam to pass in CI only (decoy credentials, no production store).
11. **A-5 record** of the newest signed mirror+verify pair (≥ 3 h apart) in the provenance file; restore pin set (obligation 7); freshness poll and CVE scan coverage (9); obligation 10 met by construction: F2 bake, build-time digest check, ci-deploy.sh IMAGE_VERIFY_MODE default enforce, constant spawn path; CLO confirms (CTO F31); recurring GHCR visibility read (11); C4 `egressInjector` (12).
12. **ADR-325 amendment** (F4 reason replaces "also needs #12906"; placement, hook custody, the F26 mTLS roots, revocation bound, obligation 10 by construction) and the memo addendum on hook placement and key custody against r9 (memo s10, the CLO's).
13. **Sentry rules and runbook** (moved from PR-3a, CTO F23; beside their emitter). Each rule cites `knowledge-base/engineering/operations/runbooks/credential-vend-refused.md` (new in PR-3b), which maps each reason to an operator action, with one `action_filters` arm (or rule) per cadence, because `reportVendRefusal` sends one constant message and a repeating arm would use up a shared `frequency_minutes` window: (a) `reason` in {`approval-unavailable`, `internal`}; (b) `reason=consume-failed` and `subreason` starting `rpc_error` or equal to `unknown`; (c) `reason=flag-off` and `subreason=read-failed`. A per-reason fingerprint; a free `frequency_minutes` value from the "taken:" list in `issue-alerts.tf`; plus the `approval-vend-unshown` rule for PR-3a's 409 op (counted per row, keyed on the approval id the op carries). The reason set is imported from one source; `issue-alerts.tf` and `alert-reference.json` change together.

- [Added 2026-12-09, PR-3b1 work] **Measure the `Host` header on the real hook wire before the carrier ships.** Go's HTTP server moves `Host` out of `req.Header` into `req.Host`; if iron-proxy builds the proto header map from `req.Header`, every real request reaches the core with no `Host` pair, and with `duplicateHeaders: true` `bindHost` would deny all of them `host-mismatch`. PR-3b1's `translate.ts` stays faithful to the wire (no synthesized `Host`). PR-3b2's CI row records one real `TransformRequestRequest` and, if `Host` is absent, either declares the capability differently or has `translate.ts` add the pair from `request.host` with a conformance sub-row for it.
- [Added 2026-12-10, PR #13848 review] **Carried from PR-3b1 to PR-3b2.** Each is a PR-3b2 task; none is built in PR-3b1.
  - **F103, and the handler's two dark REJECT branches (obs P2-5).** `handler.ts` REJECTs `internal` with no audit on three branches: the catch (F103), a `passthrough` verdict reaching the injector (after F105, also expected traffic: a tunnel-less request to a non-inject host), and an unknown outcome. PR-3b2 mirrors all three to Sentry with distinct closed tokens `exception`, `passthrough-at-injector` and `unknown-outcome`, not only the catch; the handler comment that a passthrough "means the router and the core disagree" is corrected with it.
  - **F105.** The PR-3b2 router refuses a non-CONNECT head first (405/400, as the spike's `parseConnectHead`), so a missing CONNECT target reaching the injector is only the row-12c case.
  - **R1, real git against a pending row.** Run real `git push` and `git fetch` through iron-proxy against a pending row and a refused row, and record the line git shows. The R1 ruling flips if iron-proxy rewrites or drops a REJECT carrying status 200. [Added 2026-12-10, obs N3] Every PR-3b2 metric, alert or log query counts vend outcomes from the verdict's outcome and reason, never the HTTP status: refused git POSTs return 200.
  - **R3, the forwarder has no secrets stage.** A CONNECT to a non-inject target whose `Host` and SNI name an inject host is routed to the forwarder (`route("example.com:443") === "forwarder"`), where F84 is not enforced; PR-3b2 shows the forwarder has no secrets stage, so such a tunnel carries only the agent's own stand-in. The R3 ruling flips if the router can read SNI before TLS.
  - **R8, the cap-sized round trip.** A `modified_request` carrying a cap-sized (3 MiB) body, sent on every approved `rest` and `git-push` inject [Amended 2026-12-10, CTO T1: and on every inject whose body is not empty, including upload-pack read POSTs], round-trips under the grpc-js receive limit set explicitly in PR-3b2 (F71); a CI row measures it.
  - **R4, the known-answer key check at spawn.** The dispatcher sends a known-answer HMAC with the action-hash subkey at spawn, and the hook checks it before its first `decide`, so a hook keyed differently from `deriveApprovalHashKey()` (wrong derivation or `info`, a zero-filled or mis-decoded buffer) fails closed at spawn instead of surfacing as `approval-unavailable` / `hash-divergence` denies (data seat R4 (c)).
  - **R2, the raw-name declarations hold on the real wire.** The iron-proxy harness declares `rawTarget`, `rawMethod`, `rawAuthority` and `rawHeaderNames` because its proto carries them as sent; Go's net/http may reject or canonicalize a padded header name (rows 11e, 23c) or an odd method before the hook sees it. PR-3b2 measures these against the running proxy and drops any declaration the wire does not honour (F5 note, PR #13848 review).
  - **AC-L7, "the token must be the session token".** Enforced by the carrier, not the core; measured with AC-L15 and B-9.
  - **Body cut at cap + 1 (quality P3-e).** The injector policy must cut at `VEND_BODY_CAP_BYTES + 1` (`max_request_body_bytes: 3145729`), as `translate.ts` assumes; the spike template cuts at exactly the cap, and `test/egress-injector-policy.test.ts` R40 ("the hook's cap equals iron-proxy's max_request_body_bytes") pins that current equality, so PR-3b2 flips R40 to cap + 1.
  - **[Added 2026-12-10, fix round 1] Fork objects read by SHA (security FR-S2).** A read injected for an allowlisted repository can return an object from any fork in its network (`compare/<base>...<sha>`, `commits/<sha>`, blobs, codeload, upload-pack `want <sha>`). Accepted for PR-3b1 (reads only; ADR-325 fix-round-2 amendment item 5); PR-3b2 measures whether the repository-scoped installation token limits it.
  - **[Added 2026-12-10, fix round 1] Push options on the card (security FR-S1).** The push-option name rule refuses `fast_forward` spellings, but a claim written in an option's value (`note=fast_forward:yes`) still reaches the card. PR-3b2, with CPO copy, labels the card's push-options row as text the agent wrote that Soleur did not check.
  - **[Added 2026-12-10, fix round 1] Observability residue (obs fr1 P3-1 to P3-5, N1).** A cause field on the audit line for fast-forward's swallowed throw and its cap-caused `unknown` (not a cache change: CTO T5 keeps the cache); a createVend transport throw distinct from `rpc_error`; a distinct subreason for spoof attempts; a `// review: swallowed` marker in `refuse()`; an audit line when session-scope drops a URL.
  - **[Added 2026-12-10, fix round 1] Real iron-proxy on a forwarded tunnel (testdesign F7).** `route.test.ts`'s "no credential is attached" checks the harness's model of the forwarder; PR-3b2 measures it on the running proxy, with R3.
  - **#13871 blocks turning the flag on.** Off-allowlist reads and own-repository reads with no read rule are decided before the flag is turned on for any workspace (CPO P2).

### PR-3c — B-1 and B-11 stores (after PR-3b2, before PR-4; CTO F30; not built by this plan)

A separate PR merged before PR-4 starts B-2. It lands the stores the PR-3b seam checks:

1. **B-1 lists:** the per-org list and the server-side Jikigai personnel list the session-start check reads; with them present the seam passes for listed sessions and still refuses when a list is absent or unreadable (P14).
2. **B-11 notice record store.**
3. **Data decisions for both** (P15): a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR) and a DSAR allowlist decision for each; the CLO names them in the B-8 register amendment (memo s7 B-8).

## Files to Create (PR-3b1) [Updated 2026-12-09]

All paths under `apps/web-platform/` unless noted. About 29 new files.

- `server/credential-broker/intercept-contract.ts` — the adapter contract types (F67, F84, F92).
- `server/credential-broker/intercept.ts` — `createInterceptor`, the order, gate, latch, reply rendering, re-exports (F66, F83, F85).
- `server/credential-broker/classify.ts` — raw-request classification (F73; AC-A8, AC-B14, AC-B15, AC-L7).
- `server/credential-broker/egress-policy.ts` — the policy const; REST write rules generated from `VEND_REST_ENDPOINTS` (F73, AC-B17).
- `server/credential-broker/fast-forward.ts` — server-side `fast_forward` from the pack only (F86, AC-B21).
- `server/credential-broker/session-scope.ts` — `sessionRepoScope` returning `{ repositories }` (F89, F94, AC-B20).
- `server/approval/hash-key.ts` — `deriveApprovalHashKey`, env-default `hmacActionText`, `computeActionHash` (F81).
- `server/egress-adapters/iron-proxy/transform.proto` — vendored from the spike; read by tests only (F91).
- `server/egress-adapters/iron-proxy/types.ts` — TS mirrors of `transform.proto` (no `@grpc/*` import, F80).
- `server/egress-adapters/iron-proxy/translate.ts` — `TransformRequestRequest` to `InterceptedRequest`.
- `server/egress-adapters/iron-proxy/route.ts` — CONNECT host to injector or forwarder from the core's `normalizeHost`; a missing target to the injector (F88, [Updated 2026-12-09] F105).
- `server/egress-adapters/iron-proxy/handler.ts` — `BrokerVerdict` to `TransformRequestResponse` (F88).
- `test/credential-broker/conformance/cases.ts`, `world.ts`, `harness-core.ts`, `harness-iron-proxy.ts`, `run.test.ts` (F69, F84, F90, AC-B18, Guard 9).
- `test/credential-broker/transport-boundary.test.ts` (F68, F81, AC-B19, AC-L13a, Guard 8; reuses `test/approval/source-scan.ts`'s `stripComments`, `resolveSpecifier`, `parseSource`, `censusSource`).
- `test/credential-broker/inject-host-census.test.ts` (AC-B12a).
- `test/credential-broker/{intercept,classify,egress-policy,fast-forward,session-scope}.test.ts`, `test/approval/hash-key.test.ts` and `test/egress-adapters/iron-proxy/{types,translate,route,handler}.test.ts` (unit edges not in the table; `types.test.ts` asserts field names against the proto).

## Files to Edit (PR-3b1) [Updated 2026-12-09]

About 34 edited files, most of them import-path changes.

- `server/approval/canonical.ts` — add `computeActionHashWithKey` (throws `key_unavailable` on a key that is not 32 bytes); remove `deriveApprovalHashKey`, the env-default `hmacActionText` and `computeActionHash` (moved to `hash-key.ts`, F81); export `isVendRestEndpoint` (F92).
- Production importers of the moved functions (import path only): `server/approval/gate-flow.ts`, `server/approval/reattach.ts`, `server/approval/view-model.ts`, `server/credential-broker/vend-create.ts`.
- `server/credential-broker/vend-decision.ts` — `VendDeps.actionHashKey()` read in its own try (F76, F82); hashes with `computeActionHashWithKey`; a `flag-off` / `off` result is visible to the interceptor's latch (F85).
- `server/credential-broker/vend-audit-keys.ts` — `session-restart-required` in `VEND_REASONS`; `CLASSES` + `push-discovery`; `SUBREASONS` + `host-mismatch`, `host-spelling`, `method-override`, `content-type`, `encoding`, `outside-allowlist`, `flag-off`, `web-off`; audit `source` admits `"intercept"`; the stale "push-not-vended" comment (F79, F85, F92).
- Cross-consumers of that widening: `server/credential-broker/vend-audit.ts`, `server/sentry-scrub.ts` (`safeVendFields`), `test/credential-broker/vend-agent-text.test.ts` (its `toHaveLength(16)` pin and the absence assertion for `session-restart-required`), `test/credential-broker/vend-sentry-scrub.test.ts`, `test/credential-broker/vend-audit.test.ts`.
- `server/credential-broker/vend-agent-text.ts` — `session-restart-required` text from the copy deck; `knowledge-base/product/design/approvals/credential-vend-copy-deck.md` gains the `github_push_branch` fallback for that text (CPO review).
- `VendDeps` builder: `decideVend` has no production caller today, and `VendDeps` is built only in `test/credential-broker/vend-decision.test.ts` (its `deps()` helper gains `actionHashKey`; `vend-create.test.ts` and the rls-fuzz test use `computeActionHash` and an RPC client, not `VendDeps`).
- `test/approval-guard1-mutation.test.sh` — mutations G1-K1..K4 anchor on `canonical.ts`'s `createHmac, hkdfSync` import, the `deriveApprovalHashKey(pepper)` return, the `key_unavailable` throw and `HASH_KEY_INFO`; re-anchor them on `hash-key.ts` / `computeActionHashWithKey` (verification pass, deepen 2026-12-09).
- Test importers of the moved functions (import path or `vi.mock` target only; the list from `rg -lE '\b(deriveApprovalHashKey|computeActionHash|hmacActionText)\b' apps/web-platform/test` on 2026-12-09): `test/approval/{canonical,canonical-vend,cc-push-boundaries,gate-deps,gate-flow-payload,gate-flow-resolver-snapshot,gate-flow,reattach-redaction,reattach-vend-row}.test.ts`, `test/approval/{inbox-surfaces,landing-page}.test.tsx`, `test/credential-broker/{vend-create,vend-decision}.test.ts`, `test/server/ws-handler-approval.test.ts`.
- `test/credential-broker/dark-boundary.test.ts` — one directory-prefix SANCTIONED key (F83); its assertion `found.sort()` equals `Object.entries(SANCTIONED)` is rewritten to match a directory prefix, because `brokerSpecifiers` yields one entry per adapter file.
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md` (repo root path) — Decision 1 addendum.

PR-3b1 does not edit `cc-dispatcher.ts`, `github-app.ts`, `Dockerfile`, `server/sandbox*`, `infra/sentry/**`, the
approval UI components or routes, workflows, C4 or the DPIA memo.

## Technical Approach

### Architecture

[Updated 2026-12-09] PR-3b1 builds the boxes marked (3b1); the rest of the diagram below is PR-3b2's carrier.

```mermaid
flowchart LR
  subgraph carrier[carrier: iron-proxy hook in PR-3b2, a later adapter elsewhere]
    adapter["iron-proxy adapter (3b1): route, translate, handler"]
  end
  subgraph core[transport-neutral core, server/credential-broker (3b1)]
    icpt["intercept.ts: order, gate, latch"]
    cls["classify.ts + egress-policy.ts"]
    ff[fast-forward.ts]
    scope[session-scope.ts]
    dv[decideVend]
  end
  adapter -- InterceptedRequest --> icpt
  icpt -- BrokerVerdict --> adapter
  icpt --> cls
  icpt --> ff
  icpt --> scope
  icpt -- writes only --> dv
  icpt -- "InterceptDeps: flag, web, listLive, consume, createVend, actionHashKey" --> deps[(deps: fakes in 3b1 tests; socketpair to dispatcher in PR-3b2)]
  table["conformance table (3b1): cases.ts, world.ts"] -. runs .-> adapter
  table -. runs .-> icpt
```

PR-3b2 carrier (unchanged from 2026-12-05):

```mermaid
flowchart LR
  subgraph sandbox[bwrap sandbox]
    cli[agent CLI / git / gh]
  end
  subgraph app[app container, per session]
    router[CONNECT router]
    inj[injector process]
    hook[approval hook]
    fwd[egress forwarder]
    disp[dispatcher]
  end
  cli -- CONNECT inject host --> router
  cli -- CONNECT other host --> router
  router -- inject hosts --> inj
  router -- other hosts --> fwd
  inj -- mTLS over per-session unix socket --> hook
  hook -- socketpair: create-vend, list-live, consume, flag, web access --> disp
  disp -- service-role RPC --> db[(approval_request)]
  inj -- upstream only --> fwd
  fwd --> gw[egress gateway] --> gh[GitHub]
```

Revocation bound stated for #11637: no new vend decision more than 35 s after flag-off or web-access-off (30 s flag cache + 5 s hook deadline); none after forwarder or chain loss; vends decided before the event are not recalled.

### Implementation Phases

#### PR-3b1 phases (this PR) [Updated 2026-12-09]

TDD (`cq-write-failing-tests-before`): each phase lands its failing tests first.

- **P0 (done before work):** CLO plan re-screen 2026-12-05 and amendment re-screen 2026-12-09 (L-a..L-j).
- **P1 — key seam and reasons:** `hash-key.ts` split and the import-path changes (F81; every existing test green
  with only its import changed, which is the refactor's proof); `computeActionHashWithKey` and
  `VendDeps.actionHashKey()` in its own try (F76, F82; a known-answer test records hex digests on main BEFORE the
  move, for PR-3a's fixtures under `vi.stubEnv('SENTRY_USERID_PEPPER', <synthesized>)`, and both
  `computeActionHash` and `computeActionHashWithKey(x, deriveApprovalHashKey())` must equal those literals after it;
  31- and 33-byte keys throw `key_unavailable`); `session-restart-required` in
  `VEND_REASONS`, `vend-agent-text.ts`, the copy deck; the `CLASSES` / `SUBREASONS` / `source` widening with the
  cross-consumer list; the stale "push-not-vended" comment removed (F79).
- **P2 — contract and policy leaves:** `intercept-contract.ts`, `egress-policy.ts`, `classify.ts`,
  `fast-forward.ts`, `session-scope.ts`, each with unit tests.
- **P3 — conformance table and core harness, red first (F99):** `cases.ts`, `world.ts` (with `HarnessObservation`,
  `fakeSecrets`, `fakeUpstream`, controllable dep failures, barrier and clock), `harness-core.ts`, `run.test.ts`
  with Guard 9 and its how-to-add-a-harness header, landing red against a stubbed `intercept.ts`. The table is the
  spec; the latch rows use injected flag and web-access stubs, never real timers.
- **P4 — interceptor:** `intercept.ts` (the order, host normalization and binding, lazy memoized body, structural
  refusals incl. framing, request-target and stand-in position, gate and latch with re-checks, reply rendering,
  createVend/pending, audit once per refusal) until every row is green on the core; P4's unit tests cover what the
  table does not.
- **P5 — iron-proxy adapter:** `transform.proto`, `types.ts`, `translate.ts`, `route.ts`, `handler.ts`,
  `harness-iron-proxy.ts` (proto encode-then-decode); every row green through the adapter; adapter unit tests for
  the translation edges (duplicate headers, CONNECT target vs SNI, body cut at cap + 1, passthrough-at-injector and a
  rejected `decide()` to REJECT).
- **P6 — guards:** `transport-boundary.test.ts` (Guard 8); the SANCTIONED directory key in `dark-boundary.test.ts`;
  `inject-host-census.test.ts` (AC-B12a).
- **P7 — ADR:** the ADR-325 Decision 1 addendum with the contract pointer, the table pointer and the
  does-not-carry list.
- **Ship (blocking, F93):** commit the PR-3b2 and PR-3c sections (with their ACs, Guards 3 and 5, and the PR-3b2
  Observability, Encryption and Task Design blocks) as
  `knowledge-base/project/plans/<date>-feat-credential-broker-pr3b2-chain-plan.md` on branch
  `feat-credential-broker-pr3b2-11637` cut from main, push it with a draft PR saying `Ref #11637`; PR-3b1 does not
  ship until that draft PR exists. PR-3b1's own archive keeps this plan whole.

#### PR-3b2 phases (next PR; not built by this plan)

The signed pair: after PR-3a0 merged, the signing mirror dispatch and a verify ≥ 3 h later (operator go-ahead), then
the CLO re-screen of A-5 against that pair. B1 bake + image-pin Guard 5 + build check + F49 `cosign verify`; B2 chain
spawn/teardown/watchdog/CA and hook-root destruction; B3 env, flag plumbing, arm, the scoped mint; B4 hook `main.ts`
running PR-3b1's interceptor, the socketpair handler, the fail-closed B-1 seam, `chain-dead`, the two remaining
Sentry rules with their runbook beside the emitter; B5 obligations 7/9/11/12, the obligation 10 by-construction
record, the ADR-325 placement amendment and C4 first, then the CI measurement and the A-5 record last.

## Alternative Approaches Considered

| Alternative | Why not | Tracking |
|---|---|---|
| Host container for the injector | Shared daemon or per-session container control; no docker.sock; needs an immutable host replace (CTO F2) | n/a |
| One hook per host | Weaker B-7; a frozen loop stalls every session (CTO F3) | n/a |
| Hook inside the dispatcher | The dispatcher holds every secret; fires r9 (CTO F3) | n/a |
| Waiting for #12906's real allow arm | Revocation is at the hook and chain; the arm need not revoke (CTO F4) | #12906 stays open |
| Flagsmith client in the hook | A third secret (r9) (CTO F10) | n/a |
| Hook mTLS from session-CA leaves | Ruled out: separate per-session hook server and client roots (CTO F26) | n/a |
| Marking live vend cards unusable on chain death | Vend rows bind the conversation and stay usable by its next session (CTO F32) | n/a |
| B-1 and B-11 stores in PR-3b | PR-3b ships a fail-closed seam; the stores and their data decisions go to PR-3c (CTO F30) | PR-3c |

## User-Brand Impact

- **If this lands broken, the user experiences:** an agent's `git push` or `gh` write hanging on a card that never appears or cannot be approved, a vend refusal shown as a bare 403, a dead chain that leaves the agent with no next step, or a push that works with the flag off and fails with it on.
- **If this leaks, the user's data and repositories are exposed via:** a credential attached to a request after the flag or web access was turned off, a session CA, hook root or installation token readable in the sandbox, a request the injector sends without a hook decision, or request paths, queries or bodies persisted in logs (B-3).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one unapproved push to one user's repository, or one leaked installation token, is a single-user incident that ends trust in the product's core promise; it is not an aggregate-pattern risk.

- **[Updated 2026-12-09] PR-3b1's own exposure:** nothing in production calls the core, so PR-3b1 cannot attach a credential or raise a card for a user; its one live change is the import path of the action-hash key on the approval surfaces (F81), pinned by a known-answer test so no shown hash changes. What PR-3b1 fixes for later is the policy itself: a wrong row in the classifier, the latch or the order (F70) becomes PR-3b2's production behaviour unchanged, which is why the conformance table and the PR-3b1 CLO diff re-screen (L-i) gate its merge.

- **[Updated 2026-12-10] Known PR-3b2 consequence (CPO P2), reads outside the allowlist:** with the flag on, a GitHub read of a repository outside the conversation's repositories is refused, not forwarded. That covers a public `git clone`, an `npm install github:…` or `pip install git+https://github.com/…` dependency, and a release download. All of these work today because production sends GitHub traffic direct. The agent is told the repository can't be reached from this conversation. Follow-up #13871: PR-3b2 decides whether off-allowlist reads are forwarded without the credential (CLO re-screen required). That decision is a precondition for turning the flag on for any workspace.
- **[Updated 2026-12-10] Known PR-3b2 consequence (CPO P2), own-repository reads with no read rule:** some reads of the conversation's own repository are refused as `unclassified` because no read rule matches. These are Git LFS downloads (batch API), release downloads, source archives, and API calls by repository id after a rename. The same follow-up #13871 decides whether each gets a read rule or the read-specific refusal text, before the flag is turned on.
- **[Updated 2026-12-10] Accepted scope-out (CPO P3), REST write body not shown:** an Owner approving a REST write, such as a pull request or a comment, sees the method, path, query and a fingerprint of the body, not the body itself (PR-3a B-5). One approval can publish text the agent chose through the workspace's GitHub connection, including on a public repository. The approval binds that exact body, so a different body needs a new approval. Showing the body is tracked in #13872.
- **[Updated 2026-12-10] Bounded residual (CPO P3), revocation window:** after an Owner turns off the flag or Agent web access, a running conversation can still use the GitHub access for up to 35 s (Guard 7: the 30 s flag cache in PR-3b2 plus the hook's deadlines). In that window a read can still carry the credential. A write still needs its own approved, unconsumed row. The leak line above ("a credential attached to a request after the flag or web access was turned off") means "after this window", not "at the instant of the change".
- **[Updated 2026-12-10] Known card inaccuracy (CPO P3), "Used once" without delivery:** if an approval is consumed and the session's latch then refuses the write (flag or web access turned off in between), the approval stays spent (F21/F96). The card shows "Used once" and "Your GitHub access was used once for this {push / request}", although nothing reached GitHub. The card already says it does not report whether GitHub accepted the write. Wording that separates "spent" from "delivered" stays an ADR-325 precondition before the card ships with the core.
- **[Updated 2026-12-10] "A vend refusal shown as a bare 403" (the broken-landing line above), mitigated for git POST (CTO R1):** the core renders refusals of `POST …/git-receive-pack` and `POST …/git-upload-pack` on github.com as a git-protocol `200` reply (side-band text and `ng` lines, or a pkt-line `ERR`), so git shows the agent the refusal text instead of a bare 403 or "Everything up-to-date". `GET …/info/refs` and a request whose capabilities lack side-band or report-status keep the 403 `text/plain`. Real git through iron-proxy against a pending row is measured in PR-3b2. [Amended 2026-12-10, CTO T2] Precisely: a push that asked for report-status without side-band gets a plain report-status reply (`unpack ok` and `ng` lines); a push that asked for side-band without report-status, or for neither, keeps the 403, because a band-3 reply there makes git move the remote-tracking ref (measured with git 2.56.1); more than 100 refused updates get one band-3 message with side-band, the 403 without it. Outcomes are counted from the verdict, never the HTTP status (obs N3).
- **[Updated 2026-12-10] Accepted residual (CPO P8), fast-forward not confirmed on very large pushes:** when a push's pack declares more than 10,000 objects (`FF_MAX_PACK_OBJECTS`, lowered from 50,000 by CTO T4), or its history walk needs more than 100,000 parent edges (`FF_MAX_WALK_EDGES`), or an object inflates past 16 MiB (`FF_MAX_INFLATED_BYTES`), Soleur records `fast_forward` as `unknown`. The Owner's card then shows the push as a force-push, with the "Soleur could not confirm this keeps the branch history" line, even when the push only adds commits. This is rare under the 3 MiB body cap. It gives the same answer on every retry of the same push, and it fails toward caution: the Owner is warned about a risk that is not there, and is never left unwarned about one that is. If the Owner denies such a push, the agent can use the `github_push_branch` platform tool. Revisit if alpha telemetry shows `unknown` on ordinary pushes.
- **[Updated 2026-12-10] Agent texts (CPO P4-P7):** `hash-divergence` gets its own do-not-retry text, `graphql-refused` names the REST way out for reads, a push of more than 100 refs gets the `too-many-updates` text, and every agent text is ASCII-only (git's GET leg sends no charset). Final texts: the copy deck.

CPO sign-off is required before `soleur:work` begins; `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

[Updated 2026-12-09] **PR-3b1** (this PR). The core has no production caller; its error paths return `deny`
verdicts with a `VEND_REASONS` reason and call `deps.audit`, which PR-3b2 wires to `reportVendRefusal`. The one
production path PR-3b1 changes is where the live approval code (`gate-flow.ts`, `reattach.ts`, `view-model.ts`,
`vend-create.ts`) imports the action-hash key from (`hash-key.ts`, F81); its existing failure signal is the
`approval-key-unavailable` alert, unchanged. PR-3b1 adds no Sentry rule (F87 moved `approval-vend-unshown` to PR-3b2).

```yaml
liveness_signal:
  what: existing Sentry issue alert approval-key-unavailable on op approval-key-unavailable (server/approval/ops.ts), the signal for the moved deriveApprovalHashKey path; unchanged by PR-3b1
  cadence: per key-derivation failure on a live approval surface
  alert_target: Sentry issue alert to the operator email route (existing)
  configured_in: apps/web-platform/infra/sentry/issue-alerts.tf and apps/web-platform/infra/sentry/alert-reference.json (existing; PR-3b1 edits neither)
error_reporting:
  destination: Sentry web-platform project (SENTRY_DSN) for the live approval paths (unchanged); the interceptor reports only through deps.audit, a fake in PR-3b1 tests and reportVendRefusal from PR-3b2
  fail_loud: every interceptor failure the core catches (dep throw or timeout, key read failure, malformed request) is a deny with a reason and exactly one audit (conformance rows 25-30); a rejecting decide() is a REJECT or internal reply with ZERO audits (row 31 pins audits []), so the PR-3b2 handler mirror (F103) is its only signal; rows 25-31 assert no credential and no upstream call on each failure [Corrected 2026-12-10, PR #13848 review obs P3-6]
failure_modes:
  - mode: the hash-key move changes a live approval hash (a card's shown hash no longer matches)
    detection: the known-answer test computeActionHash(x) === computeActionHashWithKey(x, deriveApprovalHashKey()) on PR-3a fixtures, and every existing approval test green with only its import changed
    alert_route: "layer 6: the workflow run log (vitest failure in the CI unit project, blocking the merge); in production the existing approval-key-unavailable alert and PR-3a's stale-hash refusal"
  - mode: the core and an adapter disagree on a policy row
    detection: test/credential-broker/conformance/run.test.ts (every applicable row through every harness; Guard 9)
    alert_route: "layer 6: the workflow run log (vitest failure in the CI unit project, blocking the merge)"
  - mode: a transport type or a secret-reading module enters the core's import closure
    detection: test/credential-broker/transport-boundary.test.ts (Guard 8)
    alert_route: "layer 6: the workflow run log (vitest failure in the CI unit project, blocking the merge)"
  - mode: an inject-host literal appears outside inject-hosts.ts and the allowlisted files
    detection: test/credential-broker/inject-host-census.test.ts (AC-B12a)
    alert_route: "layer 6: the workflow run log (vitest failure in the CI unit project, blocking the merge)"
logs:
  where: no new log line in PR-3b1 (the core logs nothing; audit goes through deps.audit with the B-4 allowlist)
  retention: n/a in PR-3b1; approval_request rows per ADR-309 (unchanged)
discoverability_test:
  command: jq -r 'has("approval-key-unavailable")' apps/web-platform/infra/sentry/alert-reference.json
  expected_output: "true"
```

**PR-3b2** (next PR; specified 2026-12-05):

```yaml
liveness_signal:
  what: Sentry issue alert credential-vend-refused on the warning event "credential-vend refused" (reason/subreason tags), plus SOLEUR_EGRESS_VEND / SOLEUR_EGRESS_VEND_REFUSED / SOLEUR_EGRESS_ROUTE markers shipped by Vector to Better Stack
  cadence: per refusal (debounced 10 min per key in reportVendRefusal); per vend and per routed CONNECT for markers. Marker levels: SOLEUR_EGRESS_VEND info, journald only; SOLEUR_EGRESS_VEND_REFUSED and SOLEUR_EGRESS_CHAIN_DEAD warn, shipped (vector.toml app_container_warn_filter keeps level >= 40 only); SOLEUR_EGRESS_ROUTE info, journald only, consistent with B-3
  alert_target: Sentry issue alert to the operator email route used by approval-key-unavailable
  configured_in: apps/web-platform/infra/sentry/issue-alerts.tf and apps/web-platform/infra/sentry/alert-reference.json (credential-vend-refused and approval-vend-unshown created in PR-3b2 beside their emitters, CTO F23, F87); markers in the PR-3b hook and router modules
error_reporting:
  destination: Sentry web-platform project (SENTRY_DSN); hook-process refusals mirror through the dispatcher socketpair so the hook holds no Flagsmith key
  fail_loud: the watchdog kill emits SOLEUR_EGRESS_CHAIN_DEAD with session and reason; the B-1 seam refusal mirrors to Sentry
failure_modes:
  - mode: vend approve attempted without the shown hash (old client, generic card, direct RPC)
    detection: PR-3a's RPC refusal mapped to op approval-vend-unshown (ops.ts, warnSilentFallback; PR-3b2 adds the per-row fingerprint)
    alert_route: Sentry issue alert approval-vend-unshown (created in PR-3b2 with the ops.ts fingerprint edit, counted per row)
  - mode: vend refused for approval-unavailable, internal, consume-failed (rpc_error or unknown) or flag-off read-failed
    detection: reportVendRefusal tags reason and subreason
    alert_route: Sentry issue alert credential-vend-refused
  - mode: hook frozen or dead
    detection: in-surface probe over the socketpair every 1 s from the dispatcher; the event carries session, last_ok_ms, pid_alive and stage (spawn, bind, serve) so a dead process, a frozen loop and a failed bind are distinguished in one event
    alert_route: Sentry issue alert egress-chain-dead (created in PR-3b2) plus Better Stack marker
  - mode: injector opens a connection not through the forwarder (B-9)
    detection: CI measurement row and the router's SOLEUR_EGRESS_ROUTE line per CONNECT
    alert_route: CI failure on the spike workflow; Sentry on router refusal
  - mode: B-1 seam refuses a chain (expected for every session until PR-3c; flag off everywhere until PR-4)
    detection: the seam's Sentry mirror at the spawn site, tagged with the missing store
    alert_route: Sentry event; no issue alert until PR-3c makes a refusal unexpected
logs:
  where: app container stdout to journald, Vector to Better Stack, with injector path/query/URL text removed before journald (B-3)
  retention: Better Stack retention of the web-platform source (existing); approval_request rows per ADR-309 (PA-38 30-day action-text removal)
discoverability_test:
  command: jq -r 'has("credential-vend-refused") and has("approval-vend-unshown")' apps/web-platform/infra/sentry/alert-reference.json
  expected_output: "true"
```

## Encryption Posture

[Updated 2026-12-09] **PR-3b1** adds no store and no connection. The one secret it touches is the action-hash key,
which `decideVend` and the interceptor now take as an injected `Buffer` (`VendDeps.actionHashKey()`, F76) instead of
reading `SENTRY_USERID_PEPPER` themselves; the server-side dep still derives it with `deriveApprovalHashKey()`. The
key is held only for the call, is never placed in a verdict, an audit field or a reply, and a test asserts its bytes
do not appear in any of them. The block below is PR-3b2's (the CA, the hook roots and the chain connections).

```yaml
at_rest:
  - store: per-session CA key, leaf keys and hook server and client root keys, tmpfs directory outside the sandbox in the app container
    mechanism: plaintext-exception
    evidence: PR-3b2 chain module (key dir mode 0700, destroyed at teardown, B-10 test)
    defends_against: nothing at rest; the keys live only in memory-backed tmpfs for the session's lifetime
    does_not_defend: a compromise of the app container process user during the session
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: in-container tmpfs; the B-10 destruction test is the control"
in_transit:
  - connection: sandboxed client -> router -> injector
    enforced_at: PR-3b2 router module and env (NODE_EXTRA_CA_CERTS / GIT_SSL_CAINFO set to the session CA)
    tls: TLS 1.2+ terminated by the injector with a leaf of the session CA
    cert_verification: on
    does_not_defend: the injector itself reading plaintext (by design; memo R1, R5)
    disclosed_as: not-publicly-claimed (C-4/C-6 wording waits for flag-on)
  - connection: injector -> hook
    enforced_at: PR-3b2 hook server (mTLS over the per-session unix socket, pinned client fingerprint)
    tls: mTLS with separate per-session hook server and client roots, not session-CA leaves, destroyed with the CA (CTO F26)
    cert_verification: on
    does_not_defend: a compromised dispatcher, which mints the roots
    disclosed_as: not-publicly-claimed
  - connection: injector -> forwarder -> gateway -> GitHub
    enforced_at: injector upstream config (forwarder only) and the injector's upstream TLS verification
    tls: TLS 1.2+ to GitHub through the CONNECT tunnel
    cert_verification: on
    does_not_defend: GitHub-side compromise
    disclosed_as: not-publicly-claimed
exception:
  justification: a per-session CA or hook root key cannot be encrypted at rest with any key the same process does not also hold; tmpfs plus destruction at teardown is the control
  tracking_issue: "#11637"
  reevaluate_when: the chain moves off the session's host or a CA or hook root outlives a session (memo r9)
  expires_on: 2027-03-01
```

## Infrastructure (IaC)

### Terraform changes

[Updated 2026-12-09] **PR-3b1:** none (F87). **PR-3b2:** `apps/web-platform/infra/sentry/issue-alerts.tf` (existing root, auto-applied by `apply-sentry-infra.yml`) gains `credential-vend-refused` (three arms, per-reason fingerprint), `egress-chain-dead` and `approval-vend-unshown` (per-row fingerprint set by the `ops.ts` emitter), beside their emitters (CTO F23, F87). No new provider, no new variable. The binary is baked into the existing app image; no host change.

### Apply path

Sentry: the existing push-to-main apply on PR-3b2's merge (three rules); PR-3b1 applies nothing. Image (PR-3b2 only): the existing `ci-deploy.sh` pull-from-zot path with cosign verify (`IMAGE_VERIFY_MODE` default `enforce`); no host change.

### Host fan-out

No `terraform_data` SSH provisioners are touched.

### Distinctness / drift safeguards

`scheduled-terraform-drift.yml` plans the sentry root read-only; the alert-reference gate keeps TF and the reference file in step.

### Vendor-tier reality check

Sentry issue alerts are on the current plan (sibling rules exist).

## Task Design

[Updated 2026-12-09] PR-3b1 adds no scheduled task. Both tasks below are PR-3b2's.

```yaml
tasks:
  - task: injector freshness poll (obligation 9)
    trigger: daily schedule via the existing image-cve-scan workflow (extended), plus an upstream release/GHSA check
    services: reads GitHub releases and advisories for the injector upstream; writes a GitHub issue on a new release or advisory
    next: nothing (a human triages the filed issue)
    human_reentry: close the filed issue or disable the job step
    dedupe: the issue is keyed by upstream version or GHSA id in its title; an open issue with the same key is updated, not re-filed
    source_dedupe: dedupes on the version/GHSA key against open issues with the label it applies
  - task: GHCR visibility read (obligation 11; a separate read-only scheduled workflow, because the mirror workflow's header promises no schedule and no push trigger)
    trigger: weekly schedule on the mirror workflow's verify mode
    services: reads GHCR package visibility through bc_curl; writes nothing on success, a GitHub issue on non-private
    next: nothing
    human_reentry: disable the schedule
    dedupe: one open issue keyed "registry proxy image visibility" is updated, never duplicated
    source_dedupe: same key
```

## Guard Contract

Guards 1, 2 and 4 are in the PR-3a plan; Guard 4's flag-on rows run in PR-3b2 (AC-B1). [Updated 2026-12-09]
Which PR builds each guard: Guard 8 and Guard 9 are new and PR-3b1's; Guard 6 row 5 (the census, as the new
`inject-host-census.test.ts`) and Guard 7 rows 1, 4, 5 and 6 bind PR-3b1 at the core level; Guard 3, Guard 5,
Guard 6 rows 1-4 and Guard 7 rows 2-3 are PR-3b2's.

### Guard 3 — vend alert covers the reason set

**Property.** Every refusal reason the ruling names reaches the Sentry rule, from one source.

**Assembly.** `VEND_REASONS` in `vend-audit-keys.ts`, the rule in `issue-alerts.tf`, `alert-reference.json`, `sentry-alert-reference-gate.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `internal` from the TF rule | RED |
| 2 | Rename a reason in `VEND_REASONS` without the rule | RED |
| 3 | Add a second subreason to the rule after a compliant first, misspelled | RED |
| 4 | The gate parses zero rules | RED |

**Harness rows.** Must-PASS: a reason outside the alerted set (e.g. `no-row`) does not need to be in the rule.

### Guard 5 — image reference only in the reviewed file

**Property.** The registry proxy image or its digest is named in production configuration only in the Dockerfile stage, by digest from zot.

**Assembly.** Guard 3 of the image-pin test (closed list and carve-out), the cron-egress census, and the build-time binary check.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reference the image by tag in the Dockerfile | RED |
| 2 | Add a second production file naming the digest after the Dockerfile | RED |
| 3 | Name the GHCR path in `server/` | RED (census) |
| 4 | image-pin Guard 3's grep returns zero files | RED |

**Anchor.** The pin equals the spike provenance digest (existing guard) and the recorded mirror/verify runs; a weakening must edit the provenance file, the image-pin test and the Dockerfile together, which CODEOWNERS on `apps/web-platform/infra/` reviews.

### Guard 6 — one inject set (B-10)

**Property.** Router `INJECT_HOSTS`, injector `allowlist` and `secrets` hosts, policy `inject_hosts`, CA name constraints and the arm's allow set are all generated from `inject-hosts.ts` and equal the four hosts.

**Assembly.** Every consumer reads the tuple; the test parses each generated artifact.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `gist.github.com` to the router only | RED |
| 2 | Hard-code the CA constraints | RED |
| 3 | Add a fifth host to the tuple | RED (four-host pin) |
| 4 | The test finds zero consumers | RED |
| 5 | A new consumer in `server/` or the spike port carries an inject-host literal not sourced from `inject-hosts.ts` | RED (census "unclassified" bucket) |

### Guard 7 — revocation bound

**Property.** After flag-off or web-access-off no vend is decided later than 35 s; after forwarder or chain loss none is.

**Assembly.** The hook's per-vend re-resolution, the flag cache, the watchdog, the router's no-fallback rule.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Cache the web-access read in the hook | RED |
| 2 | Raise the flag cache above 30 s | RED |
| 3 | Give the router a fallback route for inject hosts | RED |
| 4 | Reorder: re-resolve after attaching the credential instead of before | RED (observed inside the window, not after) |
| 5 | A `listLive`/`consume` deadline longer than the hook's 5 s limit | RED (the 35 s bound assumes the deadlines fit inside the hook limit and the 30 s flag cache) |
| 6 | Remove the latch, or reset it when the flag comes back on (AC-L5) | RED (conformance row 16) |

### Guard 8 — transport boundary (constraint 1; CTO F68, F81, F83, CLO L-f) [Updated 2026-12-09]

**Property.** No file under `server/credential-broker/**` or `server/approval/**` names an iron-proxy, gRPC or
Cloudflare type or package in any import form; no module reachable at runtime from
`server/credential-broker/intercept.ts` reads `process.env` or reaches a module that holds a Sentry, Flagsmith,
logger or Supabase client; no non-test module outside `server/egress-adapters/**` imports an adapter.

**Assembly.** Three scans, each over its whole population, not one directory or one import form:
(1) the deny scan — every file under `server/credential-broker/**` and `server/approval/**`, comments stripped,
every specifier form (static, `import type`, inline `type`, re-export, dynamic `import()` with a literal) checked for
`egress-adapters`, `@grpc/`, `.proto`, `cloudflare:`, `@cloudflare/`, and identifiers `TransformRequest`,
`transform.v1`; (2) the closure walk — the transitive runtime import closure of `intercept.ts` (value imports,
re-exports, dynamic `import()` with a literal, resolved through the `@/` alias; a line starting `import type` is
skipped, as depcruise's `tsPreCompilationDeps: false`, while an inline `type` specifier inside a value import counts,
F81), accepting only in-repo modules plus `node:crypto`, `node:zlib` and `zod/v4`, denying by exact path
`lib/supabase/{service,server,client,tenant}.ts`, `lib/feature-flags/**`, `server/credential-broker/{flag,vend-audit}.ts`,
`server/logger*`, `server/approval/hash-key.ts` and `@sentry/*`, and failing on any `process.env` token in a closure
file (`server/approval/service.ts` is admitted: it imports only approval-wire, tools and is-obj); (3) adapter
isolation — every importer of `server/egress-adapters/**` under the roots of `dark-boundary.test.ts` plus `infra/`,
with only `test/credential-broker/conformance/harness-iron-proxy.ts` and `test/egress-adapters/iron-proxy/*.test.ts`
admitted by exact name. Cost bound: scan 3 finds candidates by a plain text search for `egress-adapters` and parses
only matches. The walk reuses `test/approval/source-scan.ts`'s `stripComments`, `resolveSpecifier`, `parseSource`
and `censusSource`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `import type { TransformRequest } from "@/server/egress-adapters/iron-proxy/types"` in `classify.ts` | RED (scan 1; every import form) |
| 2 | `intercept.ts` value-imports `./vend-audit` (Sentry, logger) or `./flag` (Flagsmith) | RED (scan 2, denied by path) |
| 3 | `fast-forward.ts` adds `import { request } from "node:https"` | RED (scan 2, not in the closed allowlist) |
| 4 | `canonical.ts` regains `deriveApprovalHashKey(pepper = process.env.SENTRY_USERID_PEPPER)` | RED (scan 2, `process.env` in a closure file) |
| 5 | `server/cc-dispatcher.ts` imports `@/server/egress-adapters/iron-proxy/handler` | RED (scan 3) |
| 6 | The closure resolves fewer than its floor (`intercept.ts`, `classify.ts`, `egress-policy.ts`, `vend-decision.ts`, `canonical.ts`) | RED |
| 7 | `vend-decision.ts` changes `import type { BrokerFlag } from "./flag"` to a value import | RED (scan 2) |
| 8 | A synthetic file under `server/approval/` with `/* */` inside a string literal followed by `@grpc/` | RED (instrument control: comment stripping cannot hide the specifier) |
| 9 | `route.ts` gets its own host normalizer instead of importing the core's | RED (one normalizer: `route.ts` and `intercept.ts` import the same export) |

**Harness rows.** Must-PASS: the existing `import type { BrokerFlag } from "./flag"` in `vend-decision.ts`; every
adapter file importing `@/server/credential-broker/intercept` (the SANCTIONED directory key); a comment that
mentions `@grpc/grpc-js`; `harness-iron-proxy.ts` and `test/egress-adapters/iron-proxy/handler.test.ts` importing
the adapter.

**Anchor.** The allowlist and the denied paths are literals in the test; widening them is a reviewed edit of the
test file, and CLO L-f binds the closure rule.

### Guard 9 — conformance completeness (constraint 2; CTO F69, F84, F90) [Updated 2026-12-09]

**Property.** Every applicable row of the shared conformance table runs through every registered harness, and every
harness reports the same normalized observation the table expects.

**Assembly.** `cases.ts` (the rows, their `requires`, and the pinned ids of rows 1-7), every `harness-*.ts` under
`test/credential-broker/conformance/` (each declaring its `CarrierCapabilities`), the runner's explicit `HARNESSES`
list asserted equal to the `harness-*.ts` glob, and the fake world (one instance per row).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The iron-proxy harness skips row 7 (filter, `.skip`, `.only` or `.todo`) | RED (executed ids != applicable ids; skip markers refused) |
| 2 | Delete row 4 from `cases.ts`, or add `requires: ["sni"]` to row 1 | RED (rows 1-7 ids pinned and always required) |
| 3 | A new `harness-*.ts` file missing from `HARNESSES` | RED (list != glob) |
| 4 | The iron-proxy handler attaches the credential on `deny` (fake secrets stage swaps anyway) | RED (`credentialAttached` observed at the fake upstream) |
| 5 | The fake store's consume is not exactly-once | RED (rows 3, 13, 35) |
| 6 | A harness declares `duplicateHeaders: false` while its carrier keeps duplicates | RED (the iron-proxy harness's capabilities are asserted equal to the adapter's declared constant) |
| 7 | A harness that receives or imports `row.expected` and echoes it | RED (the runner passes only `row.input`; `cases.ts` exports no expected values to harness modules) |
| 8 | `requires: ["duplicateHeaders"]` moved from row 18's duplicate sub-id to the whole of row 18 | RED (`requires` pinned per sub-id as a literal) |
| 9 | A harness returns before its equality assertion completes | RED (a row counts as executed only after the `toEqual` resolves) |

**Control.** The core harness with `decide` replaced by a constant deny fails at least 30 rows (proves the table
discriminates).

**Harness rows.** Must-PASS: a harness that adds adapter-only assertions after the shared observation; a harness
without `duplicateHeaders` skipping only the sub-ids that require it; rows run in a seeded shuffled order with one
world per row (no module-level world).

**Anchor.** The expected observation is declared once per row in `cases.ts`; a harness cannot override it.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "PR-3 of #11637 (session CA, router, mTLS hook, NO_PROXY, SandboxNetworkAccess allow)" | PR-3b2 items 1-7 | mapped (PR-3b2) |
| 3 | "then get a CLO re-screen before implementing" | Operator Holds / Legal domain review; Phase B0 | mapped |
| 4 | "Production writes need my explicit go-ahead (#13549's verify dispatch included)" | Operator Holds | mapped |
| 5 | "Never spell the registry proxy image name in a new file outside the A-5 allowlist" | Guard 5 | mapped |
| 6 | "The iron-proxy gRPC hook is a thin adapter. No iron-proxy or gRPC types in server/credential-broker/ or server/approval/" | Proposed Solution PR-3b1 items 1, 3; Guard 8; AC-B18, AC-B19 | mapped |
| 7 | "One TS adapter interface and a shared conformance table with 7 cases ... a later Cloudflare Worker handler ... runnable against it without core changes" | items 2, 4; Guard 9; AC-B18 | mapped |
| 8 | "iron-proxy-specific parts (per-session CA, NO_PROXY, gRPC receive limit, ~4 MiB cap) stay in the adapter or infra and are listed in the PR body under 'does not carry to Cloudflare'" | "Does not carry to Cloudflare" list; item 10; AC-L14 | mapped |
| 9 | "Per-session installation tokens are scoped to the session's repo allowlist; canonical hashing stays in server/approval/canonical.ts" | item 5 (`session-scope.ts` repositories half, F89; `canonical.ts` with `hash-key.ts`, F76, F81); AC-B20; PR-3b2 AC-B20b, AC-L15 | mapped |
| 10 | "ships dark with no change to public or legal wording (ADR-311 D6)" | Overview; AC-B18 (nothing outside the adapter directory imports `intercept.ts`; nothing imports the adapter) | mapped |
| 11 | "Keep the plan scoped to one shippable dark PR; if ... too large ... have the CTO rule on a split" | Split Assessment; F74, F74a | mapped |

Ask 2 ("plan it") maps to the PR-3a plan and this one together. Asks 6-11 are the 2026-12-09 brief (constraints 1-4
paraphrased in the brief's own words).

### Plan-Item Provenance

| Plan item | User words cited | Verdict |
|---|---|---|
| PR-3b2 topology, proposer, narrow allow | "PR-3 of #11637" | asked |
| PR-3b2 B-gate mechanisms and B-1 seam | inferred: CTO F12.3, F30 — B-2 needs every B-gate but B-2/B-8 | inferred (justified) |
| PR-3b2 CI measurement | "SandboxNetworkAccess allow" + memo s13.5 | asked |
| PR-3b1/PR-3b2 Sentry rules | inferred: CTO F23 — beside their emitter | inferred (justified) |
| PR-3c B-1 and B-11 stores | inferred: CTO F30 — before PR-4 starts B-2 | inferred (justified) |
| PR-3b1 F76 key seam | inferred: CTO F76 — hashing with the pepper from env cannot run in a hook that holds only the subkey | inferred (justified) |
| PR-3b1 `fast-forward.ts` | inferred: CTO F51 (PR-3a review) assigned it to PR-3b; F77 | inferred (justified) |
| PR-3b2 AC-B16 and `approval-vend-unshown` | inferred: PR-3a review F64, CTO F23, F87 (land with the vend-row creator) | inferred (justified) |
| PR-3b1 `hash-key.ts` move | inferred: CTO F81 — Guard 8 (ask 6) cannot pass while `canonical.ts` reads env | inferred (justified) |

### Split Assessment

[Updated 2026-12-09]

- Before the split, PR-3b as amended: about 46-48 files and 3,200-3,500 changed lines across the dispatcher, env,
  arm, `server/credential-broker`, the new adapter, `Dockerfile`, `test/infra`, `infra/sentry` and workflows.
  Thresholds exceeded.
- Ruling: split (CTO F74; revised by F74a, F87, F89, F93). **PR-3b1 (this plan):** subsystems
  `server/credential-broker`, `server/approval/{canonical,hash-key}.ts` and the four import-path callers,
  `server/egress-adapters/iron-proxy` (new), `test/credential-broker`, `test/approval` (import paths), ADR-325.
  About 63 files by the Files lists (about 29 new, about 34 edited, more than half of the edits one-line import
  changes), about 2,000-2,400 changed lines, most of it tests. One self-contained dark unit: no spawn, no production
  caller of the core, no token, no flag read, no infrastructure apply. Above the file threshold only by the mechanical
  import changes F81 requires; the CTO kept it one PR (F74, F87).
- **PR-3b2:** the iron-proxy carrier (8-10 production files plus Dockerfile, workflows, C4, memo s15).
- **PR-3c:** the B-1/B-11 stores (CTO F30).
- Recommendation: ship PR-3b1 as one PR as scoped here (CTO F74, F87, F89, F93); PR-3b2 and PR-3c follow as
  separate PRs from their own plan file.

## Open Code-Review Overlap

[Updated 2026-12-09] Four open `code-review` issues name files this plan edits:

- #3242 (tool_use WS event lacks raw name field; `cc-dispatcher.ts`): acknowledge — a different concern on a file only PR-3b2 edits.
- #3243 (decompose `cc-dispatcher.ts`): acknowledge — PR-3b1 does not edit `cc-dispatcher.ts`; PR-3b2 puts the chain lifecycle and the hook socketpair handler in their own modules and adds only call sites to the dispatcher, which moves in #3243's direction without taking it on.
- #2246 (KB polish; names `github-app.ts`): acknowledge — PR-3b1 does not edit it; PR-3b2 only calls `generateInstallationToken` with `repositories` and `permissions`.
- #11825 (harden `extractTfMonitorNames()`; names `issue-alerts.tf`): acknowledge — PR-3b1 and PR-3b2 add issue alerts, not cron monitors, so the monitor-name parse is not exercised.

## Operator Holds

- [Updated 2026-12-09] Hold: Operator-authorizes: merging PR-3b1. The merge applies no infrastructure; it releases and deploys the app with the core and the adapter uncalled and the action-hash key read from its new module; nothing spawns and no token is minted.
- Hold: Operator-authorizes: merging PR-3b2. The merge creates the `credential-vend-refused`, `egress-chain-dead` and `approval-vend-unshown` rules and ships the baked binary in the app image; the topology stays dark (flag off) and the B-1 seam refuses every chain until PR-3c.
- Hold: Operator-authorizes: merging PR-3c (new personal-data stores reach prd).
- The signing dispatches, #13549 and the Flagsmith flag creation are held in the PR-3a plan's Operator Holds.

Gate (CLO): the re-screen of memo s13 item 5 on this plan before implementation (done 2026-12-05 and 2026-12-09) and on **each** of the PR-3b1 and PR-3b2 diffs before it merges (CLO L-i), with A-5 confirmed against the signed pair; the CLO also confirms obligation 10 by construction (CTO F31) and rules on push-discovery (CTO F20, F29).

## GDPR Gate (plan Phase 2.7, advisory)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **`GDPR-Art-5e` / `GDPR-Art-17` (Important, PR-3c)** — the B-11 notice-record store and the B-1 personnel list are new personal-data stores. Do: give each a lawful-basis annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR), and a DSAR allowlist decision; the CLO names them in the B-8 register amendment (memo s7 B-8). PR-3b's seam stores nothing (CTO F30).
- **B-3 / B-4** — the injector's log output is scrubbed of path, query and body before journald (AC-B6).

## Architecture Decision (ADR/C4)

### ADR

- [Updated 2026-12-09] **PR-3b1:** an addendum to ADR-325 Decision 1 (interface/carrier line): the vend policy is a
  transport-neutral core (`intercept-contract.ts`, `intercept.ts`) behind one adapter contract, checked by one shared
  conformance table; the iron-proxy hook is the first adapter; the "Does not carry to Cloudflare" list above,
  worded per AC-L14 (Cloudflare Sandbox only as a possible later interception point, untested, owned by #9859 Arm D;
  no data-location or placement word next to it). ADR-325's status stays `adopting`. No new ADR: this refines
  Decision 1 rather than deciding something new.
- **PR-3b2:** amend **ADR-325** (placement baked into the app image; one hook per session holding only the derived action-hash subkey — no service-role, pepper or Flagsmith key, database access only through the dispatcher's closed three-request socketpair (retracting ADR-325's "holds the service-role and HMAC keys for every session"); mTLS over the per-session unix socket with separate per-session hook server and client roots destroyed with the CA (CTO F26); out-of-process watchdog; revocation at the hook and chain with the 35 s bound, replacing "also needs #12906"; obligation 10 met by construction (CTO F31); status stays `adopting` until PR-4). If the CLO admits push discovery (CTO F20, F29), add an addendum to ADR-311 D4 and ADR-325 naming the discovery class and its exact request shapes.

### C4 views

- [Updated 2026-12-09] PR-3b1 changes no C4 view (no new container, component or runtime edge; the core is code inside `platform.webapp`). **PR-3b2:** add components beside `platform.webapp.egressForwarder` (model.c4:163): `egressRouter`, `egressInjector`, `egressHook`; edges `engine.claude -> egressRouter`, `egressRouter -> egressInjector`, `egressRouter -> egressForwarder`, `egressInjector -> egressHook` (mTLS over the per-session unix socket), `egressHook -> webapp` (socketpair, three typed requests), extend the `webapp -> approvalStore` edge text (model.c4:715) to cover the dispatcher-mediated vend RPCs, `egressInjector -> egressForwarder`; rewrite the `engine.claude -> egressForwarder` description (model.c4:698) for the narrow allow; the containers view includes; resolve the views.c4:5 GAP note for the forwarder if the new components make it render. The new Sentry issue alerts are not cron monitors, so the count prose on `github -> sentry` does not move. Run `c4-code-syntax.test.ts`, `c4-render.test.ts` and `c4-count-parity.test.sh`.

### Sequencing

ADR-325 stays `adopting`; PR-4 sets `accepted` after B-2.

## Acceptance Criteria

AC ids are stable: AC-A8 and AC-A10 moved here from the PR-3a plan. [Updated 2026-12-09] Per the split (CTO F74,
F87, F89, F93; CLO L-i) this PR, PR-3b1, carries only the ACs under "PR-3b1". The ACs under "PR-3b2" are specified now and move
with the PR-3b2 section at PR-3b1's ship step; PR-3b1 does not check them.

### PR-3b1 — Functional (this PR)

- [x] AC-A8 The raw-request classifier refuses the three override headers (any case) and every bracketed, encoded or partial `_method` spelling; a must-pass query row passes. (PR-3b1: in `classify.ts`, conformance row 11.)
- [x] AC-B10a The core renders every refusal and pending `reply`: git on `github.com` gets `text/plain` with the reason text, `gh` on `api.github.com` gets JSON `{message, reason, approval_id?}`; `session-restart-required` is in `VEND_REASONS` with agent text from the copy deck (with the `github_push_branch` fallback for a push), and a latched or web-off refusal carries subreason `flag-off` or `web-off` (F85). (Router, hook-timeout and `chain-dead` texts are AC-B10b, PR-3b2.)
- [x] AC-B12a Inject-host census: `test/credential-broker/inject-host-census.test.ts` walks `server/`, `lib/` and `app/` for string literals whose whole value equals one of the four inject hosts; files outside `inject-hosts.ts` and the explicit allowlist of files that already hold them land in a red "unclassified" bucket; a must-RED row adds a synthetic unseen file; the new core and adapter modules import `isGithubInjectHost` and hold no literal.
- [x] AC-B14 A REST write vends only with exactly one `Content-Type` of `application/json` and no method-override header (`X-HTTP-Method-Override`, `X-HTTP-Method`, `X-Method-Override`); anything else is refused before the approval read. The content type is not hashed, so this check is the control (PR-3a review, CTO F53).
- [x] AC-B15 A credentialed request never follows a redirect, and the hashed host equals the CONNECT target, the SNI and the single `Host` header; a mismatch or a second `Host` is refused (PR-3a review, CTO F63). (PR-3b1: the host-binding half in the core, generalized per F84 — `host` required, every carrier-declared name present, all present names equal after normalization — conformance rows 12 and 38; the no-redirect half is the carrier's and is re-asserted in PR-3b2.)
- [x] AC-B17 The policy's REST write rules equal PR-3a's `VEND_REST_ENDPOINTS` (`server/approval/canonical.ts`): a test reads both and fails on any difference (PR-3a review, CTO F52). (PR-3b1: the rules are generated from `VEND_REST_ENDPOINTS`; the test stays as a pin.)
- [x] AC-B18 One adapter contract and one conformance table (constraint 2): `intercept-contract.ts` defines `CarrierCapabilities`, `InterceptedRequest` (required `host`, lazy `body()`), `BrokerVerdict`, `InterceptDeps` and `Interceptor`, with the four adapter obligations as TSDoc; `test/credential-broker/conformance/cases.ts` holds the rows (the operator's seven are rows 1-7, ids pinned, always required; each row's expected observation declared once with its `requires`); `run.test.ts` runs every applicable row through `harness-core.ts` and `harness-iron-proxy.ts` and both are green; the runner fails if a harness's executed ids differ from its applicable ids, or if `HARNESSES` differs from the `harness-*.ts` glob (Guard 9). A new adapter needs a harness file only: no edit to `server/credential-broker/**` or `cases.ts`. Nothing outside `server/egress-adapters/iron-proxy/` imports `intercept.ts`, and no non-test module imports the adapter (`dark-boundary.test.ts`, Guard 8 scan 3). The core refuses the session's `credentialStandIn` anywhere but the single `Authorization` header and every inject row observes `credentialLocations` `["authorization"]` (F95); an adapter memoizes `body()` and forwards exactly its bytes (F98).
- [x] AC-B19 Transport boundary (constraint 1): `test/credential-broker/transport-boundary.test.ts` is blocking and green with Guard 8's three scans; `dark-boundary.test.ts` gains one directory-prefix SANCTIONED key, `server/egress-adapters/iron-proxy/`, permitting exactly `@/server/credential-broker/intercept` (F83), and no other new entry; no `BrokerVerdict` variant has a field that can hold a token, an injected header value or a modified body (type test); `handler.ts` maps a passthrough at the injector and a rejected `decide()` to REJECT (F88).
- [x] AC-B20 Session scope single source and hashing in `canonical.ts` (constraint 4): `session-scope.ts` exports `sessionRepoScope`, which requires the github.com host and lowercases owner and repo itself (`null` or a wrong host yields no scope); the classifier's allowlist reads `InterceptSession.repositories` built from it; tests cover a mixed-case connected repo and a non-github.com host (F94). The token fields land in PR-3b2 in the same function (F89). `canonical.ts` keeps the canonical text and the HMAC construction and gains `computeActionHashWithKey(input, key)`, which throws `ApprovalCanonicalError("key_unavailable")` on a key that is not 32 bytes; `deriveApprovalHashKey`, the env-default `hmacActionText` and `computeActionHash` live in `server/approval/hash-key.ts` (F81); a known-answer test pins both `computeActionHash(x)` and `computeActionHashWithKey(x, deriveApprovalHashKey())` to hex digests recorded on main before the move, under a synthesized `vi.stubEnv` pepper; `decideVend` reads `deps.actionHashKey()` in its own try (any throw is `approval-unavailable` / `key-unavailable`, F82).
- [x] AC-B21 Server-side `fast_forward` (F51, F86): `fast-forward.ts` walks commit parents inside the pack from `new`; a walk ending exactly at `old` is `yes`; a deltified commit whose base is not in the pack, a missing commit or any error is `unknown`; it makes no network read; the result is cached per (repo, old, new) for the interceptor's lifetime; an agent-supplied `fast_forward` is never read, so the hash equals that of the same push without it (conformance row 22).

### PR-3b1 — Legal conditions (CLO L-i)

- [x] AC-L5 Guard 7 covers read vends. After the hook observes flag-off or web-off, it refuses every request until the session ends. (PR-3b1, F85: an observed off — at the gate or from `decideVend` — latches; a read failure denies without latching; a latched session makes zero flag and web reads; conformance row 16, Guard 7 row 6; PR-3b2 measures it end to end.)
- [x] AC-L7 Discovery is only a GET to `/{owner}/{repo}[.git]/info/refs` with the query exactly `service=git-receive-pack` and no body, or a POST to `…/git-receive-pack` with no content encoding whose whole body is the 4 bytes `0000`, classified on the exact bytes forwarded. The repository must be on the session allowlist and the token must be the session token. Any other receive-pack POST that parses with at least one ref update is a git-push write and needs a consumed approval. Any other request to an allowlisted repository that matches no read, discovery or write shape is refused before the approval read, as `unclassified` (or `invalid-action` for a malformed push body), with no approval row and no credential; it is never pending. Any request whose {owner}/{repo} is outside the session allowlist, or cannot be resolved from the exact bytes forwarded, is refused before the approval read, with one `VEND_REASONS` member as the reason, no approval row and no credential (CLO L-j). B-2 (PR-4) records that the probe changes no ref and fires no push webhook; if it does, discovery is withdrawn. (PR-3b1: the shapes in `classify.ts`, conformance rows 8-9.) [Reworded in place 2026-12-10, CLO L2 citing L-j; "the token must be the session token" is enforced by the carrier and measured in PR-3b2 with AC-L15 and B-9.]
- [x] AC-L13a Everything reachable at runtime from `intercept.ts` holds no Supabase client, no `server/github-app.ts`, no Flagsmith, logger or Sentry client and no secret read from env. A blocking vitest source scan enforces this. It walks the transitive import closure of `intercept.ts` (PR-3b1) and of the hook entrypoint (PR-3b2, over the esbuild metafile inputs), and accepts only in-repo modules plus `node:crypto`, `node:zlib` and `zod/v4`. It names `vend-audit.ts`, `flag.ts` and the client-bearing paths (`lib/supabase/{service,server,client,tenant}.ts`) as denied, and fails on any `process.env` read in that closure (CLO L-f; Guard 8 scan 2, which follows runtime edges per F81: `import type` lines are erased at compile time and skipped). The classifier's repository allowlist comes from `InterceptSession` (B-7), never from a request field; the core logs nothing outside the B-4 fields; every outcome reason is a `VEND_REASONS` member; conformance fixtures are synthesized (`cq-test-fixtures-synthesized-only`).
- [x] AC-L14a Cloudflare wording in the ADR-325 Decision 1 addendum and the PR-3b1 body: Cloudflare appears only as "a possible later interception point, untested, owned by #9859 Arm D"; the "Does not carry to Cloudflare" list says what does not carry, never what would; no processor, sub-processor, compliant, GDPR, DPA, EU, region, placement, secure or equivalent word next to Cloudflare; no claim that a Cloudflare handler passes or would pass the table; no Cloudflare name, type or import in `server/credential-broker/` or `server/approval/`; nothing added to `docs/legal/**`, the Art. 30 register, the sub-processor list or expenses.
- [x] AC-LD1 The CLO re-screens the PR-3b1 diff before merge (classification, AC-L7 shapes, the latch, the hash-key move) (CLO L-i).

### PR-3b2 — Functional (next PR; not checked by PR-3b1)

- AC-A10a Sentry rule `approval-vend-unshown` is in `issue-alerts.tf` and `alert-reference.json`, counted per row (the `ops.ts` emitter sets the fingerprint `["approval-vend-unshown", approvalId]`), and `scripts/sentry-alert-reference-gate.sh` passes (moved from PR-3b1, F87).
- AC-B16 With `credential-broker` off, vend cards are not re-sent on attach and approve is refused on every surface (card, landing page, decide route) with a distinct flag-off refusal code and copy-deck text; Approve is absent at landing-page render; a non-vend approval still approves with the flag off; a failed flag read refuses approve and mirrors to Sentry; deny and revoke stay available (PR-3a review, CTO F64; moved from PR-3b1, F87; CPO review).
- AC-B20b `sessionRepoScope` gains `tokenRepositoryNames` and `BROKER_TOKEN_PERMISSIONS`; each permission is in the App manifest's `default_permissions` at or above that level (F89, F94).
- AC-A10b Sentry rule `credential-vend-refused` is in `issue-alerts.tf` and `alert-reference.json`, and the reference gate passes (Guard 3); one arm per cadence with a per-reason fingerprint and a free `frequency_minutes`; the runbook exists and maps every alerted reason to an action.
- AC-B1 A-1 rows (off, unresolvable, unentitled) byte-equal to the literal golden; flag-on entitled row changes exactly `NO_PROXY`, `NODE_USE_ENV_PROXY`, `GH_TOKEN` placeholder and the CA vars (Guard 4). Asserted on the env sandboxed commands receive after `WEB_EGRESS_ENV_DENY_CENSUS`, with `GIT_INSTALLATION_TOKEN` named.
- AC-B2 Arm: with the flag on and the chain live it allows only the four hosts; with the flag off, unresolvable or the chain not live it allows none; unentitled is denied (memo s13.5 bullet 1).
- AC-B3 Session-level CI rows (memo s13.5 bullets 2-3; Guard 7).
- AC-B4 B-9: with the hook down, refusing or timed out, no request leaves with a credential; the injector opens no connection except through the forwarder. B-1 seam: with no PR-3c store present the chain does not spawn and the refusal mirrors to Sentry (P14).
- AC-B5 B-10: Guard 6 green; CA key, leaves and the hook server and client roots absent after teardown on every teardown site and after a reaper run (CTO F26).
- AC-B6 B-3/B-4: the injector's real output through the production log route carries no inject-host path to journald or Better Stack.
- AC-B7 B-7: session A's channel with every request field naming session B uses A's binding and token.
- AC-B8 A-5: provenance file records the signed mirror+verify pair; Guard 5 green; build-time binary digest check green; obligation 10 recorded as met by construction (bake, build-time digest check, `IMAGE_VERIFY_MODE` default `enforce`, constant spawn path) with the CLO's confirmation (CTO F31).
- AC-B9 ADR-325 amended; C4 updated and its three tests green.
- AC-B10b Router-on-a-dead-chain and hook-timeout refusals give git a `text/plain` reason and `gh` a JSON `message`; `chain-dead` has agent text that says to retry the same push unchanged in a new session; a live vend row stays usable by the conversation's next session within its TTL (CTO F32).
- AC-B11 CI rows: a push over 1 MiB (the `0000` probe) vends without an approval row (AC-L7 shapes only); a push over 3 MiB gets `body-too-large`; the hook's env and argv hold no `SENTRY_USERID_PEPPER`; the hook's env holds no Supabase key; a dead chain does not respawn. The iron-proxy `max_request_body_bytes` equals `VEND_BODY_CAP_BYTES + 1` and the grpc-js `grpc.max_receive_message_length` is at least cap + 1 + 1 MiB + 64 KiB, both tested against the constant (F71); the hook bundle boots in the runner image with no devDependency (F80).
- AC-B13 A create-vend request over the socketpair sends exactly one card; an identical retry matching the live row sends none; a WS message missing `actionSha256` for the vend name is refused. Create-vend carries only `{kind, host, fields, bodyBytes}`; the dispatcher computes the hash (F78).
- AC-B22 The image build runs `cosign verify` on the pinned digest with the shared identity constant before the binary is copied (F49).

### PR-3b2 — Legal conditions (next PR)

- AC-L3 The hook's env and argv also hold no Flagsmith key, no `SENTRY_DSN` and no installation token. Sentry refusals carry only B-4 fields. The B-1 seam's refusal adds only `workspace_id` and the condition name.
- AC-L4 The arm allows only an exact match on the normalised host from `inject-hosts.ts`, placed after the not-entitled, egress-not-running, malformed and loopback denies.
- AC-L6 The CI measurement probes Read/Grep/Glob/LS against the CA key directory, the hook roots and the injector's `/proc/<pid>/environ`, and finds no credential.
- AC-L8 The provenance record holds the signed mirror run after PR-3a0, a verify run at least 3 h later and newer than any zot recut, digest equal to the pin at both registries, GHCR private, and `cosign verify` passing at both with the pinned identity and issuer; restore refuses an unsigned or wrongly signed index (test).
- AC-L9 The spawn path cannot be overridden (test). The obligation-10 record names the `IMAGE_VERIFY_MODE=warn` residual, and a test shows no tracked production config sets it.
- AC-L5b Guard 7 measured end to end in the session-level CI rows.
- AC-L12 PR-3b2 carries memo section 15 (text below, items 1-10; items 8-10 added 2026-12-09; the L-g and L-h wording) and extends the frontmatter value of `addendum_2026_12_05` with "items 8-10 added 2026-12-09". The CLO re-screens the PR-3b2 diff (A-6, A-5 against runs 47706845678 and 47725888587, AC-L13b..AC-L15) before merge.
- AC-L13b The AC-L13a scan also walks the hook entrypoint's closure over the esbuild metafile inputs; in the hook, every core dependency is a socketpair request.
- AC-L14b The PR-3b2 body's "Does not carry to Cloudflare" list meets AC-L14a's wording.
- AC-L15 The broker mint passes `repositories` from the single core allowlist source; an empty or unresolved allowlist or a failed mint mints nothing and spawns no chain (no fallback to an unscoped mint, no reuse of the cached unscoped token); a test reads `repository_selection` and the repositories back from the mint response and fails on any repository outside the allowlist; the scoped token reaches only the injector (AC-L3). The allowlist source is PR-3b1's `session-scope.ts`.

### PR-3c — Functional (later PR; not checked by PR-3b1)

- AC-C1 The B-1 lists and the B-11 record store each carry a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path wired to a caller and a DSAR allowlist decision; the B-1 seam passes for a listed session and refuses when a store is absent or unreadable (P14, P15).

### PR-3c — Legal conditions

- AC-L10 Both stores: B-1 personnel list (Art. 6(1)(f), keep an internal-test feature to Jikigai personnel; entry deleted at offboarding; cascades on account deletion; exported in DSAR) and B-11 notice records (Art. 6(1)(f), evidence of Art. 13 notice and prior information under Code du travail L.1222-4; kept while the person is a member of a flag-on workspace plus 2 years (L.1471-1), then deleted; cascades on account deletion; exported in DSAR). A new register PA (next free number), conditioned in-cell on the first row written, describes the stores only. The B-11 notice is versioned, CLO-reviewed text under `knowledge-base/legal/` that also gives Art. 13 information for both stores, and the store keeps only the version. The CI pass-stub of the B-1 seam cannot be reached from production (test).

### Non-Functional and Quality Gates

- [ ] CI green except the known flake #13380 (suites rely on CI; no local battery).
- [x] `soleur:gdpr-gate` run on the diff; CPO sign-off recorded; user-impact-reviewer at review.
- [x] PR bodies say `Ref #11637` and state that no mirror, verify or flag dispatch ran without the operator's go-ahead; the PR-3b1 body carries the "Does not carry to Cloudflare" list.
- [x] Before PR-3b1 ships, the PR-3b2 and PR-3c sections (with their ACs, Guards 3 and 5 and the PR-3b2 Observability, Encryption and Task Design blocks) are committed as `knowledge-base/project/plans/<date>-feat-credential-broker-pr3b2-chain-plan.md` on branch `feat-credential-broker-pr3b2-11637` cut from main, and a draft PR saying `Ref #11637` exists for it (F93; blocking).
- [x] The PR-3b1 body quotes the "Does not carry to Cloudflare" list and states that the token half of constraint 4 ships in PR-3b2 (F89).

## Test Scenarios

Covered by the Guard Contract matrices (run as mutants inside the suites), the AC rows and the session-level CI measurement (item 10), which uses decoy credentials on a GitHub-hosted runner and synthesized fixtures only (`cq-test-fixtures-synthesized-only`).

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO binding rulings F1-F21 of 2026-12-04 and F22-F35 of 2026-12-05. For PR-3b chiefly: F2 placement, F3 hook custody, F4 revocation bound, F5 CI measurement, F10 flag plumbing, F12 stale inputs, F13 no DB key in the hook, F20 reachability, F21 consumed stays spent, F23 Sentry rules beside their emitter, F26 hook mTLS with separate per-session roots, F27 Guards 5-7 not trimmed and Guard 3 here, F29 classifier and push-discovery here, F30 B-1 seam here and B-1/B-11 stores in PR-3c, F31 obligation 10 by construction, F32 no unusable marking (re-ruling F14), F34 no early reasons in PR-3a, F35 this plan split. Rulings table: `knowledge-base/project/specs/feat-credential-broker-pr3-11637/decision-challenges.md` (under knowledge-base/project/specs/archive/ once PR-3a merges). Code comments cite content anchors, never this plan's line numbers (`cq-cite-content-anchor-not-line-number`). [Updated 2026-12-09] CTO rulings F66-F94, F72a and F74a (the platform-neutral constraint, the PR-3b1/PR-3b2 split, and the 2026-12-09 plan-review rulings F81-F94) are in `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md`; the earlier table is archived at `knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/decision-challenges.md`.

### Legal

**Status:** reviewed (CLO re-screen 2026-12-05, cleared with conditions; amendment re-screen 2026-12-09, clearance carries with AC-L13..L15; the diff re-screen is still owed)

**[Updated 2026-12-09] CLO re-screen gate status (ruling L-e, `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md`).** The gate this plan names ("the CLO re-screen of memo section 13 item 5 gates PR-3b; it runs on this plan before implementation starts, and again on the PR-3b diff") is **satisfied for the plan** and **owed for the diff**:

- Plan re-screen: DONE 2026-12-05 with conditions AC-L1..AC-L12 (AC-L3..L9 and AC-L12 bind PR-3b; AC-L10 binds PR-3c; AC-L1, AC-L2 were PR-3a's). Evidence: this section, and task 0.1 of `knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/tasks.md` ("DONE 2026-12-05 (cleared with conditions AC-L1..L12; diff re-screen of PR-3b still owed)"). No standalone audit file was written for it; the memo has no section 15 yet (PR-3b adds it).
- Amendment re-screen (the operator's constraints 1-4 of 2026-12-09): DONE 2026-12-09 by the CLO agent. The clearance carries with three new conditions, AC-L13 (hook-process isolation; enforced by a blocking closed-allowlist vitest scan per CLO L-f, replacing the dependency-cruiser rule first named), AC-L14 (Cloudflare wording) and AC-L15 (scoped mint fails closed), and memo section 15 gains items 8-10 (appendix). AC-L12 is widened to include items 8-10.
- Diff re-screens (CLO L-i, after the split): OWED on **PR-3b1** before it merges (classification, AC-L7 shapes with L-j, the latch, the hash-key move, AC-L13a, AC-L14a), and OWED on **PR-3b2** before it merges (A-6, A-5 against runs 47706845678 and 47725888587, custody, memo s15 with the L-g/L-h wording, AC-B16, AC-L13b, AC-L14b, AC-L15).
- Memo section 15 is carried by PR-3b2 and fires on its merge (CLO L-g); item 2 is reworded for F78 (CLO L-h).
**Assessment:** Memo s13 item 5 cleared on the plans with conditions AC-L1 to AC-L12. A-6 is confirmed on the plan and will be confirmed again on the PR-3b2 diff. A-5 is confirmed against the signed pair when PR-3b2 records it. r9: no limb fires; PR-3b2 carries memo section 15 (L-g). Push discovery is admitted as a read under AC-L7, so F20's fallback is not needed. Obligation 10 is met by construction, with the `warn` residual. PR-3c data decisions are as AC-L10. "Your agent never receives your token" is refused until the C-4 measurement. `docs/legal/**` stays frozen.

### Product/UX Gate

**Tier:** advisory ([Updated 2026-12-09] PR-3b1 edits no UI surface; PR-3b2 carries AC-B16 — a distinct flag-off refusal, one copy-deck row with copywriter sign-off, Approve absent at landing-page render, frame 26 of `credential-vend-approval.pen` without Reload, so no new wireframe (CPO plan review, F87); its agent texts join PR-3a's reason→agent-text map and follow the copy deck)
**Decision:** reviewed
**Agents invoked:** cpo (2026-12-04 sign-off covers PR-3; 2026-12-09 sign-off GRANTED for PR-3b1 with conditions below), copywriter (copy deck)

**CPO PR-3b1 sign-off conditions (2026-12-09):**

1. PR-3b1: add the `github_push_branch` fallback to the copy deck's `session-restart-required` row in the same commit as `vend-agent-text.ts`; a test asserts the agent text equals the deck string exactly. Copywriter sign-off stays with C4 (flag-on).
2. PR-3b1: the hash-key move changes only import paths and `vi.mock` targets in existing approval-surface tests; any changed expected value, hash or rendered string voids this sign-off.
3. PR-3b1: this record (done).
4. PR-3b2: reconcile the copy deck's `chain-dead` row with this plan's `chain-dead` text before the emitter lands; copywriter signs off the winner.
5. PR-3b2: AC-B16 merges with the vend-row creator per F87, not deferred further.
6. Flag-on PR: C4 stands; the B-2 dogfood shows a push that works flag-off still works flag-on for an entitled session.
**Skipped specialists:** ux-design-lead (no new screen in PR-3b1 or PR-3b2)
**Pencil available:** yes

#### Findings

- CPO condition C4 (copywriter sign-off on the final strings and the B-2 cards-per-task figure) blocks the flag-on PR, not PR-3b.
- [Updated 2026-12-09] CPO plan review (PR-3b1): the flag-off approve refusal needs its own copy (neither `decideFailed` nor the 409 `stale` text fits; suggested: "Approving is turned off for this workspace. Your GitHub access was not used for this {push / request}. Deny to close it, or it expires on its own." with Deny only), Approve absent at landing-page render, frame 26 layout without Reload, and a fix for the "Approved, can be used once" text once the flag is off or latched — all moved to PR-3b2 with AC-B16 (F87). `session-restart-required` text gains the `github_push_branch` fallback for a push (PR-3b1).
- The `chain-dead` (PR-3b2), `session-restart-required` (PR-3b1), `graphql-refused`, `body-too-large` agent texts come from `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`.

### Operator decisions (2026-12-05)

- Brand: the vend card's first mention on each surface says "the GitHub access you connected to Soleur" (the workspace's GitHub connection, not the Owner's personal account); later mentions say "your GitHub access". Applied in the copy deck.
- Scope: asked whether PR-3b ships if the legal re-screen does not clear approval-free push discovery, the operator deferred to the CTO, whose ruling F20 stands: PR-3b ships with GitHub API edits only and pushes stay on `github_push_branch` (reason `push-not-vended`). Moot after the CLO re-screen of 2026-12-05 admitted push discovery (AC-L7).
- Wireframes 01-05 approved; frame 06 (destructive warnings) owed before Phase A2.

## Dependencies & Risks

- [Updated 2026-12-09] PR-3b1 depends on PR-3a (merged) and #13798 (merged); nothing else. Its merge is gated by its own CLO diff re-screen (L-i).
- PR-3b2 depends on PR-3b1, the signed mirror+verify pair (operator go-ahead, after PR-3a0) and its CLO diff re-screen.
- PR-4's B-2 run depends on PR-3c; until it merges the B-1 seam refuses every chain.
- Risk: PR-3b size; resolved by the PR-3b1/PR-3b2 split (CTO F74, F74a).
- Risk (CTO F66 dissent): a later Cloudflare adapter must persist the session latch (a Durable Object can be evicted); adapter work, recorded so the table's row 16 is not read as proving it.
- Risk (CTO F68 dissent): workerd's `nodejs_compat` support for `node:zlib` and `node:crypto` `createHmac` is unverified; the closed allowlist keeps the core's runtime surface to those two modules so the question is narrow.
- Risk (CTO F71 dissent): Go's header-size limit inside iron-proxy is unverified; a header block above it fails closed without a reason (PR-3b2 CI row).
- Risk (CTO F74a dissent, mechanism corrected by F93): archive-kb archives every plan file added or modified on a branch, so PR-3b2's plan is committed on its own branch with a draft PR before PR-3b1 ships; a blocking quality-gate AC.
- Risk (F81): the `hash-key.ts` move touches live approval surfaces; every existing approval test must pass with only its import path changed, and a known-answer test pins the hash. No `vi.mock` of `@/server/approval/canonical` exists today (verified 2026-12-09); the one shell guard that anchors on the moved code is `test/approval-guard1-mutation.test.sh` (Files to Edit). A new export in a mocked module is `undefined` in stubbed consumers, so any later mock of `canonical.ts` must enumerate `computeActionHashWithKey`.
- Follow-up (F86): a server-side compare fallback for `fast_forward` behind a CLO re-screen (r9); file at PR-3b1 ship if still wanted.
- Follow-up (issue to file at PR-3b2): hash only the receive-pack ref-update section so pushes over 3 MiB work.
- Dependency (resolved): the CLO admitted push discovery as a read (AC-L7) and worded the r9 hook-custody addendum (section 15).

## References & Research

PR-3a plan (archived): `knowledge-base/project/plans/archive/20261207-201555-2026-12-04-feat-credential-broker-pr3-session-topology-plan.md`. Memo: `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (sections 7, 9, 13, 14). Rulings: #11637 comments of 2026-11-19 and 2026-11-29; CTO rulings F1-F65 in the archived `decision-challenges.md` and F66-F80 (2026-12-09) in this plan's spec directory (paths above). Cloudflare Sandbox API names (`ctx.container.interceptOutboundHttps`, `WorkerEntrypoint.fetch`) verified via Context7 `/websites/developers_cloudflare_sandbox` on 2026-12-09; grpc-js `grpc.max_receive_message_length` verified via Context7.

## Appendix: memo section 15 text (CLO, 2026-12-05)

PR-3b2 (not PR-3b1; CLO L-g) adds this as section 15 of `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, with frontmatter key `addendum_2026_12_05`.

> ## 15. Addendum, 2026-12-05: hook placement and key custody (r9)
>
> Ruled by CLO agent, 2026-12-05. This addendum fires on the merge of PR-3b2 of #11637, the PR that carries it. It describes production only from the first flag-on.
>
> 1. **Placement.** There is one hook per session. The dispatcher spawns it in the app container on the session's host, beside that session's router, injector and forwarder. No hook is shared between sessions. The injector reaches it only by mTLS over that session's unix socket. The hook server and client roots are minted per session, separate from the session CA, and destroyed with it (B-10).
> 2. **Custody.** The hook holds no service-role key, no `SENTRY_USERID_PEPPER`, no Flagsmith key, no Sentry DSN and no installation token. It holds only (a) the action-hash subkey that the dispatcher derives with `deriveApprovalHashKey` and passes over the socketpair, and (b) its per-session mTLS server key. It reaches the approval store only through create-vend, list-live and consume requests to the dispatcher. The dispatcher fills workspace, conversation and requester (B-7). Create-vend carries only the class, the host, the per-class B-5 fields and the body length in bytes. The dispatcher computes the action hash itself, and no hash or body crosses from the hook.
> 3. **r9 does not fire.** It fires if the hook gains any key beyond (a) and (b), serves more than one session, or the dispatcher accepts a request outside that closed set. R1 narrows: a compromised hook exposes one session's plaintext, not the service-role key, the pepper or other sessions.
> 4. **r3, re-screened.** The B-4 list gains `SOLEUR_EGRESS_CHAIN_DEAD` (`session`, `reason`) and `egress-chain-dead` (`session`, `last_ok_ms`, `pid_alive`, `stage`). The outcome is unchanged.
> 5. **Push discovery** (shapes in AC-L7) is a read for section 2 and r8.
> 6. **B-8 timing.** The store activity of AC-L10 is written in PR-3c. The rest of B-8 stays after B-2.
> 7. Section 5, section 6 and the triggers stand. A Superseded marker naming this section goes under each of: the section 2 hook row, R1, section 6 ground 1's "one process shared by the host's sessions", and Q-1's placement parenthesis. Q-1 is re-derived from section 2 and this section before it is referred.
>
> 8. **Closed set** (added 2026-12-09). The hook's socketpair requests are create-vend, list-live and consume, the flag and web-access re-reads, the watchdog probe, and the refusal mirror. The mirror carries only B-4 fields. "That closed set" in item 3 means these.
>
> 9. **One core, one interception point.** PR-3b1 of #11637, which merges before PR-3b2, splits the vend decision into a core with no transport types and an iron-proxy adapter, checked against a shared conformance table. PR-3b2 runs that core in the per-session hook. This addendum covers only that adapter on the session's host. Running the core behind any other interception point fires r9 and needs a new re-screen. Passing the conformance table is evidence for no gate in this memo.
>
> 10. **Token scope (B-6).** The injector's installation token is minted per session with `repositories` set to the session allowlist. The hook's repository check reads that allowlist from the same source. An empty or unresolved allowlist mints no token. With the flag off, the session token is unchanged (A-1).

[Updated 2026-12-09] Items 8-10 are the CLO's (ruling L-d, `decision-challenges.md`); the opening sentence, item 2's last sentence and item 9's first sentences follow CLO L-g and L-h after the split; the frontmatter value of `addendum_2026_12_05` gains "items 8-10 added 2026-12-09".
