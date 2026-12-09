---
title: "feat(egress): credential broker PR-3b — dark per-session injection topology, proposer and narrow allow"
type: feat
date: 2026-12-05
slug: feat-credential-broker-pr3b-topology
branch: feat-credential-broker-pr3b-11637
issue: 11637
closes: none
priority: p1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(egress): credential broker PR-3b — dark per-session injection topology, proposer and narrow allow

## Overview

PR-3b of the credential broker (#11637, epic #9842). The CTO split PR-3 on 2026-12-04 (F1) and
moved the PR-3b sections into this file on 2026-12-05 (F35), so PR-3a's archive step does not take
them. The order is:

- **PR-3a0:** mirror-workflow signing; its merge writes nothing to production (CTO F22).
- **PR-3a:** approval surfaces, no proposer; its merge applies mig 198 only (CTO F23).
- **PR-3b (this plan, after PR-3a merges):** the dark per-session topology, the proposer (the hook),
  the narrow allow, the B-gate mechanisms the B-2 run needs with a fail-closed B-1 seam, the
  raw-request classifier, push-discovery (admitted by the CLO as a read, AC-L7), both vend Sentry rules and their
  runbook, the session-level CI measurement and the A-5 production reference. **The CLO re-screen
  of memo section 13 item 5 gates PR-3b.** It runs on this plan before implementation starts, and
  again on the PR-3b diff.
- **PR-3c (after PR-3b, before PR-4):** the B-1 and B-11 stores (CTO F30), specified below.
- **Follow-up PR (before any flip):** #11534 housekeeping (CTO F25), specified in the PR-3a plan.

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
| PR-3b declares `graphql-refused` and `body-too-large` (CTO F34) | Both already in `VEND_REASONS` (`vend-audit-keys.ts`, 16 entries) and in `VEND_AGENT_TEXT` (`vend-agent-text.ts`, typed `Record<VendReason, Text>`) | PR-3b adds only `chain-dead` and `session-restart-required` (with agent text; the Record type makes a missing text a compile error). `push-not-vended` stays unbuilt (AC-L7 admitted discovery) and its mention in the `VEND_REASONS` comment is removed |
| The hook calls `create_vend_approval_request` | PR-3a shipped `createVendApprovalRequest` (`vend-create.ts`, the only TS caller; refuses over-cap bodies before any RPC; deadline `VEND_CREATE_DEADLINE_MS`) | PR-3b calls it from the core orchestrator, never re-implements it |
| 3 MiB cap lives in the hook port | `VEND_BODY_CAP_BYTES` is a core leaf (`vend-limits.ts`), shared with `vend-create.ts`; the spike's 3 MiB equals iron-proxy `max_request_body_bytes: 3145728`; ~4 MiB is grpc-js's default receive limit (`approval-hook.mjs` comment on `BODY_CAP_BYTES`) | Core cap stays core; the two iron-proxy numbers are adapter/infra and listed under "Does not carry to Cloudflare" |
| `_method` refusal at `canonical.ts:297` | No `_method` code: the refusal is structural (rest schema `query: z.literal("")` plus `.refine(isVendRestEndpoint)`); `canonical-vend.test.ts` covers `_method=DELETE` | AC-A8's classifier is new work in the core classifier (not in `canonical.ts`) |
| Raw-request classifier exists in some form | Absent: no `Method-Override` anywhere in `server/`, `lib/`, `test/credential-broker/` | Built in PR-3b (core, transport-neutral) |
| `policy.mjs` is "asserted import-free" | It imports `node:crypto`, `node:zlib` and npm `graphql`; `test/egress-injector-policy.test.ts` asserts "no server or network import", not import-free | Wording corrected; the production port is a TS core module |
| Sentry rules and runbook "moved from PR-3a" | Neither `credential-vend-refused` nor `approval-vend-unshown` is in `issue-alerts.tf` or `alert-reference.json`; the runbook does not exist; the `approval-vend-unshown` op emitter exists (`server/approval/ops.ts`); the gate script is repo-root `scripts/sentry-alert-reference-gate.sh` | All owed by PR-3b as planned |
| "The real per-session token, scoped to the session allowlist" (item 6) | The session token is minted UNSCOPED: `cc-dispatcher.ts` "Issue A" block calls `generateInstallationToken(id, { minRemainingMs })` with no `repositories` or `permissions`; `git-auth.ts` also mints unscoped. `github-app.ts` `generateInstallationToken` already accepts `repositories` and `permissions` (both in its cache key). No "session repo allowlist" concept exists in code | New work: one core source for the allowlist, feeding the broker mint and the classifier (constraint 4, AC-B21). The flag-off token stays byte-equal (A-1) |
| Dispatcher calls the approval RPCs with its client | #13798 added `toApprovalRpcClient` (`server/approval/rpc-client.ts`); every non-test call site narrows through it (Guard 1, `rpc-client-single-narrowing.test.ts`) | The dispatcher's socketpair handler wraps its client with `toApprovalRpcClient` before `createVendApprovalRequest`, `listLiveApprovals`, `consumeApproval` |
| RPC names | `create_vend_approval_request` (mig 198), `list_live_approvals`, `consume_approval` (`service.ts`); no vend-specific consume RPC; mig 199 changes only `anonymise_approval_request`'s return | The three socketpair requests map 1:1 to these |
| Line citations | Moved: forwarder spawn `spawnEgressForwarder` in `cc-dispatcher.ts` (inside `if (webEgressEntitled && mode.runRepoLifecycle)`), teardown sites (close path, factory-throw path, `reResolveWarmWebEgress`); the "reaper" is now the startup orphan reaper; `decideVend` starts 2 lines later; `CanUseToolContext` carries `sandboxNetworkEgress?: { isLive }` | Code cites content anchors, never line numbers (`cq-cite-content-anchor-not-line-number`) |
| A-5 needs "the newest signed mirror+verify pair" | Exists: mirror run 47706845678 (2026-12-06, `mode=mirror-zot targets=2 signed=2`) and verify run 47725888587 (2026-12-07T00:58Z, 3 h later, `signed=2 unsigned_refused=0`), posted on #11637 | AC-B8/AC-L8 record these two ids. F49 (PR-3a0 review) adds a build-time `cosign verify` (AC-B22) |
| PR-3a's archive paths | Plan: `knowledge-base/project/plans/archive/20261207-201555-2026-12-04-feat-credential-broker-pr3-session-topology-plan.md`; rulings: `knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/decision-challenges.md`; PR-3a0 rulings (F36-F50): `knowledge-base/project/specs/archive/20261206-184125-feat-credential-broker-pr3a0-11637/decision-challenges.md` | Sources list updated |

## Research Insights

**Premise validation.** As in the PR-3a plan (Research Insights). A-5: CTO F9 rules the 12-02 mirror and verify runs valid; signing (obligation 8, PR-3a0) needs a newer signed mirror+verify pair before PR-3b, which runs during PR-3a review.

**[Updated 2026-12-09] Premise validation (re-run).** #11637 open (PR-4 closes it); #9842, #9859 and #12906 open; PR-3a0 #13625, PR-3a #13692 and #13798 merged; the signed pair exists (runs 47706845678 and 47725888587, #11637 comments of 2026-12-06/07); the Doppler mirror `FLAG_CREDENTIAL_BROKER=0` is set in dev and prd and the Flagsmith feature is not created yet (#11637 comment of 2026-12-08), so the flag reads off. Collision pre-check: the only open PR naming #11637 is this branch's draft #13848. Every 2026-12-05 file:line citation was re-checked; the deltas are in the reconciliation table above. Nothing cited is stale in a way that changes the plan's shape except the unscoped session token (new work) and the classifier (new work, not partial).

**[Updated 2026-12-09] Cloudflare Sandbox interception API (verified via Context7, `/websites/developers_cloudflare_sandbox`, sources developers.cloudflare.com `sandbox/network/call-an-authenticated-api/`, `sandbox/get-started/build-a-coding-agent-runner/`, `containers/configuration/outbound-traffic/`).** On a Durable Object with a container: `await this.ctx.container.interceptOutboundHttps("<host or *>", this.ctx.exports.<Gateway>)` and `interceptAllOutboundHttp(this.ctx.exports.Outbound({ props: {} }))`; the gateway is `class <Gateway> extends WorkerEntrypoint<Env> { async fetch(request: Request): Promise<Response> }` imported from `cloudflare:workers`; the container's TLS is re-signed by Cloudflare's CA at `/etc/cloudflare/certs/cloudflare-containers-ca.crt` (clients pointed at it with `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`); `container.start({ enableInternet: false })` limits the container to intercepted hosts. The API is the Containers API on `ctx.container`, used by the Sandbox SDK docs. **Not verified** (and therefore not load-bearing in this plan): any request-body size limit on the outbound entrypoint, whether `props` can carry a per-session binding that the sandbox cannot forge, streaming semantics of `request.body`, and EU placement (ADR-325 option B: "US importer, no stated hard EU guarantee"). Nothing in this plan asserts that a Cloudflare handler passes the conformance table; it asserts only that the table and the core take no iron-proxy or gRPC type, so such a handler could be run through it later.

**[Updated 2026-12-09] Property List additions (operator constraint of 2026-12-09).**

- P16 The broker core (`server/credential-broker/`, `server/approval/`) imports no interception-point type: no iron-proxy, gRPC, protobuf or Cloudflare Workers shape (constraint 1).
- P17 One adapter contract, one conformance table: every adapter registered against the table runs every row and reports the same normalized outcome (constraint 2).
- P18 Platform-specific mechanisms (session CA, proxy env, router, gRPC transport and its limits, iron-proxy body cut, image supply chain, watchdog) live only in the adapter or infra and are listed in the PR body (constraint 3).
- P19 The broker's installation token is scoped to the session's repository allowlist, from one source that also feeds the classifier's repository check; action hashing stays in `server/approval/canonical.ts` (constraint 4).

**[Updated 2026-12-09] Cut List.** (a) A Cloudflare Worker handler in PR-3b: cut, the constraint asks only that one *could* pass the table later; Arm D of #9859 owns the trial (ADR-325 Decision 2). (b) A second copy of the read/write policy per adapter: cut, the core classifier is the one copy (P19). (c) A new hash or canonical module: cut, `canonical.ts` already holds `canonicalizeVendAction`, `computeActionHash` and `VEND_REST_ENDPOINTS`. (d) A vend-specific consume RPC: cut, `consume_approval` is exactly-once already. (e) `push-not-vended`: cut (AC-L7 admitted discovery).

**[Updated 2026-12-09] Learnings applied to the adapter work.** `security-issues/2026-11-10-the-hook-judged-a-cleaned-path-and-my-brief-stated-a-source-fact-i-had-not-read.md` (the adapter maps raw wire fields, never through WHATWG URL; vendor limits are read from source, not inferred); `test-failures/2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md` and `security-issues/2026-07-01-depcruise-reachability-baseline-softens-per-rule-name-ignoring-type.md` (the core/transport boundary is a closed allowlist plus a dependency-cruiser rule with an empty baseline); `best-practices/2026-07-07-drift-guard-extraction-must-mirror-production-checker-boundaries-and-all-emission-shapes.md` (the conformance table is an exact-equality contract, never a copied subset); `security-issues/2026-06-04-concierge-403-wrong-installation-and-owner-match-needs-entitlement-gate.md` and `integration-issues/2026-05-20-github-app-installation-grant-vs-manifest-three-plane-drift.md` (a scoped mint is the installation grant intersected with the request; read `repository_selection` and `permissions` back from the mint response); `2026-07-17-test-only-override-seam-leaves-prod-default-untested.md` (a conformance harness must not set a seam the production wiring leaves unset).

**Property List (PR-3b).**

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

### PR-3b — dark topology, proposer, narrow allow (after PR-3a; gated by the CLO re-screen)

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

### PR-3c — B-1 and B-11 stores (after PR-3b, before PR-4; CTO F30)

A separate PR merged before PR-4 starts B-2. It lands the stores the PR-3b seam checks:

1. **B-1 lists:** the per-org list and the server-side Jikigai personnel list the session-start check reads; with them present the seam passes for listed sessions and still refuses when a list is absent or unreadable (P14).
2. **B-11 notice record store.**
3. **Data decisions for both** (P15): a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR) and a DSAR allowlist decision for each; the CLO names them in the B-8 register amendment (memo s7 B-8).

## Technical Approach

### Architecture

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

#### Phase B0 — CLO re-screen and operator-authorized signing run (between PRs)

The re-screen of the PR-3a plan and this plan runs before PR-3a's Phase A1. The signed pair runs during PR-3a review: after PR-3a0 merges, the signing mirror dispatch and a verify ≥ 3 h later (operator go-ahead), then the CLO re-screen of A-5 against that pair.

#### Phases B1-B5 — PR-3b

B1 bake + image-pin Guard 3 + build check; B2 chain spawn/teardown/watchdog/CA and hook-root destruction; B3 env, flag plumbing, arm; B4 hook/proposer, raw-request classifier, push-discovery (if the CLO has ruled), the B-gate mechanisms with the fail-closed B-1 seam, and the two Sentry rules with their runbook beside the emitter; B5 obligations 7/9/11/12, the obligation 10 by-construction record, ADR-325 amendment and C4 first, then the CI measurement and the A-5 record last (a measurement of code it also changes goes last); any P1 finding from the measurement re-opens the code, P2/P3 go to issues.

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

CPO sign-off is required before `soleur:work` begins; `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: Sentry issue alert credential-vend-refused on the warning event "credential-vend refused" (reason/subreason tags), plus SOLEUR_EGRESS_VEND / SOLEUR_EGRESS_VEND_REFUSED / SOLEUR_EGRESS_ROUTE markers shipped by Vector to Better Stack
  cadence: per refusal (debounced 10 min per key in reportVendRefusal); per vend and per routed CONNECT for markers. Marker levels: SOLEUR_EGRESS_VEND info, journald only; SOLEUR_EGRESS_VEND_REFUSED and SOLEUR_EGRESS_CHAIN_DEAD warn, shipped (vector.toml app_container_warn_filter keeps level >= 40 only); SOLEUR_EGRESS_ROUTE info, journald only, consistent with B-3
  alert_target: Sentry issue alert to the operator email route used by approval-key-unavailable
  configured_in: apps/web-platform/infra/sentry/issue-alerts.tf and apps/web-platform/infra/sentry/alert-reference.json (both created in PR-3b, CTO F23); markers in the PR-3b hook and router modules
error_reporting:
  destination: Sentry web-platform project (SENTRY_DSN); hook-process refusals mirror through the dispatcher socketpair so the hook holds no Flagsmith key
  fail_loud: the watchdog kill emits SOLEUR_EGRESS_CHAIN_DEAD with session and reason; the B-1 seam refusal mirrors to Sentry
failure_modes:
  - mode: vend approve attempted without the shown hash (old client, generic card, direct RPC)
    detection: PR-3a's RPC refusal mapped to op approval-vend-unshown, reported via reportSilentFallback
    alert_route: Sentry issue alert approval-vend-unshown (created in PR-3b, counted per row)
  - mode: vend refused for approval-unavailable, internal, consume-failed (rpc_error or unknown) or flag-off read-failed
    detection: reportVendRefusal tags reason and subreason
    alert_route: Sentry issue alert credential-vend-refused
  - mode: hook frozen or dead
    detection: in-surface probe over the socketpair every 1 s from the dispatcher; the event carries session, last_ok_ms, pid_alive and stage (spawn, bind, serve) so a dead process, a frozen loop and a failed bind are distinguished in one event
    alert_route: Sentry issue alert egress-chain-dead (created in PR-3b) plus Better Stack marker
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

```yaml
at_rest:
  - store: per-session CA key, leaf keys and hook server and client root keys, tmpfs directory outside the sandbox in the app container
    mechanism: plaintext-exception
    evidence: PR-3b chain module (key dir mode 0700, destroyed at teardown, B-10 test)
    defends_against: nothing at rest; the keys live only in memory-backed tmpfs for the session's lifetime
    does_not_defend: a compromise of the app container process user during the session
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: in-container tmpfs; the B-10 destruction test is the control"
in_transit:
  - connection: sandboxed client -> router -> injector
    enforced_at: PR-3b router module and env (NODE_EXTRA_CA_CERTS / GIT_SSL_CAINFO set to the session CA)
    tls: TLS 1.2+ terminated by the injector with a leaf of the session CA
    cert_verification: on
    does_not_defend: the injector itself reading plaintext (by design; memo R1, R5)
    disclosed_as: not-publicly-claimed (C-4/C-6 wording waits for flag-on)
  - connection: injector -> hook
    enforced_at: PR-3b hook server (mTLS over the per-session unix socket, pinned client fingerprint)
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

`apps/web-platform/infra/sentry/issue-alerts.tf` (existing root, auto-applied by `apply-sentry-infra.yml`): issue alerts `credential-vend-refused` (three arms, per-reason fingerprint) and `approval-vend-unshown` (fingerprint includes the approval id), moved from PR-3a (CTO F23), plus `egress-chain-dead`. No new provider, no new variable. The binary is baked into the existing app image; no host change.

### Apply path

Sentry: the existing push-to-main apply on PR-3b's merge. Image: the existing `ci-deploy.sh` pull-from-zot path with cosign verify (`IMAGE_VERIFY_MODE` default `enforce`); no host change.

### Host fan-out

No `terraform_data` SSH provisioners are touched.

### Distinctness / drift safeguards

`scheduled-terraform-drift.yml` plans the sentry root read-only; the alert-reference gate keeps TF and the reference file in step.

### Vendor-tier reality check

Sentry issue alerts are on the current plan (sibling rules exist).

## Task Design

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

Guards 1, 2 and 4 are in the PR-3a plan; Guard 4's flag-on rows run here (AC-B1).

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

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "PR-3 of #11637 (session CA, router, mTLS hook, NO_PROXY, SandboxNetworkAccess allow)" | PR-3b items 1-7 | mapped |
| 3 | "then get a CLO re-screen before implementing" | Operator Holds / Legal domain review; Phase B0 | mapped |
| 4 | "Production writes need my explicit go-ahead (#13549's verify dispatch included)" | Operator Holds | mapped |
| 5 | "Never spell the registry proxy image name in a new file outside the A-5 allowlist" | Guard 5 | mapped |

Ask 2 ("plan it") maps to the PR-3a plan and this one together.

### Plan-Item Provenance

| Plan item | User words cited | Verdict |
|---|---|---|
| PR-3b topology, proposer, narrow allow | "PR-3 of #11637" | asked |
| PR-3b B-gate mechanisms and B-1 seam | inferred: CTO F12.3, F30 — B-2 needs every B-gate but B-2/B-8 | inferred (justified) |
| PR-3b CI measurement | "SandboxNetworkAccess allow" + memo s13.5 | asked |
| PR-3b Sentry rules | inferred: CTO F23 — beside their emitter | inferred (justified) |
| PR-3c B-1 and B-11 stores | inferred: CTO F30 — before PR-4 starts B-2 | inferred (justified) |

### Split Assessment

- Subsystems touched: `server` dispatcher/env/arm, `server/credential-broker`, `Dockerfile`, `test/infra`, `infra/sentry`, `.github/workflows` (measurement, scheduled reads).
- Planned files: about 38. Estimated changed lines: about 2,600.
- Thresholds: exceeded.
- Recommendation: split as ruled (CTO F1, F30, F35); the B-1/B-11 stores and their data decisions go to PR-3c.

## Open Code-Review Overlap

[Updated 2026-12-09] Four open `code-review` issues name files this plan edits:

- #3242 (tool_use WS event lacks raw name field; `cc-dispatcher.ts`): acknowledge — a different concern on the same file.
- #3243 (decompose `cc-dispatcher.ts`): acknowledge — PR-3b puts the chain lifecycle and the hook socketpair handler in their own modules and adds only call sites to the dispatcher, which moves in #3243's direction without taking it on.
- #2246 (KB polish; names `github-app.ts`): acknowledge — PR-3b only calls `generateInstallationToken` with `repositories` and `permissions`.
- #11825 (harden `extractTfMonitorNames()`; names `issue-alerts.tf`): acknowledge — PR-3b adds issue alerts, not cron monitors, so the monitor-name parse is not exercised.

## Operator Holds

- Hold: Operator-authorizes: merging PR-3b. The merge creates the vend Sentry rules (`apply-sentry-infra.yml`) and ships the baked binary in the app image; the topology stays dark (flag off) and the B-1 seam refuses every chain until PR-3c.
- Hold: Operator-authorizes: merging PR-3c (new personal-data stores reach prd).
- The signing dispatches, #13549 and the Flagsmith flag creation are held in the PR-3a plan's Operator Holds.

Gate (CLO): the re-screen of memo s13 item 5 on this plan before implementation and on the PR-3b diff before PR-3b merges, with A-5 confirmed against the signed pair; the CLO also confirms obligation 10 by construction (CTO F31) and rules on push-discovery (CTO F20, F29).

## GDPR Gate (plan Phase 2.7, advisory)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **`GDPR-Art-5e` / `GDPR-Art-17` (Important, PR-3c)** — the B-11 notice-record store and the B-1 personnel list are new personal-data stores. Do: give each a lawful-basis annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR), and a DSAR allowlist decision; the CLO names them in the B-8 register amendment (memo s7 B-8). PR-3b's seam stores nothing (CTO F30).
- **B-3 / B-4** — the injector's log output is scrubbed of path, query and body before journald (AC-B6).

## Architecture Decision (ADR/C4)

### ADR

- Amend **ADR-325** (placement baked into the app image; one hook per session holding only the derived action-hash subkey — no service-role, pepper or Flagsmith key, database access only through the dispatcher's closed three-request socketpair (retracting ADR-325's "holds the service-role and HMAC keys for every session"); mTLS over the per-session unix socket with separate per-session hook server and client roots destroyed with the CA (CTO F26); out-of-process watchdog; revocation at the hook and chain with the 35 s bound, replacing "also needs #12906"; obligation 10 met by construction (CTO F31); status stays `adopting` until PR-4). If the CLO admits push discovery (CTO F20, F29), add an addendum to ADR-311 D4 and ADR-325 naming the discovery class and its exact request shapes.

### C4 views

- Add components beside `platform.webapp.egressForwarder` (model.c4:163): `egressRouter`, `egressInjector`, `egressHook`; edges `engine.claude -> egressRouter`, `egressRouter -> egressInjector`, `egressRouter -> egressForwarder`, `egressInjector -> egressHook` (mTLS over the per-session unix socket), `egressHook -> webapp` (socketpair, three typed requests), extend the `webapp -> approvalStore` edge text (model.c4:715) to cover the dispatcher-mediated vend RPCs, `egressInjector -> egressForwarder`; rewrite the `engine.claude -> egressForwarder` description (model.c4:698) for the narrow allow; the containers view includes; resolve the views.c4:5 GAP note for the forwarder if the new components make it render. The new Sentry issue alerts are not cron monitors, so the count prose on `github -> sentry` does not move. Run `c4-code-syntax.test.ts`, `c4-render.test.ts` and `c4-count-parity.test.sh`.

### Sequencing

ADR-325 stays `adopting`; PR-4 sets `accepted` after B-2.

## Acceptance Criteria

AC ids are stable: AC-A8 and AC-A10 moved here from the PR-3a plan.

### PR-3b — Functional (written now; re-checked by the CLO re-screen)

- [ ] AC-A8 The raw-request classifier refuses the three override headers (any case) and every bracketed, encoded or partial `_method` spelling; a must-pass query row passes.
- [ ] AC-A10 Sentry rule `credential-vend-refused` is in `issue-alerts.tf` and `alert-reference.json`, and the reference gate passes (Guard 3); one arm per cadence with a per-reason fingerprint and a free `frequency_minutes`; `approval-vend-unshown` rule present, counted per row; the runbook exists and maps every alerted reason to an action.
- [ ] AC-B1 A-1 rows (off, unresolvable, unentitled) byte-equal to the literal golden; flag-on entitled row changes exactly `NO_PROXY`, `NODE_USE_ENV_PROXY`, `GH_TOKEN` placeholder and the CA vars (Guard 4). Asserted on the env sandboxed commands receive after `WEB_EGRESS_ENV_DENY_CENSUS`, with `GIT_INSTALLATION_TOKEN` named.
- [ ] AC-B2 Arm: with the flag on and the chain live it allows only the four hosts; with the flag off, unresolvable or the chain not live it allows none; unentitled is denied (memo s13.5 bullet 1).
- [ ] AC-B3 Session-level CI rows (memo s13.5 bullets 2-3; Guard 7).
- [ ] AC-B4 B-9: with the hook down, refusing or timed out, no request leaves with a credential; the injector opens no connection except through the forwarder. B-1 seam: with no PR-3c store present the chain does not spawn and the refusal mirrors to Sentry (P14).
- [ ] AC-B5 B-10: Guard 6 green; CA key, leaves and the hook server and client roots absent after teardown on every teardown site and after a reaper run (CTO F26).
- [ ] AC-B6 B-3/B-4: the injector's real output through the production log route carries no inject-host path to journald or Better Stack.
- [ ] AC-B7 B-7: session A's channel with every request field naming session B uses A's binding and token.
- [ ] AC-B8 A-5: provenance file records the signed mirror+verify pair; Guard 5 green; build-time binary digest check green; obligation 10 recorded as met by construction (bake, build-time digest check, `IMAGE_VERIFY_MODE` default `enforce`, constant spawn path) with the CLO's confirmation (CTO F31).
- [ ] AC-B9 ADR-325 amended; C4 updated and its three tests green.
- [ ] AC-B10 Every refusal (hook, router on a dead chain, hook timeout) gives git a `text/plain` reason and `gh` a JSON `message`; `chain-dead` and `session-restart-required` have agent text; the `chain-dead` text says to retry the same push unchanged in a new session; a live vend row stays usable by the conversation's next session within its TTL (CTO F32).
- [ ] AC-B11 CI rows: a push over 1 MiB (the `0000` probe) vends without an approval row (AC-L7 shapes only); a push over 3 MiB gets `body-too-large`; the hook's env and argv hold no `SENTRY_USERID_PEPPER`; the hook's env holds no Supabase key; a dead chain does not respawn.
- [ ] AC-B13 A create-vend request over the socketpair sends exactly one card; an identical retry matching the live row sends none; a WS message missing `actionSha256` for the vend name is refused.
- [ ] AC-B12 Guard 6 census: an inject-host literal in `server/` or the spike port not sourced from `inject-hosts.ts` lands in a red "unclassified" bucket.
- [ ] AC-B14 A REST write vends only with exactly one `Content-Type` of `application/json` and no method-override header (`X-HTTP-Method-Override`, `X-HTTP-Method`, `X-Method-Override`); anything else is refused before the approval read. The content type is not hashed, so this check is the control (PR-3a review, CTO F53).
- [ ] AC-B15 A credentialed request never follows a redirect, and the hashed host equals the CONNECT target, the SNI and the single `Host` header; a mismatch or a second `Host` is refused (PR-3a review, CTO F63).
- [ ] AC-B16 With `credential-broker` off, vend cards are not re-sent on attach and approve is refused on every surface (card, landing page, decide route); deny and revoke stay available (PR-3a review, CTO F64).
- [ ] AC-B17 The policy's REST write rules equal PR-3a's `VEND_REST_ENDPOINTS` (`server/approval/canonical.ts`): a test reads both and fails on any difference (PR-3a review, CTO F52).

### Legal conditions (CLO re-screen 2026-12-05)

- [ ] AC-L3 The hook's env and argv also hold no Flagsmith key, no `SENTRY_DSN` and no installation token. Sentry refusals carry only B-4 fields. The B-1 seam's refusal adds only `workspace_id` and the condition name.
- [ ] AC-L4 The arm allows only an exact match on the normalised host from `inject-hosts.ts`, placed after the not-entitled, egress-not-running, malformed and loopback denies.
- [ ] AC-L5 Guard 7 covers read vends. After the hook observes flag-off or web-off, it refuses every request until the session ends.
- [ ] AC-L6 The CI measurement probes Read/Grep/Glob/LS against the CA key directory, the hook roots and the injector's `/proc/<pid>/environ`, and finds no credential.
- [ ] AC-L7 Discovery is only a GET to `/{owner}/{repo}[.git]/info/refs` with the query exactly `service=git-receive-pack` and no body, or a POST to `…/git-receive-pack` whose whole decoded body is the 4 bytes `0000`, classified on the exact bytes forwarded. The repository must be on the allowlist and the token must be the session token; anything else is a write. B-2 (PR-4) records that the probe changes no ref and fires no push webhook; if it does, discovery is withdrawn.
- [ ] AC-L8 The provenance record holds the signed mirror run after PR-3a0, a verify run at least 3 h later and newer than any zot recut, digest equal to the pin at both registries, GHCR private, and `cosign verify` passing at both with the pinned identity and issuer; restore refuses an unsigned or wrongly signed index (test).
- [ ] AC-L9 The spawn path cannot be overridden (test). The obligation-10 record names the `IMAGE_VERIFY_MODE=warn` residual, and a test shows no tracked production config sets it.
- [ ] AC-L12 PR-3b carries memo section 15 (text below). The CLO re-screens the PR-3b diff (A-6, A-5) before merge.

### PR-3c — Functional

- [ ] AC-C1 The B-1 lists and the B-11 record store each carry a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path wired to a caller and a DSAR allowlist decision; the B-1 seam passes for a listed session and refuses when a store is absent or unreadable (P14, P15).

### PR-3c — Legal conditions

- [ ] AC-L10 Both stores: B-1 personnel list (Art. 6(1)(f), keep an internal-test feature to Jikigai personnel; entry deleted at offboarding; cascades on account deletion; exported in DSAR) and B-11 notice records (Art. 6(1)(f), evidence of Art. 13 notice and prior information under Code du travail L.1222-4; kept while the person is a member of a flag-on workspace plus 2 years (L.1471-1), then deleted; cascades on account deletion; exported in DSAR). A new register PA (next free number), conditioned in-cell on the first row written, describes the stores only. The B-11 notice is versioned, CLO-reviewed text under `knowledge-base/legal/` that also gives Art. 13 information for both stores, and the store keeps only the version. The CI pass-stub of the B-1 seam cannot be reached from production (test).

### Non-Functional and Quality Gates

- [ ] CI green except the known flakes #13305, #13380, #13461 (suites rely on CI; no local battery).
- [ ] `soleur:gdpr-gate` run on the diff; CPO sign-off recorded; user-impact-reviewer at review.
- [ ] PR bodies say `Ref #11637` and state that no mirror, verify or flag dispatch ran without the operator's go-ahead.

## Test Scenarios

Covered by the Guard Contract matrices (run as mutants inside the suites), the AC rows and the session-level CI measurement (item 10), which uses decoy credentials on a GitHub-hosted runner and synthesized fixtures only (`cq-test-fixtures-synthesized-only`).

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO binding rulings F1-F21 of 2026-12-04 and F22-F35 of 2026-12-05. For PR-3b chiefly: F2 placement, F3 hook custody, F4 revocation bound, F5 CI measurement, F10 flag plumbing, F12 stale inputs, F13 no DB key in the hook, F20 reachability, F21 consumed stays spent, F23 Sentry rules beside their emitter, F26 hook mTLS with separate per-session roots, F27 Guards 5-7 not trimmed and Guard 3 here, F29 classifier and push-discovery here, F30 B-1 seam here and B-1/B-11 stores in PR-3c, F31 obligation 10 by construction, F32 no unusable marking (re-ruling F14), F34 no early reasons in PR-3a, F35 this plan split. Rulings table: `knowledge-base/project/specs/feat-credential-broker-pr3-11637/decision-challenges.md` (under knowledge-base/project/specs/archive/ once PR-3a merges). Code comments cite content anchors, never this plan's line numbers (`cq-cite-content-anchor-not-line-number`).

### Legal

**Status:** reviewed (CLO re-screen 2026-12-05, cleared with conditions; the diff re-screen is still owed)
**Assessment:** Memo s13 item 5 cleared on the plans with conditions AC-L1 to AC-L12. A-6 is confirmed on the plan and will be confirmed again on the PR-3b diff. A-5 is confirmed against the signed pair when PR-3b records it. r9: no limb fires; PR-3b carries memo section 15. Push discovery is admitted as a read under AC-L7, so F20's fallback is not needed. Obligation 10 is met by construction, with the `warn` residual. PR-3c data decisions are as AC-L10. "Your agent never receives your token" is refused until the C-4 measurement. `docs/legal/**` stays frozen.

### Product/UX Gate

**Tier:** advisory (PR-3b edits no card component; its agent texts join PR-3a's reason→agent-text map and follow the copy deck)
**Decision:** reviewed
**Agents invoked:** cpo (2026-12-04 sign-off covers PR-3), copywriter (copy deck)
**Skipped specialists:** ux-design-lead (no new screen in PR-3b)
**Pencil available:** yes

#### Findings

- CPO condition C4 (copywriter sign-off on the final strings and the B-2 cards-per-task figure) blocks the flag-on PR, not PR-3b.
- The `chain-dead`, `session-restart-required`, `graphql-refused`, `body-too-large` agent texts come from `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`.

### Operator decisions (2026-12-05)

- Brand: the vend card's first mention on each surface says "the GitHub access you connected to Soleur" (the workspace's GitHub connection, not the Owner's personal account); later mentions say "your GitHub access". Applied in the copy deck.
- Scope: asked whether PR-3b ships if the legal re-screen does not clear approval-free push discovery, the operator deferred to the CTO, whose ruling F20 stands: PR-3b ships with GitHub API edits only and pushes stay on `github_push_branch` (reason `push-not-vended`). Moot after the CLO re-screen of 2026-12-05 admitted push discovery (AC-L7).
- Wireframes 01-05 approved; frame 06 (destructive warnings) owed before Phase A2.

## Dependencies & Risks

- PR-3b depends on PR-3a, the signed mirror+verify pair (operator go-ahead, after PR-3a0) and the CLO re-screen.
- PR-4's B-2 run depends on PR-3c; until it merges the B-1 seam refuses every chain.
- Risk: PR-3b size; mitigated by Phase B ordering and the CLO re-screen on the plan.
- Follow-up (issue to file at PR-3b): hash only the receive-pack ref-update section so pushes over 3 MiB work.
- Dependency: the CLO rules whether approval-free push discovery (CTO F20, F29) is in memo scope and re-words the r9 hook-custody addendum (CTO F13, F26).

## References & Research

PR-3a plan: `knowledge-base/project/plans/2026-12-04-feat-credential-broker-pr3-session-topology-plan.md` (branch `feat-credential-broker-pr3-11637`). Memo: `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (sections 7, 9, 13, 14). Rulings: #11637 comments of 2026-11-19 and 2026-11-29; CTO rulings F1-F21 of 2026-12-04 and F22-F35 of 2026-12-05 in `decision-challenges.md` (path above).

## Appendix: memo section 15 text (CLO, 2026-12-05)

PR-3b adds this as section 15 of `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, with frontmatter key `addendum_2026_12_05`.

> ## 15. Addendum, 2026-12-05: hook placement and key custody (r9)
>
> Ruled by CLO agent, 2026-12-05. This addendum fires on the merge of PR-3b of #11637, the PR that carries it. It describes production only from the first flag-on.
>
> 1. **Placement.** There is one hook per session. The dispatcher spawns it in the app container on the session's host, beside that session's router, injector and forwarder. No hook is shared between sessions. The injector reaches it only by mTLS over that session's unix socket. The hook server and client roots are minted per session, separate from the session CA, and destroyed with it (B-10).
> 2. **Custody.** The hook holds no service-role key, no `SENTRY_USERID_PEPPER`, no Flagsmith key, no Sentry DSN and no installation token. It holds only (a) the action-hash subkey that the dispatcher derives with `deriveApprovalHashKey` and passes over the socketpair, and (b) its per-session mTLS server key. It reaches the approval store only through create-vend, list-live and consume requests to the dispatcher. The dispatcher fills workspace, conversation and requester (B-7). Create-vend carries only the B-5 fields and the action hash.
> 3. **r9 does not fire.** It fires if the hook gains any key beyond (a) and (b), serves more than one session, or the dispatcher accepts a request outside that closed set. R1 narrows: a compromised hook exposes one session's plaintext, not the service-role key, the pepper or other sessions.
> 4. **r3, re-screened.** The B-4 list gains `SOLEUR_EGRESS_CHAIN_DEAD` (`session`, `reason`) and `egress-chain-dead` (`session`, `last_ok_ms`, `pid_alive`, `stage`). The outcome is unchanged.
> 5. **Push discovery** (shapes in AC-L7) is a read for section 2 and r8.
> 6. **B-8 timing.** The store activity of AC-L10 is written in PR-3c. The rest of B-8 stays after B-2.
> 7. Section 5, section 6 and the triggers stand. A Superseded marker naming this section goes under each of: the section 2 hook row, R1, section 6 ground 1's "one process shared by the host's sessions", and Q-1's placement parenthesis. Q-1 is re-derived from section 2 and this section before it is referred.
