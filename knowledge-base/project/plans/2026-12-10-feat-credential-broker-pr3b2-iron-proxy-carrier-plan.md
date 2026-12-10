---
title: "feat(egress): credential broker PR-3b2 - the iron-proxy carrier (per-session chain, scoped mint, alerts), dark"
date: 2026-12-10
slug: feat-credential-broker-pr3b2-iron-proxy-carrier
branch: feat-credential-broker-pr3b2-11637
issue: 11637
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

- Scoped mint machinery: `generateInstallationToken` already sends `{permissions, repositories}` and caches per scope
  (`installationTokenCacheKey`). Only the AC-L15 readback of the response is new; no second mint path in `github-app.ts`.
- A new signing mirror dispatch: the pair already ran (above). Covered by recording it.
- A new emitter for `approval-vend-unshown`: `APPROVAL_OPS.vendUnshown` (`server/approval/ops.ts`) exists and fires from the
  decide route and `ws-handler.ts`; only the per-row fingerprint and the rule are new.
- A new emitter for `credential-vend-refused`: `reportVendRefusal` exists (tags `reason`, `subreason`, 10 min debounce).
- A new env golden test: `a1-env-parity.test.ts` exists; it is extended with the flag-on row.
- A new CI workflow for the measurement: `egress-injector-spike.yml` exists (pull_request on its paths + dispatch).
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
