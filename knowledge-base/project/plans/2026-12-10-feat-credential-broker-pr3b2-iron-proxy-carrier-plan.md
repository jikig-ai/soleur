---
title: "feat(egress): credential broker PR-3b2 - the iron-proxy carrier (per-session chain, scoped mint, alerts), dark"
date: 2026-12-10
slug: feat-credential-broker-pr3b2-iron-proxy-carrier
branch: feat-credential-broker-pr3b2-11637
issue: 11637
type: feat
closes: none
priority: P1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Overview

PR-3b2 of the credential broker (#11637, epic #9842, ADR-325 Decision 1) builds the carrier that makes the sandboxed
agent's `git` and `gh` traffic to the four GitHub inject hosts actually reach the transport-neutral core merged in PR-3b1
(#13848, 87db69acd1): a per-session chain of session CA, CONNECT router, baked iron-proxy injector and a transform-hook
process, spawned beside the existing per-session egress forwarder, with a repository-scoped installation token delivered
only to the injector. It ships dark: the `credential-broker` flag stays off in dev and prd.

## Research Insights

### Premise Validation (Phase 0.6, 2026-12-10)

- **Issues and PRs.** #11637 open (this plan targets it, `Ref`, never `Closes`). #13848 (PR-3b1) merged as 87db69acd1;
  this branch is rebased on it. #13871 open, P2: blocks the flag-on, folded in here. #13872 (REST body on the card), #13887
  (import-walker consolidation, `SOLEUR-DEBT`) and #13931 (derive the last approval mutation arm from `DECLARED_TOTAL`) open;
  none is a blocker. #13857 is this branch's draft PR. #9842 (epic) open.
- **Collision pre-check.** `collision-precheck.sh 11637` reports only PR #13857 (this PR) and a foreign `test-all.sh`
  process owned by an unrelated worktree (`feat-one-shot-13751-...`); `13871` reports no PR. No live duplicate.
- **Cited symbols on `origin/main`.** Present: `generateInstallationToken` (`server/github-app.ts`, already takes
  `{permissions, repositories}` but returns only the token string), `createVendApprovalRequest`, `deriveApprovalHashKey`
  (`server/approval/hash-key.ts`), `WEB_EGRESS_ENV_DENY_CENSUS` (`server/agent-runner-sandbox-config.ts`),
  `decideSandboxNetworkAccess` (`server/sandbox-network-access.ts`, deny-all `gateway-unverified`), `resolveWebEgressStrict`,
  `parseConnectedRepo` (`server/github-repo-parse.ts`), `CanUseToolContext` (`server/permission-callback.ts`),
  `reportVendRefusal` (`server/credential-broker/vend-audit.ts`), the A-1 golden test
  (`test/credential-broker/a1-env-parity.test.ts`). **Absent (build, not fix):** `brokerLive`, the `chain-dead` reason, any
  production router, hook or injector module, an iron-proxy Dockerfile stage, the three Sentry rules, the
  `credential-vend-refused` runbook, a flag-off approve refusal (code, copy row, frame), an esbuild metafile anywhere.
- **Stale in the chain plan.** "Frame 26 of `credential-vend-approval.pen`" is frame `03 Approve refused - card out of date
  (reload)`; `26-...png` is its screenshot name. The signed A-5 pair the chain plan waits on already ran: mirror
  47706845678 (2026-12-06 21:55Z, `mirror-ghcr` + `mirror-zot` green) and verify 47725888587 (2026-12-07 00:58Z, about 3 h
  later, green), plus verify 47901194358 (2026-12-07 19:35Z); the provenance file does not record them yet. No new signing
  run is owed for A-5; PR-3b2 records the pair.
- **Merged-code deltas the chain plan predates** (the plan is a hypothesis where these differ): `MAX_REQUEST_TARGET_CHARS` is
  16 KiB (`egress-policy.ts`); header-named query keys and the upload-pack `Content-Type` are refused; the `_method` check has
  three readings with `decodePercentRunsLegacy` as the floor (CLO counsel C1, `classify.ts` `isMethodOverrideQuery`); git POST
  refusals are git-protocol 200 replies (CTO R1, T2); the adapter sends `modified_request` on every non-empty inject body (T1);
  `route()` sends a missing CONNECT target to the injector (F105), so the production router must refuse an unparseable head
  first; `handler.ts`'s catch is silent and must mirror to Sentry here (F103).

### Property List (Phase 0.6b)

1. **P1 routes.** With the flag on and the chain live, an entitled session's sandboxed `git`/`gh` request to one of the four
   inject hosts reaches the PR-3b1 core through iron-proxy and is forwarded, refused or held exactly as the core's verdict says.
2. **P2 custody.** The credential iron-proxy attaches is an installation token scoped to the session's repository allowlist;
   only the injector can read it (not the sandbox env or argv, the hook, the router, or the same-uid file tools).
3. **P3 parity.** With the flag off, unresolvable or the session unentitled, the session's env and process set are byte-equal
   to today (A-1).
4. **P4 fail closed.** No request leaves with a credential unless the hook decided `inject` (B-9); a dead chain refuses every
   inject-host request for the rest of the session and never respawns.
5. **P5 alerts.** Every alerted vend refusal, every chain death and every unshown-hash approve reaches the on-call inbox as a
   Sentry issue alert that cites a runbook.
6. **P6 off switch.** With the flag off, no vend approval can be approved on any surface, and the refusal says why.
7. **P7 logs.** Injector output carries no inject-host path, query or body into journald or Better Stack (B-3).
8. **P8 supply chain.** The injector binary in the image is the pinned digest, cosign-verified at build time.
9. **P9 no silent breakage.** Every GitHub read that works today and would be refused with the flag on is decided before the
   flag can go on (#13871): a read rule, or a refusal whose text names the cause.
10. **P10 legal record.** Memo section 15, AC-L13b, AC-L14b and AC-L15 match the shipped code, and the CLO re-screens the diff.

### Cut List (Phase 0.6b)

- ~~Scoped mint reuse of `generateInstallationToken`~~ (superseded by CTO G7): it returns only the string and caches per
  scope, which would share one token across sessions and defeat per-chain revoke. PR-3b2 adds one uncached
  `mintScopedInstallationToken` beside it with the AC-L15 readback; `generateInstallationToken` stays byte-equal (A-1).
- A new signing mirror dispatch: the pair already ran (above). Covered by recording it.
- A new emitter for `approval-vend-unshown`: `APPROVAL_OPS.vendUnshown` (`server/approval/ops.ts`) exists and fires from the
  decide route and `ws-handler.ts`; only the per-row fingerprint and the rule are new.
- A new emitter for `credential-vend-refused`: `reportVendRefusal` exists (tags `reason`, `subreason`, 10 min debounce).
- A new env golden test: `a1-env-parity.test.ts` exists; it is extended with the flag-on row.
- ~~Extending `egress-injector-spike.yml`~~ (superseded by CTO G11): the spike tests spike code that F79c superseded. A new
  `egress-chain-measure.yml` drives the production bundles and reuses the spike's `lib/` by path; no new pull credential.
- A new watchdog design: the ppid watchdog in `infra/egress-forwarder.mjs` (5 s `setInterval`) is ported, not reinvented.
- Already moot, not rebuilt: the `push-not-vended` fallback (AC-L7 admitted discovery), the `compareCommits` fast-forward
  fallback (F86), GraphQL read/write rules (F73: all GraphQL is `graphql-refused`).

### Relevant code (content anchors)

- **Core and adapter (PR-3b1):** `server/credential-broker/intercept.ts` (`createInterceptor`, decision order 1-5, the
  latch); `intercept-contract.ts` (`InterceptDeps extends VendDeps` + `readWebAccess`, `createVend`; `InterceptSession`
  `{binding, repositories, credentialStandIn?}`; adapter obligations 1-4); `server/egress-adapters/iron-proxy/handler.ts`
  (`handleTransformRequest`, `IRON_PROXY_CAPABILITIES` all true, silent catch F103), `route.ts` (`route()`), `translate.ts`
  (`fromTransformRequest`, no synthesized `Host`), `types.ts`, `transform.proto` (v0.56.0; `annotations` are trace-only).
- **Forwarder lifecycle:** `server/egress-forwarder.ts` (a `globalThis` `Map` registry, no class; `spawnEgressForwarder`,
  `teardownEgressForwarder`, `teardownEgressForwardersForWorkspace`, `isEgressForwarderLive`, `reapOrphanEgressForwarders`);
  spawn call `cc-dispatcher.ts` `realSdkQueryFactory` (`if (webEgressEntitled && mode.runRepoLifecycle)`); teardown calls in
  `handleCcCloseQuery`, the factory-throw path, `reResolveWarmWebEgress`, `app/api/workspace/web-egress/route.ts`; reaper from
  `server/index.ts` behind `SOLEUR_EGRESS_REAPER=1`; ppid watchdog in `infra/egress-forwarder.mjs`.
- **Env and arm:** `server/agent-env.ts` `buildAgentEnv` (`if (opts?.egressProxy)` sets the six proxy vars; `GIT_ASKPASS`,
  `GIT_INSTALLATION_TOKEN`, `GH_TOKEN`); `WEB_EGRESS_ENV_DENY_CENSUS` consumed in `buildAgentSandboxConfig`;
  `server/agent-runner-query-options.ts` (`egressProxy: args.webEgress`); `CanUseToolContext` (`sandboxNetworkEgress`,
  `webEgressGranted`, `webEgressRevoked`); `WEB_EGRESS_NO_PROXY`. The SDK's Sandbox Runtime reaches the host only through its
  in-netns proxy chained to `HTTP(S)_PROXY` (`server/egress-forwarder.ts` header).
- **Mint:** session mint `cc-dispatcher.ts` (`generateInstallationToken(effectiveInstallationId, { minRemainingMs:
  GH_TOKEN_MIN_LIFETIME_MS })`, 60 min, so every cold dispatch mints a fresh token and nothing refreshes mid-session);
  `apps/web-platform/infra/github-app-manifest.json` `default_permissions` (13 grants, `secrets:write` and
  `administration:write` among them, F94).
- **Flags:** `server/credential-broker/flag.ts` `resolveCredentialBrokerFlag` (no production caller; `dark-boundary.test.ts`
  pins that only this file names the flag); `server/approval/flag.ts` (approval-queue flag only).
- **Approval surfaces (AC-B16):** `server/approval/decide.ts` `decideApproval` (`DECIDE_OUTCOMES`, `AP409` -> 409 `stale`);
  `app/api/approvals/[id]/decide/route.ts`; `server/ws-handler.ts` `case "approval_decide"`; `server/approval/reattach.ts`
  `reemitLiveApprovals`; `app/(dashboard)/dashboard/approvals/[id]/page.tsx`; `components/approvals/approval-landing.tsx`
  (Approve unconditional); `components/chat/approval-request-card.tsx`.
- **Sentry:** `apps/web-platform/infra/sentry/issue-alerts.tf` (`resource "sentry_alert" "approval_key_unavailable"` is the
  sibling shape: `tagged_event` filters, `frequency_minutes`, `lifecycle { ignore_changes = [environment] }`);
  `alert-reference.json` (name-keyed, regenerated by the projection jq named in `scripts/sentry-alert-reference-gate.sh`, PR
  `plan_pr` job only); free `frequency_minutes` values include 8, 9, 49-59, 64-119 (resource-level grep, not a comment).
  `reportVendRefusal` sets no `feature`/`op` tag and no fingerprint; `warnSilentFallback`'s `SilentFallbackOptions`
  (`server/observability.ts`) has no `fingerprint` field.
- **Image:** `apps/web-platform/Dockerfile` stages `deps`, `builder`, `cli-tools`, `runner` (no iron-proxy stage);
  `Dockerfile` `esbuild server/resolve-sandbox-selector-cli.ts --bundle --packages=external` is the infra-`.mjs` precedent;
  `infra/egress-forwarder.mjs` is COPYed as written. `apps/web-platform/infra/iron-proxy-image.provenance.md` (digest
  `sha256:727da0cc...61ff`, `jikig-ai/iron-proxy:v0.56.0`); `test/infra/iron-proxy-image-pin.test.ts` Guard 3
  (`IRON_PROXY_ADAPTER_FILES`, `ALLOWED_PREFIXES`, `ALLOWED_FILES`, `IMAGE_REF`; cosign constants `COSIGN_IDENTITIES`,
  `COSIGN_ISSUER`, `TRUSTED_ROOT` are test-local); `infra/ci-deploy.sh` (`COSIGN_IDENTITY_REGEXP` admits only
  `reusable-release.yml`; `IMAGE_VERIFY_MODE` default `enforce`).
- **Spike to port:** `apps/web-platform/test/infra/egress-injector-spike/` (`connect-router.mjs`, `approval-hook.mjs`,
  `iron-proxy.config.tmpl.yaml`, `probes/session-up.sh`, `lib/bringup.sh`, `injector-spike-docker.test.sh`).
- **Logs:** `apps/web-platform/infra/vector.toml` (`app_container_journald`, `app_container_warn_filter` keeps level >= 40,
  then `pii_scrub_*`, sink `betterstack`); no child-process output scrubber exists (the forwarder logs stderr raw at debug).
- **C4:** `knowledge-base/engineering/architecture/diagrams/model.c4` (`egressForwarder` component; edges
  `platform.engine.claude -> platform.webapp.egressForwarder`, `-> platform.infra.egressGw`); `views.c4` GAP note (the
  forwarder and gateway are in no view).
- **Copy and design:** `knowledge-base/product/design/approvals/credential-vend-copy-deck.md` has a `chain-dead` Agent row
  and the `flag-off` agent row; no flag-off approve-refusal row and no `method-override` row.
  `knowledge-base/product/design/approvals/credential-vend-approval.pen` frames 01-06.

### CI-only suites that failed at PR-3b1 ready time (apply up front)

- `test/census-git-push-sites.test.ts`: a new `push` / `send-pack` / `receive-pack` literal under `server/**` must be added to
  `PUSH_TOKEN_SITES`; a new `gitWithInstallationAuth` call or import edge to `GIT_AUTH_SITES` / `TOKEN_FREE_IMPORTS`.
- ESLint test-dirs ratchet (`scripts/lint-ratchet-eslint-test-dirs.baseline.txt`, header-only): no unused non-`_` binding
  under `test/**`; findings are fixed, never baselined.
- `test/approval-guard1-mutation.test.sh`: `DECLARED_TOTAL` (432 at 87db69acd1), `MIN_MUTANTS`, `MIN_UNCONDITIONAL_CHECKS`
  move with any new mutant row; the `--rows` arms re-tile (runbook `ci-test-scripts-sharding.md` checklist item 6 names
  `MIN_CHECKS`/`MIN_KILLED`, which are not the file's variable names: follow the file; #13931).
- `test/repo-wide-suites.ts` + `repo-wide-containment.test.ts`: an app-local test that reads outside `apps/web-platform`
  (copy deck, plans, memo, provenance) joins `REPO_WIDE_SUITES`.
- `plugins/soleur/test/fixture-env-adoption.test.sh`: a test running a mutating `git` uses `git-fixture-env.sh`.
- Infra censuses that read `server/` but are not selected by `test-all --affected` for a `server/` diff
  (`cron-egress-firewall.test.sh` refused `codeload` under `server/` in PR-3b1).
- "Battery detector titles": no literal match in the repo; the nearest are `scripts/ci-draft-light.test.sh` titles and the
  `battery-ref-guard` suite. After any test rename, run both by name.
- Draft CI is light (`ci.yml` `draft-light`): `test-webplat`, `test-webplat-mutations`, `test-scripts`,
  `test-scripts-heavy`, `shard-totality-mutations` do not run on a light draft. The PR is marked ready after Phase 1's first
  green unit suites, not at the end.

### Institutional learnings applied

- `2026-11-09-an-egress-injector-plan-must-read-the-env-the-rpc-and-the-auth-scheme-before-the-topology.md`: prod
  `NO_PROXY` lists the GitHub hosts (they must leave it); git sends Basic `x-access-token:` via `GIT_ASKPASS`, so the
  whole `Authorization` header is replaced, never substituted; same-uid `Read`/`WebFetch` run outside bwrap (AC-L6 probes).
- `2026-12-10-a-census-over-the-server-tree-stayed-red-through-every-review-round-because-no-local-gate-selected-it.md` and
  `2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md`: read `gh pr checks`
  at the reviewed head; mark ready early.
- `2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md`: new fixtures and
  scripts trip `fixture-env-adoption`, `grep-q-pipe-guard`, `credential-persist-home-guard`.
- `2026-12-02-a-token-guard-spelled-outside-every-census-reproduced-the-9972-class-a-third-time.md`: key any new token
  variable on its subject (`*INSTALLATION_TOKEN`, `GH*_TOKEN`), so the bearer censuses see the broker token.
- `2026-12-06-key-custody-is-every-copy-not-the-disk.md`: enumerate every copy of the CA key, hook roots and token (tmpfs,
  env, argv, `/proc/<pid>/environ`, logs) against the adversary matrix.
- `2026-12-10-test-all-watchdog-simultaneous-death-race-and-snapshot-identity.md` and
  `2026-05-12-pgid-inheritance-and-bash-trap-defer-on-foreground-commands.md`: kill chain children by tracked pid and a
  process group the chain created itself; check identity before signalling (pid reuse).
- The 2026-06-01 silence-detector learning (`2026-06-01-silence-detector-needs-*-liveness-signal.md`): the chain watchdog
  lives in the dispatcher, outside the chain it watches.
- `2026-03-20-multistage-docker-build-esbuild-server-compilation.md`: the runner stage must not load `.ts` or a
  devDependency; diff the runner stage before and after.
- `2026-12-03-cosign-v3-camelcase-workflow-repo-stderr-and-dual-org-bridge.md`: probe cosign v3.1.1's stderr empirically
  before branching on it.
- `2026-12-05-sentry-refuses-frequency-as-trigger-empty-group-pages-every-event.md`: `event_frequency_count` as the only
  trigger is rejected; an empty trigger group pages every event.
- `2026-04-23-git-askpass-over-shell-helper-for-headless-auth.md`: a fixed-body askpass; the placeholder never reaches argv.

### Stack skills and community discovery

- Stack skills: `soleur:typescript-node` (tsconfig), `soleur:nextjs-react` (`apps/web-platform` is Next.js; AC-B16 edits a
  page and two components).
- Functional overlap (`soleur:engineering:discovery:functional-discovery`, 2026-12-10): no registry match; nothing installed.

### External research decision

Skipped as a separate fan-out: the high-risk external facts are iron-proxy v0.56.0 behaviour (vendored proto and the measured
spike config are the source; Context7 has no iron-proxy entry) and GitHub's installation-token API (already called by
`github-app.ts`). Unverified carrier facts are measured in the CI row (Phase 6), never assumed.

## Research Reconciliation - Spec vs. Codebase

The chain plan (`2026-12-09-feat-credential-broker-pr3b2-chain-plan.md`) predates PR-3b1's merge. Where it and the merged
code or a later ruling differ, this plan follows the code and the ruling (CTO G12).

| Chain-plan claim | Reality (merged code or ruling) | This plan |
|---|---|---|
| The hook ports `policy.mjs` / `approval-hook.mjs` | F66/F73/F79c: the hook runs PR-3b1's core through `handler.ts`; the spike files are superseded | `main.ts` wraps `handleTransformRequest`; nothing is ported from the spike's policy |
| The raw-request classifier, push discovery, GraphQL refusal and body cap are build items | Shipped in PR-3b1, wider than written (header-named query keys, three `_method` readings with the `decodePercentRunsLegacy` floor, 16 KiB target cap, upload-pack `Content-Type` once) | Measured on the wire only (Phase 10) |
| "A closed set of three typed requests" over the socketpair | `InterceptDeps` + `VendDeps` need five calls; AC-L3 puts Sentry outside the hook | G13's closed, versioned set |
| `generateInstallationToken` gains the AC-L15 readback | It returns only the string and caches per scope | New uncached `mintScopedInstallationToken` (G7) |
| The measurement extends `egress-injector-spike.yml` | The spike exercises superseded code | New `egress-chain-measure.yml` (G11) |
| Secrets rules by host and method | iron-proxy rules also take `paths` (`hostmatch/rule.go`) | Path-scoped per repository, two spellings (G16) |
| AC-B10b: `chain-dead` reaches git as `text/plain` on every leg | A refusal before TLS carries no core-rendered body; the spike router sends `Content-Length: 0` | Router 503 with a best-effort `text/plain` body, plus the F1 notice ruling |
| AC-B2: the arm denies after the chain dies | The SDK caches a per-host allow for the CLI session (`sandbox-network-access.ts` header) | Kept as defence in depth; the router and B-9 are load-bearing (G15) |
| Spike `max_request_body_bytes: 3145728` | Equal to the cap, so a cap-sized body cannot be told from a cut one (F71) | Render `VEND_BODY_CAP_BYTES + 1` |
| Translate passes the header map as-is | Go moves `Host` to `req.Host`; the core needs a `Host` header | Synthesize `Host` only when absent (G8) |
| `credential-vend-refused` fingerprint per reason, subreason "starting `rpc_error`" | No `sw` match is proven in this repo; throttling is per issue | Fingerprint per (reason, subreason); enumerated `in` list (G9) |
| "Frame 26" of the approval `.pen` | Frame `03`; `26-...png` is its screenshot | Frame 03 is the AC-B16 base |
| Decision-challenges at `specs/feat-credential-broker-pr3b-11637/` | Archived at `specs/archive/20261210-132822-feat-credential-broker-pr3b-11637/` | Cited at the archived path |
| `vend-agent-text.test.ts` asserts `chain-dead` absent | The reason lands here with its emitter | The assertion flips in Phase 5 |

## Problem Statement

PR-3b1 merged a core that decides every request to the four GitHub inject hosts, and an iron-proxy adapter that speaks the
transform hook's protocol. Nothing runs them. The sandboxed agent still reaches GitHub with the session's unscoped
installation token in its own environment (`GH_TOKEN`, `GIT_INSTALLATION_TOKEN`), through the forwarder, with the GitHub hosts
in `NO_PROXY`. Until a per-session chain carries the agent's traffic through the core, with a token the agent cannot read,
the broker's custody and approval properties (P1-P4) exist only in unit tests. #13871 also found reads that work today and
would break when the flag goes on; each needs a decided outcome before the flag can go on.

## Proposed Solution

For a session where the broker flag is on, web egress is entitled, the B-1 seam admits the session (it refuses every session
until PR-3c) and the scoped mint succeeds, the dispatcher spawns one chain at cold dispatch:

```text
sandboxed git/gh
  -> SDK Sandbox Runtime in-netns proxy
  -> CONNECT router (HTTP(S)_PROXY; per-session inbound credential)
       inject host :443 -> iron-proxy injector (tunnel_listen; router-only credential)
                              transforms: grpc hook -> allowlist -> secrets (path-scoped, Authorization replaced)
                              hook: mTLS over a per-session unix socket -> core (intercept.ts) -> socketpair -> dispatcher
                              upstream_proxy -> forwarder -> egress gateway -> GitHub
       any other host     -> forwarder (forwarder credential, held only by the router) -> egress gateway
```

- **Dispatcher side** (`server/egress-chain.ts`): CA and root minting, the scoped mint, config rendering, spawn, the
  socketpair handler (G13), the watchdog, `markChainDead`, dispose and revoke, the reaper, and the registry.
- **Hook process** (`infra/egress-hook.mjs`, built from `server/egress-adapters/iron-proxy/main.ts`): the core plus the
  adapter; every core dependency is a socketpair request; no Sentry, no service-role key, no token.
- **Router process** (`infra/egress-router.mjs`, from `router.ts` + `router-main.ts`): parses the CONNECT head, refuses an
  unparseable one, checks the inbound credential, routes by `route.ts`, answers 503 on a dead chain.
- **Injector**: the iron-proxy v0.56.0 binary baked from the pinned, cosign-verified digest into `/app/bin/egress-injector`.
- **Env** (`buildAgentEnv`, flag-on row only): `HTTP(S)_PROXY` = the router; the four inject hosts leave `NO_PROXY`;
  `NODE_EXTRA_CA_CERTS` and `GIT_SSL_CAINFO` = the session CA certificate; `GH_TOKEN` / `GIT_INSTALLATION_TOKEN` carry the
  placeholder stand-in (the fixed-body askpass), wired as `InterceptSession.credentialStandIn` (F95).
- **Alerts**: three Sentry issue alerts beside their emitters (G9), one runbook.
- **Off switch on the human side (AC-B16)**: a vend approve is refused with `broker_off` on every surface while the flag is off
  for the row's workspace (G10).
- **#13871**: refusal sets unchanged; three agent texts that name the cause (G1-G3).
- **Cause notice (F1)**: a fail-open PostToolUse(Bash) hook in the dispatcher, registered only when a chain was attempted,
  injects the chain's terminal cause (`chain-dead`, `web-off`, `flag-off`, `refused`) once per chain generation.

With the flag off, unresolvable or the session unentitled, the session's env and process set are byte-equal to today
(A-1). With the flag on but no chain (B-1 refusing - every session until PR-3c - an empty scope, a failed scoped mint or a
failed spawn), the session takes today's mint-failed posture exactly: no GitHub credential in the sandbox and sandbox GitHub
egress closed, never the unscoped token (CTO F2, counsel AC-L15); the dispatcher-side platform tools keep working, and the
agent gets one `refused` notice (F1).

## Technical Approach

### Implementation Phases

One PR, one merge hold, eleven ordered phases (CTO G4) plus the Phase 1.5 premise probe (advisor, CTO F6). Each phase starts with its failing tests (cq-write-failing-tests-before),
then the code, then the phase's affected suites by name. The PR is marked ready after Phase 2's unit suites are green, so CI's
full battery (`test-webplat`, `test-webplat-mutations`, `test-scripts`, `test-scripts-heavy`, `shard-totality-mutations`)
runs on every later push. **Marking ready does not arm auto-merge**: the merge hold (Operator Holds) overrides
`wg-after-marking-a-pr-ready-run-gh-pr-merge` for this PR, and `gh pr merge --auto` is not run until the operator's typed go.
No local full battery and no `npm ci` under load: node_modules is hard-linked from a worktree with the same
`package-lock.json`.

**Phase 0 - Preconditions (blocking ship item).** Before PR-3b2 ships, the chain plan's PR-3c section is committed as its own
plan on a new branch `feat-credential-broker-pr3c-11637` cut from `main`, with a draft PR whose body says `Ref #11637`
(the F93 precedent: `archive-kb` archives every plan this branch adds or modifies, so the PR-3c text must not live only
here). The chain plan gets a one-line "Superseded for PR-3b2 by `2026-12-10-...-carrier-plan.md`; PR-3c moved to
`<new path>`" note. The pre-flag-on follow-up issue is #13946 (filed at plan time, milestoned with #13871: obligations 9 and 11, ruled
flag-on conditions by CLO L2; the G1(b) uncredentialed-read verdict; the G2 LFS download rule; FR-S2 if no dev credential;
the CPO P-h public-clone regression).

**Phase 1 - Bake, pin, A-5 record.**
- Tests first: `test/infra/iron-proxy-image-pin.test.ts` gains the Dockerfile stage rows (stage pulls `IMAGE_REF` by digest
  from zot, cosign-verifies with the test's `COSIGN_IDENTITIES`/`COSIGN_ISSUER`/`TRUSTED_ROOT`, copies only the binary to
  `/app/bin/egress-injector`, runner stage gains no other file from it); Guard 5 rows.
- Code: an `iron-proxy` stage in `apps/web-platform/Dockerfile`; `iron-proxy-image.provenance.md` records runs
  47706845678, 47725888587 and 47901194358 in the fields the CLO names (L4).
- Also: the restore-refuses-unsigned test with the restore pin set named (AC-L8, obligation 7); the spawn-path and
  no-`warn`-config tests (AC-L9); the dependency-review addenda for obligations 9, 10 and 11
  (`knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`, CLO L2/L7); the image-pin test's Guard 3
  admits exactly the new files (AC-L16).
- Check: diff the runner stage before and after (the multistage-esbuild learning); `cron-egress-firewall.test.sh` and the
  inject-host census by name.

**Phase 1.5 - Premise probe (advisor consult; CTO F6).** Before any code builds on iron-proxy behaviour, the first slice of
`.github/workflows/egress-chain-measure.yml` runs the bare baked injector (the Phase 1 digest) with a test-only stub gRPC hook
and real `git` and `gh` traffic against a stub upstream, on every push of the draft PR (its own `pull_request` paths, not the
draft-light battery). Rows: hook RPC error and timeout, plus a never-answering stub (no credentialed request upstream;
record the client-observed outcome and duration, since iron-proxy sets no deadline); the status the caller returns on a
transform error (502 expected, unverified); REJECT with status 0 gives 403; `modified_request` drops any omitted header;
cut at `VEND_BODY_CAP_BYTES + 1`; `Host` vs `req.Host` inside a tunnel (G8); the URIs `git` and `gh` actually emit, saved as
the fixture `apps/web-platform/test/infra/egress-chain/measured-uris.json`; secrets `paths` semantics on the real binary
(case, trailing `/*`, decoded path; G16); `type: file` re-read (G7); no secrets stage on the forwarder (ADR-325 item 4).
**Fallbacks, decided now:** hook failure that forwards with a credential -> PR-3b2 merges with chain spawn refused by a
constant (besides B-1) and B-9 reopens as an ADR-325 item (F6); `Host` present in the header map -> G8's synthesis never
fires, no change; a URI spelling the G16 globs miss -> regenerate from the fixture through `secretsPathRules` (F7), or flip
G16 to host-only if a third repository spelling appears; `type: file` not re-read -> no change (G7 already never refreshes).
Phases 3-5 start only after this probe is green or its fallback is applied.

**Phase 2 - Scoped mint and session scope.**
- Tests first: `test/github-app-scoped-mint.test.ts` (fails closed on `repository_selection !== "selected"`, on any repo
  outside the allowlist, on any permission above `BROKER_TOKEN_PERMISSIONS`, on an empty allowlist; never reads or writes
  `tokenCache`; returns `{token, expiresAt, repositorySelection, repositories, permissions}`); `session-scope.test.ts` rows
  for `tokenRepositoryNames` and the frozen `BROKER_TOKEN_PERMISSIONS` map (the F4 ruling); a manifest test that the map is
  a subset of `infra/github-app-manifest.json` `default_permissions`; `a1-env-parity.test.ts` unchanged and green.
- Code: `mintScopedInstallationToken` in `server/github-app.ts`; `revokeInstallationToken` (best-effort
  `DELETE /installation/token`, Sentry on failure); `session-scope.ts` extension. `generateInstallationToken` byte-equal.
- Mark the PR ready after this phase's suites are green (no auto-merge).

**Phase 3 - Socketpair protocol, hook entry, build script, closure scan.**
- Tests first: `test/egress-adapters/iron-proxy/socketpair-protocol.test.ts` (each G13 message validates; an unknown type, an
  extra field or a schema miss closes the channel and the dispatcher marks the chain dead; `createVend` carries only
  `{kind, host, fields, bodyBytes}`; `audit.*` re-validated by `safeVendFields`; `fault{op}` carries no error text);
  `test/egress-adapters/iron-proxy/hook-closure.test.ts` (AC-L13b: esbuild with `metafile: true, write: false` from the same
  options object the script exports; walks `metafile.inputs`; fails on any input under `server/` outside
  `server/credential-broker/`, `server/egress-adapters/iron-proxy/` and the named pure helpers, on `github-app.ts`,
  `observability.ts`, `@sentry/*`, `supabase`, `flagsmith`; a Dockerfile-pins-the-script row); `handler.test.ts` row for F103
  (the catch sends `fault{op: "handler-catch"}`).
- Code: `server/egress-adapters/iron-proxy/socketpair.ts` (the message schemas, shared by both sides; no transport type in
  `server/credential-broker/`), `main.ts` (gRPC server over mTLS on the per-session socket; the proto descriptor embedded at
  build time), `scripts/build-egress-bundles.mjs`, Dockerfile builder-stage call; `.gitignore` for the built `infra/*.mjs`
  if they are build outputs (the forwarder's `.mjs` is committed source; the new ones are not).

**Phase 4 - Router.**
- Tests first: `test/egress-adapters/iron-proxy/router.test.ts` (unparseable head 400/405 before the 407 check, F105; 407
  without the inbound credential; inject host :443 to `tunnel_listen` with the router-only credential; any other host or port
  chained to the forwarder with the forwarder credential; no fallback route for an inject host; dead chain -> 503 with the
  `chain-dead` text as `text/plain`; the forwarder credential never appears in a reply).
- Code: `router.ts` (reuses `route.ts`), `router-main.ts`.

**Phase 5 - Chain lifecycle (`server/egress-chain.ts`).**
- Tests first: `test/egress-chain.test.ts`: spawn order (dir, CA, roots, mint, render, injector, hook, router, handshake,
  probe) and fail-closed at each step with nothing left behind; statfs not tmpfs -> no spawn; dir 0700, files 0600; config
  renders `max_request_body_bytes = VEND_BODY_CAP_BYTES + 1`, transforms in the order grpc -> allowlist -> secrets, secrets
  rules rendered only from `secretsPathRules` (F7; its own test drives every URI in `measured-uris.json` through iron-proxy's
  match semantics: each allowlisted URI matches, each off-allowlist or no-repository URI matches none), CA name constraints and every host set from `inject-hosts.ts` (Guard 6);
  `disposeEgressChain` idempotent and generation-guarded, revokes the token, removes the dir, kills by tracked pid and the
  chain's own process group after an identity check; watchdog (G6) marks dead on probe timeout, any child exit, or
  `expiresAt - 60s`, and never respawns; F3 rows (dispose sets `state = "disposing"` and the cause before any signal;
  web-off gives zero chain-dead and one notice; a live crash gives exactly one; dispose racing exit gives zero; the tombstone
  holds no secret); `chain-refused` op rows (stage in {b1-refused, scope-empty, mint-failed, spawn-failed});
  `test/egress-chain-teardown-sites.test.ts` enumerates every teardown call site and asserts each reaches
  `disposeEgressChain` (Guard 11); reaper rows (`/proc` cmdline match on the constant spawn paths; unregistered dirs removed,
  token revoked first). `vend-agent-text.test.ts`'s `chain-dead` absence assertion flips to a presence row.
- Code: `server/egress-chain.ts`; `teardownEgressForwarder` calls `disposeEgressChain` first; `reapOrphanEgressForwarders`
  calls `reapOrphanEgressChains()`; `chain-dead` joins `VEND_REASONS` (three-pattern grep, cq-union-widening-grep-three-patterns).

**Phase 6 - Env, flag, arm, `brokerLive`, B-1 seam, B-3 scrub.**
- Tests first: `a1-env-parity.test.ts` gains the flag-on row (the changed-env set exactly: router `HTTP(S)_PROXY`, the four
  hosts out of `NO_PROXY`, `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`, the placeholder askpass set) and the F2 rows
  (B-1 refused, scope empty, mint failed, spawn failed: the existing mint-failed env shape, `ghToken` undefined,
  `brokerLive` false, `generateInstallationToken` called zero times, `mintScopedInstallationToken` at most once); the flag is
  read exactly once, at the spawn site, and zero times during option build; the F1 notice hook rows in
  `agent-runner-query-options.test.ts` (flag off: no extra PostToolUse entry; live chain: nothing injected; dead chain: one
  injection across two Bash calls; a throw: no output); F5 warm re-resolve rows (off to on: zero spawns, identical env; on
  to off: dispose with cause `flag-off`, one notice, zero chain-dead); `agent-runner-sandbox-config` census rows for the chain dir in `denyRead`; the B-1 seam test (production
  seam refuses every session; the CI stub is unreachable from production, Guard 12); B-3 scrub test (injector stdout/stderr
  passes through a line scrubber that drops path, query and body before the dispatcher logs it; no raw child output at any
  level).
- Code: `cc-dispatcher.ts` `realSdkQueryFactory` call site (`brokerLive` = flag on AND entitled AND B-1 admits AND chain
  live), `agent-env.ts` flag-on row, `agent-runner-query-options.ts` (`brokerLive` plumbing, the F1 notice hook), `server/egress-chain-notice-hook.ts`,
  `server/credential-broker/b1-seam.ts`, the scrubber in `egress-chain.ts`.

**Phase 7 - Sentry emitters, rules, runbook.**
- Tests first: three op-contract tests (`test/sentry-credential-vend-refused-alert-op-contract.test.ts`,
  `test/sentry-egress-chain-dead-alert-op-contract.test.ts`, `test/sentry-approval-vend-unshown-alert-op-contract.test.ts`)
  binding each emitter's tags and fingerprint to its rule; Guard 3 rows (`VEND_RPC_CODES` generates the (b1) `in` list);
  `observability.test.ts` row for the optional `fingerprint`; cross-consumer grep of every `SilentFallbackOptions`
  construction (hr-type-widening-cross-consumer-grep).
- Code: `vend-audit.ts` fingerprint; `observability.ts` `fingerprint?`; `approval/ops.ts` `fingerprintBy`;
  `markChainDead` in `egress-chain.ts`; `issue-alerts.tf` three resources (49, 50, 51) and the header count;
  `alert-reference.json` regenerated by the gate's projection jq; runbook
  `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` (one section per alert, Sentry-only triage,
  no SSH step).

**Phase 8 - AC-B16 (flag-off approve).**
- Precondition: the `.pen` frame (CPO P-f) is drawn by `soleur:product:design:ux-design-lead` from frame 03 before any
  `components/**` edit, and the copy-deck rows land in the same commit as the strings.
- Tests first: `decide.test.ts` rows (vend approve with flag off -> `broker_off` 403 before the RPC; flag read failure ->
  `broker_off` + `vendFlagReadFailed`; non-vend approve unaffected; deny and revoke ungated; not-found keeps 404); route and
  WS rows; `reattach.test.ts` (vend rows skipped with the flag off; zero flag reads with no live vend row); landing render
  test (Approve absent when `canApprove` is false; Deny present); `DECIDE_OUTCOMES` three-pattern grep.
- Code: `decide.ts` (`vendGate` required parameter), `app/api/approvals/[id]/decide/route.ts`, `ws-handler.ts`
  `case "approval_decide"`, `reattach.ts`, `app/(dashboard)/dashboard/approvals/[id]/page.tsx`,
  `components/approvals/approval-landing.tsx`, `components/chat/approval-request-card.tsx` (the `broker_off` copy), copy deck.

**Phase 9 - #13871 text folds.**
- Tests first: `vend-agent-text.test.ts` rows for `no-repository`, the `method-override` read and write texts and the
  read-specific `unclassified` text (exact strings from the copy deck; no request byte interpolated);
  `intercept.test.ts` row that every refusal's `textCtx` carries `read` from `st.method`; conformance rows (both harnesses)
  for `/user`, `/search/code?q=payment_method`, `/repos/o/r/archive/main.tar.gz`; `SUBREASONS` three-pattern grep.
- Code: `vend-agent-text.ts`, `intercept-contract.ts` (`VendAgentTextContext.read?`), `intercept.ts` `textCtx`,
  `classify.ts` (the `unresolved` route returns subreason `no-repository`; the refusal set is unchanged), copy deck.

**Phase 10 - CI measurement.**
- `.github/workflows/egress-chain-measure.yml` and `apps/web-platform/test/infra/egress-chain/measure.test.sh` (G11): the
  digest-equals-Dockerfile-pin test; rows AC-B3, AC-L5b, AC-L6, AC-B11, recorded `TransformRequestRequest`, Host mismatch in a
  tunnel, no secrets stage on the forwarder, C15, F95, cut at cap + 1, `modified_request` echo, gRPC error and timeout,
  `type: file` re-read, `paths` scoping, per-chain RSS, and the CPO P-c route rows (`gh api repos/{o}/{r}/tarball/<ref>` and
  `gh release download` against an own repository, each through its redirect hop; a failing row removes its sentence from
  the read `unclassified` text before merge). The green run on the reviewed head is cited in the PR body.
- FR-S2 once against the dev GitHub App installation with a real scoped token (CLO L9 conditions), recorded in the PR body;
  if no dev credential is reachable by automation, it moves to the follow-up issue.

**Phase 11 - ADR, C4, memo, legal record.**
- ADR-325 amendment; C4 edits; memo section 15 with the CLO's final text and the `addendum_2026_12_05` frontmatter key;
  the PR body's "Does not carry to Cloudflare" list (AC-L14b); `c4-code-syntax`, `c4-render`, `c4-count-parity` by name.
- Then the CLO's L-i diff re-screen on the reviewed head, then the merge block (Operator Holds).

### Files to Create

- `apps/web-platform/server/egress-chain.ts`
- `apps/web-platform/server/credential-broker/b1-seam.ts`
- `apps/web-platform/server/egress-chain-notice-hook.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/main.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/router.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/router-main.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/socketpair.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/secrets-paths.ts`
- `apps/web-platform/test/egress-adapters/iron-proxy/secrets-paths.test.ts`
- `apps/web-platform/test/infra/egress-chain/measured-uris.json` (Phase 1.5 fixture)
- `apps/web-platform/scripts/build-egress-bundles.mjs`
- `.github/workflows/egress-chain-measure.yml`
- `apps/web-platform/test/infra/egress-chain/measure.test.sh`
- `apps/web-platform/test/egress-chain.test.ts`
- `apps/web-platform/test/egress-chain-teardown-sites.test.ts`
- `apps/web-platform/test/github-app-scoped-mint.test.ts`
- `apps/web-platform/test/egress-adapters/iron-proxy/router.test.ts`
- `apps/web-platform/test/egress-adapters/iron-proxy/socketpair-protocol.test.ts`
- `apps/web-platform/test/egress-adapters/iron-proxy/hook-closure.test.ts`
- `apps/web-platform/test/sentry-credential-vend-refused-alert-op-contract.test.ts`
- `apps/web-platform/test/sentry-egress-chain-dead-alert-op-contract.test.ts`
- `apps/web-platform/test/sentry-approval-vend-unshown-alert-op-contract.test.ts`
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md` (written by the CLO at the L-i re-screen)
- `knowledge-base/project/plans/<date>-feat-credential-broker-pr3c-plan.md` (on the PR-3c branch, Phase 0)

### Files to Edit

- `apps/web-platform/Dockerfile` (iron-proxy stage; builder calls the bundle script; runner COPYs the binary and two bundles)
- `apps/web-platform/infra/iron-proxy-image.provenance.md`
- `apps/web-platform/server/github-app.ts`
- `apps/web-platform/server/credential-broker/session-scope.ts`
- `apps/web-platform/server/credential-broker/intercept.ts`, `intercept-contract.ts`, `classify.ts`, `vend-agent-text.ts`,
  `vend-audit.ts`, `vend-audit-keys.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/handler.ts` (F103 fault notice), `translate.ts` (G8)
- `apps/web-platform/server/egress-forwarder.ts` (`teardownEgressForwarder` and the reaper call into the chain module only)
- `apps/web-platform/server/cc-dispatcher.ts` (call sites only)
- `apps/web-platform/server/agent-env.ts`, `agent-runner-sandbox-config.ts`, `agent-runner-query-options.ts`
- `apps/web-platform/server/observability.ts` (`fingerprint?`)
- `apps/web-platform/server/approval/decide.ts`, `reattach.ts`, `ops.ts`
- `apps/web-platform/server/ws-handler.ts` (`case "approval_decide"` only)
- `apps/web-platform/app/api/approvals/[id]/decide/route.ts`
- `apps/web-platform/app/(dashboard)/dashboard/approvals/[id]/page.tsx`
- `apps/web-platform/components/approvals/approval-landing.tsx`, `components/chat/approval-request-card.tsx`
- `apps/web-platform/infra/sentry/issue-alerts.tf`, `apps/web-platform/infra/sentry/alert-reference.json`
- `apps/web-platform/test/credential-broker/a1-env-parity.test.ts`, `vend-agent-text.test.ts`, `intercept.test.ts`,
  `conformance/cases.ts`, `test/infra/iron-proxy-image-pin.test.ts`, `test/egress-adapters/iron-proxy/handler.test.ts`,
  `translate.test.ts`, the approval decide/reattach/landing tests, `test/approval-guard1-mutation.test.sh`
  (`DECLARED_TOTAL` and arms, if a mutant row is added), `test/repo-wide-suites.ts` (tests that read the copy deck, memo or
  provenance), `test/census-git-push-sites.test.ts` (only if a push literal is added)
- `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`, `credential-vend-approval.pen` (ux-design-lead)
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (section 14 item 3 note, section 15, frontmatter)
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` (dated addenda under obligations 2 if needed, 9, 10, 11)
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`
- `knowledge-base/project/plans/2026-12-09-feat-credential-broker-pr3b2-chain-plan.md` (supersession note only)

## Alternatives Considered

| Alternative | Why not |
|---|---|
| Split PR-3b2 into carrier and infra PRs | Changes the operator's single merge hold and doubles the CLO re-screen (G4) |
| Forward off-allowlist reads uncredentialed now (G1 b) | Feasible via path-scoped secrets, but forwards more than today; a second CLO subject ahead of PR-3c, which already blocks users |
| Narrow the `_method` refusal to keys on GET/HEAD | Refuses less; reopens counsel C1 and C2 (G3) |
| Widen `generateInstallationToken` with the readback | Touches A-1; its cache shares one token across sessions (G7) |
| Router terminates TLS to deliver `chain-dead` | Puts the CA key in an agent-facing process (G14) |
| Router merged into the hook process | An agent-facing parser beside the action-hash subkey (G5) |
| `--packages=external` with gRPC as dependencies | Promotes devDependencies into the runner image; the closure scan would not see the shipped bytes (G5) |
| `duplicateHeaders: false` | Drops conformance rows 18b, 39f, 40b, 44f, including a second `Authorization` carrying the stand-in (G8) |
| 409 for the flag-off approve | 409 already means `stale` to clients (G10) |
| Respawn a dead chain | The sandbox env is fixed at CLI start; a respawned chain would need a new CA the CLI does not trust (G6) |

## User-Brand Impact

**If this lands broken, the user experiences:** while dark, nothing - no session gets a chain until PR-3c and the flag flip.
If the dark boundary leaks, an agent's `git push` or `gh` call is refused with a text that names a cause, or (worst case) a
request leaves with a token scoped wider than the session's repositories.
**If this leaks, the user's workflow is exposed via:** the scoped installation token reaching the sandbox, the hook or the
logs (custody, P2); a credential attached to a request the core did not decide (`inject` only, B-9); request paths or
bodies in journald or Better Stack (B-3).
**Brand-survival threshold:** `single-user incident`. One user's repository written with the Owner's access without an
approval, or one token readable by an agent, is a trust failure for the whole approval product.

**#13871 outcomes, stated for the user:** with the flag on, reads of other repositories, of public repositories and of
GitHub dependencies (`npm install github:...`) stay refused with text that says why; `/user`, `/search` and
`/rate_limit` get their own `no-repository` text; `gh search code payment_method` and any read carrying `_method` stays
refused with text naming `_method`; archive, release-asset and LFS downloads get text naming the allowed route. Each is
decided before the flag can go on (#13871 stays open as a flag-on condition).

**Other user-visible outcomes recorded (CPO P-e, P-h):**
- With the broker off, vend cards leave the chat on reload; deny and revoke stay available from the inbox. A card already on
  screen keeps its approved text until reload.
- With the flag on and the chain refused (every session until PR-3c), a public `git clone` from the sandbox fails, which
  works with the flag off; the agent is told once and uses the platform tools. Flag-on precondition, tracked beside #13871.

requires_cpo_signoff: true

## Observability

```yaml
liveness_signal:
  what: per-chain watchdog probe over the socketpair (dispatcher -> hook `probe`, hook answers), in-surface; plus the egress-chain-dead Sentry issue on any miss
  cadence: every 5 s per live chain; dead after 3 consecutive misses or any child exit or token expiry minus 60 s
  alert_target: Sentry issue alert egress-chain-dead (frequency_minutes 51) -> on-call email route of the existing issue alerts
  configured_in: apps/web-platform/server/egress-chain.ts (watchdog, markChainDead); apps/web-platform/infra/sentry/issue-alerts.tf
error_reporting:
  destination: Sentry (reportSilentFallback / warnSilentFallback / reportVendRefusal, dispatcher process only; the hook has no Sentry and sends audit and fault notices over the socketpair)
  fail_loud: true
failure_modes:
  - mode: hook, injector or router process exits or stops answering
    detection: in-surface watchdog probe; event fields session(conversationId in extra), last_ok_ms, pid_alive, stage (probe-timeout | hook-exit | injector-exit | router-exit | token-expiry) discriminate which process and why in one event
    alert_route: egress-chain-dead issue alert, fingerprint [egress-chain-dead, stage]
  - mode: flag on but no chain (B-1 refused, empty scope, scoped mint fails closed, spawn fails)
    detection: reportSilentFallback feature egress-chain op chain-refused, tag stage (b1-refused | scope-empty | mint-failed | spawn-failed), ids in extra; the session takes the mint-failed posture (F2)
    alert_route: Sentry issue; no rule while B-1 refuses every chain (CTO F2), the mint-failed/spawn-failed rule lands with PR-3c
  - mode: vend refused for an alerted reason (approval-unavailable, internal, consume-failed rpc_error*/unknown, flag-off read-failed)
    detection: reportVendRefusal dispatcher-side from the hook's audit.refused notice, fingerprint [credential-vend-refused, reason, subreason]
    alert_route: credential-vend-refused issue alert (frequency_minutes 49, four disjoint filter groups)
  - mode: approve carries a hash the user was not shown
    detection: APPROVAL_OPS.vendUnshown via warnSilentFallback, fingerprint [approval-vend-unshown, approvalId]
    alert_route: approval-vend-unshown issue alert (frequency_minutes 50)
  - mode: handler catch inside the hook (F103)
    detection: fault{op: handler-catch} notice -> reportSilentFallback dispatcher-side
    alert_route: Sentry issue under feature egress-chain
  - mode: token revoke fails at dispose or reap
    detection: reportSilentFallback op token-revoke-failed
    alert_route: Sentry issue (the token still expires within 60 min)
  - mode: flag read fails at approve (AC-B16)
    detection: APPROVAL_OPS.vendFlagReadFailed
    alert_route: credential-vend-refused group (c) does not cover it; Sentry issue under feature approval-queue
logs:
  where: dispatcher pino logs -> journald -> vector (app_container_journald, pii_scrub_*) -> Better Stack; injector output only after the B-3 line scrubber
  retention: Better Stack source retention (unchanged); Sentry project retention (unchanged)
discoverability_test:
  command: jq -r 'has("credential-vend-refused") and has("approval-vend-unshown") and has("egress-chain-dead")' apps/web-platform/infra/sentry/alert-reference.json
  expected_output: "true"
```

## Task Design

```yaml
tasks:
  - task: egress-chain-measure (GitHub Actions workflow)
    trigger: pull_request on its paths (the bundles, egress-chain.ts, the adapter, the Dockerfile iron-proxy stage, the spike lib/) and workflow_dispatch
    services: reads the repo at the PR head and the pinned iron-proxy digest from docker.io anonymously; writes only the job log (decoy credentials, no secrets, contents read)
    next: nothing; the green run on the reviewed head is cited in the PR body
    human_reentry: re-run or cancel from the Actions UI; workflow_dispatch on a branch
    dedupe: one run per head SHA by the pull_request event; the job is read-only and idempotent, and its output is keyed on the head SHA cited in the PR body
    source_dedupe: not a ticket source
  - task: egress-chain watchdog (in-process setInterval per live chain)
    trigger: every 5 s while the chain is registered
    services: reads the chain registry entry and the hook's probe answer over the socketpair; writes the chain state and one egress-chain-dead Sentry event
    next: markChainDead -> the router answers 503 and the hook refuses; nothing respawns
    human_reentry: the user starts a new conversation (new chain at the next cold dispatch); teardown sites stop it
    dedupe: markChainDead is a one-way state transition guarded by the chain generation; a second miss on a dead chain emits nothing
    source_dedupe: not a ticket source
```

## Encryption Posture

```yaml
at_rest:
  - store: per-session chain directory (session CA key and cert, leaf keys, hook server and client root keys, the hook client key, the injector's secrets file holding the scoped installation token, the rendered iron-proxy config, the router-only injector credential); the registry tombstone left after dispose holds no secret (CTO F3), tmpfs in the app container, outside every sandbox mount
    mechanism: plaintext-exception
    evidence: the chain module's directory creation (mode 0700 dir, 0600 files, owner the app user) and dispose(); the B-10 destruction test (AC-B5) and the AC-L6 probe that the same-uid Read/Grep/Glob/LS tools cannot reach the path
    defends_against: persistence past the session (tmpfs, removed on every teardown site and by the reaper); reads from inside the bwrap sandbox (path not mounted and masked for the file tools)
    does_not_defend: a compromise of the app container's process user during the session, which can read the directory
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: in-container tmpfs with no network surface; the B-10 destruction test and the AC-L6 CI probe are the controls"
in_transit:
  - connection: sandboxed client -> Sandbox Runtime proxy -> CONNECT router (loopback, per-session proxy credential)
    enforced_at: the router module (407 without the router-only credential) and buildAgentEnv's HTTPS_PROXY URL
    tls: none on the CONNECT head itself (loopback, inside the container); the tunnelled bytes are the client's TLS
    cert_verification: on
    does_not_defend: another process of the app user on the container loopback that holds the session's proxy credential
    disclosed_as: not-publicly-claimed
  - connection: sandboxed client -> injector (TLS inside the CONNECT tunnel, terminated by iron-proxy with a leaf of the session CA)
    enforced_at: NODE_EXTRA_CA_CERTS and GIT_SSL_CAINFO set to the session CA certificate (buildAgentEnv, flag-on row only); CA name constraints = the four inject hosts
    tls: TLS 1.2+ with a per-session, name-constrained CA
    cert_verification: on
    does_not_defend: the injector reading plaintext, which is the design (memo R1, R5)
    disclosed_as: not-publicly-claimed (C-4/C-6 wording waits for flag-on)
  - connection: injector -> hook (gRPC over the per-session unix socket)
    enforced_at: the hook server (mTLS; separate per-session hook server and client roots, not session-CA leaves; pinned client certificate fingerprint; CN bound to the session)
    tls: mTLS
    cert_verification: on
    does_not_defend: a compromised dispatcher, which mints the roots
    disclosed_as: not-publicly-claimed
  - connection: hook -> dispatcher (inherited socketpair, closed request set)
    enforced_at: the dispatcher's socketpair handler (closed typed request set; unknown kinds refused and mirrored)
    tls: none (an anonymous socketpair inherited at spawn; no listening address)
    cert_verification: off
    does_not_defend: a process that obtains the inherited descriptor (only the hook is spawned with it)
    disclosed_as: not-publicly-claimed
  - connection: router -> forwarder (every non-inject-host CONNECT, chained; CTO G5)
    enforced_at: the router module holds the forwarder's per-session credential (passed at spawn, never in the sandbox env); the forwarder requires it inbound as today
    tls: none on the CONNECT head (loopback); the tunnelled bytes are the client's TLS to the destination
    cert_verification: on
    does_not_defend: another process of the app user that reads the router's memory or environ during the session
    disclosed_as: not-publicly-claimed
  - connection: injector -> forwarder -> egress gateway -> GitHub
    enforced_at: the rendered iron-proxy config (upstream_proxy = the forwarder only) and iron-proxy's upstream TLS verification
    tls: TLS 1.2+ to GitHub through the CONNECT tunnel
    cert_verification: on
    does_not_defend: GitHub-side compromise
    disclosed_as: not-publicly-claimed
exception:
  justification: the chain's keys and the scoped token cannot be encrypted at rest with a key the same process does not also hold; the socketpair has no listening address to authenticate; tmpfs, file modes, per-session scope and destruction at teardown are the controls
  tracking_issue: "#11637"
  reevaluate_when: the chain moves off the session's host, a key or the token outlives a session, or a second process is spawned with the socketpair descriptor (memo r9)
  expires_on: 2027-03-01
```

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/sentry/issue-alerts.tf` (existing root, applied by the existing push-to-main
`apply-sentry-infra.yml`) gains three `sentry_alert` resources beside their emitters (CTO G9): `credential-vend-refused` (one resource,
`frequency_minutes = 49`, four disjoint `action_filters` groups each `logic_type = "all"`), `approval-vend-unshown`
(`frequency_minutes = 50`) and `egress-chain-dead` (`frequency_minutes = 51`). The values come from the resource-level free
set (8, 9, 49-59, 64-119 at 87db69acd1) and are re-derived by grep at write time. Each carries `first_seen_event` / `reappeared_event` / `regression_event` triggers (never `event_frequency_count`
alone, per the 2026-12-05 Sentry learning) and `lifecycle { ignore_changes = [environment] }`, and gets its
`alert-reference.json` entry regenerated with the projection jq in the same commit. The file header's resource count
("28 + 2" prose and any count it states) moves with them. No new provider, no new variable, no new secret. No host change:
the binary and the bundles ride the existing app image.

### Apply path

Sentry: the existing push-to-main apply on PR-3b2's merge (three new rules, no changed rule). Image: the existing release
and `ci-deploy.sh` pull-from-zot path with cosign verify (`IMAGE_VERIFY_MODE` default `enforce`); the iron-proxy stage
pulls the pinned digest at build time only. No `terraform apply` on a host root and no downtime.

### Host fan-out

No `terraform_data` SSH provisioner is touched.

### Distinctness / drift safeguards

`scheduled-terraform-drift.yml` plans the sentry root read-only; `scripts/sentry-alert-reference-gate.sh` (PR `plan_pr`
job) keeps the `.tf` and `alert-reference.json` equal; `scripts/sentry-issue-alert-create-tripwire.sh` refuses a legacy
or non-trigger condition in `trigger_conditions`; the per-rule op-contract tests (`test/sentry-*-alert-op-contract.test.ts`
pattern) bind each emitter's tags to its rule.

### Vendor-tier reality check

Sentry issue alerts are on the current plan (60 `sentry_alert` resources exist in `issue-alerts.tf`).

## Open Code-Review Overlap

Open `code-review` issues naming files this plan edits (query run 2026-12-10 over 200 open issues):

- #3242 (tool_use WS event lacks raw name field; `server/cc-dispatcher.ts`): acknowledge - a different concern; this plan adds only call sites to the dispatcher.
- #3243 (decompose `server/cc-dispatcher.ts`): acknowledge - the chain lifecycle and the socketpair handler get their own modules and the dispatcher gains only call sites, which moves in #3243's direction without taking it on.
- #2246 (KB polish; names `server/github-app.ts`): acknowledge - this plan adds `mintScopedInstallationToken` beside `generateInstallationToken` and leaves the latter unchanged.
- #3739 (extract `reportSilentFallbackWithUser`; `server/observability.ts`): acknowledge - a different helper; this plan adds one optional `fingerprint` field to `SilentFallbackOptions` (CTO G9) and nothing else there.
- #2191 and #3374 (`server/ws-handler.ts` timers and `slot_reclaimed`): acknowledge - the AC-B16 edit is inside `case "approval_decide"` only.
- #2349 and #3740 (`server/index.ts`): acknowledge - the reaper call site gains the chain reaper only.

## Operator Holds

- Hold: `Operator-authorizes: merging PR-3b2`. The merge creates the `credential-vend-refused`, `egress-chain-dead` and `approval-vend-unshown` Sentry issue alerts (the push-to-main `apply-sentry-infra.yml` apply) and ships the baked injector binary and the hook and router bundles in the app image (the release and deploy that follow every merge to main). The topology stays dark: `FLAG_CREDENTIAL_BROKER` is 0 in dev and prd and the B-1 seam refuses every chain until PR-3c. The pipeline stops at the arm step and shows the exact merge block (`gh pr merge 13857 --squash --auto` after `gh pr ready 13857`, with the head SHA it was reviewed at); it does not run it without the operator's typed go naming that command.
- Not owed: a signing mirror dispatch (the signed pair 47706845678 / 47725888587 already ran; Research Insights).
- Carried, not this PR's: `Operator-authorizes: merging PR-3c` (new personal-data stores reach prd), the Flagsmith flag flip, and Gate C-5.

Gate (CLO, L-i; scope extended by CLO L10): the PR-3b2 diff re-screen, written to `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md`, runs on the reviewed head before the merge block is shown. Scope: A-6; A-5 against runs 47706845678, 47725888587 and 47901194358, plus obligations 2, 6 and 7 and AC-L8; custody (memo items 2, 11); memo section 15 items 1-12 and its section 7 Superseded markers; G16's path rules (only narrow; the third-spelling CI row); G7's readback, no-cache and revoke; F2 (zero `generateInstallationToken` calls with no chain); F4's exact permission pin; the G9, G13 and F2 field sets against amended item 4; G8 and G1-G3 leaving the conformance verdict columns unchanged; L8's constant-text condition; AC-B16; AC-L3; AC-L6; AC-L9; AC-L13b; AC-L14b; AC-L15; AC-B6; AC-L7's session-token clause; the obligation 9 and 11 addenda and the follow-up issue; the L9 conditions. A change after it that refuses less or injects more re-opens it (CLO C2).

## GDPR Gate (plan Phase 2.7, advisory)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- No new personal-data store: the chain directory holds keys and a token for the session's lifetime only; approval rows are PA-38's (unchanged).
- B-3 / B-4: the injector's output is scrubbed of path, query and body before journald (AC-B6); Sentry events carry only B-4 fields (AC-L3); memo section 15 item 4 names the two new B-4 field sets.
- Brand-survival threshold `single-user incident` triggers this gate (Phase 2.7 (b)); the outcome is "no new processing while dark" (memo state A), with the processing description for flag-on already in the memo.
- PR-3c (B-1 personnel list, B-11 notice records) is where the gate's Important findings live; not built here.

## Guard Contract

Guards 1, 2 and 4 are in the PR-3a plan; Guards 8 and 9 shipped in PR-3b1 and stay green unchanged. Carried here from the
archived PR-3b1 plan (`plans/archive/20261210-132822-2026-12-05-feat-credential-broker-pr3b-topology-plan.md`): Guard 3,
Guard 5, Guard 6 rows 1-4 and Guard 7 rows 2-3 are PR-3b2's. Guard 4's flag-on rows run here (AC-B1). Guards 10-13 are new.

### Guard 3 — vend alert covers the reason set

**Property.** Every refusal (reason, subreason) the CTO G9 ruling alerts on reaches the `credential-vend-refused` rule, and
the rule's (b1) list is generated from `VEND_RPC_CODES`, one source.

**Assembly.** `VEND_REASONS` / `SUBREASONS` in `vend-audit-keys.ts`, `VEND_RPC_CODES`, the four `action_filters` groups in
`issue-alerts.tf`, `alert-reference.json`, `scripts/sentry-alert-reference-gate.sh`, the op-contract test.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `internal` from group (a) | RED |
| 2 | Add a code to `VEND_RPC_CODES` without the (b1) list | RED |
| 3 | Add a second (b1) subreason after a compliant first, misspelled | RED |
| 4 | Merge groups (b1) and (b2) into one `any` group | RED (disjointness) |
| 5 | The op-contract test parses zero rules | RED |

**Harness rows.** RED: the suite's parser is pointed at an empty `.tf` and must fail, not pass. Must-PASS: a reason
outside the alerted set (`no-row`) absent from the rule; the groups in a different order in the file.

### Guard 5 — image reference only in the reviewed file

**Property.** The iron-proxy image and its digest are named in production configuration only in the Dockerfile stage, by
digest from zot, and the measure workflow pulls the same digest.

**Assembly.** `iron-proxy-image-pin.test.ts` Guard 3 (closed list, carve-out), the cron-egress census, the build-time binary
check, the G11 digest-equality test.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reference the image by tag in the Dockerfile | RED |
| 2 | Add a second production file naming the digest after the Dockerfile | RED |
| 3 | Name the GHCR path in `server/` | RED (census) |
| 4 | Change the digest in `egress-chain-measure.yml` only | RED |
| 5 | The pin test's grep returns zero files | RED |

**Harness rows.** RED: the test's file walker skips `infra/`. Must-PASS: the digest in a comment of the provenance file.

**Anchor.** The pin equals the provenance digest and the recorded runs 47706845678 / 47725888587 / 47901194358; a weakening
must edit the provenance file, the pin test and the Dockerfile together, which CODEOWNERS on `apps/web-platform/infra/`
reviews.

### Guard 6 — one inject set (B-10)

**Property.** The router's inject routing, the injector's `allowlist` and `secrets` hosts, the CA name constraints and the
arm's allow set are all generated from `inject-hosts.ts` and equal the four hosts; the secrets `paths` come only from the
session scope.

**Assembly.** Every consumer reads the tuple; `egress-chain.test.ts` parses each rendered artifact.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `gist.github.com` to the router only | RED |
| 2 | Hard-code the CA constraints | RED |
| 3 | Add a fifth host to the tuple | RED (four-host pin) |
| 4 | Render a secrets rule with no `paths` after a compliant first | RED (G16) |
| 5 | The test finds zero rendered consumers | RED |

**Harness rows.** RED: the renderer is stubbed to return `{}`. Must-PASS: the hosts in a different order.

### Guard 7 — revocation bound

**Property.** After flag-off or web-access-off no vend is decided later than 35 s; after chain loss none is.

**Assembly.** The hook's per-vend `readFlag` / `readWebAccess`, the flag cache, the watchdog, the router's no-fallback rule,
`disposeEgressChain`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 2 | Raise the flag cache above 30 s | RED |
| 3 | Give the router a fallback route for inject hosts | RED |
| 3b | Reorder: the router reads the chain state after forwarding the CONNECT instead of before | RED (a CONNECT on a dead chain reaches the injector) |
| 3c | Reorder: `disposeEgressChain` sets `state = "disposing"` after the kill instead of before | RED (a chain-dead event fires on an intentional teardown) |

**Harness rows.** RED: the clock fake never advances. Must-PASS: a flag cache of exactly 30 s.

### Guard 10 — hook closure (AC-L13b)

**Property.** No module that can reach a Sentry DSN, a service-role key, the pepper, a Flagsmith key or an installation
token is in the bytes the hook process runs.

**Assembly.** The single esbuild options object exported by `scripts/build-egress-bundles.mjs`, used by both the Dockerfile
and `hook-closure.test.ts`; `metafile.inputs`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `main.ts` imports `server/observability.ts` | RED |
| 2 | A transitively imported core file imports `github-app.ts` after a compliant first import | RED |
| 3 | The Dockerfile builds the hook with its own inline esbuild call | RED (the Dockerfile-pins-the-script row) |
| 4 | The scan reads zero inputs | RED |

**Harness rows.** RED: the test builds `router-main.ts` instead of `main.ts`. Must-PASS: a new pure helper under
`server/credential-broker/`.

### Guard 11 — every teardown reaches the chain

**Property.** Every path that ends a forwarder ends the session's chain first, synchronously marking it `disposing`.

**Assembly.** `teardownEgressForwarder` (the one chokepoint), the reaper; `egress-chain-teardown-sites.test.ts` enumerates
the call sites of the chokepoint by AST, not by a fixed list.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | A new teardown path calls the forwarder registry's delete directly | RED |
| 2 | `teardownEgressForwarder` calls `disposeEgressChain` after its own kill (reorder) | RED |
| 3 | The reaper skips chain directories after a compliant first | RED |
| 4 | The site enumeration finds zero sites | RED |

**Harness rows.** RED: the AST walk is limited to `cc-dispatcher.ts`. Must-PASS: a teardown call inside a `finally` block.

### Guard 12 — the B-1 seam and the CI stub

**Property.** Production's B-1 seam refuses every session until PR-3c, and the CI stub that admits is unreachable from any
production entry point.

**Assembly.** `b1-seam.ts`, the measure workflow's stub path, the import graph from `server/index.ts` and the bundles.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The seam returns admit for one workspace | RED |
| 2 | `server/` imports the stub | RED |
| 3 | The stub is selected by an env var the production image can set | RED |
| 4 | The reachability walk finds zero entry points | RED |

**Harness rows.** RED: the walk starts at the stub. Must-PASS: the stub imported from `test/**`.

### Guard 13 — scoped mint (AC-L15)

**Property.** The token the injector holds is scoped to the session's allowlist and to at most `BROKER_TOKEN_PERMISSIONS`,
and no failure path mints or reuses an unscoped token.

**Assembly.** `mintScopedInstallationToken` (only caller `egress-chain.ts`), the readback, `BROKER_TOKEN_PERMISSIONS`, the
manifest.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Accept `repository_selection === "all"` | RED |
| 2 | Accept a second repository outside the allowlist after a compliant first | RED |
| 3 | Fall back to `generateInstallationToken` on mint failure | RED |
| 4 | Add `administration: "write"` to the map | RED (exact pin + manifest row) |
| 5 | The readback test asserts on zero repositories | RED |

**Harness rows.** RED: the fake GitHub returns the request body as the response. Must-PASS: a response with permissions at
a lower level than requested.

**Anchor.** The map is reviewed against `infra/github-app-manifest.json`, which a separate CODEOWNERS path covers; the CLO
confirmed the six entries (L11).

## Scope Check

- **Ask mapping.** Every item in the ARGUMENTS maps to a phase: hook process (3), scoped mint (2), CA/env/router (4-6),
  watchdogs and chain-dead (5), three Sentry alerts (7), B-3 scrub (6), bake and pin (1), AC-B16 (8), AC-L13b/L14b/L15 and
  memo s15 (3, 2, 11), #13871 folds (9), CLO re-screen (11), merge hold (Operator Holds).
- **Provenance of additions not in the ask.** The F1 notice hook (CTO F1, needed for any cause to reach the agent), the
  `chain-refused` op (F2), the measure workflow (G11), path-scoped secrets (G16), token revoke (G7).
- **Moved out.** Obligations 9 and 11 (flag-on conditions, CLO L2), G1(b), G2's LFS rule, FR-S2 if no dev credential, the
  P-h public-clone regression: #13946, milestoned with #13871.
- **Split assessment.** One PR (G4); about 5k lines. A split was weighed and rejected (Alternatives).

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325 (no new ADR): `## Decision` gains the PR-3b2 carrier shape - the router as `HTTP(S)_PROXY` in front of the
unchanged forwarder; one chain per session spawned only at cold dispatch and never respawned; the hook as the only
interception point running the core; path-scoped secrets rules; the scoped, uncached, revoked-at-dispose token; the
flag-on-no-chain posture (F2); the cause notice (F1). Amendment item 4 ("does the forwarder have a secrets stage") is
answered by the G11 CI row. `## Alternatives Considered` gains the rows of this plan's Alternatives table that are
architectural (split, router TLS termination, router-in-hook, respawn).

### C4 views

Read: `model.c4` (the `webapp` system, `api` container, `egressForwarder` component, `engine.claude`, `infra.egressGw`,
`github`, `sentry`), `views.c4` (the GAP note that the egress path renders in no view), `spec.c4` (element kinds). Changes:

- `model.c4`: three components under `webapp` - `egressRouter` ("Per-Session CONNECT Router"), `egressInjector`
  ("Per-Session iron-proxy Injector", baked digest), `egressHook` ("Per-Session Transform Hook", runs the broker core). Edges:
  `engine.claude -> webapp.egressRouter` (when the broker is live), `egressRouter -> egressInjector` (inject hosts),
  `egressRouter -> egressForwarder` (all other hosts), `egressInjector -> egressHook` (gRPC over mTLS, unix socket),
  `egressHook -> api` (socketpair: flag, web-access, list-live, consume, create-vend, audit), `egressInjector ->
  egressForwarder` (upstream). The `engine.claude -> egressForwarder` edge text gains "when the broker is not live". The
  `egressForwarder` description notes the router fronts it when the broker is live. The `api` container's hook list gains
  "a PostToolUse(Bash) egress-chain cause notice registered only when a chain was attempted".
- `views.c4`: the existing GAP note extends to the three new components (same layout trade-off as the forwarder); no view
  include added.
- Validation: `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts`, `plugins/soleur/test/c4-count-parity.test.sh`,
  and the `c4-model-freshness` gate if a view changes.

## Acceptance Criteria

IDs are the chain plan's, updated by this plan's rulings (G*, F*, L*, P* in `decision-challenges.md`); new IDs continue
the series. "CI row" means a row of `egress-chain-measure.yml` (G11).

### Pre-merge (PR)

- [ ] AC-P0 The PR-3c section lives on `feat-credential-broker-pr3c-11637` with a draft PR (`Ref #11637`); the chain plan
  carries the supersession note; the pre-flag-on follow-up issue #13946 (milestone "Phase 4: Validate + Scale", as #13871)
  holds obligations 9 and 11, G1(b), the G2 LFS rule, the P-h regression, and FR-S2 if it moved (CLO L2).
- [ ] AC-A10a `approval-vend-unshown` is in `issue-alerts.tf` (`frequency_minutes = 50`) and `alert-reference.json`, counted
  per row: `SilentFallbackOptions.fingerprint` set through `ApprovalOp.fingerprintBy: "approvalId"` gives
  `["approval-vend-unshown", approvalId]`; the reference gate and the op-contract test pass.
- [ ] AC-A10b `credential-vend-refused` is one rule (`frequency_minutes = 49`) with G9's four disjoint `action_filters`
  groups, (b1) generated from `VEND_RPC_CODES` (Guard 3); `reportVendRefusal` fingerprints per (reason, subreason); the
  runbook maps every alerted (reason, subreason) to an action.
- [ ] AC-A10c `egress-chain-dead` is in `issue-alerts.tf` (`frequency_minutes = 51`) with fingerprint
  `["egress-chain-dead", stage]` and its runbook section; it fires only from the watchdog or an exit handler that finds the
  chain `live` (F3). Every new rule has real triggers (never `event_frequency_count` alone) and
  `lifecycle { ignore_changes = [environment] }`; the file header's count prose moves.
- [ ] AC-B1 A-1 rows (off, unresolvable, unentitled) are byte-equal to the literal golden. The flag-on row with a live chain
  changes exactly `HTTP(S)_PROXY` (the router URL), `NO_PROXY`, `NODE_USE_ENV_PROXY`, the `GH_TOKEN` placeholder and
  placeholder askpass set (wired as `InterceptSession.credentialStandIn`, F95) and the CA vars (Guard 4), asserted on the env
  sandboxed commands receive after `WEB_EGRESS_ENV_DENY_CENSUS`, with `GIT_INSTALLATION_TOKEN` named. The flag-on row with
  no chain (B-1 refused, scope empty, mint failed, spawn failed) equals the existing mint-failed shape;
  `generateInstallationToken` is called zero times and `mintScopedInstallationToken` at most once (F2). The broker flag is
  read once, at the spawn site, and never during option build.
- [ ] AC-B2 Arm: with the flag on and the chain live it allows only the four hosts; with the flag off, unresolvable or the
  chain not live it allows none; unentitled is denied. Defence in depth only (G15); AC-B10b and B-9 are load-bearing.
- [ ] AC-B3 Session-level CI rows (memo s13.5 bullets 2-3; Guard 7) plus G11's rows: recorded `TransformRequestRequest`, no
  secrets stage on the forwarder (ADR-325 item 4), C15 (an agent `Authorization` arrives as exactly one injected decoy),
  F95 (the stand-in in a query or body arrives unsubstituted), `modified_request` echo, gRPC error and timeout,
  `type: file` re-read, `paths` scoping and a third-spelling probe, per-chain RSS, CPO P-c's two route rows.
- [ ] AC-B4 B-9: with the hook down, refusing or timed out, no request leaves with a credential; the injector opens no
  connection except through the forwarder; the hook's 5 s deadline beats iron-proxy's caller deadline (CI row). B-1 seam:
  with no PR-3c store the chain does not spawn, `chain-refused` (`stage = b1-refused`) mirrors to Sentry with only
  `workspace_id` and the condition name, and the session takes the mint-failed posture (F2, P14).
- [ ] AC-B5 B-10: Guard 6 and Guard 11 green; CA key, leaves, hook roots and the token file are absent after teardown on
  every teardown site and after a reaper run; the token is revoked (failure mirrored); dispose sets `disposing` and the cause
  before any signal (F3).
- [ ] AC-B6 B-3/B-4: the injector's real output through the production log route carries no inject-host path, query or body
  to journald or Better Stack (synthesized marker in each).
- [ ] AC-B7 B-7: session A's channel with every request field naming session B uses A's binding and token.
- [ ] AC-B8 A-5: the provenance file records runs 47706845678, 47725888587 and 47901194358 with the CLO L4 fields (run id,
  mode and jobs, ref and head SHA, created/started/completed UTC, conclusion, digest at GHCR and zot with children,
  platforms and attestations, the signature tag's digest, the `DONE` line, the identity pair, visibility with phase), the
  mirror-to-verify gaps, and a measured, dated "no zot recut or replace" statement with its query (else one read-only
  `verify` dispatch becomes the verify of record); Guard 5 green; build-time binary digest check green.
- [ ] AC-B9 ADR-325 amended; C4 updated; `c4-code-syntax`, `c4-render` and `c4-count-parity` green.
- [ ] AC-B10b On a dead chain the router answers a CONNECT with 503 and the CPO P-d router text as `text/plain` (best
  effort, G14); the F1 hook injects the P-d notice once per chain generation at the next Bash call; hook-timeout refusals
  stay core-rendered; `wrong_conversation` keeps vend rows per conversation.
- [ ] AC-B11 CI rows: a push over 1 MiB (the `0000` probe) vends without an approval row (AC-L7 shapes only); a push over
  3 MiB gets `body-too-large`; the hook's env and argv hold no `SENTRY_USERID_PEPPER` and no Supabase key; a dead chain does
  not respawn. `max_request_body_bytes` = `VEND_BODY_CAP_BYTES + 1` and grpc-js `grpc.max_receive_message_length` >= cap +
  1 + 1 MiB + 64 KiB, both tested against the constant (F71); the hook bundle boots in the runner image with no
  devDependency (F80).
- [ ] AC-B13 A create-vend over the socketpair sends exactly one card; an identical retry matching the live row sends none;
  a WS message missing `actionSha256` for the vend name is refused. Create-vend carries only `{kind, host, fields,
  bodyBytes}`; the dispatcher computes the hash (F78). The socketpair accepts only G13's closed set; an unknown type or a
  schema miss closes the channel and marks the chain dead.
- [ ] AC-B16 With `credential-broker` off for the row's workspace, a vend approve is refused with `broker_off` (403) on the
  card, the landing page and the decide route, before the RPC (`vendGate` required in `decideApproval`); a failed flag read
  gives the same outcome plus `vendFlagReadFailed`; Approve is absent at landing render (`canApprove` false) with the P-e
  note, and an approved row shows the P-e approved-but-unavailable text; reattach skips vend rows while the flag is off and
  reads the flag only when a live vend row exists; non-vend approves, deny and revoke are unaffected; the copy-deck rows and
  the `.pen` frames 03C-03E land with the code.
- [ ] AC-B20b `session-scope.ts` gains `tokenRepositoryNames` and the frozen `BROKER_TOKEN_PERMISSIONS` = contents,
  pull_requests and issues write, metadata, actions and checks read (F4, CLO L11); each permission is in the manifest's
  `default_permissions` at or above that level (F89, F94); the classifier allowlist and the mint read the same call.
- [ ] AC-B22 The image build runs `cosign verify` on the pinned digest with the shared identity constant before the binary
  is copied (F49), pulls by digest from the private mirror, never by tag and never from docker.io (CLO L4, obligation 2),
  and copies only the binary, not the Alpine userland (CLO L2).
- [ ] AC-B23 Translate synthesizes `Host` only when the header map has no `host` key and `request.host` is non-empty (G8);
  sub-rows (synthesized, present-unchanged, empty host -> `host-mismatch`) pass through both harnesses; CI row: `Host:
  github.com` inside an api.github.com tunnel gives `host-mismatch`.
- [ ] AC-B24 Warm re-resolve: off to on never spawns and leaves the env identical; on to off disposes with cause `flag-off`,
  one notice, zero chain-dead (F5). Web-off disposes with cause `web-off`, one notice, zero chain-dead (F3).
- [ ] AC-B25 The F1 notice hook is registered only when a chain was attempted (flag-off options byte-identical, pinned in
  `agent-runner-query-options.test.ts`); live chain: nothing injected; dead chain: exactly one injection across two Bash
  calls; a throw: no output; it never sets `updatedToolOutput`.
- [ ] AC-B26 The rendered injector config has transforms grpc -> allowlist -> secrets, `upstream_proxy` = the forwarder
  only, and secrets rules path-scoped per repository in GitHub's spelling and lowercase (G16).
- [ ] AC-L3 The hook's env and argv hold no Flagsmith key, no `SENTRY_DSN` and no installation token; the hook has no Sentry
  (audit and fault cross the socketpair, re-validated by `safeVendFields`; F103's catch sends `fault{op}`). Sentry events
  carry only B-4 fields (amended memo item 4; CLO L6): no id in a tag, no error text in `fault`, `chain-dead` or
  `chain-refused`, no repository name, path, installation id or token prefix anywhere.
- [ ] AC-L4 The arm allows only an exact match on the normalised host from `inject-hosts.ts`, after the not-entitled,
  egress-not-running, malformed and loopback denies.
- [ ] AC-L5b Guard 7 measured end to end in the session-level CI rows.
- [ ] AC-L6 CI probes Read/Grep/Glob/LS against the CA key directory, the hook roots, the token file and the injector's
  `/proc/<pid>/environ`, and finds no credential.
- [ ] AC-L7 (session-token clause) "The token must be the session token" means the scoped token minted for this session's
  chain (CLO L3); measured with AC-L15 and B-9.
- [ ] AC-L8 The provenance record meets AC-B8; restore refuses an unsigned or wrongly signed index (test; obligation 7, with
  the restore pin set named).
- [ ] AC-L9 The spawn path cannot be overridden (test). The obligation-10 addendum in
  `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` and ADR-325 name the bake, the build-time
  cosign and digest check, `IMAGE_VERIFY_MODE` default `enforce`, the constant spawn path and the `warn` residual; a test
  shows no tracked production config sets `warn` (CLO L7).
- [ ] AC-L12 Memo section 15 carries items 1-12 (CLO L3 amendments to 4, 8 and 10; new 11 and 12); section 14 item 3 gains
  "Met on the merge of PR #13857; see section 15 item 12."; the frontmatter `addendum_2026_12_05` value is the CLO L3 text,
  ending "Items 8-10 added 2026-12-09; items 11-12 and the amendments to items 4, 8 and 10 added 2026-12-10."
- [ ] AC-L13b The AC-L13a scan also walks the hook entrypoint's closure over the esbuild metafile inputs from the options the
  Dockerfile uses (Guard 10); in the hook, every core dependency is a socketpair request.
- [ ] AC-L14b The PR body's "Does not carry to Cloudflare" list is the CLO L5 text verbatim (Appendix).
- [ ] AC-L15 `mintScopedInstallationToken` passes `repositories` from `session-scope.ts` and `BROKER_TOKEN_PERMISSIONS`; a
  test reads `repository_selection`, the repositories and the permissions back and fails closed on any excess; an empty or
  unresolved allowlist or a failed mint mints nothing and spawns no chain, with no unscoped mint and no cached token
  (Guard 13); the scoped token reaches only the injector.
- [ ] AC-L16 Obligation addenda: obligations 9 and 11 carry the CLO L2 addendum text in the dependency review; obligation 6:
  the image-pin test's Guard 3 admits exactly the new files, including the measure workflow files that name the digest; the
  app image package reads `private` at the reviewed head.
- [ ] AC-L17 The 503 body and every F1 notice are constant copy-deck text: no request bytes, path, query, repository or token;
  the `refused` notice names no B-1 condition or member (CLO L8).
- [ ] AC-L18 FR-S2 (if run): dev GitHub App only; one named Jikigai-authored test repository; the token masked with
  `::add-mask::` first and revoked in an `always()` step; the real-token step only on `workflow_dispatch` or a gated job;
  no injector or hook log uploaded; the PR body records only outcomes, run id and date (CLO L9).
- [ ] AC-13871a `/user`, `/search/*`, `/rate_limit` and `/repositories/<id>` reads are refused with subreason
  `no-repository` and the P-b text; the conformance verdict columns (outcome, reason) are byte-equal to 87db69acd1 (CLO L1).
- [ ] AC-13871b A GET or HEAD with `_method` anywhere in the query, or a method-override header, is refused at step 3 as
  today (the `decodePercentRunsLegacy` floor intact) with the P-a read text; a write gets the P-a write text.
- [ ] AC-13871c A GET/HEAD `unclassified` refusal gets the P-c read text, each route sentence kept only if its CI row
  passed; a write gets the P-c write text; no request byte is interpolated.
- [ ] AC-13871d #13871 stays open; its flag-on items (1, 2, 3 as far as it rests on G3, the public-clone regression of P-h)
  link the follow-up issue.
- [ ] AC-CI Every CI-only suite named in Research Insights is green at the reviewed head (`gh pr checks`), including
  `approval-guard1-mutation` arm tiling if `DECLARED_TOTAL` moved, the census, the ESLint test-dirs ratchet, repo-wide
  containment and fixture-env adoption.
- [ ] AC-M A green `egress-chain-measure.yml` run on the reviewed head is cited in the PR body, with FR-S2 recorded or moved.
- [ ] AC-L-i The CLO's diff re-screen is written to `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md` on
  the reviewed head before the merge block is shown (scope in Operator Holds).
- [ ] AC-Dark `FLAG_CREDENTIAL_BROKER` reads 0 in dev and prd (read, not assumed); no public or legal wording changed.

### Post-merge (operator)

- [ ] The three Sentry rules exist after `apply-sentry-infra.yml` on the merge commit (read via the Sentry API, not a
  dashboard).
- [ ] The release image carries `/app/bin/egress-injector` and both bundles, and `ci-deploy.sh` verify passed
  (`IMAGE_VERIFY_MODE=enforce`).

## Test Scenarios

- Flag off: the A-1 golden is unchanged; no chain, no notice hook, zero flag reads during option build.
- Flag on, B-1 refuses (every session in this PR): mint-failed env, one `chain-refused` (`b1-refused`) event, one `refused`
  notice at the first Bash call, platform tools still push.
- Flag on, CI stub admits: a push to the allowlisted repo vends after approval; a push to another repo is refused with the
  not-allowlisted text; `gh api /user` gets `no-repository`; `gh search code payment_method` gets the read method-override
  text; a `/archive/` read gets the read `unclassified` text.
- Hook killed mid-session: one `egress-chain-dead` (`hook-exit`), the router answers 503, one notice at the next Bash call,
  no respawn.
- Web access off mid-session: dispose with cause `web-off`, zero chain-dead, one notice.
- Token at `expiresAt - 60s`: `token-expiry` death; a new conversation gets a new chain.
- Approve a vend card with the flag off: `broker_off`, Approve absent on the landing page, deny still works.

## Dependencies & Risks

- **Dependencies.** PR-3b1 (merged); the pinned iron-proxy digest on zot (mirrored); the dev GitHub App installation for
  FR-S2 (else moved); CLO L1-L12 and CPO P-a..P-h rulings (recorded in `decision-challenges.md`).
- **Risk: iron-proxy behaviour differs from the source read** (hook failure, Host on the MITM path, real URI spellings,
  `type: file` re-read). Mitigation: the Phase 1.5 probe measures each before Phases 3-5 build on it, with each fallback
  decided in advance (F6, F7).
- **Risk: three Node processes per session** (RSS). Mitigation: a per-chain RSS row in CI; a budget breach reopens G5.
- **Risk: a third repository spelling** forwards uncredentialed (404 on private). Mitigation: CI row; G16 flips back to
  host-only if one is measured.
- **Risk: sessions longer than 60 min** lose GitHub via the chain at `token-expiry`, as today. Mitigation: documented in the
  runbook; a re-mint flips only on the CI `type: file` row.
- **Risk: CI-only suites red at ready time** (8 failures at PR-3b1). Mitigation: mark ready after Phase 2; read
  `gh pr checks` at every push.
- **Risk: host contention.** No local full battery; affected suites by name; node_modules hard-linked.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Rulings G1-G16 and F1-F5 (2026-12-10) in `decision-challenges.md`; all applied above.

### Legal (CLO)

**Status:** reviewed
**Assessment:** see the CLO rows (L1-L12) in `decision-challenges.md`, applied to Operator Holds, memo section 15, AC-L14b
and the follow-up issue.

### Product/UX Gate

**Tier:** blocking (AC-B16 edits `components/**/*.tsx`; mechanical override)
**Decision:** reviewed
**Agents invoked:** spec-flow-analyzer, cpo
**Skipped specialists:** ux-design-lead (deferred to Phase 8's first task by the planning pass's write scope, which is
limited to `plans/` and `specs/`; the CPO ruled the layout delta (P-f) precisely enough to wireframe from, and no component
edit starts before the frame exists); copywriter (per CPO P-g)
**Pencil available:** N/A (not invoked in planning)

#### Findings

Spec-flow findings A-E are resolved by G10 (AC-B16 mechanism), G14 + F1 (chain-dead delivery), G1-G3 (#13871 ACs), F2 (the
flag-on-no-chain env row) and F3/F5 (teardown order and mid-session flips). The CPO's strings are in the copy-deck appendix
below and land in the copy deck in Phases 8 and 9.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold
  will fail `deepen-plan` Phase 4.6. This plan's threshold is `single-user incident`.
- Marking the PR ready is not the merge authorization. Do not run `gh pr merge --auto` after `gh pr ready`; the merge hold
  stands until the operator's typed go naming the command.
- `teardownEgressForwarder` is the one chokepoint for chain disposal: a new teardown path that bypasses it leaks a chain
  (Guard 11).
- The broker flag is read at the spawn site only; a read during option build breaks A-1's golden.
- Never copy the spike's `max_request_body_bytes: 3145728`; render cap + 1.
- `iron-proxy`'s path match is case-sensitive; render both spellings and measure for a third.
- A new `SUBREASONS`, `VEND_REASONS` or `DECIDE_OUTCOMES` member needs the three-pattern grep across consumers
  (cq-union-widening-grep-three-patterns), and a new `SilentFallbackOptions` field needs the cross-consumer grep.

## Appendix: memo section 15 text (CLO 2026-12-05; items 8-10 of 2026-12-09; L-g and L-h applied; CLO L3 of 2026-12-10 applied)

PR-3b2 adds this as section 15 of `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`
and adds the frontmatter key `addendum_2026_12_05`, whose value ends "items 8-10 added 2026-12-09" (AC-L12). The text is
the CLO's as carried from the PR-3b1 plan, with the CLO L3 amendments (2026-12-10) applied below: items 4, 8 and 10
amended, items 11 and 12 added. Section 14 item 3 gains "**Met on the merge of PR #13857; see section 15 item 12.**" The
frontmatter value is (AC-L12):

`addendum_2026_12_05: "Hook placement and key custody (r9), conditioned on the merge of PR-3b2 of #11637 (PR #13857), which carries it, and describing production only from the first flag-on: one hook per session, holding only the derived action-hash subkey and its per-session mTLS server key; r9 does not fire; r3 re-screened, outcome unchanged; gate A-5's mirror limb met. Conclusion unchanged. See section 15. Items 8-10 added 2026-12-09; items 11-12 and the amendments to items 4, 8 and 10 added 2026-12-10."`

Item 11's router sentence is checked against `egress-chain.ts` at the re-screen.

> ## 15. Addendum, 2026-12-05: hook placement and key custody (r9)
>
> Ruled by CLO agent, 2026-12-05. This addendum fires on the merge of PR-3b2 of #11637, the PR that carries it. It describes production only from the first flag-on.
>
> 1. **Placement.** There is one hook per session. The dispatcher spawns it in the app container on the session's host, beside that session's router, injector and forwarder. No hook is shared between sessions. The injector reaches it only by mTLS over that session's unix socket. The hook server and client roots are minted per session, separate from the session CA, and destroyed with it (B-10).
> 2. **Custody.** The hook holds no service-role key, no `SENTRY_USERID_PEPPER`, no Flagsmith key, no Sentry DSN and no installation token. It holds only (a) the action-hash subkey that the dispatcher derives with `deriveApprovalHashKey` and passes over the socketpair, and (b) its per-session mTLS server key. It reaches the approval store only through create-vend, list-live and consume requests to the dispatcher. The dispatcher fills workspace, conversation and requester (B-7). Create-vend carries only the class, the host, the per-class B-5 fields and the body length in bytes. The dispatcher computes the action hash itself, and no hash or body crosses from the hook.
> 3. **r9 does not fire.** It fires if the hook gains any key beyond (a) and (b), serves more than one session, or the dispatcher accepts a request outside that closed set. R1 narrows: a compromised hook exposes one session's plaintext, not the service-role key, the pepper or other sessions.
> 4. **r3, re-screened** (amended 2026-12-10). The B-4 list gains `SOLEUR_EGRESS_CHAIN_DEAD` (`session`, `reason`), the Sentry events `egress-chain-dead` (`session`, `last_ok_ms`, `pid_alive`, `stage`) and `chain-refused` (`session`, `stage`, and for a B-1 refusal `workspace_id` and the failed condition's name), and the hook's fault notice (`op`). `stage` and `op` take values only from closed sets fixed in code. `session` is the conversation id. No such event carries an error message, a user id in any form, a repository name or a token. The outcome is unchanged.
> 5. **Push discovery** (shapes in AC-L7) is a read for section 2 and r8.
> 6. **B-8 timing.** The store activity of AC-L10 is written in PR-3c. The rest of B-8 stays after B-2.
> 7. Section 5, section 6 and the triggers stand. A Superseded marker naming this section goes under each of: the section 2 hook row, R1, section 6 ground 1's "one process shared by the host's sessions", and Q-1's placement parenthesis. Q-1 is re-derived from section 2 and this section before it is referred.
>
> 8. **Closed set** (added 2026-12-09; amended 2026-12-10). The hook's socketpair requests are create-vend, list-live, consume, and the flag and web-access re-reads. Its one-way notices are the vend audit, the refusal audit, and a fault notice naming an operation from a closed set with no error text. The dispatcher sends the hook only the binding-and-subkey handshake and the watchdog probe. Both audits carry only B-4 fields, re-checked by the dispatcher before it emits. Any other message, or one failing its schema, closes the channel and ends the chain. "That closed set" in item 3 means these.
>
> 9. **One core, one interception point.** PR-3b1 of #11637, which merges before PR-3b2, splits the vend decision into a core with no transport types and an iron-proxy adapter, checked against a shared conformance table. PR-3b2 runs that core in the per-session hook. This addendum covers only that adapter on the session's host. Running the core behind any other interception point fires r9 and needs a new re-screen. Passing the conformance table is evidence for no gate in this memo.
>
> 10. **Token scope (B-6)** (added 2026-12-09; amended 2026-12-10). The injector's installation token is minted once per chain, uncached, with `repositories` set to the session allowlist and `permissions` set to contents, pull requests and issues write, and metadata, actions and checks read. It has no admin, secrets or actions-write grant. The mint response is read back. The chain does not spawn unless the selection is `selected`, every repository is on the allowlist and no permission exceeds that set. The hook's repository check reads that allowlist from the same source. The injector attaches the token only to a request the hook decided to inject whose path names an allowlisted repository. The token is revoked when the chain is disposed or reaped, a failed revoke is mirrored to Sentry, and otherwise the token lapses at GitHub's expiry. An empty or unresolved allowlist, or a failed mint, mints no broker token. The session then gets no GitHub token in its sandbox: no unscoped mint and no cached token. With the flag off or unresolved, or the session unentitled, the installation token the session receives today is unchanged (A-1).
>
> 11. **Custody of the other chain processes** (added 2026-12-10). The router holds the per-session proxy credential the sandbox presents and the credentials it uses to reach the injector and the forwarder. It holds no installation token, no session CA key and no hook key, and it does not terminate TLS. The injector holds the session CA key, the scoped token (a mode-0600 file on tmpfs, outside every sandbox mount and denied to the file tools) and the hook client key. None of these is in the sandbox's env or argv, and all are destroyed with the chain (B-10).
>
> 12. **Gate A-5, mirror limb** (added 2026-12-10). Met on the merge of PR #13857, the first PR that references the image in production configuration. The provenance file records signing mirror run 47706845678 and verify runs 47725888587 (started 3 h 01 min after the mirror's last job ended) and 47901194358. Each shows the index digest equal to the pin at GHCR and zot, both signatures verifying with the pinned identity, and GHCR private. No zot recut or replace ran after the mirror run. The image build verifies the signature before copying the binary.

## Appendix: copy rows (CPO P-a..P-h, 2026-12-10)

These land in `credential-vend-copy-deck.md` in Phases 5, 8 and 9 with the code that renders them, each marked
"copywriter sign-off owed (C4)". `{push / request}` is the deck's existing placeholder; `{owner}/{repo}` is literal (gh
fills it). No string interpolates request bytes. All ASCII (P7).

| Surface | Key | Text |
|---|---|---|
| Agent | invalid-action, method-override, read | This read has `_method` in its query, or a method-override header, and Soleur refuses both because they can turn a read into a write. `_method` counts anywhere in the query, including inside a value such as a search term, a branch name or a file path. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged: it is refused the same way. Rephrase the query so it does not contain `_method`, or read from the checked-out repository with Grep or Read instead, for example after `git fetch`. |
| Agent | invalid-action, method-override, write | This request asks GitHub to treat it as a different method, through `_method` in its query or a method-override header. Soleur refuses method overrides. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged. To open a pull request, use the `create_pull_request` platform tool; for a push, use the `github_push_branch` platform tool. Otherwise tell the user this change can't be made from here. |
| Agent | not-allowlisted, no-repository | This request does not name one of this conversation's repositories (for example a `/search`, `/user`, `/rate_limit` or `/repositories/<id>` address), and the Owner's GitHub access can be used only for those repositories. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged, and do not retry it as a search limited with `repo:`: that is refused the same way. Name the repository in the address instead, for example `gh api repos/{owner}/{repo}/issues`, search the checked-out repository with Grep or Read, or use a platform tool such as `github_read_issue` or `github_list_pull_requests`. If you need something outside this conversation's repositories, tell the user it can't be reached from here. |
| Agent | unclassified, read | Soleur has no rule for this kind of GitHub read, so it can't use the Owner's GitHub access. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged. For a source archive, use `gh api repos/{owner}/{repo}/tarball/<ref>` instead of an `/archive/` URL. For a release file, use `gh release download` instead of a `releases/download` URL. Git LFS files can't be downloaded with the Owner's GitHub access yet; tell the user if you need them. For anything else, read the checked-out repository with Grep or Read, or use a platform tool such as `github_read_pr`. (Each route sentence stays only if its CI row passes.) |
| Agent | unclassified, write | Soleur could not tell what this GitHub request would change, so it can't use the Owner's GitHub access. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged. For a push, use the `github_push_branch` platform tool; to open a pull request, use the `create_pull_request` platform tool. Otherwise tell the user this change can't be made from here. |
| Agent | chain-dead (router 503 body; supersedes row 108) | The connection this session uses to reach GitHub is down and does not come back in this session. The Owner's GitHub access was not used for this {push / request}. Do not retry in a loop. Tell the user that GitHub can't be reached with the Owner's GitHub access from this conversation right now. For a push, use the `github_push_branch` platform tool; to open a pull request, use the `create_pull_request` platform tool. If the user asks again later, retry the same command unchanged once: an approval the Owner already gave still covers it until 1 hour after it was requested. If that retry is refused the same way, suggest starting a new conversation, where the Owner must approve again. |
| Agent notice | chain-dead (F1) | Soleur notice: the connection this session uses to reach GitHub is down and does not come back in this session. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them in a loop or try to work around the failure. Tell the user GitHub can't be reached with the Owner's GitHub access from this conversation right now. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user asks again later, retry the same command unchanged once: an approval the Owner already gave still covers it until 1 hour after it was requested. If that retry fails the same way, suggest starting a new conversation, where the Owner must approve again. |
| Agent notice | web-off, flag-off (F1) | The existing `session-restart-required` texts, with "The Owner's GitHub access was not used for this {push / request}." replaced by "From now on the Owner's GitHub access can't be used in this session." |
| Agent notice | refused, default (F1, F2) | Soleur notice: this session has no GitHub access for `git` or `gh`, so commands that reach GitHub will fail here, including reads such as `git clone`, `git fetch` and `gh api`. The Owner's GitHub access can't be used from the command line in this session. Do not retry those commands or try to work around the failure. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user's request needs something these tools can't do, tell the user it can't be done from this conversation right now; otherwise you do not need to mention this. |
| Agent notice | refused, no connected repository | Soleur notice: this conversation is not connected to a GitHub repository, so `git` and `gh` commands that reach GitHub will fail here, including reads such as `git clone` and `gh api`. The Owner's GitHub access can't be used in this session. Do not retry those commands or try to work around the failure. If the user's request needs GitHub, tell the user this conversation is not connected to a GitHub repository; to work on one, they connect it in Soleur and start a new conversation. (Use the product's real name for the connect action, or end at "...not connected to a GitHub repository.") |
| Human | broker_off alert title (card, landing; role=alert) | Your approval was not recorded |
| Human | broker_off alert body | Approving requests to use your GitHub access isn't available for this workspace right now. Your GitHub access was not used for this {push / request}. You can still deny it, or it expires on its own. |
| Human | landing pending note (Approve absent; replaces the info line; not role=alert) | Approving isn't available for this workspace right now, so this page shows only Deny. Your GitHub access was not used for this {push / request}. If you do nothing, the request expires on its own. |
| Human | landing approved-but-unavailable title | Approved. This {push / request} can't use your GitHub access right now. |
| Human | landing approved-but-unavailable line (replaces `approvedLine` / `approvedLateNeutral`) | Using your GitHub access isn't available for this workspace right now, so a retry by your agent would be refused. Your GitHub access has not been used for this {push / request}. |

Layout (P-e, P-f): the card shows Deny only (no Approve, no disabled Approve, no Reload, no footer hint); the landing drops
the "One-time ..." footer hint and keeps the countdown chip; the approved badge stays `Approved · one use` with the revoke
hint and button. The stale footer "Approve returns after a reload" never renders with `broker_off`. Older client bundles
get the existing `decideFailed` text (as frame 03B).

## Appendix: PR body "Does not carry to Cloudflare" list (CLO L5, AC-L14b)

> **Does not carry to Cloudflare**
> - The per-session chain: session CA, CONNECT router, iron-proxy injector and transform-hook process, spawned by the dispatcher as child processes of the app server.
> - mTLS between injector and hook over the per-session unix socket, with per-session hook server and client roots.
> - The socketpair between hook and dispatcher and its closed message set.
> - The rendered iron-proxy configuration, including path-scoped secrets rules (`/repos/<o>/<r>`, `/<o>/<r>/*`, `/<o>/<r>.git/*`, in GitHub's spelling and in lowercase) and `max_request_body_bytes`.
> - The scoped installation-token mint (`repositories` = session allowlist, the six-entry permission set), its readback, its delivery to the injector through a mode-0600 tmpfs file, and its revoke at dispose and by the reaper.
> - The router's per-session proxy credentials and the chaining to the per-session egress forwarder.
> - The flag-on environment rows (`NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`, `GH_TOKEN` placeholder, `NO_PROXY`).
> - The watchdog, the dead-chain 503 reply and the one-time cause notice.
> - The reaper's process match and the tmpfs check on the chain directory.
> - Removal of paths, queries and bodies from the injector's output before journald.
> - The build-time signature check and bake of the pinned image digest.
> - The CI measurement rows.
>
> Cloudflare Sandbox is a possible later interception point, untested, owned by #9859 Arm D. Whether any item above has a counterpart there is unmeasured.
