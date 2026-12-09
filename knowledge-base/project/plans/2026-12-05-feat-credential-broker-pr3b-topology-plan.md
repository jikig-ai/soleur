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

## Overview

[Updated 2026-12-09] **This plan is scoped to one shippable dark PR, PR-3b1.** On 2026-12-09 the operator added a
constraint to PR-3b of the credential broker (#11637, epic #9842): a later interception point (Cloudflare Sandbox, a
possible later interception point, untested, owned by #9859 Arm D; ADR-325 option B) may replace iron-proxy, so the
vend policy must live once, in a core with no iron-proxy, gRPC or Cloudflare type, behind one adapter contract and
one shared conformance table. With that constraint PR-3b grew far past one PR (about 46-48 files and 3,200-3,500
lines), so the CTO split it (F74, re-ruled F74a; `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md`):

- **PR-3b1 (this plan, built by this branch):** the transport-neutral core (`intercept-contract.ts`, `intercept.ts`,
  `classify.ts`, `egress-policy.ts`, `fast-forward.ts`, `session-scope.ts`), the injected action-hash key (F76), the
  `session-restart-required` reason and its text, the iron-proxy adapter run **in-process only**
  (`server/egress-adapters/iron-proxy/`), the shared conformance table with its fake world and two harnesses, the
  blocking transport-boundary guard, the `approval-vend-unshown` Sentry rule (its emitters are already live), and the
  ADR-325 Decision 1 addendum carrying the "Does not carry to Cloudflare" list that the PR body quotes. Nothing is
  spawned, nothing in production calls the core, no token is minted, no flag is read in production. Ships dark;
  no public or legal wording changes (ADR-311 Decision 6).
- **PR-3b2 (next PR; not built by this plan):** the iron-proxy carrier: the bake and F49 build-time `cosign verify`,
  the per-session chain (CA, router, injector, hook process, watchdog, `chain-dead`), the hook `main.ts` and its
  esbuild bundle, the dispatcher's socketpair handler, the env/flag/arm changes, the scoped mint, the
  `credential-vend-refused` and `egress-chain-dead` rules and runbook beside their emitter, the CI measurement, the
  A-5 record, the ADR-325 placement and custody amendment, C4 and memo section 15. Specified below under
  "PR-3b2"; every phase, AC list and Files list of this plan covers PR-3b1 only. Moving the PR-3b2 and PR-3c sections
  to their own plan file is a blocking PR-3b1 ship-checklist item, done before archive-kb runs (F74a, the F35 precedent).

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
| Sentry rules and runbook "moved from PR-3a" | Neither `credential-vend-refused` nor `approval-vend-unshown` is in `issue-alerts.tf` or `alert-reference.json`; the runbook does not exist; the `approval-vend-unshown` op emitter exists (`server/approval/ops.ts`); the gate script is repo-root `scripts/sentry-alert-reference-gate.sh` | `approval-vend-unshown` in PR-3b1 (emitter live); `credential-vend-refused` and the runbook in PR-3b2 beside the hook emitter |
| "The real per-session token, scoped to the session allowlist" (item 6) | The session token is minted UNSCOPED: `cc-dispatcher.ts` "Issue A" block calls `generateInstallationToken(id, { minRemainingMs })` with no `repositories` or `permissions`; `git-auth.ts` also mints unscoped. `github-app.ts` `generateInstallationToken` already accepts `repositories` and `permissions` (both in its cache key). No "session repo allowlist" concept exists in code | New work: one core source for the allowlist (`session-scope.ts`, PR-3b1, AC-B20), feeding the classifier now and the broker mint in PR-3b2 (constraint 4, AC-L15). The flag-off token stays byte-equal (A-1) |
| Dispatcher calls the approval RPCs with its client | #13798 added `toApprovalRpcClient` (`server/approval/rpc-client.ts`); every non-test call site narrows through it (Guard 1, `rpc-client-single-narrowing.test.ts`) | PR-3b2: the dispatcher's socketpair handler wraps its client with `toApprovalRpcClient` before `createVendApprovalRequest`, `listLiveApprovals`, `consumeApproval` |
| The hook holds only the dispatcher-derived 32-byte action-hash subkey (CTO F13, AC-B11, AC-L3: no `SENTRY_USERID_PEPPER` in its env) | `decideVend` calls `computeActionHash(...)`, which calls `hmacActionText(text)`, which calls `deriveApprovalHashKey()` with its default `process.env.SENTRY_USERID_PEPPER`; no parameter carries a pre-derived key. In a hook process without the pepper every write would refuse `approval-unavailable` / `key-unavailable` | The derived key becomes an injected input of the core (CTO F76: `computeActionHashWithKey`, `VendDeps.actionHashKey()`); the dispatcher-side callers (`vend-create.ts`, `gate-flow.ts`, `view-model.ts`, `reattach.ts`) keep the env default, and a known-answer test pins the hook-path hash equal to the dispatcher-path hash |
| RPC names | `create_vend_approval_request` (mig 198), `list_live_approvals`, `consume_approval` (`service.ts`); no vend-specific consume RPC; mig 199 changes only `anonymise_approval_request`'s return | The three socketpair requests map 1:1 to these |
| Line citations | Moved: forwarder spawn `spawnEgressForwarder` in `cc-dispatcher.ts` (inside `if (webEgressEntitled && mode.runRepoLifecycle)`), teardown sites (close path, factory-throw path, `reResolveWarmWebEgress`); the "reaper" is now the startup orphan reaper; `decideVend` starts 2 lines later; `CanUseToolContext` carries `sandboxNetworkEgress?: { isLive }` | Code cites content anchors, never line numbers (`cq-cite-content-anchor-not-line-number`) |
| A-5 needs "the newest signed mirror+verify pair" | Exists: mirror run 47706845678 (2026-12-06, `mode=mirror-zot targets=2 signed=2`) and verify run 47725888587 (2026-12-07T00:58Z, 3 h later, `signed=2 unsigned_refused=0`), posted on #11637 | AC-B8/AC-L8 record these two ids. F49 (PR-3a0 review) adds a build-time `cosign verify` (AC-B22, PR-3b2) |
| F51 assigned the server-side `fast_forward` computation to PR-3b | The 2026-12-05 plan never mentions it; no module computes it; `canonical.ts` hashes whatever `fast_forward` the fields carry | PR-3b1 adds `fast-forward.ts` (CTO F77, AC-B21); an agent-supplied value is refused |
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

**[Updated 2026-12-09] Cut List.** (a) A Cloudflare Worker handler in PR-3b: cut, the constraint asks only that one *could* pass the table later; Arm D of #9859 owns the trial (ADR-325 Decision 2). (b) A second copy of the read/write policy per adapter: cut, the core classifier is the one copy (P19). (c) A new hash or canonical module: cut, `canonical.ts` already holds `canonicalizeVendAction`, `computeActionHash` and `VEND_REST_ENDPOINTS` (it gains only `computeActionHashWithKey`, F76). (f) A dependency-cruiser rule: cut, its gate is generated and non-blocking (F68); the blocking vitest scan replaces it. (g) The gRPC server, mTLS and `main.ts` in PR-3b1: cut to PR-3b2 (F74); PR-3b1 runs the adapter in-process. (d) A vend-specific consume RPC: cut, `consume_approval` is exactly-once already. (e) `push-not-vended`: cut (AC-L7 admitted discovery).

**[Updated 2026-12-09] Learnings applied to the adapter work.** `security-issues/2026-11-10-the-hook-judged-a-cleaned-path-and-my-brief-stated-a-source-fact-i-had-not-read.md` (the adapter maps raw wire fields, never through WHATWG URL; vendor limits are read from source, not inferred); `test-failures/2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md` and `security-issues/2026-07-01-depcruise-reachability-baseline-softens-per-rule-name-ignoring-type.md` (the core/transport boundary is a closed allowlist, enforced by a blocking vitest scan, F68); `best-practices/2026-07-07-drift-guard-extraction-must-mirror-production-checker-boundaries-and-all-emission-shapes.md` (the conformance table is an exact-equality contract, never a copied subset); `security-issues/2026-06-04-concierge-403-wrong-installation-and-owner-match-needs-entitlement-gate.md` and `integration-issues/2026-05-20-github-app-installation-grant-vs-manifest-three-plane-drift.md` (a scoped mint is the installation grant intersected with the request; read `repository_selection` and `permissions` back from the mint response); `2026-07-17-test-only-override-seam-leaves-prod-default-untested.md` (a conformance harness must not set a seam the production wiring leaves unset).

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

The operator's four constraints of 2026-12-09, as ruled (CTO F66-F80, CLO L-a..L-i):

1. **One core, no transport types (constraint 1; F66, F67).** `apps/web-platform/server/credential-broker/intercept.ts`
   exports `createInterceptor(deps: InterceptDeps, session: InterceptSession): Interceptor` with
   `decide(req: InterceptedRequest): Promise<BrokerVerdict>`. `InterceptSession = { binding: VendBinding;
   repositories: readonly string[] }`, both from the server's session registry (B-7), never from a request field.
   The adapter turns a hook call into an `InterceptedRequest`, the core turns it into (`VendBinding`, `VendRequest`)
   and calls `decideVend` for writes, and the adapter turns the `BrokerVerdict` back into allow / inject / deny /
   pending on its own wire. The decision order is fixed (F70):
   1. **Passthrough** when none of the CONNECT target, SNI and Host is an inject host (`inject-hosts.ts`): no flag
      read, no credential, no RPC. The broker does not govern non-inject egress (ADR-278's gateway does).
   2. **Host binding (AC-B15):** if any of the three names an inject host, all three must be present, equal and an
      inject host, and there is exactly one `Host` header; else deny `invalid-action` / `host-mismatch`.
   3. **Structural refusals, zero RPCs:** body over `VEND_BODY_CAP_BYTES` or `bodyComplete = false` (`body-too-large`);
      any of `X-HTTP-Method-Override`, `X-HTTP-Method`, `X-Method-Override` (any case) or any `_method` spelling in the
      query, bracketed, encoded or partial (AC-A8); a content encoding other than identity on a REST write or
      discovery, or a gzip git-push body that decodes past the cap.
   4. **Gate:** flag (`deps.readFlag`), web access (`deps.readWebAccess`), the session latch (AC-L5: once the core
      observes flag-off or web-off it refuses every later request of the session with `session-restart-required`,
      even if the flag comes back), binding validity.
   5. **Classification** (`classify.ts` over `egress-policy.ts`): GraphQL (query or mutation) is `graphql-refused`
      (B-6, F73); a read on the session allowlist is `inject` with `class: "read"` and no approval row; the AC-L7
      discovery shapes are `inject` with `class: "push-discovery"`; a REST write must carry exactly one
      `Content-Type: application/json` (AC-B14); a write goes to `decideVend` unchanged ("the only allow is a consumed
      approval"); `no-approval` becomes `deps.createVend({kind, host, fields, bodyBytes})` and `pending` (F78: no
      hash crosses; the dispatcher hashes); an existing pending row is `pending` with no new row; anything else is
      deny with a `VEND_REASONS` reason.
   No verdict carries a token, header values to inject or a modified body (F67). `inject` carries
   `stripHeaders` (`idempotency-key`, criterion 2). The core renders every refusal `reply`: `text/plain` for git on
   `github.com`, a JSON `{message, reason, approval_id?}` for `gh` on `api.github.com` (core half of AC-B10).
2. **The adapter contract, defined once (constraint 2; F67).** Types live in
   `server/credential-broker/intercept-contract.ts` (type-only imports), re-exported by `intercept.ts`:

   ```ts
   // apps/web-platform/server/credential-broker/intercept-contract.ts (sketch; F67)
   export interface InterceptedRequest {
     method: string;                                   // as sent, case-sensitive
     connectTarget: string | null;                     // "host:port" of the tunnel, when the carrier has one
     sni: string | null;                               // TLS SNI the carrier terminated, when it has one
     requestTarget: string;                            // raw origin-form path?query; never parsed by WHATWG URL
     headers: ReadonlyArray<readonly [string, string]>; // names as sent, order and duplicates kept, Host included
     body: Uint8Array;                                 // as forwarded
     bodyComplete: boolean;                            // the carrier saw the whole body
   }
   export type BrokerReply = { status: number; contentType: "text/plain" | "application/json"; body: string };
   export type BrokerVerdict =
     | { outcome: "passthrough" }
     | { outcome: "inject"; class: "read" | "push-discovery" | "git-push" | "rest"; approvalId: string | null; stripHeaders: readonly string[] }
     | { outcome: "deny"; reason: VendReason; subreason?: string; reply: BrokerReply }
     | { outcome: "pending"; reason: "no-approval" | "pending"; approvalId: string; notify: boolean; reply: BrokerReply };
   export interface InterceptDeps extends VendDeps {   // readFlag, listLive, consume, audit, randomId, actionHashKey (F76)
     readWebAccess(): Promise<boolean>;                // uncached re-resolve (CTO F4, F10)
     createVend(p: { kind: string; host: string; fields: unknown; bodyBytes?: number }): Promise<VendCreateOutcome>;
     compareCommits(p: { repo: string; base: string; head: string }): Promise<"yes" | "no" | "unknown">;
   }
   export interface Interceptor { decide(req: InterceptedRequest): Promise<BrokerVerdict> }
   ```

   An adapter is any module that maps its carrier's request to `InterceptedRequest`, calls
   `createInterceptor(...).decide`, and maps the `BrokerVerdict` back. It must set `bodyComplete` honestly, must
   attach the session's credential only on `inject` and only to an inject host, and must remove `stripHeaders`.
   The shared conformance table (item 4) is the contract's executable half.
3. **The iron-proxy adapter (constraint 1, 3; F67, F71).** `apps/web-platform/server/egress-adapters/iron-proxy/`:
   `types.ts` (TS mirrors of the vendored `transform.proto` messages; no `@grpc/*` import, F80), `translate.ts` (port
   of the spike's `fromTransformRequest`: raw split, `context.tunnel.target` to `connectTarget`, `context.sni` to `sni`,
   header map to duplicate-preserving pairs, `bodyComplete = body.length <= VEND_BODY_CAP_BYTES` because iron-proxy
   will cut at `VEND_BODY_CAP_BYTES + 1`), `route.ts` (CONNECT host to injector or forwarder from `inject-hosts.ts`),
   `handler.ts` (decoded `TransformRequestRequest` to `TransformRequestResponse`: `inject` and `passthrough` to
   CONTINUE with `modified_request` only when a strip applies; `deny` and `pending` to REJECT with the core's `reply`;
   plus the CONNECT router-credential check, R26/R36). In PR-3b1 it runs only inside tests; the gRPC server, mTLS and
   the socketpair client are PR-3b2's `main.ts`.
4. **The shared conformance table (constraint 2; F69).** `apps/web-platform/test/credential-broker/conformance/`:
   `cases.ts` (the table, expectations declared once), `world.ts` (one in-memory approval store with real
   exactly-once consume, list-live, create with `created`/`notify` dedupe, flag, web access, compare), `harness-core.ts`
   (calls the interceptor directly, with a fake secrets stage and a fake upstream), `harness-iron-proxy.ts` (runs
   `route()`, then `translate`, then `handler` in-process on decoded `TransformRequestRequest` objects, then the same
   fake secrets stage and upstream), `run.test.ts` (runs every row through every registered harness). Each harness
   reports `{outcome, reason, subreason, credentialAttached, upstreamCalled, rowsCreated, rowsConsumed,
   rpc:{flag,web,list,consume,create,compare}, reply, stripped}`; `credentialAttached` is observed at the fake upstream
   (the fake secrets stage swaps the placeholder for a decoy only after CONTINUE on an inject host), never read from
   the verdict. The rows (23; ids stable):

   | # | Row | Expected |
   |---|---|---|
   | 1 | Allowlisted read (`GET api.github.com/repos/{allowed}/...`) | inject `read`, credential attached, 0 rows created, 0 list/consume/create |
   | 2 | Write with no row (`POST /repos/{allowed}/pulls`) | pending `no-approval`, no credential, 1 row created, 0 consumed |
   | 3 | Write with an approved row | inject `rest`, credential attached, exactly 1 consumed |
   | 4 | Flag off, inject-host read | deny `flag-off`, no credential, 0 list/consume/create |
   | 5 | GraphQL (`POST api.github.com/graphql`, a mutation) | deny `graphql-refused`, no credential, 0 list |
   | 6 | Non-inject host (`example.com`) | passthrough, no credential, 0 flag reads |
   | 7 | Body of cap + 1 byte (or `bodyComplete = false`) | deny `body-too-large` with a reply, 0 RPCs of any kind |
   | 8 | Discovery `GET /{o}/{r}.git/info/refs?service=git-receive-pack` | inject `push-discovery`, 0 rows |
   | 9 | Receive-pack POST with body `0000`; then `0000` plus one byte | inject `push-discovery`; then pending (a write) |
   | 10 | Read of a repository outside the allowlist | deny `not-allowlisted` / `outside-allowlist`, 0 list/consume/create |
   | 11 | Each override header; a `_method` query (bracketed, encoded, partial) | deny `invalid-action` / `method-override`, 0 list |
   | 12 | Host vs SNI vs CONNECT mismatch; a duplicate `Host` | deny `invalid-action` / `host-mismatch` |
   | 13 | Replay of a consumed row (F21) | pending with a new row, consumed count unchanged |
   | 14 | A pending row already exists | pending (reason `pending`), no credential, 0 new rows |
   | 15 | Flag off on a non-inject host | passthrough, 0 flag reads |
   | 16 | Latch: flag on, off, on; and web access off then on | `session-restart-required` after the first off, on every later request |
   | 17 | GraphQL query (not a mutation) | deny `graphql-refused` |
   | 18 | REST write with no `Content-Type`, two, or a non-JSON type (AC-B14) | deny before any list call |
   | 19 | Body of exactly the cap | not refused for size |
   | 20 | gzip git-push body decoding past the cap | deny `body-too-large` |
   | 21 | Invalid binding | deny `binding-invalid` |
   | 22 | An agent-supplied `fast_forward` | ignored; the server-side value is hashed (F77) |
   | 23 | Every inject | `stripped` contains `idempotency-key` |

   Rows 1-7 are the operator's seven cases. The runner fails unless each harness's executed ids equal the table's
   ids (Guard 9). A later adapter registers a harness file and runs the same table; the core and the table do not
   change for it.
5. **Shared policy (constraint 4; F72, F73, F76, F77).** `classify.ts` and `egress-policy.ts` are the one copy of the
   read/write policy (the REST write rules are generated from `VEND_REST_ENDPOINTS` in `server/approval/canonical.ts`,
   not copied; AC-B17 stays as a pin). Action hashing stays in `canonical.ts`: it gains
   `computeActionHashWithKey(input, key: Buffer)` (32 bytes), `computeActionHash` delegates to it with
   `deriveApprovalHashKey()`, and `VendDeps` gains a required `actionHashKey(): Buffer` read inside `decideVend`'s try
   block (a failure is `approval-unavailable` / `key-unavailable`). `session-scope.ts`'s
   `sessionRepoScope(parseConnectedRepo(repoUrl))` returns `{repositories, tokenRepositoryNames, permissions:
   BROKER_TOKEN_PERMISSIONS}` (`contents:write`, `pull_requests:write`, `issues:write`, `metadata:read`, the App
   manifest's exact set, F72a), and is the one source the classifier's allowlist reads now and the PR-3b2 scoped mint
   reads later (AC-B20, CLO L-i). `fast-forward.ts` computes `fast_forward` server-side from the pack's commit parents,
   falls back to `deps.compareCommits`, answers `unknown` on any error, and caches per (repo, old, new) for the
   interceptor's lifetime (F77).
6. **Reasons and audit values (F79).** `session-restart-required` joins `VEND_REASONS` with agent text from the copy
   deck (`knowledge-base/product/design/approvals/credential-vend-copy-deck.md`); `chain-dead` waits for its emitter
   in PR-3b2 (F34). The "push-not-vended" mention leaves the `VEND_REASONS` comment. `CLASSES` gains
   `push-discovery`; `SUBREASONS` gains `host-mismatch`, `method-override`, `content-type`, `encoding`,
   `outside-allowlist`; the cross-consumer grep covers `sentry-scrub.ts` through `safeVendFields`
   (`hr-type-widening-cross-consumer-grep`).
7. **Guards (F68).** `test/credential-broker/transport-boundary.test.ts` (blocking vitest; Guard 8, AC-L13 core half);
   `dark-boundary.test.ts` gains exactly one SANCTIONED entry (`server/egress-adapters/iron-proxy/handler.ts` ->
   `@/server/credential-broker/intercept`); the AC-B12 census reads the new modules.
8. **AC-B16** (PR-3a review, CTO F64): with `credential-broker` off, vend cards are not re-sent on attach and approve is
   refused on every surface (card, landing page, decide route); deny and revoke stay available.
9. **Sentry rule `approval-vend-unshown`** (its op emitter is live in `server/approval/ops.ts`; counted per row,
   fingerprint includes the approval id) in `apps/web-platform/infra/sentry/issue-alerts.tf` and `alert-reference.json`,
   passing `scripts/sentry-alert-reference-gate.sh`. `credential-vend-refused` stays in PR-3b2 beside its emitter.
10. **ADR-325 Decision 1 addendum** (constraint 3): the adapter contract, the conformance table, and the
    "Does not carry to Cloudflare" list below, worded per CLO AC-L14. The PR body quotes the list under the heading
    "Does not carry to Cloudflare".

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

Specified here per F74a; moved to its own plan file (`branch: feat-credential-broker-pr3b2-11637`) by PR-3b1's ship
step. Items as written 2026-12-05, with these 2026-12-09 amendments: item 8's classifier, push-discovery, GraphQL
refusal and body cap moved to PR-3b1 (F73, F79c), and the hook runs PR-3b1's interceptor with socketpair-backed
deps; proposals go through `createVendApprovalRequest` on the dispatcher side with only `{kind, host, fields,
bodyBytes}` from the hook (F78); the hook receives the derived action-hash subkey for `VendDeps.actionHashKey()`
(F76); item 6's token is the scoped mint `generateInstallationToken(id, { repositories:
sessionRepoScope(...).tokenRepositoryNames, permissions: BROKER_TOKEN_PERMISSIONS })`, a second dispatcher mint
at the chain spawn site, failing closed with no unscoped fallback (F72, AC-L15), while the flag-off mint stays
byte-equal (A-1); iron-proxy `max_request_body_bytes` is generated as `VEND_BODY_CAP_BYTES + 1` and the grpc-js
receive limit is set explicitly with a test (F71); the hook bundle carries no devDependency at runtime and is booted
in the runner image by a test (F80); the build-time `cosign verify` of the pinned digest with the shared identity
constant (F49, AC-B22); the hook-bundle half of AC-L13; memo section 15 with items 8-10 and the CLO's L-g and L-h
wording (appendix).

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

### PR-3c — B-1 and B-11 stores (after PR-3b2, before PR-4; CTO F30; not built by this plan)

A separate PR merged before PR-4 starts B-2. It lands the stores the PR-3b seam checks:

1. **B-1 lists:** the per-org list and the server-side Jikigai personnel list the session-start check reads; with them present the seam passes for listed sessions and still refuses when a list is absent or unreadable (P14).
2. **B-11 notice record store.**
3. **Data decisions for both** (P15): a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR) and a DSAR allowlist decision for each; the CLO names them in the B-8 register amendment (memo s7 B-8).

## Files to Create (PR-3b1) [Updated 2026-12-09]

All paths under `apps/web-platform/` unless noted.

- `server/credential-broker/intercept-contract.ts` — the adapter contract types (F67).
- `server/credential-broker/intercept.ts` — `createInterceptor`, the F70 order, gate, latch, reply rendering (F66).
- `server/credential-broker/classify.ts` — raw-request classification (F73; AC-A8, AC-B14, AC-B15, AC-L7).
- `server/credential-broker/egress-policy.ts` — the policy const; REST write rules generated from `VEND_REST_ENDPOINTS` (F73, AC-B17).
- `server/credential-broker/fast-forward.ts` — server-side `fast_forward` (F77, AC-B21).
- `server/credential-broker/session-scope.ts` — `sessionRepoScope`, `BROKER_TOKEN_PERMISSIONS` (F72, AC-B20).
- `server/egress-adapters/iron-proxy/types.ts` — TS mirrors of `transform.proto` (no `@grpc/*` import, F80).
- `server/egress-adapters/iron-proxy/translate.ts` — `TransformRequestRequest` to `InterceptedRequest`.
- `server/egress-adapters/iron-proxy/route.ts` — CONNECT host to injector or forwarder from `inject-hosts.ts`.
- `server/egress-adapters/iron-proxy/handler.ts` — `BrokerVerdict` to `TransformRequestResponse`; router-credential check.
- `test/credential-broker/conformance/cases.ts`, `world.ts`, `harness-core.ts`, `harness-iron-proxy.ts`, `run.test.ts` (F69, AC-B18, Guard 9).
- `test/credential-broker/transport-boundary.test.ts` (F68, AC-B19, AC-L13a, Guard 8; reuses `test/approval/source-scan.ts`'s `stripComments`).
- `test/credential-broker/{intercept,classify,egress-policy,fast-forward,session-scope}.test.ts` and `test/egress-adapters/iron-proxy/{translate,route,handler}.test.ts` (unit edges not in the table).

## Files to Edit (PR-3b1) [Updated 2026-12-09]

- `server/approval/canonical.ts` — `computeActionHashWithKey`; `computeActionHash` delegates (F76).
- `server/credential-broker/vend-decision.ts` — `VendDeps.actionHashKey()`, read inside the try block (F76).
- `server/credential-broker/vend-audit-keys.ts` — `session-restart-required` in `VEND_REASONS`; `CLASSES` + `push-discovery`; `SUBREASONS` + `host-mismatch`, `method-override`, `content-type`, `encoding`, `outside-allowlist`; the stale "push-not-vended" comment (F79). Cross-consumer grep: `vend-audit.ts`, `server/sentry-scrub.ts` (`safeVendFields`), `test/credential-broker/vend-sentry-scrub.test.ts`, `vend-audit.test.ts`.
- `server/credential-broker/vend-agent-text.ts` — `session-restart-required` text from the copy deck.
- The `decideVend` dependency builder(s) found by `rg -n "decideVend\(" apps/web-platform` at work time — pass `actionHashKey: () => deriveApprovalHashKey()`.
- AC-B16 surfaces: `server/approval/decide.ts`, `server/approval/reattach.ts`, `app/api/approvals/[id]/decide/route.ts`, `components/chat/approval-request-card.tsx`, `components/approvals/approval-landing.tsx` (exact edit set confirmed by the AC-B16 failing tests first).
- `test/credential-broker/dark-boundary.test.ts` — one SANCTIONED entry.
- `test/credential-broker/inject-hosts-consistency.test.ts` — census reads the new modules (AC-B12a).
- `test/credential-broker/vend-decision.test.ts`, `test/approval/canonical.test.ts`, `test/approval/canonical-vend.test.ts` — the key-seam cases.
- `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json` — `approval-vend-unshown` (AC-A10a).
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md` (repo root path) — Decision 1 addendum.

PR-3b1 does not edit `cc-dispatcher.ts`, `github-app.ts`, `Dockerfile`, `server/sandbox*`, workflows, C4 or the DPIA memo.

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
  icpt -- "InterceptDeps: flag, web, listLive, consume, createVend, compareCommits, actionHashKey" --> deps[(deps: fakes in 3b1 tests; socketpair to dispatcher in PR-3b2)]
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

- **P0 (done before work):** CLO plan re-screen 2026-12-05 and amendment re-screen 2026-12-09 (L-a..L-i).
- **P1 — key seam and reasons:** `computeActionHashWithKey` and `VendDeps.actionHashKey()` (F76; the existing
  `vend-decision.test.ts` and canonical tests keep passing with the delegated key); `session-restart-required` in
  `VEND_REASONS`, `vend-agent-text.ts`, the reason map; the `CLASSES`/`SUBREASONS` widening with the cross-consumer
  grep; the stale "push-not-vended" comment removed (F79).
- **P2 — contract and policy leaves:** `intercept-contract.ts`, `egress-policy.ts` (REST rules generated from
  `VEND_REST_ENDPOINTS`), `classify.ts`, `fast-forward.ts`, `session-scope.ts`, each with unit tests.
- **P3 — interceptor:** `intercept.ts` (order F70, gate, latch, reply rendering, createVend/pending, F77 cache).
- **P4 — conformance table and core harness:** `cases.ts`, `world.ts`, `harness-core.ts`, `run.test.ts` with the
  completeness guard (Guard 9). All 23 rows green on the core.
- **P5 — iron-proxy adapter:** `types.ts`, `translate.ts`, `route.ts`, `handler.ts`, `harness-iron-proxy.ts`; the
  same 23 rows green through the adapter; adapter unit tests for the translation edge cases (duplicate headers,
  CONNECT target vs SNI, body cut at cap + 1).
- **P6 — guards:** `transport-boundary.test.ts` (Guard 8); the one SANCTIONED entry in `dark-boundary.test.ts`;
  the AC-B12 census.
- **P7 — AC-B16:** flag-off approve refusal on card, landing page and decide route; flag-off attach does not re-send
  vend cards.
- **P8 — Sentry rule and ADR:** `approval-vend-unshown` in `issue-alerts.tf` and `alert-reference.json`; the ADR-325
  Decision 1 addendum with the does-not-carry list.
- **Ship:** move the PR-3b2 and PR-3c sections to
  `knowledge-base/project/plans/<date>-feat-credential-broker-pr3b2-chain-plan.md` (`branch:
  feat-credential-broker-pr3b2-11637`) and carry the PR-3b2 ACs with them, before archive-kb runs (F74a; blocking).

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

- **[Updated 2026-12-09] PR-3b1's own exposure:** nothing in production calls the core, so PR-3b1 cannot attach a credential or raise a card for a user; its user-facing changes are AC-B16 (approve refused on every surface while the flag is off, deny and revoke stay) and the `approval-vend-unshown` alert. What PR-3b1 fixes for later is the policy itself: a wrong row in the classifier, the latch or the order (F70) becomes PR-3b2's production behaviour unchanged, which is why the conformance table and the PR-3b1 CLO diff re-screen (L-i) gate its merge.

CPO sign-off is required before `soleur:work` begins; `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

[Updated 2026-12-09] **PR-3b1** (this PR). The core has no production caller; its error paths return `deny`
verdicts with a `VEND_REASONS` reason and call `deps.audit`, which PR-3b2 wires to `reportVendRefusal`. The one
production signal PR-3b1 adds is the alert on an emitter that is already live.

```yaml
liveness_signal:
  what: Sentry issue alert approval-vend-unshown on PR-3a's op approval-vend-unshown (server/approval/ops.ts, reported via reportSilentFallback)
  cadence: per refused approve of a vend row without the shown hash; counted per row (fingerprint includes the approval id)
  alert_target: Sentry issue alert to the operator email route used by approval-key-unavailable
  configured_in: apps/web-platform/infra/sentry/issue-alerts.tf and apps/web-platform/infra/sentry/alert-reference.json (PR-3b1)
error_reporting:
  destination: Sentry web-platform project (SENTRY_DSN) for the live approve path; the interceptor reports only through deps.audit, a fake in PR-3b1 tests and reportVendRefusal from PR-3b2
  fail_loud: every interceptor failure (dep timeout, key read failure, malformed request, classifier exception) is a deny verdict with a reason; the conformance table asserts no row returns passthrough or inject on a dep failure
failure_modes:
  - mode: vend approve attempted without the shown hash (old client, generic card, direct RPC)
    detection: PR-3a's RPC refusal mapped to op approval-vend-unshown
    alert_route: Sentry issue alert approval-vend-unshown (PR-3b1)
  - mode: the core and an adapter disagree on a policy row
    detection: test/credential-broker/conformance/run.test.ts (every row through every harness; Guard 9)
    alert_route: CI failure (blocking)
  - mode: a transport type or a secret-reading module enters the core's import closure
    detection: test/credential-broker/transport-boundary.test.ts (Guard 8)
    alert_route: CI failure (blocking)
  - mode: action-hash key unavailable inside decideVend
    detection: decideVend returns approval-unavailable / key-unavailable through deps.audit (unit test in PR-3b1; mirrored to Sentry by credential-vend-refused in PR-3b2)
    alert_route: CI in PR-3b1; Sentry issue alert credential-vend-refused from PR-3b2
logs:
  where: no new log line in PR-3b1 (the core logs nothing; audit goes through deps.audit with the B-4 allowlist)
  retention: n/a in PR-3b1; approval_request rows per ADR-309 (unchanged)
discoverability_test:
  command: jq -r 'has("approval-vend-unshown")' apps/web-platform/infra/sentry/alert-reference.json
  expected_output: "true"
```

**PR-3b2** (next PR; specified 2026-12-05):

```yaml
liveness_signal:
  what: Sentry issue alert credential-vend-refused on the warning event "credential-vend refused" (reason/subreason tags), plus SOLEUR_EGRESS_VEND / SOLEUR_EGRESS_VEND_REFUSED / SOLEUR_EGRESS_ROUTE markers shipped by Vector to Better Stack
  cadence: per refusal (debounced 10 min per key in reportVendRefusal); per vend and per routed CONNECT for markers. Marker levels: SOLEUR_EGRESS_VEND info, journald only; SOLEUR_EGRESS_VEND_REFUSED and SOLEUR_EGRESS_CHAIN_DEAD warn, shipped (vector.toml app_container_warn_filter keeps level >= 40 only); SOLEUR_EGRESS_ROUTE info, journald only, consistent with B-3
  alert_target: Sentry issue alert to the operator email route used by approval-key-unavailable
  configured_in: apps/web-platform/infra/sentry/issue-alerts.tf and apps/web-platform/infra/sentry/alert-reference.json (credential-vend-refused created in PR-3b2 beside its emitter, CTO F23; approval-vend-unshown in PR-3b1); markers in the PR-3b hook and router modules
error_reporting:
  destination: Sentry web-platform project (SENTRY_DSN); hook-process refusals mirror through the dispatcher socketpair so the hook holds no Flagsmith key
  fail_loud: the watchdog kill emits SOLEUR_EGRESS_CHAIN_DEAD with session and reason; the B-1 seam refusal mirrors to Sentry
failure_modes:
  - mode: vend approve attempted without the shown hash (old client, generic card, direct RPC)
    detection: PR-3a's RPC refusal mapped to op approval-vend-unshown, reported via reportSilentFallback
    alert_route: Sentry issue alert approval-vend-unshown (created in PR-3b1, counted per row)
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

[Updated 2026-12-09] **PR-3b1:** `apps/web-platform/infra/sentry/issue-alerts.tf` (existing root, auto-applied by `apply-sentry-infra.yml`) gains one issue alert, `approval-vend-unshown` (fingerprint includes the approval id), with its `alert-reference.json` entry; no other infrastructure. **PR-3b2:** issue alerts `credential-vend-refused` (three arms, per-reason fingerprint) and `egress-chain-dead`, beside their emitters (CTO F23). No new provider, no new variable. The binary is baked into the existing app image; no host change.

### Apply path

Sentry: the existing push-to-main apply on PR-3b1's merge (one rule) and on PR-3b2's (two rules). Image (PR-3b2 only): the existing `ci-deploy.sh` pull-from-zot path with cosign verify (`IMAGE_VERIFY_MODE` default `enforce`); no host change.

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
Which PR builds each guard: Guard 8 and Guard 9 are new and PR-3b1's; Guard 6 row 5 (the census of new consumers)
and Guard 7 rows 1, 4, 5 and 6 bind PR-3b1 at the core level; Guard 3, Guard 5, Guard 6 rows 1-4 and Guard 7 rows
2-3 are PR-3b2's.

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

### Guard 8 — transport boundary (constraint 1; CTO F68, CLO L-f) [Updated 2026-12-09]

**Property.** No module reachable by import from `server/credential-broker/intercept.ts` names an iron-proxy, gRPC
or Cloudflare type or package, reads `process.env`, or reaches a module that holds a Sentry, Flagsmith or Supabase
client; nothing outside `server/egress-adapters/**` imports an adapter.

**Assembly.** The transitive import closure of `intercept.ts` (static and type-only specifiers, re-exports and
dynamic `import()` with a literal argument, resolved through the `@/` alias, comments stripped), every file under
`server/credential-broker/**` and `server/approval/**`, and every importer of `server/egress-adapters/**` across
`apps/web-platform/{server,app,lib,components,test}` — not one directory, not one import form. The closed allowlist is
in-repo modules plus `node:crypto`, `node:zlib` and `zod/v4`; `vend-audit.ts`, `flag.ts` and the client-bearing
`service.ts` paths are named as denied.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `import type { TransformRequest } from "@/server/egress-adapters/iron-proxy/types"` in `classify.ts` | RED (deny scan; a type-only edge counts) |
| 2 | `intercept.ts` imports `./vend-audit` (Sentry, logger) or `./flag` (Flagsmith) | RED (closure allowlist) |
| 3 | `fast-forward.ts` adds `import { request } from "node:https"` | RED (bare specifier not in the closed allowlist) |
| 4 | A core leaf reads `process.env.SENTRY_USERID_PEPPER` | RED |
| 5 | `server/cc-dispatcher.ts` imports `@/server/egress-adapters/iron-proxy/handler` | RED (adapter isolation) |
| 6 | The scan resolves zero files in the closure | RED (floor: the closure contains at least `intercept.ts`, `classify.ts`, `egress-policy.ts`, `vend-decision.ts`, `canonical.ts`) |

**Harness rows.** Must-PASS: `handler.ts` importing `@/server/credential-broker/intercept` (the one SANCTIONED edge);
a comment that mentions `@grpc/grpc-js`.

**Anchor.** The allowlist is a literal in the test; widening it is a reviewed edit of the test file, and CLO L-f
binds the three names.

### Guard 9 — conformance completeness (constraint 2; CTO F69) [Updated 2026-12-09]

**Property.** Every row of the shared conformance table runs through every registered harness, and every harness
reports the same normalized observation the table expects.

**Assembly.** `cases.ts` (the table and its pinned count), every `harness-*.ts` under
`test/credential-broker/conformance/`, the runner `run.test.ts`, and the fake world's store (one instance per row).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The iron-proxy harness skips row 7 (filter, `.skip`, `.only` or `.todo`) | RED (executed ids != table ids; skip markers refused) |
| 2 | Delete a row from `cases.ts` without changing the pinned count | RED |
| 3 | A new `harness-*.ts` file that the runner does not register | RED (the runner globs the directory and compares) |
| 4 | The iron-proxy handler attaches the credential on `deny` (fake secrets stage swaps anyway) | RED (`credentialAttached` observed at the fake upstream) |
| 5 | The fake store's consume is not exactly-once | RED (row 3's second request and row 13) |

**Harness rows.** Must-PASS: a harness that adds adapter-only assertions after the shared observation.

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
| 9 | "Per-session installation tokens are scoped to the session's repo allowlist; canonical hashing stays in server/approval/canonical.ts" | item 5 (`session-scope.ts`, F76); AC-B20; PR-3b2 AC-L15 | mapped |
| 10 | "ships dark with no change to public or legal wording (ADR-311 D6)" | Overview; AC-B18 (no production caller) | mapped |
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
| PR-3b1 AC-B16 and `approval-vend-unshown` | inferred: PR-3a review F64, CTO F23 (emitter already live) | inferred (justified) |

### Split Assessment

[Updated 2026-12-09]

- Before the split, PR-3b as amended: about 46-48 files and 3,200-3,500 changed lines across the dispatcher, env,
  arm, `server/credential-broker`, the new adapter, `Dockerfile`, `test/infra`, `infra/sentry` and workflows.
  Thresholds exceeded.
- Ruling: split (CTO F74, re-ruled F74a). **PR-3b1 (this plan):** subsystems `server/credential-broker`,
  `server/approval/canonical.ts`, `server/egress-adapters/iron-proxy` (new), `test/credential-broker`, the approval
  surfaces for AC-B16, `infra/sentry`, ADR-325. About 30 files (Files to Create / Files to Edit), about
  1,900-2,300 changed lines, most of it tests. One self-contained dark unit: no spawn, no production caller, no token.
- **PR-3b2:** the iron-proxy carrier (8-10 production files plus Dockerfile, workflows, C4, memo s15).
- **PR-3c:** the B-1/B-11 stores (CTO F30).

## Open Code-Review Overlap

[Updated 2026-12-09] Four open `code-review` issues name files this plan edits:

- #3242 (tool_use WS event lacks raw name field; `cc-dispatcher.ts`): acknowledge — a different concern on a file only PR-3b2 edits.
- #3243 (decompose `cc-dispatcher.ts`): acknowledge — PR-3b1 does not edit `cc-dispatcher.ts`; PR-3b2 puts the chain lifecycle and the hook socketpair handler in their own modules and adds only call sites to the dispatcher, which moves in #3243's direction without taking it on.
- #2246 (KB polish; names `github-app.ts`): acknowledge — PR-3b1 does not edit it; PR-3b2 only calls `generateInstallationToken` with `repositories` and `permissions`.
- #11825 (harden `extractTfMonitorNames()`; names `issue-alerts.tf`): acknowledge — PR-3b1 and PR-3b2 add issue alerts, not cron monitors, so the monitor-name parse is not exercised.

## Operator Holds

- [Updated 2026-12-09] Hold: Operator-authorizes: merging PR-3b1. The merge creates one Sentry issue alert, `approval-vend-unshown` (`apply-sentry-infra.yml`), and ships the core and the adapter with no production caller; nothing spawns and no token is minted.
- Hold: Operator-authorizes: merging PR-3b2. The merge creates the `credential-vend-refused` and `egress-chain-dead` rules and ships the baked binary in the app image; the topology stays dark (flag off) and the B-1 seam refuses every chain until PR-3c.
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
F74a; CLO L-i) this PR, PR-3b1, carries only the ACs under "PR-3b1". The ACs under "PR-3b2" are specified now and move
with the PR-3b2 section at PR-3b1's ship step; PR-3b1 does not check them.

### PR-3b1 — Functional (this PR)

- [ ] AC-A8 The raw-request classifier refuses the three override headers (any case) and every bracketed, encoded or partial `_method` spelling; a must-pass query row passes. (PR-3b1: in `classify.ts`, conformance row 11.)
- [ ] AC-A10a Sentry rule `approval-vend-unshown` is in `issue-alerts.tf` and `alert-reference.json`, counted per row (fingerprint includes the approval id), and `scripts/sentry-alert-reference-gate.sh` passes. (The `credential-vend-refused` half is AC-A10b, PR-3b2.)
- [ ] AC-B10a The core renders every refusal and pending `reply`: git on `github.com` gets `text/plain` with the reason text, `gh` on `api.github.com` gets JSON `{message, reason, approval_id?}`; `session-restart-required` is in `VEND_REASONS` with agent text from the copy deck. (Router, hook-timeout and `chain-dead` texts are AC-B10b, PR-3b2.)
- [ ] AC-B12a Guard 6 census: an inject-host literal in `server/` (the new core modules and `server/egress-adapters/**` included) or the spike port not sourced from `inject-hosts.ts` lands in a red "unclassified" bucket.
- [ ] AC-B14 A REST write vends only with exactly one `Content-Type` of `application/json` and no method-override header (`X-HTTP-Method-Override`, `X-HTTP-Method`, `X-Method-Override`); anything else is refused before the approval read. The content type is not hashed, so this check is the control (PR-3a review, CTO F53).
- [ ] AC-B15 A credentialed request never follows a redirect, and the hashed host equals the CONNECT target, the SNI and the single `Host` header; a mismatch or a second `Host` is refused (PR-3a review, CTO F63). (PR-3b1: the host-binding half in the core, conformance row 12; the no-redirect half is the carrier's and is re-asserted in PR-3b2.)
- [ ] AC-B16 With `credential-broker` off, vend cards are not re-sent on attach and approve is refused on every surface (card, landing page, decide route); deny and revoke stay available (PR-3a review, CTO F64).
- [ ] AC-B17 The policy's REST write rules equal PR-3a's `VEND_REST_ENDPOINTS` (`server/approval/canonical.ts`): a test reads both and fails on any difference (PR-3a review, CTO F52). (PR-3b1: the rules are generated from `VEND_REST_ENDPOINTS`; the test stays as a pin.)
- [ ] AC-B18 One adapter contract and one conformance table (constraint 2): `intercept-contract.ts` defines `InterceptedRequest`, `BrokerVerdict`, `InterceptDeps` and `Interceptor`; `test/credential-broker/conformance/cases.ts` holds the 23 rows (the operator's seven are rows 1-7) with each expected observation declared once; `run.test.ts` runs every row through `harness-core.ts` and `harness-iron-proxy.ts` and both are green; the runner fails if a harness's executed ids differ from the table's (Guard 9). A new adapter needs a harness file only: no edit to `server/credential-broker/**` or `cases.ts`. Nothing in production imports `intercept.ts` (`dark-boundary.test.ts`).
- [ ] AC-B19 Transport boundary (constraint 1): `test/credential-broker/transport-boundary.test.ts` is blocking and green with Guard 8's assembly; `dark-boundary.test.ts` has exactly one new SANCTIONED entry (`server/egress-adapters/iron-proxy/handler.ts` -> `@/server/credential-broker/intercept`); no `BrokerVerdict` variant has a field that can hold a token, an injected header value or a modified body (type test).
- [ ] AC-B20 Session scope single source (constraint 4): `session-scope.ts` exports `sessionRepoScope` and `BROKER_TOKEN_PERMISSIONS` (`contents:write`, `pull_requests:write`, `issues:write`, `metadata:read`; equal to the App manifest's permissions, asserted by reading `infra/github-app-manifest.json`); the classifier's allowlist reads `InterceptSession.repositories` built from it; a test asserts `sessionRepoScope(null)` yields no session (no chain), and that owner/repo are lowercased and validated by `parseConnectedRepo`. Action hashing stays in `server/approval/canonical.ts`: `computeActionHashWithKey(input, key)` rejects a key that is not 32 bytes, `computeActionHash` equals `computeActionHashWithKey(input, deriveApprovalHashKey())` on PR-3a's fixtures, and `decideVend` reads `deps.actionHashKey()` inside its try block (`key-unavailable` on throw).
- [ ] AC-B21 Server-side `fast_forward` (F51, F77): `fast-forward.ts` derives it from the pack's commit parents; a delta-encoded or missing commit falls back to `deps.compareCommits`; an error yields `unknown`; the value is cached per (repo, old, new) for the interceptor's lifetime, so a timeout-then-success retry hashes the same action (test); an agent-supplied `fast_forward` is ignored (conformance row 22).

### PR-3b1 — Legal conditions (CLO L-i)

- [ ] AC-L5 Guard 7 covers read vends. After the hook observes flag-off or web-off, it refuses every request until the session ends. (PR-3b1: the latch logic in `intercept.ts`, conformance row 16, Guard 7 row 6; PR-3b2 measures it end to end.)
- [ ] AC-L7 Discovery is only a GET to `/{owner}/{repo}[.git]/info/refs` with the query exactly `service=git-receive-pack` and no body, or a POST to `…/git-receive-pack` whose whole decoded body is the 4 bytes `0000`, classified on the exact bytes forwarded. The repository must be on the allowlist and the token must be the session token; anything else is a write. B-2 (PR-4) records that the probe changes no ref and fires no push webhook; if it does, discovery is withdrawn. (PR-3b1: the shapes in `classify.ts`, conformance rows 8-9.)
- [ ] AC-L13a Everything reachable from `intercept.ts` holds no Supabase client, no `server/github-app.ts`, no Flagsmith or Sentry client and no secret read from env. A blocking vitest source scan enforces this. It walks the transitive import closure of `intercept.ts` (PR-3b1) and of the hook entrypoint (PR-3b2, over the esbuild metafile inputs), and accepts only in-repo modules plus `node:crypto`, `node:zlib` and `zod/v4`. It names `vend-audit.ts`, `flag.ts` and the client-bearing `service.ts` paths as denied, and fails on any `process.env` read in that closure (CLO L-f; Guard 8). The classifier's repository allowlist comes from `InterceptSession` (B-7), never from a request field; the core logs nothing outside the B-4 fields; every outcome reason is a `VEND_REASONS` member; conformance fixtures are synthesized (`cq-test-fixtures-synthesized-only`).
- [ ] AC-L14a Cloudflare wording in the ADR-325 Decision 1 addendum and the PR-3b1 body: Cloudflare appears only as "a possible later interception point, untested, owned by #9859 Arm D"; the "Does not carry to Cloudflare" list says what does not carry, never what would; no processor, sub-processor, compliant, GDPR, DPA, EU, region, placement, secure or equivalent word next to Cloudflare; no claim that a Cloudflare handler passes or would pass the table; no Cloudflare name, type or import in `server/credential-broker/` or `server/approval/`; nothing added to `docs/legal/**`, the Art. 30 register, the sub-processor list or expenses.
- [ ] AC-LD1 The CLO re-screens the PR-3b1 diff before merge (classification, AC-L7 shapes, the latch, AC-B16) (CLO L-i).

### PR-3b2 — Functional (next PR; not checked by PR-3b1)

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

- [ ] CI green except the known flakes #13305, #13380, #13461 (suites rely on CI; no local battery).
- [ ] `soleur:gdpr-gate` run on the diff; CPO sign-off recorded; user-impact-reviewer at review.
- [ ] PR bodies say `Ref #11637` and state that no mirror, verify or flag dispatch ran without the operator's go-ahead; the PR-3b1 body carries the "Does not carry to Cloudflare" list.
- [ ] Before archive-kb runs at PR-3b1's ship step, the PR-3b2 and PR-3c sections (with their ACs, Guard 3/5 and the PR-3b2 Observability, Encryption and Task Design blocks) are moved to `knowledge-base/project/plans/<date>-feat-credential-broker-pr3b2-chain-plan.md` with `branch: feat-credential-broker-pr3b2-11637` (F74a; blocking).

## Test Scenarios

Covered by the Guard Contract matrices (run as mutants inside the suites), the AC rows and the session-level CI measurement (item 10), which uses decoy credentials on a GitHub-hosted runner and synthesized fixtures only (`cq-test-fixtures-synthesized-only`).

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO binding rulings F1-F21 of 2026-12-04 and F22-F35 of 2026-12-05. For PR-3b chiefly: F2 placement, F3 hook custody, F4 revocation bound, F5 CI measurement, F10 flag plumbing, F12 stale inputs, F13 no DB key in the hook, F20 reachability, F21 consumed stays spent, F23 Sentry rules beside their emitter, F26 hook mTLS with separate per-session roots, F27 Guards 5-7 not trimmed and Guard 3 here, F29 classifier and push-discovery here, F30 B-1 seam here and B-1/B-11 stores in PR-3c, F31 obligation 10 by construction, F32 no unusable marking (re-ruling F14), F34 no early reasons in PR-3a, F35 this plan split. Rulings table: `knowledge-base/project/specs/feat-credential-broker-pr3-11637/decision-challenges.md` (under knowledge-base/project/specs/archive/ once PR-3a merges). Code comments cite content anchors, never this plan's line numbers (`cq-cite-content-anchor-not-line-number`). [Updated 2026-12-09] CTO rulings F66-F80, F72a and F74a (the platform-neutral constraint and the PR-3b1/PR-3b2 split) are in `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md`; the earlier table is archived at `knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/decision-challenges.md`.

### Legal

**Status:** reviewed (CLO re-screen 2026-12-05, cleared with conditions; amendment re-screen 2026-12-09, clearance carries with AC-L13..L15; the diff re-screen is still owed)

**[Updated 2026-12-09] CLO re-screen gate status (ruling L-e, `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md`).** The gate this plan names ("the CLO re-screen of memo section 13 item 5 gates PR-3b; it runs on this plan before implementation starts, and again on the PR-3b diff") is **satisfied for the plan** and **owed for the diff**:

- Plan re-screen: DONE 2026-12-05 with conditions AC-L1..AC-L12 (AC-L3..L9 and AC-L12 bind PR-3b; AC-L10 binds PR-3c; AC-L1, AC-L2 were PR-3a's). Evidence: this section, and task 0.1 of `knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/tasks.md` ("DONE 2026-12-05 (cleared with conditions AC-L1..L12; diff re-screen of PR-3b still owed)"). No standalone audit file was written for it; the memo has no section 15 yet (PR-3b adds it).
- Amendment re-screen (the operator's constraints 1-4 of 2026-12-09): DONE 2026-12-09 by the CLO agent. The clearance carries with three new conditions, AC-L13 (hook-process isolation; enforced by a blocking closed-allowlist vitest scan per CLO L-f, replacing the dependency-cruiser rule first named), AC-L14 (Cloudflare wording) and AC-L15 (scoped mint fails closed), and memo section 15 gains items 8-10 (appendix). AC-L12 is widened to include items 8-10.
- Diff re-screens (CLO L-i, after the split): OWED on **PR-3b1** before it merges (classification, AC-L7 shapes, the latch, AC-B16, AC-L13a, AC-L14a), and OWED on **PR-3b2** before it merges (A-6, A-5 against runs 47706845678 and 47725888587, custody, memo s15 with the L-g/L-h wording, AC-L13b, AC-L14b, AC-L15).
- Memo section 15 is carried by PR-3b2 and fires on its merge (CLO L-g); item 2 is reworded for F78 (CLO L-h).
**Assessment:** Memo s13 item 5 cleared on the plans with conditions AC-L1 to AC-L12. A-6 is confirmed on the plan and will be confirmed again on the PR-3b2 diff. A-5 is confirmed against the signed pair when PR-3b2 records it. r9: no limb fires; PR-3b2 carries memo section 15 (L-g). Push discovery is admitted as a read under AC-L7, so F20's fallback is not needed. Obligation 10 is met by construction, with the `warn` residual. PR-3c data decisions are as AC-L10. "Your agent never receives your token" is refused until the C-4 measurement. `docs/legal/**` stays frozen.

### Product/UX Gate

**Tier:** advisory ([Updated 2026-12-09] PR-3b1 edits the card and landing page only to refuse approve while the flag is off (AC-B16, no new UI element, existing refusal copy); PR-3b2 edits no card component; its agent texts join PR-3a's reason→agent-text map and follow the copy deck)
**Decision:** reviewed
**Agents invoked:** cpo (2026-12-04 sign-off covers PR-3), copywriter (copy deck)
**Skipped specialists:** ux-design-lead (no new screen in PR-3b1 or PR-3b2)
**Pencil available:** yes

#### Findings

- CPO condition C4 (copywriter sign-off on the final strings and the B-2 cards-per-task figure) blocks the flag-on PR, not PR-3b.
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
- Risk (CTO F74a dissent): if PR-3b1's ship step skips moving the PR-3b2 section, archive-kb takes it; the move is a blocking quality-gate AC.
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
