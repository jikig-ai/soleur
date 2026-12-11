---
title: "feat(egress): credential broker PR-3b2 (iron-proxy carrier) and PR-3c (B-1/B-11 stores) — chain plan"
issue: 11637
closes: none
status: draft
source: "Split from the PR-3b topology plan (PR-3b1 branch feat-credential-broker-pr3b-11637, PR #13848) per CTO F93."
requires_cpo_signoff: true
brand_survival_threshold: single-user incident
---

# Credential broker PR-3b2 and PR-3c — chain plan

> **Superseded for PR-3b2 by `knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3b2-iron-proxy-carrier-plan.md`; PR-3c moved to `knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3c-plan.md` on branch `feat-credential-broker-pr3c-11637` (draft PR #13948).** (2026-12-10, PR-3b2 Phase 0.)

These sections were planned together with PR-3b1 (the transport-neutral vend core, the iron-proxy adapter in process, and the
shared conformance table; PR #13848) and are committed here, on their own branch, so they are not archived when PR-3b1 ships
(CTO F93). PR-3b1's plan, rulings (`decision-challenges.md`, F1–F104) and ADR-325 amendment are the reference; the rulings
cited below by number live in `knowledge-base/project/specs/feat-credential-broker-pr3b-11637/decision-challenges.md` once
PR-3b1 merges.

Carried-forward obligations from PR-3b1's work phase: F103 (the adapter's silent `catch` must mirror to Sentry once the
gRPC server is wired) and the Host-header measurement on the real hook wire.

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

### PR-3c — B-1 and B-11 stores (after PR-3b2, before PR-4; CTO F30; not built by this plan)

A separate PR merged before PR-4 starts B-2. It lands the stores the PR-3b seam checks:

1. **B-1 lists:** the per-org list and the server-side Jikigai personnel list the session-start check reads; with them present the seam passes for listed sessions and still refuses when a list is absent or unreadable (P14).
2. **B-11 notice record store.**
3. **Data decisions for both** (P15): a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR) and a DSAR allowlist decision for each; the CLO names them in the B-8 register amendment (memo s7 B-8).


## Acceptance Criteria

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

